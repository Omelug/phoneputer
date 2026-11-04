# Troubleshooting – phoneputer (OnePlus 6 / enchilada)

Tento soubor dokumentuje problémy a jejich řešení z reálného ladění.
Přidávat pouze věci, které skutečně fungovaly.

---

## U-Boot (tauchgang v2026.07) nefunguje na enchilada — zdokumentované selhání

Testováno: binary `boot-oneplus-enchilada.img` z alt-mobile CI (SHA256: `0764b6ba...`).

**Selhání 1 — ext4 "invalid extend blk":**
U-Boot načte z boot_a, zkusí číst `/boot/extlinux/extlinux.conf` z userdata (LUN 0 ext4).
Selže s `invalid extend blk` → padne do fastboot módu.
Příčina: buď zbytková ext4 korupce nebo nepodporovaná ext4 feature (64bit/metadata_csum_seed).

**Selhání 2 — fastboot boot odmítne boot.img:**
`fastboot boot nixos-boot.img` selže s `header_version must be >= 2 to get dtb`.
Příčina: mobile-nixos buildí Android boot.img header v0, U-Boot vyžaduje v2 (s DTB sekcí).

**Selhání 3 — chybí FDT podpora:**
`FDT and ATAGS support not compiled in` — U-Boot binary nemá `CONFIG_OF_LIBFDT`,
nemůže předat device tree kernelu. Bez toho nelze nabootovat žádný moderní ARM Linux.

**Selhání 4 — fastboot flash nefunguje:**
`fastboot flash boot_a` → `invalid partition or device`
`fastboot flash boot` → `bad device specification mmc boot`
U-Boot fastboot hledá MMC místo UFS, partice nezná.

**Závěr:** Tento U-Boot binary je nepoužitelný pro enchilada s NixOS.
Trvalé řešení: btrfs rootfs (superblock na 64KB, mimo LBA 1 kam ABL píše).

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

**Příčina (kořenová):** ABL při každém bootu přes Android boot.img (kernel přímo v boot_a)
**zapisuje celý GPT** (MBR + GPT header + partition entries) do LBA 0–33 userdata.
To poškodí:
- **blok 0, byte 1024**: ext4 primary superblock (GPT entries začínají na LBA 2 = byte 1024)
- **bloky 1–3+**: Group Descriptor Table (GPT entries pokračují přes tyto bloky)

Poškození nastane na **každém bootu** — nelze trvale opravit, jen při každém bootu opravovat.

**Symptom v `/run/log/stage-1.log`:**
```
NIXOS_SYSTEM: Block bitmap for group 0 is not in group. (block 541673029)
NIXOS_SYSTEM: UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY.
Command failed... `e2fsck -fp /dev/disk/by-label/NIXOS_SYSTEM` (4)
```

**Správné řešení: `e2fsck -b 32768 -fp`**

Záložní superblock je na bloku 32768 (a záložní GDT na 32769+). `e2fsck -b 32768 -fp`
přečte zálohu a automaticky opraví primární superblock + GDT.

Toto je implementováno v `tasks/fix_auto_resize.rb` — spouští se automaticky při každém bootu.

**Proč NE `e2fsck -fy`:**
Trigger "trying backup blocks" uprostřed běhu smaže všechny inode/block alokace → ztráta dat.

**Proč NE `dd` pro obnovu superbloku:**
Primary superblock je na byte **1024** bloku 0. Backup superblock je na byte **0** bloku 32768.
`dd bs=4096` zkopíruje na špatný offset → "Bad magic number in super-block".

---

## Záložní GDT (blok 32769) je také poškozená

**Příčina:** Pokud `resize2fs` proběhlo na poškozené filesystem, může propagovat corrupt
primary GDT do záložních lokací. Blok 32769 pak obsahuje "EFI PART" místo ext4 GDT.

**Symptom:** `e2fsck -b 32768 -fp` selže i po opravě superbloku.

