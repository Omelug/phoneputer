# phoneputer – CLAUDE.md

Pracovní poznámky pro Claude. Kód a komentáře vždy anglicky, tento soubor česky.

**Troubleshooting:** [.claude/doc/TROUBLESHOOTING.md](.claude/doc/TROUBLESHOOTING.md)

**Debugging:** [.claude/doc/DEBUGGING.md](.claude/doc/DEBUGGING.md) — logy, flagy, stage-1 debug

**Debug logy:** `.claude/debug/` — ukládat vždy logy z telefonu sem (`journalctl`, `dmesg`). Gitignorováno kromě `debug_road.md`. Před každou relací přečíst `.claude/debug/debug_road.md`.

**RoadMap** [.claude/ROADMAP.md](.claude/ROADMAP.md)

---

## Projekt

NixOS Mobile na **OnePlus 6 (enchilada, SDM845)**. Cíl: mutable NixOS s Phosh, vlastní kernel ze sdm845/linux, vše fixované na konkrétní verze, snadný rollback.

Aktuální stav větve `znova_a_lepe`: NixOS bootuje s Phosh. Base: `phodina/mobile-nixos-next` (branch `sdm845-next`). Kernel: `codeberg.org/sdm845/linux` (sdm845-next, momentálně 7.4-rc3), definovaný v mobile-nixos-next a přepísaný patchem.

Boot chain: **ABL → boot.img (kernel + microhop initrd, boot_a) → ext4 userdata → systemd**

ABL zapisuje GPT header do LBA 1 userdata při každém bootu — poškozuje ext4 GDT blok 1. Fixuje to e2fsck s backup superblock spouštěný z microhop initrd při každém bootu (patch `0007-microhop-initrd-e2fsck`).

---

## Konvence

- Veškerý kód a komentáře v souborech: **anglicky**
- Tento soubor (`CLAUDE.md`): česky
- Příkazy od uživatele přicházejí česky – normální
- Verze: vše pinnovat na konkrétní commit hash / tag, ne `latest` nebo `unstable` větve bez hashi

---

## Cíle (prioritizováno)

1. **Nespouštět spojení** – SSH výpadky jsou realita. Vždy preferovat `nixos-rebuild boot` (aplikuje při příštím restartu) před `switch`. Pro testování `nixos-rebuild test` (dočasné, nezmění boot entry).
2. **Rollback** – NixOS generace to řeší nativně: `nixos-rebuild switch --rollback` nebo výběr generace v bootloaderu.
3. ✅ **Phosh** jako mobilní DE — hotovo.
4. ✅ **Kernel ze sdm845/linux** – sdm845-next, momentálně 7.4-rc3, přepsán patchem v `patches/mobile-nixos-next-0008-*.patch`.
5. ✅ **Kompilace na buildu** – `make build-full-on-homeserver`, build na homeserveru, výsledek stažen na laptop.
6. **4G + přední kamera** – vyžaduje novější firmware + kernel config (`CONFIG_QCOM_Q6V5_MSS` atd.). Viz mwlaboratories/phoneputer 4G větev jako referenci.

---

## Kernel

Zdroj: `https://codeberg.org/sdm845/linux`, větev `sdm845-next`.

Kernel je definován v `mobile-nixos-next` (`devices/families/sdm845-mainline/kernel/default.nix`) a přepsán patchem:

```
patches/mobile-nixos-next-0008-sdm845-kernel-7.4-rc3.patch
```

Aktualizace kernelu = nový patch který změní `rev`, `hash` a `version` v tom souboru. Hash získáš přes:
```bash
nix-prefetch-url --unpack "https://codeberg.org/sdm845/linux/archive/<commit>.tar.gz"
nix hash convert --to sri --type sha256 <base32-hash>
```

**Pozor**: sdm845/linux je 3+ GB i se shallow clone – neklonovat lokálně.

---

## ccache na mobilu

**Závěr: ano, vyplatí se** pro iterativní rebuildy. Počáteční build bude pomalý (aarch64 nativně), ale změny kernelu/konfigurace se ušetří.

Nastavení limitu velikosti v `~/.config/ccache/ccache.conf`:
```
max_size = 2G
```

V NixOS konfiguraci:
```nix
programs.ccache.enable = true;
nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" ];
```

Ccache cache kernel buildů (ne Nix store) – Nix sandbox to jinak nedovolí, potřebuje `extra-sandbox-paths`.

