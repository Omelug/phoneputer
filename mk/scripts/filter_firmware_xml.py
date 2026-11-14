#!/usr/bin/env python3
"""Copy a rawprogram*.xml, dropping <program> entries whose label matches EXCLUDE.

Used by `make flash-firmware-oos` to reuse OxygenOS rawprogram files for a
firmware-only EDL flash without touching rootfs, GPT, or NixOS boot slots.

Usage: filter_firmware_xml.py INPUT.xml OUTPUT.xml
"""
import re
import sys

# Labels we must NOT overwrite: NixOS rootfs/boot/vbmeta/dtbo, user data, GPT.
EXCLUDE = {
    "boot_a", "boot_b",
    "vbmeta_a", "vbmeta_b",
    "dtbo_a", "dtbo_b",
    "system_a", "system_b",
    "vendor_a", "vendor_b",
    "odm_a", "odm_b",
    "userdata",
    "PrimaryGPT", "BackupGPT",
    "last_parti",
}

src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    text = f.read()

def keep(match: re.Match) -> str:
    label = re.search(r'label="([^"]+)"', match.group(0))
    return "" if label and label.group(1) in EXCLUDE else match.group(0)

filtered = re.sub(r'\s*<program [^/]*/>', keep, text)
with open(dst, "w") as f:
    f.write(filtered)
