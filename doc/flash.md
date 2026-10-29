# Flashing NixOS Mobile on OnePlus 6 (enchilada)

Boot chain: **ABL → U-Boot (boot_a) → extlinux.conf → kernel+initrd → systemd**

After the initial EDL flash, all future updates go over SSH with `nixos-rebuild boot`.
No EDL, no fastboot cable dance — ever again.

---

## Prerequisites

- OnePlus 6 (enchilada, SDM845) with OxygenOS or in EDL mode
- Linux host with Nix
- USB cable

---

## One-time setup (run in order)

```bash
make setup    # clone oppo_decrypt + edl at pinned commits, create venv
make decrypt  # download OxygenOS 10.3.8 zip, decrypt OPS, generate rawprogram XMLs
make loader   # copy fhprg_op6t.bin EDL loader
```

---

## Every time after laptop reboot

```bash
make udev     # loads EDL udev rule (vanishes on reboot)
```

---

## Build NixOS

```bash
make build
```

Builds on the host (must be aarch64, e.g. RPi 4). First run: 30–60 min.
Subsequent runs with unchanged config: seconds (Nix cache).

---

## Flash — two EDL sessions

Each session needs `adb reboot edl` in a second terminal within ~2 seconds of qdl starting.
The phone must be booted into Android/stage-1 for `adb reboot edl` to work.
Alternatively: Power off → hold Vol Up + Vol Down → plug USB.

### Session 1 — system partition (userdata, ~5 min)

```bash
# Terminal 1:
make flash-system

# Terminal 2 — immediately after Terminal 1 starts:
adb reboot edl
```

This copies system.img, injects `/boot/extlinux/extlinux.conf` (kernel + initrd paths
from the Nix store), splits into two chunks (qdl can't handle >2 GB), and flashes.

### Session 2 — U-Boot to boot_a (~15 sec)

```bash
# Terminal 1:
make flash-uboot

# Terminal 2:
adb reboot edl
```

Flashes `external/binaries/u-boot-oneplus-enchilada.img` to boot_a,
disables Android Verified Boot (vbmeta_disabled), erases dtbo_a.

---

## First boot

Phone reboots automatically after each flash. After Session 2:

1. U-Boot loads, finds `/boot/extlinux/extlinux.conf` on userdata
2. Boots kernel + mobile-nixos stage-1 initrd
3. stage-1 mounts ext4 rootfs (label `NIXOS_SYSTEM`), runs activation, switch_root
4. systemd starts, sshd comes up

```bash
ssh root@<phone-ip>    # password: nixtheplanet
```

---

## All future updates — no EDL

```bash
nixos-rebuild boot --flake .#phoneputer
# then on the phone: reboot
```

`nixos-rebuild boot` updates `/boot/extlinux/extlinux.conf` with a new entry for the
new generation. The old generation stays in the menu — U-Boot shows it for 3 seconds
on boot. Rollback: just select the previous generation at boot, or:

```bash
nixos-rebuild switch --rollback
```

---

## Re-flashing after a new build

Nix sets mtime=1970 on all store outputs, so Make can't auto-detect changes.
Delete the derived files before re-flashing:

```bash
rm nixos-system-extlinux.img nixos-system-p*.img rawprogram_system_split.xml
make flash-system
# adb reboot edl
```

U-Boot itself only needs reflashing if the binary changes (rare).

---

## Recovery — restore OxygenOS

If the phone is bricked or you want to go back to Android:

```bash
make edl-restore
# Terminal 2: adb reboot edl
```

Restores LUN 4 (ABL, boot, vbmeta partitions) from the decrypted OxygenOS OPS.

---

## Notes

- **EDL loader**: `fhprg_op6t.bin` — the `prog_firehose_ddr.elf` loader doesn't work
  (Validate image failed 1:2). Source: decrypted OxygenOS OPS package.
- **qdl**: `nix run nixpkgs#qdl` — bkerler/edl has libusb issues on this device.
- **qdl 4 GB limit**: qdl v2.6 has a uint32 overflow for files >4 GB. system.img must
  stay under 4 GB — that's why configuration.nix is minimal (no desktop environment yet).
- **U-Boot binary**: `external/binaries/u-boot-oneplus-enchilada.img`
  Source: [tauchgang project](https://gitlab.postmarketos.org/tauchgang/u-boot/-/jobs/1616175)
  Provides: fastboot, extlinux distro boot, EFI/UEFI.
- **Why not fastboot for initial flash**: USB doesn't enumerate in ABL bootloader mode
  on this device. U-Boot fixes this — after the initial EDL flash, fastboot works.
