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

    # bengalos-libcamera: removed — add back when restoring camera support (IMX519/IMX376K patches)
    # url = "git+https://salsa.debian.org/BengalOS-team/pkgs/libcamera?ref=packaging/forky";

    # Provides pkgs.rust-bin.stable."x.y.z" — used to build tuxdoctor with rustc 1.88
    # (ashpd-0.13.10 uses let-chains, stabilized in 1.88; nixpkgs has 1.87).
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tuxdoctor = {
      url = "gitlab:tuxdoctor/tuxdoctor/meson";
      flake = false;
    };

    # sdm845/linux community kernel — pin via: make update-kernel
    sdm845-linux = {
      url = "git+https://codeberg.org/sdm845/linux?ref=sdm845-next";
      flake = false;
    };

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, mobile-nixos, sdm845-linux, bengalos-firmware, rust-overlay, tuxdoctor, agenix, ... }:
    let
      system = "aarch64-linux";
      mobile-nixos-patched = nixpkgs.legacyPackages.${builtins.currentSystem}.applyPatches {
        name = "mobile-nixos-patched";
        src = mobile-nixos;
        patches = [
          ./patches/mobile-nixos-0001-enchilada-e2fsck-gpt-fix.patch
          ./patches/mobile-nixos-0002-fix-linux-kernel-platform-attr-removed-in-nixpkgs-2026.patch
          ./patches/mobile-nixos-0003-fix-libinput-lua-dep-nixpkgs-2026.patch
          ./patches/mobile-nixos-0004-fix-sdm845-modDirVersion-sdm845-suffix.patch
          ./patches/mobile-nixos-0005-fix-sdm845-kernel-config-cross-hostcc.patch
        ];
      };
      baseModules = [
        (import "${mobile-nixos-patched}/lib/configuration.nix" { device = "oneplus-enchilada"; })
        agenix.nixosModules.default
        ./configuration.nix
        ./kernel-ccache.nix
        ./btrfs-rootfs.nix
      ];
    in {
      nixosConfigurations = {
        phoneputer = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit mobile-nixos-patched; };
          modules = baseModules ++ [
            { nixpkgs.buildPlatform.system = builtins.currentSystem; }
          ];
        };

        phoneputer-phosh = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit sdm845-linux bengalos-firmware tuxdoctor mobile-nixos-patched; };
          modules = baseModules ++ [
            { nixpkgs.buildPlatform.system = builtins.currentSystem; }
            { nixpkgs.overlays = [ rust-overlay.overlays.default ]; }
            ./phosh.nix
            ./kernel-sdm845-next.nix
          ];
        };
      };
    };
}
