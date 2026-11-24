# Flashing NixOS Mobile on OnePlus 6 (enchilada)

Boot chain: **ABL → boot.img (kernel + microhop initrd, boot_a) → ext4 userdata → systemd**

After the initial EDL flash, all future updates go over SSH — no EDL, no cables.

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
make build-full                   # local build (requires aarch64 builder or emulation)
make build-full-on-homeserver     # build on homeserver, copy result back
```

First run: 30–60 min. Subsequent runs with unchanged config: seconds (Nix cache).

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

Flashes the ext4 rootfs (~50 GB userdata partition, label `NIXOS_SYSTEM`).

### Session 2 — boot.img to boot_a + boot_b (~15 sec)

```bash
# Terminal 1:
make flash-boot

# Terminal 2:
adb reboot edl
```

Flashes `results/nixos-boot.img` (Android boot.img containing kernel + microhop initrd)
to `boot_a` and `boot_b`, disables Android Verified Boot (vbmeta_disabled), erases dtbo_a/dtbo_b.

---

## Partition layout (LUN 4)

| Partition | Contents |
|-----------|----------|
| `boot_a` / `boot_b` | NixOS kernel + microhop initrd (Android boot.img) |
| `dtbo_a` / `dtbo_b` | empty (zeros) — required for mainline kernel |
| `vbmeta_a` / `vbmeta_b` | AVB verification disabled |
| `userdata` (LUN 0) | NixOS rootfs, ext4, label `NIXOS_SYSTEM`, ~50 GB |

---

## First boot

Phone reboots automatically after flash-boot. Boot sequence:

1. ABL loads boot.img from boot_a, hands off to kernel
2. microhop initrd runs e2fsck (repairs ABL GPT corruption in LBA 1 / ext4 GDT block 1)
3. initrd mounts ext4 rootfs (`NIXOS_SYSTEM`), runs NixOS activation, switch_root
4. systemd starts, sshd comes up

```bash
ssh root@<phone-ip>    # password: nixtheplanet (change after first setup)
```

---

## All future updates — no EDL

**System only** (config changes, packages — no kernel change):
```bash
make deploy-full           # build + push over ADB/SSH, activates on next reboot
# then: adb shell 'echo b > /proc/sysrq-trigger'
```

**Kernel changed** (boot.img must also be updated):
```bash
make deploy-full-kernel    # build + push system + dd boot.img to boot_a over SSH
# then: reboot
```

**Rollback**:
```bash
# On phone:
nixos-rebuild switch --rollback
# or select previous generation in bootloader (if multi-gen aware)
```

---

## Re-flashing after a new build

If you need a full EDL reflash (e.g. rootfs corruption, kernel incompatibility):

```bash
make flash-full    # build-full + flash-system (skips dd if store path unchanged)
# Session 2 only needed if boot.img changed:
make flash-boot
# adb reboot edl
```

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

- **EDL loader**: `fhprg_op6t.bin` — `prog_firehose_ddr.elf` doesn't work (Validate image failed 1:2).
- **qdl**: `nix run nixpkgs#qdl` — bkerler/edl has libusb issues on this device.
- **qdl 4 GB limit**: qdl v2.6 has a uint32 overflow for files >4 GB. system.img must stay under 4 GB.
- **ABL GPT corruption**: ABL writes the GPT header to LBA 1 of userdata on every boot, overwriting
  ext4 GDT block 1. microhop initrd runs `e2fsck -fy -b 32768` on every boot to repair this.
  Without patch 0007 this causes kernel panic at rootfs mount.
- **fastboot**: `fastboot devices` never finds the device through ABL. EDL (qdl) is the only
  working path for initial flash.
