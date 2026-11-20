## Shared flash targets, utilities.
## Requires: RESULTS (root Makefile), LOADER, VBMETA_OFF (oxygenos.mk)

RESULT_MOBILE       := $(RESULTS)/result-mobile
RESULT_SYSTEM       := $(RESULTS)/result-system
RESULT_SYSTEM_FULL  := $(RESULTS)/result-system-full

NIXOS_SYSTEM_IMG  := $(RESULTS)/nixos-system.img
NIXOS_BOOT_IMG    := $(RESULTS)/nixos-boot.img
NIXOS_SYSTEM_RAW  := $(RESULTS)/nixos-system-raw.img
NIXOS_SYSTEM_P1   := $(RESULTS)/nixos-system-p1.img
NIXOS_SYSTEM_P2   := $(RESULTS)/nixos-system-p2.img
RAWPROGRAM_SYSTEM := $(RESULTS)/rawprogram_system_split.xml
RAWPROGRAM_BOOT   := $(RESULTS)/rawprogram_boot.xml
DTBO_EMPTY        := $(RESULTS)/dtbo_empty.img

USERDATA_START := 1601344
SPLIT_AT       := 500000

USB_IFACE ?= $(shell ip -br link show up | awk '/^(usb|enp[^ ]*u)/{print $$1; exit}')

.PHONY: ssh usb-internet udev monitor symlinks init-results \
        flash-system flash-system-send flash-boot \
        ramdump read-boot-a read-vbmeta-a read-partitions read-gpt

$(RESULTS):
	mkdir -p $@

$(DTBO_EMPTY): | $(RESULTS)
	python3 -c "open('$@','wb').write(bytes(2048*4096))"

# Nix store files have mtime=1970 — use resolved store path as content identity.
# Recipe runs every time but only writes the file when the path actually changed,
# so downstream targets only rebuild when a new nix build produced a new output.
$(RESULTS)/.system-img-id: symlinks | $(RESULTS)
	@new=$$(readlink -f $(NIXOS_SYSTEM_IMG) 2>/dev/null); \
	old=$$(cat $@ 2>/dev/null); \
	[ "$$new" = "$$old" ] || echo "$$new" > $@

## Utilities ####################################################################

SSH_USER ?= nixos
ssh:
	adb forward tcp:2222 tcp:22
	ssh -p 2222 -o StrictHostKeyChecking=no $(SSH_USER)@localhost

usb-internet:
	@sudo -n true 2>/dev/null || { \
	  echo "ERROR: sudo required but not available for this user."; \
	  echo "  Run: sudo -v   to authenticate, then retry."; \
	  exit 1; }
	@[ -n "$(USB_IFACE)" ] || { \
	  echo "ERROR: USB ethernet interface not found."; \
	  echo "  Check available interfaces: ip -br link show"; \
	  echo "  Set manually:               make usb-internet USB_IFACE=<iface>"; \
	  exit 1; }
	sudo ip link set $(USB_IFACE) up
	sudo ip addr replace 10.66.0.1/24 dev $(USB_IFACE)
	sudo sysctl -w net.ipv4.ip_forward=1
	sudo iptables -t nat -C POSTROUTING -s 10.66.0.0/24 ! -d 10.66.0.0/24 -j MASQUERADE 2>/dev/null || \
	  sudo iptables -t nat -A POSTROUTING -s 10.66.0.0/24 ! -d 10.66.0.0/24 -j MASQUERADE
	@echo "Laptop ready ($(USB_IFACE) → 10.66.0.1). Configuring phone via adb..."
	@adb shell 'ip link set usb0 up && \
	  ip addr replace 10.66.0.2/24 dev usb0 && \
	  ip route replace default via 10.66.0.1 && \
	  echo nameserver 1.1.1.1 > /etc/resolv.conf' \
	  || { echo ""; \
	       echo "Phone-side setup failed. Check:"; \
	       echo "  adb devices             — je telefon viditelný?"; \
	       echo "  ip -br link show        — ověř jméno USB interface na laptopu (pak: make usb-internet USB_IFACE=<jméno>)"; \
	       exit 1; }
	@echo "Done. Phone 10.66.0.2 → laptop 10.66.0.1 ($(USB_IFACE)) → internet."

udev:
	sudo mkdir -p /run/udev/rules.d
	printf 'SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"\n' \
		| sudo tee /run/udev/rules.d/99-edl.rules
	sudo udevadm control --reload-rules
	sudo udevadm trigger --subsystem-match=usb

