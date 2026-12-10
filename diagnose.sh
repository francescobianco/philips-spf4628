#!/usr/bin/env bash
# Philips SPF4628 photo frame - diagnostic report with read/write tests.
#
# Runs as root (re-launches itself with sudo). What it does, in order:
#   1. finds the frame on USB and records its descriptors and kernel log;
#   2. if usb_modeswitch left the frame without a storage driver, binds
#      usb-storage again (temporary, nothing is installed unless asked);
#   3. reads the whole internal memory twice: the first pass is saved as a
#      backup image in backups/, the second is compared with it;
#   4. checks the filesystem read-only (fsck -n);
#   5. write test: writes a random test file onto the frame's filesystem,
#      unmounts, remounts, reads it back, compares, deletes it, checks the
#      filesystem again. Only that one file is ever written: photos and
#      the frame's firmware are not touched;
#   6. collects any kernel I/O error seen during the tests.
#
# Output: logs/spf4628-<UTC timestamp>.log, fixed sections and a final
# SUMMARY block of key=value lines (see AGENTS.md for how to read it).
#
# Usage: ./diagnose.sh [--no-write] [--no-backup] [--install-rule]
#   --no-write      skip the write test (read-only run)
#   --no-backup     do not keep the backup image (the two reads still happen)
#   --install-rule  install udev/41-...rules so usb_modeswitch stops
#                   grabbing the frame at every plug-in

set -u
export LC_ALL=C

if [ "$(id -u)" != 0 ]; then
    echo "Root is needed for the read/write tests: asking sudo."
    exec sudo -- "$0" "$@"
fi

DO_WRITE=yes; DO_BACKUP=yes; DO_INSTALL_RULE=no
for a in "$@"; do
    case "$a" in
        --no-write) DO_WRITE=no ;;
        --no-backup) DO_BACKUP=no ;;
        --install-rule) DO_INSTALL_RULE=yes ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "unknown option: $a" >&2; exit 2 ;;
    esac
done

SCRIPT_VERSION="3"
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="$REPO_DIR/logs"
BACKUP_DIR="$REPO_DIR/backups"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$LOG_DIR/spf4628-$STAMP.log"
OVERRIDE_RULE="41-philips-spf4628-no-modeswitch.rules"
VENDORS="1de1 21e7"           # Actions Micro (frame), PicoPix target ID
MAX_IMAGE_BYTES=$((8*1024*1024*1024))   # no backup image above 8 GiB
TEST_BYTES=$((16*1024*1024))            # size of the write-test file
TEST_NAME=".spf4628-diag-test.bin"
WORK="$(mktemp -d /run/spf4628-diag.XXXXXX)"
MNT="$WORK/mnt"; mkdir -p "$MNT" "$LOG_DIR"
T0=$(date +%s)

declare -A S
S[rebind_done]=no; S[read_pass1]=skipped; S[read_errors]=0; S[read_mbs]=0
S[read_stable]=unknown; S[backup_file]=none; S[fs_type]=none; S[fs_device]=none
S[fsck_before]=skipped; S[fsck_after]=skipped; S[write_test]=skipped
S[write_mbs]=0; S[readback_mbs]=0; S[readback_match]=unknown; S[kernel_io_errors]=0
S[disk_size_bytes]=0; S[block_device]=none; S[storage_driver_bound]=no

