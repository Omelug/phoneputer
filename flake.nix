{
  description = "NixOS Mobile for OnePlus 6 (enchilada)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    mobile-nixos = {
      url = "github:mwlaboratories/mobile-nixos/sdm845-bleeding-edge";
      flake = false;
    };

    bengalos-firmware = {
      url = "git+https://salsa.debian.org/BengalOS-team/pkgs/bengalos-firmware";
      flake = false;
    };

    # sdm845/linux community kernel — pin via: make update-kernel
    sdm845-linux = {
      url = "git+https://codeberg.org/sdm845/linux?ref=sdm845-next";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, mobile-nixos, sdm845-linux, bengalos-firmware, ... }:
    let
      system = "aarch64-linux";
      # Apply local patch to upstream mobile-nixos (e2fsck GPT fix for enchilada).
      # Patch is tracked here so no fork is needed — upstream is used as-is via flake input.
      mobile-nixos-patched = nixpkgs.legacyPackages."x86_64-linux".applyPatches {
        name = "mobile-nixos-patched";
        src = mobile-nixos;
        patches = [ ./patches/mobile-nixos-0001-enchilada-e2fsck-gpt-fix.patch ];
      };
      baseModules = [
        (import "${mobile-nixos-patched}/lib/configuration.nix" { device = "oneplus-enchilada"; })
        ./configuration.nix
      ];
    in {
      nixosConfigurations = {
        # Minimal: SSH only, no DE. Fast build, fits in 4 GB.
        phoneputer = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = baseModules;
        };

        # Extended: Phosh DE + sdm845-next kernel from codeberg.
        # First deploy needs EDL flash; subsequent updates via: make deploy-phosh
        phoneputer-phosh = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit sdm845-linux bengalos-firmware; };
          modules = baseModules ++ [
            ./phosh.nix
            ./kernel-sdm845-next.nix
          ];
        };
      };
    };
}
