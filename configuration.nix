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

  networking.hostName = lib.mkForce "nixos";

  # ABL corrupts GDT on every boot (bytes 8192-8195 of userdata → group 0 bitmap pointer).
  # autoResize=true: microhop runs e2fsck -fp BEFORE resize (offline) → fixes ABL corruption,
  # then resize2fs on clean FS. On subsequent boots: needs_resize?=false → no autoResize,
  # mount fails → microhop fallback e2fsck fixes corruption → remount succeeds.
  # lib.mkDefault on whole attrset in rootfs.nix blocks field-level override → must mkForce entire entry.
  boot.growPartition = false;
  fileSystems."/" = lib.mkForce {
    device = "/dev/disk/by-label/NIXOS_SYSTEM";
    fsType = "ext4";
    autoResize = true;
  };


  mobile.system.android.kernelParams = [
    "console=tty0" "loglevel=7"
    "ramoops.mem_address=0x9ff00000"
    "ramoops.mem_size=0x100000"
    "ramoops.console_size=0x80000"
  ];

  # ADB in stage-1 (USB gadget ffs.adb) + shell on boot failure for debugging.
  mobile.adbd.enable = true;
  mobile.boot.stage-1.shell.shellOnFail = true;

  # mobile-nixos-next adbd.service assumes stage-1 Ruby task set up the USB gadget.
  # With microhop that never runs, so we override adbd.service to do the full setup:
  # configfs gadget → functionfs mount → start adbd → bind UDC.
  systemd.services.boot-debug-dump = {
    description = "Dump boot debug info to ext4 boot block (bytes 0-1023, safe)";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" "adbd.service" "NetworkManager.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # ponytail: ext4 boot block (bytes 0-1023) is unused by ext4 — safe to write debug here.
      # Read back via: make verify-system → strings results/lun0_system_hdr.bin | head -40
      ExecStart = pkgs.writeShellScript "boot-debug-dump" ''
        {
          echo "udc=$(ls /sys/class/udc/ 2>&1)"
          echo "udc_bound=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>&1)"
          echo "gadget_ok=$(ls /sys/kernel/config/usb_gadget/g1/configs/c.1/ 2>&1 | tr '\n' '|')"
          echo "lsmod=$(${pkgs.kmod}/bin/lsmod | grep -iE 'composite|libcomp' | tr '\n' '|')"
          echo "adbd=$(systemctl is-active adbd)"
          echo "adbd_log=$(journalctl -u adbd -n 3 --no-pager 2>&1 | tr '\n' '|')"
          echo "nm=$(systemctl is-active NetworkManager)"
          echo "modules=$(ls /run/modules/lib/modules/ 2>/dev/null | head -1)"
        } | dd of=/dev/disk/by-label/NIXOS_SYSTEM bs=1 count=900 conv=notrunc 2>/dev/null
      '';
    };
  };

  systemd.services.adbd = lib.mkForce {
    description = "ADB Daemon (with USB gadget setup for microhop)";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.util-linux pkgs.kmod pkgs.adbd ];
    script = ''
      set -eu
      modprobe libcomposite || true
      mountpoint -q /sys/kernel/config || mount -t configfs none /sys/kernel/config

      # Linux 5.10+: ffs function must be linked to config AFTER adbd opens endpoints.
      # Order: gadget setup → mount functionfs → start adbd → link to config → bind UDC
      G=/sys/kernel/config/usb_gadget/g1
      [ -d "$G" ] || mkdir "$G"
      cd "$G"
      echo 0x18D1 > idVendor
      echo 0xD001 > idProduct
      mkdir -p strings/0x409
      echo "Mobile NixOS" > strings/0x409/manufacturer
      echo "phoneputer"   > strings/0x409/product
      echo "0123456789"   > strings/0x409/serialnumber
      [ -d functions/ffs.adb ]    || mkdir functions/ffs.adb
      [ -d functions/rndis.usb0 ] || mkdir functions/rndis.usb0
      mkdir -p configs/c.1/strings/0x409
      echo "adb+rndis" > configs/c.1/strings/0x409/configuration

      # RNDIS has no endpoint-open requirement — link immediately
      [ -L configs/c.1/rndis ] || ln -sf /sys/kernel/config/usb_gadget/g1/functions/rndis.usb0 configs/c.1/rndis

      # Mount functionfs and start adbd BEFORE linking ffs to config (Linux 5.10+ requirement)
      mkdir -p /dev/usb-ffs/adb
      mountpoint -q /dev/usb-ffs/adb || mount -t functionfs adb /dev/usb-ffs/adb

      adbd &
      sleep 2  # wait for adbd to open functionfs endpoints

      # Link ffs AFTER adbd opens endpoints
      [ -L configs/c.1/adb ] || ln -sf /sys/kernel/config/usb_gadget/g1/functions/ffs.adb configs/c.1/adb
      udc=$(ls /sys/class/udc | head -1)
      [ -z "$(cat UDC 2>/dev/null)" ] && echo "$udc" > UDC || true

      wait
    '';
    serviceConfig.Restart = "on-failure";
  };

  # mobile-nixos kernels don't expose buildDTBs; disable nixpkgs device-tree module.
  hardware.deviceTree.enable = lib.mkForce false;

  # nixpkgs 2026+ compat shims for mobile-nixos-next.
  nixpkgs.overlays = lib.mkAfter [(final: super: {
    # gadget-tool CMakeLists.txt still uses cmake_minimum_required < 3.5 which CMake 4+ rejects.
    gadget-tool = super.gadget-tool.overrideAttrs (old: {
      cmakeFlags = (old.cmakeFlags or []) ++ [ "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" ];
    });
    # nixos-generate-config pulls bcachefs-tools via @bcachefs@ substitution; cross-build fails
    # (bindgen needs gnu/stubs-32.h, missing in cross toolchain). Stub it — we don't use bcachefs.
    bcachefs-tools = (final.runCommand "bcachefs-tools-stub" {} "mkdir -p $out/bin && touch $out/bin/bcachefs && chmod +x $out/bin/bcachefs").overrideAttrs (_: { meta.mainProgram = "bcachefs"; });
  })];

  systemd.services.generate-modules-dep = {
    description = "Generate modules.dep in tmpfs (missing from kernel build)";
    wantedBy = [ "sysinit.target" ];
    before = [ "sysinit.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "gen-modules-dep" ''
        kver=$(uname -r)
        src=/run/booted-system/kernel-modules/lib/modules/$kver
        dst=/run/modules/lib/modules/$kver
        mkdir -p "$dst"
        ln -sf "$src/kernel" "$dst/kernel"
        for f in "$src"/modules.*; do cp "$f" "$dst/"; done
        ${pkgs.kmod}/bin/depmod -b /run/modules "$kver"
      '';
    };
  };

  systemd.services.load-wifi-module = {
    description = "Load ath10k_snoc WiFi module";
    wantedBy = [ "network-pre.target" ];
    before = [ "network-pre.target" ];
    after = [ "generate-modules-dep.service" ];
    requires = [ "generate-modules-dep.service" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.kmod}/bin/modprobe --dirname /run/modules ath10k_snoc";
    };
  };

  networking.networkmanager.enable = true;
  networking.dhcpcd.enable = false;
  networking.interfaces.usb0.ipv4.addresses = [{ address = "10.66.0.2"; prefixLength = 24; }];

  networking.networkmanager.wifi.powersave = false;

  # WIFI_EDUROAM_PASSWORD injected from age-decrypted environmentFile at activation.
  # Debug hotspot written directly — bypasses agenix so it works even on fresh flash
  # (ensureProfiles with environmentFiles fails if age secret can't decrypt)
  environment.etc."NetworkManager/system-connections/debug-hotspot.nmconnection" = {
    mode = "0600";
    text = ''
      [connection]
      id=debug-hotspot
      type=wifi

      [wifi]
      mode=infrastructure
      ssid=NixDebug

      [wifi-security]
      key-mgmt=wpa-psk
      psk=nixtheplanet

      [ipv4]
      method=auto

      [ipv6]
      method=auto
    '';
  };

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
  swapDevices = [];
  zramSwap.enable = true;
  zramSwap.memoryPercent = 100;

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
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    hashedPasswordFile = lib.mkDefault config.age.secrets.root-password.path;
    openssh.authorizedKeys.keys = config.users.users.root.openssh.authorizedKeys.keys;
  };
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
    rsync
  ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
  '';

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.substituters = [
    "https://cache.nixos.org"
    "ssh-ng://root@100.64.0.4"
  ];

  # sccache for Rust builds (kernel + microhop); cache dir exposed into Nix sandbox.
  nix.settings.extra-sandbox-paths = [ "/var/cache/sccache" "/etc/sccache" ];
  systemd.tmpfiles.rules = [
    "d /var/cache/sccache 0770 root nixbld - -"
  ];
  environment.etc."sccache/config".text = ''
    [dist]
    scheduler_url = "http://100.64.0.4:10600"
    cache_dir = "/tmp/sccache-toolchains"
    toolchain_cache_size = 5368709120

    [dist.auth]
    type = "DANGEROUSLY_INSECURE"
  '';
  environment.variables.SCCACHE_CONF = "/etc/sccache/config";

  # Remote builders — active on both minimal and full so rebuild-full-on-phone works
  # from minimal. Requires /etc/nix/builder-key on the phone:
  #   scp -P 2222 /etc/nix/builder-key root@localhost:/etc/nix/builder-key
  # Tailscale uses --accept-dns=false so "homeserver" never resolves; use IP directly.
  programs.ssh.knownHosts."100.64.0.4".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICODKkpl4o6zTPC8bxSay3h+2XhmIKmMfvb9O+MKpWk6";

  nix.distributedBuilds = true;
  nix.settings.builders-use-substitutes = true;
  nix.buildMachines = [
    {
      hostName = "100.64.0.4";
      systems = [ "x86_64-linux" "aarch64-linux" ];
      maxJobs = 8;
      speedFactor = 4;
      supportedFeatures = [ "nixos-test" "benchmark" "big-parallel" "kvm" ];
      sshUser = "root";
      sshKey = "/etc/nix/builder-key";
      protocol = "ssh-ng";
    }
  ];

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
