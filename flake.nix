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
          ./patches/mobile-nixos-next-0008-sdm845-kernel-7.4-rc3.patch
          ./patches/mobile-nixos-next-0009-kernel-config-binder-7x.patch
          ./patches/mobile-nixos-next-0010-sdm845-kernel-sccache.patch
        ];
      };
      moduleList = import "${mobile-nixos-src}/modules/module-list.nix";

      commonOverlays = [
        (final: prev: {
          # ponytail: default features include cloud backends (azure, gcs, s3, redis, opendal) — OOMs homeserver linker
          sccache = prev.sccache.overrideAttrs (_: { cargoBuildNoDefaultFeatures = true; buildFeatures = [ "dist-client" "dist-server" ]; });
          # ponytail: ministream cross-build: .require(can_run_host_binaries()) errors because
          # can_run_host_binaries()=false without binfmt QEMU on homeserver. Remove the guard so
          # find_program runs normally (gobject-introspection-wrapped is in nativeBuildInputs).
          ministream = prev.ministream.overrideAttrs (old: {
            mesonFlags = builtins.map
              (f: if f == "-Dintrospection=enabled" then "-Dintrospection=auto" else f)
              (old.mesonFlags or []);
            postPatch = (old.postPatch or "") + ''
              sed -i 's/\.require(meson\.can_run_host_binaries())//' meson.build || true
            '';
          });
          # ponytail: gupnp-av cross-build failures:
          # 1. doc/meson.build references gupnp_av_gir (only defined with introspection=true) → skip doc subdir
          # 2. nixpkgs declares a devdoc output that's never created when docs are disabled → mkdir it
          # 3. vapi is generated from gir (can't run aarch64 binary on x86_64 for gir-scanner), so disable
          #    for aarch64 cross. Copy the architecture-independent vapi from native (x86_64) gupnp-av.dev
          #    so downstream Vala consumers (rygel) can find gupnp-av-1.0.vapi.
          gupnp-av = prev.gupnp-av.overrideAttrs (old: {
            mesonFlags = (old.mesonFlags or []) ++
              (if final.stdenv.hostPlatform.isAarch64
               then [ "-Dintrospection=false" "-Dvapi=false" ]
               else []);
            postPatch = (old.postPatch or "") + ''
              sed -i "/subdir('doc')/d" meson.build || true
            '';
            postInstall = (old.postInstall or "") + ''
              mkdir -p $devdoc
            '' + (if final.stdenv.hostPlatform.isAarch64 then ''
              mkdir -p $dev/share/vala/vapi
              cp ${final.buildPackages.gupnp-av.dev}/share/vala/vapi/gupnp-av* $dev/share/vala/vapi/ 2>/dev/null || true
            '' else "");
          });
          # ponytail: DISABLE_GO=ON skips Go codegen that CGo-links with cross-compiler; symbolPrefix=null skips separate symbols runCommand
          # doCheck=false: 5.12.0 renamed check target run_tests → all_tests, nixpkgs still passes run_tests
          aws-lc = (prev.aws-lc.override { symbolPrefix = null; }).overrideAttrs (old: {
            cmakeFlags = (old.cmakeFlags or []) ++ [ "-DDISABLE_GO=ON" ];
            doCheck = false;
          });
          # execline 2.9.9.2: two pkg-config issues in cross-builds:
          # 1. configure (line 270) calls plain `pkg-config` but cross-wrapper only provides
          #    `aarch64-pkg-config` → add buildPackages.pkg-config so plain name is in PATH.
          # 2. postInstall compiles execlineb-wrapper.c via $(pkg-config …) with cross paths;
          #    use explicit skalibs paths instead.
          # NOTE: do NOT filter --enable-pkgconfig here — that flag controls .pc file generation.
          # Removing it prevents libexecline.pc from being written, breaking downstream s6/s6-rc builds.
          execline = prev.execline.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ final.buildPackages.pkg-config ];
            preConfigure = (old.preConfigure or "") + ''
              mkdir -p "$TMPDIR/pkgconfig-shim"
              ln -sf ${final.buildPackages.pkg-config}/bin/${final.stdenv.hostPlatform.config}-pkg-config "$TMPDIR/pkgconfig-shim/pkg-config"
              export PATH="$TMPDIR/pkgconfig-shim:$PATH"
            '';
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
            nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ final.buildPackages.pkg-config ];
            preConfigure = (old.preConfigure or "") + ''
              mkdir -p "$TMPDIR/pkgconfig-shim"
              ln -sf ${final.buildPackages.pkg-config}/bin/${final.stdenv.hostPlatform.config}-pkg-config "$TMPDIR/pkgconfig-shim/pkg-config"
              export PATH="$TMPDIR/pkgconfig-shim:$PATH"
            '';
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev ];
          });
          s6-linux-init = (prev.s6-linux-init.override { execline = final.execline; s6 = final.s6; }).overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ final.buildPackages.pkg-config ];
            preConfigure = (old.preConfigure or "") + ''
              mkdir -p "$TMPDIR/pkgconfig-shim"
              ln -sf ${final.buildPackages.pkg-config}/bin/${final.stdenv.hostPlatform.config}-pkg-config "$TMPDIR/pkgconfig-shim/pkg-config"
              export PATH="$TMPDIR/pkgconfig-shim:$PATH"
            '';
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev final.s6.dev ];
          });
          s6-rc = (prev.s6-rc.override { execline = final.execline; s6 = final.s6; }).overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ final.buildPackages.pkg-config ];
            preConfigure = (old.preConfigure or "") + ''
              mkdir -p "$TMPDIR/pkgconfig-shim"
              ln -sf ${final.buildPackages.pkg-config}/bin/${final.stdenv.hostPlatform.config}-pkg-config "$TMPDIR/pkgconfig-shim/pkg-config"
              export PATH="$TMPDIR/pkgconfig-shim:$PATH"
            '';
            buildInputs = (old.buildInputs or []) ++ [ final.execline.dev final.s6.dev ];
          });
          # ponytail: power-profiles-daemon 0.30 cross-build: src/meson.build:129 runs argparse-manpage
          # on powerprofilesctl (a Python script that imports gi.repository at import time).
          # gi.repository is not available in the BUILD Python env → fails with status 1.
          # Fix: remove the argparse-manpage man-page generation from src/meson.build.
          # ponytail: gst-thumbnailers 1.1.0 cross-build: meson calls cargo without --target, so cargo
          # defaults to the host (x86_64) but pkg-config supplies aarch64 -L paths → linker fails.
          # With CARGO_BUILD_TARGET set, cargo emits to cargo-target/<triple>/release/ not cargo-target/release/.
          # Meson constructs the path via variables (sed meson.build doesn't match). Cargo also creates
          # cargo-target/release/ itself for host artifacts → symlink conflicts. Solution: patch the
          # generated build.ninja in preBuild where paths are fully expanded.
          gst-thumbnailers = prev.gst-thumbnailers.overrideAttrs (old: {
            preConfigure = (old.preConfigure or "") + ''
              export CARGO_BUILD_TARGET="${final.stdenv.hostPlatform.config}"
              export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER="${final.stdenv.cc}/bin/${final.stdenv.hostPlatform.config}-cc"
            '';
            preBuild = (old.preBuild or "") + ''
              sed -i "s|cargo-target/release/|cargo-target/${final.stdenv.hostPlatform.config}/release/|g" build.ninja || true
            '';
          });
          # ponytail: gnome-tour 50.0 cross-build: same cargo/CARGO_BUILD_TARGET issue.
          # --target-dir is build/src; binary at src/<triple>/release/; cp uses src/release/.
          # Same fix: patch build.ninja after meson setup.
          gnome-tour = prev.gnome-tour.overrideAttrs (old: {
            preConfigure = (old.preConfigure or "") + ''
              export CARGO_BUILD_TARGET="${final.stdenv.hostPlatform.config}"
              export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER="${final.stdenv.cc}/bin/${final.stdenv.hostPlatform.config}-cc"
            '';
            preBuild = (old.preBuild or "") + ''
              sed -i "s|src/release/gnome-tour|src/${final.stdenv.hostPlatform.config}/release/gnome-tour|g" build.ninja || true
            '';
          });
          # ponytail: glycin-thumbnailer 2.2.1 meson.build:31 calls meson.get_external_property('rust_target')
          # but nixpkgs cross-file doesn't set rust_target — substitute the host platform triple directly.
          glycin-thumbnailer = prev.glycin-thumbnailer.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              sed -i "s/meson.get_external_property('rust_target')/'${final.stdenv.hostPlatform.config}'/" meson.build || true
            '';
          });
          # ponytail: rygel 46.0 cross-build:
          # 1. tests use gupnp-av-1.0 vapi → remove tests subdir
          # 2. introspection step needs GUPnPAV-1.0.gir which isn't available in cross → disable
          rygel = prev.rygel.overrideAttrs (old: {
            mesonFlags = (old.mesonFlags or []) ++ [ "-Dintrospection=disabled" ];
            postPatch = (old.postPatch or "") + ''
              sed -i "/subdir('tests')/d" meson.build || true
            '';
          });
          power-profiles-daemon = prev.power-profiles-daemon.overrideAttrs (old: {
            mesonFlags = (builtins.filter
              (f: !(final.lib.hasPrefix "-Dzshcomp=" f))
              (old.mesonFlags or []))
              ++ [ "-Dmanpage=disabled" "-Dbashcomp=disabled" "-Dzshcomp=" ];
          });
          # ponytail: cross-compile failures in mesa for SDM845 — guard to aarch64 target only.
          # Host (x86_64) mesa must NOT be touched: nixpkgs still expects libRusticlOpenCL.so
          # in the opencl output even when rusticl is disabled, causing patchelf failure.
          # - imagination/pdsc: pdsc_precomp cross tool missing
          # - gallium-rusticl + teflon: not needed on mobile, keep disabled
          # - NIR rust bindings (mesa 26.3+): bindgen targets aarch64 but nativeBuildInputs
          #   supply x86_64 glibc headers → __float128/regparm errors (x86-only).
          #   Fix: after meson setup, patch all ninja files to replace x86_64 glibc include
          #   (glibc-<version>/include, version starts with digit) with aarch64 glibc include.
          mesa =
            if final.stdenv.hostPlatform.isAarch64
            then prev.mesa.overrideAttrs (old: {
              mesonFlags = (builtins.map (f:
                if final.lib.hasPrefix "-Dvulkan-drivers=" f
                then builtins.replaceStrings [",imagination" "imagination,"] ["" ""] f
                else if f == "-Dgallium-rusticl=true" then "-Dgallium-rusticl=false"
                else if f == "-Dteflon=true" then "-Dteflon=false"
                else f
              ) old.mesonFlags) ++ [ "-Dimagination-srv=false" ];
              postPatch = (old.postPatch or "") + ''
                sed -i 's/find_program.*pdsc_precomp.*/disabler()/' src/imagination/pdsc/meson.build || true
                find . -name "meson.build" | xargs grep -l "rust\.bindgen" | xargs sed -i \
                  -e "s|c_args : \[|c_args : ['-I${final.glibc.dev}/include',|g" \
                  -e "s|c_args: \[|c_args: ['-I${final.glibc.dev}/include',|g" || true
              '';
              # ponytail: postFixup has an explicit patchelf call on $opencl/lib/libRusticlOpenCL.so
              # and postInstall creates rusticl.icd pointing to it. Both fail when rusticl=false.
              postInstall = builtins.replaceStrings
                [ ''echo $opencl/lib/libRusticlOpenCL.so > $opencl/etc/OpenCL/vendors/rusticl.icd'' ]
                [ ''# rusticl disabled'' ]
                (old.postInstall or "");
              postFixup = builtins.replaceStrings
                [ "$opencl/lib/libRusticlOpenCL.so" ]
                [ "" ]
                (old.postFixup or "");
            })
            else prev.mesa;
        })
        (final: prev:
          let
            # Build the patched microhop init binary (inner build, mirrors microhop flake internals).
            # pkgs.microhop is actually microgen (initramfs generator); the real init binary
            # is built separately and passed via MICROHOP_BINARY_PATH — postPatch on the outer
            # derivation patches microgen's source but never reaches the init binary.
            #
            # Use pkgsCross from the BUILD platform (x86_64) instead of final.pkgsStatic
            # (aarch64 package set). final.pkgsStatic creates derivations with system=aarch64-linux
            # which homeserver (x86_64, no binfmt) cannot build. pkgsCross creates
            # system=x86_64-linux derivations that cross-compile to aarch64-musl-static.
            crossStatic = (nixpkgs.legacyPackages.${builtins.currentSystem}).pkgsCross.aarch64-multiplatform.pkgsStatic;
            e2fsckStaticPkg = crossStatic.e2fsprogs.overrideAttrs (_: { doCheck = false; });
            patchedMicrohopBin = crossStatic.rustPlatform.buildRustPackage {
              pname = "microhop";
              version = "0.2.1";
              src = microhop;
              cargoLock = {
                lockFile = "${microhop}/Cargo.lock";
                outputHashes."kmoddep-0.1.5" = "sha256-8Q2cL2YYpItJ/aIwiqhT3iAsMwzBemAem0deKHRxXDs=";
              };
              nativeBuildInputs = [ crossStatic.pkg-config final.buildPackages.rustPlatform.bindgenHook final.buildPackages.python3 final.buildPackages.sccache ];
              RUSTC_WRAPPER = "${final.buildPackages.sccache}/bin/sccache";
              SCCACHE_DIR = "/var/cache/sccache";
              RUSTFLAGS = "-C link-arg=-lc -C link-arg=-lgcc";
              preBuild = ''
                unset ZSTD_SYS_USE_PKG_CONFIG
                export BINDGEN_EXTRA_CLANG_ARGS="--target=aarch64-unknown-linux-musl -isystem ${crossStatic.musl.dev}/include"
              '';
              buildInputs = with crossStatic; [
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
          # ponytail: microgen (initramfs generator) runs on the build host, not the target.
          # Must use builtins.currentSystem (x86_64-linux) — ${system} = aarch64-linux pulls
          # aarch64-linux buildInputs (gettext-static, e2fsprogs-static) that homeserver can't build.
          microhop = (microhop.packages.${builtins.currentSystem}.microhop).overrideAttrs (old: {
            MICROHOP_BINARY_PATH = "${patchedMicrohopBin}/bin/microhop";
            # microgen embeds e2fsck at build time (include_bytes! in rdgen.rs) and
            # writes it to rootfs/bin/e2fsck during initramfs generation. The upstream
            # flake builds microgen for the x86_64 host, so without this override the
            # initrd gets an x86_64 e2fsck → execve on the phone fails with ENOEXEC.
            E2FSCK_BINARY_PATH = "${e2fsckStaticPkg}/bin/e2fsck";
            preBuild = (old.preBuild or "") + ''
              unset ZSTD_SYS_USE_PKG_CONFIG
            '';
          });
          # aarch64-musl-static e2fsck for the microhop initrd.
          # crossStatic = x86_64→aarch64-musl-static (system=x86_64-linux, buildable on homeserver).
          # Used both as microgen's embedded e2fsck and as pkgs.e2fsckStatic in patch 0007.
          e2fsckStatic = e2fsckStaticPkg;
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
        }
        agenix.nixosModules.default
        ./configuration.nix
        ./firmware.nix
      ];
    in {
      # Cross-compiled (x86_64 → aarch64) — built on homeserver.
      # native-configs.nix has the aarch64-native variants for building directly on the phone.
      nixosConfigurations = {
        # Minimal kernel, no Phosh — for quick kernel iteration / testing.
        phoneputer-minimal = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit bengalos-firmware sdm845-firmware; };
          modules = baseModules ++ [
            ./kernels/minimal-kernel-module.nix
          ];
        };

        # Full kernel, no Phosh — bootstrap image for first flash.
        # After flashing: nixos-rebuild switch .#phoneputer-full-native on the phone.
        phoneputer-bootstrap = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit bengalos-firmware sdm845-firmware; };
          modules = baseModules;
        };

        # Full kernel + Phosh — cross-compiled on homeserver.
        phoneputer-full = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit bengalos-firmware sdm845-firmware tuxdoctor; };
          modules = baseModules ++ [
            { nixpkgs.overlays = [ rust-overlay.overlays.default ]; }
            ./phosh.nix
          ];
        };
      } // (import ./native-configs.nix {
        inherit nixpkgs bengalos-firmware sdm845-firmware tuxdoctor rust-overlay baseModules;
      });
    };
}
