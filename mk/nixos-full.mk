## NixOS Phosh variant (phoneputer-phosh): full mobile desktop.

.PHONY: build-phosh build-phosh-boot deploy-phosh deploy-switch-phosh \
        rebuild-phosh-on-phone rebuild-phosh-detach rebuild-phosh-log rebuild-phosh-wifi

build-phosh: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer-phosh.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

build-phosh-boot: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer-phosh.config.mobile.outputs.android.android-bootimg' \
		--out-link $(RESULTS)/result-boot-phosh \
		-L
	ln -sf $(CURDIR)/$(RESULTS)/result-boot-phosh $(NIXOS_BOOT_IMG)

deploy-phosh: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_PHOSH)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_PHOSH)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"
	@printf '\033[31mIf kernel changed: boot.img in boot_a is STALE. Run: make flash-boot (EDL required)\033[0m\n'

deploy-switch-phosh: | $(RESULTS)
	nix build --impure '.#nixosConfigurations.phoneputer-phosh.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM_PHOSH)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM_PHOSH)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"

# Builds and activates phosh directly on the phone (native aarch64 + ccache).
rebuild-phosh-on-phone:
	adb forward tcp:2222 tcp:22
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	ssh -t -p 2222 -o StrictHostKeyChecking=no root@localhost \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild boot --flake .#phoneputer-phosh --builders "" --impure -L'
	@printf '\033[33mRun: adb shell reboot   (then make flash-boot if kernel changed)\033[0m\n'

rebuild-phosh-detach:
	tar -czf - --exclude='.git' --exclude='.claude' --exclude='external' --exclude='mobile-nixos' --exclude='results' --exclude='*.img' --exclude='*.xml' . \
		| adb shell 'mkdir -p /root/phoneputer && cd /root/phoneputer && tar -xzf -'
	adb shell 'systemd-run --unit=nixos-rebuild-phosh --working-directory=/root/phoneputer \
		nixos-rebuild switch --flake .#phoneputer-phosh --builders "" --impure -L'
	@echo "Build started. Follow with: make rebuild-phosh-log"
	@printf '\033[31mIf kernel changed: boot.img in boot_a is STALE after build. Run: make flash-boot (EDL required)\033[0m\n'

rebuild-phosh-log:
	adb shell 'journalctl -fu nixos-rebuild-phosh'

rebuild-phosh-wifi:
	@[ -n "$(PHONE_IP)" ] || (echo "ERROR: set PHONE_IP — e.g. make rebuild-phosh-wifi PHONE_IP=192.168.1.x"; exit 1)
	rsync -a --delete \
		--exclude='.git' --exclude='.claude' --exclude='external' \
		--exclude='mobile-nixos' --exclude='results' \
		--exclude='*.img' --exclude='*.xml' \
		. root@$(PHONE_IP):/root/phoneputer/
	ssh -t root@$(PHONE_IP) \
		'cd /root/phoneputer && systemd-inhibit --what=sleep:idle --who=nixos-rebuild --why="NixOS rebuild" nixos-rebuild switch --flake .#phoneputer-phosh --builders "" --impure -L'
