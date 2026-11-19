# Debug Road — opakující se vzory a poznatky

Čti před každou debugovací relací. Piš sem vždy, když najdeš příčinu opakující se chyby.

---

## Vzory

### WiFi (ath10k WCN3990) nefunguje — "invalid MAC address; choosing random"
- Symptom: `nmcli device status` ukazuje `wlan0 disconnected` ale driver načten; nebo `wlan0` vůbec není
- Příčina: chybí firmware v `firmware_class.path`
  - `ath10k/WCN3990/hw1.0/firmware-5.bin` — z `linux-firmware` (NUTNÉ)
  - `ath10k/WCN3990/hw1.0/board-2.bin` — z firmware-oneplus-sdm845 (device-specific)
- Řešení: přidat do `hardware.firmware` v phosh.nix (viz enchilada-all-firmware derivace)
- "invalid MAC address; choosing random" = normální, WiFi funguje

### Modem/mobilní síť nefunguje — "failed to acquire pdc reset"
- Symptom: `dmesg | grep remoteproc` ukazuje "Direct firmware load for qcom/sdm845/OnePlus/enchilada/mba.mbn failed"
- Příčina 1: firmware není v `firmware_class.path`
- Příčina 2: firmware je na špatné cestě — `oneplus6/` místo `OnePlus/enchilada/`
  - Kernel DT pro enchilada specifikuje cestu `OnePlus/enchilada/`
  - firmware-oneplus-sdm845 bundle ukládá soubory do `oneplus6/`
  - Nutný remap: `cp -rn oneplus6/ OnePlus/enchilada/` v firmware derivaci
- Řešení: viz enchilada-all-firmware derivace v phosh.nix
- Zdroj firmware: `gitlab.com/sdm845-mainline/firmware-oneplus-sdm845` rev 3ec855b2



### Indikátor baterie nefunguje v Phosh
- Symptom: Phosh neukazuje baterii, `/sys/class/power_supply/` prázdné
- Skutečný důvod (diagnostika 2026-11): OnePlus 6 používá TI BQ27411 (I2C bus 10, addr 0x55), NE pmi8998_fg
  - DTB: `bq27441-battery@55 { compatible = "ti,bq27411"; status = "okay"; reg = <0x55>; }`
  - Chip vrátí `DeviceType 0x7411`, driver očekává `0x0421` → `unrecognized DeviceType 0x7411` → -ENODEV
  - Fix: kernel patch `patches/kernel-0001-bq27xxx-add-0x7411-device-type-for-oneplus6.patch`
    přidá `case 0x7411:` do `bq27xxx_battery_check_device_type()` jako alias pro BQ27411
  - Modul `bq27xxx_battery_i2c` auto-probuje přes DT (status=okay) — NENÍ potřeba v load-phone-modules
- Příčina 2 (sekundární): pmi8998_fg v DTB je disabled, fdtput v postInstall to opravuje po kernel rebuild
- Viz: kernel-sdm845-next.nix (patches + postInstall), phosh.nix (load-phone-modules)

### Nix store plný / zaplněný /dev/disk/by-label/NIXOS_SYSTEM
- Symptom: `df -h /` ukazuje 70-80% na telefonu
- Příčina: /nix/store akumuluje staré generace systému + build artefakty kernelu
- Řešení: `nix-collect-garbage -d` (smaže všechny staré generace), pak `nix store gc`
- Poznámka: 72G je normální pro phosh+kernel po pár deployech

### modules.dep chybí po kernel rebuild
- Symptom: `modprobe: FATAL: Module X not found in directory /run/modules/...`
- Příčina: mobile-nixos kernel builder nevygeneruje modules.dep v read-only Nix store
- Řešení: systemd service `generate-modules-dep` v phosh.nix to řeší přes depmod do tmpfs
- Viz: phosh.nix:72

### Phosh nestartuuje (TTY timeout)
- Symptom: phosh.service fails, logind session timeout
- Příčina: phosh modul defaultuje na TTY7, ale TTY1 je aktivní VT při bootu
- Řešení: `systemd.services.phosh.serviceConfig.TTYPath = lib.mkForce "/dev/tty1"` v phosh.nix
- Viz: phosh.nix:25

