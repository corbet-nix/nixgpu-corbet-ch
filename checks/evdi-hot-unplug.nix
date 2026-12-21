# SPDX-License-Identifier: MIT OR Apache-2.0
# Apply the exact temporary upstream carry to the exact evdi release that needs it, then assert the
# behavior at source level. This is intentionally stronger than proving that two URLs fetch: both
# patches must still apply in order, the USB notifier must react to removal, and dynamically-created
# devices must be destroyed while pre-created devices remain available for stable DRM paths.
{ pkgs }:
let
  fix = import ../lib/evdi-hot-unplug.nix { inherit pkgs; };
  evdiSource = pkgs.fetchurl {
    url = "https://github.com/DisplayLink/evdi/archive/refs/tags/v1.15.0.tar.gz";
    hash = "sha256-wZzREgtDoNiOkc3Yk7WSpWuakE6tJeqCmetLRR9kmJk=";
  };
  evdi151 = pkgs.fetchFromGitHub {
    owner = "DisplayLink";
    repo = "evdi";
    rev = "v1.15.1";
    hash = "sha256-3g6OETXJSf6AScJ2K9F67mPlh3Wpi20Yq+f+xe78p9Y=";
  };
in
pkgs.runCommand "nixgpu-evdi-hot-unplug-ok"
  {
    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.gnugrep
      pkgs.patch
    ];
  }
  ''
    mkdir source
    tar -xzf ${evdiSource} -C source --strip-components=1
    chmod -R u+w source
    cd source

    ${pkgs.lib.concatMapStringsSep "\n" (patch: "patch -Np1 < ${patch}") fix.patches}

    grep -F 'action != USB_DEVICE_REMOVE' module/evdi_platform_drv.c
    grep -F 'i >= evdi_initial_device_count' module/evdi_platform_drv.c
    grep -F 'bool evdi_platform_device_unlink_if_linked_with' module/evdi_platform_dev.c

    # v1.15.1 in the DKMS layout (`/usr/src/evdi-*`): the `module/` subdirectory
    # copied flat, patched with `-p2`, matching the Arch system's patch script.
    mkdir dkms-src
    cp -R ${evdi151}/module/. dkms-src/
    chmod -R u+w dkms-src
    grep -F 'BUS_NOTIFY_DEL_DEVICE' dkms-src/evdi_platform_drv.c
    ${pkgs.lib.concatMapStringsSep "\n" (
      patch: "patch -d dkms-src -p2 -N --no-backup-if-mismatch < ${patch}"
    ) fix.patches}
    grep -F 'USB_DEVICE_REMOVE' dkms-src/evdi_platform_drv.c
    if grep -F 'BUS_NOTIFY_DEL_DEVICE' dkms-src/evdi_platform_drv.c; then
      echo "BUS_NOTIFY_DEL_DEVICE still present after -p2 patch of v1.15.1" >&2
      exit 1
    fi

    touch "$out"
  ''
