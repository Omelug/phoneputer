{ lib, pkgs, ... }:
{
  # btrfs primary superblock is always at byte 65536 (64KB = LBA 16 with 4096-byte sectors).
  # ABL writes GPT to LBA 0–5 (20KB) of userdata on every Android boot.img boot —
  # ext4 superblock at byte 1024 (LBA 0) is in that range; btrfs is not.
  #
  # ponytail: lib.mkDefault (priority 1000) matches the outer priority of rootfs.nix so both
  # module definitions survive filterOverrides' in attrsOf merge. The inner lib.mkForce
  # then beats rootfs.nix's undecorated "ext4" (default priority 100) for filesystem.
  mobile.generatedFilesystems.rootfs = lib.mkDefault {
    filesystem = lib.mkForce "btrfs";
  };

  fileSystems."/" = lib.mkForce {
    device = "/dev/disk/by-label/NIXOS_SYSTEM";
    fsType = "btrfs";
    options = [
        "subvol=@"
        "compress-force=zstd:1" # Fast compression (zstd:1 has minimal CPU overhead and speeds up UFS reads)
        "noatime"              # Essential! Disables access time logging, significantly reducing unnecessary writes
        "discard=async"        # Asynchronous TRIM for UFS storage (prevents I/O stalls caused by synchronous discard)
        "space_cache=v2"       # Faster free space management
    ];
  };

  # Add btrfs-progs alongside e2fsprogs in stage-1 for fsck.
  mobile.boot.stage-1.extraUtils = [
    { package = pkgs.btrfs-progs; }
  ];

  # growPartition triggers systemd-growfs at boot — disable for now.
  # btrfs can be resized online with: btrfs filesystem resize max /
  boot.growPartition = lib.mkForce false;
}
