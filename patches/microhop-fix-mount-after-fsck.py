#!/usr/bin/env python3
# Applied via postPatch in flake.nix patchedMicrohopBin.
#
# ABL corrupts partition[8192..8195] on every boot (bg_block_bitmap_lo for group 128,
# GDT block 2). After online resize2fs the FS has 8+ GDT blocks and a dirty journal.
# Manual GDT copy from backup was unreliable. Use e2fsck -b 32768 -fy (backup
# superblock) which handles both GDT corruption and dirty journal replay correctly.

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: replace e2fsck-on-failure with e2fsck -b 32768 -fy + retry mount ----

OLD_BLOCK = (
    '                log::info!("Running e2fsck on {}", t.dev.as_ref());\n'
    '                match run_external_e2fsck(t.dev.as_ref()) {\n'
    '                    Ok(code) => {\n'
    '                        log::info!("e2fsck completed with exit code {}", code);\n'
    '                        // Exit codes: 0=no errors, 1=errors corrected, 2=system should reboot\n'
    '                        if code == 0 || code == 1 {\n'
    '                            log::info!("Filesystem check successful, retrying mount...");\n'
    '                            match syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags) {\n'
    '                                Ok(_) => {\n'
    '                                    log::info!("Successfully mounted {} after fsck", t.dst.as_ref());\n'
    '                                }\n'
    '                                Err(err2) => {\n'
    '                                    log::error!("Mount still failed after fsck: {}", err2);\n'
    '                                    all_success = false;\n'
    '                                }\n'
    '                            }\n'
    '                        } else {\n'
    '                            log::error!("e2fsck reported errors (exit code {}), mount may be unsafe", code);\n'
    '                            all_success = false;\n'
    '                        }\n'
    '                    }\n'
    '                    Err(e) => {\n'
    '                        log::error!("Failed to run e2fsck: {}", e);\n'
    '                        log::error!("Cannot verify filesystem integrity");\n'
    '                        all_success = false;\n'
    '                    }\n'
    '                }\n'
)

NEW_BLOCK = (
    '                // e2fsck with backup superblock repairs ABL GDT corruption + dirty journal.\n'
    '                // -b 32768: group-1 backup superblock (always valid after resize2fs).\n'
    '                // -fy: force + yes to all; preen mode (-fp) exits 12 on this corruption.\n'
    '                log::info!("Running e2fsck -b 32768 -fy on {}", t.dev.as_ref());\n'
    '                let _ = std::process::Command::new("/bin/e2fsck")\n'
    '                    .args(["-b", "32768", "-fy", t.dev.as_ref()])\n'
    '                    .status();\n'
    '                match syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags) {\n'
    '                    Ok(_) => {\n'
    '                        log::info!("Mounted {} after e2fsck backup repair", t.dst.as_ref());\n'
    '                    }\n'
    '                    Err(err2) => {\n'
    '                        log::error!("Mount failed after e2fsck backup repair: {}", err2);\n'
    '                        all_success = false;\n'
    '                    }\n'
    '                }\n'
)

if OLD_BLOCK not in src:
    print('ERROR: e2fsck block not found in src/microhop.rs', file=sys.stderr)
    sys.exit(1)

src = src.replace(OLD_BLOCK, NEW_BLOCK, 1)

# ---- patch 2: show e2fsck output on console (tty0) for debugging ----
src = src.replace(
    '    cmd.stdout(Stdio::null());\n    cmd.stderr(Stdio::null());',
    '    cmd.stdout(Stdio::inherit());\n    cmd.stderr(Stdio::inherit());',
    1
)

open('src/microhop.rs', 'w').write(src)
print('microhop: e2fsck -b 32768 -fy on mount failure + e2fsck output visible on console')