### SSH výpadek při nixos-rebuild switch
- Symptom: SSH se odpojí a není jasné, jestli se konfigurace nainstalovala
- Řešení: vždy používat `nixos-rebuild boot` (aplikuje při příštím restartu), ne `switch`
- Nebo: `make deploy` (ne `make deploy-switch`)

### Kamera (Snapshot) nefunguje — černá obrazovka / čeká
- Symptom: Snapshot se otevře ale zobrazí prázdnou obrazovku, nebo čeká
- Příčina: Snapshot používá `org.freedesktop.portal.Camera:OpenPipeWireRemote`
  — bez PipeWire daemon portal čeká donekonečna
- Řešení: `services.pipewire = { enable = true; alsa.enable = false; pulse.enable = false; }` v phosh.nix
  (PipeWire jen pro kameru, PulseAudio zůstane pro audio)
- Stav HW: libcamera 0.5.0 vidí 3 kamery (imx371 front, imx376+imx519 back), capture funguje
  - `cam --list` ukazuje kamery, raw capture funguje; sensor properties nejsou v databázi (WARN, nekritické)
- Viz: phosh.nix services.pipewire

### tuxdoctor se nespojí s ničím (blank UI)
- Symptom: tuxdoctor se otevře, ale nezobrazí žádná data, "Failed to start TuxDoctor daemon"
- Příčina: `find_daemon_executable()` hledá jen `/usr/libexec/tuxdoctor-daemon` (NIX_PREFIX není nastaveno při kompilaci)
  a `DeviceConfig::get_config_search_paths()` hledá JSON v `/etc/tuxdoctor/configs/` — ta složka neexistovala
- Řešení (phosh.nix):
  1. `tuxdoctor-launcher`: shell skript který spustí daemon před UI (`${tuxdoctor-daemon}/bin/tuxdoctor-daemon &`)
  2. `environment.etc."tuxdoctor/configs".source = "${tuxdoctor}/shared/configs"` — JSON konfigurace zařízení
- Není to "Debian cesty" — sysfs, bluetoothctl, mmcli jsou standard Linux; problém byl jen Nix packaging
- `sdm845-oneplus-enchilada.json` existuje v repozitáři tuxdoctor (shared/configs/)

### tuxdoctor-gtk build selže — "not an executable file" nebo MSRV
- Symptom 1: `Cannot wrap .../tuxdoctor-gtk` because not executable → `buildFeatures = features` chybí v buildRustPackage
- Symptom 2: gtk4 crates (glib-sys 0.22.6+) require rustc 1.92 → bumped rust192 v phosh.nix
- Řešení: v `buildTD` mít `buildFeatures = features;` a `rust192 = pkgs.rust-bin.stable."1.92.0".default`
- Viz: phosh.nix buildTD funkce

### Phosh nespustí se — PAM session failed (Operation not permitted)
- Symptom: `phosh.service: Failed to set up PAM session: Operation not permitted`, restart loop
- Příčina: `PAMName=login` používá `login` PAM stack s `required pam_loginuid` (fail: audit_enabled=0)
  a `required pam_lastlog` (fail: /var/log/lastlog chybí na rootfs overlay)
- Řešení: přepnout na `PAMName=phosh` + `security.pam.services.phosh.startSession = true`
  (phosh PAM stack je minimální, bez loginuid/lastlog; startSession přidá pam_systemd pro logind)
- Viz: phosh.nix (systemd.services.phosh.serviceConfig.PAMName = lib.mkForce "phosh")

### USB gadget (ADB) — telefon neviditelný v lsusb — VYŘEŠENO (2026-11-19)

- Příčina 1: `CONFIG_USB_CONFIGFS_F_FS` nebyl v kernelu → `mkdir functions/ffs.adb` proběhlo ale kernel neregistroval ffs driver → `ln -sf functions/ffs.adb configs/c.1/adb` vracelo ENOENT
  - Fix: přidat `CONFIG_USB_CONFIGFS_F_FS=y` do kernel config patche (patch 0005)
- Příčina 2: špatné pořadí operací — v Linux 5.10+ musí být functionfs namountovaný a adbd musí otevřít endpointy **PŘED** tím než se funkce linkne do USB konfigurace
  - Staré pořadí: gadget+link → mount ffs → adbd → UDC
  - Správné pořadí: gadget (bez linku) → mount ffs → adbd (sleep 2) → ln do configs/c.1/ → UDC
