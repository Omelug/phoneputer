## NixOS minimal variant (nixos-minimal): stripped kernel, SSH + USB, no desktop.
## Use for quick kernel iteration or hardware bringup testing.

.PHONY: build-minimal deploy-minimal

build-minimal: | $(RESULTS)
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && env NIX_REMOTE=daemon nix build --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-minimal.config.mobile.outputs.android.android-fastboot-images" \
		 --out-link $(HOMESERVER_DIR)/results/result-mobile -L'
	@STORE=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-mobile') && \
	 nix copy --no-check-sigs --from ssh://$(HOMESERVER) $$STORE && \
	 ln -sf $$STORE $(RESULT_MOBILE)
	$(MAKE) symlinks

deploy-minimal: | $(RESULTS)
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && env NIX_REMOTE=daemon nix build --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-minimal.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-minimal -L'
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-minimal') && \
	 NIX_SSHOPTS="$(SSH_OPTS)" nix copy --no-check-sigs --from ssh://$(HOMESERVER) --to ssh://root@localhost $$SYSTEM && \
	 ssh $(SSH_OPTS) root@localhost \
	 	"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot: adb shell reboot"
