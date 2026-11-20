#!/usr/bin/env python3
# Applied via postPatch in flake.nix overrideAttrs for microhop.
#
# ABL (Android Bootloader) writes 0x20455F25 to bytes 8192-8195 of userdata on every boot,
# corrupting bg_block_bitmap_lo of ext4 group 0. e2fsck -y -f exits 12 because it can't
# repair the primary GDT when it itself is corrupted.
#
# Fix: when e2fsck exits >= 4 (errors left uncorrected), retry with -b 32768 (backup
# superblock at group 1, default ext4 layout). The backup GDT is uncorrupted, so e2fsck
# can read it, verify/repair the primary GDT, and exit 1 (corrected). Mount then succeeds.

import sys

src = open('src/microhop.rs').read()

# ---- patch 1: split run_external_e2fsck into two functions ----
old_func = (
    'fn run_external_e2fsck(device: &str) -> Result<i32, String> {\n'
    '    let e2fsck_path = "/bin/e2fsck";\n'
    '    if !Path::new(e2fsck_path).exists() {\n'
    '        return Err(format!("{} not found in initramfs", e2fsck_path));\n'
    '    }\n'
    '\n'
    '    log::info!("Starting filesystem check on {}", device);\n'
    '    log::info!("This may take several minutes for corrupted filesystems...");\n'
    '\n'
    '    let mut cmd = Command::new(e2fsck_path);\n'
    '    // Use -y (answer yes to all) for severe corruption\n'
    '    // -f forces check even if filesystem seems clean\n'
    '    // -v for verbose output\n'
    '    cmd.arg("-y");\n'
    '    cmd.arg("-f");\n'
    '    cmd.arg(device);\n'
    '    cmd.stdout(Stdio::null());\n'
    '    cmd.stderr(Stdio::null());\n'
    '\n'
    '    match cmd.status() {\n'
    '        Ok(st) => match st.code() {\n'
    '            Some(c) => {\n'
    '                log::info!("e2fsck finished with exit code {}", c);\n'
    '                Ok(c)\n'
    '            }\n'
    '            None => Err("e2fsck terminated by signal".to_string()),\n'
    '        },\n'
    '        Err(e) => Err(format!("failed to execute /bin/e2fsck: {}", e)),\n'
    '    }'
)

new_func = (
    'fn run_e2fsck_cmd(e2fsck_path: &str, device: &str, extra_args: &[&str]) -> Result<i32, String> {\n'
    '    let mut cmd = Command::new(e2fsck_path);\n'
    '    for a in extra_args { cmd.arg(a); }\n'
    '    cmd.arg(device);\n'
    '    cmd.stdout(Stdio::null());\n'
    '    cmd.stderr(Stdio::null());\n'
    '    match cmd.status() {\n'
    '        Ok(st) => match st.code() {\n'
    '            Some(c) => { log::info!("e2fsck finished with exit code {}", c); Ok(c) }\n'
    '            None => Err("e2fsck terminated by signal".to_string()),\n'
    '        },\n'
    '        Err(e) => Err(format!("failed to execute e2fsck: {}", e)),\n'
    '    }\n'
    '}\n'
    '\n'
    'fn run_external_e2fsck(device: &str) -> Result<i32, String> {\n'
    '    let e2fsck_path = "/bin/e2fsck";\n'
    '    if !Path::new(e2fsck_path).exists() {\n'
    '        return Err(format!("{} not found in initramfs", e2fsck_path));\n'
    '    }\n'
    '    log::info!("Starting filesystem check on {}", device);\n'
    '    let code = run_e2fsck_cmd(e2fsck_path, device, &["-y", "-f"])?;\n'
    '    if code >= 4 {\n'
    '        // Primary GDT corrupted (ABL writes bytes 8192-8195 on every boot).\n'
    '        // Retry with backup superblock at block 32768 (group 1, default ext4 layout).\n'
    '        log::warn!("e2fsck exit {}, retrying with backup superblock -b 32768", code);\n'
    '        return run_e2fsck_cmd(e2fsck_path, device, &["-b", "32768", "-y", "-f"]);\n'
    '    }\n'
    '    Ok(code)'
)

if old_func not in src:
    print('ERROR: run_external_e2fsck pattern not found in src/microhop.rs', file=sys.stderr)
    sys.exit(1)

src = src.replace(old_func, new_func, 1)
open('src/microhop.rs', 'w').write(src)
print('microhop: patched run_external_e2fsck to retry with backup superblock on GDT corruption')