- Příznak: `ln: failed to create symbolic link 'configs/c.1/adb': No such file or directory` v adbd_log
- Debug dump nutný pro diagnózu: `udc_bound=`, `gadget_ok=`, `adbd_log=` ukázaly přesné místo selhání

### ext4 group bitmap korupce po každém bootu — group0 bitmap block: 541673029 CORRUPTED — ROOT CAUSE (2026-11-20)
- Symptom: `make verify-system` → `group0 bitmap block: 541673029  CORRUPTED` po každém bootu
- Korupce NENÍ při flashi (verify-system těsně po flashi = OK), vzniká při každém bootu
- **Root cause (2026-11-20)**: ABL (Android Bootloader) zapisuje na fixní offset v userdata partition
  při každém bootu — konkrétně bytes 8192–8195 = group 0 block bitmap pointer v ext4 GDT
  → přepíše ho hodnotou 541673029 (0x20455F25)
- Proč pro malý FS tolerovatelné: kernel hlásí "not in group" ale mountuje dál (1 desc block)
- Proč pro velký FS fatální: po resize2fs (7 desc blocks) je GDT větší, ABL corrupts stejné místo,
  ale kombinace corrupted GDT + online resize na corrupted FS = unmountable na dalším bootu
- microhop (stage-1) NESPOUŠTÍ e2fsck proaktivně — jen při neúspěšném mountu, který nastane
- grow-root.service přidán do configuration.nix s dmesg check: pokud ABL corrupts → přeskočí resize
- Správné řešení: resize provést v stage-1 PŘED mountem (offline, clean FS) — viz autoResize v microhop
- Aktuálně: `boot.growPartition = false; fileSystems."/".autoResize = false;` + grow-root.service s dmesg check
- TODO: zjistit přesnou příčinu ABL zápisu (GPT struktura? Android verification?) a vyřešit resize v stage-1

### Adreno GPU / a630_zap.mbn nenalezen v initrd
- Symptom: display nefunguje, phoc padá
- Příčina: firmware_class.path ukazuje na Nix store, ale v initrd ještě není namountovaný
- Řešení: a630_zap.mbn je přímo v initrd přes `mobile.boot.stage-1.firmware` v phosh.nix

### Telefon neukazuje nic po flashnutí U-Boot — VYŘEŠENO (2026-11-14)

- Symptom: po `make flash-uboot` telefon nevykazuje žádnou aktivitu — žádné USB, žádné ADB
- Příčina: solderchef U-Boot (`drydock-2027.01`) volal `clk_set_rate(core_clk_unipro)` a
  `clk_enable_bulk` v `ufs_qcom_init()`. Na SDM845 ABL tyto věci již inicializuje před spuštěním
  U-Bootu — jejich opětovné nastavení zasekne UFS bus → `scsi scan` visí → `setup_blkmap` selže →
  `extlinux_boot` selže → phonemenu (bez fungujícího USB v U-Bootu = žádná aktivita)
- Řešení: `patches/fix-ufs-qcom-sdm845.py` v `uboot-enchilada.nix` odstraní clk_set_rate a early
  clk_enable_bulk, zachová jen `clk_get_bulk` (clocks se enableují přes setup_clocks PRE_CHANGE)
- Poznámka: "fastboot never works" je normální — U-Boot USB na SDM845 nefunguje, to není chyba

---

## Rychlé příkazy

```bash
# SSH na telefon přes USB
adb forward tcp:2222 tcp:22 && ssh -p 2222 -o StrictHostKeyChecking=no root@localhost

# Logy
ssh -p 2222 root@localhost "journalctl -xe --no-pager | tail -50"
ssh -p 2222 root@localhost "dmesg | tail -50"

# Místo na disku
ssh -p 2222 root@localhost "df -h / && du -sh /nix/store"

# Stav phosh
ssh -p 2222 root@localhost "systemctl status phosh"
ssh -p 2222 root@localhost "journalctl -u phosh -n 50 --no-pager"

# Uvolnit místo (smaže staré generace!)
ssh -p 2222 root@localhost "nix-collect-garbage -d"
```
