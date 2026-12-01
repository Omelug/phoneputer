## NixOS full variant (phoneputer-full): Phosh mobile desktop.

HOMESERVER     ?= root@homeserver
HOMESERVER_DIR ?= /root/phoneputer

.PHONY: build-full build-full-boot flash-full deploy-full deploy-full-kernel deploy-switch-full \
        rebuild-full-on-phone rebuild-full-on-phone-boot rebuild-full-detach rebuild-full-log rebuild-full-wifi \
        rebuild-minimal-on-homeserver rebuild-full-native \
        build-full-on-homeserver deploy-full-on-homeserver \
        build-native-boot build-native-boot-log fetch-native-boot write-native-boot \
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

# Cross-compiles system + bootimg on homeserver (x86_64 → aarch64), deploys to phone via ADB.
rebuild-full-on-phone:
	adb forward tcp:2222 tcp:22
	@KEY=$$(ls ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub 2>/dev/null | head -1) && \
	[ -n "$$KEY" ] && { \
	  adb shell "umount /root/.ssh 2>/dev/null; mkdir -p /root/.ssh && mount -t tmpfs tmpfs /root/.ssh && chmod 700 /root/.ssh" && \
	  adb push $$KEY /root/.ssh/authorized_keys && \
	  adb shell "chmod 600 /root/.ssh/authorized_keys"; \
	} || echo "Warning: no SSH public key found in ~/.ssh/"
	ssh $(SSH_OPTS) root@localhost "date -s '$(shell date -u "+%Y-%m-%d %H:%M:%S")'"
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 --option extra-platforms "" \
		 --option sandbox false \
		 "path:.#nixosConfigurations.phoneputer-full.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-full -L'
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --no-link \
		 --option extra-platforms "" \
		 --option sandbox false \
		 "path:.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-bootimg" \
		 --out-link $(HOMESERVER_DIR)/results/result-bootimg -L'
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-full') && \
	 nix copy --from ssh://$(HOMESERVER) $$SYSTEM && \
	 NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	 ssh $(SSH_OPTS) root@localhost \
	 	"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	$(MAKE) rebuild-full-on-phone-boot
	@printf '\033[33mRun: adb shell reboot\033[0m\n'

# Flash bootimg (cross-compiled on homeserver) to phone's boot_a.
rebuild-full-on-phone-boot:
	adb forward tcp:2222 tcp:22
	@BOOT=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-bootimg 2>/dev/null') && \
	 [ -n "$$BOOT" ] || { echo "ERROR: no result-bootimg on homeserver — run rebuild-full-on-phone first"; exit 1; }; \
	 nix copy --from ssh://$(HOMESERVER) $$BOOT && \
	 NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$BOOT && \
	 ssh $(SSH_OPTS) root@localhost \
	   "dd if=$$BOOT/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && echo 'boot_a updated'"

# Build minimal system on homeserver (cross-compile), flash to phone for testing.
rebuild-minimal-on-homeserver: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 "path:.#nixosConfigurations.phoneputer-minimal.config.system.build.toplevel" \
		 --out-link $(HOMESERVER_DIR)/results/result-system-minimal -L'
	@SYSTEM=$$(ssh $(HOMESERVER) 'readlink -f $(HOMESERVER_DIR)/results/result-system-minimal') && \
	 nix copy --from ssh://$(HOMESERVER) $$SYSTEM && \
	 ln -sf $$SYSTEM $(RESULTS)/result-system-minimal

# Build full system on phone natively (aarch64-linux), fetching from cache.nixos.org and homeserver.
# Requires: phone booted with minimal, tailscale connected to homeserver.
sync-to-phone:
	adb forward tcp:2222 tcp:22
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		-e 'ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null' \
		. root@localhost:/root/phoneputer/

rebuild-full-native: sync-to-phone
	ssh $(SSH_OPTS) root@localhost \
		'systemctl reset-failed nixos-rebuild-full 2>/dev/null; \
		 systemd-run --unit=nixos-rebuild-full --working-directory=/root/phoneputer \
		 bash -c "/run/current-system/sw/bin/nixos-rebuild switch --flake .#phoneputer-full-native --impure -L --builders \"\" --option sandbox false >/tmp/nixos-rebuild.log 2>&1"'
	@echo "Build started. Follow with: make rebuild-full-log"

# Build boot.img natively on phone (aarch64), detached. Kernel compile takes 1-3h first time.
# Workflow: build-native-boot → write-native-boot (dd to boot_a, no EDL) → reboot → rebuild-full-native
build-native-boot: sync-to-phone
	ssh $(SSH_OPTS) root@localhost \
		'systemctl reset-failed nixos-build-bootimg 2>/dev/null; \
		 systemd-run --unit=nixos-build-bootimg --working-directory=/root/phoneputer \
		 bash -c "/run/current-system/sw/bin/nix build --impure --option sandbox false --builders \"\" \
		   .#nixosConfigurations.phoneputer-full-native.config.mobile.outputs.android.android-bootimg \
		   --out-link results/result-bootimg >/tmp/nixos-bootimg.log 2>&1"'
	@echo "Boot.img build started. Follow: make build-native-boot-log"

build-native-boot-log:
	ssh $(SSH_OPTS) root@localhost 'tail -f /tmp/nixos-bootimg.log'

# Copy completed native boot.img from phone to laptop (for EDL flash or backup).
fetch-native-boot: | $(RESULTS)
	@BOOT=$$(ssh $(SSH_OPTS) root@localhost 'readlink -f /root/phoneputer/results/result-bootimg 2>/dev/null') && \
	[ -n "$$BOOT" ] || { echo "ERROR: no result-bootimg — run build-native-boot first"; exit 1; }; \
	NIX_SSHOPTS="$(SSH_OPTS)" nix copy --from ssh://root@localhost $$BOOT && \
	ln -sf $$BOOT $(RESULTS)/result-boot-full && \
	echo "Fetched: $$BOOT"

# Flash native boot.img to boot_a directly on phone (no EDL needed, phone must be running NixOS).
write-native-boot:
	@ssh $(SSH_OPTS) root@localhost \
		'BOOT=$$(readlink -f /root/phoneputer/results/result-bootimg 2>/dev/null) && \
		[ -n "$$BOOT" ] || { echo "ERROR: no result-bootimg — run build-native-boot first"; exit 1; }; \
		dd if=$$BOOT/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && echo "boot_a updated"'
	@echo "Done. Reboot: adb shell reboot"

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
	ssh $(SSH_OPTS) root@localhost 'tail -f /tmp/nixos-rebuild.log'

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
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 --option extra-platforms "" \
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
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' --exclude='result' \
		--exclude='*.img' --exclude='*.xml' \
		. $(HOMESERVER):$(HOMESERVER_DIR)/
	ssh $(HOMESERVER) \
		'cd $(HOMESERVER_DIR) && nix build --impure --keep-going \
		 --option extra-platforms "" \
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
