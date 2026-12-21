# SPDX-License-Identifier: MIT OR Apache-2.0
# NixOS plane of the conductor deployment: files, accounts, the socket-activated unit pair.
# Nothing here evaluates anything unless `nixgpu.conductor.enable` is set.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.nixgpu.conductor;
  render = import ./render.nix { inherit lib; };
  configJson = pkgs.writeText "cdct-config.json" (
    builtins.toJSON (
      render.daemonConfig {
        inherit cfg;
        hostName = config.networking.hostName;
      }
    )
  );
  inventoryJson = pkgs.writeText "gpu-inventory.json" (builtins.toJSON (render.inventory cfg));

  # One socket-activated proxy pair per declared door (`nixgpu.conductor.doors.<name>`).
  doorSockets = lib.mapAttrs' (
    name: d:
    lib.nameValuePair "cdct-${name}" (
      {
        inherit (d) description;
        wantedBy = [ "sockets.target" ];
        listenStreams = [ (toString d.listenStream) ];
        socketConfig = {
          SocketUser = d.user;
          SocketGroup = d.group;
          SocketMode = d.mode;
          DirectoryMode = d.directoryMode;
          RemoveOnStop = true;
        };
      }
      // lib.optionalAttrs (d.requiresMountsFor != [ ]) {
        unitConfig.RequiresMountsFor = lib.concatStringsSep " " (map toString d.requiresMountsFor);
      }
    )
  ) cfg.doors;
  doorServices = lib.mapAttrs' (
    name: d:
    lib.nameValuePair "cdct-${name}" {
      description = "${d.description}: proxies to the conductor's socket";
      requires = [
        "cdct-${name}.socket"
        "cdct.socket"
      ];
      after = [
        "cdct-${name}.socket"
        "cdct.socket"
      ];
      serviceConfig = {
        ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${toString cfg.socket.path}";
        DynamicUser = true;
        SupplementaryGroups = [ cfg.group ];
        PrivateNetwork = true;
        NoNewPrivileges = true;
      };
    }
  ) cfg.doors;
in
{
  config = lib.mkIf cfg.enable {
    assertions = map (message: {
      assertion = false;
      inherit message;
    }) (render.problems cfg);

    environment.etc."cdct/config.json".source = configJson;
    environment.etc."nixgpu/gpu-inventory.json".source = inventoryJson;
    environment.systemPackages = [
      cfg.package
    ]
    ++ lib.optional (cfg.trayPackage != null) cfg.trayPackage;

    users.groups.${cfg.group} = { };
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      description = "VM/GPU conductor";
    };

    # Socket activation: systemd owns the control socket (group-restricted), so a client connecting
    # starts the daemon and the daemon never needs to be root to bind it. The per-instance channel
    # sockets are bound by the daemon itself into the same group.
    systemd.sockets = doorSockets // {
      cdct = {
        description = "VM/GPU conductor control socket";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ (toString cfg.socket.path) ];
        socketConfig = {
          SocketUser = cfg.user;
          SocketGroup = cfg.group;
          SocketMode = cfg.socket.mode;
          DirectoryMode = "0750";
          RemoveOnStop = true;
        };
      };
    };

    systemd.services = doorServices // {
      cdct = {
        description = "VM/GPU conductor (decides who gets RAM and the GPU; never executes)";
        requires = [ "cdct.socket" ];
        after = [ "cdct.socket" ];
        environment.CDCT_CONFIG = toString cfg.settingsFile;
        serviceConfig = {
          ExecStart = "${lib.getExe cfg.package} serve";
          User = cfg.user;
          Group = cfg.group;
          # The sockets the daemon binds itself (channels) must come out group-accessible.
          UMask = "0007";
          StateDirectory = lib.removePrefix "/var/lib/" (toString cfg.stateDir);
          StateDirectoryMode = "0750";
          RuntimeDirectory = "cdct";
          RuntimeDirectoryPreserve = "yes";
          Restart = "on-failure";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = [ "AF_UNIX" ];
          RestrictNamespaces = true;
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          SystemCallArchitectures = "native";
          CapabilityBoundingSet = "";
        };
      };
    };

    systemd.tmpfiles.rules = [
      "d ${toString cfg.channelDir} 0770 ${cfg.user} ${cfg.group} - -"
    ];
  };
}
