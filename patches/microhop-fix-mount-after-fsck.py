#!/usr/bin/env python3
# Applied via postPatch in flake.nix patchedMicrohopBin.
#
# ABL corrupts partition[8192..8195] on every boot (GDT block 2, group 128 bitmap).
# The kernel mounts ext4 WITH errors despite corrupted GDT — so the reactive fallback
# (e2fsck after mount failure) never triggers. The FS then remounts read-only on first
# write when it hits the bad bitmap.
#
# Fix: run e2fsck -b 32768 -fy BEFORE every ext4 mount attempt (proactive, unconditional).

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: run e2fsck -b 32768 -fy before first mount attempt ----

OLD_PRE_MOUNT = (
    '        let mount_result = syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags);\n'
)

NEW_PRE_MOUNT = (
    '        // ABL corrupts GDT block 2 on every boot; kernel mounts with errors then remounts\n'
    '        // read-only on first write. Run e2fsck with backup superblock before every ext4 mount.\n'
    '        if t.fstype.as_ref().starts_with("ext") {\n'
    '            log::info!("Pre-mount e2fsck -b 32768 -fy on {}", t.dev.as_ref());\n'
    '            let _ = std::process::Command::new("/bin/e2fsck")\n'
    '                .args(["-b", "32768", "-fy", t.dev.as_ref()])\n'
    '                .status();\n'
    '        }\n'
    '        let mount_result = syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags);\n'
)

if OLD_PRE_MOUNT not in src:
    print('ERROR: pre-mount anchor not found in src/microhop.rs', file=sys.stderr)
    sys.exit(1)

src = src.replace(OLD_PRE_MOUNT, NEW_PRE_MOUNT, 1)

# ---- patch 2: show e2fsck output on console (tty0) for debugging ----
src = src.replace(
    '    cmd.stdout(Stdio::null());\n    cmd.stderr(Stdio::null());',
    '    cmd.stdout(Stdio::inherit());\n    cmd.stderr(Stdio::inherit());',
    1
)

open('src/microhop.rs', 'w').write(src)
print('microhop: proactive e2fsck -b 32768 -fy before every ext4 mount + e2fsck output on console')