**Ruční oprava přes ADB (jednorázová):**
```bash
# Na laptopu — extrahuj backup GDT z čistého system.img (split soubor p1):
dd if=nixos-system-p1.img of=/tmp/gdt_backup.bin bs=4096 skip=32769 count=1

# Zkopíruj na telefon:
adb push /tmp/gdt_backup.bin /tmp/gdt_backup.bin

# Na telefonu — zapiš na správnou pozici:
adb shell 'dd if=/tmp/gdt_backup.bin of=/dev/sda17 bs=4096 seek=32769 conv=notrunc,fsync'

# Ověř a oprav resize inode (může být invalid po corrupt operacích):
adb shell 'e2fsck -y /dev/sda17'
```

Po tomto se `e2fsck -b 32768 -fp` při příštích bootech chovat správně.

---

## "Resize inode not valid" po opravě GDT

**Příčina:** Inode 7 (resize inode, používá resize2fs pro online resize) je nevalidní
po corrupt resize operacích.

**Řešení:**
```bash
adb shell 'e2fsck -y /dev/sda17'
```
`-y` automaticky odpoví yes na všechny opravy, včetně resize inode.

---

## stage-1.log je prázdný (0 bytů)

**Příčina:** Logging subsystem PID 1 (loader) selže velmi brzy, ještě před zápisem.

**Workaround — přímé diagnostické příkazy přes ADB:**
```bash
adb shell 'blkid'                    # zobrazí ext4 label a UUID
adb shell 'ps aux'                   # co běží
adb shell 'mount'                    # co je namountováno
adb shell 'cat /proc/cmdline'        # kernel cmdline
adb shell 'ls /dev/disk/by-label/'   # kde je NIXOS_SYSTEM
```

---

## SSH přes ADB (bez WiFi)

Pokud WiFi nefunguje, ale ADB je dostupné, SSH jde přes port forward:

```bash
# Na laptopu:
adb forward tcp:2222 tcp:22
ssh root@localhost -p 2222   # heslo: nixtheplanet
```

Vyžaduje `services.openssh.enable = true` v configuration.nix (je tam).

---

## qdl: `failed to read sahara request from device`

**Příčina:** qdl se připojil k zařízení (PID 0x9008) ale Sahara handshake selhal.

**Checklist před každým EDL flashem:**

1. **Baterie** — phone musí mít alespoň ~30% nabití. EDL při vybité baterii selže nebo se odpojí uprostřed flashe.
2. **Pořadí** — **nejdřív spusť qdl** (nechej čekat na `Waiting for EDL device`), pak teprve triggeruj EDL. Opačné pořadí = Sahara timeout.
3. **Power cycle** — pokud předchozí pokus selhal, phone je stále v EDL se zatuhlou Sahara session. Musíš ho plně vypnout (drž power 15s) a začít znovu.
4. **udev pravidlo** — nutné po každém rebootu laptopu: `make udev`

```bash
make udev                     # terminál 1 (jednou po rebootu laptopu)
make flash-system-send        # terminál 1 — spustí qdl a čeká na "Waiting for EDL device"
adb reboot edl                # terminál 2 — IHNED po zobrazení "Waiting for EDL device"
# nebo hardware combo (phone vypnutý): drž Vol Up + Vol Down + zapoj USB
```

---

## Build selže kvůli Pi builderu (no network)

Pi na 10.0.0.2 nemá přístup k cache.nixos.org → `nix build` selže.

**Řešení — build jen lokálně bez Pi:**
```bash
nix build --builders '' '.#nixosConfigurations.phoneputer.config.system.build.toplevel'
```

`--builders ''` vypne vzdálené buildery. Buildí se lokálně (aarch64 nativně na telefonu
nebo přes QEMU emulátor na laptopu).

Pro samotnou system closure (bez boot.img) je to rychlejší a nevyžaduje EDL reflash:
```bash
# Build closure:
nix build --builders '' '.#nixosConfigurations.phoneputer.config.system.build.toplevel' --out-link /tmp/nixos-system

# Deploy na běžící systém přes SSH:
nix copy --to ssh://root@localhost:2222 /tmp/nixos-system
ssh root@localhost -p 2222 'nix-env -p /nix/var/nix/profiles/system --set /tmp/nixos-system && /tmp/nixos-system/bin/switch-to-configuration switch'
```

