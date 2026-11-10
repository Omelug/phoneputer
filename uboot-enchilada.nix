{ pkgs, u-boot }:

# Cross-compile U-Boot for OnePlus 6 (enchilada / SDM845).
# Source: upstream U-Boot, pinned via flake.lock.
# Enchilada support: two files added via postPatch (not yet upstream).
# ponytail: spl/u-boot-spl.bin output path — verify on hardware after first build.
let
  crossPkgs =
    if pkgs.stdenv.hostPlatform.isAarch64
    then pkgs
    else pkgs.pkgsCross.aarch64-multiplatform;
in
(crossPkgs.buildUBoot {
  src = u-boot;
  defconfig = "qcom_sdm845_enchilada_defconfig";
  filesToInstall = [ "spl/u-boot-spl.bin" ];
  extraMeta.platforms = [ "aarch64-linux" ];
}).overrideAttrs (_: prev: {
  postPatch = (prev.postPatch or "") + ''
    cp ${./u-boot-enchilada/arch/arm/dts/sdm845-oneplus-enchilada-u-boot.dtsi} \
       arch/arm/dts/sdm845-oneplus-enchilada-u-boot.dtsi
    cp ${./u-boot-enchilada/configs/qcom_sdm845_enchilada_defconfig} \
       configs/qcom_sdm845_enchilada_defconfig
  '';
})
