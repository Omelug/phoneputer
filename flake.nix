{
  description = "NixOS Mobile for OnePlus 6 (enchilada) — mobile-nixos-next base";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    mobile-nixos-next = {
      url = "github:phodina/mobile-nixos-next/sdm845-next";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Required by mobile-nixos-next sdm845-mainline family (microhop initrd).
    # Pinned to the same commit mobile-nixos-next expects (its flake.nix).
    microhop = {
      url = "github:phodina/microhop/33246f832b2bc214b3b0de747bd0c61fe60cecc0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    bengalos-firmware = {
      url = "git+https://salsa.debian.org/BengalOS-team/pkgs/bengalos-firmware?shallow=1";
      flake = false;
    };

    sdm845-firmware = {
      url = "git+https://gitlab.com/sdm845-mainline/firmware-oneplus-sdm845?rev=3ec855b2247291c79652b319dfe93f7747363c86&shallow=1";
      flake = false;
    };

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

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, mobile-nixos-next, microhop, bengalos-firmware, sdm845-firmware, rust-overlay, tuxdoctor, agenix, ... }:
    let
      system = "aarch64-linux";
      # Patch mobile-nixos-next source to fix nixpkgs 2026+ kernel builder breakage.
      mobile-nixos-src = nixpkgs.legacyPackages.${builtins.currentSystem}.applyPatches {
        name = "mobile-nixos-next-patched";
        src = mobile-nixos-next;
        patches = [
          ./patches/mobile-nixos-next-0001-kernel-builder-platform-linux-kernel-fallback.patch
          ./patches/mobile-nixos-next-0002-sdm845-kernel-config-hostcc.patch
          ./patches/mobile-nixos-next-0003-linux-firmware-zstd-build-platform.patch
          ./patches/mobile-nixos-next-0004-enchilada-firmware-zap-path.patch
          ./patches/mobile-nixos-next-0005-sdm845-kernel-usb-rndis.patch
          ./patches/mobile-nixos-next-0006-auto-resize-e2fsck-fy.patch
          ./patches/mobile-nixos-next-0007-microhop-initrd-e2fsck.patch
        ];
      };
      moduleList = import "${mobile-nixos-src}/modules/module-list.nix";

      commonOverlays = [
        (final: prev: {
          # ponytail: DISABLE_GO=ON skips Go codegen that CGo-links with cross-compiler; symbolPrefix=null skips separate symbols runCommand
          # doCheck=false: 5.12.0 renamed check target run_tests → all_tests, nixpkgs still passes run_tests
          aws-lc = (prev.aws-lc.override { symbolPrefix = null; }).overrideAttrs (old: {
            cmakeFlags = (old.cmakeFlags or []) ++ [ "-DDISABLE_GO=ON" ];
            doCheck = false;
          });
          # lld-21.1.8 COFF/Writer.cpp:594 — GCC 16 flags 'last' as maybe-uninitialized.
          # -DLLVM_ENABLE_WERROR=OFF doesn't help: -Werror comes from nixpkgs cc-wrapper, not LLVM cmake.
          # Source fix: initialize first/last to nullptr (confirmed single occurrence in 21.1.8).
          # sed -i (not substituteInPlace --replace-fail): homeserver may already have this initialized; silent no-op when pattern absent.
          llvmPackages_21 = prev.llvmPackages_21 // {
            lld = prev.llvmPackages_21.lld.overrideAttrs (old: {
              postPatch = (old.postPatch or "") + ''
                sed -i 's/  Chunk \*first, \*last;/  Chunk *first = nullptr, *last = nullptr;/' COFF/Writer.cpp
              '';
            });
          };
          lld = prev.lld.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              sed -i 's/  Chunk \*first, \*last;/  Chunk *first = nullptr, *last = nullptr;/' COFF/Writer.cpp
            '';
          });
          # execline 2.9.9.2: postInstall compiles execlineb-wrapper.c via $(pkg-config …).
          # In cross-builds the cross-pkg-config may not resolve build-platform skalibs; use explicit paths.
          # NOTE: do NOT filter --enable-pkgconfig here — that flag controls .pc file generation.
          # Removing it prevents libexecline.pc from being written, breaking downstream s6/s6-rc builds.
          execline = prev.execline.overrideAttrs (old: {
            postInstall = builtins.replaceStrings
              [ "$(pkg-config --cflags libskarnet)" "$(pkg-config --libs libskarnet)" ]
              [ "-I${final.skalibs.dev}/include" "-L${final.skalibs.lib}/lib -lskarnet" ]
              (old.postInstall or "");
          });
          # s6 2.15.1.0 / s6-linux-init / s6-rc 0.7.0.0: pkg-config check for libexecline/libs6 is now
          # mandatory in configure (no explicit-path fallback). The .pc files live in execline.dev and s6.dev,
          # but buildInputs gets the default output (execline.bin / s6.out) which has no pkgconfig dir.
          # Fix: add .dev outputs to buildInputs so Nix's pkg-config setup hook populates PKG_CONFIG_PATH.
          s6 = (prev.s6.override { execline = final.execline; }).overrideAttrs (old: {
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev ];
          });
          s6-linux-init = (prev.s6-linux-init.override { execline = final.execline; s6 = final.s6; }).overrideAttrs (old: {
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev final.s6.dev ];
          });
          s6-rc = (prev.s6-rc.override { execline = final.execline; s6 = final.s6; }).overrideAttrs (old: {
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev final.s6.dev ];
          });
          # ponytail: sccache default feature includes all cloud backends (azure, gcs, s3, redis, opendal…).
          # Cross-compiling that OOMs homeserver. Phone only needs local disk cache.
          # cargoBuildNoDefaultFeatures is the env var cargo-build-hook.sh reads (buildNoDefaultFeatures
          # is a buildRustPackage param, not a derivation attr — overrideAttrs must set the env var directly).
          sccache = prev.sccache.overrideAttrs (_: { cargoBuildNoDefaultFeatures = true; });
          # rusty-v8 uses `rustc.llvmPackages.lld` (BUILD host x86_64 lld) which nixpkgs.overlays
          # can't reach — overlays only apply to the target pkgset, not buildPackages.
          # deno exposes librusty_v8 via passthru; rusty-v8/default.nix takes llvmPackages as
          # an override param so we can inject a fixed lld from buildPackages.
          deno = prev.deno.override {
            librusty_v8 = prev.deno.passthru.librusty_v8.override {
              llvmPackages = prev.buildPackages.llvmPackages_21 // {
                lld = prev.buildPackages.llvmPackages_21.lld.overrideAttrs (o: {
                  postPatch = (o.postPatch or "") + ''
                    sed -i 's/  Chunk \*first, \*last;/  Chunk *first = nullptr, *last = nullptr;/' COFF/Writer.cpp
                  '';
                });
              };
            };
          };
          # ponytail: imagination vulkan driver requires pdsc_precomp which is unavailable when cross-compiling; SDM845 uses Adreno, not PowerVR
          mesa = prev.mesa.overrideAttrs (old: {
            mesonFlags = builtins.map (f:
              if final.lib.hasPrefix "-Dvulkan-drivers=" f
              then builtins.replaceStrings [",imagination" "imagination,"] ["" ""] f
              else f
            ) old.mesonFlags;
          });
        })
        (final: prev:
          let
            # Build the patched microhop init binary (inner build, mirrors microhop flake internals).
            # pkgs.microhop is actually microgen (initramfs generator); the real init binary
            # is built separately and passed via MICROHOP_BINARY_PATH — postPatch on the outer
            # derivation patches microgen's source but never reaches the init binary.
            patchedMicrohopBin = final.pkgsStatic.rustPlatform.buildRustPackage {
              pname = "microhop";
              version = "0.2.1";
              src = microhop;
              cargoLock = {
                lockFile = "${microhop}/Cargo.lock";
                outputHashes."kmoddep-0.1.5" = "sha256-8Q2cL2YYpItJ/aIwiqhT3iAsMwzBemAem0deKHRxXDs=";
              };
              nativeBuildInputs = with final.pkgsStatic; [ pkg-config rustPlatform.bindgenHook final.buildPackages.python3 final.buildPackages.sccache ];
              RUSTC_WRAPPER = "${final.buildPackages.sccache}/bin/sccache";
              SCCACHE_DIR = "/var/cache/sccache";
              RUSTFLAGS = "-C link-arg=-lc -C link-arg=-lgcc";
              preBuild = "unset ZSTD_SYS_USE_PKG_CONFIG";
              buildInputs = with final.pkgsStatic; [
                util-linuxMinimal
                (e2fsprogs.overrideAttrs (_: { doCheck = false; })).dev
              ];
              buildType = "release";
              cargoBuildFlags = [ "-p" "microhop" "--features" "nixos" ];
              doCheck = false;
              stripAllList = [ "bin" ];
              postPatch = ''
                python3 ${./patches/microhop-fix-mount-after-fsck.py}
              '';
            };
          in {
          microhop = (microhop.packages.${system}.microhop).overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ final.buildPackages.sccache final.buildPackages.python3 ];
            RUSTC_WRAPPER = "${final.buildPackages.sccache}/bin/sccache";
            SCCACHE_DIR = "/var/cache/sccache";
            # musl static: -lc must come after -lblkid; zstd-sys must use bundled source
            RUSTFLAGS = (old.RUSTFLAGS or "") + " -C link-arg=-lc";
            preBuild = (old.preBuild or "") + ''
              unset ZSTD_SYS_USE_PKG_CONFIG
            '';
            MICROHOP_BINARY_PATH = "${patchedMicrohopBin}/bin/microhop";
          });
        })
        (import "${mobile-nixos-src}/overlay/overlay.nix")
      ];

      baseModules = moduleList ++ [
        "${mobile-nixos-src}/devices/oneplus-enchilada"
        {
          mobile.enable = true;
          networking.hostName = "phoneputer";
          system.stateVersion = "26.05";
          nixpkgs.overlays = commonOverlays;
          nixpkgs.config.allowUnfree = true;
          nixpkgs.buildPlatform.system = builtins.currentSystem;
        }
        agenix.nixosModules.default
        ./configuration.nix
        ./firmware.nix
      ];
    in {
      nixosConfigurations = {
        phoneputer = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit bengalos-firmware sdm845-firmware; };
          modules = baseModules;
        };

        phoneputer-full = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit bengalos-firmware sdm845-firmware tuxdoctor; };
          modules = baseModules ++ [
            { nixpkgs.overlays = commonOverlays ++ [ rust-overlay.overlays.default ]; }
            ./phosh.nix
          ];
        };
      };
    };
}
