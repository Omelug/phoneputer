## NixOS full variant (phoneputer-full): Phosh mobile desktop.

HOMESERVER     ?= root@homeserver
HOMESERVER_DIR ?= /root/phoneputer

.PHONY: build-full build-full-boot flash-full deploy-full deploy-full-kernel deploy-switch-full \
        rebuild-full-on-phone rebuild-full-on-phone-boot rebuild-full-detach rebuild-full-log rebuild-full-wifi \
        build-full-on-homeserver deploy-full-on-homeserver \
        fix-tailscale-phone dependency-graph

build-full: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	nix build --impure --max-jobs 0 --keep-going \
		'.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

build-full-boot: | $(RESULTS)
	nix build --impure --max-jobs 0 --keep-going \
		'.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-bootimg' \
		--out-link $(RESULTS)/result-boot-full \
		-L
	ln -sf $(CURDIR)/$(RESULTS)/result-boot-full $(NIXOS_BOOT_IMG)

# Build full image then flash via EDL. dd split is skipped when Nix store path unchanged.
flash-full: build-full
	$(MAKE) flash-system

deploy-full: | $(RESULTS)
	nix build --impure --max-jobs 0 --keep-going '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh $(SSH_OPTS) root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"
	@printf '\033[33mIf kernel changed: run make deploy-full-kernel to also update boot_a\033[0m\n'

# Builds system + boot.img on laptop, copies both to phone, writes boot.img to boot_a via dd.
# No EDL required — boot_a is writable from NixOS (/dev/disk/by-partlabel/boot_a).
deploy-full-kernel: | $(RESULTS)
	nix build --impure --max-jobs 0 --keep-going \
		'.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	nix build --impure --max-jobs 0 --keep-going \
		'.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-bootimg' \
		--out-link $(RESULTS)/result-boot-full
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	BOOT=$$(readlink -f $(RESULTS)/result-boot-full) && \
	NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh $(SSH_OPTS) root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot" && \
	scp -P 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $$BOOT/boot.img root@localhost:/tmp/boot.img && \
	ssh $(SSH_OPTS) root@localhost \
		"dd if=/tmp/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && rm /tmp/boot.img"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch-full: | $(RESULTS)
	nix build --impure --max-jobs 0 --keep-going '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh $(SSH_OPTS) root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates full config directly on the phone (native aarch64 + ccache).
rebuild-full-on-phone:
	adb forward tcp:2222 tcp:22
	@KEY=$$(ls ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub 2>/dev/null | head -1) && \
	[ -n "$$KEY" ] && { \
	  adb shell "umount /root/.ssh 2>/dev/null; mkdir -p /root/.ssh && mount -t tmpfs tmpfs /root/.ssh && chmod 700 /root/.ssh" && \
	  adb push $$KEY /root/.ssh/authorized_keys && \
	  adb shell "chmod 600 /root/.ssh/authorized_keys"; \
	} || echo "Warning: no SSH public key found in ~/.ssh/"
	ssh $(SSH_OPTS) root@localhost "date -s '$(shell date -u "+%Y-%m-%d %H:%M:%S")'"
	ssh $(SSH_OPTS) root@localhost \
		'mkdir -p /root/.ssh && echo "100.64.0.4 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICODKkpl4o6zTPC8bxSay3h+2XhmIKmMfvb9O+MKpWk6" > /root/.ssh/known_hosts && chmod 600 /root/.ssh/known_hosts'
	@sudo cat /etc/nix/builder-key | ssh $(SSH_OPTS) root@localhost \
		'cat > /tmp/builder-key && chmod 600 /tmp/builder-key && mount --bind /tmp/builder-key /etc/nix/builder-key 2>/dev/null || cp /tmp/builder-key /etc/nix/builder-key' \
		|| echo "Warning: builder-key copy failed (continuing)"
	ssh $(SSH_OPTS) root@localhost \
		'umount /root/phoneputer 2>/dev/null; mkdir -p /root/phoneputer && mount -t tmpfs tmpfs /root/phoneputer'
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| ssh $(SSH_OPTS) root@localhost \
		'cd /root/phoneputer && tar -xzf -'
	# Pre-copy kernel source from laptop to phone: fixed-output fetches always run locally in Nix,
	# so the phone must download the kernel tarball itself — pre-copy avoids mirror reachability issues.
	@KSRC=$$(nix build --impure --no-link --print-out-paths \
		'.#nixosConfigurations.phoneputer-full.config.boot.kernelPackages.kernel.src' 2>/dev/null) && \
		[ -n "$$KSRC" ] && \
		NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$KSRC \
		|| echo "Warning: kernel source pre-copy skipped (continuing)"
	ssh -t $(SSH_OPTS) root@localhost \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild boot --flake .#phoneputer-full --impure --option sandbox false --option max-jobs 2 --option cores 4 --option extra-substituters "ssh-ng://root@100.64.0.4?ssh-key=/etc/nix/builder-key" --option extra-trusted-substituters "ssh-ng://root@100.64.0.4" -L'
	@echo "Pushing built closure to homeserver cache..."
	#TODO copy back to homeserver to nixstore (není dostatek místa)
	#@ssh $(SSH_OPTS) root@localhost \
	#	'SYSTEM=$$(readlink -f /nix/var/nix/profiles/system) && \
	#	 NIX_SSHOPTS="-i /etc/nix/builder-key -o StrictHostKeyChecking=no" \
	#	 nix copy --to ssh-ng://root@100.64.0.4 $$SYSTEM' \
	#	|| echo "Warning: cache push failed (non-fatal)"
	$(MAKE) rebuild-full-on-phone-boot
	@printf '\033[33mRun: adb shell reboot\033[0m\n'

