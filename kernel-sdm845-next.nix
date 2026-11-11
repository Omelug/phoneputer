# Overrides the sdm845-mainline kernel with the codeberg sdm845-next source.
# Version is read from the kernel Makefile + localversion* files + CONFIG_LOCALVERSION.
# Config: extracted from BengalOS linux-sdm845 .deb (7.2.0, tested for SDM845).
# Strict validation disabled — BengalOS config uses nftables (NETFILTER_XTABLES_LEGACY=n)
# so IP6_NF_RAW/IP_NF_RAW can't be satisfied; mobile-nixos doesn't need them for phones.
{ lib, pkgs, sdm845-linux, ... }:
let
  # Wrapper scripts: single-path executables (no spaces) that ccache can front.
  # kernel Makefile treats CC value as a make target — spaces would split it into two.
  mkCcacheWrapper = name: wrapped: pkgs.writeShellScript name ''
    export CCACHE_DIR=/var/cache/ccache
    export CCACHE_UMASK=007
    exec ${pkgs.buildPackages.ccache}/bin/ccache ${wrapped} "$@"
  '';
  ccacheCC     = mkCcacheWrapper "cc"     "${pkgs.stdenv.cc}/bin/${pkgs.stdenv.cc.targetPrefix}cc";
  ccacheHostCC = mkCcacheWrapper "hostcc" "${pkgs.buildPackages.stdenv.cc}/bin/${pkgs.buildPackages.stdenv.cc.targetPrefix}cc";

  kVersion =
    let
      lines = lib.splitString "\n" (builtins.readFile "${sdm845-linux}/Makefile");
      get = name:
        let l = lib.findFirst (s: lib.hasPrefix "${name} = " s) null lines;
        in if l == null then "" else lib.removePrefix "${name} = " (lib.removeSuffix "\r" l);
      extra = get "EXTRAVERSION";
      # Collect all localversion* files from the kernel root (e.g. localversion-next)
      localversion = lib.concatStrings (
        map (name: lib.fileContents "${sdm845-linux}/${name}")
          (builtins.filter
            (name: lib.hasPrefix "localversion" name)
            (builtins.attrNames (builtins.readDir "${sdm845-linux}")))
      );
      # CONFIG_LOCALVERSION from the config file (e.g. "-sdm845")
      cfgLines = lib.splitString "\n" (builtins.readFile ./kernel/sdm845-bengalos.config);
      cfgLv = lib.findFirst (s: lib.hasPrefix "CONFIG_LOCALVERSION=" s) null cfgLines;
      configLocalVersion = if cfgLv == null then "" else
        lib.removeSuffix ''"'' (lib.removePrefix ''CONFIG_LOCALVERSION="'' cfgLv);
    in "${get "VERSION"}.${get "PATCHLEVEL"}.${get "SUBLEVEL"}${extra}${localversion}${configLocalVersion}";
in
{
  # BengalOS config uses nftables (NETFILTER_XTABLES_LEGACY=n), so IP6_NF_RAW/IP_NF_RAW
  # cannot be satisfied. Override the overlay to skip all structured config validation.
  # Skip structured config validation — BengalOS config uses nftables (NETFILTER_XTABLES_LEGACY=n)
  # so IP6_NF_RAW/IP_NF_RAW can't be satisfied; mobile-nixos doesn't need them.
  nixpkgs.overlays = lib.mkAfter [(final: super: {
    systemBuild-structuredConfig = _version: {};
  })];

  mobile.boot.stage-1.kernel.useStrictKernelConfig = lib.mkForce false;

  mobile.boot.stage-1.kernel.package = lib.mkForce ((pkgs.callPackage ({ mobile-nixos, ... }:
    mobile-nixos.kernel-builder {
      version = kVersion;
      # ponytail: concat — kconfig takes last occurrence, base config unchanged.
      #cat ${./kernel/sdm845-bengalos.config} ${./kernel/sdm845-modules-minimal.config} > $out
      #TODO can I disable some useless modules?
      configfile = pkgs.runCommand "sdm845-minimal-merged.config" {} ''
        cat ${./kernel/sdm845-bengalos.config} > $out
      '';
      src = sdm845-linux;
      patches = [];
      isModular = true;
      isCompressed = false;
      # nixpkgs 2026-10+ removed platform.linux-kernel from stdenv.hostPlatform;
      # pass kernelTarget explicitly to bypass the broken default in kernel-builder.
      # booti on aarch64 requires uncompressed Image — Image.gz causes "failed to decompress".
      kernelTarget = "Image";
      # MSM DRM generates headers via Python; modules compressed with zstd
      nativeBuildInputs = [ pkgs.python3 pkgs.zstd pkgs.ccache pkgs.buildPackages.dtc ];
      # Override CC/HOSTCC with wrapper scripts (single path, no spaces — kernel Makefile
      # treats CC as a make target and would break on "ccache /path/gcc").
      # Builder appends our makeFlags after its own, so these override the defaults.
      makeFlags = [
        "CC=${ccacheCC}"
        "HOSTCC=${ccacheHostCC}"
      ];
      # mobile-nixos kernel-builder omits depmod; run it explicitly so modprobe works.
      postInstall = ''
        ${pkgs.buildPackages.kmod}/bin/depmod -b $out ${kVersion}
        # Enable pmi8998 fuel gauge — status=disabled in upstream enchilada DT.
        ${pkgs.buildPackages.dtc}/bin/fdtput -ts \
          $out/dtbs/qcom/sdm845-oneplus-enchilada.dtb \
          '/soc@0/spmi@c440000/pmic@2/fuel-gauge@4000' status okay
      '';
    }
  ) {}).overrideAttrs (old: {
    # nixpkgs 2026-10+ device-tree.nix requires kernel.buildDTBs (true = DTBs present in $out/dtbs/)
    passthru = (old.passthru or {}) // { buildDTBs = true; };
  }));
}
