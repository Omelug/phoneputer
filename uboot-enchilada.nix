{ pkgs, lib, u-boot }:

# Build U-Boot for OnePlus 6 (enchilada / SDM845).
# Uses stdenv.mkDerivation directly — nixpkgs buildUBoot has version-specific
# postPatch substitutions that don't apply to upstream HEAD.
#
# Non-SPL approach: ABL already initializes DRAM before loading boot_a.
# U-Boot runs with CONFIG_SKIP_LOWLEVEL_INIT=y and is wrapped in an Android
# boot.img so ABL loads it exactly like a kernel.
let
  version =
    let
      lines = lib.splitString "\n" (builtins.readFile "${u-boot}/Makefile");
      get = name:
        let l = lib.findFirst (lib.hasPrefix "${name} = ") null lines;
        in if l == null then "0" else lib.removeSuffix "\r" (lib.removePrefix "${name} = " l);
    in "${get "VERSION"}.${get "PATCHLEVEL"}";

  crossPkgs =
    if pkgs.stdenv.hostPlatform.isAarch64
    then pkgs
    else pkgs.pkgsCross.aarch64-multiplatform;

  cross   = crossPkgs.stdenv.cc.targetPrefix;
  hostCC  = "${pkgs.buildPackages.stdenv.cc}/bin/cc";
  hostCXX = "${pkgs.buildPackages.stdenv.cc}/bin/c++";
  # Note: dtc is intentionally not passed as DTC=<path> to avoid Nix adding
  # the binary file to nativeBuildInputs (Nix auto-tracks store file paths in
  # string interpolation, which causes stdenv to try sourcing the binary as a
  # setup hook). U-Boot defaults DTC=dtc and finds it via PATH.
  hostCF  = lib.concatStringsSep " " [
    "-fcommon"
    "-I${pkgs.buildPackages.openssl.dev}/include"
    "-I${pkgs.buildPackages.libuuid.dev}/include"
    "-I${pkgs.buildPackages.gnutls.dev}/include"
  ];
  hostLF  = lib.concatStringsSep " " [
    "-L${pkgs.buildPackages.openssl.out}/lib"
    "-L${pkgs.buildPackages.gnutls.out}/lib"
    "-L${pkgs.buildPackages.libuuid.out}/lib"
  ];

  # SDM845 Android boot.img parameters (from mobile-nixos sdm845-mainline family)
  bootimgArgs = lib.concatStringsSep " " [
    "--kernel u-boot-dtb.bin"
    "--cmdline \"\""
    "--base 0x00000000"
    "--kernel_offset 0x00008000"
    "--ramdisk_offset 0x01000000"
    "--second_offset 0x00000000"
    "--tags_offset 0x00000100"
    "--pagesize 4096"
  ];

in crossPkgs.stdenv.mkDerivation {
  pname = "uboot-enchilada";
  inherit version;
  src = u-boot;

  nativeBuildInputs = with pkgs.buildPackages; [
    bc bison dtc flex gnutls ncurses libuuid openssl
    (python3.withPackages (p: [ p.libfdt p.setuptools p.pyelftools ]))
    perl swig which xxd installShellFiles android-tools
  ];

  postPatch = ''
    cp ${./u-boot-enchilada/arch/arm/dts/sdm845-oneplus-enchilada-u-boot.dtsi} \
       arch/arm/dts/sdm845-oneplus-enchilada-u-boot.dtsi
    cp ${./u-boot-enchilada/configs/qcom_sdm845_enchilada_defconfig} \
       configs/qcom_sdm845_enchilada_defconfig
    mkdir -p board/qualcomm
    cp ${./u-boot-enchilada/board/qualcomm/enchilada.env} \
       board/qualcomm/enchilada.env
    patchShebangs scripts/
  '';

  configurePhase = ''
    make qcom_sdm845_enchilada_defconfig \
      CROSS_COMPILE=${cross} HOSTCC=${hostCC} HOSTCXX=${hostCXX} \
      "HOSTCFLAGS=${hostCF}" "HOSTLDFLAGS=${hostLF}"
  '';

  buildPhase = ''
    make -j$NIX_BUILD_CORES \
      CROSS_COMPILE=${cross} HOSTCC=${hostCC} HOSTCXX=${hostCXX} \
      "HOSTCFLAGS=${hostCF}" "HOSTLDFLAGS=${hostLF}"
  '';

  installPhase = ''
    mkdir -p $out
    mkbootimg ${bootimgArgs} -o $out/u-boot-enchilada.img
  '';

  meta.platforms = [ "aarch64-linux" ];
}
