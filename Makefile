## Pinned versions ############################################################

OXYOS_URL    := https://onepluscommunityserver.com/list/Unbrick_Tools/OnePlus_6/Q/OnePlus_6_OxygenOS_10.3.8.zip
OXYOS_MD5    := cac18fdf6e8bc87a17a911ec95d67078
OXYOS_ZIP    := external/OnePlus_6_OxygenOS_10.3.8.zip
OPS_FILE     := external/enchilada_22_J.50_210121/enchilada_22_J.50_210121.ops
DECRYPTED    := external/enchilada_22_J.50_210121/decrypted-ops

OPPO_REPO    := https://github.com/bkerler/oppo_decrypt.git
OPPO_COMMIT  := 3456e850fb408f4dfab43e9788970c9be2caa743

EDL_REPO     := https://github.com/bkerler/edl.git
EDL_COMMIT   := 1cda1a616748d608667b2d13b73a28d3197ceb45

VENV         := external/.venv
LOADER       := external/enchilada_22_J.50_210121/decrypted-ops/fhprg_op6t.bin
VBMETA_OFF   := external/enchilada_22_J.50_210121/decrypted-ops/vbmeta_disabled.img
DTBO_EMPTY   := dtbo_empty.img
LOADER_NAME  := 0008b0e10051459b_dd7c5f2e53176bee_fhprg_op6t.bin
LOADER_SRC   := external/edl/Loaders/oneplus/$(LOADER_NAME)
UBOOT_IMG    := external/binaries/u-boot-oneplus-enchilada.img

## Phony targets ###############################################################

.PHONY: help setup decrypt flash-system flash-uboot build build-phosh symlinks loader udev edl-restore vbmeta monitor inject-extlinux deploy deploy-switch deploy-phosh deploy-switch-phosh rebuild-phosh-on-phone update-kernel

help:
	@echo "Setup (run once in order):"
	@echo "  make setup    - clone oppo_decrypt + edl at pinned commits, create venv"
	@echo "  make decrypt  - download OxygenOS zip, extract + decrypt OPS"
	@echo "  make loader   - copy fhprg_op6t.bin EDL loader"
	@echo ""
	@echo "Build + flash:"
	@echo "  make build          - build NixOS via mobile-nixos (aarch64)"
	@echo "  make flash-system   - inject extlinux.conf, split, flash userdata via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-uboot    - flash U-Boot to boot_a via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo ""
	@echo "  After first boot: nixos-rebuild boot --flake .#phoneputer over SSH"
	@echo "  (no EDL ever again)"
	@echo ""
	@echo "  Note: rm nixos-system-extlinux.img nixos-system-p*.img rawprogram_system_split.xml"
	@echo "        before re-flashing after a new build (Nix mtime=1970 breaks Make tracking)"
	@echo ""
	@echo "Phosh (extended) build + flash:"
	@echo "  make build-phosh        - build phoneputer-phosh (Phosh + sdm845-next kernel)"
	@echo "  make flash-system       - flash system.img via EDL (uses last build result)"
	@echo "  make update-kernel      - update sdm845-linux flake pin to latest sdm845-next commit"
	@echo "    First phosh boot needs EDL flash; subsequent updates via deploy-phosh"
	@echo ""
	@echo "Deploy (after first boot — no EDL needed):"
	@echo "  make deploy             - minimal: build + push + activate on next reboot"
	@echo "  make deploy-switch      - minimal: build + push + activate immediately"
	@echo "  make deploy-phosh          - phosh: build (via Pi) + push + activate on next reboot"
	@echo "  make deploy-switch-phosh   - phosh: build (via Pi) + push + activate immediately"
	@echo "  make rebuild-phosh-on-phone - rsync flake to phone, build+activate natively (fastest)"
	@echo "    rebuild-phosh-on-phone is best for monthly kernel updates: native aarch64 + ccache"
	@echo ""
	@echo "Utilities:"
	@echo "  make udev        - EDL udev rule (needed after each laptop reboot)"
	@echo "  make edl-restore - restore OxygenOS bootloader (LUN 4) via EDL"
	@echo "  Free space on builder: nix-collect-garbage -d && nix store gc"

## Setup: clone repos at pinned commits ########################################

external/oppo_decrypt:
	git clone $(OPPO_REPO) external/oppo_decrypt
	git -C external/oppo_decrypt checkout $(OPPO_COMMIT)

external/edl:
	git clone $(EDL_REPO) external/edl
	git -C external/edl checkout $(EDL_COMMIT)

