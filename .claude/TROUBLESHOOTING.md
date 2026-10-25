# Troubleshooting – phoneputer (OnePlus 6 / enchilada)

Tento soubor dokumentuje problémy a jejich řešení z reálného ladění.
Přidávat pouze věci, které skutečně fungovaly.

---

## Telefon se zasekne na boot logu (OnePlus logo), žádný NixOS

**Příčiny a řešení (v pořadí co zkusit):**

### 1. DTBO není smazané
OxygenOS DT overlays jsou nekompatibilní s mainline kernelem → kernel panikuje
před inicializací displeje.

`make flash` to řeší automaticky (zapíše `dtbo_empty.img` = 8 MB nul na dtbo_a).

### 2. AVB není disabled
ABL porovná hash boot_a s vbmeta_a → mismatch → loop nebo odmítnutí bootovat.

`make flash` to řeší automaticky (`vbmeta_disabled.img` s flags=3).

### 3. Bootloader nebyl odemčen (pokud fastboot funguje)
Bez `fastboot oem unlock` ABL odmítá nepodepsané image na locked bootloaderu.
My EDL bypasujeme write, ale ABL stále verifikuje při bootu → viz bod 2.

---

## ADB nefunguje (`adb devices` prázdné)

**Příčina:** stage-1 nevystavuje USB gadget — `features: []` v boot configu.

**Řešení:** přidat do `configuration.nix`:
```nix
mobile.adbd.enable = true;
mobile.boot.stage-1.shell.shellOnFail = true;
```
Pak `make build && make flash`.

---

## `adb reboot edl` selže s `reboot failed: -1`

**Příčina:** Jsme v stage-1 debug shellu, ne v plném Android/NixOS systému.
`adb reboot edl` potřebuje Android HAL/init.

**Řešení (v pořadí):**

1. Přes sysrq z ADB shellu, pak hardware combo:
```bash
adb shell 'echo 1 > /proc/sys/kernel/sysrq && echo b > /proc/sysrq-trigger'
# ihned drž Vol Up + Vol Down + USB
```

2. Hardware: telefon vypni (drž power 10s), pak drž **Vol Up + Vol Down** a zapoj USB.
   Ověř: `sudo dmesg | grep 9008`

3. Pokud máš ADB shell přístup a jen potřebuješ reflashnout rootfs bez EDL:
```bash
adb push nixos-system.img /dev/sda17
```
(Přímý zápis na block device přes ADB sync protokol — funguje ze stage-1 shellu.)

---

## ext4 filesystem na userdata corrupted (autoResize fail)

**Symptom v `/run/log/stage-1.log`:**
```
NIXOS_SYSTEM: Block bitmap for group 0 is not in group. (block 541673029)
NIXOS_SYSTEM: UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY.
Command failed... `e2fsck -fp /dev/disk/by-label/NIXOS_SYSTEM` (4)
```

**Příčina:** autoResize proběhl opakovaně při přerušených bootech a poškodil
superblock. Nebo byl filesystem zapsán nesprávně (nesprávný `num_partition_sectors`
v rawprogram XML — musí přesně odpovídat velikosti souboru).

**Řešení:** Reflashnout system.img. Pokud je ADB dostupné (stage-1 debug shell),
EDL není potřeba:
```bash
# Zjisti device (sda17 nebo podobné):
adb shell 'ls -la /dev/disk/by-label/NIXOS_SYSTEM'
# Zapiš přímo:
adb push nixos-system.img /dev/DEVICE
```

Po zápisu ověř:
```bash
adb shell 'e2fsck -n /dev/sda17 2>&1 | tail -3'
```

Pak rebootuj telefon z debug shellu:
```bash
adb shell 'echo b > /proc/sysrq-trigger'
```

**Prevence:** `num_partition_sectors` v `rawprogram_nixos.xml` musí být
`filesize / 4096`. Ověřit:
```bash
python3 -c "import os; s=os.path.getsize('nixos-system.img'); print(s//4096)"
```

---

## Jak číst stage-1 logy

```bash
adb shell cat /run/log/stage-1.log
# nebo live:
adb shell tail -f /run/log/stage-1.log
```

Requires `mobile.adbd.enable = true` in configuration.nix.
