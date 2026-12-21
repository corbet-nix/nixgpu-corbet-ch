# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates modules/amdgpu-device-plugin/ against a minimal stub.
{ pkgs }:
let
  lib = pkgs.lib;

  stub =
    { lib, ... }:
    {
      options.applications = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
    };

  eval =
    settings:
    (lib.evalModules {
      modules = [
        stub
        ../modules/amdgpu-device-plugin/default.nix
        { nixgpu.amdgpuDevicePlugin = settings; }
      ];
    }).config;

  dsOf = cfg: cfg.applications.gpu.resources.daemonSets.amdgpu-device-plugin-daemonset;
  podOf = cfg: (dsOf cfg).spec.template.spec;
  ctrOf = cfg: (podOf cfg).containers.amdgpu-dp-cntr;

  cases = {
    "disabled by default: applications == { }" = (eval { }).applications == { };

    "enabled with defaults renders applications.gpu" =
      let
        cfg = eval { enable = true; };
      in
      cfg.applications.gpu.project == "platform"
      && cfg.applications.gpu.namespace == "kube-system"
      && cfg.applications.gpu.createNamespace == false;

    "DaemonSet labels and selector" =
      let
        cfg = eval { enable = true; };
        ds = dsOf cfg;
      in
      ds.metadata.labels.app == "amdgpu-dp"
      && ds.spec.selector.matchLabels.name == "amdgpu-dp-ds"
      && ds.spec.template.metadata.labels.name == "amdgpu-dp-ds";

    "pod spec fields, nodeSelector omitted when empty" =
      let
        cfg = eval { enable = true; };
        pod = podOf cfg;
      in
      pod.priorityClassName == "system-node-critical"
      &&
        pod.tolerations == [
          {
            key = "CriticalAddonsOnly";
            operator = "Exists";
          }
        ]
      && !(pod ? nodeSelector);

    "container fields" =
      let
        cfg = eval { enable = true; };
        ctr = ctrOf cfg;
      in
      ctr.name == "amdgpu-dp-cntr"
      && ctr.securityContext.allowPrivilegeEscalation == false
      && ctr.securityContext.capabilities.drop == [ "ALL" ]
      && ctr.volumeMounts.dp.mountPath == "/var/lib/kubelet/device-plugins"
      && ctr.volumeMounts.sys.mountPath == "/sys"
      && ctr.volumeMounts.sys.readOnly == true;

    "volumes" =
      let
        cfg = eval { enable = true; };
        vols = (podOf cfg).volumes;
      in
      vols.dp.name == "dp"
      && vols.dp.hostPath.path == "/var/lib/kubelet/device-plugins"
      && vols.sys.name == "sys"
      && vols.sys.hostPath.path == "/sys";

    "non-empty nodeSelector appears on podSpec" =
      let
        cfg = eval {
          enable = true;
          nodeSelector = {
            gpu = "amd";
          };
        };
      in
      (podOf cfg).nodeSelector == {
        gpu = "amd";
      };

    "custom appName, project, image" =
      let
        cfg = eval {
          enable = true;
          appName = "amd-dp";
          project = "management";
          image = "example/amdgpu-dp:1.0.0";
        };
      in
      cfg.applications.amd-dp.project == "management"
      && cfg.applications.amd-dp.namespace == "kube-system"
      &&
        cfg.applications.amd-dp.resources.daemonSets.amdgpu-device-plugin-daemonset.spec.template.spec.containers.amdgpu-dp-cntr.image
        == "example/amdgpu-dp:1.0.0";
  };

  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) cases);
in
pkgs.runCommand "nixgpu-amdgpu-device-plugin-ok" { } (
  if failed == [ ] then
    ''
      export SOURCE_DATE_EPOCH=1
      mkdir -p $out
      echo "amdgpu-device-plugin: all checks passed" > $out/check.txt
    ''
  else
    ''
      echo "amdgpu-device-plugin checks FAILED:" >&2
      ${lib.concatMapStringsSep "\n" (n: "echo ' - ${n}' >&2") failed}
      exit 1
    ''
)
