# Overrides Tasks::AutoResize#run to handle GPT-corrupted superblock+GDT.
#
# On OnePlus 6 (enchilada), ABL writes a full GPT (MBR + header + entries) to
# LBA 0-33 of userdata on every boot, corrupting:
#   - block 0, byte 1024: ext4 primary superblock (GPT entries start at LBA 2 = byte 1024)
#   - blocks 1-3+: Group Descriptor Table (GPT entries continue through these blocks)
#
# The correct repair sequence when e2fsck -fp fails twice:
#   Use e2fsck -b 32768 -fp: reads backup superblock (block 32768) and backup GDT
#   (block 32769+), repairs primary superblock and GDT automatically.
#
# Why NOT e2fsck -fy: -fy mid-run "trying backup blocks" path clears all inode/block
#   allocations when it switches to backup superblock — wipes all data.
# Why NOT dd to restore block 0: primary superblock is at byte 1024 of block 0, but
#   backup superblock is at byte 0 of block 32768 — dd bs=4096 copies to wrong offset.
# Why -b 32768 -fp: e2fsck with -b reads backup at its actual location, aligns correctly,
#   and -fp (preen) auto-repairs primary superblock+GDT from backup without wiping data.
class Tasks::AutoResize
  def run()
    if @type.match(/^ext[234]$/)
      Progress.exec_with_message("Verifying #{@device}...") do
        begin
          System.run_long_running("e2fsck", "-fp", @device)
        rescue System::CommandError
          # First failure: may be exit 1 (fixed minor issue) or exit 4 (corrupt).
          # Retry once — if exit 1, second run exits 0 and succeeds.
          begin
            System.run_long_running("e2fsck", "-fp", @device)
          rescue System::CommandError
            # Two failures: superblock+GDT corrupt (ABL wrote GPT to blocks 0-3).
            # Use backup superblock at block 32768 to repair primary.
            $logger.info("e2fsck -fp failed twice — repairing via backup superblock at 32768...")
            begin
              System.run_long_running("e2fsck", "-b", "32768", "-fp", @device)
            rescue System::CommandError
              $logger.warn("e2fsck -b 32768 -fp failed — proceeding to mount")
            end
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
