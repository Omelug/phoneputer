#!/usr/bin/env python3
# Applied via postPatch in flake.nix patchedMicrohopBin.
#
# ABL corrupts partition[8192..8195] on every boot (GDT block 2, group 128 bitmap pointer).
# Kernel mounts ext4 despite corrupted GDT, then remounts read-only on first write.
#
# e2fsck -b 32768 -fy was tried but restores stale backup GDT values (e.g. bg_free_blocks_count
# for group 31 = 32212 from mkfs, actual bitmap says 1481) → emergency_ro on every boot.
#
# Fix: two-pass e2fsck -fy (no backup superblock).
# Pass 1: replays the dirty journal (online resize2fs left a journal transaction with
#         group 31 GDT bg_free_blocks_count=32212 from mkfs; this restores it cleanly).
# Pass 2: FS now has no dirty journal; recalculates ALL group summaries from actual
#         bitmaps → group 31 becomes 1481 (correct), ABL GDT corruption also fixed.

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: run e2fsck -fy before every ext4 mount ----

OLD_PRE_MOUNT = (
    '        let mount_result = syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags);\n'
)

NEW_PRE_MOUNT = (
    '        // ABL corrupts GDT block 2 on every boot. e2fsck -fy recalculates group\n'
    '        // summaries from actual bitmaps, fixing both ABL corruption and stale backup GDT.\n'
    '        if t.fstype.as_ref().starts_with("ext") {\n'
    '            log::info!("Pre-mount e2fsck pass 1/2 (journal replay) on {}", t.dev.as_ref());\n'
    '            let _ = std::process::Command::new("/bin/e2fsck")\n'
    '                .args(["-fy", t.dev.as_ref()])\n'
    '                .status();\n'
    '            log::info!("Pre-mount e2fsck pass 2/2 (recalc from bitmaps) on {}", t.dev.as_ref());\n'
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
print('microhop: proactive e2fsck -fy (no backup sb) before every ext4 mount')
