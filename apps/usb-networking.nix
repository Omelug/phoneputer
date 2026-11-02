{ pkgs, ... }:
{
  # Extend the existing ADB composite gadget (g1) with an ECM ethernet function.
  # Stage-1 sets up g1 with ffs.adb; this service adds ecm.usb0 alongside it.
  # Detaching/re-attaching UDC briefly disconnects ADB — happens once at boot.
  systemd.services.usb-gadget-ecm = {
    description = "Add ECM ethernet to ADB USB gadget";
    wantedBy = [ "network-pre.target" ];
    before = [ "network-pre.target" ];
    after = [ "sys-kernel-config.mount" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "usb-gadget-ecm" ''
        GADGET=/sys/kernel/config/usb_gadget/g1
        [ -d "$GADGET" ] || exit 1
        [ -d "$GADGET/functions/ecm.usb0" ] && exit 0  # already added
        UDC=$(cat "$GADGET/UDC")
        echo "" > "$GADGET/UDC"
        mkdir -p "$GADGET/functions/ecm.usb0"
        ln -sf "$GADGET/functions/ecm.usb0" "$GADGET/configs/c.1/ecm.usb0"
        echo "$UDC" > "$GADGET/UDC"
      '';
    };
  };

  # Static IP for USB ethernet — laptop shares internet at 10.66.0.1
  networking.networkmanager.ensureProfiles.profiles."usb0" = {
    connection = { id = "usb0"; type = "ethernet"; interface-name = "usb0"; };
    ipv4 = {
      method = "manual";
      addresses = "10.66.0.2/24";
      gateway = "10.66.0.1";
      dns = "10.66.0.1;8.8.8.8";
    };
    ipv6.method = "disabled";
  };
}
