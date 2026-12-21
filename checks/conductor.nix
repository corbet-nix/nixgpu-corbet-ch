# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates modules/conductor/ against stub host options and reads the RESULTING VALUES (the
# rendered config, the inventory, the unit settings, the assertions) -- never "evaluation succeeded".
# A deployment module that renders the wrong policy still evaluates; this is what catches it.
{ pkgs, conductor }:
let
  lib = pkgs.lib;

  stub =
    { lib, ... }:
    {
      options = {
        assertions = lib.mkOption {
          type = lib.types.listOf lib.types.anything;
          default = [ ];
        };
        networking.hostName = lib.mkOption {
          type = lib.types.str;
          default = "testhost";
        };
        environment.etc = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        environment.systemPackages = lib.mkOption {
          type = lib.types.listOf lib.types.anything;
          default = [ ];
        };
        users.users = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        users.groups = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        systemd.sockets = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        systemd.services = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        systemd.tmpfiles.rules = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        systemd.package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.hello;
        };
      };
    };

  evalWith =
    extra:
    (lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        stub
        conductor
        { nixgpu.conductor.package = pkgs.hello; }
        extra
      ];
    }).config;

  good = {
    nixgpu.conductor = {
      enable = true;
      gpu.name = "rx6800";
      gpu.functions = [
        {
          address = "0000:0a:00.1";
          role = "audio";
        }
        {
          address = "0000:0a:00.0";
          role = "video";
        }
      ];
      instances.windows-desktop = {
        class = "desktop";
        guestOs = "windows";
        install = "windows";
        memoryMiB = 24576;
      };
      targets.windows = {
        label = "Boot Windows";
        kernel = "windows-desktop";
        holder = "Windows";
      };
      targets.linux = {
        label = "Back to Linux";
        kernel = "host";
      };
      tenants.desktop-session.ladder = "gpu-desktop";
      tenants."serving/model-server".ladder = "gpu-interactive";
      policy.memory.swap.maxGapMiB = 4096;
      policy.ladder.graceTicks = 3;
      policy.ladder.guardGraceTicks = 4;
    };
  };

  on = evalWith good;
  off = evalWith { };
  cfgJson = builtins.fromJSON on.environment.etc."cdct/config.json".source.text;
  invJson = builtins.fromJSON on.environment.etc."nixgpu/gpu-inventory.json".source.text;
  failing = extra: lib.filter (a: !a.assertion) (evalWith extra).assertions;
  bad = patch: failing (lib.recursiveUpdate good patch);

  # The same good host with a set of doors declared.
  withDoors = doors: evalWith (lib.recursiveUpdate good { nixgpu.conductor.doors = doors; });
  # The refusal must carry the message that names the wrong door option, not just any assertion.
  refusedWith = patch: fragment: lib.any (a: lib.hasInfix fragment a.message) (bad patch);
  doorOn = withDoors {
    desktop = {
      listenStream = "/run/seat/.cdct/control.sock";
      group = "seat";
      requiresMountsFor = [ "/var/lib/seat" ];
      description = "VM/GPU conductor door for seat";
    };
  };
  doorBare = withDoors {
    plain = {
      listenStream = "/run/plain/control.sock";
      group = "users";
    };
  };
  doorSock = doorOn.systemd.sockets.cdct-desktop;
  doorSvc = doorOn.systemd.services.cdct-desktop;

  cases = {
    "off by default: no unit, no file, no assertion" =
      off.systemd.services == { }
      && off.systemd.sockets == { }
      && off.environment.etc == { }
      && off.assertions == [ ];
    "a good config raises no assertion" = failing good == [ ];
    "socket is group-restricted and activated" =
      on.systemd.sockets.cdct.socketConfig.SocketMode == "0660"
      && on.systemd.sockets.cdct.socketConfig.SocketGroup == "cdct"
      && on.systemd.sockets.cdct.listenStreams == [ "/run/cdct/control.sock" ];
    "service is bound to the socket and gets the config" =
      on.systemd.services.cdct.requires == [ "cdct.socket" ]
      && on.systemd.services.cdct.environment.CDCT_CONFIG == "/etc/cdct/config.json";
    "service has a state directory" = on.systemd.services.cdct.serviceConfig.StateDirectory == "cdct";
    "mode is rendered as the number 0o660" = cfgJson.socket_mode == 432;
    "state path derives from stateDir" = cfgJson.state == "/var/lib/cdct/holders.json";
    "policy: RAM claim and swap" =
      cfgJson.policy.memory.gpu_vm_claim_mib == 24576
      && cfgJson.policy.memory.swap.max_gap_mib == 4096
      && cfgJson.policy.memory.swap.enabled == true;
    "policy: ladder" = cfgJson.policy.gpu.grace_ticks == 3 && cfgJson.policy.gpu.cooldown_secs == 18;
    "policy: the guard's grace and cooldown" =
      cfgJson.policy.gpu.guard_grace_ticks == 4 && cfgJson.policy.gpu.guard_cooldown_secs == 300;
    "policy has no CPU knob (admission gates RAM and PSI only)" =
      !(lib.any (n: lib.hasInfix "cpu" n) (
        lib.attrNames cfgJson.policy.memory ++ lib.attrNames cfgJson.policy.gpu
      ));
    "instance channel defaults under channelDir" =
      (lib.head cfgJson.instances).channel == "/run/cdct/channels/windows-desktop.sock";
    "instance carries class and guest os" =
      (lib.head cfgJson.instances).class == "desktop"
      && (lib.head cfgJson.instances).guest_os == "windows";
    "targets name their kernel" =
      lib.any (t: t.name == "windows" && t.kernel == { guest = "windows-desktop"; }) cfgJson.targets
      && lib.any (t: t.name == "linux" && t.kernel == "host") cfgJson.targets;
    "inventory is sorted and names the card" =
      invJson.name == "rx6800"
      &&
        map (f: f.address) invJson.functions == [
          "0000:0a:00.0"
          "0000:0a:00.1"
        ];
    "a rented device follows the card's functions in the inventory, marked" =
      let
        inv =
          builtins.fromJSON
            (evalWith (
              lib.recursiveUpdate good {
                nixgpu.conductor.gpu.rented = [
                  {
                    address = "0000:0c:00.3";
                    role = "usb";
                  }
                ];
                nixgpu.conductor.gpu.hostOnly = [ "0000:01:00.0" ];
              }
            )).environment.etc."nixgpu/gpu-inventory.json".source.text;
      in
      map (f: f.address) inv.functions == [
        "0000:0a:00.0"
        "0000:0a:00.1"
        "0000:0c:00.3"
      ]
      && (lib.last inv.functions).rented
      && (lib.last inv.functions).role == "usb"
      && !((lib.head inv.functions) ? rented);
    "a host-only device as a rented one is refused" =
      bad {
        nixgpu.conductor.gpu = {
          rented = [
            {
              address = "0000:01:00.0";
              role = "usb";
            }
          ];
          hostOnly = [ "0000:01:00.0" ];
        };
      } != [ ];
    "a host-only device as a card function is refused" =
      bad { nixgpu.conductor.gpu.hostOnly = [ "0000:0a:00.1" ]; } != [ ];
    "a rented function of the card's own slot is refused" =
      bad {
        nixgpu.conductor.gpu.rented = [
          {
            address = "0000:0a:00.2";
            role = "usb";
          }
        ];
      } != [ ];
    "a rented device named twice is refused" =
      bad {
        nixgpu.conductor.gpu.rented = [
          {
            address = "0000:0c:00.3";
            role = "usb";
          }
          {
            address = "0000:0c:00.3";
            role = "usb";
          }
        ];
      } != [ ];
    "gpu_device in the config is the inventory name" = cfgJson.gpu_device == "rx6800";
    "tenants carry their name and ladder rung" =
      lib.any (t: t.id == "desktop-session" && t.ladder == "gpu-desktop") cfgJson.tenants
      && lib.any (t: t.id == "serving/model-server" && t.ladder == "gpu-interactive") cfgJson.tenants;
    "no tenant is declared by default" =
      (builtins.fromJSON
        (evalWith (lib.recursiveUpdate good { nixgpu.conductor.tenants = lib.mkForce { }; }))
        .environment.etc."cdct/config.json".source.text
      ).tenants == [ ];
    "empty GPU inventory is refused" = bad { nixgpu.conductor.gpu.functions = lib.mkForce [ ]; } != [ ];
    "two video functions are refused" =
      bad {
        nixgpu.conductor.gpu.functions = lib.mkForce [
          {
            address = "0000:0a:00.0";
            role = "video";
          }
          {
            address = "0000:0a:00.1";
            role = "video";
          }
        ];
      } != [ ];
    "functions of two slots are refused" =
      bad {
        nixgpu.conductor.gpu.functions = lib.mkForce [
          {
            address = "0000:0a:00.0";
            role = "video";
          }
          {
            address = "0000:0b:00.1";
            role = "audio";
          }
        ];
      } != [ ];
    "a target naming an unknown instance is refused" =
      bad {
        nixgpu.conductor.targets.mac = {
          label = "Boot macOS";
          kernel = "nope";
        };
      } != [ ];
    "a desktop instance with another RAM claim is refused" =
      bad { nixgpu.conductor.instances.windows-desktop.memoryMiB = 16384; } != [ ];
    "swap some below full is refused" =
      bad { nixgpu.conductor.policy.memory.swap.someAvg10Limit = 1; } != [ ];
    "stateDir outside /var/lib is refused" = bad { nixgpu.conductor.stateDir = "/srv/cdct"; } != [ ];
    "no door by default: only the control socket and service" =
      lib.attrNames on.systemd.sockets == [ "cdct" ] && lib.attrNames on.systemd.services == [ "cdct" ];
    "a declared door renders a socket unit" =
      doorSock.listenStreams == [ "/run/seat/.cdct/control.sock" ]
      && doorSock.wantedBy == [ "sockets.target" ]
      && doorSock.unitConfig.RequiresMountsFor == "/var/lib/seat"
      && doorSock.socketConfig.SocketUser == "root"
      && doorSock.socketConfig.SocketGroup == "seat"
      && doorSock.socketConfig.SocketMode == "0660"
      && doorSock.socketConfig.DirectoryMode == "0755"
      && doorSock.socketConfig.RemoveOnStop == true;
    "a declared door renders a proxy service" =
      doorSvc.requires == [
        "cdct-desktop.socket"
        "cdct.socket"
      ]
      &&
        doorSvc.after == [
          "cdct-desktop.socket"
          "cdct.socket"
        ]
      && doorSvc.serviceConfig.DynamicUser == true
      && doorSvc.serviceConfig.SupplementaryGroups == [ "cdct" ]
      && doorSvc.serviceConfig.PrivateNetwork == true
      && doorSvc.serviceConfig.NoNewPrivileges == true
      && lib.hasSuffix "/lib/systemd/systemd-socket-proxyd /run/cdct/control.sock" doorSvc.serviceConfig.ExecStart
      && doorSvc.description == "VM/GPU conductor door for seat: proxies to the conductor's socket";
    "a door without requiresMountsFor omits RequiresMountsFor" =
      !(lib.hasAttrByPath [ "unitConfig" "RequiresMountsFor" ] doorBare.systemd.sockets.cdct-plain);
    "a door whose listenStream is the control socket is refused" = refusedWith {
      nixgpu.conductor.doors.loop = {
        listenStream = "/run/cdct/control.sock";
        group = "users";
      };
    } "collides with nixgpu.conductor.socket.path";
    "two doors on one listenStream are refused" = refusedWith {
      nixgpu.conductor.doors = {
        a = {
          listenStream = "/run/shared/control.sock";
          group = "users";
        };
        b = {
          listenStream = "/run/shared/control.sock";
          group = "users";
        };
      };
    } "doors share a listenStream socket path";
    "a door with an invalid name is refused" = refusedWith {
      nixgpu.conductor.doors."bad.name" = {
        listenStream = "/run/bad/control.sock";
        group = "users";
      };
    } "door name must match";
  };

  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) cases);
in
pkgs.runCommand "nixgpu-conductor-check" { } (
  if failed == [ ] then
    ''echo "${toString (lib.length (lib.attrNames cases))} conductor checks passed" > $out''
  else
    ''
      echo "conductor checks FAILED:" >&2
      ${lib.concatMapStringsSep "\n" (n: "echo ' - ${n}' >&2") failed}
      exit 1
    ''
)
