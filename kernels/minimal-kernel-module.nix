# Minimal kernel: SSH over USB, no display/audio/wireless.
# Kernel definition: kernels/sdm845-minimal-kernel.nix
# Config fragment:   kernels/sdm845-minimal.config
{ lib, pkgs, ... }:
{
  mobile.boot.stage-1.kernel.package = lib.mkForce (
    pkgs.callPackage ./sdm845-minimal-kernel.nix {}
  );

  # DRM disabled in config; no display modules to load in initrd
  mobile.boot.stage-1.microhop.modules = lib.mkForce [];
}
