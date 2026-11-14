# phoneputer – CLAUDE.md

Pracovní poznámky pro Claude. Kód a komentáře vždy anglicky, tento soubor česky.

**Troubleshooting:** [.claude/doc/TROUBLESHOOTING.md](.claude/doc/TROUBLESHOOTING.md)

**Debugging:** [.claude/doc/DEBUGGING.md](.claude/doc/DEBUGGING.md) — logy, flagy, stage-1 debug

**Debug logy:** `.claude/debug/` — ukládat vždy logy z telefonu sem (`journalctl`, `dmesg`). Gitignorováno kromě `debug_road.md`. Před každou relací přečíst `.claude/debug/debug_road.md`.

**RoadMap** [.claude/ROADMAP.md](.claude/ROADMAP.md)

---

## Projekt

NixOS Mobile na **OnePlus 6 (enchilada, SDM845)**. Cíl: mutable NixOS s Phosh, vlastní kernel ze sdm845/linux, vše fixované na konkrétní verze, snadný rollback.

Aktuální stav větve `znova_a_lepe`: NixOS bootuje, U-Boot (mainline, non-SPL) se buduje z flake inputu přes `make build-uboot` / `make flash-uboot`. Boot chain (cíl): ABL → U-Boot (boot_a, Android boot.img) → extlinux scan → kernel+initrd → stage-1 → systemd. Phosh konfig a sdm845-next kernel jako `phoneputer-phosh` varianta.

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
3. ✅ **Phosh** jako mobilní DE místo GNOME — hotovo v `phoneputer-phosh` variantě.
4. ✅ **Kernel ze sdm845/linux** – flake input `sdm845-linux`, codeberg sdm845-next, version auto-detected z Makefile.
5. ✅ **Kompilace na mobilu** s ccache — `make rebuild-phosh-on-phone`, ccache enabled v `phosh.nix`.
6. **mwlaboratories/mobile-nixos fork** (sdm845-bleeding-edge) – přidává 4G, přední kameru. Tři věci najednou: (1) novější firmware, (2) aktualizovaný kernel config s `CONFIG_QCOM_Q6V5_MSS` atd., (3) případně novější kernel src. Změna: v `flake.nix` přepnout `mobile-nixos` input na `github:mwlaboratories/mobile-nixos/sdm845-bleeding-edge`. Pak `kernel-sdm845-next.nix` upravit — `configfile` bude z jejich forku místo z upstream.
7. **Aktualizace `.claude/doc/flash.md`** – aktuálně dokumentuje starý U-Boot přístup, potřebuje přepsat pro Android boot.img.

---

## Kernel

Zdroj: `https://codeberg.org/sdm845/linux`  
Větve: `sdm845-next` (vývoj), `sdm845-linus` (testování)

Do flake.nix přidat jako input (bez flake, je to jen kernel repo):
```nix
sdm845-linux = {
  url = "git+https://codeberg.org/sdm845/linux?ref=sdm845-next";
  flake = false;
};
```

Pinnovat přes `flake.lock` (`nix flake update sdm845-linux` jen záměrně).  
Defconfig pro enchilada: `qcom_defconfig` (ověřit).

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
nixos-rebuild boot --flake .#phoneputer

# Testování bez trvalé změny:
nixos-rebuild test --flake .#phoneputer

# Rollback na předchozí generaci:
nixos-rebuild switch --rollback