---

## stage-1 FATAL: `resize2fs -f` selže po přechodu na btrfs

**Příčina:** `fix_auto_resize.rb` kontroluje `@type` z initrd — hodnota je kompilovaná do boot.img při buildu.
Pokud reflashuješ jen systém (`make flash-system`) ale ne boot (`make flash-boot`), initrd má stále `@type = "ext4"`,
spustí `e2fsck` + `resize2fs` na btrfs partition → selže → FATAL.

**Symptom v stage-1.log:**
```
e2fsck: Bad magic number in super-block while trying to open /dev/disk/by-label/NIXOS_SYSTEM
/dev/disk/by-label/NIXOS_SYSTEM contains a btrfs file system labelled 'NIXOS_SYSTEM'
Command failed... `resize2fs -f /dev/disk/by-label/NIXOS_SYSTEM` (1)
```

**Řešení:** Flashuj boot.img po každém přechodu ext4 → btrfs:
```bash
make flash-boot   # T1: spustí qdl
adb reboot edl    # T2: ihned po "Waiting for EDL device"
```

---

## sshd selže: `Missing privilege separation directory: /var/empty`

**Příčina:** Na čerstvém btrfs rootfs (první boot po EDL flashi) neexistuje `/var/empty`.
NixOS aktivace ji vytvoří až po prvním `switch-to-configuration`, ale SSH potřebuje adresář hned.

**Symptom:** `journalctl -u sshd` → `Missing privilege separation directory: /var/empty`

**Řešení (jednorázové přes ADB):**
```bash
adb shell 'mkdir -p /var/empty && chmod 0711 /var/empty && systemctl reset-failed sshd && systemctl start sshd'
```

---

## agenix: root heslo nefunguje po reflashi rootfs

**Příčina:** `root-password.age` je zašifrovaný na SSH host key telefonu. Nový rootfs = nové host klíče → agenix nemůže dešifrovat → heslo nenastaveno.

**Symptom:** SSH spojení se odmítá i se správným heslem.

**Rychlý fix (dočasný přístup):**
```bash
adb shell 'echo "root:nixtheplanet" | chpasswd'
```

**Trvalé řešení — aktualizovat agenix-rules.nix s novým host klíčem:**
```bash
# Zjisti nový host key:
adb shell 'cat /etc/ssh/ssh_host_ed25519_key.pub'

# Aktualizuj secrets/agenix-rules.nix → pole phone = "..."
# Pak re-encrypt:
cd /home/nixos/CLionProjects/phoneputer
nix run nixpkgs#agenix -- -r -i ~/.ssh/id_ed25519
# Pak make deploy-switch-phosh pro plný deploy
```

---

## Btrfs filesystem zabírá jen část oddílu (po EDL flashi)

**Příčina:** `system.img` je naflashován jako pevná velikost (~17 GB). Filesystem nezabírá
celý fyzický oddíl userdata.

**Symptom:**
```
/dev/disk/by-label/NIXOS_SYSTEM  17314816 ...  92% /
```

**Řešení** (vyžaduje internet — USB tethering nebo WiFi):
```bash
nix --extra-experimental-features 'nix-command flakes' run nixpkgs#btrfs-progs -- filesystem resize max /
df -h /
```

Po resize filesystem zabírá celý oddíl (~116 GB).

---

## SSH: `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED`

**Příčina:** Nový rootfs = nové SSH host klíče. known_hosts má starý záznam.

**Řešení:**
```bash
ssh-keygen -R '[localhost]:2222'
ssh root@localhost -p 2222
```

---

## Jak číst stage-1 logy

```bash
adb shell cat /run/log/stage-1.log
# nebo live:
adb shell tail -f /run/log/stage-1.log
```

Requires `mobile.adbd.enable = true` in configuration.nix.

Pokud je log prázdný → viz sekci "stage-1.log je prázdný" výše.
