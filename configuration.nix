# Minimal configuration for OnePlus 6 (enchilada) NixOS Mobile
# No desktop environment — SSH access only for initial setup.
# system.img must stay under 4 GB (qdl v2.6 has uint32 overflow for larger files).

{ config, lib, pkgs, ... }:

{
  nixpkgs.config.allowUnfree = true;

  # Avoids Ruby/Perl build issues during cross-compilation
  mobile.boot.boot-control.enable = false;

  # Debug: ADB in stage-1 (USB gadget ffs.adb) + shell when boot fails
  mobile.adbd.enable = true;
  mobile.boot.stage-1.shell.shellOnFail = true;

  # Fix e2fsck for GPT-corrupted GDT: override AutoResize#run via extra task.
  # See tasks/fix_auto_resize.rb for explanation.
  mobile.boot.stage-1.tasks = [ ./tasks ];

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.PasswordAuthentication = true;

  users.users.root.password = "nixtheplanet";

  documentation.enable = false;

  # No GUI — fonts and locales waste space
  fonts.fontconfig.enable = false;
  i18n.supportedLocales = [ "en_US.UTF-8/UTF-8" ];

  # Default packages (nano, perl, rsync) not needed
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