monitor:
	@echo "Waiting for ADB (phone must have mobile.adbd.enable = true)..."
	adb wait-for-device
	@echo ">>> Connected. Dumping dmesg:"
	adb shell dmesg

symlinks: $(RESULT_MOBILE)/boot.img $(RESULT_MOBILE)/system.img $(VBMETA_OFF) $(DTBO_EMPTY) | $(RESULTS)
	ln -sf $(CURDIR)/$(RESULT_MOBILE)/system.img $(NIXOS_SYSTEM_IMG)
	ln -sf $(CURDIR)/$(RESULT_MOBILE)/boot.img   $(NIXOS_BOOT_IMG)
	@[ "$(CURDIR)/$(VBMETA_OFF)" = "$(CURDIR)/$(RESULTS)/vbmeta_disabled.img" ] || \
		ln -sf $(CURDIR)/$(VBMETA_OFF) $(RESULTS)/vbmeta_disabled.img

init-results: | $(RESULTS)
	@echo "Migrating build outputs to results/..."
	@for f in nixos-system-raw.img nixos-system-p1.img nixos-system-p2.img \
	           rawprogram_system_split.xml rawprogram_boot.xml dtbo_empty.img; do \
	  [ -e "$$f" ] && mv "$$f" $(RESULTS)/ && echo "  moved $$f → $(RESULTS)/$$f" || true; \
	done
	@[ -L mobile-nixos/result ] && \
	  mv mobile-nixos/result $(RESULTS)/result-mobile && \
	  echo "  moved mobile-nixos/result → $(RESULTS)/result-mobile" || true
	@[ -L result ] && \
	  mv result $(RESULTS)/result-minimal && echo "  moved result → $(RESULTS)/result-minimal" || true
	@[ -L result-system-full ] && \
	  mv result-system-full $(RESULTS)/result-system-full && \
	  echo "  moved result-system-full → $(RESULTS)/result-system-full" || true
	@for z in external/OnePlus_6_OxygenOS_10.3.8.zip external/OnePlus6Oxygen_22.J.62.zip; do \
	  [ -f "$$z" ] && mkdir -p $(RESULTS)/oxygenos && \
	    mv "$$z" $(RESULTS)/oxygenos/ && echo "  moved $$z → $(RESULTS)/oxygenos/" || true; \
	done
	@for d in external/enchilada_22_J.50_210121 external/enchilada_22_J.62; do \
	  [ -d "$$d" ] && mkdir -p $(RESULTS)/oxygenos && \
	    mv "$$d" $(RESULTS)/oxygenos/ && echo "  moved $$d → $(RESULTS)/oxygenos/" || true; \
	done
	@rm -f nixos-system.img nixos-boot.img vbmeta_disabled.img uboot.img
	@echo "Done. Run 'make symlinks' to recreate symlinks in results/"

## Flash system (userdata) ######################################################

$(NIXOS_SYSTEM_RAW): $(RESULTS)/.system-img-id
	@if od -A x -t x1 -N 4 $(NIXOS_SYSTEM_IMG) | grep -q "3a ff 26 ed"; then \
	  echo "Sparse image detected, converting (~60s)..."; \
	  simg2img $(NIXOS_SYSTEM_IMG) $@; \
	else \
	  echo "Raw ext4 image detected, copying (~60s)..."; \
	  cp $(NIXOS_SYSTEM_IMG) $@; \
	fi
	chmod +w $@

$(RAWPROGRAM_SYSTEM): $(NIXOS_SYSTEM_RAW)
	python3 -c "\
import os; \
sz = os.path.getsize('$(NIXOS_SYSTEM_RAW)'); \
sectors = sz // 4096; \
p1 = $(SPLIT_AT); \
p2 = sectors - p1; \
ustart = $(USERDATA_START); \
p2s = ustart + p1; \
print(f'Generating XML for {sectors} sectors ({sz} bytes), p2={p2} sectors'); \
assert p2 > 0, f'system.img too small: {sz} bytes, need > {p1*4096}'; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <!-- system.img: {sectors} sectors, split at {p1} -->\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-system-p1.img\" label=\"userdata\" num_partition_sectors=\"{p1}\" partofsingleimage=\"false\" physical_partition_number=\"0\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x186f40000\" start_sector=\"{ustart}\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-system-p2.img\" label=\"userdata\" num_partition_sectors=\"{p2}\" partofsingleimage=\"false\" physical_partition_number=\"0\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"{hex(p2s*4096)}\" start_sector=\"{p2s}\" />\n</data>\n''')\
"

