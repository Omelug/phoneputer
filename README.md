# phoneputer — NixOS Mobile on OnePlus 6 (enchilada, SDM845)

## Recommended build workflow

```
1. make build-full-kernel   # full kernel fastboot images (system.img + boot.img)
   make flash-system        # EDL flash userdata
   make flash-boot          # EDL flash boot.img

   (optional: make build-minimal for a faster/smaller first flash during HW bringup)

2. make sync-to-phone            # rsync flake repo to phone
   make rebuild-full-native      # nixos-rebuild switch .#nixos-full-native on phone
                                 # most packages fetched from cache.nixos.org
                                 # custom kernel built locally (~1-3h first time)
   make rebuild-full-log-f       # follow build output
```

Most GNOME/Phosh packages are in the official binary cache — no need to cross-compile them.

## Configs

| Config | Build where | Contents |
|---|---|---|
| `nixos-minimal` | homeserver (cross) | minimal kernel, SSH + USB (HW bringup only) |
| `nixos-full-kernel` | homeserver (cross) | full kernel, SSH + USB, no Phosh |
| `nixos-full` | homeserver (cross) | full kernel + Phosh |
| `nixos-full-kernel-native` | phone (native) | full kernel, SSH + USB, no Phosh |
| `nixos-full-native` | phone (native) | full kernel + Phosh |

## See also

- `.claude/CLAUDE.md` — project notes, boot chain, known issues
- `.claude/doc/flash.md` — EDL flash tutorial
- `.claude/doc/TROUBLESHOOTING.md` — troubleshooting
