# SPDX-License-Identifier: MIT OR Apache-2.0
# packages/cdct.nix: the conductor (`cdct`: daemon + CLI), the released static binary of the cdct repository, fetched by version and checksum.
# Nothing is compiled here: the release is built once, when it is shipped (`ccid release` in corbet-infra/cdct), and this file only names it.
#
# TO MOVE TO A NEW RELEASE: change `version` and `hash` here and in packages/cdct-tray.nix together. A hash is the release's SHA256SUMS line for the
# asset, as SRI: `nix hash convert --hash-algo sha256 --to sri <hex>`. The binary stays byte-identical to the release (static: nothing to patch).
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  version = "0.2.0";
in
stdenvNoCC.mkDerivation {
  pname = "cdct";
  inherit version;

  src = fetchurl {
    url = "https://git.corbet.ch/corbet-infra/cdct/releases/download/v${version}/cdct-v${version}-x86_64-unknown-linux-musl";
    hash = "sha256-xzud6euYhuUqRPqCdSsFMxiuX0egbsK9x8DAu3HumhY=";
  };

  dontUnpack = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/cdct
    runHook postInstall
  '';

  meta = {
    description = "The VM/GPU conductor: decides who gets RAM and the one exclusive GPU, by priority; never executes";
    homepage = "https://git.corbet.ch/corbet-infra/cdct";
    license = lib.licenses.lgpl3Only;
    mainProgram = "cdct";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
