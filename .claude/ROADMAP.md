## Zbývá

- **telefon jako Nix builder** — po zprovoznění USB tethering přidat `root@10.66.0.2` do `/etc/nix/nix.conf` builders na laptopu (nativní aarch64, ccache nakonfigurováno v phosh.nix); stejný postup jako Pi builder na `pi@10.0.0.2`
- **btrfs rootfs** — patch mobile-nixos image builderu pro btrfs místo ext4; superblock na 64KB (mimo LBA 1 kam ABL píše), U-Boot btrfs podporuje (`CONFIG_FS_BTRFS=y`); trvalé řešení ext4 korupce
- **U-Boot ext4 "invalid extend blk"** — zjistit přesnou příčinu (`tune2fs -l` na jedoucím telefonu), možné příčiny: ext4 64bit feature, metadata_csum_seed, zbytková korupce po e2fsck

- **passcode** — dconf `lock-enabled=false` je v databázi, ale Phosh stále zobrazuje zámek; řešení: prázdné heslo nebo PAM bypass
- **kernel/sdm845-minimal.config** — po úspěšném buildu vytáhnout `.config` z Pi (`find /nix/store -name '.config' -path '*linux*' ...`), zakázat display/camera/audio/modem skupiny, uložit jako statický config a použít v `kernel-ccache.nix` místo mobile-nixos dynamického defconfig
- **doc/flash.md update** — dokumentuje starý U-Boot přístup, přepsat pro Android boot.img cestu
