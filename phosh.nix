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

  # BengalOS firmware for SDM845 — includes a630_zap.mbn (GPU shader) needed for Phosh/phoc
  hardware.firmware = [
    (pkgs.runCommand "bengalos-firmware-sdm845" {} ''
      mkdir -p $out/lib/firmware
      cp -r ${bengalos-firmware}/sdm845/firmware/* $out/lib/firmware/
    '')
  ];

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

  # Build on phone with ccache for fast monthly kernel updates (nix build --builders '')
  programs.ccache.enable = true;
  nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" ];
}