# Build android-bootimg on phone (kernel already in store = fast), dd to boot_a.
rebuild-full-on-phone-boot:
	adb forward tcp:2222 tcp:22
	ssh -t $(SSH_OPTS) root@localhost \
		'BOOT=$$(nix build --impure --no-link --print-out-paths --option sandbox false \
		  "path:/root/phoneputer#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-bootimg" \
		  2>&1 | tail -1) && \
		 dd if=$$BOOT/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && \
		 echo "boot_a updated"'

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

rebuild-full-detach:
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| adb shell 'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	adb shell 'systemd-run --unit=nixos-rebuild-full --working-directory=/root/phoneputer \
		nixos-rebuild switch --flake .#phoneputer-full --impure -L'
	@echo "Build started. Follow with: make rebuild-full-log"
	@printf '\033[31mIf kernel changed: boot.img in boot_a is STALE after build. Run: make flash-boot (EDL required)\033[0m\n'

rebuild-full-log:
	adb shell 'journalctl -fu nixos-rebuild-full'

rebuild-full-wifi:
	@[ -n "$(PHONE_IP)" ] || (echo "ERROR: set PHONE_IP — e.g. make rebuild-full-wifi PHONE_IP=192.168.1.x"; exit 1)
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' \
		--exclude='*.img' --exclude='*.xml' \
		. root@$(PHONE_IP):/root/phoneputer/
	ssh -t root@$(PHONE_IP) \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild switch --flake .#phoneputer-full --impure --option sandbox false -L'

# Build fastboot images on homeserver, copy result to laptop store, create symlink.
# Phone not needed during build. After this, run flash-full or deploy-full as usual.
build-full-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	rsync -a --delete \
		--exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 --option extra-platforms "aarch64-linux armv7l-linux" \
		 --option sandbox false \
		 "path:.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-fastboot-images" \
		 --out-link $(HOMESERVER_DIR)/results/result-mobile -L'
	@STORE=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-mobile') && \
	 nix copy --from ssh://$(HOMESERVER) $$STORE && \
	 ln -sf $$STORE $(RESULT_MOBILE)
	$(MAKE) symlinks

# Build system.toplevel on homeserver, deploy to phone via ADB (phone needed only for deploy).
deploy-full-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	rsync -a --delete \
		--exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 --option extra-platforms "aarch64-linux armv7l-linux" \
		 --option sandbox false \
		 "path:.#nixosConfigurations.phoneputer-full.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-full -L'
	@STORE=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full') && \
	 nix copy --from ssh://$(HOMESERVER) $$STORE
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full') && \
	 NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	 ssh $(SSH_OPTS) root@localhost \
	 	"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"
	@printf '\033[33mIf kernel changed: run make deploy-full-kernel to also update boot_a\033[0m\n'

dependency-graph: | $(RESULTS)
	@[ -L $(RESULT_SYSTEM_FULL) ] || { \
	  echo "Building phoneputer-full system (needed for graph)..."; \
	  nix build --impure --max-jobs 0 --keep-going \
	    '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
	    --out-link $(RESULT_SYSTEM_FULL) -L; }
	nix run nixpkgs#nix-visualize -- $$(readlink -f $(RESULT_SYSTEM_FULL)) \
	  --output $(RESULTS)/dependency-graph.png
	@echo "Graph: $(RESULTS)/dependency-graph.png"
