# nixgpu

`nixgpu` is a Nix flake that owns two concerns for a machine with a GPU: the
host-side facts that make the card usable, and the Kubernetes-side arbitration
that decides which workload gets it when several want it at once. The
arbitration modules are written for cards driven by an in-kernel DRM driver;
their sysfs defaults are amdgpu attribute names, and `nixgpu.sysfs` lets a
consumer name another driver's attributes. `nixgpu.toolchain` covers AMD,
Intel and NVIDIA userspace packages.

The repository exports NixOS, system-manager and Home Manager modules for the
host, nixidy modules that render Kubernetes manifests for Argo CD, packages
that fetch the released `cdct` files, a small `lib` output, and flake checks
for both planes. It carries no cluster-specific values: deployment identities
are supplied by the consumer.

## Levels

The export shape separates two questions about one physical card:

- **Level 1 — the host.** Does the machine have a working GPU, a compute
  runtime, and device nodes that do not move under it. Exported as
  `nixosModules` and `systemManagerModules` (`stableDevicePaths`, `toolchain`,
  `evdi`, `displaylink`, `conductor`), plus an options-only
  `homeManagerModules.stableDevicePaths` projection.
- **Level 2 / edge — who gets it.** Given a working card, arbitrate between
  Kubernetes tenants. Exported as `nixidyModules` (`device-tokens`,
  `priority-ladder`, `pressure-watcher`, `ondemand-front`, `amdgpu-device-plugin`), rendered into a
  k3s environment's manifests.

The two export sets are independent: a consumer may import either without the
other.

## Flake outputs

