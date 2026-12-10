# Analysing a Philips SPF4628 diagnostic log

Instructions for a coding agent (Claude Code, Codex, ...) asked to check a
frame's state. `CLAUDE.md` points here.

## How the log is made

`make diagnose` (runs `scripts/diagnose.sh`, asks sudo) writes `logs/spf4628-<UTC>.log` line by line
while it runs; `logs/latest.log` points at the newest one. A run that is
still going has no SUMMARY yet: check `ps` for `diagnose.sh`/`dd` and the
`[HH:MM:SS]` progress lines before calling it stuck. Sections, in order:
HEADER, USB, LSUSB -v, KERNEL LOG, USB_MODESWITCH, STORAGE DRIVER,
DISK IDENTITY, READ TEST, FILESYSTEM CHECK BEFORE, CONTENT, WRITE TEST,
FILESYSTEM CHECK AFTER, KERNEL LOG DURING TESTS, SUMMARY, END.
A section is missing when the run stopped earlier (e.g. no disk found).
The SUMMARY block is `key=value` lines; start there, then read the
sections that explain it.

## Verdicts

| verdict | meaning | next step |
|---|---|---|
| NOT_DETECTED | no 1de1/21e7 device on USB | cable (data, not charge-only), frame switched on, choose PC mode on the frame menu, other port/hub |
| NO_STORAGE_DRIVER | frame seen, usb-storage could not bind | check KERNEL LOG; with `modeswitch_ran=yes` install the udev rule (`--install-rule`) and replug |
| DRIVER_BOUND_NO_DISK | driver bound, no `sdX` | INQUIRY failed: kernel log lines for the port; try another USB port, no hub |
| DISK_NO_MEDIUM | disk of size 0 | internal memory not ready or not seen by the frame's chip |
| READ_ERRORS | first full read had errors | worn or failing flash; the backup image holds what could be read (zero-filled where not) |
| READ_UNSTABLE | two full reads differ (`read_diff_chunks` > 0) | look at the pass 3 table: `different_again` > 0 means chunks that return random data (weak NAND or bad link); `same_as_pass2` only means the content changed once (the frame's firmware moved data). `diff_in_fat_area` > 0 is the dangerous case: metadata can break. Repeat with the frame plugged straight into the PC, no hub, before blaming the flash |
| NO_FILESYSTEM | readable but no filesystem | memory erased or corrupted; reformatting from the frame's own menu is the safe fix |
| WRITE_FAILED | test file not written or read back wrong | flash cannot hold new data reliably |
| WRITE_PROTECTED | kernel sees the device as read-only | firmware protects the memory |
| FS_ERRORS | fsck -n found problems | `fsck.vfat -a` on a copy of the image first, then on the device |
| KERNEL_IO_ERRORS | tests passed but the kernel logged errors | read KERNEL LOG DURING TESTS |
| READ_OK_WRITE_NOT_TESTED | run with `--no-write`, reads fine | |
| HEALTHY | all checks passed | |

## Facts worth knowing

- The frame enumerates as `1de1:1101`, manufacturer `ARTEK`, product
  `UDISK` (Actions Microelectronics chip), USB 2.0 high speed (`usb_speed=480`).
- Ubuntu's usb_modeswitch has `1de1:1101` listed as the Philips PicoPix 1020
  projector. At plug-in it sends a vendor SCSI command and detaches
  usb-storage, so no disk appears. `modeswitch_ran=yes` with
  `rebind_done=yes` is this case. Fix: `udev/41-philips-spf4628-no-modeswitch.rules`.
- `read_mbs` well under ~5 MiB/s on a 480 Mbit/s link points at slow or
  worn flash, or a USB 1.1 path (`usb_speed=12`).
- Write test writes one 16 MiB file named `.spf4628-diag-test.bin` at the
  filesystem root and deletes it. If a log shows it still present, delete it.

## Known issues

- **Cheap USB hubs**: with the frame on a hub, other devices on that hub
  (mouse, keyboard) can be dropped by the kernel with
  `usb X-Y-portN: disabled by hub (EMI?), re-enabling...`, which feels
  like mouse lag. It started as soon as the frame was plugged in, before
  any test, and got more frequent during the full reads. Plug the frame
  straight into the PC. Those lines are about the other device, not the frame.
- **The firmware's own FAT is non-standard**: `fsck.vfat -n` always reports
  "no backup boot sector", "No FSINFO sector", an empty boot-sector
  label, and the kernel logs `Invalid FSINFO signature` at every mount.
  These come from the frame's formatter and are harmless. "FATs differ"
  and `Invalid '..' entry` in `/REMINDER` are real but small: both were
  the same before and after the write test, so the test did not cause them.

## Reference frame (first log, 2026-12-10)

`logs/spf4628-20261210T162435Z.log`: 1de1:1101 ARTEK/UDISK, SCSI
"Philips DPF NAND" rev 1.00, 1 923 072 000 bytes, FAT32 on the whole
disk (no partition table), label PhotoFrame, 32 reserved sectors, 2 FATs
of 3661 sectors. Reads at ~6.9 MiB/s, writes at ~2.1 MiB/s. Verdict:
READ_UNSTABLE (two passes differed; script version 2, no per-chunk detail
yet). The write test passed. The frame was on a hub that was dropping the mouse.
Second log `logs/spf4628-20261210T163802Z.log` (script v5, same frame,
same hub): 1 of 1834 chunks differed, chunk 1772 (data area, clusters
452714-452969, not allocated in the FAT). In the backup image (17:24) and
in pass 1 (17:42) it was all 0xFF; in pass 2 (~17:46) and pass 3 it held
other data. Nothing wrote to the disk in between and the frame logged no
USB error. So the device changed a logical block on its own: an FTL /
NAND controller fault, not a link problem. Here it hit free space; on a
photo or the FAT it gives the glitches the owner saw.
When comparing chunks with an older backup, use
`dd if=IMAGE bs=1M skip=N count=1 | md5sum` (an all-0xFF MiB has md5
2fdd6851b32ae931637d4845c037b550).

Owner's report: the frame was taken off display (no longer used to show
photos at home) because in normal use it showed
glitches and errors that looked like software faults; they suspected an
internal hardware fault. That fits unstable reads from the NAND.

## Rules for the agent

- Never ask the user to commit `backups/`: it holds their photos.
- Report the verdict, the evidence lines and one concrete next step.
- Compare with other logs in `logs/` (other people's frames) when useful:
  same `usb_id`, `disk_size_bytes`, `fs_type` mean same hardware revision.
