## phoneputer — top-level build coordination.
## Subsystems: mk/nixos-base.mk, mk/nixos-minimal.mk, mk/nixos-full-kernel.mk, mk/nixos-full.mk, mk/oxygenos.mk

RESULTS   := results
PHONE_IP  ?=
SSH_OPTS  := -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null

-include mk/oxygenos.mk
include mk/nixos-base.mk
include mk/nixos-minimal.mk
include mk/nixos-full-kernel.mk
include mk/nixos-full.mk

## Help #########################################################################

.PHONY: help
help:
	@echo "Setup (run once, only needed for edl-restore):"
	@echo "  make setup    - clone oppo_decrypt + edl at pinned commits, create venv"
	@echo "  make decrypt  - download OxygenOS zip, extract + decrypt OPS"
	@echo ""
	@echo "Build + flash (EDL, initial only):"
	@echo "  make build-full-kernel  - build nixos-full-kernel fastboot images (system.img + boot.img)"
	@echo "  make build-minimal      - build minimal kernel (stripped, SSH only, faster build)"
	@echo "  make flash-firmware-oos - flash OxygenOS firmware (xbl/abl/aop/tz/modem...)"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-system   - flash userdata via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-boot     - flash boot.img to boot_a+boot_b via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo ""
	@echo "Deploy (after first boot — no EDL needed):"
	@echo "  make deploy-full-kernel    - cross-compile full-kernel + push to phone via ADB"
	@echo "  make build-full-kernel-on-homeserver - build system toplevel only (no fastboot images)"
	@echo "  make deploy-full-on-homeserver - build nixos-full (Phosh) on homeserver, deploy via ADB"
	@echo ""
	@echo "Native build on phone (after full-kernel deployed):"
	@echo "  make sync-to-phone         - rsync flake repo to phone"
	@echo "  make rebuild-full-native   - nixos-rebuild switch .#nixos-full-native on phone"
	@echo "  make rebuild-full-log-f    - follow build log"
	@echo ""
	@echo "Utilities:"
	@echo "  make ssh              - ADB forward + SSH into phone"
	@echo "  make udev             - EDL udev rule (run after each laptop reboot)"
	@echo "  make usb-internet     - share laptop internet to phone via USB"
	@echo "  make init-results     - migrate existing build outputs to results/"
	@echo "  make edl-restore      - restore OxygenOS bootloader via EDL"
	@echo "  Free space: ssh phone 'nix-collect-garbage -d'"
