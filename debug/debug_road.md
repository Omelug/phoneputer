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
- Příčina 1: `pmi8998_fg` modul nenačten → přidat do load-phone-modules.service
- Příčina 2: `fdtput` v kernel-sdm845-next.nix neopravil status — compiled DTB nemá padding
  - `fdtput` vrátí "Couldn't write blob" když DTB nemá volné místo
  - Fix: dtc roundtrip s `-p 4096` před fdtput (přidá padding), pak fdtput -ts
- Příčina 3: cesta v fdtput špatná — zkontrolovat přes `fdtdump dtb | grep fuel-gauge`
- Viz: kernel-sdm845-next.nix postInstall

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

### Kamera (megapixels) nefunguje — "Could not find any config file"
- Symptom: megapixels padá okamžitě, v terminálu: `oneplus,enchilada.ini not found`
- Příčina 1: megapixels v nixpkgs nemá device config pro enchilada — jen Pinephone, Pixel 3a, Xiaomi
- Příčina 2: IMX519/IMX376K senzory nejsou probeny sdm845-next kernelem (v dmesg jen `acb3000.camss: sync_state() pending`)
- Stav: nefunkční, čeká na driver support v mainline kernelu
- Až bude: vytvořit `oneplus,enchilada.ini` + přidat ho přes `environment.etc."megapixels/config/oneplus,enchilada.ini"`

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

### ext4 emergency_ro po growfs-root.service
- Symptom: `/nix/var/nix/db/big-lock`: Read-only file system; nix-daemon.socket failed
- Příčina: `systemd-growfs-root.service` a `growpart.service` zkompromitovaly group bitmap → ext4 remount ro
- Řešení (trvalé): `boot.growPartition = false` v phosh.nix
- Akutní oprava: `e2fsck -f -y /dev/sda17` (na živém fs — risky, ale fungovalo), pak reboot
- VAROVÁNÍ: e2fsck na živém fs může smazat symlinky v /tmp a způsobit CrashDump při dalším rebootu — zvážit zda to stojí za to
- Po rebootu z CrashDump: force-reboot (15s power), pak normální boot

### Adreno GPU / a630_zap.mbn nenalezen v initrd
- Symptom: display nefunguje, phoc padá
- Příčina: firmware_class.path ukazuje na Nix store, ale v initrd ještě není namountovaný
- Řešení: a630_zap.mbn je přímo v initrd přes `mobile.boot.stage-1.firmware` v phosh.nix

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
