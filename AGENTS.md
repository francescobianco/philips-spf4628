# Analysing a Philips SPF4628 diagnostic log

> Project goal: the frame's NAND is worn and unstable, so the stock firmware
> is unusable. We aim to **patch the firmware to handle the broken NAND**
> (bad-block map / dummy data). Full story and plan: `DIARY.md`.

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
452714-452969, not allocated in the FAT). Read again later, the chunk is
all 0xFF except **one byte, 0xF7 at offset 0x0d306a**: a single bit
flipped 1->0 in an erased block. Controllers usually skip ECC on erased
pages, and the disk had just been read in full several times (read
disturb). This is a sign of aged MLC NAND, NOT proof that written data
(photos, FAT) gets corrupted: written pages are ECC-protected. Where the
first log's differences were is unknown (no per-chunk data in v2).
When comparing chunks with an older backup, use
`dd if=IMAGE bs=1M skip=N count=1 | md5sum` (an all-0xFF MiB has md5
2fdd6851b32ae931637d4845c037b550).

Owner's report: the frame was taken off display (no longer used to show
photos at home) because in normal use it showed
glitches and errors that looked like software faults; they suspected an
internal hardware fault. That fits unstable reads from the NAND.

## Vendor commands: what is known (2026-12-10)

`scripts/probe.sh` sends CDBs one at a time and stops if the frame changes
USB ID or stops answering; logs go to `logs/probe-*.log`.

- SCSI stack is minimal: standard INQUIRY only (EVPD ignored, no VPD, no
  serial), READ CAPACITY ok, REPORT LUNS -> Illegal Request / Invalid
  command operation code. That sense is the oracle for "unknown opcode".
- Two LUNs: 0 = "DPF NAND" (1 923 072 000 bytes), 1 = "DPF SD/MMC/XD"
  (card slot; Not Ready with no card).
- Opcode 0xFF with sub-commands 00-0f, 80, ff (the libam7xxx / PicoPix
  display-mode switch is `ff 02`): all Invalid command operation code.
  This firmware has no AM7xxx USB display mode under 0xFF.
- Vendor range 0xC0-0xFE scanned (zeroed CDB, 2026-12-10 evening, remote):
  every opcode answers Invalid opcode except three:
  - **0xCC** returns 9 bytes. NAND returns ASCII `1de1:1101`; the empty SD
    LUN returns nine zero bytes. Both complete with Good.
  - **0xCB** returns 2 bytes. NAND returns `ff 00`; the empty SD LUN
    returns `00 00`. The meaning of the bytes is unknown.
  - **0xEE** returns Good with no payload on NAND and Not Ready / Medium
    not present on empty SD. Its purpose is unknown.
  The tested single-byte variations of CB/CC did not change the NAND replies.
  Sent with no data phase, 0xCB/0xCC make the device stall: usb-storage
  logs DID_ERROR and resets the device (it recovers by itself; the kernel
  may log I/O errors from the partition re-scan during the reset). Always
  send them with `--in 512`.

- **The vendor opcodes are Actions' ADFU-over-mass-storage protocol**
  (AM7X SDK), matched byte for byte against `g_file_storage.ko` of the
  official PicoPix PPX2340 firmware: see `firmware/PROTOCOLLO.md`. `AF`
  (GETSYSINFO, read-only) answered on the frame: firmware version
  `1777.0000`, boot family `F648`, 3 756 000 exposed sectors out of
  3 907 584 (~74 MiB hidden firmware area). **Never send `b0` with
  sub-command 0 (CDB[9..10]=0) by accident: on this frame (`FSG.DRV`) it flushes the NAND and
  reboots the frame; sub 6/7 rewrite the boot loader; sub 8/9 write the firmware area
  (see `firmware/PROTOCOLLO.md`, "Scrittura via USB").**

- **Firmware dumped (2026-12-10):** `scripts/dump-firmware.sh` reads the
  hidden area via ADFU B0 0b/0a (32 sectors per command max), and
  `scripts/firmware-assemble.py` rebuilds a checksum-verified image from the
  three on-NAND copies. It is not Linux: the Actions DRV/APP module system with 69 files,
  MIPS LE. Reads return wrong data silently ~1 in 1000 sectors (142 of
  151 584 differed between two dumps): always verify per-file checksums.

## Next steps (resume here)

1. Insert a known readable SD card. Confirm its capacity with
   `scripts/probe.sh --lun sd --in 8 25000000000000000000`, then repeat
   `scripts/probe.sh --lun sd --in 512 cb cc`. Compare with the paired
   logs ending in 195913Z (empty SD) and 195923Z (NAND). This isolates card
   presence on the same LUN. Philips PCSW200/00 is a candidate for a passive
   USB capture; compatibility and its use of vendor commands remain open.
2. Record USB identity if a recovery mode is found. The Linaro tool targets
   Bubblegum96 (10d6:10d6); SPF4628 recovery protocol is unverified.
3. Open the frame: read the SoC marking, find UART pads (115200 8N1 on
   related Actions Micro chips; owner has a CH340 adapter).
4. Try an SD card with photos: if the frame runs fine from the card, the
   NAND is the weak part.

Firmware hunt (2026-12-10): the SPF4628 upgrades from an SD card (file in
the card's root, power on, confirm "Yes"; manual). Philips' PRX asset API
(`https://www.philips.co.uk/prx/product/B2C/en_GB/CONSUMER/products/SPF4628_12.assets`)
lists only manuals and leaflets for SPF4608/4610/4628: no firmware. Next:
Internet Archive CDX for `download.p4c.philips.com/files/s/spf46*` (it was
offline that evening). Any original found goes in `firmware/MANIFEST.md`
(hash) and the encrypted vault (private repo
github.com/francescobianco/philips-spf4628-vault), never in this public repo.
READ CAPACITY(10) returned last LBA 3755999, 512 bytes per block.
READ(10) returned 512 bytes at both ends of that range (logs ending in
195841Z and 195855Z). Sector zero matched the backup. The earlier six
boundary probes had zero transfer length and in-range LBAs. Behavior
outside the advertised range is unknown.

References: libam7xxx (Ubuntu packages libam7xxx0.1-doc include full
source in HTML), https://github.com/gipi/teardown/blob/master/MiraScreen/README.md,
https://github.com/96boards-bubblegum/linaro-adfu-tool

## Rules for the agent

- Never ask the user to commit `backups/`: it holds their photos.
- Report the verdict, the evidence lines and one concrete next step.
- Compare with other logs in `logs/` (other people's frames) when useful:
  same `usb_id`, `disk_size_bytes`, `fs_type` mean same hardware revision.
