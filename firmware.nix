{ config, pkgs, bengalos-firmware, sdm845-firmware, ... }:
{
  # GPU (a630_zap), WiFi (ath10k WCN3990), modem/DSP, BT NVM.
  # firmware-oneplus-sdm845 (sdm845-mainline GitLab) + linux-firmware WCN3990 + bengalos a630_zap.
  # Kernel DT requests firmware at qcom/sdm845/OnePlus/enchilada/ — bundle has oneplus6/ path, remap it.
  hardware.firmware = [
    ((pkgs.runCommand "enchilada-all-firmware" {} ''
      mkdir -p $out/lib/firmware

      # GPU zap shader — BengalOS has enchilada-specific build
      cp -r ${bengalos-firmware}/sdm845/firmware/* $out/lib/firmware/
      chmod -R u+w $out/lib/firmware

      # Base firmware (modem, DSP, WiFi board, BT) — flatten postmarketos/ subdir
      cp -r ${sdm845-firmware}/lib/firmware/* $out/lib/firmware/
      chmod -R u+w $out/lib/firmware
      if [ -d $out/lib/firmware/postmarketos ]; then
        cp -r $out/lib/firmware/postmarketos/. $out/lib/firmware/
        rm -rf $out/lib/firmware/postmarketos
      fi

      # WiFi firmware-5.bin: not in oneplus-sdm845 bundle, comes from linux-firmware
      mkdir -p $out/lib/firmware/ath10k/WCN3990/hw1.0
      cp ${pkgs.linux-firmware}/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin \
        $out/lib/firmware/ath10k/WCN3990/hw1.0/

      # Remap oneplus6/ → OnePlus/enchilada/ (kernel DT firmware-name path)
      if [ -d $out/lib/firmware/qcom/sdm845/oneplus6 ]; then
        mkdir -p $out/lib/firmware/qcom/sdm845/OnePlus/enchilada
        cp -rn $out/lib/firmware/qcom/sdm845/oneplus6/. \
          $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/
      fi
      if [ -d $out/lib/firmware/qca/oneplus6 ]; then
        mkdir -p $out/lib/firmware/qca/OnePlus/enchilada
        cp -rn $out/lib/firmware/qca/oneplus6/. \
          $out/lib/firmware/qca/OnePlus/enchilada/
      fi
    '') // { compressFirmware = false; })
  ];

  # adreno zap shader probes early (stage-1) — firmware_class.path in cmdline so it's
  # set before any driver probes. Points to combined nix store firmware (stage-2+).
  boot.kernelParams = [ "firmware_class.path=${config.hardware.firmware}/lib/firmware" ];

  # a630_zap.mbn in stage-1 initrd: adreno probes at t≈2s before nix store mounts.
  mobile.boot.stage-1.firmware = [
    (pkgs.runCommand "a630-zap-enchilada-initrd" {} ''
      mkdir -p $out/lib/firmware/qcom/sdm845/OnePlus/enchilada
      mkdir -p $out/lib/firmware/qcom
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/a630_zap.mbn
    '')
  ];
}
