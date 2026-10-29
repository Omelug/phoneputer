# Overrides the sdm845-mainline kernel with the codeberg sdm845-next source.
# Version is read from the kernel Makefile at eval time so it tracks branch updates.
# Config: reuses config.aarch64 from mobile-nixos sdm845-mainline; make oldconfig handles drift.
{ lib, pkgs, mobile-nixos-src, sdm845-linux, ... }:
let
  kVersion =
    let
      lines = lib.splitString "\n" (builtins.readFile "${sdm845-linux}/Makefile");
      get = name:
        let l = lib.findFirst (s: lib.hasPrefix "${name} = " s) null lines;
        in if l == null then "" else lib.removePrefix "${name} = " (lib.removeSuffix "\r" l);
      extra = get "EXTRAVERSION";
    in "${get "VERSION"}.${get "PATCHLEVEL"}.${get "SUBLEVEL"}${extra}";
in
{
  mobile.boot.stage-1.kernel.package = lib.mkForce (pkgs.callPackage ({ mobile-nixos, ... }:
    mobile-nixos.kernel-builder {
      version = kVersion;
      configfile = "${mobile-nixos-src}/devices/families/sdm845-mainline/kernel/config.aarch64";
      src = sdm845-linux;
      isModular = false;
      isCompressed = "gz";
    }
  ) {});
}
