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
  # Disable getty on TTY1 so phosh can take exclusive control (StandardInput=tty-fail)
  systemd.services."getty@tty1".enable = false;

  # ponytail: GPU zap shader fails on enchilada (fw path right, kernel still -ENOENT),
  # pixman software renderer. Investigate once Phosh renders.
  systemd.services.phosh.environment.WLR_RENDERER = "pixman";

  # BengalOS firmware for SDM845 — includes a630_zap.mbn (GPU shader) needed for Phosh/phoc
  # compressFirmware = false: kernel wants a630_zap.mbn uncompressed, not .zst
  hardware.firmware = [
    ((pkgs.runCommand "bengalos-firmware-sdm845" {} ''
      mkdir -p $out/lib/firmware
      cp -r ${bengalos-firmware}/sdm845/firmware/* $out/lib/firmware/
    '') // { compressFirmware = false; })
  ];

  # adreno zap shader uses request_firmware_direct (no udev fallback) and probes
  # before udev can set firmware_class.path via modprobe. Set it via cmdline so
  # it's live before any driver probes.
  boot.kernelParams = [ "firmware_class.path=${config.hardware.firmware}/lib/firmware" ];

  hardware.sensor.iio.enable = true;

  # PipeWire off (from configuration.nix), use PulseAudio
  # ponytail: if audio is silent in Phosh, select "Speakers Output" in sound settings
  services.pulseaudio.enable = true;

  programs.calls.enable = true;

  environment.systemPackages = with pkgs; [
    epiphany       # browser
    gnome-console  # terminal
    megapixels     # camera
    rsync          # needed by rebuild-phosh-on-phone Makefile target
  ];

  # Synaptics S3706B touchscreen: rmi_core + rmi_i2c need to load before Phosh.
  # modules.dep is missing from the kernel build (depmod not run at build time),
  # so modprobe/boot.kernelModules don't work — use insmod with full .ko.zst paths.
  systemd.services.rmi-touch-modules = {
    description = "Load Synaptics RMI4 touchscreen modules";
    wantedBy = [ "phosh.service" ];
    before = [ "phosh.service" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "rmi-touch-modules" ''
        mdir=/run/booted-system/kernel-modules/lib/modules/$(uname -r)/kernel
        ${pkgs.kmod}/bin/insmod "$mdir/drivers/input/rmi4/rmi_core.ko.zst" 2>/dev/null || true
        ${pkgs.kmod}/bin/insmod "$mdir/drivers/input/rmi4/rmi_i2c.ko.zst" 2>/dev/null || true
      '';
    };
  };

  # Build on phone with ccache for fast monthly kernel updates (nix build --builders '')
  programs.ccache.enable = true;
  nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" ];
}
