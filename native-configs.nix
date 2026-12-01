# Native (aarch64-linux) NixOS configurations — built directly on the phone.
# No cross-compilation, no overlays needed for GNOME packages.
# Usage: nixos-rebuild switch --flake .#phoneputer-full-kernel-native  (after full-kernel flash)
#        nixos-rebuild switch --flake .#nixos-full-native        (adds Phosh)
{ nixpkgs, bengalos-firmware, sdm845-firmware, tuxdoctor, rust-overlay, baseModules }:
{
  phoneputer-full-kernel-native = nixpkgs.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit bengalos-firmware sdm845-firmware; };
    modules = baseModules;
  };

  nixos-full-native = nixpkgs.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit bengalos-firmware sdm845-firmware tuxdoctor; };
    modules = baseModules ++ [
      { nixpkgs.overlays = [ rust-overlay.overlays.default ]; }
      ./phosh.nix
    ];
  };
}