$(NIXOS_SYSTEM_P1) $(NIXOS_SYSTEM_P2): $(NIXOS_SYSTEM_RAW)
	@SECTORS=$$(( $$(stat -c%s $(NIXOS_SYSTEM_RAW)) / 4096 )); \
	echo "Splitting system-raw.img ($$SECTORS sectors)..."
	dd if=$(NIXOS_SYSTEM_RAW) of=$(NIXOS_SYSTEM_P1) bs=4096 skip=0           count=$(SPLIT_AT) status=progress
	dd if=$(NIXOS_SYSTEM_RAW) of=$(NIXOS_SYSTEM_P2) bs=4096 skip=$(SPLIT_AT)                   status=progress

flash-system: udev $(LOADER)
	@git diff --quiet HEAD || { echo "WARNING: uncommitted changes detected — Nix builds from git commits, not staged files."; \
	  echo "         Run 'git commit' before 'make build' or you will flash a stale image."; \
	  echo "         Press Ctrl+C to abort, or wait 5s to continue anyway..."; sleep 5; }
	@echo "NOTE: flash-system flashes userdata only. microhop (initrd) lives in boot.img."
	@echo "      If you changed flake.nix/microhop patches, also run: make flash-boot"
	$(MAKE) $(RAWPROGRAM_SYSTEM) $(NIXOS_SYSTEM_P1) $(NIXOS_SYSTEM_P2)
	@echo ">>> Flash userdata — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

## Flash system + read back GDT in ONE EDL session (before power reset) to isolate flash vs boot corruption
RAWPROGRAM_POSTFLASH_READ := $(RESULTS)/rawprogram_postflash_read.xml

$(RAWPROGRAM_POSTFLASH_READ): | $(RESULTS)
	printf '<?xml version="1.0" ?>\n<data>\n  <read SECTOR_SIZE_IN_BYTES="4096" num_partition_sectors="2" physical_partition_number="0" start_sector="$(USERDATA_START)" filename="lun0_postflash.bin"/>\n</data>\n' > $@

flash-verify-system: udev $(LOADER) $(RAWPROGRAM_POSTFLASH_READ)
	$(MAKE) $(RAWPROGRAM_SYSTEM) $(NIXOS_SYSTEM_P1) $(NIXOS_SYSTEM_P2)
	@echo ">>> Flash + GDT readback in one session — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml rawprogram_postflash_read.xml
	@echo ">>> GDT check (BEFORE first boot):"
	@python3 mk/scripts/verify_system_hdr.py $(RESULTS)/lun0_postflash.bin && \
	  echo "OK — corruption happens at BOOT (not flash)" || \
	  echo "CORRUPTED at flash time — qdl write bug"

## Read GDT blocks after failed boot to see exact ABL corruption ################
# Use after second boot kernel panic: hardware EDL (Vol Down + Vol Up + Power → screen dark)
# Reads: superblock (block 0), primary GDT block 2 (offset 8192), backup block 32770
read-abl-corruption: udev $(LOADER)
	@printf '<?xml version="1.0" ?>\n<data>\n  <read SECTOR_SIZE_IN_BYTES="4096" num_partition_sectors="3" physical_partition_number="0" start_sector="$(USERDATA_START)" filename="abl_read_primary_gdt.bin"/>\n  <read SECTOR_SIZE_IN_BYTES="4096" num_partition_sectors="3" physical_partition_number="0" start_sector="$(shell echo $$(( $(USERDATA_START) + 32769 )))" filename="abl_read_backup_gdt.bin"/>\n</data>\n' > $(RESULTS)/rawprogram_read_abl.xml
	@echo ">>> Read GDT blocks — in a second terminal run: adb reboot edl (or hardware EDL)"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_read_abl.xml
	@echo ""; echo "=== Primary GDT (blocks 0,1,2 — block 2 at offset 8192 is ABL target) ==="
	@python3 -c "d=open('$(RESULTS)/abl_read_primary_gdt.bin','rb').read(); [print(f'  block {b} offset {b*4096}: {d[b*4096:b*4096+4].hex()} = block {int.from_bytes(d[b*4096:b*4096+4],\"little\")}') for b in range(3)]"
	@echo ""; echo "=== Backup GDT (blocks 32769, 32770, 32771) ==="
	@python3 -c "d=open('$(RESULTS)/abl_read_backup_gdt.bin','rb').read(); [print(f'  block {32769+i}: {d[i*4096:i*4096+4].hex()} = block {int.from_bytes(d[i*4096:i*4096+4],\"little\")}') for i in range(3)]"

