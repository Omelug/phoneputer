# Overrides Tasks::AutoResize#run to handle GPT-corrupted GDT.
#
# On OnePlus 6 (enchilada), ABL may restore a GPT header to block 1 of
# userdata, overwriting the ext4 GDT. e2fsck -fp exits 4 (UNEXPECTED
# INCONSISTENCY) in this case because preen mode cannot recreate the
# resize_inode from a corrupt GDT.
#
# IMPORTANT: e2fsck exit 1 ("errors corrected") is NOT corruption — it is
# normal on first boot (e.g. "Padding at end of inode bitmap"). The original
# auto_resize.rb handles this correctly by retrying once. We only fall back
# to the backup-superblock repair (e2fsck -b 32768 -fy) when e2fsck -fp
# fails TWICE, which means the primary GDT is genuinely corrupted.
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
            # Still failing after two tries: GDT is genuinely corrupt.
            # Use backup superblock at block 32768 to repair.
            $logger.info("e2fsck -fp failed twice, repairing from backup superblock...")
            # e2fsck exits 1 = "errors corrected"; normalise 0-2 → 0 via shell.
            System.run("/bin/sh", "-c",
              "e2fsck -b 32768 -fy #{@device.shellescape}; s=$?; [ $s -le 2 ] && exit 0 || exit $s"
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
