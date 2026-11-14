# Debugging Guide — phoneputer (NixOS Mobile, OnePlus 6)

## U-Boot sériová konzole (přes USB)

U-Boot podporuje sériovou konzoli přes USB (CDC ACM gadget) — telefon se přes USB připojí k laptopu jako sériový port.

Použití: říci Claudovi, že chceš USB konzoli → spustit minicom/picocom na `/dev/ttyACM0`, pak zapnout telefon.

```bash
# USB CDC serial na laptopu:
picocom -b 115200 /dev/ttyACM0

# Nebo minicom:
minicom -D /dev/ttyACM0 -b 115200
```

U-Boot výstup při bootu ukáže:
- `blkmap get root dev ubootdev` — zda se podařilo namapovat userdata
- `sysboot blkmap ...` — zda U-Boot našel extlinux.conf
- `booti` — zda se kernel spustil

---

## Připojení k telefonu

```bash
# USB přes ADB forward (nejspolehlivější)
adb forward tcp:2222 tcp:22
ssh -p 2222 -o StrictHostKeyChecking=no root@localhost    # root heslo: nixtheplanet
ssh -p 2222 -o StrictHostKeyChecking=no nixos@localhost   # user heslo: nixtheplanet

# Zkratka v Makefile:
make ssh
```

## Logové soubory

| Příkaz | K čemu |
|--------|--------|
| `journalctl -xe --no-pager` | Systémové logy (systemd units) |
| `journalctl -u phosh -f` | Live logy Phosh DE |
| `journalctl -u phosh -n 100 --no-pager` | Posledních 100 řádků Phosh |
| `journalctl -u NetworkManager -n 50` | WiFi/NetworkManager |
| `dmesg \| tail -100` | Kernel ring buffer (driver chyby, hardware) |
| `dmesg -w` | Live kernel výstup |
| `dmesg \| grep -i "error\|fail\|warn"` | Jen chyby/varování z kernelu |
| `cat /var/log/stage-1-init.log` | Stage-1 initrd logy (pokud existuje) |

## Ukládání logů do .claude/debug/

```bash
# Uložit aktuální logy (spustit z projektu na laptopu)
ssh -p 2222 root@localhost "journalctl -xe --no-pager" > .claude/debug/journal-$(date +%Y%m%d-%H%M).log
ssh -p 2222 root@localhost "dmesg" > .claude/debug/dmesg-$(date +%Y%m%d-%H%M).log
ssh -p 2222 root@localhost "systemctl status phosh" > .claude/debug/phosh-status-$(date +%Y%m%d-%H%M).log
```

Debug složka ignoruje všechny soubory kromě `debug_road.md` — logy se necommitují.

## Přidání debug flagů do kernelu

Kernel config je v `kernel/sdm845-bengalos.config`. Přidat řádek:

```
CONFIG_DYNAMIC_DEBUG=y
CONFIG_DRM_DEBUG=y          # GPU debug
CONFIG_QCOM_VENUS_DEBUG=y   # Video codec
```

Po změně: `make rebuild-phosh-on-phone` (nebo `make deploy-switch-phosh`).

Aktivovat dynamický debug za běhu:
```bash
echo "file drivers/gpu/drm/* +p" > /sys/kernel/debug/dynamic_debug/control
dmesg -w   # sledovat výstup
```

## Phosh / Wayland debug

```bash
# Phosh logy s detailní úrovní
WAYLAND_DEBUG=1 phosh 2>&1 | head -200

# Compositor stav
ssh -p 2222 nixos@localhost "WAYLAND_DISPLAY=wayland-0 weston-info 2>/dev/null || echo 'not running'"

# Stav Phosh service
systemctl status phosh
systemctl cat phosh   # zobrazí unit file
```

## Stage-1 initrd debug

Při chybě bootu se spustí shell (`mobile.boot.stage-1.shell.shellOnFail = true` v configuration.nix).

```bash
# V stage-1 shellu:
ls /dev/disk/by-label/   # zkontrolovat partitions
mount | grep NIXOS       # ověřit mounty
cat /proc/cmdline        # kernel command line
dmesg | grep -i "error\|fail"
```

ADB funguje i v stage-1 (`mobile.adbd.enable = true`):
```bash
adb shell                # stage-1 shell přes ADB
```

## NixOS rebuild debug

```bash
# Detailní výpis při buildu
nixos-rebuild switch --flake .#phoneputer-phosh -L 2>&1 | tee .claude/debug/rebuild-$(date +%Y%m%d).log

# Jen zkontrolovat co se změní (dry-run)
nixos-rebuild dry-build --flake .#phoneputer-phosh

# Rollback na předchozí generaci
nixos-rebuild switch --rollback
```

## Síť / WiFi

```bash
nmcli device status          # stav WiFi
nmcli connection show        # uložená připojení
journalctl -u NetworkManager -f   # live WiFi logy

# Zkontrolovat ath10k_snoc modul
lsmod | grep ath10k
dmesg | grep ath10k
```

## Místo na disku

```bash
df -h /                      # celkové místo (NIXOS_SYSTEM partition)
du -sh /nix/store            # velikost Nix store
nix-collect-garbage -d       # smazat staré generace (uvolní 5-20GB)
```

---

## patches/ — přehled a důvody

Patche v `patches/` aplikovány na mobile-nixos přes `applyPatches` ve `flake.nix`.
Každý patch opravuje konkrétní inkompatibilitu mobile-nixos se současným nixpkgs.

| Patch | Co opravuje | Kdy potřeba |
|-------|-------------|-------------|
| **0002** kernel/builder: `platform.linux-kernel` | nixpkgs 2026-10 odstranil `linux-kernel` z `stdenv.hostPlatform` — přidán `or` fallback pro aarch64 | ≥ Nov 2026 |
| **0004** modDirVersion: `-sdm845` suffix | `CONFIG_LOCALVERSION="-sdm845"` v kernel configu instaluje moduly do `lib/modules/<ver>-sdm845/`, ale Nix expr používal jen `version` → build fail | vždy (kernel-specifické) |
| **0005** HOSTCC cross-compilation | Při cross (x86_64→aarch64) `buildPackages.gcc` = aarch64 cross-wrapper bez plain `gcc` → kernel Makefile selže na HOSTCC; fix: `buildPackages.buildPackages.gcc` = native | cross build |
| **0006** libinput: odstranění libwacom/graphviz z `.override{}` | nixpkgs 2026+ odstranil `libwacom` a `graphviz` z `libinput.override` parametrů → Nix hlásí "unexpected argument" | ≥ Nov 2026 |

**Neaktivní patche** (v `patches/`, ale nejsou v `flake.nix`):
- **0007** libxkbcommon flags: byl vytvořen pro June 2025 downgrade, aplikoval se na již patchnutý source → vždy selhal; smazat

**Overlay v flake.nix** (ne patch, ale stejná kategorie):
- `perl.postConfigure`: CVE-2025-40909 přidal `HAS_FDOPENDIR` do `config_h.SH`, perl-cross 1.6 ho nezkoumá → prázdný preprocessor symbol → GCC 14 odmítá. Sed fixuje `xconfig.h` po configure.

**Nix store korupce (2026-11-12)**: `/nix/store/qq1rvysvppkswsbi8m0j7a0l3fa4pjar-source` (mruby-logger gem) měl všechny soubory prázdné — hash v DB nesouhlasil s obsahem (`nix-store --verify-path` to detekuje). Oprava: `nix-store --delete <path>`, nix znovu stáhne.
