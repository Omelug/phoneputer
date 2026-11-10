#!/usr/bin/env python3
"""
fix_bootslot.py - Parse LUN4 GPT dump and generate bootctrl fix for OnePlus 6.

Usage:
  Step 1: make read-gpt          (dumps LUN4 GPT to results/lun4_gpt.bin)
  Step 2: python3 fix_bootslot.py  (parses GPT, writes results/rawprogram_fix_slot.xml
                                   and results/misc_bootctrl.bin)
  Step 3: make fix-slot          (flashes misc_bootctrl.bin to misc partition)
"""

import struct
import os
import zlib

RESULTS = "results"
GPT_DUMP = os.path.join(RESULTS, "lun4_gpt.bin")
OUTPUT_XML = os.path.join(RESULTS, "rawprogram_fix_slot.xml")
OUTPUT_BIN = os.path.join(RESULTS, "misc_bootctrl.bin")

SECTOR_SIZE = 4096          # UFS uses 4096-byte sectors
GPT_HEADER_SECTOR = 1       # LBA 1 (0-indexed within dump)
GPT_ENTRIES_SECTOR = 2      # LBA 2+
ENTRY_SIZE = 128
ENTRIES_PER_SECTOR = SECTOR_SIZE // ENTRY_SIZE   # 32

def parse_gpt(data):
    """Parse GPT from raw sector dump. Returns dict of {name: (start_lba, size_lba)}."""
    hdr_off = GPT_HEADER_SECTOR * SECTOR_SIZE

    # GPT header signature: "EFI PART"
    sig = data[hdr_off:hdr_off+8]
    if sig != b"EFI PART":
        raise ValueError(f"GPT header not found at sector {GPT_HEADER_SECTOR}, got {sig!r}")

    # Partition entry start LBA (offset 72 in GPT header), num entries (offset 80), entry size (84)
    part_lba    = struct.unpack_from("<Q", data, hdr_off + 72)[0]
    num_entries = struct.unpack_from("<I", data, hdr_off + 80)[0]
    entry_size  = struct.unpack_from("<I", data, hdr_off + 84)[0]
    print(f"GPT: partition entries at LBA {part_lba}, {num_entries} entries, {entry_size} bytes each")

    partitions = {}
    entries_off = part_lba * SECTOR_SIZE
    for i in range(num_entries):
        off = entries_off + i * entry_size
        if off + entry_size > len(data):
            break
        entry = data[off:off+entry_size]
        # Type GUID (16 bytes), Unique GUID (16 bytes), start LBA (8), end LBA (8), attrs (8), name (72)
        type_guid = entry[0:16]
        if type_guid == b'\x00' * 16:
            continue
        start_lba = struct.unpack_from("<Q", entry, 32)[0]
        end_lba   = struct.unpack_from("<Q", entry, 40)[0]
        name_raw  = entry[56:128]
        name = name_raw.decode("utf-16-le").rstrip("\x00")
        partitions[name] = (start_lba, end_lba - start_lba + 1)
        print(f"  {name:30s}: LBA {start_lba:8d} – {end_lba:8d} ({end_lba-start_lba+1} sectors)")

    return partitions


def make_bootctrl_bin():
    """
    Build 2048 + 32 bytes: 2048 zero bytes (BCB area) followed by bootloader_control struct.
    Sets slot A as active: priority=15, tries=7, successful=0.
    Slot B: priority=0, tries=0, successful=0 (unbootable).

    struct slot_metadata {
        uint8_t priority        : 4;   // bits 0–3
        uint8_t tries_remaining : 3;   // bits 4–6
        uint8_t successful_boot : 1;   // bit 7
        uint8_t verity_corrupted: 1;   // bit 0 of byte 1
        uint8_t reserved        : 7;
    };
    struct bootloader_control {
        char     slot_suffix[4];     // offset  0
        uint32_t magic;              // offset  4  (0x42414342 = "BACB")
        uint8_t  version;            // offset  8  (1)
        uint8_t  nb_slot;            // offset  9  (2)
        uint8_t  recovery_tries;     // offset 10  (7)
        uint8_t  reserved0;          // offset 11
        slot_metadata slots[4];      // offset 12  (each 2 bytes, 4 slots max)
        uint8_t  reserved1[8];       // offset 20
        uint32_t crc32_le;           // offset 28
    };  // total 32 bytes
    """
    BCB_OFFSET = 2048   # bytes from misc partition start to bootctrl

    # Slot A: priority=15 (0xF), tries=7 (0x7), successful=0 → byte0 = 0xF | (0x7 << 4) = 0x7F
    slot_a = bytes([0x7F, 0x00])
    # Slot B: all zeros → unbootable
    slot_b = bytes([0x00, 0x00])
    # Slots C, D (unused)
    slot_c = bytes([0x00, 0x00])
    slot_d = bytes([0x00, 0x00])

    MAGIC = 0x42414342
    body = struct.pack("<4sIBBBB", b"\x00\x00\x00\x00", MAGIC, 1, 2, 7, 0)
    body += slot_a + slot_b + slot_c + slot_d
    body += b"\x00" * 8   # reserved1
    crc = zlib.crc32(body) & 0xFFFFFFFF
    body += struct.pack("<I", crc)
    assert len(body) == 32, f"bootloader_control must be 32 bytes, got {len(body)}"

    return b"\x00" * BCB_OFFSET + body


def main():
    if not os.path.exists(GPT_DUMP):
        print(f"ERROR: {GPT_DUMP} not found.")
        print("Run: make read-gpt   (while phone is in EDL mode)")
        return 1

    with open(GPT_DUMP, "rb") as f:
        data = f.read()

    print(f"Parsing GPT from {GPT_DUMP} ({len(data)} bytes = {len(data)//SECTOR_SIZE} sectors)...")
    try:
        parts = parse_gpt(data)
    except ValueError as e:
        print(f"ERROR: {e}")
        return 1

    if "misc" not in parts:
        print("ERROR: 'misc' partition not found in GPT!")
        print("Available partitions:", list(parts.keys()))
        return 1

    misc_start, misc_size = parts["misc"]
    print(f"\nFound misc partition: start_sector={misc_start}, size={misc_size} sectors")

    # Generate bootctrl binary
    blob = make_bootctrl_bin()
    blob_sectors = (len(blob) + SECTOR_SIZE - 1) // SECTOR_SIZE
    # Pad to full sectors
    blob += b"\x00" * (blob_sectors * SECTOR_SIZE - len(blob))

    with open(OUTPUT_BIN, "wb") as f:
        f.write(blob)
    print(f"Wrote {OUTPUT_BIN} ({len(blob)} bytes, {blob_sectors} sectors)")
    print("  Slot A: priority=15, tries=7, successful=0  (active)")
    print("  Slot B: priority=0 (unbootable)")

    # Generate rawprogram XML
    xml = f"""<?xml version="1.0" ?>
<data>
  <!-- Reset A/B bootctrl: slot A active, tries=7 -->
  <!-- misc partition at LBA {misc_start} on LUN 4 (enchilada partition table) -->
  <program SECTOR_SIZE_IN_BYTES="4096"
           file_sector_offset="0"
           filename="misc_bootctrl.bin"
           label="misc"
           num_partition_sectors="{blob_sectors}"
           partofsingleimage="false"
           physical_partition_number="4"
           readbackverify="false"
           sparse="false"
           start_sector="{misc_start}" />
</data>
"""
    with open(OUTPUT_XML, "w") as f:
        f.write(xml)
    print(f"Wrote {OUTPUT_XML}")
    print(f"\nNow run:  make fix-slot   (in EDL mode)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
