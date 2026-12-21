# SPDX-License-Identifier: MIT OR Apache-2.0
# conductor — the DEPLOYMENT of `cdct`, the VM/GPU conductor, and the GPU device inventory it (and
# the OS driver `clnx`) read as a declared fact.
#
# SCOPE: this module deploys; the software lives in the `cdct` repository. It
# renders three things from options: the daemon's configuration (policy, instances, targets), the
# GPU inventory file, and the unit pair (socket + service). Everything is OFF until a host sets
# `nixgpu.conductor.enable`, and no host sets it yet. The existing `pressure-watcher` module is
# untouched; the switch-over to the conductor is a later, separate step.
#
# HARD RULES the options encode:
#   - the GPU belongs to ONE kernel at a time; the module declares which PCI functions form the card,
#     never IOMMU groups (firmware decides them, `clnx` reads them live);
#   - admission gates RAM and PSI only, never CPU: the policy has no CPU knob to set;
#   - RAM short means wait or decline: nothing is displaced for RAM; swap may cover a bounded gap
#     only while memory PSI is calm.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.nixgpu.conductor;

  pciAddress = types.strMatching "[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\\.[0-7]";
  octalMode = types.strMatching "0[0-7]{3}";
  percent = types.addCheck (types.either types.int types.float) (x: x >= 0 && x <= 100) // {
    description = "number between 0 and 100";
  };
  fraction = types.addCheck (types.either types.int types.float) (x: x > 0 && x <= 1) // {
    description = "number above 0 and up to 1";
  };

  channelOf = name: "${cfg.channelDir}/${name}.sock";

  # A door: a socket-activated proxy that exposes the conductor socket under its own path and group.
  doorType =
    { name, ... }:
    {
      options = {
        listenStream = mkOption {
          type = types.path;
          example = "/run/example-seat/cdct/control.sock";
          description = "Host path of the proxied Unix socket clients connect to.";
        };
        user = mkOption {
          type = types.str;
          default = "root";
          description = "SocketUser owning the door socket.";
        };
        group = mkOption {
          type = types.str;
          example = "users";
          description = "SocketGroup permitted to connect to the door socket.";
        };
        mode = mkOption {
          type = octalMode;
          default = "0660";
          description = "SocketMode for the door socket.";
        };
        directoryMode = mkOption {
          type = octalMode;
          default = "0755";
          description = "DirectoryMode for the socket parent directory.";
        };
        requiresMountsFor = mkOption {
          type = types.listOf types.path;
          default = [ ];
          description = "Paths passed to `unitConfig.RequiresMountsFor` (omitted when empty).";
        };
        description = mkOption {
          type = types.str;
          default = "VM/GPU conductor door (${name})";
          description = "Systemd unit description for the door socket (the proxy service appends \": proxies to the conductor's socket\").";
        };
      };
    };

  functionType = types.submodule {
    options = {
      address = mkOption {
        type = pciAddress;
        example = "0000:0a:00.0";
        description = "PCI address of this function (domain:bus:device.function, lower case).";
      };
      role = mkOption {
        type = types.enum [
          "video"
          "audio"
          "usb"
          "serial"
          "other"
        ];
        default = "other";
        description = "What this function does on the card. Exactly one function is `video`.";
      };
    };
  };

  instanceType =
    { name, ... }:
    {
      options = {
        class = mkOption {
          type = types.enum [
            "dev"
            "desktop"
            "ci"
            "office"
          ];
          description = "The cwld class of the instance.";
        };
        guestOs = mkOption {
          type = types.enum [
            "linux"
            "freebsd"
            "macos"
            "windows"
          ];
          description = "The guest operating system.";
        };
        install = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "The install (disk) identity; two profiles of one install never run together.";
        };
        memoryMiB = mkOption {
          type = types.nullOr types.ints.positive;
          default = null;
          description = "The fixed memory claim, when the class has one.";
        };
        residentMiB = mkOption {
          type = types.nullOr types.ints.unsigned;
          default = null;
          description = "The memory it holds while stopped or idle, when known.";
        };
        channel = mkOption {
          type = types.nullOr types.path;
          default = channelOf name;
          defaultText = lib.literalExpression ''"''${config.nixgpu.conductor.channelDir}/<name>.sock"'';
          description = ''
            Host path of this guest's virtio-serial channel socket. The daemon listens here; the
            hypervisor connects (nixvm renders the same path into the domain). The channel itself
            identifies the instance, so no credential travels. null: no channel.
          '';
        };
      };
    };

  targetType = types.submodule {
    options = {
      label = mkOption {
        type = types.str;
        example = "Boot Windows";
        description = "The tray entry text.";
      };
      holder = mkOption {
        type = types.str;
        default = "";
        description = "The label shown while this kernel holds the card; empty means the target's name.";
      };
      kernel = mkOption {
        type = types.str;
        example = "windows-desktop";
        description = "`host`, or the name of a declared instance whose guest kernel gets the card.";
      };
    };
  };
