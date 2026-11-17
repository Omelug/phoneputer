#!/usr/bin/env python3
"""Verify ext4 block group 0 descriptor in a raw sector dump (2 sectors from USERDATA_START)."""
import struct, sys

d = open(sys.argv[1], "rb").read()
magic = struct.unpack_from("<H", d, 1024 + 56)[0]
bb    = struct.unpack_from("<I", d, 4096)[0]
ok    = magic == 0xef53 and bb == 137
print(f"superblock magic: 0x{magic:04x}  {'OK' if magic == 0xef53 else 'BAD'}")
print(f"group0 bitmap block: {bb}  {'OK' if bb == 137 else 'CORRUPTED (qdl write error)'}")
sys.exit(0 if ok else 1)
