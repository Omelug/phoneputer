{ lib, pkgs, tuxdoctor, ... }:
let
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
  environment.etc."tuxdoctor/configs".source = "${tuxdoctor}/shared/configs";
  environment.systemPackages = [ tuxdoctor-gtk ];
}