section() { printf '\n===== %s ===== [%s]\n' "$1" "$(date +%T)"; }
# Prints the progress of a running dd every 15 s (dd writes it to $1).
progress_watch() {   # $1 dd stderr file, $2 total bytes, $3 label
    local start last pct el
    start=$(date +%s)
    while sleep 15; do
        last=$(tr '\r' '\n' < "$1" 2>/dev/null | grep -E '^[0-9]+ bytes' | tail -n1 | cut -d' ' -f1)
        [ -n "$last" ] || continue
        el=$(( $(date +%s) - start )); pct=$(( last * 100 / $2 ))
        printf '  [%s] %s: %s%% (%s / %s MiB, %s MiB/s, ~%s s left)\n' "$(date +%T)" "$3" "$pct" \
            $(( last / 1048576 )) $(( $2 / 1048576 )) $(( last / 1048576 / (el>0?el:1) )) \
            $(( last > 0 ? (($2 - last) * el / last) : 0 ))
    done
}
have() { command -v "$1" >/dev/null 2>&1; }
run() { printf '$ %s\n' "$*"; "$@" 2>&1; printf '[exit %s]\n' "$?"; }
now() { date +%s.%N; }
mbs() { awk -v b="$1" -v t="$2" 'BEGIN{ if (t<=0) t=0.001; printf "%.2f", b/1048576/t }'; }
kernel_log() {   # $1 = optional --since epoch
    if [ -n "${1:-}" ]; then journalctl -k --no-pager -o short-iso --since "@$1" 2>/dev/null \
        || dmesg -T 2>/dev/null
    else journalctl -k -b --no-pager -o short-iso 2>/dev/null || dmesg -T 2>/dev/null; fi
}
cleanup() {
    mountpoint -q "$MNT" && umount "$MNT"
    rm -rf "$WORK"
    [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$LOG_DIR" "$BACKUP_DIR" 2>/dev/null
}
trap cleanup EXIT

find_frame() {
    FRAME=""
    for d in /sys/bus/usb/devices/*; do
        [ -f "$d/idVendor" ] || continue
        for want in $VENDORS; do
            [ "$(cat "$d/idVendor")" = "$want" ] && FRAME="$d" && return 0
        done
    done
    return 1
}
storage_ifaces() {   # mass-storage interfaces of the frame
    for i in "$FRAME"/"$(basename "$FRAME")":*; do
        [ -d "$i" ] && [ "$(cat "$i/bInterfaceClass")" = 08 ] && echo "$i"
    done
}
find_block() {
    S[block_device]=none
    for i in $(storage_ifaces); do
        b=$(find "$i" -maxdepth 8 -path '*/block/sd*' -name 'sd*' 2>/dev/null \
            | xargs -r -n1 basename | grep -E '^sd[a-z]+$' | head -n1)
        [ -n "$b" ] && S[block_device]="/dev/$b" && return 0
    done
    return 1
}

main() {
section "HEADER"
echo "tool=philips-spf4628/diagnose.sh"
echo "script_version=$SCRIPT_VERSION"
echo "date_utc=$STAMP"
echo "kernel=$(uname -r) arch=$(uname -m)"
. /etc/os-release 2>/dev/null && echo "os=$PRETTY_NAME"
echo "options write=$DO_WRITE backup=$DO_BACKUP install_rule=$DO_INSTALL_RULE"
for t in lsusb usb_modeswitch lsblk blkid fdisk fsck.vfat sg_inq sg_readcap journalctl; do
    echo "tool_$t=$(have "$t" && echo yes || echo no)"
done

# ---------------------------------------------------------------- USB
section "USB"
if ! find_frame; then
    S[usb_present]=no
    echo "frame not detected on USB (cable, power, frame switched on, PC mode chosen on the frame?)"
    return
fi
S[usb_present]=yes
PORT=$(basename "$FRAME")
for f in idVendor idProduct bcdDevice manufacturer product serial speed version \
         bMaxPower bmAttributes busnum devnum power/runtime_status; do
    printf '%-22s %s\n' "$f" "$(cat "$FRAME/$f" 2>/dev/null || echo '-')"
done
S[usb_id]="$(cat "$FRAME/idVendor"):$(cat "$FRAME/idProduct")"
S[usb_manufacturer]=$(cat "$FRAME/manufacturer" 2>/dev/null || echo none)
S[usb_product]=$(cat "$FRAME/product" 2>/dev/null || echo none)
S[usb_speed]=$(cat "$FRAME/speed")
have lsusb && { section "LSUSB -v"; run lsusb -v -d "${S[usb_id]}"; }

section "KERNEL LOG (this boot, frame port $PORT)"
kernel_log | grep -E "usb ${PORT}[: ]|usb-storage ${PORT}|scsi host|sd[a-z]+[ :]|Attached SCSI|I/O error|EMI|over-current" \
    | grep -vE "LITEON|nvme" | tail -n 80

# ---------------------------------------------------------- modeswitch
section "USB_MODESWITCH"
S[modeswitch_rule_matches]=no; S[override_rule_installed]=no; S[modeswitch_ran]=no
grep -n 'idVendor}=="1de1"' /lib/udev/rules.d/40-usb_modeswitch.rules 2>/dev/null \
    && S[modeswitch_rule_matches]=yes
journalctl -b --no-pager -o short-iso 2>/dev/null | grep -i "usb_modeswitch" | tail -n 20
journalctl -b --no-pager 2>/dev/null | grep -q "switch device 1de1" && S[modeswitch_ran]=yes
if [ "$DO_INSTALL_RULE" = yes ]; then
    install -m 644 "$REPO_DIR/udev/$OVERRIDE_RULE" /etc/udev/rules.d/ \
        && udevadm control --reload && echo "installed /etc/udev/rules.d/$OVERRIDE_RULE"
fi
[ -f /etc/udev/rules.d/$OVERRIDE_RULE ] && S[override_rule_installed]=yes
echo "override_rule_installed=${S[override_rule_installed]}"

# ------------------------------------------------------ storage driver
section "STORAGE DRIVER"
modprobe usb-storage 2>/dev/null
for i in $(storage_ifaces); do
    drv=$(basename "$(readlink "$i/driver" 2>/dev/null)" 2>/dev/null)
    echo "interface $(basename "$i") driver=${drv:-NONE}"
    if [ -z "$drv" ]; then
        echo "  binding usb-storage..."
        echo "$(basename "$i")" > /sys/bus/usb/drivers/usb-storage/bind 2>&1 && S[rebind_done]=yes
    fi
done
for _ in $(seq 1 30); do find_block && break; sleep 1; done
for i in $(storage_ifaces); do
    drv=$(basename "$(readlink "$i/driver" 2>/dev/null)" 2>/dev/null)
    echo "interface $(basename "$i") driver now=${drv:-NONE}"
    case "$drv" in usb-storage|uas) S[storage_driver_bound]=yes ;; esac
done
echo "block_device=${S[block_device]}"
[ "${S[block_device]}" = none ] && { kernel_log "$T0" | tail -n 30; return; }

# ------------------------------------------------------------ identity
DEV=${S[block_device]}; B=$(basename "$DEV")
section "DISK IDENTITY $DEV"
S[disk_size_bytes]=$(( $(cat /sys/block/$B/size) * 512 ))
echo "size_bytes=${S[disk_size_bytes]} logical_block=$(cat /sys/block/$B/queue/logical_block_size)"
echo "removable=$(cat /sys/block/$B/removable) ro=$(cat /sys/block/$B/ro)"
echo "scsi vendor=$(cat /sys/block/$B/device/vendor) model=$(cat /sys/block/$B/device/model) rev=$(cat /sys/block/$B/device/rev)"
S[disk_ro]=$(cat /sys/block/$B/ro)
have sg_inq && run sg_inq "$DEV"
have sg_readcap && run sg_readcap "$DEV"
have fdisk && run fdisk -l "$DEV"
have lsblk && run lsblk -b -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINT,RO "$DEV"
have blkid && run blkid -p "$DEV"
[ "${S[disk_size_bytes]}" = 0 ] && { echo "size 0: no medium"; return; }

# The filesystem is on partition 1, or on the whole disk (no table).
PART=$(ls -d /sys/block/$B/${B}[0-9]* 2>/dev/null | head -n1)
FSDEV=$([ -n "$PART" ] && echo "/dev/$(basename "$PART")" || echo "$DEV")
S[fs_device]=$FSDEV
S[fs_type]=$(blkid -p -s TYPE -o value "$FSDEV" 2>/dev/null || true)
[ -z "${S[fs_type]}" ] && S[fs_type]=none
S[partitions]=$(ls -d /sys/block/$B/${B}[0-9]* 2>/dev/null | wc -l)
echo "fs_device=$FSDEV fs_type=${S[fs_type]}"

# ----------------------------------------------------------- read test
section "READ TEST (whole disk, two passes)"
IMG=/dev/null
if [ "$DO_BACKUP" = yes ] && [ "${S[disk_size_bytes]}" -le $MAX_IMAGE_BYTES ]; then
    mkdir -p "$BACKUP_DIR"; IMG="$BACKUP_DIR/spf4628-$STAMP.img"
fi
TO=$(( 120 + S[disk_size_bytes] / 1048576 ))     # >= 1 MiB/s or give up
t1=$(now)
echo "pass 1: reading ${S[disk_size_bytes]} bytes, progress every 15 s"
progress_watch "$WORK/dd1.err" "${S[disk_size_bytes]}" "read pass 1" & PW=$!
timeout "$TO" dd if="$DEV" bs=1M iflag=direct conv=noerror,sync status=progress 2>"$WORK/dd1.err" \
    | tee "$IMG" | sha256sum | cut -d' ' -f1 > "$WORK/sha1"
rc1=${PIPESTATUS[0]}; t2=$(now); kill $PW 2>/dev/null; wait $PW 2>/dev/null
S[read_errors]=$(grep -c "error" "$WORK/dd1.err")
S[read_mbs]=$(mbs "${S[disk_size_bytes]}" "$(awk -v a="$t1" -v b="$t2" 'BEGIN{print b-a}')")
S[read_pass1]=$([ "$rc1" = 0 ] && [ "${S[read_errors]}" = 0 ] && echo ok || echo fail)
echo "pass1 rc=$rc1 errors=${S[read_errors]} speed=${S[read_mbs]} MiB/s sha256=$(cat "$WORK/sha1")"
tr '\r' '\n' < "$WORK/dd1.err" | grep -v -E '^[0-9]+ bytes|^$' | head -n 20
if [ "$IMG" != /dev/null ]; then
    S[backup_file]="backups/$(basename "$IMG")"
    sha256sum "$IMG" | sed "s|  .*|  $(basename "$IMG")|" > "$IMG.sha256"
    echo "backup=${S[backup_file]}"
fi
progress_watch "$WORK/dd2.err" "${S[disk_size_bytes]}" "read pass 2" & PW=$!
timeout "$TO" dd if="$DEV" bs=1M iflag=direct conv=noerror,sync status=progress 2>"$WORK/dd2.err" \
    | sha256sum | cut -d' ' -f1 > "$WORK/sha2"
kill $PW 2>/dev/null; wait $PW 2>/dev/null
echo "pass2 sha256=$(cat "$WORK/sha2")"
S[read_stable]=$(cmp -s "$WORK/sha1" "$WORK/sha2" && echo yes || echo no)
echo "read_stable=${S[read_stable]}"
# Is the content all zeros / all 0xFF (erased or dead flash)?
if [ "$IMG" != /dev/null ]; then
    echo "distinct bytes in first 4 MiB: $(head -c 4194304 "$IMG" | od -An -v -tx1 | tr -s ' ' '\n' | sort -u | grep -c .)"
fi

# ------------------------------------------------- fsck (read-only)
section "FILESYSTEM CHECK BEFORE"
fsck_ro() {
    case "${S[fs_type]}" in
        vfat) have fsck.vfat && { fsck.vfat -n "$FSDEV" 2>&1 | tail -n 25; return "${PIPESTATUS[0]}"; } ;;
        exfat) have fsck.exfat && { fsck.exfat -n "$FSDEV" 2>&1 | tail -n 25; return "${PIPESTATUS[0]}"; } ;;
    esac
    echo "no read-only checker for fs_type=${S[fs_type]}"; return 99
}
for m in $(awk -v d="$FSDEV" '$1==d{print $2}' /proc/mounts); do
    echo "unmounting desktop mount (needed for fsck and a clean test)"; umount "$(printf '%b' "$m")"
