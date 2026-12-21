# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates modules/conductor-tray/ against stub nixdesktop.session.services.
{ pkgs, conductorTray }:
let
  lib = pkgs.lib;

  # Stub that provides the nixdesktop.session.services attribute we write to.
  stubs =
    { lib, ... }:
    {
      options = {
        assertions = lib.mkOption {
          type = lib.types.listOf lib.types.anything;
          default = [ ];
        };
        nixdesktop.session.services = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        home = {
          packages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [ ];
          };
        };
      };
    };

  # Evaluate with optional extra settings.
  eval =
    extra:
    (lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        stubs
        conductorTray
        extra
      ];
    }).config;

  # Test cases
  cases = {
    # Disabled by default: home.packages is empty, nixdesktop.session.services is empty, assertions is empty
    "disabled by default: no unit, no package, no assertion" =
      let
        result = eval { };
      in
      result.home.packages == [ ]
      && result.nixdesktop.session.services == { }
      && result.assertions == [ ];

    # Default package wiring (without override)
    "default package pname is cdct-tray" =
      let
        # Set enable=true without overriding package
        result = eval { nixgpu.conductorTray.enable = true; };
      in
      result.nixgpu.conductorTray.package.pname == "cdct-tray";

    # Enabled with package = pkgs.hello
    "enabled with pkgs.hello: no failing assertions" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      builtins.length (lib.filter (a: !a.assertion) result.assertions) == 0;

    "enabled with pkgs.hello: home.packages gets hello" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.home.packages == [ pkgs.hello ];

    "enabled with pkgs.hello: command is correct" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.nixdesktop.session.services.cdct-tray.command == "${pkgs.hello}/bin/cdct-tray";

    "enabled with pkgs.hello: description is default" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.nixdesktop.session.services.cdct-tray.description == "VM/GPU conductor tray";

    "enabled with pkgs.hello: environment CDCT_ENDPOINT is default" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.nixdesktop.session.services.cdct-tray.environment.CDCT_ENDPOINT
      == "unix:/run/cdct/control.sock";

    "enabled with pkgs.hello: after is default" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.nixdesktop.session.services.cdct-tray.after == [ "bar.service" ];

    "enabled with pkgs.hello: startLimitBurst is default" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
        };
      in
      result.nixdesktop.session.services.cdct-tray.startLimitBurst == 20;

    # Custom overrides
    "custom overrides propagate verbatim" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
          nixgpu.conductorTray.endpoint = "unix:/home/.cdct/control.sock";
          nixgpu.conductorTray.description = "Custom tray";
          nixgpu.conductorTray.after = [ "panel.service" ];
          nixgpu.conductorTray.startLimitBurst = 5;
        };
      in
      result.nixdesktop.session.services.cdct-tray.environment.CDCT_ENDPOINT
      == "unix:/home/.cdct/control.sock"
      && result.nixdesktop.session.services.cdct-tray.description == "Custom tray"
      && result.nixdesktop.session.services.cdct-tray.after == [ "panel.service" ]
      && result.nixdesktop.session.services.cdct-tray.startLimitBurst == 5;

    # Empty endpoint fails assertion
    "empty endpoint fails assertion" =
      let
        result = eval {
          nixgpu.conductorTray.enable = true;
          nixgpu.conductorTray.package = pkgs.hello;
          nixgpu.conductorTray.endpoint = "";
        };
        failing = lib.filter (a: !a.assertion) result.assertions;
      in
      builtins.length failing > 0
      && lib.any (a: lib.hasInfix "nixgpu.conductorTray.endpoint" a.message) failing;
  };

  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) cases);
in
pkgs.runCommand "nixgpu-conductor-tray-ok" { } (
  if failed == [ ] then
    ''echo "conductor-tray checks passed" > $out''
  else
    ''
      echo "conductor-tray checks FAILED:" >&2
      ${lib.concatMapStringsSep "\n" (n: "echo ' - ${n}' >&2") failed}
      exit 1
    ''
)