---

## cachix

5 GB je málo pro celý Nix store. Možnosti:
- **Cachix GC**: `cachix pin` pro důležité closure, zbytek nechávat mazat
- Alternativa: **nix-serve** lokálně (server ↔ telefon přes LAN) – žádný cloud limit
- Doporučení: začít bez cachix, přidat až bude jasné, co se tam reálně ukládá

---

## Rollback a bezpečnost spojení

```bash
# Bezpečný způsob – aplikuje při rebootu, SSH výpadek nevadí:
nixos-rebuild boot --flake .#phoneputer-full

# Testování bez trvalé změny:
nixos-rebuild test --flake .#phoneputer-full

# Rollback na předchozí generaci:
nixos-rebuild switch --rollback

# Výpis generací:
nix-env --list-generations --profile /nix/var/nix/profiles/system
```

---

## Phosh

Phosh běží přes `services.desktopManager.phosh` z mobile-nixos-next. Konfig v `phosh.nix`.

Pokud Phosh nenaběhne: zkontroluj `journalctl -u phosh` a `journalctl -u seatd`. TTY1 je vyhrazen pro Phosh (`getty@tty1` je zakázán).

---

## mobile-nixos-next — přístupy bez forku

`mobile-nixos-next` je flake input z `github:phodina/mobile-nixos-next/sdm845-next`.
Lokální úpravy jsou patche v `patches/` aplikované přes `applyPatches` ve `flake.nix`.

Aktuální patche:
```
patches/mobile-nixos-next-0001-kernel-builder-platform-linux-kernel-fallback.patch
patches/mobile-nixos-next-0002-sdm845-kernel-config-hostcc.patch
patches/mobile-nixos-next-0003-linux-firmware-zstd-build-platform.patch
patches/mobile-nixos-next-0004-enchilada-firmware-zap-path.patch
patches/mobile-nixos-next-0005-sdm845-kernel-usb-rndis.patch
patches/mobile-nixos-next-0006-auto-resize-e2fsck-fy.patch
patches/mobile-nixos-next-0007-microhop-initrd-e2fsck.patch   ← e2fsck backup superblock fix pro ABL GPT corruption
patches/mobile-nixos-next-0008-sdm845-kernel-7.4-rc3.patch    ← kernel src override
```

Pro přidání nové úpravy:
1. Udělat diff oproti `.claude/repos/mobile-nixos-next/`: `diff -u orig new > patches/mobile-nixos-next-000X-popis.patch`
2. Přidat patch do `mobile-nixos-src.patches` ve `flake.nix`

---

## Klonované repozitáře (bez historie)

Udržovat v `.claude/repos/` (shallow clones pro referenci):

| `.claude/repos/` složka | Odpovídá |
|--------------------------|----------|
| `bengalos-firmware` | flake input `bengalos-firmware` (salsa BengalOS pkgs) |
| `mobile-nixos-next` | flake input `mobile-nixos-next` (referenční, read-only) |

**Pozor**: `.claude/repos/` jsou read-only reference — nikdy do nich nezapisovat.

---

## Výsledky buildu — results/

Všechny Makefile výstupy jdou do `results/` (gitignorováno):

```
results/result-mobile/       ← nix build android-fastboot-images
results/result-system-full/  ← nix build system.toplevel (deploy targets)
results/nixos-system.img     ← symlink → result-mobile/system.img
results/nixos-boot.img       ← symlink → result-mobile/boot.img
results/nixos-system-p1.img, -p2.img ← split pro EDL flash
results/vbmeta_disabled.img  ← symlink → external/decrypted-ops/
results/oxygenos/            ← OxygenOS zip + decrypted-ops
```

Při prvním použití nového Makefile: `make init-results` přesune existující soubory.

---

## Zdroje

