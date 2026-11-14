#!/usr/bin/env python3
"""Print partition table from a raw LUN GPT dump (first 6 sectors, 4096-byte sectors)."""
import struct, sys

data = open(sys.argv[1], "rb").read()
hdr = data[4096:8192]
assert hdr[:8] == b"EFI PART", f"Bad GPT sig: {hdr[:8]!r}"
entry_start = struct.unpack_from("<I", hdr, 72)[0]
entry_count = struct.unpack_from("<I", hdr, 80)[0]
entry_size  = struct.unpack_from("<I", hdr, 84)[0]
print(f"GPT: {entry_count} entries, {entry_size}B each, entries at LBA {entry_start}")
entries = data[entry_start * 4096:]
print(f"  {'Name':<32} {'Start':>10} {'End':>10} {'Sectors':>10}")
for i in range(min(entry_count, 64)):
    e = entries[i * entry_size:(i + 1) * entry_size]
    if e[:16] == bytes(16):
        break
    start, end = struct.unpack_from("<QQ", e, 32)
    name = e[56:128].decode("utf-16-le").rstrip("\x00")
    print(f"  {name:<32} {start:>10} {end:>10} {end - start + 1:>10}")
