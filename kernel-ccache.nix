{ lib, pkgs, mobile-nixos-patched, ... }:
let
  mkCcacheWrapper = name: wrapped: pkgs.writeShellScript name ''
    export CCACHE_DIR=/var/cache/ccache
    export CCACHE_UMASK=007
    exec ${pkgs.ccache}/bin/ccache ${wrapped} "$@"
  '';
  ccacheCC     = mkCcacheWrapper "cc"     "${pkgs.stdenv.cc}/bin/${pkgs.stdenv.cc.targetPrefix}cc";
  ccacheHostCC = mkCcacheWrapper "hostcc" "${pkgs.buildPackages.stdenv.cc}/bin/${pkgs.buildPackages.stdenv.cc.targetPrefix}cc";

  baseKernel = pkgs.callPackage "${mobile-nixos-patched}/devices/families/sdm845-mainline/kernel" {};
in {
  # ponytail: mkOverride 75 wins over mobile-nixos regular assignment (100) but loses to
  # kernel-sdm845-next.nix's lib.mkForce (50) in phoneputer-phosh — no conflict.
  mobile.boot.stage-1.kernel.package = lib.mkOverride 75 (
    baseKernel.overrideAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ pkgs.ccache ];
      makeFlags = (old.makeFlags or []) ++ [
        "CC=${ccacheCC}"
        "HOSTCC=${ccacheHostCC}"
      ];
    })
  );
}