| Output | Attribute names | What it is |
|---|---|---|
| `nixidyModules` | `device-tokens`, `priority-ladder`, `pressure-watcher`, `ondemand-front`, `amdgpu-device-plugin` | Kubernetes modules rendered by nixidy into Argo CD manifests. |
| `nixosModules` | `stableDevicePaths`, `conductor`, `toolchain`, `evdi`, `displaylink`, `default` (= `stableDevicePaths`) | NixOS modules. |
| `systemManagerModules` | `toolchain`, `stableDevicePaths`, `evdi`, `displaylink`, `default` (= `toolchain`) | system-manager modules for a non-NixOS (Arch/CachyOS) host. |
| `homeManagerModules` | `stableDevicePaths`, `conductorTray`, `default` (= `stableDevicePaths`) | Options-only device-inventory projection; it renders no udev rules. `conductorTray` provides the cdct-tray session service. |
| `lib` | `evdiHotUnplug`, `cdctImage` | `evdiHotUnplug`: function `{ pkgs }: { patches; apply; }` carrying the evdi v1.15.0 USB-removal correction. `cdctImage`: function `{ pkgs, cdct ?, name ? "cdct", tag ? cdct.version }` building a minimal layered OCI image of the static `cdct` binary (Entrypoint `/bin/cdct`). |
| `packages.<system>` | `cdct` and `cdct-tray` | The conductor daemon/CLI (one static binary) and its tray client (a glibc build), the released files of the cdct repository, fetched by version and checksum. |
| `checks.<system>` | see [Checks and tests](#checks-and-tests) | Evaluation and source-level checks. |
| `formatter.<system>` | — | `nixfmt-rfc-style`. |

The `packages`, `checks` and `formatter` outputs are defined for
`x86_64-linux` only.

## Options

Options are read from the `.nix` sources. Types below are shortened from the
declarations (`str` for `types.str`, and so on); `—` in the default column
means the option has no default and must be set when used.

### `nixgpu.deviceTokens` (nixidy)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.deviceTokens.enable` | bool | `false` | Deploy the device-tokens DaemonSet wrapping `squat/generic-device-plugin`. |
| `nixgpu.deviceTokens.namespace` | str | `"kube-system"` | Namespace the DaemonSet runs in. |
| `nixgpu.deviceTokens.project` | str | `"platform"` | nixidy `applications.<name>.project` value. |
| `nixgpu.deviceTokens.image` | str | `"squat/generic-device-plugin:0.2.0"` | Device-plugin container image. |
| `nixgpu.deviceTokens.imagePullPolicy` | enum `Always`/`IfNotPresent`/`Never` | `"IfNotPresent"` | Image pull policy. |
| `nixgpu.deviceTokens.nodeSelector` | attrsOf str | — | Node selector restricting the DaemonSet to GPU nodes. |
| `nixgpu.deviceTokens.devices` | non-empty list of submodule | two AMD lanes: `rocm-compute` and `vcn`, `count = 2` each | Lanes advertised as extended resources. |
| `nixgpu.deviceTokens.devices.*.name` | str | — | Lane name, advertised as `<domain>/<name>`. |
| `nixgpu.deviceTokens.devices.*.count` | positive int | — | Concurrent slot ceiling for the lane. |
| `nixgpu.deviceTokens.devices.*.paths` | non-empty list of str | — | Host device paths bind-mounted for one slot. |
| `nixgpu.deviceTokens.priorityClassName` | str | `"system-node-critical"` | PriorityClass for the plugin pod. |
| `nixgpu.deviceTokens.tolerations` | list of attrs | `[{ operator = "Exists"; }]` | Pod tolerations. |

### `nixgpu.priorityLadder` (nixidy)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.priorityLadder.enable` | bool | `false` | Render the GPU `PriorityClass` ladder. |
| `nixgpu.priorityLadder.project` | str | `"platform"` | nixidy AppProject for the application. |
| `nixgpu.priorityLadder.classes` | attrsOf submodule | `{}` (the config section adds three `mkDefault` rungs) | PriorityClass set, keyed by class name. |
| `nixgpu.priorityLadder.classes.*.value` | int | — | Numeric PriorityClass value. |
| `nixgpu.priorityLadder.classes.*.preemptionPolicy` | enum `PreemptLowerPriority`/`Never` | `"PreemptLowerPriority"` | Whether a pending pod may preempt lower priorities. |
| `nixgpu.priorityLadder.classes.*.description` | str | — | Rationale written onto the PriorityClass object. |

The three rungs injected by default are `gpu-desktop` (value `1000000`),
`gpu-interactive` (`1000`), and `gpu-besteffort` (`100`, preemption `Never`).

### `nixgpu.pressureWatcher` (nixidy)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.pressureWatcher.enable` | bool | `false` | Deploy the pressure-watcher DaemonSet. |
| `nixgpu.pressureWatcher.namespace` | str | `"gpu-platform"` | Namespace of the watcher resources. |
| `nixgpu.pressureWatcher.createNamespace` | bool | `true` | Whether this module creates its namespace. |
| `nixgpu.pressureWatcher.project` | str | `"platform"` | Argo CD AppProject. |
| `nixgpu.pressureWatcher.image` | str | `"bitnami/kubectl:latest"` | Watcher container image (needs bash and kubectl). |
| `nixgpu.pressureWatcher.nodeSelector` | attrsOf str | — | Node selector for the DaemonSet. |
| `nixgpu.pressureWatcher.managedLabelKey` | str | `"nixgpu.corbet.ch/managed"` | Label key marking a managed GPU tenant (value `"true"`). |
| `nixgpu.pressureWatcher.engineLabelKey` | str | `"nixgpu.corbet.ch/engine"` | Label key naming the GPU engine a tenant uses. |
| `nixgpu.pressureWatcher.engineExemptValue` | str | `"vcn"` | Engine value exempt from compute-pressure decisions. |
| `nixgpu.pressureWatcher.hiWater` | str matching a decimal | `"0.85"` | VRAM-full fraction gate. |
| `nixgpu.pressureWatcher.graceTicks` | int | `2` | Ticks a tenant must stay starved before a kill. |
| `nixgpu.pressureWatcher.killCooldownTicks` | int | `3` | Ticks to wait after a kill for VRAM to be released. |
| `nixgpu.pressureWatcher.gttDelta` | int | `67108864` | GTT growth per tick (bytes) below which spill is ignored. |
| `nixgpu.pressureWatcher.tickSeconds` | int | `6` | Seconds between watcher ticks. |
| `nixgpu.pressureWatcher.desktopPriority` | int | `2000000` | Synthetic priority of the desktop tenant. |
| `nixgpu.pressureWatcher.brokerStatusUrl` | str | `""` | Optional JSON status endpoint of a shared LLM broker; empty disables the check. |
| `nixgpu.pressureWatcher.brokerPriority` | int | `1000` | Synthetic priority of the broker model-load-starvation signal. |
| `nixgpu.pressureWatcher.guardResources` | list of str | `["devic.es/rocm-compute" "devic.es/vcn"]` | Extended resources the registration guard watches. |
| `nixgpu.pressureWatcher.guardLabel` | str | `"app=gpu-shares-device-plugin"` | Label selector locating the plugin pod to bounce. |
| `nixgpu.pressureWatcher.guardNamespace` | str | `"kube-system"` | Namespace of the plugin pod. |
| `nixgpu.pressureWatcher.guardGraceTicks` | int | `5` | Zero-reading ticks before the plugin is bounced. |

### `nixgpu.sysfs` (nixidy)

Declared next to `pressureWatcher` because it is the single owner of the
driver sysfs attribute names used by the watcher and by other consumers.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.sysfs.vramTotalAttr` | str | `"mem_info_vram_total"` | sysfs attribute for total VRAM. |
| `nixgpu.sysfs.vramUsedAttr` | str | `"mem_info_vram_used"` | sysfs attribute for used VRAM. |
| `nixgpu.sysfs.gttUsedAttr` | str | `"mem_info_gtt_used"` | sysfs attribute for GTT usage. |

### `nixgpu.ondemandFront` (nixidy)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.ondemandFront.enable` | bool | `false` | Deploy the Sablier server and the Caddy waiting front. |
| `nixgpu.ondemandFront.namespace` | str | `"autoscale"` | Namespace for both applications. |
| `nixgpu.ondemandFront.createNamespace` | bool | `true` | Whether this module creates the namespace. |
| `nixgpu.ondemandFront.project` | str | `"platform"` | nixidy AppProject. |
| `nixgpu.ondemandFront.sablierImage` | str | `"sablierapp/sablier:1.15.0"` | Sablier server image. |
| `nixgpu.ondemandFront.caddyImage` | str | — | Caddy image with the Sablier plugin compiled in. |
| `nixgpu.ondemandFront.caddyImagePullPolicy` | enum `Always`/`IfNotPresent`/`Never` | `"IfNotPresent"` | Image pull policy for the Caddy front. |
| `nixgpu.ondemandFront.apps` | attrsOf submodule | `{}` | Apps fronted by the waiting page, keyed by name. |
| `nixgpu.ondemandFront.apps.*.host` | str | — | Hostname matched against the request's `Host` header. |
| `nixgpu.ondemandFront.apps.*.displayName` | str | the attribute name | Name shown on the waiting page. |
| `nixgpu.ondemandFront.apps.*.group` | str | — | Sablier group name, matching the app Deployment's `sablier.group` label. |
| `nixgpu.ondemandFront.apps.*.upstream` | str | — | Cluster-internal address to proxy to once the pod is Ready. |
| `nixgpu.ondemandFront.apps.*.port` | port | — | Port on `upstream`. |
| `nixgpu.ondemandFront.caddyClusterIP` | null or str | `null` | Optional pinned ClusterIP for the Caddy Service. |
| `nixgpu.ondemandFront.sessionDuration` | str | `"30m"` | Idle time before Sablier scales an app to zero. |
| `nixgpu.ondemandFront.refreshFrequency` | str | `"3s"` | Waiting-page refresh interval. |
| `nixgpu.ondemandFront.theme` | str | built-in dark HTML page | Sablier custom theme template. |

### `nixgpu.amdgpuDevicePlugin` (nixidy)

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

### `nixgpu.stableDevicePaths` (NixOS, system-manager, Home Manager)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.stableDevicePaths.enable` | bool | `false` | Generate stable `/dev/dri` symlinks. |
| `nixgpu.stableDevicePaths.devices` | attrsOf submodule | `{}` | Complete DRM device inventory, keyed by a short stable name. |
| `nixgpu.stableDevicePaths.devices.*.bus` | enum `pci`/`platform` | `"pci"` | How the kernel attaches the device; selects the udev match. |
| `nixgpu.stableDevicePaths.devices.*.vendor` | null or str | `null` | Operator's vendor word; required for `pci`, refused for `platform`. |
| `nixgpu.stableDevicePaths.devices.*.pciId` | null or str (`0x` + four hex digits) | `null` | PCI vendor ID matched by the rule; required for `pci`. |
| `nixgpu.stableDevicePaths.devices.*.driver` | null or str | `null` | DRM driver name; required for `platform`. |
| `nixgpu.stableDevicePaths.devices.*.hasRenderNode` | bool | `bus == "pci"` | Whether the driver exposes a `renderD*` node. |
| `nixgpu.stableDevicePaths.devices.*.vramMiB` | null or positive int | `null` | VRAM size in MiB, recorded as a fact. |
| `nixgpu.stableDevicePaths.devices.*.sharedSystemMemory` | bool | `false` | PCI device with no dedicated VRAM, allowing `vramMiB = null`. |
| `nixgpu.stableDevicePaths.devices.*.role` | null or str | `null` | Free-text purpose of the device. |
| `nixgpu.stableDevicePaths.devices.*.boundLocally` | bool | `true` | Whether this evaluation's `/dev` contains the device node. |
| `nixgpu.stableDevicePaths.devices.*.secondaryFunctions` | attrsOf submodule | `{}` | Other PCI functions of the same card. |
| `nixgpu.stableDevicePaths.devices.*.secondaryFunctions.*.address` | str (PCI address) | — | PCI address of the function. |
| `nixgpu.stableDevicePaths.devices.*.secondaryFunctions.*.subsystem` | enum `sound` | — | Kernel subsystem owning the function's device nodes. |
| `nixgpu.stableDevicePaths.devices.*.secondaryFunctions.*.role` | null or str | `null` | Free-text purpose of the function. |
| `nixgpu.stableDevicePaths.devices.*.secondaryFunctions.*.devicePath` | str (read-only) | derived | Stable `/dev/snd/by-path/pci-<address>` path. |
| `nixgpu.stableDevicePaths.devices.*.address` | null or str | `null` | PCI `domain:bus:device.function` or platform device name. |
| `nixgpu.stableDevicePaths.devices.*.cardPath` | str (read-only) | derived; throws if `address` is unset | `/dev/dri/by-path/*-card` symlink. |
| `nixgpu.stableDevicePaths.devices.*.renderPath` | null or str (read-only) | derived; `null` if `hasRenderNode` is false | `/dev/dri/by-path/*-render` symlink. |
| `nixgpu.stableDevicePaths.devices.*.cardNamePath` | str (read-only) | derived; throws if `address` is unset | `/dev/dri/by-name/<key>-card` symlink. |
| `nixgpu.stableDevicePaths.devices.*.renderNamePath` | null or str (read-only) | derived; `null` if `hasRenderNode` is false | `/dev/dri/by-name/<key>-render` symlink. |
| `nixgpu.stableDevicePaths.vendors` | attrsOf str (internal, read-only) | derived from `devices` | Vendor-name to PCI-ID map used for `by-vendor` rules. |
| `nixgpu.stableDevicePaths.rules` | lines (internal, read-only) | generated | udev rules consumed by the host plane. |

The Home Manager output exports only the options module: it derives paths and
assertions but writes no udev rules.

### `nixgpu.evdi` (NixOS, system-manager)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.evdi.enable` | bool | `false` | Load the evdi virtual-DRM module and create devices. |
| `nixgpu.evdi.deviceCount` | int 1–16 | `1` | Number of evdi devices pre-created at module load. |
| `nixgpu.evdi.package` | null or package | `null` (uses `config.boot.kernelPackages.evdi`) | evdi package built against this kernel; NixOS plane only. |
| `nixgpu.evdi.archPackage` | null or str | `"evdi-dkms"` | pacman/AUR package appended to `nixarch.packages.aur`; Arch plane only. |
| `nixgpu.evdi.dkmsHotUnplugPatch.enable` | bool | `false` | Arch plane only: patch `/usr/src/evdi-*` with `lib.evdiHotUnplug` (PR #581) via a pacman hook and a DKMS rebuild oneshot. |
| `nixgpu.evdi.dkmsHotUnplugPatch.serviceName` | str (unit name) | `"nixgpu-evdi-dkms"` | Oneshot service name (without `.service`) for DKMS patching and rebuild. |
| `nixgpu.evdi.dkmsHotUnplugPatch.timeoutStartSec` | str | `"30min"` | `TimeoutStartSec` for the DKMS rebuild oneshot service. |

### `nixgpu.displaylink` (NixOS, system-manager)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.displaylink.enable` | bool | `false` | Run DisplayLinkManager. |
| `nixgpu.displaylink.package` | null or package | `null` (uses `pkgs.displaylink` with evdi overridden) | DisplayLink package; NixOS plane only. |
| `nixgpu.displaylink.binary` | null or str | `null` (derived from `package`) | Absolute path to the manager binary. |
| `nixgpu.displaylink.archPackage` | str | `"displaylink"` | AUR package appended to `nixarch.packages.aur`; Arch plane only. |
| `nixgpu.displaylink.archUnit` | str | `"displaylink.service"` | Systemd unit shipped by `archPackage`. |
| `nixgpu.displaylink.assumeEvdiInstalled` | bool | `false` | Satisfy evdi via `nixarch.packages.assumeInstalled` instead of a real package. |
| `nixgpu.displaylink.evdiVirtualVersion` | str (version) | `"1.15.0"` | Version claimed for the virtual evdi package. |

### `nixgpu.toolchain` (NixOS, system-manager)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.toolchain.enable` | bool | `false` | Install the vendor runtime and selected capabilities. |
| `nixgpu.toolchain.vendor` | null or enum `nvidia`/`amd`/`intel` | `null` | Silicon vendor; gates vendor-specific packages. |
| `nixgpu.toolchain.capabilities.display.enable` | bool | `false` | Vulkan ICD for the vendor's card. |
| `nixgpu.toolchain.capabilities.videoAccel.enable` | bool | `false` | Hardware VA-API encode/decode driver. |
| `nixgpu.toolchain.capabilities.compute.enable` | bool | `false` | Vendor compute SDK (ROCm, oneAPI, CUDA). |
| `nixgpu.toolchain.capabilities.aiInference.enable` | bool | `false` | NPU / dedicated-inference runtime such as OpenVINO. |
| `nixgpu.toolchain.capabilities.gaming32.enable` | bool | `false` | 32-bit multilib graphics driver stack. |
| `nixgpu.toolchain.capabilities.containerExposure.enable` | bool | `false` | Extra packages a container runtime needs for the GPU. |
| `nixgpu.toolchain.capabilities.probes.enable` | bool | `false` | Vendor-neutral OpenGL, VA-API and Wayland probes. |
| `nixgpu.toolchain.capabilities.diagnostics.enable` | bool | `false` | Vendor telemetry tools. |
| `nixgpu.toolchain.extraPackages` | list of str | `[]` | Additional package names appended verbatim in the active plane's naming. |
| `nixgpu.toolchain.want` | list of attrs (internal, read-only) | resolved selection | Catalogue entries the backends consume. |
| `nixgpu.toolchain.packageNames` | list of str (read-only) | resolved | Selection as nixpkgs attribute paths. |
| `nixgpu.toolchain.archPackages` | list of str (read-only) | resolved | Selection as official-repo pacman names. |
| `nixgpu.toolchain.aurPackages` | list of str (read-only) | resolved | Selection as AUR package names. |
| `nixgpu.toolchain.unavailableOnArch` | list of str (read-only) | resolved | Selected entries with no Arch package. |
| `nixgpu.toolchain.unavailableOnNixos` | list of str (read-only) | resolved | Selected entries with no nixpkgs attribute. |

### `nixgpu.conductor` (NixOS)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.conductor.enable` | bool | `false` | Deploy `cdct serve`, its policy and the GPU inventory. |
| `nixgpu.conductor.package` | package | — (the flake module wrapper sets `packages.<system>.cdct`) | cdct package. |
| `nixgpu.conductor.trayPackage` | null or package | `null` | Optional tray client installed into the system profile. |
| `nixgpu.conductor.user` | str | `"cdct"` | Unprivileged account the daemon runs as. |
| `nixgpu.conductor.group` | str | `"cdct"` | Group that owns the sockets and may talk to the daemon. |
| `nixgpu.conductor.socket.path` | path | `"/run/cdct/control.sock"` | Socket-activated control socket. |
| `nixgpu.conductor.socket.mode` | str (octal mode) | `"0660"` | Mode of every socket. |
| `nixgpu.conductor.stateDir` | path | `"/var/lib/cdct"` | State directory holding the holder table. |
| `nixgpu.conductor.channelDir` | path | `"/run/cdct/channels"` | Directory of per-instance channel sockets. |
| `nixgpu.conductor.policy.memory.gpuVmClaimMiB` | positive int | `24576` | Fixed RAM claim of every GPU VM, in MiB. |
| `nixgpu.conductor.policy.memory.swap.enable` | bool | `true` | Whether swap may cover a shortfall. |
| `nixgpu.conductor.policy.memory.swap.maxGapMiB` | unsigned int | `8192` | Largest gap swap may cover, in MiB. |
| `nixgpu.conductor.policy.memory.swap.someAvg10Limit` | number 0–100 | `10` | Memory PSI `some avg10` limit for swap use. |
| `nixgpu.conductor.policy.memory.swap.fullAvg10Limit` | number 0–100 | `5` | Memory PSI `full avg10` limit for swap use. |
| `nixgpu.conductor.policy.ladder.vramFullFraction` | number >0–1 | `0.85` | VRAM-used fraction above which the card counts as full. |
| `nixgpu.conductor.policy.ladder.gttDeltaBytes` | unsigned int | `67108864` | GTT growth per tick below which spill is noise. |
| `nixgpu.conductor.policy.ladder.graceTicks` | unsigned int | `2` | Starved ticks before a scale-down is justified. |
| `nixgpu.conductor.policy.ladder.cooldownSecs` | unsigned int | `18` | Wait after a reclaim for freed VRAM to land. |
| `nixgpu.conductor.policy.ladder.desktopPriority` | unsigned int | `2000000` | Synthetic priority of the desktop session. |
| `nixgpu.conductor.policy.ladder.brokerPriority` | unsigned int | `1000` | Synthetic priority of the broker starvation signal. |
| `nixgpu.conductor.policy.ladder.guardGraceTicks` | positive int | `5` | Zero-reading observations before a plugin restart. |
| `nixgpu.conductor.policy.ladder.guardCooldownSecs` | unsigned int | `300` | Wait after a plugin restart before judging again. |
| `nixgpu.conductor.gpu.name` | str | `"gpu"` | Card name in the hardware inventory. |
| `nixgpu.conductor.gpu.functions` | list of submodule | `[]` | PCI functions that form the card. |
| `nixgpu.conductor.gpu.functions.*.address` | str (PCI address) | — | PCI address of the function. |
| `nixgpu.conductor.gpu.functions.*.role` | enum `video`/`audio`/`usb`/`serial`/`other` | `"other"` | What the function does on the card. |
| `nixgpu.conductor.gpu.rented` | list of submodule | `[]` | Devices outside the card the host rents out with it (they leave and return with the card), e.g. the processor's USB controller of the desk; appended to the inventory's `functions` with `rented = true`. Not on the card's own slot. |
| `nixgpu.conductor.gpu.rented.*.address` | str (PCI address) | — | PCI address of the device. |
| `nixgpu.conductor.gpu.rented.*.role` | enum `usb`/`other` | `"other"` | What the device is for. |
| `nixgpu.conductor.gpu.hostOnly` | list of str (PCI address) | `[]` | Functions that always stay with the host (e.g. the chipset's USB controller with the boot media); naming one in `functions` or `rented` is refused. |
| `nixgpu.conductor.gpu.inventoryFile` | path (read-only) | `"/etc/nixgpu/gpu-inventory.json"` | Where the rendered inventory is installed. |
| `nixgpu.conductor.instances` | attrsOf submodule | `{}` | Instances the daemon knows, keyed by name. |
| `nixgpu.conductor.instances.*.class` | enum `dev`/`desktop`/`ci`/`office` | — | cwld class of the instance. |
| `nixgpu.conductor.instances.*.guestOs` | enum `linux`/`freebsd`/`macos`/`windows` | — | Guest operating system. |
| `nixgpu.conductor.instances.*.install` | null or str | `null` | Install (disk) identity. |
| `nixgpu.conductor.instances.*.memoryMiB` | null or positive int | `null` | Fixed memory claim, when the class has one. |
| `nixgpu.conductor.instances.*.residentMiB` | null or unsigned int | `null` | Memory held while stopped or idle. |
| `nixgpu.conductor.instances.*.channel` | null or path | `"<channelDir>/<name>.sock"` | Virtio-serial channel socket path; `null` for no channel. |
| `nixgpu.conductor.tenants` | attrsOf submodule | `{}` | Host tenants of the card. |
| `nixgpu.conductor.tenants.*.ladder` | enum `gpu-desktop`/`gpu-interactive`/`gpu-besteffort` | — | The tenant's rung on the ladder. |
| `nixgpu.conductor.targets` | attrsOf submodule | `{}` | Kernels the CLI and tray can switch to. |
| `nixgpu.conductor.targets.*.label` | str | — | Tray entry text. |
| `nixgpu.conductor.targets.*.holder` | str | `""` | Label shown while the target holds the card. |
| `nixgpu.conductor.targets.*.kernel` | str | — | `host`, or the name of an instance that gets the card. |
| `nixgpu.conductor.doors` | attrsOf submodule | `{}` | Socket-activated `systemd-socket-proxyd` doors exposing the control socket under their own path and group. Each `<name>` creates `cdct-<name>.socket` and `cdct-<name>.service`. Names match `[a-zA-Z0-9_-]+`. |
| `nixgpu.conductor.doors.*.listenStream` | path | — | Host path clients connect to; absolute, and not the control socket's path or another door's. |
| `nixgpu.conductor.doors.*.user` | str | `"root"` | `SocketUser` of the door socket. |
| `nixgpu.conductor.doors.*.group` | str | — | `SocketGroup` permitted to connect. |
| `nixgpu.conductor.doors.*.mode` | str (octal mode) | `"0660"` | `SocketMode` of the door socket. |
| `nixgpu.conductor.doors.*.directoryMode` | str (octal mode) | `"0755"` | `DirectoryMode` of the socket's parent directory. |
| `nixgpu.conductor.doors.*.requiresMountsFor` | list of path | `[]` | Paths passed to `unitConfig.RequiresMountsFor` (omitted when empty). |
| `nixgpu.conductor.doors.*.description` | str | `"VM/GPU conductor door (<name>)"` | Description of the door socket unit. |
| `nixgpu.conductor.settingsFile` | path (read-only) | `"/etc/cdct/config.json"` | Where the rendered daemon configuration is installed. |

### `nixgpu.conductorTray` (Home Manager)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixgpu.conductorTray.enable` | bool | `false` | Enable the cdct-tray StatusNotifierItem applet as a desktop session service. |
| `nixgpu.conductorTray.package` | package | `packages.<system>.cdct-tray` | The cdct-tray package providing bin/cdct-tray. |
| `nixgpu.conductorTray.endpoint` | str | `"unix:/run/cdct/control.sock"` | Value exported as CDCT_ENDPOINT to reach the conductor's control socket. |
| `nixgpu.conductorTray.description` | str | `"VM/GPU conductor tray"` | Systemd user service description. |
| `nixgpu.conductorTray.after` | list of str | `[ "bar.service" ]` | Session units ordered before the tray (needs a StatusNotifierItem host such as the bar). |
| `nixgpu.conductorTray.startLimitBurst` | positive int | `20` | `startLimitBurst` passed to nixdesktop.session.services.cdct-tray. |

## Usage

A NixOS host with a single AMD card:

```nix
{
  inputs.nixgpu.url = "git+https://git.corbet.ch/corbet-nix/nixgpu-corbet-ch.git";

  outputs = { self, nixpkgs, nixgpu, ... }: {
    nixosConfigurations.host-a = nixpkgs.lib.nixosSystem {
      modules = [
        nixgpu.nixosModules.stableDevicePaths
        nixgpu.nixosModules.toolchain
        {
          nixgpu.stableDevicePaths = {
            enable = true;
            devices.gpu0 = {
              vendor = "amd";
              pciId = "0x1002";
              vramMiB = 16384;
              address = "0000:0a:00.0";
            };
          };

          nixgpu.toolchain = {
            enable = true;
            vendor = "amd";
            capabilities.compute.enable = true;
            capabilities.probes.enable = true;
          };
        }
      ];
    };
  };
}
```

A system-manager host on Arch/CachyOS needs nixarch's `packages` module
composed, because the Arch-plane modules write `nixarch.packages.*`:

```nix
{
  imports = [
    nixgpu.systemManagerModules.toolchain
    nixgpu.systemManagerModules.stableDevicePaths
  ];

  nixgpu.toolchain = {
    enable = true;
    vendor = "amd";
    capabilities.compute.enable = true;
  };

  nixgpu.stableDevicePaths = {
    enable = true;
    devices.gpu0 = { vendor = "amd"; pciId = "0x1002"; vramMiB = 16384; };
  };
}
```

Rendering the Kubernetes modules through nixidy:

```nix
{
  environment = nixidy.lib.mkEnv {
    pkgs = nixpkgs.legacyPackages.x86_64-linux;
    modules = [
      nixgpu.nixidyModules.device-tokens
      nixgpu.nixidyModules.priority-ladder
      nixgpu.nixidyModules.pressure-watcher
      nixgpu.nixidyModules.ondemand-front
      {
        nixidy.target.repository = "https://example.org/example-org/example-gitops.git";
        nixidy.target.branch = "main";

        nixgpu.deviceTokens.enable = true;

        nixgpu.priorityLadder.enable = true;

        nixgpu.pressureWatcher.enable = true;
        nixgpu.pressureWatcher.nodeSelector = { gpu = "amd"; };

        nixgpu.ondemandFront = {
          enable = true;
          caddyImage = "registry.example.org/caddy-sablier:latest";
          apps.example-gpu-app = {
            host = "gpu-app.example.org";
            upstream = "example-gpu-app.example-ns.svc.cluster.local";
            port = 8080;
            group = "example-gpu";
          };
        };
      }
    ];
  };
}
```

For Home Manager, import `nixgpu.homeManagerModules.stableDevicePaths` and set
`nixgpu.stableDevicePaths.devices`; that projection derives the typed paths
but emits no rules.

## Integration with sibling repositories

Flake inputs that are not nixpkgs:

| Input | Kind | Used for |
|---|---|---|
| `nixidy` | flake (`github:arnarg/nixidy`) | The module system the `nixidyModules` render against; also `lib.mkEnv` in `all-modules-render`. |
| `nixhost` | family flake | `nixhost.lib.probeFact`, closed over in `systemManagerModules.displaylink` to read `nixarch.packages.enable`. |

Within the family:

- No sibling `nix*` repository currently lists this repository as a flake
  input.
- `nixhost` reads this repository's `nixgpu.stableDevicePaths.devices`
  inventory through the shared `probeFact` idiom, without a flake input edge
  in either direction.
- The Arch/CachyOS plane writes options declared by the sibling `nixarch`
  repository: `nixarch.packages.pacman` and `nixarch.packages.aur` from
  `toolchain`/`evdi`/`displaylink`, and `nixarch.packages.assumeInstalled`
  from `displaylink.assumeEvdiInstalled`. Those modules expect nixarch's
  `packages` module to be composed on the host; this is a write of options,
  not a flake input.
- `displaylink` uses `probeFact` to detect whether nixarch's package
  reconciler is actually enabled, so a composed-but-disabled reconciler is
  reported rather than silently ignored.

Related documents in this repository: [CONTRACT.md](CONTRACT.md) (behaviour
contract for the arbitration modules), [studies/](studies/) (design notes),
[bench/](bench/) (a template harness for a live cluster), and the per-module
READMEs under [modules/](modules/).

## Requirements

The nixidy modules are built for a declarative GitOps cluster: manifests
rendered by nixidy and reconciled by Argo CD. They emit nixidy `applications`
objects (with `project` and, where relevant, sync-policy and Argo CD
annotations) and assume that delivery path rather than hand-applied YAML.

## Checks and tests

`nix flake check` evaluates the `checks.<system>` outputs. The repository's CI
selects checks through `.ci/ccid.toml` and runs them with `.ci/run-cached.sh`
on a shared runner; the `verify` job selects `native` and `list`, and the
manual `heavy` job selects `all-systems`.

| Check | What it verifies |
|---|---|
| `all-modules-render` | Renders all five `nixidyModules` through `nixidy.lib.mkEnv` using `examples/all/values.nix`, producing `environmentPackage`. |
| `stable-device-paths` | Evaluates `modules/stable-device-paths/options.nix`: field guards and per-bus requirements, the derived `vendors` map, generated udev rules, and the same-vendor/same-driver ambiguity refusals. |
| `evdi` | Evaluates both the NixOS and system-manager planes of `nixgpu.evdi` against stub host options and asserts the exact generated text. |
| `evdi-hot-unplug` | Applies the two carried PR #581 patches to the evdi v1.15.0 source (`-p1`) and the v1.15.1 source in the `-p2` DKMS layout, and greps the patched source for the expected removal and device-destruction code. |
| `displaylink` | Evaluates both planes against stub host options, passing the same `probeFact` the flake passes to the module, and asserts the generated dependency and unit text. |
| `conductor` | Evaluates `modules/conductor/` against stub host options and reads the rendered config, inventory, unit settings and assertions, including the socket-activated doors and their refusals. |
| `conductor-tray` | Evaluates `modules/conductor-tray/` against stub nixdesktop.session.services, checking default package wiring, custom overrides, and assertion on empty endpoint. |
| `cdct-image` | Pure evaluation of `lib.cdctImage`: the default and overridden image name and tag, and that the derivations evaluate. Nothing is built. |
| `toolchain` | Eval-time tests for `lib/resolve.nix` with fixture tables, `modules/toolchain/options.nix` against the real catalogue, and both plane backends (the Arch backend is evaluated with no `pkgs` module argument). |
| `amdgpu-device-plugin` | Evaluates `modules/amdgpu-device-plugin/default.nix` against a minimal stub covering disabled default, enabled defaults, DaemonSet labels/spec, pod spec fields, container fields, volumes, nodeSelector behavior, and custom appName/project/image rendering. |

The `bench/` directory is not part of `checks`: it is a shell harness for a
live cluster and is described in [bench/README.md](bench/README.md).

## Status

The four nixidy arbitration modules and all Level-1 host modules are
implemented and exported. `nix flake check` renders the nixidy modules from
placeholder values, which proves they evaluate and render; it does not prove
that they arbitrate correctly on real hardware. Correctness against a live
cluster is exercised by the separate `bench/` harness.

`nixgpu.conductor` is a deployment module only: the daemon software is the
`cdct` crate, fetched as its release (`packages/cdct.nix`). The module is off by default and no
configuration in this repository enables it.

A `nixosModules.kernel` module (optional dmem accounting / TTM eviction-order
patches) is listed in `flake.nix` as planned and is not an output.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
