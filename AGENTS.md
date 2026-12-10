# Analysing a Philips SPF4628 diagnostic log

Instructions for a coding agent (Claude Code, Codex, ...) asked to check a
frame's state. `CLAUDE.md` points here.

## How the log is made

`./diagnose.sh` (asks sudo) writes `logs/spf4628-<UTC>.log` line by line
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
| READ_UNSTABLE | two full reads differ | flaky flash or USB link; repeat on another port before blaming the flash |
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

## Rules for the agent

- Never ask the user to commit `backups/`: it holds their photos.
- Report the verdict, the evidence lines and one concrete next step.
- Compare with other logs in `logs/` (other people's frames) when useful:
  same `usb_id`, `disk_size_bytes`, `fs_type` mean same hardware revision.