flash-system-send: udev $(LOADER)
	@test -f $(NIXOS_SYSTEM_P1) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(NIXOS_SYSTEM_P2) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(RAWPROGRAM_SYSTEM) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@echo ">>> Flash userdata (existing split) — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

## Flash boot.img to boot_a + boot_b (NixOS Android boot image, no U-Boot) ######

$(RAWPROGRAM_BOOT): $(NIXOS_BOOT_IMG) $(VBMETA_OFF) $(DTBO_EMPTY)
	python3 -c "\
import os; \
sz = os.path.getsize('$(NIXOS_BOOT_IMG)'); \
sectors = (sz + 4095) // 4096; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-boot.img\" label=\"boot_a\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xc886000\" start_sector=\"51334\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-boot.img\" label=\"boot_b\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x5fa06000\" start_sector=\"391782\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"vbmeta_disabled.img\" label=\"vbmeta_a\" num_partition_sectors=\"1\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509b6000\" start_sector=\"330166\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"vbmeta_disabled.img\" label=\"vbmeta_b\" num_partition_sectors=\"1\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xa3b56000\" start_sector=\"670614\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"dtbo_empty.img\" label=\"dtbo_a\" num_partition_sectors=\"2048\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509c6000\" start_sector=\"330182\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"dtbo_empty.img\" label=\"dtbo_b\" num_partition_sectors=\"2048\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xa3b66000\" start_sector=\"670630\" />\n</data>\n''')"

flash-boot: udev $(NIXOS_BOOT_IMG) $(LOADER)
	rm -f $(RAWPROGRAM_BOOT)
	$(MAKE) $(RAWPROGRAM_BOOT)
	@echo ">>> Flash NixOS boot.img to boot_a+boot_b — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_boot.xml

## EDL diagnostics ##############################################################

ramdump: udev
	@echo ">>> EDL RAM dump — phone must already be in EDL (9008) mode"
	@echo ">>> Trigger EDL: hold Vol Down + Vol Up + Power until screen goes black, then check lsusb | grep 9008"
	mkdir -p /tmp/ramdump
	nix run nixpkgs#qdl -- ramdump -o /tmp/ramdump/
	@echo ">>> Dump saved to /tmp/ramdump/ — search with:"
	@echo "    strings /tmp/ramdump/*.bin | grep -i 'panic\|abort\|error\|enchilada' | head -60"

read-boot-a: udev $(LOADER) | $(RESULTS)
	@echo ">>> Read back first 200 sectors of boot_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) \
	  read 4/51334+200 lun4_boot_a_readback.bin
	@echo ">>> ANDROID! magic check (should be 41 4e 44 52 4f 49 44 21):"
	@od -A x -t x1 -N 8 $(RESULTS)/lun4_boot_a_readback.bin
	@echo ">>> Header dump (first 64 bytes):"
	@od -A x -t x1 -N 64 $(RESULTS)/lun4_boot_a_readback.bin

read-vbmeta-a: udev $(LOADER) | $(RESULTS)
	@echo ">>> Read back vbmeta_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) \
	  read 4/330166+1 lun4_vbmeta_a_readback.bin
	@echo ">>> AVB0 magic + flags check:"
	@od -A x -t x1 -N 128 $(RESULTS)/lun4_vbmeta_a_readback.bin

## Verify first 2 blocks of flashed system (LUN0, sector USERDATA_START+1 = BGDT).
## Group 0 bitmap block must be 137; anything else = flash corruption.
verify-system: udev $(LOADER) | $(RESULTS)
	@echo ">>> Reading system BGDT block from device — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) \
	  read 0/$(USERDATA_START)+2 lun0_system_hdr.bin
	@python3 mk/scripts/verify_system_hdr.py $(RESULTS)/lun0_system_hdr.bin

read-partitions: read-boot-a read-vbmeta-a
	@echo ">>> All partition reads complete. Files:"
	@ls -lh $(RESULTS)/lun4_*.bin

read-gpt: udev $(LOADER) | $(RESULTS)
	@echo ">>> Read LUN4 GPT (first 6 sectors) — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) \
	  read 4/0+6 lun4_gpt.bin
	@echo ">>> Parsing partition table..."
	@python3 mk/scripts/parse_gpt.py $(RESULTS)/lun4_gpt.bin
