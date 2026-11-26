## NixOS minimal variant (phoneputer): SSH + USB tethering, no desktop.
## First-boot target — fast to build, SSH accessible immediately.

.PHONY: build deploy deploy-switch build-minimal

build: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	nix build --impure --max-jobs auto --keep-going \
		'.#nixosConfigurations.phoneputer.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

$(RESULT_MOBILE)/boot.img $(RESULT_MOBILE)/system.img:
	$(MAKE) build

define _do_deploy
	nix build --impure --keep-going \
		'.#nixosConfigurations.phoneputer.config.system.build.toplevel' \
		--out-link $(RESULT_SYSTEM)
	adb forward tcp:2222 tcp:22
	@SYSTEM=$$(readlink -f $(RESULT_SYSTEM)) && \
	NIX_SSHOPTS="$(SSH_OPTS)" nix copy --to ssh://root@localhost $$SYSTEM && \
	ssh $(SSH_OPTS) root@localhost \
		"nix-env -p /nix/var/nix/profiles/system --set $$SYSTEM && $$SYSTEM/bin/switch-to-configuration $(1)"
endef

build-minimal: | $(RESULTS)
	@git diff --cached --quiet || git commit -m "auto: pre-build staged changes"
	nix build --impure --max-jobs auto --keep-going \
		'.#nixosConfigurations.phoneputer-minimal.config.mobile.outputs.android.android-fastboot-images' \
		--out-link $(RESULT_MOBILE) \
		-L

deploy: | $(RESULTS)
	$(call _do_deploy,boot)
	@echo "Done. Reboot to apply: adb shell 'echo b > /proc/sysrq-trigger'"

deploy-switch: | $(RESULTS)
	$(call _do_deploy,switch)
