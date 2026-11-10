#!/usr/bin/env python3
"""
fix_bootslot.py - Generate misc_bootctrl.bin to reset A/B boot slot on OnePlus 6.

Usage:
  python3 fix_bootslot.py         → writes results/misc_bootctrl.bin
  make fix-slot                   → flashes it via EDL:  qdl ... write misc misc_bootctrl.bin

The file contains:
  bytes    0–2047: zeros  (clears recovery BCB)
  bytes 2048–2079: bootloader_control struct (slot A active, tries=7)
  bytes 2080–4095: zeros  (padding to full 4096-byte sector)
"""

import struct
import os
import zlib

RESULTS = "results"
OUTPUT  = os.path.join(RESULTS, "misc_bootctrl.bin")

SECTOR_SIZE  = 4096
BCB_OFFSET   = 2048   # bytes from misc start to bootctrl struct


def make_bootctrl():
    """
    struct slot_metadata {
        uint8_t priority        : 4;   // bits 0-3
        uint8_t tries_remaining : 3;   // bits 4-6
        uint8_t successful_boot : 1;   // bit 7
        uint8_t verity_corrupted: 1;
        uint8_t reserved        : 7;
    };                                 // 2 bytes total

    struct bootloader_control {
        char     slot_suffix[4];       // offset  0
        uint32_t magic;                // offset  4  (0x42414342)
        uint8_t  version;              // offset  8  (1)
        uint8_t  nb_slot;              // offset  9  (2)
        uint8_t  recovery_tries;       // offset 10  (7)
        uint8_t  reserved0;            // offset 11
        slot_metadata slots[4];        // offset 12  (8 bytes)
        uint8_t  reserved1[8];         // offset 20
        uint32_t crc32_le;             // offset 28
    };                                 // 32 bytes total
    """
    # slot A: priority=15, tries=7, successful=0
    # byte0 = priority[3:0] | tries[6:4] | successful[7] = 0x0F | 0x70 | 0 = 0x7F
    slot_a = bytes([0x7F, 0x00])
    slot_b = bytes([0x00, 0x00])  # unbootable
    slot_c = bytes([0x00, 0x00])
    slot_d = bytes([0x00, 0x00])

    MAGIC = 0x42414342
    # Build body (without CRC)
    body = struct.pack("<4sIBBBB", b"\x00\x00\x00\x00", MAGIC, 1, 2, 7, 0)
    body += slot_a + slot_b + slot_c + slot_d
    body += b"\x00" * 8   # reserved1
    # Append CRC of everything so far
    crc = zlib.crc32(body) & 0xFFFFFFFF
    body += struct.pack("<I", crc)
    assert len(body) == 32
    return body


def main():
    os.makedirs(RESULTS, exist_ok=True)

    blob = b"\x00" * BCB_OFFSET + make_bootctrl()
    # Pad to full sector
    blob += b"\x00" * (SECTOR_SIZE - len(blob))
    assert len(blob) == SECTOR_SIZE

    with open(OUTPUT, "wb") as f:
        f.write(blob)

    print(f"Wrote {OUTPUT} ({len(blob)} bytes)")
    print("  Slot A: priority=15, tries=7, successful=0  (active, will try 7 times)")
    print("  Slot B: priority=0 (unbootable)")
    print()
    print("Next step:  make fix-slot   (enter EDL mode first)")
    print("  Writes misc_bootctrl.bin to the 'misc' partition via qdl write command.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
