# philips-spf4628

Tools to check, repair and possibly reuse the **Philips SPF4628** digital
photo frame from Linux.

## Check your frame

1. Switch the frame on and connect it to the PC with a USB data cable
   (if the frame asks, choose the PC / USB connection mode).
2. Run:

   ```bash
   git clone https://github.com/francescobianco/philips-spf4628 && cd philips-spf4628
   ./diagnose.sh          # asks for sudo
   ```

3. It shows its progress every 15 s and a summary at the end, and writes `logs/spf4628-<date>.log`.
   Open the repo with a coding agent (e.g. Claude Code) and ask it:
   *"analyse the latest log in logs/"*. `AGENTS.md` tells it how.

What the script does: it reads the frame's whole memory twice and saves a
backup image in `backups/`. It checks the filesystem, then writes one
16 MiB test file, reads it back and deletes it. Photos and firmware are
not touched. Options:
`--no-write` (read-only run), `--no-backup`, `--install-rule`.

**`backups/` contains your photos: it is git-ignored, do not publish it.**
The log only counts files by extension and has no file names.

## Plug it straight into the PC

On a cheap USB hub the frame can make the hub drop the other devices on it
(mouse lag, clicks lost; kernel log: `disabled by hub (EMI?)`). Use a port
on the PC itself.

## Ubuntu/Debian: frame not showing up as a disk

`usb_modeswitch` mistakes the frame (`1de1:1101`) for a Philips PicoPix
projector and detaches its storage driver. `./diagnose.sh --install-rule`
installs `udev/41-philips-spf4628-no-modeswitch.rules`, which stops that.

## Share your result

Pull requests with your `logs/*.log` are welcome: they help map hardware
revisions and common faults.
