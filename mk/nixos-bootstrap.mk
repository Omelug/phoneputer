## NixOS bootstrap variant (phoneputer-bootstrap): full kernel, SSH + USB, no Phosh.
## Cross-compile on homeserver → flash → then run nixos-rebuild-native for Phosh.
## Most packages downloaded from cache.nixos.org; only custom kernel built locally.
##
## Workflow:
##   make build-bootstrap-on-homeserver   # cross-compile (fast, no GNOME)
##   make deploy-bootstrap                # copy to phone + set boot generation
##   adb shell reboot
##   make sync-to-phone && make rebuild-full-native   # native Phosh build on phone

HOMESERVER     ?= root@homeserver
HOMESERVER_DIR ?= /root/phoneputer

.PHONY: build-bootstrap-on-homeserver deploy-bootstrap \
        sync-to-phone rebuild-full-native rebuild-full-log rebuild-full-log-f \
        fix-tailscale-phone

# Cross-compile phoneputer-bootstrap (full kernel, no Phosh) on homeserver.
build-bootstrap-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes" || true
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 "path:.#nixosConfigurations.phoneputer-bootstrap.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-bootstrap -L'

# Deploy bootstrap system to phone (phone must be running, ADB connected).
# Uses reverse SSH tunnel: homeserver → laptop:2222 → phone:22 to bypass nix daemon trust.
deploy-bootstrap:
	adb forward tcp:2222 tcp:22
	@ssh -f -N -R 2223:localhost:2222 $(HOMESERVER) -o ExitOnForwardFailure=yes
	@HOMESERVER_KEY=$$(ssh $(HOMESERVER) 'cat /root/.ssh/id_*.pub 2>/dev/null | head -1') && \
	 ssh $(SSH_OPTS) root@localhost "echo '$$HOMESERVER_KEY' >> /root/.ssh/authorized_keys" 2>/dev/null || true
	@ssh $(HOMESERVER) 'ssh -p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1 echo ok' \
		|| { echo "ERROR: reverse tunnel not reachable"; exit 1; }
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-bootstrap') && \
	 [ -n "$$SYSTEM" ] || { echo "ERROR: no result-system-bootstrap — run build-bootstrap-on-homeserver first"; exit 1; } && \
	 ssh $(HOMESERVER) "NIX_SSHOPTS='-p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null' \
	   nix copy --no-check-sigs --to ssh://root@127.0.0.1 $$SYSTEM" && \
	 ssh $(SSH_OPTS) root@localhost \
	   "nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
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
	ssh $(SSH_OPTS) root@localhost \
		'systemctl reset-failed nixos-rebuild-full 2>/dev/null; \
		 systemd-run --unit=nixos-rebuild-full --working-directory=/root/phoneputer \
		 bash -c "/run/current-system/sw/bin/nixos-rebuild switch \
		   --flake .#phoneputer-full-native --impure -L \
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
