## NixOS full-kernel variant (nixos-full-kernel): full kernel, SSH + USB, no Phosh.
## Cross-compile on homeserver → flash → then run nixos-rebuild-native for Phosh.
## Most packages downloaded from cache.nixos.org; only custom kernel built locally.
##
## Workflow:
##   make build-full-kernel-on-homeserver   # cross-compile (fast, no GNOME)
##   make deploy-full-kernel                # copy to phone + set boot generation
##   adb shell reboot
##   make sync-to-phone && make rebuild-full-native   # native Phosh build on phone

HOMESERVER     ?= root@homeserver
HOMESERVER_DIR ?= /root/phoneputer

.PHONY: build-full-kernel build-full-kernel-on-homeserver build-full-kernel-bootimg \
        deploy-full-kernel \
        sync-to-phone rebuild-full-native rebuild-full-log rebuild-full-log-f \
        fix-tailscale-phone

# Build nixos-full-kernel fastboot images (system.img + boot.img) for EDL flash.
build-full-kernel: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes" || true
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --store daemon --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-full-kernel.config.mobile.outputs.android.android-fastboot-images" \
		 --out-link $(HOMESERVER_DIR)/results/result-mobile -L'
	@STORE=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-mobile') && \
	 nix copy --no-check-sigs --from ssh://$(HOMESERVER) $$STORE && \
	 ln -sfn $$STORE $(RESULT_MOBILE)
	$(MAKE) symlinks

# Cross-compile nixos-full-kernel (full kernel, no Phosh) on homeserver.
build-full-kernel-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes" || true
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --store daemon --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-full-kernel.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-full-kernel -L'

# Build full-kernel boot.img (full kernel) on homeserver.
build-full-kernel-bootimg:
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --store daemon --impure --keep-going \
		 "path:.#nixosConfigurations.nixos-full-kernel.config.mobile.outputs.android.android-bootimg" \
		 --out-link $(HOMESERVER_DIR)/results/result-bootimg-full-kernel -L'

# Deploy full-kernel system + boot.img to phone (phone must be running, ADB connected).
# ALWAYS flashes new boot.img — minimal and full-kernel use different kernels.
# Uses reverse SSH tunnel: homeserver → laptop:2223 → phone:22 (bypasses nix daemon trust).
deploy-full-kernel: | build-full-kernel-bootimg
	adb forward tcp:2222 tcp:22
	@ssh -f -N -R 2223:localhost:2222 $(HOMESERVER) -o ExitOnForwardFailure=yes 2>/dev/null || true
	@HOMESERVER_KEY=$$(ssh $(HOMESERVER) 'cat /root/.ssh/id_*.pub 2>/dev/null | head -1') && \
	 ssh $(SSH_OPTS) root@localhost "grep -qF '$$HOMESERVER_KEY' /root/.ssh/authorized_keys 2>/dev/null \
	   || echo '$$HOMESERVER_KEY' >> /root/.ssh/authorized_keys"
	@ssh $(HOMESERVER) 'ssh -p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1 echo ok' \
		|| { echo "ERROR: reverse tunnel not reachable"; exit 1; }
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full-kernel') && \
	 BOOT=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-bootimg-full-kernel') && \
	 [ -n "$$SYSTEM" ] || { echo "ERROR: no result-system-full-kernel"; exit 1; } && \
	 [ -n "$$BOOT" ]   || { echo "ERROR: no result-bootimg-full-kernel"; exit 1; } && \
	 ssh $(HOMESERVER) "NIX_SSHOPTS='-p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null' \
	   nix copy --no-check-sigs --to ssh://root@127.0.0.1 $$SYSTEM $$BOOT" && \
	 ssh $(SSH_OPTS) root@localhost \
	   "nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && \
	    $$SYSTEM/bin/switch-to-configuration boot && \
	    dd if=$$BOOT/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && \
	    echo 'boot_a updated'"
	@echo "Done. Reboot: adb shell reboot"
	@echo "Then: make sync-to-phone && make rebuild-full-native"

