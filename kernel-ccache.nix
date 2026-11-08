{ lib, pkgs, mobile-nixos-patched, ... }:
let
  mkCcacheWrapper = name: wrapped: pkgs.writeShellScript name ''
    export CCACHE_DIR=/var/cache/ccache
    export CCACHE_UMASK=007
    exec ${pkgs.buildPackages.ccache}/bin/ccache ${wrapped} "$@"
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
      # ponytail: replaces mobile-nixos postInstall entirely — their version uses ${modDirVersion}
      # (bare, no -sdm845 suffix) for symlink removal and depmod, which mismatches the actual
      # KERNELRELEASE produced by CONFIG_LOCALVERSION="-sdm845". Use find + directory scan instead.
      postInstall = ''
        echo ":: Copying kernel config"
        cp -v "$buildRoot/.config" "$out/build.config"

        echo ":: Removing module build/source symlinks"
        find "$out/lib/modules/" -maxdepth 2 \( -name build -o -name source \) -type l -delete 2>/dev/null || true

        echo ":: Installing kernel image"
        img_gz="$buildRoot/arch/arm64/boot/Image.gz"
        img="$buildRoot/arch/arm64/boot/Image"
        if [ ! -f "$img_gz" ] && [ -f "$img" ]; then
          gzip -c "$img" > "$img_gz"
        fi
        cp -v "$img_gz" "$out/Image.gz"
        ln -sfv Image.gz "$out/vmlinuz" || true

        echo ":: Installing DTBs"
        mkdir -p "$out/dtbs/"
        make $makeFlags "''${makeFlagsArray[@]}" dtbs dtbs_install INSTALL_DTBS_PATH="$out/dtbs"

        echo ":: Running depmod"
        for moddir in "$out/lib/modules/"/*/; do
          [ -d "$moddir" ] && depmod -b "$out" -F "$buildRoot/System.map" "$(basename "$moddir")"
        done
      '';
    })
  );
}
