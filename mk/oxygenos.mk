## OxygenOS: download, decrypt, EDL restore.
## Needed only for initial EDL flash or OxygenOS bootloader restore.

RESULTS ?= results

OXYOS_URL    := https://onepluscommunityserver.com/list/Unbrick_Tools/OnePlus_6/Q/OnePlus_6_OxygenOS_10.3.8.zip
OXYOS_MD5    := cac18fdf6e8bc87a17a911ec95d67078
OXYOS_ZIP    := $(RESULTS)/oxygenos/OnePlus_6_OxygenOS_10.3.8.zip
OPS_DIR      := $(RESULTS)/oxygenos/enchilada_22_J.50_210121
OPS_FILE     := $(OPS_DIR)/enchilada_22_J.50_210121.ops
DECRYPTED    := $(OPS_DIR)/decrypted-ops

OPPO_REPO    := https://github.com/bkerler/oppo_decrypt.git
OPPO_COMMIT  := 3456e850fb408f4dfab43e9788970c9be2caa743

EDL_REPO     := https://github.com/bkerler/edl.git
EDL_COMMIT   := 1cda1a616748d608667b2d13b73a28d3197ceb45

VENV         := external/.venv
LOADER       := external/binaries/fhprg_op6t.bin
VBMETA_OFF   := $(RESULTS)/vbmeta_disabled.img

.PHONY: setup decrypt vbmeta edl-restore flash-firmware-oos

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

$(OXYOS_ZIP):
	mkdir -p $(dir $@)
	wget -O $@ "$(OXYOS_URL)"
	@echo "$(OXYOS_MD5)  $@" | md5sum -c -

$(OPS_FILE): $(OXYOS_ZIP)
	mkdir -p $(OPS_DIR)
	unzip -j -n $(OXYOS_ZIP) "enchilada_22_J.50_210121/enchilada_22_J.50_210121.ops" \
		-d $(OPS_DIR)/

$(DECRYPTED)/settings.xml: $(OPS_FILE) $(VENV)/.setup-done
	mkdir -p $(DECRYPTED)
	cd external && nix-shell shell.nix --run " \
		.venv/bin/python3 oppo_decrypt/opscrypto.py decrypt \
		$(CURDIR)/$(OPS_FILE) \
		--extractdir=$(CURDIR)/$(DECRYPTED)"

$(DECRYPTED)/rawprogram0.xml: $(DECRYPTED)/settings.xml
	cd $(DECRYPTED) && python3 $(CURDIR)/mk/scripts/gen.py

decrypt: $(DECRYPTED)/rawprogram0.xml

$(VBMETA_OFF): | $(RESULTS)
	python3 -c "import struct; h=bytearray(256); h[0:4]=b'AVB0'; struct.pack_into('>I',h,4,1); struct.pack_into('>I',h,120,3); open('$@','wb').write(bytes(h)+bytes(4096-256))"

vbmeta: $(VBMETA_OFF)

edl-restore: udev
	@echo ">>> Running qdl — in a second terminal run: adb reboot edl"
	nix run nixpkgs#qdl -- --storage=ufs -d -i $(DECRYPTED) $(LOADER) \
		$(DECRYPTED)/rawprogram4.xml \
		$(DECRYPTED)/patch4.xml

## Flash OxygenOS firmware partitions only (xbl/abl/aop/tz/modem/...) — leaves
## NixOS boot_a, vbmeta_a, dtbo_a, rootfs and GPT intact. Fixes blank-screen on
## reboot after mainline-NixOS install when ABL firmware is too old
## (per wiki.nura.eco "Upgrading firmware without Android installed").
FW_FILTERED := $(DECRYPTED)/fw-filtered
FW_RAWPROGRAMS := $(FW_FILTERED)/rawprogram1.xml $(FW_FILTERED)/rawprogram2.xml $(FW_FILTERED)/rawprogram4.xml $(FW_FILTERED)/rawprogram5.xml

$(FW_FILTERED)/rawprogram%.xml: $(DECRYPTED)/rawprogram%.xml
	mkdir -p $(FW_FILTERED)
	python3 mk/scripts/filter_firmware_xml.py $< $@

flash-firmware-oos: udev $(FW_RAWPROGRAMS)
	@echo ">>> Flashing OxygenOS firmware (xbl/abl/aop/tz/modem...) — in a second terminal run: adb reboot edl"
	@echo ">>> After this: run 'make flash-boot' to put NixOS boot.img back into boot_a/boot_b."
	nix run nixpkgs#qdl -- --storage=ufs -d -i $(DECRYPTED) $(LOADER) \
		$(FW_FILTERED)/rawprogram1.xml \
		$(FW_FILTERED)/rawprogram2.xml \
		$(FW_FILTERED)/rawprogram4.xml \
		$(FW_FILTERED)/rawprogram5.xml
