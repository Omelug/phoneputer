# Phosh DE for phoneputer-phosh variant.
# Requires a normal user — Phosh can't run as root.
# WiFi: NetworkManager replaces wpa_supplicant; configure eduroam via Phosh settings after boot.
{ config, lib, pkgs, bengalos-firmware, tuxdoctor, ... }:
let
  # rustc 1.92 via rust-overlay: gtk4 crates (glib-sys 0.22.6+) require 1.92; ashpd let-chains need ≥1.88.
  # rust-overlay overlay injected in flake.nix → pkgs.rust-bin available here.
  rust192 = pkgs.rust-bin.stable."1.92.0".default;
  rustPlatform192 = pkgs.makeRustPlatform { cargo = rust192; rustc = rust192; };

  buildTD = { pname, subdir, features ? [] }: rustPlatform192.buildRustPackage {
    inherit pname;
    version = "0.1.0";
    src = tuxdoctor;
    cargoLock.lockFile = "${tuxdoctor}/Cargo.lock";
    buildAndTestSubdir = subdir;
    buildFeatures = features;
    nativeBuildInputs = with pkgs; [ pkg-config rustPlatform.bindgenHook ]
      ++ lib.optionals (builtins.elem "gtk" features) [ wrapGAppsHook4 gtk4 libadwaita ];
    buildInputs = with pkgs; [ libcamera glib openssl ]
      ++ lib.optionals (builtins.elem "gtk" features) [ gtk4 libadwaita alsa-lib ];
    doCheck = false;
  };
  tuxdoctor-daemon = buildTD { pname = "tuxdoctor-daemon"; subdir = "daemon"; };
  tuxdoctor-gtk-ui = buildTD { pname = "tuxdoctor-gtk-ui"; subdir = "ui"; features = ["gtk"]; };
  # find_daemon_executable() hardcodes /usr/libexec (NIX_PREFIX not set at compile time).
  # Workaround: shell wrapper starts the daemon explicitly before launching the UI.
  tuxdoctor-launcher = pkgs.writeShellScript "tuxdoctor" ''
    sock="''${XDG_RUNTIME_DIR:-/tmp}/tuxdoctor.sock"
    if ! [ -S "$sock" ]; then
        ${tuxdoctor-daemon}/bin/tuxdoctor-daemon &
        i=0
        while ! [ -S "$sock" ] && [ $i -lt 50 ]; do
            sleep 0.1
            i=$((i+1))
        done
    fi
    exec ${tuxdoctor-gtk-ui}/bin/tuxdoctor-gtk "$@"
  '';
  tuxdoctor-gtk = pkgs.runCommand "tuxdoctor-gtk" {} ''
    mkdir -p $out/bin $out/share/applications $out/share/icons/hicolor/256x256/apps
    ln -s ${tuxdoctor-launcher} $out/bin/tuxdoctor
    ln -s ${tuxdoctor-daemon}/bin/tuxdoctor-daemon $out/bin/tuxdoctor-daemon
    cp ${tuxdoctor}/packaging/desktop/tuxdoctor.png \
      $out/share/icons/hicolor/256x256/apps/tuxdoctor.png
    cat > $out/share/applications/tuxdoctor.desktop << 'DESKTOP'
[Desktop Entry]
Name=TuxDoctor
Comment=Hardware diagnostics
Exec=tuxdoctor
Icon=tuxdoctor
Type=Application
Categories=System;
DESKTOP
  '';