# Sync flake repo to phone (excludes git history, build artifacts).
sync-to-phone:
	adb forward tcp:2222 tcp:22
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		-e 'ssh $(SSH_OPTS)' \
		. root@localhost:/root/phoneputer/

# Run nixos-rebuild switch natively on the phone (aarch64-linux, no cross).
# Most packages fetched from cache.nixos.org. Custom kernel built locally (~1-3h first time).
# Runs detached via systemd-run; follow with: make rebuild-full-log
rebuild-full-native: sync-to-phone
	adb shell date $(shell date +%m%d%H%M%Y.%S)
	ssh $(SSH_OPTS) root@localhost \
		'systemctl reset-failed nixos-rebuild-full 2>/dev/null; \
		 systemd-run --unit=nixos-rebuild-full --working-directory=/root/phoneputer \
		   -E PATH=/run/wrappers/bin:/root/.nix-profile/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin \
		 bash -c "/run/current-system/sw/bin/nixos-rebuild switch \
		   --flake .#nixos-full-native --impure -L \
		   --builders \"\" --option sandbox false \
		   >/tmp/nixos-rebuild.log 2>&1"'
	@echo "Build started. Follow: make rebuild-full-log"

rebuild-full-log:
	ssh $(SSH_OPTS) root@localhost 'tail -n 50 /tmp/nixos-rebuild.log'

rebuild-full-log-f:
	ssh $(SSH_OPTS) root@localhost 'tail -f /tmp/nixos-rebuild.log'

fix-tailscale-phone:
	adb forward tcp:2222 tcp:22
	@ssh $(SSH_OPTS) root@localhost 'tailscale status 2>/dev/null | grep -q "^100\."' \
		&& echo "Tailscale already connected." \
		|| { \
		  echo "Tailscale logged out, reconnecting..."; \
		  ssh $(SSH_OPTS) root@localhost \
		    'tailscale up --login-server=https://145.239.92.227:8042 --accept-dns=false > /tmp/ts-up.log 2>&1 &'; \
		  for i in $$(seq 1 15); do \
		    MKEY=$$(ssh $(SSH_OPTS) root@localhost 'grep -o "mkey:[a-f0-9]*" /tmp/ts-up.log 2>/dev/null'); \
		    [ -n "$$MKEY" ] && break; \
		    sleep 1; \
		  done; \
		  [ -n "$$MKEY" ] || { echo "ERROR: mkey not found in tailscale output"; exit 1; }; \
		  echo "Registering $$MKEY on headscale..."; \
		  OLD_ID=$$(ssh vps "sudo headscale nodes list -o json 2>/dev/null | jq -r '.[] | select(.name==\"nixos-oneplus6\") | .id'"); \
		  [ -n "$$OLD_ID" ] && ssh vps "sudo headscale nodes delete --identifier $$OLD_ID --force" || true; \
		  NEW_ID=$$(ssh vps "sudo headscale nodes register --user nixos --key $$MKEY -o json 2>/dev/null | jq -r '.id'"); \
		  [ -n "$$NEW_ID" ] && ssh vps "sudo headscale nodes rename --identifier $$NEW_ID nixos-oneplus6" || \
		    ssh vps "sudo headscale nodes register --user nixos --key $$MKEY"; \
		  echo "Done."; \
		}
	@echo "Regenerating pre-auth key for future boots..."
	@NEW_AUTHKEY=$$(ssh vps "sudo headscale preauthkeys create --user nixos --reusable --expiration 90d -o json 2>/dev/null | jq -r '.key'") && \
	  [ -n "$$NEW_AUTHKEY" ] || { echo "ERROR: failed to generate pre-auth key"; exit 1; }; \
	  printf '%s' "$$NEW_AUTHKEY" > /tmp/ts-authkey-new && \
	  cd secrets && EDITOR="cp /tmp/ts-authkey-new" nix run github:ryantm/agenix -- -e tailscale-authkey.age && cd .. && \
	  rm -f /tmp/ts-authkey-new && \
	  git add secrets/tailscale-authkey.age && \
	  echo "Updated tailscale-authkey.age — commit + rebuild to apply on next boot"
