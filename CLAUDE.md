# phoneputer – CLAUDE.md

Pracovní poznámky pro Claude. Kód a komentáře vždy anglicky, tento soubor česky.

**Troubleshooting:** [.claude/TROUBLESHOOTING.md](.claude/TROUBLESHOOTING.md)

---

## Projekt

NixOS Mobile na **OnePlus 6 (enchilada, SDM845)**. Cíl: mutable NixOS s Phosh, vlastní kernel ze sdm845/linux, vše fixované na konkrétní verze, snadný rollback.

Aktuální stav větve `znova_a_lepe`: přechod z GNOME → Phosh, výměna kernelu.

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
3. **Phosh** jako mobilní DE místo GNOME.
4. **Kernel ze sdm845/linux** – snadno zaměnitelný přes flake input, pinnovaný na commit hash.
5. **Kompilace na mobilu** s ccache.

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
```bash
git clone --depth 1 https://github.com/mobile-nixos/mobile-nixos .claude/repos/mobile-nixos
git clone --depth 1 https://codeberg.org/sdm845/linux .claude/repos/sdm845-linux  # velký! zvážit
```

**Pozor**: sdm845/linux je 3.1 GB i se shallow clone – neklonovat lokálně, jen browsovat online.

---

## Zdroje

| Zdroj | URL | K čemu |
|-------|-----|--------|
| mobile-nixos | https://github.com/mobile-nixos/mobile-nixos | NixOS Mobile základ |
| mobile-nixos fork (4G) | https://github.com/mwlaboratories/mobile-nixos/tree/sdm845-bleeding-edge | kernel 6.19+, 4G, front kamera |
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

## Tutoriál (minimalistická aktuální verze)

Tutoriál v `readme.org` zachovat minimalistický – popisuje jen aktuální fungující stav.  
**Nepřidávat** sekce pro věci, které ještě nefungují. Rozdělit na fáze:
1. Flash (aktuální, fungující)
2. Phosh + kernel (až bude hotové)
3. 4G (odkaz na větev)

---

## EDL setup (nutný před každým flashováním)

**Loader**: `fhprg_op6t.bin` – `prog_firehose_ddr.elf` nefunguje (Validate image failed 1:2)  
**Nástroj**: `nix run nixpkgs#qdl` (vždy s `-d` pro debug) – ne bkerler/edl (problémy s libusb)  
**EDL trigger**: `adb reboot edl` spustit hned PO spuštění qdl (ne hardwarová tlačítka)

```bash
make udev    # udev pravidlo (nutné po každém rebootu laptopu)
make loader  # zkopíruje fhprg_op6t.bin z .venv (jednou)
```

---

## Flash NixOS přes EDL (hlavní postup)

Fastboot nefunguje (USB se v bootloader módu vůbec neenumeruje), ale EDL funguje.
Proto flashujeme NixOS přímo přes EDL/qdl bez fastbootu.

**Povinné kroky před flashováním NixOS (v readme.org předpokládal fastboot, my děláme přes EDL):**

1. **Smazat DTBO partitions** – mainline kernel je nekompatibilní s OxygenOS DT overlays.
   Pokud `dtbo_a`/`dtbo_b` obsahují OxygenOS data, kernel panikuje okamžitě po předání řízení z ABL,
   ještě před inicializací displeje → vidíme jen boot logo navždy.
   `make flash` to řeší automaticky (zapisuje `dtbo_empty.img` = 8 MB nul na LUN 4 sektor 330182).

2. **Disable Android Verified Boot** – ABL porovnává hash `boot_a` s `vbmeta_a`.
   Po výměně boot_a za NixOS hash nesedí → ABL odmítne bootovat nebo smyčkuje.
   `make flash` to řeší automaticky (zapisuje `vbmeta_disabled.img` s flags=3 na LUN 4 sektor 330166).

Oba soubory (`dtbo_empty.img`, `vbmeta_disabled.img`) generuje `make symlinks` automaticky.

