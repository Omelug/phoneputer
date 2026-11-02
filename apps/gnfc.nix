{ lib, pkgs, ... }:
let
  gnfc = pkgs.rustPlatform.buildRustPackage {
    pname = "gnfc";
    version = "0.1.0";
    src = pkgs.fetchgit {
      url = "https://salsa.debian.org/manut/gnfc.git";
      rev = "cbfbf1ca5fef87de9feb63c78aac0ffce967205f";
      hash = "sha256-bJn8ssWOXwvPaIHwSbJOWnnOEeYIyYKWMX80/TaktBM=";
      branchName = "upstream/latest";
    };
    cargoLock.lockFile = ./gnfc-Cargo.lock;
    postUnpack = ''cp ${./gnfc-Cargo.lock} "$sourceRoot/Cargo.lock"'';
    buildInputs = with pkgs; [ gtk4 libadwaita glib ];
    nativeBuildInputs = with pkgs; [ pkg-config wrapGAppsHook4 gobject-introspection ];
    postInstall = ''
      install -Dm644 data/cz.ixit.gnfc.desktop $out/share/applications/cz.ixit.gnfc.desktop
      install -Dm644 data/cz.ixit.gnfc.svg $out/share/icons/hicolor/scalable/apps/cz.ixit.gnfc.svg
      install -Dm644 data/cz.ixit.gnfc.metainfo.xml $out/share/metainfo/cz.ixit.gnfc.metainfo.xml
    '';
  };
in
{
  services.neard.enable = true;
  environment.systemPackages = [ gnfc ];
}
