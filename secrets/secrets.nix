let
  # This laptop (awdwadaw@adwadaw.cz)
  laptop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMJ+P8zYk8FeA0Wx4CCztN1wbQsvewNjpcRCx8z44zl2";
  # Phone SSH host key (from ~/.ssh/known_hosts — [localhost]:2222)
  phone = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDu9sa91jGD4+No5Hqo2IwwTgwXp+vZYLBKJvEUUkb+U";
  all = [ laptop phone ];
in {
  "root-password.age".publicKeys = all;
  "nixos-password.age".publicKeys = all;
  "wifi-eduroam.age".publicKeys = all;
  "tailscale-authkey.age".publicKeys = all;
}