$(VENV)/.setup-done: external/oppo_decrypt external/edl
	cd external && nix-shell shell.nix --run " \
		python3 -m venv .venv && \
		.venv/bin/pip install --quiet pycryptodome pycryptodomex docopt && \
		.venv/bin/pip install --quiet -e edl/"
	touch $(VENV)/.setup-done

setup: external/oppo_decrypt external/edl $(VENV)/.setup-done

## Decrypt: download zip, extract OPS, decrypt, split settings.xml ############

$(OXYOS_ZIP):
	mkdir -p external
	wget -O $(OXYOS_ZIP) "$(OXYOS_URL)"
	@echo "$(OXYOS_MD5)  $(OXYOS_ZIP)" | md5sum -c -

$(OPS_FILE): $(OXYOS_ZIP)
	mkdir -p external/enchilada_22_J.50_210121
	unzip -j $(OXYOS_ZIP) "enchilada_22_J.50_210121/enchilada_22_J.50_210121.ops" \
		-d external/enchilada_22_J.50_210121/

$(DECRYPTED)/settings.xml: $(OPS_FILE) $(VENV)/.setup-done
	cd external && nix-shell shell.nix --run " \
		.venv/bin/python3 oppo_decrypt/ofp_qc_decrypt.py \
		enchilada_22_J.50_210121/enchilada_22_J.50_210121.ops \
		enchilada_22_J.50_210121/decrypted-ops"

$(DECRYPTED)/rawprogram0.xml: $(DECRYPTED)/settings.xml
	cd $(DECRYPTED) && python3 ../../../gen.py

decrypt: $(DECRYPTED)/rawprogram0.xml

## Disabled vbmeta (bypasses Android Verified Boot) ##########################

$(VBMETA_OFF):
	python3 -c "import struct; h=bytearray(256); h[0:4]=b'AVB0'; struct.pack_into('>I',h,4,1); struct.pack_into('>I',h,120,3); open('$@','wb').write(bytes(h)+bytes(4096-256))"

vbmeta: $(VBMETA_OFF)

## Loader #####################################################################

loader: $(VENV)/.setup-done
	cp $(LOADER_SRC) $(LOADER)

$(LOADER): $(VENV)/.setup-done
	$(MAKE) loader

## Udev (needed after each laptop reboot) #####################################

udev:
	sudo mkdir -p /run/udev/rules.d
	sudo bash -c 'echo SUBSYSTEM=="usb",ATTRS{idVendor}=="05c6",ATTRS{idProduct}=="9008",MODE="0666" > /run/udev/rules.d/99-edl.rules'
	sudo udevadm control --reload-rules
	sudo udevadm trigger

## Build NixOS images #########################################################

build:
	nix build \
		'.#nixosConfigurations.phoneputer.config.mobile.outputs.android.android-fastboot-images' \
		--out-link mobile-nixos/result

build-phosh:
	nix build --builders '' \
		'.#nixosConfigurations.phoneputer-phosh.config.mobile.outputs.android.android-fastboot-images' \
		--out-link mobile-nixos/result

mobile-nixos/result/boot.img mobile-nixos/result/system.img:
	$(MAKE) build

## Symlinks and generated files ###############################################

$(DTBO_EMPTY):
	python3 -c "open('$@','wb').write(bytes(2048*4096))"

symlinks: mobile-nixos/result/boot.img mobile-nixos/result/system.img $(VBMETA_OFF) $(DTBO_EMPTY)
	ln -sf mobile-nixos/result/system.img nixos-system.img
	ln -sf mobile-nixos/result/boot.img nixos-boot.img
	ln -sf $(VBMETA_OFF) vbmeta_disabled.img

## Inject /boot/extlinux/extlinux.conf for U-Boot #############################
## Copies system.img (writable), finds kernel+initrd in Nix store, writes conf.
## Re-run after each new build: rm nixos-system-extlinux.img nixos-system-p*.img
nixos-system-extlinux.img: symlinks
	@echo "Copying system image (~30s)..."
	cp --sparse=auto nixos-system.img nixos-system-extlinux.img
	chmod u+w nixos-system-extlinux.img
	@echo "Injecting /boot/extlinux/extlinux.conf..."
	python3 inject_extlinux.py nixos-system-extlinux.img

inject-extlinux: nixos-system-extlinux.img

## Flash system (userdata) ####################################################

USERDATA_START := 1601344
SPLIT_AT       := 500000

