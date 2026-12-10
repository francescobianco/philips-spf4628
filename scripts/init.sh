#!/usr/bin/env bash
# Prepares this PC for working on the Philips SPF4628 frame (make init).
# Run it as your normal user: it asks sudo only for the steps that need it.
#   1. installs the tools: sg3-utils (vendor SCSI commands), python3-usb
#      (raw USB), dosfstools (fsck.vfat), usbutils (lsusb);
#   2. installs the udev rules from udev/:
#      41-...  stops usb_modeswitch from grabbing the frame,
#      70-...  gives your user direct access to the frame (vendor 1de1);
#   3. applies them to the frame if it is connected now;
#   4. checks that your user can open the frame without sudo.
set -eu
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PKGS="sg3-utils python3-usb dosfstools usbutils"
ok() { printf '  OK   %s\n' "$*"; }
ko() { printf '  FAIL %s\n' "$*"; FAILED=1; }
FAILED=0

[ "$(id -u)" = 0 ] && { echo "Run make init as your normal user, not root: it uses sudo where needed."; exit 1; }

echo "== 1. packages: $PKGS"
missing=$(for p in $PKGS; do dpkg -s "$p" >/dev/null 2>&1 || echo "$p"; done)
if [ -n "$missing" ]; then sudo apt-get install -y $missing; else ok "already installed"; fi

echo "== 2. udev rules"
for r in "$REPO_DIR"/udev/*.rules; do
    if cmp -s "$r" "/etc/udev/rules.d/$(basename "$r")"; then ok "$(basename "$r") already installed"
    else sudo install -m 644 "$r" /etc/udev/rules.d/ && ok "installed $(basename "$r")"; fi
done
sudo udevadm control --reload

echo "== 3. frame"
FRAME=""
for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] && [ "$(cat "$d/idVendor")" = 1de1 ] && FRAME=$(readlink -f "$d") && break
done
if [ -z "$FRAME" ]; then
    echo "  frame not connected: rules will apply when you plug it in. Run make init again then to check access."
    exit 0
fi
echo "  found $(cat "$FRAME/idVendor"):$(cat "$FRAME/idProduct") at $(basename "$FRAME")"
# The frame's USB node, plus its SCSI generic and disk nodes (found by
# their sysfs path, which lies under the frame's USB device).
NODES=("$FRAME")
for s in /sys/class/scsi_generic/* /sys/block/sd*; do
    [ -e "$s" ] || continue
    case "$(readlink -f "$s")" in "$FRAME"/*) NODES+=("$(readlink -f "$s")") ;; esac
done
sudo udevadm trigger --action=change "${NODES[@]}"
sudo udevadm settle

echo "== 4. access check (as $(id -un), no sudo)"
dev="/dev/bus/usb/$(printf %03d "$(cat "$FRAME/busnum")")/$(printf %03d "$(cat "$FRAME/devnum")")"
[ -w "$dev" ] && ok "USB device $dev" || ko "USB device $dev not writable"
for n in "${NODES[@]:1}"; do
    node="/dev/$(basename "$n")"
    model=$(cat "$n/device/model" 2>/dev/null | sed 's/ *$//')
    [ -r "$node" ] && [ -w "$node" ] && ok "$node ($model)" || ko "$node ($model) not accessible"
done
for t in sg_raw sg_inq lsusb fsck.vfat; do command -v "$t" >/dev/null && ok "tool $t" || ko "tool $t missing"; done
python3 -I -c 'import usb.core' 2>/dev/null && ok "python3 usb module" || ko "python3 usb module missing"
echo
[ "$FAILED" = 0 ] && echo "Ready: the frame can be used without sudo." || { echo "Some checks failed (see above). Unplug and replug the frame, then run make init again."; exit 1; }
