# Called via pkgs.callPackage — callPackage wraps result with makeOverridable,
# which NixOS kernel.nix requires (super.kernel.override for randstructSeed).
{ mobile-nixos, fetchFromGitea, stdenv, buildPackages, python3, zstd, ... }:
let
  # Must match rev/hash set by patches/mobile-nixos-next-0008-*.patch
  kernelSrc = fetchFromGitea {
    domain = "codeberg.org";
    owner = "sdm845";
    repo = "linux";
    rev = "896b206a102a6e84b171af48df107688e7932f57";
    hash = "sha256-G8a2kaxhrA1o/pC7gOYGumNvoheojN5QGwJOFe40lWA=";
  };

  configfile = stdenv.mkDerivation {
    name = "sdm845-minimal-kernel-config";
    src = kernelSrc;
    # buildPackages.gcc = build-platform native gcc for HOSTCC (see patch 0002)
    nativeBuildInputs = [
      buildPackages.gnumake
      buildPackages.buildPackages.gcc
      buildPackages.bc
      buildPackages.bison
      buildPackages.flex
      buildPackages.perl
      buildPackages.python3
    ];
    buildPhase = ''
      export ARCH=arm64
      export KCONFIG_CONFIG=$PWD/.config
      make defconfig
      if [ -f arch/arm64/configs/sdm845.config ]; then
        scripts/kconfig/merge_config.sh -m .config arch/arm64/configs/sdm845.config
      fi
      scripts/kconfig/merge_config.sh -m .config ${./sdm845-minimal.config}
      cat >> .config <<EOF
CONFIG_DEVTMPFS=y
CONFIG_CGROUPS=y
CONFIG_INOTIFY_USER=y
CONFIG_SIGNALFD=y
CONFIG_TIMERFD=y
CONFIG_EPOLL=y
CONFIG_NET=y
CONFIG_SYSFS=y
CONFIG_PROC_FS=y
CONFIG_FHANDLE=y
CONFIG_CRYPTO_HMAC=y
CONFIG_CRYPTO_SHA256=y
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_TMPFS_XATTR=y
CONFIG_SECCOMP=y
CONFIG_TMPFS=y
CONFIG_BLK_DEV_INITRD=y
CONFIG_BINFMT_ELF=y
CONFIG_UNIX=y
CONFIG_GPIO_SHARED_PROXY=y
EOF
      make olddefconfig
      cp .config config
    '';
    installPhase = "cp config $out";
  };
in
mobile-nixos.kernel-builder {
  version = "7.4.0-rc3-next-20261120";
  configfile = configfile;
  src = kernelSrc;
  patches = [];
  nativeBuildInputs = [ python3 zstd buildPackages.sccache ];
  SCCACHE_DIR = "/var/cache/sccache";
  SCCACHE_NO_DAEMON = "1";
  # ponytail: kernel-builder sets CC to an absolute nix store path, so PATH symlinks are ignored.
  # Override CC via makeFlagsArray in preBuild (runs after configurePhase/kconfig checks,
  # before actual .c compilation). The wrapper calls sccache with the real compiler as first arg.
  preBuild = ''
    mkdir -p "$TMPDIR/cc-wrappers"
    printf '#!/bin/sh\nexec ${buildPackages.sccache}/bin/sccache ${stdenv.cc}/bin/${stdenv.cc.targetPrefix}cc "$@"\n' \
      > "$TMPDIR/cc-wrappers/wrapped-cc"
    chmod +x "$TMPDIR/cc-wrappers/wrapped-cc"
    makeFlagsArray+=("CC=$TMPDIR/cc-wrappers/wrapped-cc")
  '';
  installTargets = [];
  postInstall = ''
    cp -v "$buildRoot/arch/arm64/boot/Image.gz" "$out/Image.gz"
    ln -sv Image.gz "$out/vmlinuz" || true
  '';
  isModular = true;
  isCompressed = "gz";
}
