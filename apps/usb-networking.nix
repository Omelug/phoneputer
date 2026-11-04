{ pkgs, ... }:
{
  # Extend stage-1 ADB gadget (g1) with ECM ethernet function.
  # If g1 doesn't exist yet, wait — it's created by adbd in stage-1 and persists.
  systemd.services.usb-gadget-ecm = {
    description = "Add ECM ethernet to USB gadget";
    wantedBy = [ "network-pre.target" ];
    before = [ "network-pre.target" ];
    after = [ "sys-kernel-config.mount" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "usb-gadget-ecm" ''
        GADGET=/sys/kernel/config/usb_gadget/g1
        # Fall back to creating our own gadget if stage-1 didn't create g1
        if [ ! -d "$GADGET" ]; then
          mkdir -p "$GADGET/strings/0x409"
          echo 0x1d6b > "$GADGET/idVendor"
          echo 0x0104 > "$GADGET/idProduct"
          echo "phoneputer" > "$GADGET/strings/0x409/product"
          echo "NixOS"      > "$GADGET/strings/0x409/manufacturer"
          mkdir -p "$GADGET/configs/c.1/strings/0x409"
          echo "ECM" > "$GADGET/configs/c.1/strings/0x409/configuration"
        fi

        [ -d "$GADGET/functions/ecm.usb0" ] && exit 0

        UDC=$(cat "$GADGET/UDC" 2>/dev/null || ls /sys/class/udc | head -1)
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
