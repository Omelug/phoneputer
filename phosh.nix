# Phosh DE for phoneputer-phosh variant.
# Requires a normal user — Phosh can't run as root.
# WiFi: NetworkManager replaces wpa_supplicant; configure eduroam via Phosh settings after boot.
{ config, lib, pkgs, bengalos-firmware, ... }:
{
  users.users.nixos = {
    isNormalUser = true;
    password = "nixtheplanet";
    extraGroups = [ "wheel" "video" "audio" "networkmanager" "dialout" "feedbackd" ];
  };

  # NetworkManager for Phosh WiFi settings (replaces wpa_supplicant from configuration.nix)
  networking.wireless.enable = lib.mkForce false;
  networking.networkmanager.enable = true;

  services.xserver.desktopManager.phosh = {
    enable = true;
    user = "nixos";
    group = "users";
  };

  # phosh module defaults to TTY7 which is not the active VT at boot →
  # logind session times out waiting to become active. TTY1 is the active VT
  # at boot so the session is immediately active, no VT switch needed.
  systemd.services.phosh.serviceConfig.TTYPath = lib.mkForce "/dev/tty1";
  systemd.services.phosh.serviceConfig.UtmpIdentifier = lib.mkForce "tty1";
  # Disable getty and autovt on TTY1 — both fight phosh for exclusive TTY1 access
  systemd.services."getty@tty1".enable = false;
  systemd.services."autovt@tty1".enable = false;
  # Prevent logind from auto-spawning any VTs (phone has no physical VT switcher)
  services.logind.extraConfig = "NAutoVTs=0\nReserveVT=0";

  # BengalOS firmware for SDM845 — includes a630_zap.mbn (GPU shader) needed for Phosh/phoc.
  # compressFirmware = false: kernel wants a630_zap.mbn uncompressed, not .zst
  hardware.firmware = [
    ((pkgs.runCommand "bengalos-firmware-sdm845" {} ''
      mkdir -p $out/lib/firmware
      cp -r ${bengalos-firmware}/sdm845/firmware/* $out/lib/firmware/
    '') // { compressFirmware = false; })
  ];

  # adreno zap shader probes early (stage-1) — firmware_class.path must be in cmdline
  # so it's set before any driver probes. Points to combined nix store firmware (stage-2+).
  boot.kernelParams = [ "firmware_class.path=${config.hardware.firmware}/lib/firmware" ];

  # a630_zap.mbn in stage-1 initrd: adreno probes at t≈2s before nix store mounts.
  # firmware_class.path points to nix store (unavailable in initrd), so put the
  # zap shader directly in the initrd where the kernel's default /lib/firmware lookup works.
  mobile.boot.stage-1.firmware = [
    (pkgs.runCommand "a630-zap-enchilada-initrd" {} ''
      mkdir -p $out/lib/firmware/qcom/sdm845/OnePlus/enchilada
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn
    '')
  ];

  hardware.sensor.iio.enable = true;

  # Disable Phosh lock screen — passcode not usable on this device
  programs.dconf.enable = true;
  programs.dconf.profiles.user.databases = [{
    settings."org/gnome/desktop/screensaver".lock-enabled = false;
  }];

  # PipeWire off (from configuration.nix), use PulseAudio
  # ponytail: if audio is silent in Phosh, select "Speakers Output" in sound settings
  services.pulseaudio.enable = true;

  programs.calls.enable = true;

  environment.systemPackages = with pkgs; [
    epiphany       # browser
    gnome-console  # terminal
    megapixels     # camera
    htop
    rsync          # needed by rebuild-phosh-on-phone Makefile target
  ];

  # modules.dep missing from kernel build — generate it in /run so modprobe works.
  # Kernel dir is read-only in the Nix store; tmpfs /run/modules holds the dep files.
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

  # Load touchscreen (rmi_i2c) and WiFi (ath10k_snoc) via modprobe with generated dep.
  # ath10k_snoc pulls in: cfg80211, mac80211, ath, ath10k_core, qrtr, rfkill automatically.
  # qrtr must be loaded before qrtr-ns.service (started by sdm845-modem quirk).
  systemd.services.load-phone-modules = {
    description = "Load touchscreen and WiFi kernel modules";
    wantedBy = [ "network-pre.target" "phosh.service" ];
    before = [ "network-pre.target" "phosh.service" ];
    after = [ "generate-modules-dep.service" ];
    requires = [ "generate-modules-dep.service" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "load-phone-modules" ''
        mp="${pkgs.kmod}/bin/modprobe --dirname /run/modules"
        $mp rmi_i2c     || true
        $mp pmi8998_fg  || true
        $mp ath10k_snoc || true
      '';
    };
  };

  # Build on phone with ccache for fast monthly kernel updates (nix build --builders '')
  programs.ccache.enable = true;
  nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" ];
}