in
{
  # IPA calibration YAML for imx519/imx376/imx371 — from postmarketOS pmaports via BengalOS.
  # LIBCAMERA_IPA_CONFIG_PATH makes libcamera search /etc/libcamera/ipa/<module>/ first.
  # imx371 (front) still shows wrong colours — needs quad-Bayer CFA patch (libcamera 0.7.2+).
  environment.etc."libcamera/ipa/simple/imx519.yaml".source = ./libcamera-ipa/imx519.yaml;
  environment.etc."libcamera/ipa/simple/imx376.yaml".source = ./libcamera-ipa/imx376.yaml;
  environment.etc."libcamera/ipa/simple/imx371.yaml".source = ./libcamera-ipa/imx371.yaml;
  environment.sessionVariables.LIBCAMERA_IPA_CONFIG_PATH = "/etc/libcamera/ipa";

  age.secrets.nixos-password = {
    file = ./secrets/nixos-password.age;
    owner = "nixos";
  };

  users.users.nixos = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.nixos-password.path;
    extraGroups = [ "wheel" "video" "audio" "networkmanager" "dialout" "feedbackd" ];
  };

  # NetworkManager for Phosh WiFi settings (replaces wpa_supplicant from configuration.nix)
  networking.wireless.enable = lib.mkForce false;
  networking.networkmanager.enable = true;

  services.desktopManager.phosh = {
    enable = true;
    user = "nixos";
    group = "users";
  };

  # phosh module defaults to TTY7 which is not the active VT at boot →
  # logind session times out waiting to become active. TTY1 is the active VT
  # at boot so the session is immediately active, no VT switch needed.
  systemd.services.phosh.serviceConfig.TTYPath = lib.mkForce "/dev/tty1";
  systemd.services.phosh.serviceConfig.UtmpIdentifier = lib.mkForce "tty1";
  # PAMName=login has required pam_loginuid (fails: audit_enabled=0) and pam_lastlog
  # (fails: /var/log/lastlog absent on rootfs overlay). Use phosh PAM service instead:
  # it's minimal (pam_unix + pam_env) and works. Add startSession for logind registration.
  systemd.services.phosh.serviceConfig.PAMName = lib.mkForce "phosh";
  security.pam.services.phosh.startSession = true;
  # Disable getty and autovt on TTY1 — both fight phosh for exclusive TTY1 access
  systemd.services."getty@tty1".enable = false;
  systemd.services."autovt@tty1".enable = false;
  # Prevent logind from auto-spawning any VTs (phone has no physical VT switcher)
  services.logind.settings.Login = { NAutoVTs = 0; ReserveVT = 0; };

  # Firmware: GPU (a630_zap), WiFi (ath10k WCN3990), modem/DSP, BT NVM.
  # Source: firmware-oneplus-sdm845 (sdm845-mainline GitLab) — same source as mobile-nixos uses.
  # Kernel DT requests firmware at qcom/sdm845/OnePlus/enchilada/ — firmware bundle has oneplus6/ path, remap it.
  # compressFirmware = false: GPU mbn loader expects uncompressed data.
  hardware.firmware = [
    ((pkgs.runCommand "enchilada-all-firmware" {
      sdm845fw = pkgs.fetchFromGitLab {
        owner = "sdm845-mainline";
        repo = "firmware-oneplus-sdm845";
        rev = "3ec855b2247291c79652b319dfe93f7747363c86";
        sha256 = "sha256-7CaXWOpao+vuFA7xknzbLml2hxTlmuzFCEM99aLD2uk=";
      };
    } ''
      mkdir -p $out/lib/firmware

      # GPU zap shader — BengalOS has enchilada-specific build, keep it
      cp -r ${bengalos-firmware}/sdm845/firmware/* $out/lib/firmware/
      chmod -R u+w $out/lib/firmware

      # Base firmware (modem, DSP, WiFi board, BT) from firmware-oneplus-sdm845
      # Replicate mobile-nixos's oneplus-sdm845-firmware build: flatten postmarketos/ dir
      cp -r $sdm845fw/lib/firmware/* $out/lib/firmware/
      chmod -R u+w $out/lib/firmware
      if [ -d $out/lib/firmware/postmarketos ]; then
        cp -r $out/lib/firmware/postmarketos/. $out/lib/firmware/
        rm -rf $out/lib/firmware/postmarketos
      fi

      # WiFi firmware-5.bin: not in oneplus-sdm845 bundle, comes from linux-firmware
      mkdir -p $out/lib/firmware/ath10k/WCN3990/hw1.0
      cp ${pkgs.linux-firmware}/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin \
        $out/lib/firmware/ath10k/WCN3990/hw1.0/

      # Remap oneplus6/ → OnePlus/enchilada/ (kernel DT firmware-name path for enchilada)
      if [ -d $out/lib/firmware/qcom/sdm845/oneplus6 ]; then
        mkdir -p $out/lib/firmware/qcom/sdm845/OnePlus/enchilada
        cp -rn $out/lib/firmware/qcom/sdm845/oneplus6/. \
          $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/
      fi
      if [ -d $out/lib/firmware/qca/oneplus6 ]; then
        mkdir -p $out/lib/firmware/qca/OnePlus/enchilada
        cp -rn $out/lib/firmware/qca/oneplus6/. \
          $out/lib/firmware/qca/OnePlus/enchilada/
      fi
    '') // { compressFirmware = false; })
  ];

  # adreno zap shader probes early (stage-1) — firmware_class.path must be in cmdline
  # so it's set before any driver probes. Points to combined nix store firmware (stage-2+).
  boot.kernelParams = [ "firmware_class.path=${config.hardware.firmware}/lib/firmware" ];

  # a630_zap.mbn in stage-1 initrd: adreno probes at t≈2s before nix store mounts.
  # firmware_class.path points to nix store (unavailable in initrd), so put the
  # zap shader directly in the initrd where the kernel's default /lib/firmware lookup works.
  mobile.boot.stage-1.firmware = [
    (pkgs.runCommand "a630-zap-enchilada-initrd" {} ''
      mkdir -p $out/lib/firmware/qcom/sdm845/OnePlus/enchilada
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn
    '')
  ];

  hardware.sensor.iio.enable = true;

  # UPower: battery indicator in Phosh reads from UPower; mobile-nixos doesn't enable it automatically.
  # Battery gauge: bq27441-battery@55 (ti,bq27411) is DT-enabled and auto-probes via bq27xxx_battery_i2c.
  # Kernel patch adds 0x7411 device type alias (chip returns 0x7411 instead of expected 0x0421).
  services.upower.enable = true;

  # Flatpak: try apps before committing them to nixpkgs config.
  # Workflow: flatpak install flathub <id> → test → add nixpkgs pkg to phosh.nix → done.
  services.flatpak.enable = true;
  xdg.portal.enable = true;
  xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gnome ];
  xdg.icons.enable = true;
  systemd.services.flatpak-add-flathub = {
    description = "Add Flathub remote";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.flatpak}/bin/flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo";
    };
  };

  fonts.packages = [ pkgs.noto-fonts ];

  # Megapixels with injected enchilada config — app looks only in its own Nix store share dir.
  # Pipeline from DTB: IMX519→CAMSS port0→csiphy0, IMX376K→CAMSS port1→csiphy1.
  # Entity names from kernel v4l2_i2c_subdev_init: "imx519 16-001a", "imx376 17-0010".
  # csid/vfe routing: csiphy0→csid2→vfe2 (main), csiphy1→csid1→vfe1 (front) — adjust if camera fails.

  # Disable Phosh lock screen — passcode not usable on this device.
  # Monospace font: AdwaitaMono and JetBrains Mono both look too wide on phone.
  # Noto Sans Mono is compact; locks=true overrides any user-level dconf (default wasn't applying).
  programs.dconf.enable = true;
  programs.dconf.profiles.user.databases = [{
    locks = [
      "/org/gnome/desktop/interface/monospace-font-name"
    ];
    settings = {
      "org/gnome/desktop/screensaver".lock-enabled = false;
      "org/gnome/desktop/interface".monospace-font-name = "Noto Sans Mono 9";
    };
  }];

  # PulseAudio for audio (PipeWire audio caused silent output on SDM845).
  services.pulseaudio.enable = true;

  # PipeWire for camera portal only (NixOS module generates broken stubs when PulseAudio coexists).
  # Bypass the module: define socket/service manually (packages added to systemPackages below).
  systemd.user.sockets.pipewire = {
    description = "PipeWire Multimedia System Service Socket";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      Priority = 6;
      Backlog = 5;
      ListenStream = "%t/pipewire-0";
    };
  };

  systemd.user.services.pipewire = {
    description = "PipeWire Multimedia Service";
    after = [ "pipewire.socket" ];
    requires = [ "pipewire.socket" ];
    serviceConfig = {
      ExecStart = "${pkgs.pipewire}/bin/pipewire";
      Restart = "on-failure";
    };
  };

  systemd.user.services.wireplumber = {
    description = "WirePlumber";
    after = [ "pipewire.service" ];
    bindsTo = [ "pipewire.service" ];
    wantedBy = [ "pipewire.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.wireplumber}/bin/wireplumber";
      Restart = "on-failure";
    };
  };

  programs.calls.enable = true;

  # Device configs for tuxdoctor: daemon searches /etc/tuxdoctor/configs at test runtime.
  # symlink the whole configs dir so all device JSON files are findable.
  environment.etc."tuxdoctor/configs".source = "${tuxdoctor}/shared/configs";

  environment.systemPackages = with pkgs; [
    pipewire wireplumber  # camera portal (PipeWire daemon, no audio shims)
    epiphany         # browser (adaptive, default)
    firefox-mobile   # Firefox with mobile-config-firefox (touch UI, proper viewport)
    gnome-console    # terminal
    cameractrls      # camera controls GUI (v4l2 — BengalOS adds this for qcom)
    gnome-clocks     # clocks / alarms / timezones
    gnome-screenshot   # screenshots
    nautilus           # file manager
    clapper            # adaptive video player (GTK4/libadwaita)
    chatty             # SMS + Matrix/XMPP messaging
    gnome-contacts     # contacts
    gnome-calendar     # calendar
    gnome-maps         # maps
    lollypop           # music player (adaptive)
    newsflash          # RSS reader (GTK4/libadwaita, adaptive)
    gnome-calculator   # calculator
    snapshot            # GNOME camera (libcamera pipeline — needs camera modules loaded)
    phosh-mobile-settings  # scale-to-fit toggle for non-adaptive apps + mobile tweaks
    v4l-utils          # media-ctl for camera pipeline debugging
    htop
    rsync              # needed by rebuild-phosh-on-phone Makefile target
    tuxdoctor-gtk      # hardware diagnostics (camera, sensors, battery)
    sccache            # Rust compiler cache (use: RUSTC_WRAPPER=sccache)
    d-spy              # D-Bus inspector
    sysprof            # system profiler
    tuba               # Mastodon/Fediverse client (adaptive)
    baobab             # disk usage analyzer
    loupe              # image viewer (GTK4/libadwaita, adaptive)
    gnome-logs         # systemd journal viewer
    papers             # document viewer (GTK4/libadwaita, adaptive)
    decoder            # QR code / barcode scanner + encoder (adaptive)
  ];

  # modules.dep missing from kernel build — generate it in /run so modprobe works.
  # Kernel dir is read-only in the Nix store; tmpfs /run/modules holds the dep files.
  systemd.services.generate-modules-dep = {
    description = "Generate modules.dep in tmpfs (missing from kernel build)";
    wantedBy = [ "sysinit.target" ];
    before = [ "sysinit.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "gen-modules-dep" ''
        kver=$(uname -r)
        src=/run/booted-system/kernel-modules/lib/modules/$kver
        dst=/run/modules/lib/modules/$kver
        mkdir -p "$dst"
        ln -sf "$src/kernel" "$dst/kernel"
        for f in "$src"/modules.*; do cp "$f" "$dst/"; done
        ${pkgs.kmod}/bin/depmod -b /run/modules "$kver"
      '';
    };
  };

  # Load touchscreen (rmi_i2c) and WiFi (ath10k_snoc) via modprobe with generated dep.
  # ath10k_snoc pulls in: cfg80211, mac80211, ath, ath10k_core, qrtr, rfkill automatically.
  # qrtr must be loaded before qrtr-ns.service (started by sdm845-modem quirk).
  systemd.services.load-phone-modules = {
    description = "Load touchscreen and WiFi kernel modules";
    wantedBy = [ "network-pre.target" "phosh.service" ];
    before = [ "network-pre.target" "phosh.service" ];
    after = [ "generate-modules-dep.service" ];
    requires = [ "generate-modules-dep.service" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "load-phone-modules" ''
        mp="${pkgs.kmod}/bin/modprobe --dirname /run/modules"
        $mp rmi_i2c     || true
        $mp pmi8998_fg  || true
        $mp ath10k_snoc || true
        $mp imx519      || true
        $mp imx376      || true
        $mp qcom_camss  || true
      '';
    };
  };

  # msm-modem-uim-selection from mobile-nixos uses set -e and fails when:
  # - no SIM is inserted (slot detection returns empty)
  # - modem QMI isn't ready yet
  # Patch: exit 0 gracefully when no slot found instead of passing empty slot= to qmicli.
  systemd.services.msm-modem-uim-selection.serviceConfig.ExecStart = lib.mkForce (
    pkgs.writeShellScript "msm-modem-uim-selection-start" ''
      QMICLI_MODEM="qmicli --silent -pd qrtr://0"
      QMI_CARDS=$($QMICLI_MODEM --uim-get-card-status) || exit 0
      if ! printf "%s" "$QMI_CARDS" | grep -Fq "Primary GW:   session doesn't exist"; then
        $QMICLI_MODEM --uim-change-provisioning-session='activate=no,session-type=primary-gw-provisioning' > /dev/null || true
      fi
      FIRST_PRESENT_SLOT=$(printf "%s" "$QMI_CARDS" | grep "Card state: 'present'" -m1 -B1 | head -n1 | cut -c7-7)
      FIRST_PRESENT_AID=$(printf "%s" "$QMI_CARDS" | grep "usim (2)" -m1 -A3 | tail -n1 | awk '{print $1}')
      [ -z "$FIRST_PRESENT_SLOT" ] && exit 0
      $QMICLI_MODEM --uim-change-provisioning-session="slot=$FIRST_PRESENT_SLOT,activate=yes,session-type=primary-gw-provisioning,aid=$FIRST_PRESENT_AID" > /dev/null
    ''
  );

  # growfs-root + growpart caused ext4 group-bitmap corruption and emergency_ro remount.
  # Disable partition/filesystem auto-grow — partition is already sized correctly.
  boot.growPartition = false;

  # Waydroid: Android container for running F-Droid/Android apps.
  # Kernel has ANDROID_BINDER_IPC=y, PSI=y, MEMFD_CREATE=y — all requirements met.
  # After first deploy: run `waydroid init` once to download Android image (~500 MB).
  virtualisation.waydroid.enable = true;

  # Build on phone with ccache (C/C++, kernel) and sccache (Rust) for fast rebuilds.
  # sccache usage: RUSTC_WRAPPER=sccache cargo build  (or set in ~/.cargo/config.toml)
  programs.ccache.enable = true;
  nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" "/var/cache/sccache" ];

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  systemd.tmpfiles.rules = [ "d /var/cache/sccache 0770 root nixbld - -" ];

  # Additional Nix binary caches: nix-community has many community packages pre-built.
  # Multiple substituters are tried in order; cache.nixos.org is the default first.
  nix.settings.substituters = [
    "https://cache.nixos.org"
    "https://nix-community.cachix.org"
    "https://nixos-mobile.cachix.org"
    "https://neonfuz.cachix.org"
  ];
  nix.settings.trusted-public-keys = [
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Bg="
    "nixos-mobile.cachix.org-1:gBUGwrRtHqwaUv9buKZmzS4FAZESBkXpYtptyoEOu20="
    "neonfuz.cachix.org-1:t8OAM0x4HFrxMlS/mHq789CwXEswTcmcYAW/OjuH+Lc="
  ];
}
