{ lib, pkgs, ... }:
{
  # Switch rootfs from ext4 to btrfs.
  # btrfs primary superblock is always at byte 65536 (64KB = LBA 16 with 4096-byte sectors).
  # ABL writes GPT to LBA 0–5 (20KB) of userdata on every Android boot.img boot —
  # ext4 superblock at byte 1024 (LBA 0) is in that range; btrfs is not.
  mobile.generatedFilesystems.rootfs.filesystem = lib.mkForce "btrfs";

  fileSystems."/" = lib.mkForce {
    device = "/dev/disk/by-label/NIXOS_SYSTEM";
    fsType = "btrfs";
  };

  # btrfs-progs needed in stage-1 for fsck; keep e2fsprogs out of initrd.
  mobile.boot.stage-1.extraUtils = lib.mkForce [
    { package = pkgs.btrfs-progs; }
  ];

  # growPartition triggers systemd-growfs at boot — disable for now.
  # btrfs can be resized online with: btrfs filesystem resize max /
  boot.growPartition = lib.mkForce false;
}
