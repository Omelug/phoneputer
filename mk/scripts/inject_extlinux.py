#!/usr/bin/env python3
"""
Inject /boot/extlinux/extlinux.conf into a writable copy of a NixOS mobile
system.img so U-Boot can boot it directly without a prior Android boot.img step.

Finds the mobile-nixos kernel (Image) in the Nix store embedded in the image.
Initrd: first tries /nix/store (old mobile-nixos layout), then extracts the
ramdisk from the sibling boot.img (mwlaboratories layout).
Reads the kernel cmdline from the sibling Android boot.img header.

Usage:
    python3 inject_extlinux.py <writable-system.img>
"""

import os
import re
import struct
import subprocess
import sys
import tempfile


def die(msg: str) -> None:
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def debugfs_ls(image: str, path: str) -> str:
    r = subprocess.run(["debugfs", "-R", f"ls {path}", image],
                       capture_output=True, text=True)
    return r.stdout + r.stderr


def find_store_entry(image: str, pattern: str, label: str = "",
                     exclude_suffixes: tuple = ()) -> str | None:
    text = debugfs_ls(image, "/nix/store")
    for m in re.finditer(pattern, text):
        entry = m.group(1)
        if not any(entry.endswith(s) for s in exclude_suffixes):
            return entry
    return None


def find_boot_img(image_path: str) -> str:
    project_root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    for candidate in [
        os.path.join(project_root, "results", "result-mobile", "boot.img"),
        os.path.join(project_root, "mobile-nixos", "result", "boot.img"),
    ]:
        if os.path.exists(candidate):
            return candidate
    return ""


def read_boot_cmdline(boot_img: str) -> str:
    fallback = "console=tty1 loglevel=4 lsm=landlock,yama,bpf"
    if not boot_img:
        print("  boot.img not found, using default cmdline")
        return fallback
    with open(boot_img, "rb") as f:
        header = f.read(576)
    if header[:8] != b"ANDROID!":
        return fallback
    raw = header[64:576].rstrip(b"\x00").decode("utf-8", errors="replace").strip()
    return raw if raw else fallback


def extract_ramdisk(boot_img: str) -> bytes:
    """Extract ramdisk bytes from Android boot.img."""
    with open(boot_img, "rb") as f:
        hdr = f.read(1648)
    page_size    = struct.unpack_from("<I", hdr, 36)[0]
    kernel_size  = struct.unpack_from("<I", hdr, 8)[0]
    ramdisk_size = struct.unpack_from("<I", hdr, 16)[0]
    kernel_pages = (kernel_size + page_size - 1) // page_size
    ramdisk_off  = (1 + kernel_pages) * page_size
    with open(boot_img, "rb") as f:
        f.seek(ramdisk_off)
        return f.read(ramdisk_size)


def inject(image: str) -> None:
    if not os.path.exists(image):
        die(f"Image not found: {image}")
    if not os.access(image, os.W_OK):
        die(f"Image is read-only: {image}  (pass a writable copy, not a Nix store path)")

    boot_img = find_boot_img(image)

    # Nix hash is always 32 base32 chars. Require hash + "-linux-" to avoid matching
    # util-linux. Exclude -modules/-dev via Python filter to avoid lookbehind backtracking.
    kernel_dir = find_store_entry(image,
        r"([a-z0-9]{32}-linux-(?:[a-z0-9]+-[a-z0-9]+-linux-[a-z0-9]+-)?(\d+\.\d+\.\d+)[^\s]*)",
        "Linux kernel",
        exclude_suffixes=("-modules", "-dev"))
    if not kernel_dir:
        die("Linux kernel not found in /nix/store — run 'make build' or 'make build-full' first")

    # Try to find initrd in /nix/store (old layout), else extract from boot.img
    initrd_store = find_store_entry(image, r"(\S+-mobile-nixos-initrd-\S+?)(?!\S)")
    if initrd_store:
        initrd_path = f"/nix/store/{initrd_store}/initrd"
        initrd_tmp  = None
    elif boot_img:
        print("  Initrd not in /nix/store — extracting ramdisk from boot.img")
        ramdisk = extract_ramdisk(boot_img)
        tmp_rd = tempfile.NamedTemporaryFile(suffix=".initrd", delete=False)
        tmp_rd.write(ramdisk)
        tmp_rd.close()
        initrd_tmp  = tmp_rd.name
        initrd_path = "/boot/initrd"
    else:
        die("Initrd not found in /nix/store and boot.img not found")

    kernel  = f"/nix/store/{kernel_dir}/Image"
    dtb     = f"/nix/store/{kernel_dir}/dtbs/qcom/sdm845-oneplus-enchilada.dtb"
    cmdline = read_boot_cmdline(boot_img)

    dtb_check = debugfs_ls(image, f"/nix/store/{kernel_dir}/dtbs/qcom")
    if "sdm845-oneplus-enchilada.dtb" not in dtb_check:
        print("  WARNING: DTB not found, skipping FDT line")
        dtb = None

    conf = "TIMEOUT 0\n\nLABEL nixos\n"
    conf += f"  KERNEL {kernel}\n"
    if dtb:
        conf += f"  FDT {dtb}\n"
    conf += f"  INITRD {initrd_path}\n"
    conf += f"  APPEND {cmdline}\n"

    print(f"  Kernel:  {kernel}")
    print(f"  DTB:     {dtb or '(not found, skipped)'}")
    print(f"  Initrd:  {initrd_path}")
    print(f"  Cmdline: {cmdline}")

    with tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False) as f:
        f.write(conf)
        tmp_conf = f.name

    try:
        cmds = ["mkdir /boot", "mkdir /boot/extlinux",
                "rm /boot/extlinux/extlinux.conf"]
        if initrd_tmp:
            cmds += ["rm /boot/initrd", f"write {initrd_tmp} /boot/initrd"]
        cmds += [f"write {tmp_conf} /boot/extlinux/extlinux.conf", "quit"]

        r = subprocess.run(["debugfs", "-w", image],
                           input="\n".join(cmds), capture_output=True, text=True)
        real_errors = [l for l in r.stderr.splitlines()
                       if l.strip()
                       and "already exists" not in l
                       and "File not found" not in l
                       and not l.startswith("debugfs")]
        if real_errors:
            print("\n".join(real_errors), file=sys.stderr)
            die("debugfs reported errors")
        print("  Written: /boot/extlinux/extlinux.conf")
    finally:
        os.unlink(tmp_conf)
        if initrd_tmp:
            os.unlink(initrd_tmp)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <writable-system.img>")
        sys.exit(1)
    inject(sys.argv[1])
