## Build outputs go to results/ (gitignored, no recompile on repo clone).
## OxygenOS targets (EDL flash, decrypt, restore) are in Makefile.oxygenos.

RESULTS := results

## Phone WiFi IP — override with: make rebuild-phosh-wifi PHONE_IP=192.168.x.x
PHONE_IP ?=

## OxygenOS targets + LOADER/VBMETA_OFF/VENV vars ############################
-include Makefile.oxygenos

## Non-OxygenOS binaries ######################################################

UBOOT_IMG := external/binaries/u-boot-oneplus-enchilada.img

## Build result paths #########################################################

RESULT_MOBILE       := $(RESULTS)/result-mobile
RESULT_SYSTEM       := $(RESULTS)/result-system
RESULT_SYSTEM_PHOSH := $(RESULTS)/result-system-phosh

## Generated image paths ######################################################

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

## Phony targets ###############################################################

.PHONY: help build build-phosh symlinks flash-system flash-system-send flash-boot flash-uboot \
        deploy deploy-switch deploy-phosh deploy-switch-phosh rebuild-phosh-on-phone \
        rebuild-phosh-detach rebuild-phosh-log \
        rebuild-phosh-wifi update-kernel update-kernel-config init-results ssh usb-internet monitor udev

## Help #######################################################################

help:
	@echo "Setup (run once in order):"
	@echo "  make setup    - clone oppo_decrypt + edl at pinned commits, create venv"
	@echo "  make decrypt  - download OxygenOS zip, extract + decrypt OPS"
	@echo "  make loader   - copy fhprg_op6t.bin EDL loader"
	@echo ""
	@echo "Build + flash:"
	@echo "  make build          - build NixOS minimal (aarch64)"
	@echo "  make build-phosh    - build phoneputer-phosh (Phosh + sdm845-next kernel)"
	@echo "  make flash-system   - convert sparse→raw, split, flash userdata via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-uboot    - flash U-Boot to boot_a via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo ""
	@echo "Deploy (after first boot — no EDL needed):"
	@echo "  make deploy-switch-phosh   - phosh: build + push + activate immediately"
	@echo "  make deploy-phosh          - phosh: build + push + activate on next reboot"
	@echo "  make rebuild-phosh-on-phone - rsync + build natively on phone via ADB (interactive)"
	@echo "  make rebuild-phosh-detach   - rsync + build detached (safe to disconnect laptop)"
	@echo "  make rebuild-phosh-log      - follow detached build log via ADB"
	@echo "  make rebuild-phosh-wifi     - rsync + build natively on phone via WiFi (PHONE_IP=x.x.x.x)"
	@echo "  make deploy / deploy-switch - minimal config variants"
	@echo ""
	@echo "Utilities:"
	@echo "  make ssh              - ADB forward + SSH into phone"
	@echo "  make update-kernel    - update sdm845-linux flake pin + kernel config (olddefconfig)"
	@echo "  make udev             - EDL udev rule (needed after each laptop reboot)"
	@echo "  make init-results     - migrate existing build outputs to results/"
	@echo "  make edl-restore      - restore OxygenOS bootloader via EDL"
	@echo "  Free space: ssh phone 'nix-collect-garbage -d'"

## Convenience ################################################################

ssh:
	adb forward tcp:2222 tcp:22
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost

# Share laptop internet to phone over USB ECM (phone: 10.66.0.2, laptop: 10.66.0.1).
# Phone must have booted with usb-gadget-ecm service (adds ecm.usb0 to ADB gadget).
# USB_IFACE: auto-detected as first UP interface matching usb*/enp*u* pattern.
USB_IFACE ?= $(shell ip -br link show up | awk '/^(usb|enp[^ ]*u)/{print $$1; exit}')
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

## Results directory ##########################################################

$(RESULTS):
	mkdir -p $@

## Build NixOS images #########################################################

build: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

build-phosh: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer-phosh.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

$(RESULT_MOBILE)/boot.img $(RESULT_MOBILE)/system.img:
	$(MAKE) build

## Symlinks and generated files ###############################################

$(DTBO_EMPTY): | $(RESULTS)
	python3 -c "open('$@','wb').write(bytes(2048*4096))"

symlinks: $(RESULT_MOBILE)/boot.img $(RESULT_MOBILE)/system.img $(VBMETA_OFF) $(DTBO_EMPTY) | $(RESULTS)
	ln -sf $(CURDIR)/$(RESULT_MOBILE)/system.img $(NIXOS_SYSTEM_IMG)
	ln -sf $(CURDIR)/$(RESULT_MOBILE)/boot.img   $(NIXOS_BOOT_IMG)
	ln -sf $(CURDIR)/$(VBMETA_OFF)                $(RESULTS)/vbmeta_disabled.img
	ln -sf $(CURDIR)/$(UBOOT_IMG)                 $(RESULTS)/uboot.img
	cp rawprogram_uboot.xml $(RESULTS)/rawprogram_uboot.xml

## Convert Android sparse system image to raw ext4 for split+flash ############

$(NIXOS_SYSTEM_RAW): symlinks
	@echo "Converting Android sparse image to raw ext4 (~60s, needs ~1 GB extra space)..."
	simg2img $(NIXOS_SYSTEM_IMG) $@

