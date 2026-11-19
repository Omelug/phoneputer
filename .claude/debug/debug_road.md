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

### USB gadget (ADB/RNDIS) — telefon neviditelný v lsusb

- Symptom: `lsusb` na laptopu nevidí telefon vůbec, přestože `adbd=active` v debug dumpu
- Co bylo ověřeno: `udc=a600000.usb` existuje, `nm=active`, `adbd=active` — systém bootuje do stage-2
- Stav diagnózy (2026-11-19): `adbd=active` ≠ gadget vázán na UDC — `systemctl is-active` chytí service mezi restarty
- Přidán `udc_bound=$(cat /sys/kernel/config/usb_gadget/g1/UDC)` do boot-debug-dump pro ověření
- Přidán `adbd_log=$(journalctl -u adbd -n 3)` pro přímý log z service
- RNDIS odstraněn z gadget konfigurace — tváří se jako zdroj crash loop (s `set -eu`, `mkdir functions/rndis.usb0` selže když kernel nemá `USB_CONFIGFS_RNDIS`)
- Kernel patch `mobile-nixos-next-0005` přidává `CONFIG_USB_CONFIGFS_RNDIS=y` — nutný pro RNDIS, ale základní ADB nefungovalo i bez RNDIS
- Čeká na: nový flash s lepším debug dumpem → `strings lun0_system_hdr.bin` ukáže `udc_bound=` a `adbd_log=`
- Hypotéza: `echo $udc > UDC` buď selže nebo se gadget při každém restartu service nepřepíše správně

### ext4 group bitmap korupce po každém bootu — group0 bitmap block: 541673029 CORRUPTED
- Symptom: `make verify-system` → `group0 bitmap block: 541673029  CORRUPTED` po každém bootu
- Stav diagnózy (2026-11-19): flash-verify-system ukázal bitmap=145 OK těsně po flashi (korupce NENÍ při flashi)
- `boot.growPartition = false` a `fileSystems."/".autoResize = false` jsou nastaveny — žádné grow/resize services nenalezeny v image
- Příčina stále neznámá — korupce vzniká někde za bootu (stage-1 e2fsck? kernel journal replay po hard-reset do EDL?)
- verify_system_hdr.py opraven: `bb == 137` → `2 <= bb <= 1000` (bitmap se posouvá s velikostí fs)
  Nebo: `ext4_check_description: Block bitmap for group 0 not in group` v dmesg, failed to mount /sysroot
- Příčina: `systemd-growfs-root.service` (z `autoResize = true` v rootfs.nix) + `growpart.service`
  (z `boot.growPartition`) zkompromitovaly group bitmap block při prvním bootu
  rootfs.nix (mobile-nixos-next) nastavuje `autoResize = true` via `lib.mkDefault`
  → spustí resize2fs na / při každém prvním bootu → poruší ext4 GDT block 1
- Řešení (trvalé, do configuration.nix): 
  `boot.growPartition = false;`
  `fileSystems."/".autoResize = false;`
  (NE `lib.mkForce` na celý attrset — způsobí "fsType has no value" eval error)
- Lokální soubory (raw.img, p1.img) jsou správné (bitmap=137 OK); korupce vzniká za bootu
- Acutní oprava: `e2fsck -f -y /dev/sda17` (na živém fs — risky, ale fungovalo), pak reboot
- VAROVÁNÍ: e2fsck na živém fs může smazat symlinky v /tmp a způsobit CrashDump při dalším rebootu
- Po rebootu z CrashDump: force-reboot (15s power), pak normální boot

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
