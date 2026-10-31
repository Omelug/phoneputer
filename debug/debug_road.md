# Debug Road — opakující se vzory a poznatky

Čti před každou debugovací relací. Piš sem vždy, když najdeš příčinu opakující se chyby.

---

## Vzory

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
