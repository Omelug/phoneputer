# Minimal configuration for OnePlus 6 (enchilada) NixOS Mobile.
# Boot chain: ABL → U-Boot (boot_a) → extlinux.conf → kernel + stage-1 initrd → systemd.
# No desktop environment — SSH access only for initial setup.
# system.img must stay under 4 GB (qdl v2.6 has uint32 overflow for larger files).

{ config, lib, pkgs, ... }:

{
  nixpkgs.config.allowUnfree = true;

  mobile.boot.boot-control.enable = false;

  # ADB in stage-1 (USB gadget ffs.adb) + shell on boot failure for debugging.
  mobile.adbd.enable = true;
  mobile.boot.stage-1.shell.shellOnFail = true;
  mobile.boot.stage-1.tasks = [ ./tasks ];

  # U-Boot reads /boot/extlinux/extlinux.conf (injected into system.img at build time).
  # nixos-rebuild boot updates it on each rebuild — no EDL needed for future updates.
  boot.loader.generic-extlinux-compatible.enable = lib.mkForce true;

  networking.wireless = {
    enable = true;
    networks."eduroam" = {
      auth = ''
        key_mgmt=WPA-EAP
        eap=PEAP
        anonymous_identity="anonymous@vutbr.cz"
        identity="xjanecv00@vut.cz"
        password="er76ta"
        phase2="auth=MSCHAPV2"
      '';
    };
  };

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.PasswordAuthentication = true;

  users.users.root.password = "nixtheplanet";

  documentation.enable = false;

  fonts.fontconfig.enable = false;
  i18n.supportedLocales = [ "en_US.UTF-8/UTF-8" ];

  environment.defaultPackages = [];

  services.pipewire.enable = lib.mkForce false;

  environment.systemPackages = with pkgs; [
    curl
  ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
  '';

  system.stateVersion = "25.11";
}
