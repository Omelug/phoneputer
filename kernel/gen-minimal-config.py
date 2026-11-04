#!/usr/bin/env python3
"""
Generate a kconfig fragment that disables =m modules not loaded on the running system.

Usage:
  python3 gen-minimal-config.py \
    --config /tmp/phone-kernel.config \
    --lsmod  /tmp/phone-lsmod.txt \
    --compiled /tmp/phone-modules-compiled.txt \
    --out kernel/sdm845-modules-minimal.config
"""
import argparse, re, sys

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config",   required=True)
    ap.add_argument("--lsmod",    required=True)
    ap.add_argument("--compiled", required=True)
    ap.add_argument("--out",      required=True)
    args = ap.parse_args()

    loaded = {l.strip().replace("-", "_")
              for l in open(args.lsmod) if l.strip()}

    compiled = {l.strip().replace("-", "_")
                for l in open(args.compiled) if l.strip()}

    unused = compiled - loaded

    # Parse =m entries from full config
    mod_entries = {}  # CONFIG_FOO -> "m"
    for line in open(args.config):
        m = re.match(r'^(CONFIG_\w+)=m$', line.strip())
        if m:
            mod_entries[m.group(1)] = "m"

    disable = []
    keep    = []
    for cfg, val in sorted(mod_entries.items()):
        # Heuristic: CONFIG_FOO_BAR -> foo_bar (module filename without path)
        name = cfg[len("CONFIG_"):].lower()
        if name in unused:
            disable.append(cfg)
        else:
            keep.append(cfg)

    with open(args.out, "w") as f:
        f.write("# Minimal module overlay — disable =m modules not loaded on enchilada.\n")
        f.write(f"# Generated from lsmod ({len(loaded)} loaded) vs compiled ({len(compiled)} .ko).\n")
        f.write(f"# {len(disable)} of {len(mod_entries)} =m entries disabled; {len(keep)} kept.\n")
        f.write("# Applied on top of sdm845-bengalos.config in kernel-sdm845-next.nix.\n\n")
        for cfg in disable:
            f.write(f"{cfg}=n\n")

    print(f"=m entries:  {len(mod_entries)}")
    print(f"Can disable: {len(disable)}")
    print(f"Keep =m:     {len(keep)}")
    print(f"Written:     {args.out}")

if __name__ == "__main__":
    main()