done
fsck_ro; r=$?; S[fsck_before]=$([ $r = 0 ] && echo clean || { [ $r = 99 ] && echo skipped || echo "errors(rc=$r)"; })
echo "fsck_before=${S[fsck_before]}"

# ------------------------------------------------- content overview
section "CONTENT (counts only, no file names)"
if [ "${S[fs_type]}" != none ] && mount -o ro "$FSDEV" "$MNT" 2>&1; then
    df -B1 --output=size,used,avail,pcent "$MNT"
    echo "files=$(find "$MNT" -type f 2>/dev/null | wc -l) dirs=$(find "$MNT" -mindepth 1 -type d 2>/dev/null | wc -l)"
    find "$MNT" -type f 2>/dev/null | sed -n 's/.*\.\([^./]*\)$/\1/p' | tr 'A-Z' 'a-z' \
        | sort | uniq -c | sort -rn | head -n 20
    umount "$MNT"
else
    echo "cannot mount ${FSDEV} read-only"
fi

# ---------------------------------------------------------- write test
section "WRITE TEST (one test file on the filesystem)"
if [ "$DO_WRITE" != yes ]; then
    echo "skipped (--no-write)"
elif [ "${S[disk_ro]}" = 1 ]; then
    S[write_test]='readonly'; echo "device is write-protected (ro=1)"
