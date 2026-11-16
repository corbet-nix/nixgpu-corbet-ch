# SPDX-License-Identifier: MIT OR Apache-2.0
# packages/cdct.nix — the conductor (`cdct`: daemon + CLI) and, with `withTray`, its tray client
# (`cdct-tray`), built from the crate's forge git source with the house Rust packaging approach:
# `rustPlatform.buildRustPackage` over the committed Cargo.lock (no hand-kept cargoHash).
#
# `src` is the crate's source tree, passed in by flake.nix from a locked, non-flake input, so the
# revision that is built is pinned in flake.lock and moves only with `nix flake update cdct-src`.
# The crate's own git dependencies (cdrv) are fetched by the lock file's pinned revision through
# `allowBuiltinFetchGit`, which needs no second hash to keep in step with Cargo.lock.
{
  lib,
  rustPlatform,
  pkg-config,
  gtk3,
  libayatana-appindicator,
  xdotool,
  wayland,
  libxkbcommon,
  src,
  withTray ? false,
}:
let
  manifest = lib.importTOML "${src}/Cargo.toml";
in
rustPlatform.buildRustPackage {
  pname = if withTray then "cdct-tray" else "cdct";
  inherit (manifest.package) version;
  inherit src;

  cargoLock = {
    lockFile = "${src}/Cargo.lock";
    allowBuiltinFetchGit = true;
  };

  # The daemon and CLI carry no GUI dependency; the tray is the separate, feature-gated binary.
  buildNoDefaultFeatures = false;
  buildFeatures = lib.optional withTray "tray";
  nativeBuildInputs = lib.optional withTray pkg-config;
  buildInputs = lib.optionals withTray [
    gtk3
    libayatana-appindicator
    xdotool
  ];

  # winit opens the Wayland client and xkbcommon libraries at run time (dlopen), so they go on the
  # tray's RUNPATH; without them it exits with `NoWaylandLib` in a Wayland session.
  postFixup = lib.optionalString withTray ''
    patchelf --add-rpath ${
      lib.makeLibraryPath [
        wayland
        libxkbcommon
      ]
    } $out/bin/cdct-tray
  '';

  # The crate's tests run in its own CI (and the daemon test binds sockets, which the build sandbox
  # may refuse); the package build only has to prove the source compiles from its lock file.
  doCheck = false;

  meta = {
    description = "The VM/GPU conductor: decides who gets RAM and the one exclusive GPU, by priority; never executes";
    homepage = "https://git.corbet.ch/corbet-infra/cdct";
    license = lib.licenses.lgpl3Only;
    mainProgram = if withTray then "cdct-tray" else "cdct";
    platforms = lib.platforms.linux;
  };
}