# Výpis generací:
nix-env --list-generations --profile /nix/var/nix/profiles/system
```

BengalOS inspirace: A/B atomic update s fallbackem po 3 neúspěšných bootech – NixOS to dělá přes grub generace, efekt stejný.

---

## Phosh

Mobile-nixos má phosh support. Přepnout z:
```nix
services.xserver.enable = true;
services.desktopManager.gnome.enable = true;
services.displayManager.gdm.enable = true;
```
na phosh modul z mobile-nixos (ověřit aktuální API).

---

## Klonované repozitáře (bez historie)

Udržovat v `.claude/repos/` (shallow clones pro referenci):

| `.claude/repos/` složka | Odpovídá odkazu v kódu / CLAUDE.md |
|--------------------------|-------------------------------------|
| `bengalos-firmware` | flake input `bengalos-firmware` (salsa BengalOS pkgs) |
| `bengalos-recipes` | Zdroje tabulka: BengalOS recipes (referenční, není ve flake) |
| `linux-sdm845` | flake input `sdm845-linux` (codeberg sdm845/linux) |
| `mwlaboratories-phoneputer` | Zdroje tabulka: phoneputer 4G větev (referenční, není ve flake) |
| `tauchgang-u-boot` | Starý U-Boot fork (archiv, již nepoužíván) |
| `solderchef-u-boot` | flake input `u-boot` (aktivní, branch `drydock-2027.01`) |

**Pozor**: sdm845/linux je 3.1 GB i se shallow clone – neklonovat lokálně, jen browsovat online.

## mobile-nixos — přístupy bez forku

`mobile-nixos` je čistý flake input z `github:mwlaboratories/mobile-nixos/sdm845-bleeding-edge`.
Lokální úpravy jsou uloženy jako patche v `patches/` a aplikovány přes `applyPatches` ve `flake.nix`.

```
patches/mobile-nixos-0001-enchilada-e2fsck-gpt-fix.patch   ← e2fsck backup superblock fix pro GPT disk
```

Pro přidání nové úpravy:
1. Udělat diff: `git diff > patches/mobile-nixos-XXXX-popis.patch`
2. Přidat patch do seznamu v `flake.nix` (`mobile-nixos-patched.patches`)
3. `mobile-nixos/` lokální klon **není potřeba** — lze smazat po `make init-results`

## Výsledky buildu — results/

Všechny Makefile výstupy jdou do `results/` (gitignorováno):

```
results/result-mobile/       ← nix build android-fastboot-images
results/result-system-phosh/ ← nix build system.toplevel
results/nixos-system.img     ← symlink → result-mobile/system.img
results/nixos-boot.img       ← symlink → result-mobile/boot.img
results/nixos-system-extlinux.img ← system.img + injected extlinux.conf
results/nixos-system-p1.img, -p2.img ← split pro EDL flash
results/vbmeta_disabled.img  ← symlink → external/decrypted-ops/
results/uboot.img             ← symlink → external/binaries/u-boot...
results/oxygenos/            ← OxygenOS zip + decrypted-ops
```

Při prvním použití nového Makefile: `make init-results` přesune existující soubory.

---

## Zdroje

| Zdroj | URL | K čemu |
|-------|-----|--------|
| mobile-nixos | https://github.com/mobile-nixos/mobile-nixos | NixOS Mobile základ |
| solderchef U-Boot | https://gitlab.com/solderchef/u-boot/-/tree/drydock-2027.01 | aktivní U-Boot fork — phonemenu, ESP, extlinux, FIT boot |
| mobile-nixos fork (4G) | https://github.com/mwlaboratories/mobile-nixos/tree/sdm845-bleeding-edge | kernel 6.19+, 4G, front kamera |
| mobile-nixos-next | https://github.com/phodina/mobile-nixos-next | rewrite mobile-nixos, enchilada podporována, sdm845-mainline family, ext4 default (BTRFS bez subvol @) |
| sdm845/linux kernel | https://codeberg.org/sdm845/linux | vlastní kernel |
| BengalOS recipes | https://salsa.debian.org/BengalOS-team/bengalos-recipes | Phosh/Debian inspirace |
| Video tutoriál | https://youtu.be/yxfDNqZ9WTM | původní postup flashování |
| phoneputer 4G větev | https://github.com/mwlaboratories/phoneputer/tree/4g-testing | 4G tutoriál |
| NixOS Mobile docs | https://mobile.nixos.org/ | dokumentace |
| RoE Wiki EDL restore | https://wiki.realmofespionage.xyz/android:oneplus_6_enchilada | EDL obnova do OxygenOS |
| bkerler/edl | https://github.com/bkerler/edl | EDL flash nástroj |
| bkerler/oppo_decrypt | https://github.com/bkerler/oppo_decrypt | dešifrování OPS balíků |
| OxygenOS 10.3.8 (A6003) | https://onepluscommunityserver.com/list/Unbrick_Tools/OnePlus_6/Q/OnePlus_6_OxygenOS_10.3.8.zip | firmware pro EDL obnovu, md5: cac18fdf6e8bc87a17a911ec95d67078 |
| XDA unbrick tools | https://xdaforums.com/t/op6-collection-of-unbrick-tools.3796237/ | starší OOS pro NVBackupUI fix |

---

## Tutoriál

Tutoriál je v `.claude/doc/flash.md` – popisuje jen aktuální fungující stav (EDL → U-Boot → SSH).  
**Nepřidávat** sekce pro věci, které ještě nefungují.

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

Celý postup je v `.claude/doc/flash.md`. Zde jen klíčové detaily.

**Architektura partitionů:**
- `boot_a` (LUN 4, sector 51334): **U-Boot** (668 KB) – ne NixOS kernel!
- `dtbo_a` (LUN 4, sector 330182): musí být prázdné (nuly) pro mainline kernel
- `vbmeta_a` (LUN 4, sector 330166): AVB metadata – flashujeme s verification disabled
- `userdata` (LUN 0, sector 1601344): NixOS rootfs (system.img, label `NIXOS_SYSTEM`) – ~50 GB

**Session 1 – system partition (userdata):**
```bash
make flash-system   # Terminál 1
adb reboot edl      # Terminál 2 – hned po spuštění qdl
```
Trvá ~5 min. `inject_extlinux.py` předem vloží `/boot/extlinux/extlinux.conf` do image
(bootstrap: U-Boot potřebuje conf při prvním bootu, před aktivací NixOS).

**Session 2 – U-Boot do boot_a:**
```bash
make flash-uboot    # Terminál 1
adb reboot edl      # Terminál 2
```
Trvá ~15 sec. Flashuje U-Boot + vbmeta_disabled + dtbo_empty.

**Po prvním bootu – SSH nebo fastboot:**
```bash
ssh root@<ip>       # heslo: nixtheplanet
fastboot devices    # fastboot funguje přes U-Boot
```

**Všechny budoucí aktualizace – bez EDL:**
```bash
nixos-rebuild boot --flake .#phoneputer   # na laptopu/telefonu
# pak: reboot
```

**Re-flash po novém buildu** (Nix mtime=1970 neumí Make detekovat změny):
```bash
rm nixos-system-extlinux.img nixos-system-p*.img rawprogram_system_split.xml
make flash-system
```

**Obnova OxygenOS bootloaderu:**
```bash
make edl-restore    # Terminál 1
adb reboot edl      # Terminál 2
```

## U-Boot — klíčové detaily

Buildí se z **solderchef U-Boot** (`gitlab.com/solderchef/u-boot`, branch `drydock-2027.01`) přes `make build-uboot` → `make flash-uboot`.
Výstup: `results/u-boot-enchilada.img` (Android boot.img obalující U-Boot binary).

Referenční klon: `.claude/repos/solderchef-u-boot/`

**Jak funguje:** ABL loaduje U-Boot z `boot_a` jako Android boot.img (stejný formát jako kernel).
U-Boot startuje s `CONFIG_SKIP_LOWLEVEL_INIT=y` — DRAM je již inicializován ABL.
Boot sekvence: `preboot` spustí `scsi scan` + `setup_blkmap` (namapuje userdata jako blkmap 0), pak `bootcmd` zkusí `bootefi bootmgr` → `fit_boot` → `extlinux_boot` → `phonemenu`.
`extlinux_boot` je přepsán v `uboot-enchilada.nix` (sed) na `sysboot blkmap 0 ext2 ... /boot/extlinux/extlinux.conf`.

**Build:** `uboot-enchilada.nix` — aplikuje config fragmenty (`qcom-phone.config`, `debug-sdm845.config`), přidává `CONFIG_CONSOLE_MUX=y`, nastaví `CONFIG_DEFAULT_DEVICE_TREE="qcom/sdm845-oneplus-enchilada"` (DTS je v `dts/upstream/src/arm64/qcom/`), přidá minimální `sdm845-oneplus-enchilada-u-boot.dtsi`, přepíše `extlinux_boot` v `qcom-phone.env`.

**Proč U-Boot místo přímého kernelu v boot_a:**
- Po jednom EDL flashnutí U-Boot → všechny budoucí aktualizace jen přes SSH
- ABL při Android boot.img path (kernel přímo v boot_a) **zapisuje GPT header do LBA 1 userdata** → poškozuje ext4 GDT blok 1. S U-Boot v boot_a ABL userdata vůbec nesahá.
- Fastboot přes USB funguje

**Nutné v configuration.nix** (mobile-nixos to defaultně zakazuje):
```nix
boot.loader.generic-extlinux-compatible.enable = lib.mkForce true;
```

**inject_extlinux.py** – bootstrap script (spouštěn z Makefile):
- Najde kernel (`Image.gz`) a initrd v Nix store uvnitř system.img přes `debugfs`
- Přečte cmdline z `mobile-nixos/result/boot.img` Android headeru (offset 64, 512 bytů)
- Zapíše `/boot/extlinux/extlinux.conf` přes `debugfs -w`

---

## Upozornění / known issues

- **qdl v2.6 uint32 overflow**: soubory > 4 GB se flashují špatně – zapíše se jen `file_size mod 2^32` bytů. system.img musí být < 4 GB. Proto je configuration.nix minimální (bez DE). GNOME build byl 4.25 GB → zapsal se jen 269 MB.
- **qdl v2.6 display bug**: soubory 2–4 GB zobrazují záporný byte count (`printf("%d", size_t)` — signed int32 overflow při 3.2 GB = -1097678848). Write je 64-bit clean, data jsou správně zapsaná. Ignorovat, pokud qdl hlásí `flashed ... successfully`.
- **fastboot nefunguje** (dlouhodobá limitace): `fastboot devices` nikdy nenajde zařízení. EDL (qdl) je jediná fungující cesta pro flash. Pro EDL trigger bez ADB: hardwarový combo Vol Down + Vol Up + Power (viz níže).



- `local.nix` je smazaný (`D local.nix` v git status) – byl potřeba jen pro cross-build, v nové větvi se buildí nativně na telefonu
- `PermitRootLogin = "yes"` a plaintext heslo `nixtheplanet` – změnit až po prvním setup
- PipeWire zakázán kvůli tichému zvuku, pulseaudio aktivní – zdokumentovat proč
