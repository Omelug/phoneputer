# phoneputer — NixOS Mobile on OnePlus 6 (enchilada, SDM845)

## Recommended build workflow

```
1. make build-minimal            # smallest image, kernel iteration / HW testing
   make flash-system             # EDL flash
   make flash-boot

2. make build-bootstrap-on-homeserver   # full kernel, no Phosh (~10 min cross-compile)
   make deploy-bootstrap                # copy to phone + set boot generation
   adb shell reboot

3. make sync-to-phone            # rsync flake repo to phone
   make rebuild-full-native      # nixos-rebuild switch .#phoneputer-full-native on phone
                                 # most packages fetched from cache.nixos.org
                                 # custom kernel built locally (~1-3h first time)
   make rebuild-full-log-f       # follow build output
```

Step 3 replaces cross-compiling all GNOME/Phosh packages on the homeserver.
Most packages (webkitgtk, mesa, etc.) are available in the official binary cache.

## Configs

| Config | Build where | Contents |
|---|---|---|
| `phoneputer-minimal` | homeserver (cross) | minimal kernel, SSH + USB |
| `phoneputer-bootstrap` | homeserver (cross) | full kernel, SSH + USB, no Phosh |
| `phoneputer-full` | homeserver (cross) | full kernel + Phosh |
| `phoneputer-bootstrap-native` | phone (native) | full kernel, SSH + USB, no Phosh |
| `phoneputer-full-native` | phone (native) | full kernel + Phosh |

## See also

- `.claude/CLAUDE.md` — project notes, boot chain, known issues
- `.claude/doc/flash.md` — EDL flash tutorial
- `.claude/doc/TROUBLESHOOTING.md` — troubleshooting
