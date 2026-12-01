## NixOS full variant (nixos-full): full kernel + Phosh.
## Cross-compile on homeserver (x86_64 → aarch64).
## Preferred path: build-full-kernel-on-homeserver → deploy-full-kernel → rebuild-full-native (on phone).

HOMESERVER     ?= root@homeserver
HOMESERVER_DIR ?= /root/phoneputer

.PHONY: build-full-on-homeserver deploy-full-on-homeserver deploy-full-kernel dependency-graph

# Build nixos-full (Phosh) on homeserver, copy system to phone.
build-full-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes" || true
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && env NIX_REMOTE=daemon nix build --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-full.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-full -L'

# Deploy cross-compiled nixos-full to phone.
deploy-full-on-homeserver: build-full-on-homeserver
	adb forward tcp:2222 tcp:22
	@ssh -f -N -R 2223:localhost:2222 $(HOMESERVER) -o ExitOnForwardFailure=yes
	@HOMESERVER_KEY=$$(ssh $(HOMESERVER) 'cat /root/.ssh/id_*.pub 2>/dev/null | head -1') && \
	 ssh $(SSH_OPTS) root@localhost "echo '$$HOMESERVER_KEY' >> /root/.ssh/authorized_keys" 2>/dev/null || true
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full') && \
	 ssh $(HOMESERVER) "NIX_SSHOPTS='-p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null' \
	   nix copy --no-check-sigs --to ssh://root@127.0.0.1 $$SYSTEM" && \
	 ssh $(SSH_OPTS) root@localhost \
	   "nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot: adb shell reboot"

# Deploy + update boot_a (when kernel changed).
deploy-full-kernel: build-full-on-homeserver
	adb forward tcp:2222 tcp:22
	@ssh -f -N -R 2223:localhost:2222 $(HOMESERVER) -o ExitOnForwardFailure=yes
	@HOMESERVER_KEY=$$(ssh $(HOMESERVER) 'cat /root/.ssh/id_*.pub 2>/dev/null | head -1') && \
	 ssh $(SSH_OPTS) root@localhost "echo '$$HOMESERVER_KEY' >> /root/.ssh/authorized_keys" 2>/dev/null || true
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && env NIX_REMOTE=daemon nix build --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-full.config.mobile.outputs.android.android-bootimg" \
		 --out-link $(HOMESERVER_DIR)/results/result-bootimg -L'
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full') && \
	 BOOT=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-bootimg') && \
	 ssh $(HOMESERVER) "NIX_SSHOPTS='-p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null' \
	   nix copy --no-check-sigs --to ssh://root@127.0.0.1 $$SYSTEM $$BOOT" && \
	 ssh $(SSH_OPTS) root@localhost \
	   "nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot && \
	    dd if=$$BOOT/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && echo 'boot_a updated'"
	@echo "Done. Reboot: adb shell reboot"

dependency-graph: | $(RESULTS)
	@[ -L $(RESULT_SYSTEM_FULL) ] || { \
	  echo "Building nixos-full system (needed for graph)..."; \
	  nix build --impure --max-jobs 0 --keep-going \
	    '.#nixosConfigurations.nixos-full.config.system.build.toplevel' \
	    --out-link $(RESULT_SYSTEM_FULL) -L; }
	nix run nixpkgs#nix-visualize -- $$(readlink -f $(RESULT_SYSTEM_FULL)) \
	  --output $(RESULTS)/dependency-graph.png
	@echo "Graph: $(RESULTS)/dependency-graph.png"