in
{
  options.nixgpu.conductor = {
    enable = mkEnableOption "the cdct conductor daemon (socket-activated), its policy and the GPU inventory";

    package = mkOption {
      type = types.package;
      defaultText = lib.literalExpression "the flake's packages.<system>.cdct";
      description = "The cdct package (daemon + CLI). Set by the flake's module wrapper.";
    };

    trayPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      defaultText = lib.literalExpression "null (the flake wrapper offers packages.<system>.cdct-tray)";
      description = ''
        The optional tray client. Installed into the system profile when set; the tray is a
        per-user GUI program, so starting it belongs to the desktop session, not to this module.
      '';
    };

    user = mkOption {
      type = types.str;
      default = "cdct";
      description = "The unprivileged account the daemon runs as.";
    };

    group = mkOption {
      type = types.str;
      default = "cdct";
      description = ''
        The group that may talk to the daemon: it owns the control socket and the channel sockets.
        Add the people (and the hypervisor's account, for the channels) to it.
      '';
    };

    socket = {
      path = mkOption {
        type = types.path;
        default = "/run/cdct/control.sock";
        description = "The local control socket (socket-activated by systemd).";
      };
      mode = mkOption {
        type = octalMode;
        default = "0660";
        description = "Mode of every socket: group access, nothing for others.";
      };
    };

    stateDir = mkOption {
      type = types.path;
      default = "/var/lib/cdct";
      description = "The daemon's state directory (systemd StateDirectory); holds the holder table.";
    };

    channelDir = mkOption {
      type = types.path;
      default = "/run/cdct/channels";
      description = "Directory of the per-instance virtio-serial channel sockets the daemon listens on.";
    };

    policy = {
      memory = {
        gpuVmClaimMiB = mkOption {
          type = types.ints.positive;
          default = 24 * 1024;
          description = "The fixed RAM claim of every GPU VM, in MiB.";
        };
        swap = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether swap may cover a shortfall at all.";
          };
          maxGapMiB = mkOption {
            type = types.ints.unsigned;
            default = 8 * 1024;
            description = "The largest gap swap may cover, in MiB. Beyond it the switch waits or is declined.";
          };
          someAvg10Limit = mkOption {
            type = percent;
            default = 10;
            description = "Memory PSI `some avg10` (percent) at or below which swap is acceptable.";
          };
          fullAvg10Limit = mkOption {
            type = percent;
            default = 5;
            description = "Memory PSI `full avg10` (percent) at or below which swap is acceptable.";
          };
        };
      };
      ladder = {
        vramFullFraction = mkOption {
          type = fraction;
          default = 0.85;
          description = "The VRAM-used fraction above which the card counts as full.";
        };
        gttDeltaBytes = mkOption {
          type = types.ints.unsigned;
          default = 64 * 1024 * 1024;
          description = "GTT growth per tick below which spill is noise.";
        };
        graceTicks = mkOption {
          type = types.ints.unsigned;
          default = 2;
          description = "Ticks a tenant must stay starved before it justifies a scale-down.";
        };
        cooldownSecs = mkOption {
          type = types.ints.unsigned;
          default = 18;
          description = "How long after a reclaim the ladder waits for the freed VRAM to land.";
        };
        desktopPriority = mkOption {
          type = types.ints.unsigned;
          default = 2000000;
          description = "The synthetic priority of the desktop session; above the top ladder rung.";
        };
        brokerPriority = mkOption {
          type = types.ints.unsigned;
          default = 1000;
          description = "The synthetic priority of the broker model-load starvation signal.";
        };
        guardGraceTicks = mkOption {
          type = types.ints.positive;
          default = 5;
          description = ''
            Observations in a row in which a guarded device-plugin resource reads zero while the
            plugin runs before the plugin is restarted (a lost registration).
          '';
        };
        guardCooldownSecs = mkOption {
          type = types.ints.unsigned;
          default = 300;
          description = "How long after a device-plugin restart the guard waits before it judges again.";
        };
      };
    };

    gpu = {
      name = mkOption {
        type = types.str;
        default = "gpu";
        description = "The card's name in the hardware inventory (never an address); events carry it.";
      };
      functions = mkOption {
        type = types.listOf functionType;
        default = [ ];
        example = lib.literalExpression ''
          [
            { address = "0000:0a:00.0"; role = "video"; }
            { address = "0000:0a:00.1"; role = "audio"; }
          ]
        '';
        description = ''
          The PCI functions that form the GPU, as a declared fact. Passthrough hands over exactly
          these and refuses if the live IOMMU group holds anything else. IOMMU groups are NOT
          declared: firmware decides them and `clnx` reads them live.
        '';
      };
      rented = mkOption {
        type = types.listOf (
          types.submodule {
            options = {
              address = mkOption {
                type = pciAddress;
                example = "0000:0c:00.3";
                description = "PCI address of the device (domain:bus:device.function, lower case).";
              };
              role = mkOption {
                type = types.enum [
                  "usb"
                  "other"
                ];
                default = "other";
                description = "What the device is for (`usb`: the controller the desk's keyboard and mouse arrive on).";
              };
            };
          }
        );
        default = [ ];
        example = lib.literalExpression ''[ { address = "0000:0c:00.3"; role = "usb"; } ]'';
        description = ''
          Devices outside the card that the host rents out to whichever guest holds the card: they
          leave the host with the card and come back with it (for example the processor's USB
          controller the desk's keyboard and mouse hang on). Each is handed over like a function of
          the card (the live IOMMU group is read the same way) and is function 0 in the guest when
          its own slot's function 0 is not passed. A device the host needs is in `hostOnly`.
        '';
      };
      hostOnly = mkOption {
        type = types.listOf pciAddress;
        default = [ ];
        example = [ "0000:01:00.0" ];
        description = ''
          PCI functions that always stay with the host (for example the chipset's USB controller
          with the boot media): naming one in `functions` or `rented` is refused at evaluation.
        '';
      };
      inventoryFile = mkOption {
        type = types.path;
        readOnly = true;
        default = "/etc/nixgpu/gpu-inventory.json";
        description = "Where the rendered inventory is installed; cdct and clnx read it from here.";
      };
    };

    instances = mkOption {
      type = types.attrsOf (types.submodule instanceType);
      default = { };
      description = ''
        The instances the daemon knows (name = instance identifier shared with cwld and the
        drivers). Concrete instances are our private data and are declared per host, not here.
      '';
    };

    doors = mkOption {
      type = types.attrsOf (types.submodule doorType);
      default = { };
      description = ''
        Optional socket-activated `systemd-socket-proxyd` doors exposing the conductor's control
        socket to a container or unprivileged seat under a separate socket path and group.
        Each entry `<name>` creates `cdct-<name>.socket` and `cdct-<name>.service`.
      '';
    };

    tenants = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.ladder = mkOption {
            type = types.enum [
              "gpu-desktop"
              "gpu-interactive"
              "gpu-besteffort"
            ];
            description = "The tenant's rung on the GPU ladder.";
          };
        }
      );
      default = { };
      example = lib.literalExpression ''
        {
          desktop-session.ladder = "gpu-desktop";
          "serving/model-server".ladder = "gpu-interactive";
        }
      '';
      description = ''
        The host tenants of the card (name = the tenant's name in the platform: a desktop
        session, or `namespace/name` of a GPU workload). While the host kernel holds the card
        they are observed as running, so a guest switch stops each of them (lowest rung first)
        and the switch back restores exactly the ones it displaced. A tenant the runtime reads
        at zero replicas holds nothing and is skipped. Concrete tenants are host data.
      '';
    };

    targets = mkOption {
      type = types.attrsOf targetType;
      default = { };
      description = "The kernels the CLI names and the tray offers (`cdct switch <name>`).";
    };

    settingsFile = mkOption {
      type = types.path;
      readOnly = true;
      default = "/etc/cdct/config.json";
      description = "Where the rendered daemon configuration is installed.";
    };
  };
}
