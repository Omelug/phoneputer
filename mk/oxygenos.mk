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
LOADER       := $(DECRYPTED)/fhprg_op6t.bin
VBMETA_OFF   := $(DECRYPTED)/vbmeta_disabled.img
LOADER_NAME  := 0008b0e10051459b_dd7c5f2e53176bee_fhprg_op6t.bin
LOADER_SRC   := external/edl/Loaders/oneplus/$(LOADER_NAME)

.PHONY: setup decrypt vbmeta loader edl-restore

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
	unzip -j $(OXYOS_ZIP) "enchilada_22_J.50_210121/enchilada_22_J.50_210121.ops" \
		-d $(OPS_DIR)/

$(DECRYPTED)/settings.xml: $(OPS_FILE) $(VENV)/.setup-done
	mkdir -p $(DECRYPTED)
	cd external && nix-shell shell.nix --run " \
		.venv/bin/python3 oppo_decrypt/ofp_qc_decrypt.py \
		$(CURDIR)/$(OPS_FILE) \
		$(CURDIR)/$(DECRYPTED)"

$(DECRYPTED)/rawprogram0.xml: $(DECRYPTED)/settings.xml
	cd $(DECRYPTED) && python3 $(CURDIR)/gen.py

decrypt: $(DECRYPTED)/rawprogram0.xml

$(VBMETA_OFF): | $(DECRYPTED)
	mkdir -p $(dir $@)
	python3 -c "import struct; h=bytearray(256); h[0:4]=b'AVB0'; struct.pack_into('>I',h,4,1); struct.pack_into('>I',h,120,3); open('$@','wb').write(bytes(h)+bytes(4096-256))"

vbmeta: $(VBMETA_OFF)

loader: $(VENV)/.setup-done
	cp $(LOADER_SRC) $(LOADER)

$(LOADER): $(VENV)/.setup-done
	$(MAKE) loader

edl-restore: $(LOADER)
	@echo ">>> Running qdl — in a second terminal run: adb reboot edl"
	nix run nixpkgs#qdl -- --storage=ufs -d $(LOADER) \
		$(DECRYPTED)/rawprogram4.xml \
		$(DECRYPTED)/patch4.xml