| Zdroj | URL | K čemu |
|-------|-----|--------|
| mobile-nixos-next | https://github.com/phodina/mobile-nixos-next | NixOS Mobile base (aktivní) |
| sdm845/linux kernel | https://codeberg.org/sdm845/linux | vlastní kernel (sdm845-next větev) |
| phoneputer 4G větev | https://github.com/mwlaboratories/phoneputer/tree/4g-testing | 4G tutoriál (referenční) |
| BengalOS recipes | https://salsa.debian.org/BengalOS-team/bengalos-recipes | Phosh/Debian inspirace |
| NixOS Mobile docs | https://mobile.nixos.org/ | dokumentace |
| RoE Wiki EDL restore | https://wiki.realmofespionage.xyz/android:oneplus_6_enchilada | EDL obnova do OxygenOS |
| bkerler/edl | https://github.com/bkerler/edl | EDL flash nástroj (nepoužíváme — qdl lepší) |
| bkerler/oppo_decrypt | https://github.com/bkerler/oppo_decrypt | dešifrování OPS balíků |
| OxygenOS 10.3.8 (A6003) | https://onepluscommunityserver.com/list/Unbrick_Tools/OnePlus_6/Q/OnePlus_6_OxygenOS_10.3.8.zip | firmware pro EDL obnovu, md5: cac18fdf6e8bc87a17a911ec95d67078 |
| XDA unbrick tools | https://xdaforums.com/t/op6-collection-of-unbrick-tools.3796237/ | starší OOS pro NVBackupUI fix |

---

## Tutoriál

Tutoriál je v `.claude/doc/flash.md`.

---

## EDL setup (nutný před každým flashováním)

**Loader**: `fhprg_op6t.bin` – `prog_firehose_ddr.elf` nefunguje (Validate image failed 1:2)  
**Nástroj**: `nix run nixpkgs#qdl` (vždy s `-d` pro debug) – ne bkerler/edl (problémy s libusb)  
**EDL trigger**: `adb reboot edl` spustit hned PO spuštění qdl — nebo hardware: Vol Down + Vol Up + Power (držet) → displej zhasne → `lsusb | grep 9008`

```bash
make udev    # udev pravidlo (nutné po každém rebootu laptopu)
make loader  # zkopíruje fhprg_op6t.bin z .venv (jednou)
```

---

## Flash NixOS přes EDL — aktuální postup (dva EDL sessions)

**Architektura partitionů:**
- `boot_a` / `boot_b` (LUN 4): NixOS kernel + microhop initrd (Android boot.img)
- `dtbo_a` / `dtbo_b` (LUN 4): prázdné (nuly) pro mainline kernel
- `vbmeta_a` / `vbmeta_b` (LUN 4): AVB disabled
- `userdata` (LUN 0, sector 1601344): NixOS rootfs (ext4, label `NIXOS_SYSTEM`) – ~50 GB

**Session 1 – system partition (userdata):**
```bash
make flash-system   # Terminál 1
adb reboot edl      # Terminál 2 – hned po spuštění qdl
```
Trvá ~5 min.

**Session 2 – boot.img do boot_a + boot_b:**
```bash
make flash-boot     # Terminál 1
adb reboot edl      # Terminál 2
```
Trvá ~15 sec. Flashuje kernel+initrd + vbmeta_disabled + dtbo_empty.

**Po prvním bootu:**
```bash
ssh root@<ip>       # heslo: nixtheplanet (změnit po setupu)
```

**Budoucí aktualizace systému (bez EDL):**
```bash
make deploy-full           # build + push přes ADB/SSH → aktivuje při příštím rebootu
make deploy-full-kernel    # totéž + přepíše boot_a přes dd (jen při změně kernelu)
```

**Obnova OxygenOS bootloaderu:**
```bash
make edl-restore    # Terminál 1
adb reboot edl      # Terminál 2
```

---

## Upozornění / known issues

- **qdl v2.6 uint32 overflow**: soubory > 4 GB se flashují špatně – zapíše se jen `file_size mod 2^32` bytů. system.img musí být < 4 GB.
- **qdl v2.6 display bug**: soubory 2–4 GB zobrazují záporný byte count (`printf("%d", size_t)` — signed int32 overflow). Write je 64-bit clean, data jsou správně zapsaná. Ignorovat, pokud qdl hlásí `flashed ... successfully`.
- **ABL GPT corruption**: ABL při každém bootu zapíše GPT header do LBA 1 userdata → poškodí ext4 GDT blok 1. Fixuje to e2fsck z microhop initrd (patch 0007) pomocí backup superblock. Bez toho kernel panic při mountu rootfs.
- **fastboot nefunguje**: `fastboot devices` nikdy nenajde zařízení přes ABL. EDL (qdl) je jediná fungující cesta pro první flash.
- `PermitRootLogin = "yes"` a plaintext heslo `nixtheplanet` – změnit po prvním setup
- PipeWire zakázán kvůli tichému zvuku, pulseaudio aktivní
