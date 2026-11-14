# Configuration for OnePlus 6 (enchilada) on mobile-nixos-next.
# Boot chain: ABL → Android boot.img (kernel + microhop initrd + appended DTB) → systemd.
# No U-Boot, no extlinux. boot.img must fit in boot_a (64 MB).

{ config, lib, pkgs, ... }:

{
  time.timeZone = "Europe/Prague";
  # Phone has no battery-backed RTC — boots to 1970, TLS certs fail until NTP syncs.
  # On first boot: set clock to 2025-01-01 so TLS works, WiFi connects, NTP syncs.
  # After that: systemd-timesyncd saves/restores clock across reboots automatically.
  services.timesyncd.enable = true;
  systemd.services.systemd-timesyncd.after = [ "local-fs.target" ];
  systemd.services.set-initial-clock = {
    wantedBy = [ "sysinit.target" ];
    before = [ "network-pre.target" ];
    after = [ "local-fs.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # ponytail: hardcoded floor, bump if certs fail after 2027
      ExecStart = pkgs.writeShellScript "set-initial-clock" ''
        if [ "$(${pkgs.coreutils}/bin/date +%s)" -lt 1735689600 ]; then
          ${pkgs.coreutils}/bin/date -s @1735689600
        fi
      '';
    };
  };

  mobile.boot.boot-control.enable = false;

  # ADB in stage-1 (USB gadget ffs.adb) + shell on boot failure for debugging.
  mobile.adbd.enable = true;
  mobile.boot.stage-1.shell.shellOnFail = true;

  # mobile-nixos kernels don't expose buildDTBs; disable nixpkgs device-tree module.
  hardware.deviceTree.enable = lib.mkForce false;

  networking.networkmanager.wifi.powersave = false;

  # WIFI_EDUROAM_PASSWORD injected from age-decrypted environmentFile at activation.
  networking.networkmanager.ensureProfiles = {
    environmentFiles = [ config.age.secrets.wifi-eduroam.path ];
    profiles."eduroam" = {
      connection = { id = "eduroam"; type = "wifi"; auth-retries = "0"; };
      wifi = { mode = "infrastructure"; ssid = "eduroam"; cloned-mac-address = "permanent"; };
      wifi-security = { key-mgmt = "wpa-eap"; };
      "802-1x" = {
        eap = "peap";
        anonymous-identity = "anonymous@vut.cz";
        identity = "xjanecv00@vut.cz";
        password = "$WIFI_EDUROAM_PASSWORD";
        password-flags = "0;";
        phase2-auth = "mschapv2";
        system-ca-certs = "false";
      };
      ipv4 = { method = "auto"; };
      ipv6 = { method = "auto"; };
    };
  };
  swapDevices = [ { device = "/swapfile"; size = 4096; } ];

  services.avahi.enable = false;
  services.nscd.enable = false;
  system.nssModules = lib.mkForce [];

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.PasswordAuthentication = true;
  services.openssh.settings.StrictModes = false;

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

  environment.defaultPackages = []; #remove defualt

  services.pipewire.enable = lib.mkForce false;

  environment.systemPackages = with pkgs; [
    curl
    git
    iw
  ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
  '';

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  age.secrets.tailscale-authkey.file = ./secrets/tailscale-authkey.age;

  services.tailscale = {
    enable = true;
    authKeyFile = config.age.secrets.tailscale-authkey.path;
    extraUpFlags = [ "--login-server=https://145.239.92.227:8042" "--accept-dns=false" ];
  };

  systemd.services.tailscaled = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment.TS_NO_TPM = "1";
  };

  systemd.services.tailscaled-autoconnect = {
    after = [ "tailscaled.service" ];
    requires = [ "tailscaled.service" ];
    serviceConfig = {
      ExecStartPre = "${pkgs.bash}/bin/bash -c 'for i in $(seq 1 30); do test -S /run/tailscale/tailscaled.sock && break; sleep 1; done'";
      ExecCondition = "${pkgs.bash}/bin/bash -c '! ${pkgs.tailscale}/bin/tailscale status 2>/dev/null | grep -q \"^100\\\\.\"'";
    };
  };

}
