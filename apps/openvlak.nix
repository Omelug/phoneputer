{ pkgs, ... }:
let
  openvlak = pkgs.python3Packages.buildPythonApplication {
    pname = "openvlak";
    version = "0.1.0";
    pyproject = true;
    src = pkgs.fetchFromGitLab {
      owner = "regnarg";
      repo = "openvlak";
      rev = "aadbe06f33b27a3edd5c2c4b84b35c19dc53de78";
      hash = "sha256-QYLDtnO5xBRX7A2doxxRZF9OXdJJhsVzhd8sipkXCrQ=";
    };
    build-system = [ pkgs.python3Packages.hatchling ];
    dependencies = with pkgs.python3Packages; [ httpx segno cryptography pygobject3 ];
    buildInputs = [ pkgs.gtk4 pkgs.libadwaita pkgs.webkitgtk_6_0 ];
    nativeBuildInputs = [ pkgs.wrapGAppsHook4 pkgs.gobject-introspection ];
    postInstall = ''
      install -Dm644 packaging/cz.regnarg.OpenVlak.desktop $out/share/applications/cz.regnarg.OpenVlak.desktop
      install -Dm644 packaging/cz.regnarg.OpenVlak.svg $out/share/icons/hicolor/scalable/apps/cz.regnarg.OpenVlak.svg
    '';
  };
in
{
  environment.systemPackages = [ openvlak ];
}