elif [ "${S[fs_type]}" = none ]; then
    S[write_test]=no_filesystem; echo "no filesystem: write test skipped, raw writes are not done"
elif ! mount -o rw "$FSDEV" "$MNT" 2>&1; then
    S[write_test]=mount_rw_failed
else
    avail=$(df -B1 --output=avail "$MNT" | tail -n1 | tr -d ' ')
    if [ "$avail" -lt $((TEST_BYTES * 2)) ]; then
        S[write_test]=no_space; echo "free space $avail bytes, too little"; umount "$MNT"
    else
        head -c $TEST_BYTES /dev/urandom > "$WORK/test.bin"
        want=$(sha256sum < "$WORK/test.bin" | cut -d' ' -f1)
        t1=$(now)
        dd if="$WORK/test.bin" of="$MNT/$TEST_NAME" bs=1M oflag=direct conv=fsync status=none 2>&1; wrc=$?
        sync; t2=$(now)
        S[write_mbs]=$(mbs $TEST_BYTES "$(awk -v a="$t1" -v b="$t2" 'BEGIN{print b-a}')")
        umount "$MNT"                               # drop every cached page
        mount -o rw "$FSDEV" "$MNT"
        t1=$(now)
        got=$(dd if="$MNT/$TEST_NAME" bs=1M iflag=direct status=none 2>/dev/null | sha256sum | cut -d' ' -f1)
        t2=$(now)
        S[readback_mbs]=$(mbs $TEST_BYTES "$(awk -v a="$t1" -v b="$t2" 'BEGIN{print b-a}')")
        S[readback_match]=$([ "$want" = "$got" ] && echo yes || echo no)
        rm -f "$MNT/$TEST_NAME"; sync
        [ -e "$MNT/$TEST_NAME" ] && echo "WARNING: test file still present"
        umount "$MNT"
        S[write_test]=$([ $wrc = 0 ] && [ "${S[readback_match]}" = yes ] && echo ok || echo fail)
        echo "write rc=$wrc speed=${S[write_mbs]} MiB/s, readback speed=${S[readback_mbs]} MiB/s"
        echo "written=$want"; echo "read   =$got"; echo "readback_match=${S[readback_match]}"
    fi
