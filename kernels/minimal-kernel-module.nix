# Minimal kernel: SSH over USB, no display/audio/wireless.
# Kernel definition: kernels/sdm845-minimal-kernel.nix
# Config fragment:   kernels/sdm845-minimal.config
{ lib, pkgs, ... }:
{
  mobile.boot.stage-1.kernel.package = lib.mkForce (
    pkgs.callPackage ./sdm845-minimal-kernel.nix {}
  );

  # DRM disabled in config; no display modules to load in initrd
  mobile.boot.stage-1.microhop.modules = lib.mkForce [];

  # No NetworkManager — drops ell/iwd/wifi stack; USB RNDIS (usb0) is enough
  networking.networkmanager.enable = lib.mkForce false;
  networking.useDHCP = false;
  networking.interfaces.usb0.ipv4.addresses = [{ address = "10.66.0.2"; prefixLength = 24; }];
  networking.defaultGateway = "10.66.0.1";
  networking.nameservers = [ "1.1.1.1" ];

  # No wifi → no wifi tools or module loading
  systemd.services.load-wifi-module.enable = lib.mkForce false;
  environment.systemPackages = lib.mkForce (with pkgs; [ curl git rsync ]);  # iw removed

  # No tests, no docs
  nixpkgs.config.doCheck = false;
  documentation.enable = false;

  # No tailscale — not needed for USB SSH debug; drops tailscale + likely aws-lc from closure
  services.tailscale.enable = lib.mkForce false;
}
