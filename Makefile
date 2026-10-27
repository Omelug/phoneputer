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

## Phony targets ###############################################################

.PHONY: help setup decrypt flash flash-boot flash-system build symlinks loader udev edl-restore vbmeta dtbo-erase monitor

help:
	@echo "Setup (run once in order):"
	@echo "  make setup    - clone oppo_decrypt + edl at pinned commits, create venv"
	@echo "  make decrypt  - download zip, extract + decrypt OPS, generate rawprogram XMLs"
	@echo "  make loader   - copy fhprg_op6t.bin loader from venv"
	@echo ""
	@echo "Build + flash:"
	@echo "  make build    - build NixOS images via mobile-nixos"
	@echo "  make flash    - flash NixOS (boot_a + userdata) via EDL"
	@echo "    then: adb reboot edl  (in second terminal, within 2 seconds)"
	@echo ""
	@echo "Utilities:"
	@echo "  make udev        - EDL udev rule (needed after each laptop reboot)"
	@echo "  make edl-restore - restore OxygenOS bootloader (LUN 4) via EDL"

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

mobile-nixos/result/boot.img mobile-nixos/result/system.img:
	$(MAKE) build

## Flash ######################################################################

$(DTBO_EMPTY):
	python3 -c "open('$@','wb').write(bytes(2048*4096))"

symlinks: mobile-nixos/result/boot.img mobile-nixos/result/system.img $(VBMETA_OFF) $(DTBO_EMPTY)
	ln -sf mobile-nixos/result/boot.img nixos-boot.img
	ln -sf mobile-nixos/result/system.img nixos-system.img
	ln -sf $(VBMETA_OFF) vbmeta_disabled.img

flash: symlinks $(LOADER)
	@echo ">>> Running qdl — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_nixos.xml

flash-boot: symlinks $(LOADER)
	@echo ">>> Flash boot_a only (fast, ~30s) — run: adb reboot edl in second terminal"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_bootonly.xml

USERDATA_START  := 1601344
SYSTEM_SECTORS  := $(shell stat -c%s nixos-system.img 2>/dev/null | awk '{print int($$1/4096)}')
SPLIT_AT        := 500000
SYSTEM_P2_START := $(shell echo $$(($(USERDATA_START) + $(SPLIT_AT))))
SYSTEM_P2_SECTS := $(shell echo $$(($(SYSTEM_SECTORS) - $(SPLIT_AT))))
SYSTEM_P2_HEX   := $(shell printf '0x%X' $$(( ($(USERDATA_START) + $(SPLIT_AT)) * 4096 )))

rawprogram_system_split.xml: nixos-system.img
	@echo "Generating rawprogram_system_split.xml for $(SYSTEM_SECTORS) sectors..."
	@printf '<?xml version="1.0" ?>\n<data>\n' > $@
	@printf '  <!-- system.img: $(SYSTEM_SECTORS) sectors, split at $(SPLIT_AT) -->\n' >> $@
	@printf '  <program SECTOR_SIZE_IN_BYTES="4096" file_sector_offset="0" filename="nixos-system-p1.img" label="userdata" num_partition_sectors="$(SPLIT_AT)" partofsingleimage="false" physical_partition_number="0" readbackverify="false" sparse="false" start_byte_hex="0x186f40000" start_sector="$(USERDATA_START)" />\n' >> $@
	@printf '  <program SECTOR_SIZE_IN_BYTES="4096" file_sector_offset="0" filename="nixos-system-p2.img" label="userdata" num_partition_sectors="$(SYSTEM_P2_SECTS)" partofsingleimage="false" physical_partition_number="0" readbackverify="false" sparse="false" start_byte_hex="$(SYSTEM_P2_HEX)" start_sector="$(SYSTEM_P2_START)" />\n' >> $@
	@printf '</data>\n' >> $@

nixos-system-p1.img nixos-system-p2.img: nixos-system.img
	@echo "Splitting system.img ($(SYSTEM_SECTORS) sectors)..."
	dd if=nixos-system.img of=nixos-system-p1.img bs=4096 skip=0         count=$(SPLIT_AT) status=progress
	dd if=nixos-system.img of=nixos-system-p2.img bs=4096 skip=$(SPLIT_AT)                status=progress

flash-system: symlinks rawprogram_system_split.xml nixos-system-p1.img nixos-system-p2.img $(LOADER)
	@echo ">>> Flash system.img (2 parts, $(SYSTEM_SECTORS) sectors) — run: adb reboot edl in second terminal"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) rawprogram_system_split.xml

## Monitor stage-1 via ADB #####################################################

monitor:
	@echo "Waiting for ADB (phone must have mobile.adbd.enable = true)..."
	adb wait-for-device
	@echo ">>> Connected. Dumping dmesg:"
	adb shell dmesg
	@echo ">>> Watching logcat:"
	adb logcat -d

## Restore OxygenOS bootloader #################################################

edl-restore: $(LOADER)
	@echo ">>> Running qdl — in a second terminal run: adb reboot edl"
	sudo nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) \
		$(DECRYPTED)/rawprogram4.xml \
		$(DECRYPTED)/patch4.xml
