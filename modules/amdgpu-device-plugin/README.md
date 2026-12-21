# SPDX-License-Identifier: MIT OR Apache-2.0
# amdgpu-device-plugin — the vendor Kubernetes device plugin for AMD GPUs.

`nixidyModules.amdgpu-device-plugin` ships as a DaemonSet wrapping `rocm/k8s-device-plugin`
(https://github.com/rocm/k8s-device-plugin) — a generic Kubelet device plugin that advertises the
vendor's own GPU resource (`amd.com/gpu`). We stand on it rather than reinventing a device plugin
(nixgpu CONTRACT.md: "stand on industry FOSS; don't reinvent").

LEVEL 2 / EDGE (nixidyModules): the co-scheduling half of arbitrating
`<host>.gpu.apps` vs `<host>.k3s.gpu.apps` for one Level-1 GPU resource. Never touches the silicon
itself — that's stable-device-paths/toolchain (Level 1, nixosModules/systemManagerModules; see the
repo README's "Levels").

Generalized from a production single-GPU cluster; the AMD ROCm vendor device plugin
(`rocm/k8s-device-plugin`) is digest-pinned for Renovate updates.

---

## Options

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.amdgpuDevicePlugin.enable` | bool | `false` | Deploy the ROCm vendor device plugin DaemonSet. |
| `nixgpu.amdgpuDevicePlugin.appName` | str | `"gpu"` | nixidy `applications.<appName>` name. |
| `nixgpu.amdgpuDevicePlugin.namespace` | str | `"kube-system"` | Namespace the DaemonSet runs in. |
| `nixgpu.amdgpuDevicePlugin.createNamespace` | bool | `false` | Whether the Application creates `namespace`. |
| `nixgpu.amdgpuDevicePlugin.project` | str | `"platform"` | nixidy `applications.<name>.project` value. |
| `nixgpu.amdgpuDevicePlugin.image` | str | `"rocm/k8s-device-plugin:latest@sha256:253ff589cf1e2ae5486fbbcc24e29b529f90d67732edfdaf582731652c42ad69"` | Digest-pinned `rocm/k8s-device-plugin` container image. |
| `nixgpu.amdgpuDevicePlugin.priorityClassName` | str | `"system-node-critical"` | PriorityClass for the device plugin pod. |
| `nixgpu.amdgpuDevicePlugin.tolerations` | list of attrs | `[{ key = "CriticalAddonsOnly"; operator = "Exists"; }]` | Pod tolerations. |
| `nixgpu.amdgpuDevicePlugin.nodeSelector` | attrsOf str | `{ }` | Optional node selector restricting the DaemonSet to GPU nodes. |

---

## Usage

```nix
{
  nixgpu.amdgpuDevicePlugin = {
    enable = true;
    # All other options are optional; defaults render the stock DaemonSet
    # (amdgpu-device-plugin-daemonset in kube-system, application name "gpu",
    # nodeSelector omitted) that byte-identically matches an upstream
    # deployment when only `project` is supplied.
  };
}
```

---

## Integration

This module lives alongside the four arbitration modules (`device-tokens`,
`priority-ladder`, `pressure-watcher`, `ondemand-front`) under
`nixidyModules`. It renders the vendor's device plugin alongside the
co-scheduling substrate.

`nix flake check` renders `examples/all/values.nix` through `nixidy.lib.mkEnv`
with this module enabled, producing an `all-modules-render` output that proves
the module evaluates and renders.