## Flash system (userdata) ####################################################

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
	cd $(RESULTS) && sudo nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

flash-system-send: $(LOADER)
	@test -f $(NIXOS_SYSTEM_P1) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(NIXOS_SYSTEM_P2) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@test -f $(RAWPROGRAM_SYSTEM) || (echo "ERROR: run 'make flash-system' first"; exit 1)
	@echo ">>> Flash userdata (existing split) — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && sudo nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_system_split.xml

## Flash NixOS boot.img to boot_a #############################################

$(RAWPROGRAM_BOOT): $(NIXOS_BOOT_IMG) $(VBMETA_OFF) $(DTBO_EMPTY)
	python3 -c "\
import os; \
sz = os.path.getsize('$(NIXOS_BOOT_IMG)'); \
sectors = (sz + 4095) // 4096; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-boot.img\" label=\"boot_a\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xc886000\" start_sector=\"51334\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"vbmeta_disabled.img\" label=\"vbmeta_a\" num_partition_sectors=\"16\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509b6000\" start_sector=\"330166\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"dtbo_empty.img\" label=\"dtbo_a\" num_partition_sectors=\"2048\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x509c6000\" start_sector=\"330182\" />\n</data>\n''')"

flash-boot: $(RAWPROGRAM_BOOT) $(NIXOS_BOOT_IMG) $(LOADER)
	@echo ">>> Flash NixOS boot.img to boot_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && sudo nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_boot.xml

## Flash U-Boot to boot_a ######################################################

$(RESULTS)/uboot.img: | $(RESULTS)
	ln -sf $(CURDIR)/$(UBOOT_IMG) $@

$(RESULTS)/rawprogram_uboot.xml: rawprogram_uboot.xml | $(RESULTS)
	cp rawprogram_uboot.xml $@

flash-uboot: $(VBMETA_OFF) $(DTBO_EMPTY) $(LOADER) $(RESULTS)/uboot.img $(RESULTS)/rawprogram_uboot.xml
	@echo ">>> Flash U-Boot to boot_a — in a second terminal run: adb reboot edl"
	cd $(RESULTS) && sudo nix run nixpkgs#qdl -- --storage=ufs -d ../$(LOADER) rawprogram_uboot.xml

## Deploy NixOS config to phone over ADB SSH forward ###########################

deploy: | $(RESULTS)
	nix build --impure --builders '' \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch: | $(RESULTS)
	nix build --impure --builders '' \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

deploy-phosh: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_PHOSH)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_PHOSH)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch-phosh: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_PHOSH)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_PHOSH)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates phosh directly on the phone (native aarch64 + ccache).
rebuild-phosh-on-phone:
	adb forward tcp:2222 tcp:22
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	ssh -t -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild switch --flake .#phoneputer-phosh --builders "" --impure -L'

## Build detached — safe to disconnect laptop (logs via journald) ##############

rebuild-phosh-detach:
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| adb shell 'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	adb shell 'systemd-run --unit=nixos-rebuild-phosh --working-directory=/root/phoneputer \
		nixos-rebuild switch --flake .#phoneputer-phosh --builders "" --impure -L'
	@echo "Build started. Follow with: make rebuild-phosh-log"

rebuild-phosh-log:
	adb shell 'journalctl -fu nixos-rebuild-phosh'

## Build on phone over WiFi (no ADB needed) ####################################

rebuild-phosh-wifi:
	@[ -n "$(PHONE_IP)" ] || (echo "ERROR: set PHONE_IP — e.g. make rebuild-phosh-wifi PHONE_IP=192.168.1.x"; exit 1)
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' \
		--exclude='*.img' --exclude='*.xml' \
		. root@$(PHONE_IP):/root/phoneputer/
	ssh -t root@$(PHONE_IP) \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild switch --flake .#phoneputer-phosh --builders "" --impure -L'

## Update kernel flake pin + config via olddefconfig ###########################

update-kernel:
	nix flake update sdm845-linux
	$(MAKE) update-kernel-config
	@echo "sdm845-linux updated. Run 'make build-phosh' or rebuild on phone to apply."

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

## Init results — migrate existing build outputs to results/ ##################
## Run once after pulling this version of the Makefile.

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
	@echo "Done. Old root symlinks removed."
	@echo "  Run 'make symlinks' to recreate them in results/"
	@echo "  Optional: rm -rf mobile-nixos/  (no longer needed — flake uses GitHub)"

## Monitor stage-1 via ADB #####################################################

monitor:
	@echo "Waiting for ADB (phone must have mobile.adbd.enable = true)..."
	adb wait-for-device
	@echo ">>> Connected. Dumping dmesg:"
	adb shell dmesg

## Udev (needed after each laptop reboot) #####################################

udev:
	sudo mkdir -p /run/udev/rules.d
	sudo bash -c 'echo SUBSYSTEM=="usb",ATTRS{idVendor}=="05c6",ATTRS{idProduct}=="9008",MODE="0666" > /run/udev/rules.d/99-edl.rules'
	sudo udevadm control --reload-rules
	sudo udevadm trigger
