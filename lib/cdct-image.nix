# SPDX-License-Identifier: MIT OR Apache-2.0
# Build a minimal layered OCI image carrying only the static `cdct` binary
# (for example, to run `cdct panel` in a Kubernetes pod with `imagePullPolicy: Never`).
{
  pkgs,
  cdct,
  name ? "cdct",
  tag ? cdct.version,
}:
pkgs.dockerTools.buildLayeredImage {
  inherit name tag;
  contents = [ cdct ];
  config.Entrypoint = [ "/bin/cdct" ];
}
