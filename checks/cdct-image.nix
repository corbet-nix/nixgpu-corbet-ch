# SPDX-License-Identifier: MIT OR Apache-2.0
# Pure evaluation check of `lib.cdctImage`: the image's name and tag come from its arguments, and
# the derivation evaluates. Only the derivation's path is read, so nothing builds or downloads.
{
  pkgs,
  cdctImage,
  cdctPackage,
}:
let
  lib = pkgs.lib;

  defaultImage = cdctImage { inherit pkgs; };
  customImage = cdctImage {
    inherit pkgs;
    cdct = pkgs.hello;
    name = "example/cdct";
    tag = "9.9.9";
  };
  tagFromCdct = cdctImage {
    inherit pkgs;
    cdct = pkgs.hello;
  };

  cases = {
    "default image is named cdct and tagged with the cdct version" =
      defaultImage.imageName == "cdct" && defaultImage.imageTag == cdctPackage.version;

    "default image derivation evaluates" = lib.hasPrefix "/nix/store/" defaultImage.drvPath;

    "custom name and tag are used" =
      customImage.imageName == "example/cdct" && customImage.imageTag == "9.9.9";

    "custom image derivation evaluates" = lib.hasPrefix "/nix/store/" customImage.drvPath;

    "tag defaults to the supplied cdct version" = tagFromCdct.imageTag == pkgs.hello.version;
  };

  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) cases);
in
pkgs.runCommand "nixgpu-cdct-image-ok" { } (
  if failed == [ ] then
    ''echo "${toString (lib.length (lib.attrNames cases))} cdct-image checks passed" > $out''
  else
    ''
      echo "cdct-image checks FAILED:" >&2
      ${lib.concatMapStringsSep "\n" (n: "echo ' - ${n}' >&2") failed}
      exit 1
    ''
)
