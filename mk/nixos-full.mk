## NixOS full variant (phoneputer-full): Phosh mobile desktop.

.PHONY: build-full build-full-boot flash-full deploy-full deploy-full-kernel deploy-switch-full \
        rebuild-full-on-phone rebuild-full-detach rebuild-full-log rebuild-full-wifi \
        dependency-graph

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
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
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
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot" && \
	scp -P 2222 -o StrictHostKeyChecking=no $$BOOT/boot.img root@localhost:/tmp/boot.img && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"dd if=/tmp/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M && rm /tmp/boot.img"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch-full: | $(RESULTS)
	nix build --impure --max-jobs 0 --keep-going '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates full config directly on the phone (native aarch64 + ccache).
rebuild-full-on-phone:
	adb forward tcp:2222 tcp:22
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost "date -s '$(shell date -u "+%Y-%m-%d %H:%M:%S")'"
	@sudo cat /etc/nix/builder-key | ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /etc/nix && cat > /etc/nix/builder-key && chmod 600 /etc/nix/builder-key' \
		|| echo "Warning: builder-key copy failed (continuing)"
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	# Pre-copy kernel source from laptop to phone: fixed-output fetches always run locally in Nix,
	# so the phone must download the kernel tarball itself — pre-copy avoids mirror reachability issues.
	@KSRC=$$(nix build --impure --no-link --print-out-paths \
		'.#nixosConfigurations.phoneputer-full.config.boot.kernelPackages.kernel.src' 2>/dev/null) && \
		[ -n "$$KSRC" ] && \
		NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$KSRC \
		|| echo "Warning: kernel source pre-copy skipped (continuing)"
	ssh -t -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild boot --flake .#phoneputer-full --impure --option sandbox false --option max-jobs 4 -L'
	@printf '\033[33mRun: adb shell reboot   (then make flash-boot if kernel changed)\033[0m\n'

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

dependency-graph: | $(RESULTS)
	@[ -L $(RESULT_SYSTEM_FULL) ] || { \
	  echo "Building phoneputer-full system (needed for graph)..."; \
	  nix build --impure --max-jobs 0 --keep-going \
	    '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
	    --out-link $(RESULT_SYSTEM_FULL) -L; }
	nix run nixpkgs#nix-visualize -- $$(readlink -f $(RESULT_SYSTEM_FULL)) \
	  --output $(RESULTS)/dependency-graph.png
	@echo "Graph: $(RESULTS)/dependency-graph.png"
