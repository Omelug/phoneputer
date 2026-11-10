## Shared flash targets, utilities, kernel update.
## Requires: RESULTS, UBOOT_IMG (root Makefile), LOADER, VBMETA_OFF (oxygenos.mk)

RESULT_MOBILE       := $(RESULTS)/result-mobile
RESULT_SYSTEM       := $(RESULTS)/result-system
RESULT_SYSTEM_PHOSH := $(RESULTS)/result-system-phosh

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
        flash-system flash-system-send flash-boot flash-uboot build-uboot \
        update-kernel update-kernel-config \
        read-gpt fix-slot

$(RESULTS):
	mkdir -p $@

$(DTBO_EMPTY): | $(RESULTS)
	python3 -c "open('$@','wb').write(bytes(2048*4096))"

## Utilities ####################################################################

ssh:
	adb forward tcp:2222 tcp:22
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost

usb-internet:
	@[ -n "$(USB_IFACE)" ] || { \
	  echo "ERROR: USB ethernet interface not found."; \
	  echo "  Check available interfaces: ip -br link show"; \
	  echo "  Set manually:               make usb-internet USB_IFACE=<iface>"; \
	  exit 1; }
	ip link set $(USB_IFACE) up
	ip addr replace 10.66.0.1/24 dev $(USB_IFACE)
	sysctl -w net.ipv4.ip_forward=1
	iptables -t nat -C POSTROUTING -s 10.66.0.0/24 ! -d 10.66.0.0/24 -j MASQUERADE 2>/dev/null || \
	  iptables -t nat -A POSTROUTING -s 10.66.0.0/24 ! -d 10.66.0.0/24 -j MASQUERADE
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
	ln -sf $(CURDIR)/$(VBMETA_OFF)                $(RESULTS)/vbmeta_disabled.img
	ln -sf $(CURDIR)/$(UBOOT_IMG)                 $(RESULTS)/uboot.img
	cp rawprogram_uboot.xml $(RESULTS)/rawprogram_uboot.xml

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
	@[ -L result-system-phosh ] && \
	  mv result-system-phosh $(RESULTS)/result-system-phosh && \
	  echo "  moved result-system-phosh → $(RESULTS)/result-system-phosh" || true
	@[ -f external/OnePlus_6_OxygenOS_10.3.8.zip ] && \
	  mkdir -p $(RESULTS)/oxygenos && \
	  mv external/OnePlus_6_OxygenOS_10.3.8.zip $(RESULTS)/oxygenos/ && \
	  echo "  moved OxygenOS zip → $(RESULTS)/oxygenos/" || true
	@[ -d external/enchilada_22_J.50_210121 ] && \
	  mkdir -p $(RESULTS)/oxygenos && \
	  mv external/enchilada_22_J.50_210121 $(RESULTS)/oxygenos/ && \
	  echo "  moved enchilada_22_J.50_210121 → $(RESULTS)/oxygenos/" || true
	@rm -f nixos-system.img nixos-boot.img vbmeta_disabled.img uboot.img
	@echo "Done. Run 'make symlinks' to recreate symlinks in results/"

## Flash system (userdata) ######################################################

$(NIXOS_SYSTEM_RAW): symlinks
	@echo "Converting Android sparse image to raw ext4 (~60s, needs ~1 GB extra space)..."
	simg2img $(NIXOS_SYSTEM_IMG) $@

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

flash-system: $(LOADER)
	rm -f $(NIXOS_SYSTEM_RAW) $(NIXOS_SYSTEM_P1) $(NIXOS_SYSTEM_P2) $(RAWPROGRAM_SYSTEM)
	$(MAKE) $(RAWPROGRAM_SYSTEM) $(NIXOS_SYSTEM_P1) $(NIXOS_SYSTEM_P2)
	@echo ">>> Flash userdata — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

flash-system-send: $(LOADER)
	@test -f $(NIXOS_SYSTEM_P1) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(NIXOS_SYSTEM_P2) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(RAWPROGRAM_SYSTEM) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@echo ">>> Flash userdata (existing split) — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

## Flash boot.img to boot_a #####################################################

$(RAWPROGRAM_BOOT): $(NIXOS_BOOT_IMG) $(VBMETA_OFF) $(DTBO_EMPTY)
	python3 -c "\
import os; \
sz = os.path.getsize('$(NIXOS_BOOT_IMG)'); \
sectors = (sz + 4095) // 4096; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-boot.img\" label=\"boot_a\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xc886000\" start_sector=\"51334\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"vbmeta_disabled.img\" label=\"vbmeta_a\" num_partition_sectors=\"1\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509b6000\" start_sector=\"330166\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"dtbo_empty.img\" label=\"dtbo_a\" num_partition_sectors=\"2048\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509c6000\" start_sector=\"330182\" />\n</data>\n''')"

