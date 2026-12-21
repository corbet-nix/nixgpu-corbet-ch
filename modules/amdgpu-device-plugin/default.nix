# SPDX-License-Identifier: MIT OR Apache-2.0
# amdgpu-device-plugin — the vendor Kubernetes device plugin for AMD GPUs.
#
# Ships as a DaemonSet wrapping rocm/k8s-device-plugin
# (https://github.com/rocm/k8s-device-plugin) — a generic Kubelet device
# plugin that advertises the vendor's own GPU resource (amd.com/gpu).
# We stand on it rather than reinventing a device plugin (nixgpu CONTRACT.md:
# "stand on industry FOSS; don't reinvent").
#
# LEVEL 2 / EDGE (nixidyModules): the co-scheduling half of arbitrating
# `<host>.gpu.apps` vs `<host>.k3s.gpu.apps` for one Level-1 GPU resource.
# Never touches the silicon itself — that's stable-device-paths/toolchain
# (Level 1, nixosModules/systemManagerModules; see the repo README's "Levels").
#
# Generalized from a production single-GPU cluster; the AMD ROCm vendor
# device plugin (rocm/k8s-device-plugin) is digest-pinned for Renovate
# updates.
{ lib, config, ... }:
let
  cfg = config.nixgpu.amdgpuDevicePlugin;

  devicePluginModule = { ... }: {
    options = {
      enable = lib.mkEnableOption "the AMD ROCm Kubernetes device plugin DaemonSet (advertises amd.com/gpu)";

      appName = lib.mkOption {
        type = lib.types.str;
        default = "gpu";
        description = ''
          nixidy `applications.<appName>` name.
        '';
      };
      namespace = lib.mkOption {
        type = lib.types.str;
        default = "kube-system";
        description = ''
          Namespace the DaemonSet runs in. Defaults to `kube-system` because
          this is node/scheduling-critical infrastructure, on the same
          footing as other device plugins (e.g. the device-tokens DaemonSet),
          not an application workload.
        '';
      };
      createNamespace = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether the Application creates `namespace`. Defaults to `false`
          because `kube-system` (or whatever namespace is chosen) already
          exists in a real cluster.
        '';
      };
      project = lib.mkOption {
        type = lib.types.str;
        default = "platform";
        description = ''
          Logical grouping label for this application, passed straight
          through as the nixidy `applications.<name>.project` value. Map it
          to whatever your Argo CD AppProject scheme calls the tier that owns
          cluster/node-level device infrastructure (as opposed to end-user
          apps) — this module does not assume any particular AppProject
          exists.
        '';
      };
      image = lib.mkOption {
        type = lib.types.str;
        # renovate: datasource=docker
        default = "rocm/k8s-device-plugin:latest@sha256:253ff589cf1e2ae5486fbbcc24e29b529f90d67732edfdaf582731652c42ad69";
        description = ''
          Digest-pinned `rocm/k8s-device-plugin` container image. The upstream
          image is published by the AMD ROCm project and carries the
          `amd.com/gpu` extended resource. Bump only to a newer tagged release
          via Renovate — the digest ensures reproducibility.
        '';
      };
      priorityClassName = lib.mkOption {
        type = lib.types.str;
        default = "system-node-critical";
        description = ''
          PriorityClass for the device plugin pod. Defaults to the built-in
          `system-node-critical` class: if the kubelet is starved and has to
          pick what to evict, the device plugin that makes the GPU schedulable
          at all should be last to go.
        '';
      };
      tolerations = lib.mkOption {
        type = lib.types.listOf lib.types.attrs;
        default = [
          {
            key = "CriticalAddonsOnly";
            operator = "Exists";
          }
        ];
        description = ''
          Pod tolerations. Defaults to `operator = "Exists"` on
          `CriticalAddonsOnly`, matching node-critical DaemonSets like
          vendor CNI/CSI plugins that must run regardless of taints — a GPU
          node commonly carries other taints (dedicated workload nodes,
          NoSchedule cordons) that should not stop the device plugin itself
          from registering.
        '';
      };
      nodeSelector = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = ''
          Optional node selector restricting the DaemonSet to nodes that
          actually carry the shared GPU. Omitted from the rendered pod spec
          when empty, so the scheduler chooses any node.
        '';
      };
    };
  };

in
{
  options.nixgpu.amdgpuDevicePlugin = (devicePluginModule { }).options;

  config = lib.mkIf cfg.enable {
    applications.${cfg.appName} = {
      project = cfg.project;
      namespace = cfg.namespace;
      createNamespace = cfg.createNamespace;

      resources.daemonSets.amdgpu-device-plugin-daemonset = {
        metadata.labels.app = "amdgpu-dp";
        spec = {
          selector.matchLabels.name = "amdgpu-dp-ds";
          template = {
            metadata.labels.name = "amdgpu-dp-ds";
            spec = {
              priorityClassName = cfg.priorityClassName;
              tolerations = cfg.tolerations;
              containers.amdgpu-dp-cntr = {
                name = "amdgpu-dp-cntr";
                image = cfg.image;
                securityContext = {
                  allowPrivilegeEscalation = false;
                  capabilities.drop = [ "ALL" ];
                };
                volumeMounts.dp = {
                  name = "dp";
                  mountPath = "/var/lib/kubelet/device-plugins";
                };
                volumeMounts.sys = {
                  name = "sys";
                  mountPath = "/sys";
                  readOnly = true;
                };
              };
              volumes.dp = {
                name = "dp";
                hostPath.path = "/var/lib/kubelet/device-plugins";
              };
              volumes.sys = {
                name = "sys";
                hostPath.path = "/sys";
              };
            }
            // lib.optionalAttrs (cfg.nodeSelector != { }) {
              inherit (cfg) nodeSelector;
            };
          };
        };
      };
    };
  };
}