fi

section "FILESYSTEM CHECK AFTER"
if [ "${S[write_test]}" = skipped ]; then echo "no write done"; else
    fsck_ro; r=$?; S[fsck_after]=$([ $r = 0 ] && echo clean || { [ $r = 99 ] && echo skipped || echo "errors(rc=$r)"; })
    echo "fsck_after=${S[fsck_after]}"
fi

section "KERNEL LOG DURING TESTS"
kernel_log "$T0" | grep -vE "audit:|apparmor" | tail -n 60
S[kernel_io_errors]=$(kernel_log "$T0" | grep -cE "I/O error|critical medium error|Buffer I/O|reset high-speed USB|device descriptor read|FAT-fs.*error")
}

summary() {
section "SUMMARY"
v=HEALTHY
if [ "${S[usb_present]:-no}" = no ]; then v=NOT_DETECTED
elif [ "${S[block_device]}" = none ]; then
    if [ "${S[storage_driver_bound]}" = no ]; then v=NO_STORAGE_DRIVER; else v=DRIVER_BOUND_NO_DISK; fi
elif [ "${S[disk_size_bytes]}" = 0 ]; then v=DISK_NO_MEDIUM
elif [ "${S[read_pass1]}" = fail ]; then v=READ_ERRORS
elif [ "${S[read_stable]}" = no ]; then v=READ_UNSTABLE
elif [ "${S[fs_type]}" = none ]; then v=NO_FILESYSTEM
elif [ "${S[write_test]}" = fail ] || [ "${S[write_test]}" = mount_rw_failed ]; then v=WRITE_FAILED
elif [ "${S[write_test]}" = readonly ]; then v=WRITE_PROTECTED
elif [[ "${S[fsck_before]}" == errors* ]] || [[ "${S[fsck_after]}" == errors* ]]; then v=FS_ERRORS
elif [ "${S[kernel_io_errors]}" != 0 ]; then v=KERNEL_IO_ERRORS
elif [ "${S[write_test]}" = skipped ]; then v=READ_OK_WRITE_NOT_TESTED
fi
S[verdict]=$v
for k in verdict usb_present usb_id usb_manufacturer usb_product usb_speed \
         modeswitch_rule_matches modeswitch_ran override_rule_installed rebind_done \
         storage_driver_bound block_device disk_size_bytes disk_ro partitions fs_device fs_type \
         read_pass1 read_errors read_mbs read_stable backup_file fsck_before \
         write_test write_mbs readback_mbs readback_match fsck_after kernel_io_errors; do
    echo "$k=${S[$k]:-none}"
done
section "END"
}

# Everything goes both to the screen and, line by line, to the log, so the
# log can be followed while the run is going (tail -f logs/latest.log).
ln -sfn "$(basename "$LOG")" "$LOG_DIR/latest.log"
exec 3>&1 4>&2
exec > >(tee "$LOG") 2>&1
TEE_PID=$!
echo "Live log: logs/$(basename "$LOG")  (follow it with: tail -f logs/latest.log)"
main; summary
exec 1>&3 2>&4 3>&- 4>&-
wait "$TEE_PID" 2>/dev/null
echo
echo "Log: logs/$(basename "$LOG")"
[ "${S[backup_file]}" != none ] && echo "Backup image of the frame memory: ${S[backup_file]} (keep it, do not commit it)"
