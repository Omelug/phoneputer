#!/usr/bin/env python3
"""
Inject /boot/extlinux/extlinux.conf into a writable copy of a NixOS mobile
system.img so U-Boot can boot it directly without a prior Android boot.img step.

Finds the mobile-nixos kernel (Image.gz) and initrd in the Nix store embedded
in the image, reads the kernel cmdline from the sibling Android boot.img, then
writes /boot/extlinux/extlinux.conf via debugfs.

Usage:
    python3 inject_extlinux.py <writable-system.img>
"""

import os
import re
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


def find_store_entry(image: str, pattern: str, label: str) -> str:
    text = debugfs_ls(image, "/nix/store")
    m = re.search(pattern, text)
    if not m:
        die(f"{label} not found in /nix/store — run 'make build' first")
    return m.group(1)


def read_boot_cmdline(image_path: str) -> str:
    """Extract kernel cmdline from the Android boot.img built alongside system.img."""
    script_dir = os.path.dirname(os.path.abspath(__file__))
    # Check new results/ layout first, fall back to old mobile-nixos/ layout
    for candidate in [
        os.path.join(script_dir, "results", "result-mobile", "boot.img"),
        os.path.join(script_dir, "mobile-nixos", "result", "boot.img"),
    ]:
        if os.path.exists(candidate):
            boot_img = candidate
            break
    else:
        boot_img = ""
    fallback = "console=tty1 loglevel=4 lsm=landlock,yama,bpf"
    if not boot_img:
        print("  boot.img not found (checked results/result-mobile/ and mobile-nixos/result/), using default cmdline")
        return fallback
    with open(boot_img, "rb") as f:
        header = f.read(576)
    if header[:8] != b"ANDROID!":
        return fallback
    # cmdline field starts at byte 64, length 512
    raw = header[64:576].rstrip(b"\x00").decode("utf-8", errors="replace").strip()
    return raw if raw else fallback


def inject(image: str) -> None:
    if not os.path.exists(image):
        die(f"Image not found: {image}")
    if not os.access(image, os.W_OK):
        die(f"Image is read-only: {image}  (pass a writable copy, not a Nix store path)")

    # [^\s]* captures the full version including rc/date suffixes; lookbehinds exclude -modules/-dev.
    kernel_dir = find_store_entry(image, r"(\S+-linux-\d+\.\d+\.\d+[^\s]*)(?<!-modules)(?<!-dev)", "Linux kernel")
    initrd_dir  = find_store_entry(image, r"(\S+-mobile-nixos-initrd-\S+?)(?!\S)", "mobile-nixos initrd")

    kernel  = f"/nix/store/{kernel_dir}/Image.gz"
    initrd  = f"/nix/store/{initrd_dir}/initrd"
    cmdline = read_boot_cmdline(image)

    conf = (
        "TIMEOUT 0\n"
        "\n"
        "LABEL nixos\n"
        f"  KERNEL {kernel}\n"
        f"  INITRD {initrd}\n"
        f"  APPEND {cmdline}\n"
    )

    print(f"  Kernel:  {kernel}")
    print(f"  Initrd:  {initrd}")
    print(f"  Cmdline: {cmdline}")

    with tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False) as f:
        f.write(conf)
        tmp = f.name

    try:
        # debugfs stdin: create dirs (ignore "File exists"), then write the conf
        cmds = "\n".join([
            "mkdir /boot",
            "mkdir /boot/extlinux",
            f"write {tmp} /boot/extlinux/extlinux.conf",
            "quit",
        ])
        r = subprocess.run(["debugfs", "-w", image],
                           input=cmds, capture_output=True, text=True)
        # "File exists" on mkdir is expected on re-runs; anything else is a real error
        real_errors = [l for l in r.stderr.splitlines()
                       if l.strip()
                       and "File exists" not in l
                       and not l.startswith("debugfs")]
        if real_errors:
            print("\n".join(real_errors), file=sys.stderr)
            die("debugfs reported errors")
        print("  Written: /boot/extlinux/extlinux.conf")
    finally:
        os.unlink(tmp)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <writable-system.img>")
        sys.exit(1)
    inject(sys.argv[1])
