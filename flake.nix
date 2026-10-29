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
    # shallow=1: fetches only the tree (~50 MB), not full git history (~2 GB)
    sdm845-linux = {
      url = "git+https://codeberg.org/sdm845/linux?ref=sdm845-next&shallow=1";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, mobile-nixos, sdm845-linux, bengalos-firmware, ... }:
    let
      system = "aarch64-linux";
      baseModules = [
        (import "${mobile-nixos}/lib/configuration.nix" { device = "oneplus-enchilada"; })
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