flash-boot: udev $(NIXOS_BOOT_IMG) $(LOADER)
	rm -f $(RAWPROGRAM_BOOT)
	$(MAKE) $(RAWPROGRAM_BOOT)
	@echo ">>> Flash NixOS boot.img to boot_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_boot.xml

## Build U-Boot from source #####################################################

UBOOT_BIN := $(RESULTS)/u-boot-enchilada.img

build-uboot: $(UBOOT_BIN)

rebuild-uboot:
	rm -f $(UBOOT_BIN)
	$(MAKE) build-uboot

$(UBOOT_BIN): | $(RESULTS)
	nix build --impure '.#uboot-enchilada' --out-link $(RESULTS)/result-uboot
	cp -L $(RESULTS)/result-uboot/u-boot-enchilada.img $@

## Flash U-Boot #################################################################

$(RESULTS)/rawprogram_uboot.xml: $(UBOOT_BIN) $(VBMETA_OFF) $(DTBO_EMPTY)
	python3 -c "\
import os; \
sz = os.path.getsize('$(UBOOT_BIN)'); \
sectors = (sz + 4095) // 4096; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"u-boot-enchilada.img\" label=\"boot_a\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xc886000\" start_sector=\"51334\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"vbmeta_disabled.img\" label=\"vbmeta_a\" num_partition_sectors=\"1\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509b6000\" start_sector=\"330166\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"dtbo_empty.img\" label=\"dtbo_a\" num_partition_sectors=\"2048\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509c6000\" start_sector=\"330182\" />\n</data>\n''');"

flash-uboot: udev $(LOADER) $(RESULTS)/rawprogram_uboot.xml
	@echo ">>> Flash U-Boot (built from source) to boot_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_uboot.xml

ramdump: udev
	@echo ">>> EDL RAM dump — phone must already be in EDL (9008) mode"
	@echo ">>> Trigger EDL: hold Vol Down + Vol Up + Power until screen goes black, then check lsusb | grep 9008"
	mkdir -p /tmp/ramdump
	nix run nixpkgs#qdl -- ramdump -o /tmp/ramdump/
	@echo ">>> Dump saved to /tmp/ramdump/ — search with:"
	@echo "    strings /tmp/ramdump/*.bin | grep -i 'u-boot\|panic\|abort\|error\|enchilada' | head -60"

## Boot slot repair (A/B bootctrl reset) ########################################

$(RESULTS)/rawprogram_read_gpt4.xml: | $(RESULTS)
	python3 -c "\
open('$@','w').write('<?xml version=\"1.0\" ?>\n<data>\n' + \
  '  <!-- Read LUN4 sectors 0-39: GPT header + partition entries -->\n' + \
  '  <read physical_partition_number=\"4\" start_sector=\"0\" num_partition_sectors=\"40\" filename=\"lun4_gpt.bin\" />\n' + \
  '</data>\n')"

read-gpt: udev $(LOADER) $(RESULTS)/rawprogram_read_gpt4.xml
	@echo ">>> Reading LUN4 GPT — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_read_gpt4.xml
	@echo ">>> GPT dump saved to $(RESULTS)/lun4_gpt.bin"
	@echo ">>> Now run: python3 fix_bootslot.py"

fix-slot: udev $(LOADER)
	@test -f $(RESULTS)/misc_bootctrl.bin || (echo "ERROR: run 'python3 fix_bootslot.py' first"; exit 1)
	@test -f $(RESULTS)/rawprogram_fix_slot.xml || (echo "ERROR: run 'python3 fix_bootslot.py' first"; exit 1)
	@echo ">>> Fix A/B boot slot (reset slot A tries) — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_fix_slot.xml
	@echo ">>> Slot A reset: priority=15 tries=7. Next: make flash-uboot, then power on."

## Kernel update ################################################################

update-kernel:
	nix flake update sdm845-linux
	$(MAKE) update-kernel-config
	@printf '\033[33msdm845-linux updated. Next: make build-phosh-boot → make flash-boot → reboot\033[0m\n'
	@printf '\033[31mKernel update ALWAYS requires make flash-boot (EDL) — nixos-rebuild alone cannot update boot_a.\033[0m\n'

update-kernel-config:
	@KSRC=$$(nix eval --raw --impure --expr \
	  '(builtins.getFlake "path:$(CURDIR)").inputs.sdm845-linux.outPath' 2>/dev/null) && \
	if [ -z "$$KSRC" ]; then echo "ERROR: cannot resolve sdm845-linux path"; exit 1; fi && \
	echo "Kernel source: $$KSRC" && \
	TMPDIR=$$(mktemp -d) && \
	cp kernel/sdm845-bengalos.config $$TMPDIR/.config && \
	nix-shell -p gnumake gcc bison flex bc python3 perl --run \
	  "make -C $$KSRC ARCH=arm64 O=$$TMPDIR olddefconfig" && \
	cp $$TMPDIR/.config kernel/sdm845-bengalos.config && \
	rm -rf $$TMPDIR && \
	echo "Kernel config updated (olddefconfig applied)."
