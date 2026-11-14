## NixOS full variant (phoneputer-full): Phosh mobile desktop.

.PHONY: build-full build-full-boot deploy-full deploy-switch-full \
        rebuild-full-on-phone rebuild-full-detach rebuild-full-log rebuild-full-wifi

build-full: | $(RESULTS)
	nix build --impure --max-jobs auto \
		'.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

build-full-boot: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer-full.config.mobile.outputs.android.android-bootimg' \
		--out-link $(RESULTS)/result-boot-full \
		-L
	ln -sf $(CURDIR)/$(RESULTS)/result-boot-full $(NIXOS_BOOT_IMG)

deploy-full: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"
	@printf '\033[31mIf kernel changed: boot.img in boot_a is STALE. Run: make flash-boot (EDL required)\033[0m\n'

deploy-switch-full: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-full.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_FULL)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_FULL)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates full config directly on the phone (native aarch64 + ccache).
rebuild-full-on-phone:
	adb forward tcp:2222 tcp:22
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	ssh -t -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild boot --flake .#phoneputer-full --builders "" --impure -L'
	@printf '\033[33mRun: adb shell reboot   (then make flash-boot if kernel changed)\033[0m\n'

rebuild-full-detach:
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| adb shell 'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	adb shell 'systemd-run --unit=nixos-rebuild-full --working-directory=/root/phoneputer \
		nixos-rebuild switch --flake .#phoneputer-full --builders "" --impure -L'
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
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild switch --flake .#phoneputer-full --builders "" --impure -L'
