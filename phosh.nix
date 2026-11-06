# Phosh DE for phoneputer-phosh variant.
# Requires a normal user — Phosh can't run as root.
# WiFi: NetworkManager replaces wpa_supplicant; configure eduroam via Phosh settings after boot.
{ config, lib, pkgs, bengalos-firmware, ... }:
{
  imports = [
    ./apps/tuxdoctor.nix
    ./apps/openvlak.nix
    #./apps/gnfc.nix
    ./apps/usb-networking.nix
  ];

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
    extraGroups = [ "wheel" "video" "audio" "networkmanager" "dialout" "feedbackd" "seat" ];
    openssh.authorizedKeys.keys = config.users.users.root.openssh.authorizedKeys.keys;
  };

  # NetworkManager for Phosh WiFi settings.
  # Do NOT force wireless.enable = false — NM sets it to mkDefault true to get wpa_supplicant installed.
  networking.networkmanager.enable = true;
  systemd.services.wpa_supplicant = {
    serviceConfig = {
      PrivateDevices = lib.mkForce false;
      ProtectSystem = lib.mkForce "no";
    };
    preStart = lib.mkForce "";
  };
  systemd.services.wpa_supplicant.script = lib.mkForce "";

  services.xserver.xkb.layout = "us,cz";

  services.desktopManager.phosh = {
    enable = true;
    user = "nixos";
    group = "users";
  };

    # Přesun Phosh z výchozího TTY7 na TTY1 (telefon nemá fyzické přepínání VT)
  systemd.services.phosh.serviceConfig = {
    TTYPath = lib.mkForce "/dev/tty1";
    UtmpIdentifier = lib.mkForce "tty1";
    PAMName = lib.mkForce "phosh";
  };
  security.pam.services.phosh.startSession = true;

    # Odstavení systémového getty a autovt, aby se netloukly s Phohem na TTY1
    systemd.services."getty@tty1".enable = false;
    systemd.services."autovt@tty1".enable = false;

    # Vypnutí automatického vytváření nepotřebných VT v logindu
    services.logind.settings.Login = { NAutoVTs = 0; ReserveVT = 0; };

  # seatd provides /run/seatd.sock — builtin seatd in phoc can't open /dev/tty0 without root.
  services.seatd.enable = true;

  # Force GLES2 renderer — Vulkan/turnip init fails (phoc 0.54 tries Vulkan first).
  # EGL paths: mobile-nixos overrides hardware.graphics so /run/opengl-driver isn't created;
  # set vendor/driver paths directly so libglvnd finds Mesa.
  systemd.services.phosh.environment = {
    WLR_RENDERER = "gles2";
    __EGL_VENDOR_LIBRARY_DIRS = "${config.hardware.graphics.package}/share/glvnd/egl_vendor.d";
    LIBGL_DRIVERS_PATH = "${config.hardware.graphics.package}/lib/dri";
  };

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
      mkdir -p $out/lib/firmware/qcom

      # Copy to device-specific path
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn

      # Also copy to root qcom path where mainline adreno driver searches in stage-1
      cp ${bengalos-firmware}/sdm845/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn \
         $out/lib/firmware/qcom/a630_zap.mbn
    '')
  ];

  hardware.sensor.iio.enable = true;
  hardware.graphics.enable = true;

  # UPower: battery indicator in Phosh reads from UPower; mobile-nixos doesn't enable it automatically.
  # Battery gauge: bq27441-battery@55 (ti,bq27411) is DT-enabled and auto-probes via bq27xxx_battery_i2c.
  # Kernel patch adds 0x7411 device type alias (chip returns 0x7411 instead of expected 0x0421).
  services.upower.enable = true;

  # Flatpak: try apps before committing them to nixpkgs config.
  # Workflow: flatpak install flathub <id> → test → add nixpkgs pkg to phosh.nix → done.
  #services.flatpak.enable = true;
  #xdg.portal.enable = true;
  #xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gnome ];
  #xdg.icons.enable = true;
  #systemd.services.flatpak-add-flathub = {
  #  wantedBy = [ "multi-user.target" ];
  #  after = [ "network-online.target" ];
  #  wants = [ "network-online.target" ];
  #  serviceConfig = {
  #    Type = "oneshot";
  #    RemainAfterExit = true;
  #    ExecStart = pkgs.writeShellScript "flatpak-add-flathub" ''
  #      ${pkgs.flatpak}/bin/flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
  #    '';
  #  };
  #};

  fonts.packages = [ pkgs.noto-fonts ];

  # Disable Phosh lock screen — passcode not usable on this device.
  # Monospace font: AdwaitaMono and JetBrains Mono both look too wide on phone.
  # Noto Sans Mono is compact; locks=true overrides any user-level dconf (default wasn't applying).
  programs.dconf.enable = true;
  programs.dconf.profiles.user.databases = [{
    locks = [ "/org/gnome/desktop/interface/monospace-font-name" ];
    settings = {
      "org/gnome/desktop/screensaver".lock-enabled = false;
      "org/gnome/desktop/interface".monospace-font-name = "Noto Sans Mono 9";
      # Remove stevia from allow-important so it cannot override the silent profile.
      # Default list is ['mobi.phosh.Stevia','org.sigxcpu.FbdAlertSlider','org.gnome.clocks','sm.puri.OSK0'].
      "org/sigxcpu/feedbackd".allow-important = [ "org.sigxcpu.FbdAlertSlider" "org.gnome.clocks" ];
    };
  }];

  # PulseAudio for audio (PipeWire audio caused silent output on SDM845).
   services.pulseaudio = {
      enable = true;
      support32Bit = true;
      package = pkgs.pulseaudio;
    };

  # PipeWire for camera portal only (NixOS module generates broken stubs when PulseAudio coexists).
  # Bypass the module: define socket/service manually (packages added to systemPackages below).
  systemd.user.sockets.pipewire = {
    description = "PipeWire Multimedia System Service Socket";
    wantedBy = [ "sockets.target" ];
    socketConfig = { Priority = 6; Backlog = 5; ListenStream = "%t/pipewire-0"; };
  };
  systemd.user.services.pipewire = {
    description = "PipeWire Multimedia Service";
    after = [ "pipewire.socket" ];
    requires = [ "pipewire.socket" ];
    serviceConfig = { ExecStart = "${pkgs.pipewire}/bin/pipewire"; Restart = "on-failure"; };
  };
  systemd.user.services.wireplumber = {
    description = "WirePlumber";
    after = [ "pipewire.service" ];
    bindsTo = [ "pipewire.service" ];
    wantedBy = [ "pipewire.service" ];
    serviceConfig = { ExecStart = "${pkgs.wireplumber}/bin/wireplumber"; Restart = "on-failure"; };
  };


  programs.calls.enable = true;

  environment.sessionVariables = {
    MOZ_ENABLE_WAYLAND = "1";
  };

  environment.systemPackages = with pkgs; [
    ccache
    pipewire wireplumber      # camera portal (PipeWire daemon, no audio shims)
    epiphany                  # browser (adaptive, default)
    #firefox-mobile            # Firefox with mobile-config-firefox (touch UI, proper viewport)
    gnome-console             # terminal
    cameractrls               # camera controls GUI (v4l2 — BengalOS adds this for qcom)
    gnome-clocks              # clocks / alarms / timezones
    gnome-screenshot          # screenshots
    nautilus                  # file manager
    #clapper                   # adaptive video player (GTK4/libadwaita)
    #chatty                    # SMS + Matrix/XMPP messaging
    fractal                   # Matrix client (GTK4/libadwaita, adaptive)
    gnome-contacts            # contacts
    gnome-calendar            # calendar
    #gnome-maps                # maps
    #lollypop                  # music player (adaptive)
    newsflash                 # RSS reader (GTK4/libadwaita, adaptive)
    #gnome-calculator          # calculator
    snapshot                  # GNOME camera (libcamera pipeline — needs camera modules loaded)
    #megapixels                # mobile camera app (libcamera, manual AF/ISO/shutter)
    phosh-mobile-settings     # scale-to-fit toggle for non-adaptive apps + mobile tweaks
    v4l-utils                 # media-ctl for camera pipeline debugging
    htop
    rsync                     # needed by rebuild-phosh-on-phone Makefile target
    sccache                   # Rust compiler cache (use: RUSTC_WRAPPER=sccache)
    d-spy                     # D-Bus inspector
    #sysprof                   # system profiler
    tuba                      # Mastodon/Fediverse client (adaptive)
    baobab                    # disk usage analyzer
    loupe                     # image viewer (GTK4/libadwaita, adaptive)
    gnome-logs                # systemd journal viewer
    papers                    # document viewer (GTK4/libadwaita, adaptive)
    #decoder                   # QR code / barcode scanner + encoder (adaptive)
    #pure-maps                 # mobile-friendly maps + navigation (offline OSM via OSM Scout Server)
  ];

    boot.initrd.kernelModules = [
      "qrtr"
      "qcom_qmi_dev_alloc"
    ];

    boot.initrd.availableKernelModules = [
      "qrtr"
      "qcom_qmi_dev_alloc"
      "remoteproc"
      "qcom_q6v5_pas"
    ];

    boot.kernelPatches = [
      {
        name = "enable-qrtr-config";
        patch = null;
        extraConfig = ''
          CONFIG_QRTR m
          CONFIG_QCOM_QMI_DEV_ALLOC m
        '';
      }
    ];

    # modules.dep missing from kernel build — generate it in /run so modprobe works.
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

      # Load essential hardware modules using the generated dep path.
      systemd.services.load-phone-modules = {
        description = "Load touchscreen, WiFi and modem modules";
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
            $mp remoteproc        || true
            $mp rmi_i2c           || true
            $mp pmi8998_fg        || true
            $mp cfg80211          || true
            $mp mac80211          || true
            $mp ath10k_snoc       || true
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
  # virtualisation.waydroid.enable = true;

  # Build on phone with ccache (C/C++, kernel) and sccache (Rust) for fast rebuilds.
  # sccache usage: RUSTC_WRAPPER=sccache cargo build  (or set in ~/.cargo/config.toml)
  programs.ccache.enable = true;
  nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" "/var/cache/sccache" ];

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 3d";
  };
  systemd.tmpfiles.rules = [
    "d /var/cache/sccache 0770 root nixbld - -"
    "d /var/cache/ccache 0770 root nixbld - -"
  ];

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
