# SPDX-License-Identifier: MIT OR Apache-2.0
# Home Manager implementation of nixgpu.conductorTray.
#
# This module writes `nixdesktop.session.services.cdct-tray` and therefore expects
# `nixdesktop`'s session module to be composed in the same Home Manager evaluation (the same
# unconditional cross-namespace write pattern used by `systemManagerModules.{toolchain,evdi,displaylink}`
# for `nixarch.packages.*`, with no flake input edge).
{
  lib,
  config,
  ...
}:
let
  cfg = config.nixgpu.conductorTray;
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.endpoint != "";
        message = "nixgpu.conductorTray.endpoint must be non-empty";
      }
    ];

    home.packages = [ cfg.package ];

    nixdesktop.session.services.cdct-tray = {
      command = "${cfg.package}/bin/cdct-tray";
      description = cfg.description;
      environment.CDCT_ENDPOINT = cfg.endpoint;
      after = cfg.after;
      startLimitBurst = cfg.startLimitBurst;
    };
  };
}
