{ pkgs ? import <nixpkgs> {} }:
pkgs.mkShell {
  packages = with pkgs; [ python3 git xz libusb1 unzip ];
  LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath [
    pkgs.libusb1
    pkgs.xz
    pkgs.stdenv.cc.cc.lib
    pkgs.zlib
  ];
  shellHook = ''
    [ -d .venv ] || python3 -m venv .venv
    source .venv/bin/activate
  '';
}
