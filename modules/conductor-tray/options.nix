# SPDX-License-Identifier: MIT OR Apache-2.0
# Conductor tray options for the cdct-tray StatusNotifierItem applet as a desktop session service.
{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.nixgpu.conductorTray;
in
{
  options.nixgpu.conductorTray = {
    enable = mkEnableOption "the cdct-tray StatusNotifierItem applet as a desktop session service";

    package = mkOption {
      type = types.package;
      defaultText = lib.literalExpression "the flake's packages.<system>.cdct-tray";
      description = ''
        The cdct-tray package providing bin/cdct-tray. Defaulted by the flake module wrapper; overridable by the consumer.
      '';
    };

    endpoint = mkOption {
      type = types.str;
      default = "unix:/run/cdct/control.sock";
      example = "unix:/home/.cdct/control.sock";
      description = "Value exported as CDCT_ENDPOINT to reach the conductor's control socket (or a proxied door socket).";
    };

    description = mkOption {
      type = types.str;
      default = "VM/GPU conductor tray";
      description = "Systemd user service description.";
    };

    after = mkOption {
      type = types.listOf types.str;
      default = [ "bar.service" ];
      description = "Session units ordered before the tray (needs a StatusNotifierItem host such as the bar).";
    };

    startLimitBurst = mkOption {
      type = types.ints.positive;
      default = 20;
      description = "startLimitBurst passed to nixdesktop.session.services.cdct-tray.";
    };
  };
}
