#!/usr/bin/env python3
# Applied via postPatch in flake.nix patchedMicrohopBin.
#
# ABL corrupts partition[8192..8195] on every boot (GDT block 2, group 128 bitmap pointer).
# Kernel mounts ext4 despite corrupted GDT, then remounts read-only on first write.
#
# e2fsck -b 32768 -fy was tried but restores stale backup GDT values (e.g. bg_free_blocks_count
# for group 31 = 32212 from mkfs, actual bitmap says 1481) → emergency_ro on every boot.
#
# Fix: single e2fsck -fy (no backup superblock, no -b flag).
# e2fsck always replays the journal first (recovering any pending transactions including
# nixos-rebuild profile symlink updates), then recalculates ALL group summaries from
# actual bitmaps → stale values corrected, ABL GDT corruption fixed.
#
# Previously two passes were used. The second pass was redundant: a single e2fsck
# does journal replay + consistency check + recalculation in one run. Two passes
# risked replaying uncommitted nixos-rebuild writes twice, causing profile symlink
# revert on subsequent boots after nixos-rebuild.

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: run e2fsck -fy before every ext4 mount ----

OLD_PRE_MOUNT = (
    '        let mount_result = syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags);\n'
)

NEW_PRE_MOUNT = (
    '        // ABL corrupts GDT block 2 on every boot. Single e2fsck -fy: replays journal\n'
    '        // (preserving nixos-rebuild writes), then recalculates group summaries from\n'
    '        // actual bitmaps, fixing both ABL corruption and stale resize2fs values.\n'
    '        if t.fstype.as_ref().starts_with("ext") {\n'
    '            log::info!("Pre-mount e2fsck -fy (journal replay + recalc) on {}", t.dev.as_ref());\n'
    '            let _ = std::process::Command::new("/bin/e2fsck")\n'
    '                .args(["-fy", t.dev.as_ref()])\n'
    '                .status();\n'
    '        }\n'
    '        let mount_result = syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags);\n'
)

if OLD_PRE_MOUNT not in src:
    print('ERROR: pre-mount anchor not found in src/microhop.rs', file=sys.stderr)
    sys.exit(1)

src = src.replace(OLD_PRE_MOUNT, NEW_PRE_MOUNT, 1)

# ---- patch 2: show e2fsck output on console (tty0) ----
src = src.replace(
    '    cmd.stdout(Stdio::null());\n    cmd.stderr(Stdio::null());',
    '    cmd.stdout(Stdio::inherit());\n    cmd.stderr(Stdio::inherit());',
    1
)

open('src/microhop.rs', 'w').write(src)
print('microhop: single e2fsck -fy (journal replay + recalc) before every ext4 mount')
