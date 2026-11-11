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
    "--kernel u-boot-dtb.bin.gz"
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
    # Apply Tauchgang's config fragments (matches their release builds)
    cat board/qualcomm/qcom-phone.config >> configs/qcom_defconfig
    cat board/qualcomm/debug-sdm845.config >> configs/qcom_defconfig
    cat configs/tauchgang.config >> configs/qcom_defconfig
    sed -i \
      -e 's|CONFIG_DEFAULT_DEVICE_TREE=.*|CONFIG_DEFAULT_DEVICE_TREE="qcom/sdm845-oneplus-enchilada"|' \
      configs/qcom_defconfig
    echo "CONFIG_CMD_SYSBOOT=y" >> configs/qcom_defconfig
    echo "CONFIG_CONSOLE_MUX=y" >> configs/qcom_defconfig
    # sysboot on blkmap directly: pre-built has blkmap_bootdev so bootflow finds it,
    # but that driver is not in source at our commit — bypass with direct sysboot.
    # preboot already runs setup_blkmap which does: blkmap create root; blkmap map root ...
    # ext2 covers ext2/3/4; userdata is ext4 (ABL corruption of LBA1 is avoided by U-Boot in boot_a).
    sed -i 's|bootcmd=bootefi bootmgr.*|bootcmd=blkmap get root dev ubootdev; sysboot blkmap ''${ubootdev} ext2 ''${scriptaddr} /boot/extlinux/extlinux.conf; pause; run menucmd|' \
      board/qualcomm/qcom-phone.env
    patchShebangs scripts/
  '';

  configurePhase = ''
    make qcom_defconfig \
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
    gzip -9 -c u-boot-dtb.bin > u-boot-dtb.bin.gz
    # pre-built has a 21-byte empty-gzip ramdisk; match it so ABL behaves identically
    echo -n | gzip -n -c > empty-ramdisk.gz
    mkbootimg ${bootimgArgs} --ramdisk empty-ramdisk.gz -o $out/u-boot-enchilada.img
  '';

  meta.platforms = [ "aarch64-linux" ];
}
