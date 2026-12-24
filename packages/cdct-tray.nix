# SPDX-License-Identifier: MIT OR Apache-2.0
# packages/cdct-tray.nix: the conductor's tray client (`cdct-tray`), the released glibc build of the chqv repository, fetched by version and checksum.
# Nothing is compiled here. The binary is dynamic (it cannot be static: winit opens the Wayland and xkbcommon libraries at run time), so the loader and
# the libraries it names are fitted to this store by autoPatchelf, which is the one change made to the released file.
#
# TO MOVE TO A NEW RELEASE: change `version` and `hash` here and in packages/cdct.nix together (SRI of the SHA256SUMS line, see there).
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  wayland,
  libxkbcommon,
}:
let
  version = "0.2.0";
in
stdenv.mkDerivation {
  pname = "cdct-tray";
  inherit version;

  src = fetchurl {
    url = "https://git.corbet.ch/api/packages/corbet-infra/generic/cdct/${version}/cdct-tray-v${version}-x86_64-unknown-linux-gnu";
    hash = "sha256-JMZj+OSULjfa+gYXrKb+EOCtzeytUL7O0woREoN0bxw=";
  };

  dontUnpack = true;
  dontBuild = true;
  dontStrip = true;

  nativeBuildInputs = [ autoPatchelfHook ];
  # the C runtime libraries the file names (libgcc_s)
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/cdct-tray
    runHook postInstall
  '';

  # winit opens the Wayland client and xkbcommon libraries at run time (dlopen), so autoPatchelf puts them on the tray's RUNPATH too; without them it exits
  # with `NoWaylandLib` in a Wayland session.
  runtimeDependencies = [
    wayland
    libxkbcommon
  ];

  meta = {
    description = "The VM/GPU conductor's tray client: who holds the GPU, in the bar";
    homepage = "https://git.corbet.ch/corbet-infra/chqv";
    license = lib.licenses.lgpl3Only;
    mainProgram = "cdct-tray";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
