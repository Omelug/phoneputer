#!/usr/bin/env python3
# Applied via postPatch in flake.nix overrideAttrs for microhop.
#
# After online resize2fs (autoResize=true grows FS from ~3GB to ~118GB), block 2 is
# now a GDT block. ABL corrupts partition[8192..8195] on every boot, which is
# bg_block_bitmap_lo for group 128. This breaks mount on second boot.
#
# Analysis (2026-11-20): GDT blocks 1-2 checksums all valid; blocks 3-7 (groups 256-879,
# the new groups from online resize) are unverified. Comprehensive fix: restore all
# num_gdt_blocks GDT blocks from the group-1 backup before attempting mount.

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: add repair_abl_gdt() before run_external_e2fsck ----

REPAIR_FN = (
    '/// Restore all GDT blocks from group-1 backup before mount.\n'
    '/// ABL corrupts partition[8192..8195] on every boot (bg_block_bitmap_lo for group 128\n'
    '/// after online resize grows the FS from ~3GB to ~118GB, making block 2 a GDT block).\n'
    '/// We copy all num_gdt_blocks GDT blocks from the group-1 backup (at block 32769+)\n'
    '/// to the primary GDT (at block 1+) to handle both the known ABL corruption and any\n'
    '/// unknown corruption in GDT blocks 3-7 from the new resize-added groups.\n'
    'fn repair_abl_gdt(device: &str) {\n'
    '    use std::io::{Read, Seek, SeekFrom, Write};\n'
    '    let mut f = match std::fs::OpenOptions::new().read(true).write(true).open(device) {\n'
    '        Ok(f) => f,\n'
    '        Err(e) => { log::warn!("GDT repair: open {}: {}", device, e); return; }\n'
    '    };\n'
    '    // Read superblock fields: blocks_count (sb+4), log_block_size (sb+24), blocks_per_group (sb+32)\n'
    '    let mut sb = [0u8; 64];\n'
    '    if f.seek(SeekFrom::Start(1024)).is_err() { log::warn!("GDT repair: seek sb failed"); return; }\n'
    '    if f.read_exact(&mut sb).is_err() { log::warn!("GDT repair: read sb failed"); return; }\n'
    '    let blocks_count = u32::from_le_bytes([sb[4], sb[5], sb[6], sb[7]]) as u64;\n'
    '    let log_block_size = u32::from_le_bytes([sb[24], sb[25], sb[26], sb[27]]);\n'
    '    let block_size = 1024u64 << log_block_size;\n'
    '    let blocks_per_group = u32::from_le_bytes([sb[32], sb[33], sb[34], sb[35]]) as u64;\n'
    '    if blocks_per_group == 0 || block_size == 0 { log::warn!("GDT repair: invalid sb"); return; }\n'
    '    let num_groups = (blocks_count + blocks_per_group - 1) / blocks_per_group;\n'
    '    let num_gdt_blocks = (num_groups * 32 + block_size - 1) / block_size; // 32-byte descriptors\n'
    '    log::info!("GDT repair: {} groups {} GDT blocks (block_size={})", num_groups, num_gdt_blocks, block_size);\n'
    '    let group1_start: u64 = 32768; // group 1 backup superblock is at block 32768\n'
    '    let mut buf = vec![0u8; block_size as usize];\n'
    '    for i in 1u64..=num_gdt_blocks {\n'
    '        let backup_off = (group1_start + i) * block_size;\n'
    '        let primary_off = i * block_size;\n'
    '        if f.seek(SeekFrom::Start(backup_off)).is_err() { log::warn!("GDT repair: seek backup {} failed", i); continue; }\n'
    '        if f.read_exact(&mut buf).is_err() { log::warn!("GDT repair: read backup {} failed", i); continue; }\n'
    '        if f.seek(SeekFrom::Start(primary_off)).is_err() { log::warn!("GDT repair: seek primary {} failed", i); continue; }\n'
    '        if f.write_all(&buf).is_err() { log::warn!("GDT repair: write primary {} failed", i); continue; }\n'
    '        log::info!("GDT repair: GDT block {} restored from block {}", i, group1_start + i);\n'
    '    }\n'
    '    let _ = f.sync_data();\n'
    '    log::info!("GDT repair: done ({} blocks)", num_gdt_blocks);\n'
    '}\n'
    '\n'
)

ANCHOR = '/// Run embedded /bin/e2fsck directly instead of using in-process fsck\n'
if ANCHOR not in src:
    print('ERROR: anchor not found', file=sys.stderr)
    sys.exit(1)
src = src.replace(ANCHOR, REPAIR_FN + ANCHOR, 1)

# ---- patch 2: call repair_abl_gdt before attempting mount, run e2fsck only as fallback ----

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
    '                // Repair all GDT blocks from group-1 backup, then mount.\n'
    '                // Do NOT run e2fsck: it makes things worse by "fixing" GDT with garbage\n'
    '                // values on every failed boot (exit 12 = operational error, not clean fix).\n'
    '                repair_abl_gdt(t.dev.as_ref());\n'
    '                match syslib::fs::mount_with_flags(t.fstype.as_ref(), t.dev.as_ref(), t.dst.as_ref(), flags) {\n'
    '                    Ok(_) => {\n'
    '                        log::info!("Mounted {} after GDT repair", t.dst.as_ref());\n'
    '                    }\n'
    '                    Err(err2) => {\n'
    '                        log::error!("Mount failed after GDT repair: {} -- reflash system.img needed", err2);\n'
    '                        all_success = false;\n'
    '                    }\n'
    '                }'
)

if OLD_BLOCK not in src:
    print('ERROR: e2fsck block not found in src/microhop.rs', file=sys.stderr)
    sys.exit(1)

src = src.replace(OLD_BLOCK, NEW_BLOCK, 1)
# ---- patch 3: show e2fsck output for diagnostics ----
src = src.replace(
    '    cmd.stdout(Stdio::null());\n    cmd.stderr(Stdio::null());',
    '    cmd.stdout(Stdio::inherit());\n    cmd.stderr(Stdio::inherit());',
    1
)

open('src/microhop.rs', 'w').write(src)
print('microhop: comprehensive GDT repair (all GDT blocks) + always-retry-mount + e2fsck output visible')
