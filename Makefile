## phoneputer — top-level build coordination.
## Subsystems: mk/nixos-base.mk, mk/nixos-minimal.mk, mk/nixos-bootstrap.mk, mk/nixos-full.mk, mk/oxygenos.mk

RESULTS   := results
PHONE_IP  ?=
SSH_OPTS  := -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null

-include mk/oxygenos.mk
include mk/nixos-base.mk
include mk/nixos-minimal.mk
include mk/nixos-bootstrap.mk
include mk/nixos-full.mk

## Help #########################################################################

.PHONY: help
help:
	@echo "Setup (run once, only needed for edl-restore):"
	@echo "  make setup    - clone oppo_decrypt + edl at pinned commits, create venv"
	@echo "  make decrypt  - download OxygenOS zip, extract + decrypt OPS"
	@echo ""
	@echo "Build + flash (EDL, initial only):"
	@echo "  make build          - build NixOS minimal (SSH only, fast)"
	@echo "  make build-full     - build phoneputer-full (Phosh)"
	@echo "  make flash-firmware-oos - flash OxygenOS firmware (xbl/abl/aop/tz/modem...)"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-system   - flash userdata via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo "  make flash-boot     - flash boot.img to boot_a+boot_b via EDL"
	@echo "    then: adb reboot edl  (second terminal, within 2 seconds)"
	@echo ""
	@echo "Build on homeserver (phone not needed during compile):"
	@echo "  make build-full-on-homeserver  - build fastboot images on homeserver, copy result to laptop"
	@echo "    then: make flash-full or deploy-full as usual"
	@echo "  make deploy-full-on-homeserver - build system on homeserver, deploy to phone via ADB"
	@echo ""
	@echo "Deploy (after first boot — no EDL needed):"
	@echo "  make deploy-phosh          - phosh: build + push + activate on next reboot"
	@echo "  make deploy-switch-phosh   - phosh: build + push + activate immediately"
	@echo "  make rebuild-phosh-on-phone - build natively on phone via ADB (interactive)"
	@echo "  make rebuild-phosh-detach   - build detached (safe to disconnect laptop)"
	@echo "  make rebuild-phosh-log      - follow detached build log"
	@echo "  make rebuild-phosh-wifi     - build on phone via WiFi (PHONE_IP=x.x.x.x)"
	@echo "  make deploy / deploy-switch - minimal config variants"
	@echo ""
	@echo "Utilities:"
	@echo "  make ssh              - ADB forward + SSH into phone"
	@echo "  make udev             - EDL udev rule (run after each laptop reboot)"
	@echo "  make usb-internet     - share laptop internet to phone via USB"
	@echo "  make init-results     - migrate existing build outputs to results/"
	@echo "  make edl-restore      - restore OxygenOS bootloader via EDL"
	@echo "  Free space: ssh phone 'nix-collect-garbage -d'"