**Architektura partitionů pro NixOS Mobile:**
- `boot_a` (LUN 4, sector 51334): kernel + initrd (boot.img) – 64 MB
- `dtbo_a` (LUN 4, sector 330182): musí být prázdné (nuly) pro mainline kernel
- `vbmeta_a` (LUN 4, sector 330166): AVB metadata – flashujeme s verification disabled
- `userdata` (LUN 0, sector 1601344): NixOS rootfs (system.img, label `NIXOS_SYSTEM`) – ~50 GB
  - system_a je příliš malý (2.79 GB) pro NixOS, userdata je velký
  - initrd hledá rootfs přes `/dev/disk/by-label/NIXOS_SYSTEM` → nezáleží na fyzické partici

**Soubory:**
- `rawprogram_nixos.xml` – flash descriptor (v gitu, projekt root)
- `nixos-boot.img` → symlink na `mobile-nixos/result/boot.img` (gitignorovaný)
- `nixos-system.img` → symlink na `mobile-nixos/result/system.img` (gitignorovaný)
- `vbmeta_disabled.img` → symlink na `external/.../vbmeta_disabled.img` (generovaný)
- `dtbo_empty.img` – 8 MB nul (generovaný)

**Build (pokud chybí `mobile-nixos/result/`):**
```bash
make build
```

**Flash postup (Terminál 1 PŘED Terminálem 2):**
```bash
# Terminál 1:
make flash

# Terminál 2 – hned po spuštění qdl (do 2 sekund):
adb reboot edl
```

Flashování trvá ~2-5 minut (boot.img 37 MB + system.img 4.3 GB přes USB).  
`readbackverify="false"` v XML → bez zpětné verifikace (rychlejší).

**Po dokončení:**
```bash
# Ověřit SSH (telefon se restartuje automaticky):
ssh root@<ip>  # heslo: nixtheplanet
# Nebo přes USB ADB:
adb shell
```

**Oprava ABL (pokud by někdy bylo potřeba obnovit OxygenOS bootloader):**
```bash
# Terminál 1:
make edl-restore
# Terminál 2: adb reboot edl
```

---

## U-Boot (budoucí zlepšení — až bude SSH funkční)

Soubor: `external/binaries/u-boot-oneplus-enchilada.img` (Android boot image, 668 KB)  
Zdroj: https://gitlab.postmarketos.org/tauchgang/u-boot/-/jobs/1616175  
Obsahuje: fastboot, extlinux distro boot, EFI/UEFI.

**Jak funguje:** U-Boot jde do `boot_a` místo NixOS kernelu. ABL ho loaduje normálně.
U-Boot pak scanuje UFS disky pro `/boot/extlinux/extlinux.conf` a bootuje z něj.

**Proč to chceme:** Po jednom EDL flashnutí U-Boot → veškeré budoucí aktualizace kernelu
jen přes SSH (`nixos-rebuild boot`), žádný EDL. Taky funkční fastboot přes USB.

**Potřebné změny v configuration.nix:**
```nix
boot.loader.generic-extlinux-compatible.enable = true;
# odebrat mobile system type android boot image (kernel bude v /boot na userdata)
```

**Flash U-Boot přes EDL** (přidat target do Makefile až bude potřeba):
- LUN 4, sector 51334 (stejný jako boot_a) — `physical_partition_number="4"`

---

## Upozornění / known issues

- **qdl v2.6 uint32 overflow**: soubory > 4 GB se flashují špatně – zapíše se jen `file_size mod 2^32` bytů. system.img musí být < 4 GB. Proto je configuration.nix minimální (bez DE). GNOME build byl 4.25 GB → zapsal se jen 269 MB.



- `local.nix` je smazaný (`D local.nix` v git status) – byl potřeba jen pro cross-build, v nové větvi se buildí nativně na telefonu
- `PermitRootLogin = "yes"` a plaintext heslo `nixtheplanet` – změnit až po prvním setup
- PipeWire zakázán kvůli tichému zvuku, pulseaudio aktivní – zdokumentovat proč
