# Overrides Tasks::AutoResize#run to handle GPT-corrupted GDT.
#
# On OnePlus 6 (enchilada), ABL writes a GPT header to LBA 1 of userdata on
# every boot, overwriting the ext4 Group Descriptor Table (GDT) at block 1.
#
# The correct repair sequence when e2fsck -fp fails twice:
#   1. Restore the primary GDT (block 1) from the backup GDT (block 32769)
#      using dd — before e2fsck sees the corrupt GDT.
#   2. Run e2fsck -fy with the now-correct GDT so it repairs without data loss.
#
# Why NOT e2fsck -b 32768: the backup superblock predates populateCommands and
# would "repair" the filesystem to its empty mkfs.ext4 state.
# Why NOT e2fsck -fy alone: e2fsck still reads the corrupt GDT first, then
# during multi-pass repair it reinitialises bitmaps based on garbage GDT
# values, effectively clearing all inode/block allocations.
# Why dd block 32769 → 1: the backup GDT at 32769 is an exact copy of the
# original primary GDT (same block bitmap/inode bitmap/inode table offsets),
# untouched by ABL. Restoring it before e2fsck lets e2fsck find the correct
# bitmaps and inode table, and only fix genuine inconsistencies.
# 16 blocks covers GDT for up to ~1600 block groups (>200 GB @ 4096-byte blocks).
class Tasks::AutoResize
  def run()
    if @type.match(/^ext[234]$/)
      Progress.exec_with_message("Verifying #{@device}...") do
        begin
          System.run_long_running("e2fsck", "-fp", @device)
        rescue System::CommandError
          # First failure: may be exit 1 (fixed minor issue) or exit 4 (corrupt GDT).
          # Retry once — if exit 1, second run exits 0 and succeeds.
          begin
            System.run_long_running("e2fsck", "-fp", @device)
          rescue System::CommandError
            # Two failures: GDT is genuinely corrupt (ABL wrote GPT to block 1).
            # Step 1: restore primary GDT from backup before e2fsck touches anything.
            $logger.info("e2fsck -fp failed twice — restoring GDT block 1 from backup at 32769...")
            System.run("/bin/sh", "-c",
              "dd if=#{@device.shellescape} of=#{@device.shellescape} bs=4096 skip=32769 seek=1 count=16"
            )
            # Step 2: e2fsck with correct GDT — now repairs only real inconsistencies.
            $logger.info("GDT restored — running e2fsck -fy...")
            System.run("/bin/sh", "-c",
              "e2fsck -fy #{@device.shellescape}; s=$?; [ $s -le 2 ] && exit 0 || exit $s"
            )
          end
        end
      end

      if needs_resize?
        log("Resizing #{@device}...")
        Progress.exec_with_message("Resizing #{@device}...") do
          System.run_long_running("resize2fs", "-f", @device)
        end
      else
        log("No need to resize #{@device}...")
      end
    else
      $logger.warn("Cannot resize #{@type}... filesystem left untouched.")
    end
  end
end
