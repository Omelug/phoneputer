## NixOS minimal variant (phoneputer): SSH + USB tethering, no desktop.
## First-boot target — fast to build, SSH accessible immediately.

.PHONY: build deploy deploy-switch

build: | $(RESULTS)
	nix build --impure --max-jobs 0 \
		'.#nixosConfigurations.phoneputer.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

$(RESULT_MOBILE)/boot.img $(RESULT_MOBILE)/system.img:
	$(MAKE) build

deploy: | $(RESULTS)
	nix build --impure \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration boot"
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch: | $(RESULTS)
	nix build --impure --builders '' \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM)) && \
	NIX_SSHOPTS="-p 2222 -o StrictHostKeyChecking=no" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh -p 2222 -o StrictHostKeyChecking=no root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration switch"
