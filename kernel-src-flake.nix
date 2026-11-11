{ lib, pkgs, sdm845-linux, mobile-nixos-patched, ... }:
let
  baseKernel = pkgs.callPackage "${mobile-nixos-patched}/devices/families/sdm845-mainline/kernel" {};
in {
  # Use sdm845-linux flake input as kernel src instead of fetching the 246MB tarball
  # from codeberg at build time. Same source, same commit — just already locked in flake.lock.
  mobile.boot.stage-1.kernel.package = lib.mkOverride 75 (
    baseKernel.overrideAttrs (_: { src = sdm845-linux; })
  );
}
