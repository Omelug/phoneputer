# Minimal kernel: SSH over USB, no display/audio/wireless.
# Kernel config fragment: kernels/sdm845-minimal.config
{ lib, pkgs, ... }:
let
  # Must match rev/hash set by patches/mobile-nixos-next-0008-*.patch
  kernelSrc = pkgs.fetchFromGitea {
    domain = "codeberg.org";
    owner = "sdm845";
    repo = "linux";
    rev = "896b206a102a6e84b171af48df107688e7932f57";
    hash = "sha256-G8a2kaxhrA1o/pC7gOYGumNvoheojN5QGwJOFe40lWA=";
  };

  configfile = pkgs.stdenv.mkDerivation {
    name = "sdm845-minimal-kernel-config";
    src = kernelSrc;
    # buildPackages.gcc = pkgs.buildPackages.buildPackages.gcc: native host gcc for HOSTCC
    # (plain gcc must be in PATH for kernel Makefile host tools — see patch 0002)
    nativeBuildInputs = with pkgs.buildPackages; [
      gnumake buildPackages.gcc bc bison flex perl python3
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
in {
  mobile.boot.stage-1.kernel.package = lib.mkForce (pkgs.mobile-nixos.kernel-builder {
    version = "7.4.0-rc3-next-20261120";
    configfile = configfile;
    src = kernelSrc;
    patches = [];
    nativeBuildInputs = with pkgs.buildPackages; [ python3 zstd ];
    installTargets = [];
    postInstall = ''
      cp -v "$buildRoot/arch/arm64/boot/Image.gz" "$out/Image.gz"
      ln -sv Image.gz "$out/vmlinuz" || true
    '';
    isModular = true;
    isCompressed = "gz";
  });

  # DRM disabled in config; no display modules to load in initrd
  mobile.boot.stage-1.microhop.modules = lib.mkForce [];
}
