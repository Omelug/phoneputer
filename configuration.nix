# Minimal configuration for OnePlus 6 (enchilada) NixOS Mobile.
# Boot chain: ABL → U-Boot (boot_a) → extlinux.conf → kernel + stage-1 initrd → systemd.
# No desktop environment — SSH access only for initial setup.
# system.img must stay under 4 GB (qdl v2.6 has uint32 overflow for larger files).

{ config, lib, pkgs, ... }:

{
  # mobile-nixos builder.nix references names that were renamed/moved in nixpkgs.
  # These aliases are needed by both phoneputer and phoneputer-phosh variants.
  nixpkgs.overlays = [(final: super: {
    net-tools = super.nettools;
    svgo = super.nodePackages.svgo;
    libx11 = super.xorg.libX11;
  })];

  time.timeZone = "Europe/Prague";

  nixpkgs.config.allowUnfree = true;
  # chatty depends on libolm (deprecated Matrix E2E lib with known side-channel issues).
  # Risk is acceptable: we use chatty for SMS (no libolm path), not Matrix E2E.
  nixpkgs.config.permittedInsecurePackages = [ "olm-3.2.16" ];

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
    # WIFI_EDUROAM_PASSWORD injected from age-decrypted secretsFile at boot.
    secretsFile = config.age.secrets.wifi-eduroam.path;
    networks."eduroam" = {
      auth = ''
        key_mgmt=WPA-EAP
        eap=PEAP
        anonymous_identity="anonymous@vutbr.cz"
        identity="xjanecv00@vut.cz"
        password=ext:WIFI_EDUROAM_PASSWORD
        phase2="auth=MSCHAPV2"
      '';
    };
  };

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.PasswordAuthentication = true;

  age.secrets.root-password.file = ./secrets/root-password.age;
  age.secrets.wifi-eduroam.file = ./secrets/wifi-eduroam.age;

  users.users.root.hashedPasswordFile = config.age.secrets.root-password.path;
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMJ+P8zYk8FeA0Wx4CCztN1wbQsvewNjpcRCx8z44zl2 awdwadaw@adwadaw.cz"
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCm7zvj9C3V3wQfmQlriYdAqknMbEpGYTM9OUjMlBT6OP0tN0WhrXZzPXZkIxXiQr7NdT9WFaLi9Tk0vrUxG/qwwXWdOIf1OI49MzbHCqxRw8WUzQ/CoImQkiuauZZFeUulLi8Ey59X7rvhEB0AkLjEkGRIieaCuD0FX9bTH+B2rnovCbTd0z+P3bsukptrlZM8sATFCXsGvfoFKuotx15a/XSDjBw6zJKkTAoYJPz9/XrMQTlo49+hHgzrNPLI+FQrFqAQ+ecF25+rPQNwddyfDiHjst3mEKNVAWSDGpTExlPsXIXT4KEGpTnQJtWMUO1OgVkxbPA/D1jzw3vjM6MsUpXZKu/LJmVBLp2aaM8AqQa0qkkl3ko4yenraZTm0JhWXubXyNVTWV5HIChUC6OKwzKIJCY3u7XUUceSUGUg2LCuYMSAeeC+jz6Z1eRJXvY5izfIpRTGsn8DvFoPrDnZNhHYtey/dEa5mgJoaOzOl23f8HNuSK8YyulXolnWyxQkGdhLBjWRZpj6BPXx6OQbbnekLSsI3q+cvBxk0Bdur3qQ7rVYEAK5v8WGXluP3voaHRZlkLutnzsuvj+8dM5MIJa/eFqjx8ATIDDcTy1QWuWYBhwf2bdZ52AGsHJR5bl/WgzIkmri/Pj9XV4t+tsDFJgDVpzVTCIMd0kcsmykrw== nixos@torshell"
  ];

  # Kernel has no nf_tables/iptables modules — firewall fails to start on every boot.
  # Phone has no exposed ports that need firewall protection anyway.
  networking.firewall.enable = lib.mkForce false;

  documentation.enable = false;

  fonts.fontconfig.enable = false;
  i18n.supportedLocales = [ "en_US.UTF-8/UTF-8" ];

  environment.defaultPackages = [];

  services.pipewire.enable = lib.mkForce false;

  environment.systemPackages = with pkgs; [
    curl
    git
  ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
  '';

  system.stateVersion = "25.11";
}