rawprogram_system_split.xml: nixos-system-extlinux.img
	python3 -c "\
import os; \
sz = os.path.getsize('nixos-system-extlinux.img'); \
sectors = sz // 4096; \
p1 = $(SPLIT_AT); \
p2 = sectors - p1; \
ustart = $(USERDATA_START); \
p2s = ustart + p1; \
print(f'Generating XML for {sectors} sectors ({sz} bytes), p2={p2} sectors'); \
assert p2 > 0, f'system.img too small: {sz} bytes, need > {p1*4096}'; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <!-- system.img: {sectors} sectors, split at {p1} -->\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-system-p1.img\" label=\"userdata\" num_partition_sectors=\"{p1}\" partofsingleimage=\"false\" physical_partition_number=\"0\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0x186f40000\" start_sector=\"{ustart}\" />\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-system-p2.img\" label=\"userdata\" num_partition_sectors=\"{p2}\" partofsingleimage=\"false\" physical_partition_number=\"0\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"{hex(p2s*4096)}\" start_sector=\"{p2s}\" />\n</data>\n''')\
"

nixos-system-p1.img nixos-system-p2.img: nixos-system-extlinux.img
	@SECTORS=$$(( $$(stat -c%s nixos-system-extlinux.img) / 4096 )); \
	echo "Splitting system-extlinux.img ($$SECTORS sectors)..."
	dd if=nixos-system-extlinux.img of=nixos-system-p1.img bs=4096 skip=0            count=$(SPLIT_AT) status=progress
	dd if=nixos-system-extlinux.img of=nixos-system-p2.img bs=4096 skip=$(SPLIT_AT)                    status=progress

flash-system: $(LOADER)
	rm -f nixos-system-extlinux.img nixos-system-p1.img nixos-system-p2.img rawprogram_system_split.xml
	$(MAKE) rawprogram_system_split.xml nixos-system-p1.img nixos-system-p2.img
	@echo ">>> Flash userdata — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_system_split.xml

## Flash NixOS boot.img to boot_a #############################################

rawprogram_boot.xml: nixos-boot.img
	python3 -c "\
import os; \
sz = os.path.getsize('nixos-boot.img'); \
sectors = (sz + 4095) // 4096; \
open('$@','w').write(f'''<?xml version=\"1.0\" ?>\n<data>\n  <program SECTOR_SIZE_IN_BYTES=\"4096\" file_sector_offset=\"0\" filename=\"nixos-boot.img\" label=\"boot_a\" num_partition_sectors=\"{sectors}\" partofsingleimage=\"false\" physical_partition_number=\"4\" readbackverify=\"false\" sparse=\"false\" start_byte_hex=\"0xc886000\" start_sector=\"51334\" />\n</data>\n''')"

flash-boot: rawprogram_boot.xml nixos-boot.img $(LOADER)
	@echo ">>> Flash NixOS boot.img to boot_a — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_boot.xml

## Flash U-Boot to boot_a ######################################################

uboot.img: $(UBOOT_IMG)
	ln -sf $(UBOOT_IMG) uboot.img

flash-uboot: uboot.img $(VBMETA_OFF) $(DTBO_EMPTY) $(LOADER)
	@echo ">>> Flash U-Boot to boot_a — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_uboot.xml

## Deploy NixOS config to phone over ADB SSH forward ###########################
# Builds locally (skips Pi builder), copies via ADB port-forward, activates.
# Phone must be ADB-connected (mobile.adbd.enable = true in configuration.nix).

deploy:
	nix build --builders '' \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link result-system
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f result-system) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch:
	nix build --builders '' \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link result-system
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f result-system) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

deploy-phosh:
	nix build '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link result-system-phosh
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f result-system-phosh) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch-phosh:
	nix build '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link result-system-phosh
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f result-system-phosh) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates phosh directly on the phone (native aarch64 + ccache).
# Fastest option for monthly kernel updates — no image transfer needed.
# Requires: git repo cloned on phone, phone reachable via ADB or WiFi SSH.
rebuild-phosh-on-phone:
	adb forward tcp:2222 tcp:22
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='result*' --exclude='*.img' --exclude='*.xml' . \
		| ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	ssh -t -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'cd /root/phoneputer && nixos-rebuild switch --flake .#phoneputer-phosh --builders "" -L'

## Update kernel flake pin ######################################################

update-kernel:
	nix flake update sdm845-linux
	@echo "sdm845-linux updated. Run 'make build-phosh' or rebuild on phone to apply."

## Monitor stage-1 via ADB #####################################################

monitor:
	@echo "Waiting for ADB (phone must have mobile.adbd.enable = true)..."
	adb wait-for-device
	@echo ">>> Connected. Dumping dmesg:"
	adb shell dmesg

## Restore OxygenOS bootloader #################################################

edl-restore: $(LOADER)
	@echo ">>> Running qdl — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) \
		$(DECRYPTED)/rawprogram4.xml \
		$(DECRYPTED)/patch4.xml
