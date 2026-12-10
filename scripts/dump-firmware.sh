#!/usr/bin/env bash
# Copies the frame's hidden firmware area (Actions "LFI") over USB, read-only.
#
# Uses only the ADFU read sub-commands of opcode B0, found by disassembling
# the Actions AM7X SDK (see firmware/PROTOCOLLO.md):
#   B0 sub 0x0b (RDLBA): data-out 4 bytes = start sector, little-endian
#   B0 sub 0x0a (RDFW):  data-in N*512 bytes from that sector
# The start sector is set again before every chunk. Nothing is written to
# the frame. After an error (the frame stalls, the kernel resets it) it waits
# for the frame to come back and retries the chunk 3 times, then sector by
# sector; sectors still unreadable are zero-filled and listed in OUT.bad.
# Stops if the frame does not come back within 30 s.
#
# Usage: scripts/dump-firmware.sh [--start S] [--count N] [--chunk C]
#   --start S  first sector (default 0)
#   --count N  sectors to copy (default 151584: 3907584 - 3756000, the
#              area AF reports as not exposed on LUN 0)
#   --chunk C  sectors per command (default 32, max 32: 64 makes the
#              frame stall and the kernel reset the USB device)
# Output: firmware/originals/spf4628/lfi-<UTC>.bin (git-ignored)
# Log:    logs/dump-<UTC>.log (progress every few seconds)

set -u
export LC_ALL=C
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG="$REPO_DIR/logs/dump-$STAMP.log"
OUTDIR="$REPO_DIR/firmware/originals/spf4628"
OUT="$OUTDIR/lfi-$STAMP.bin"
START=0; COUNT=151584; CHUNK=32
while [ $# -gt 0 ]; do
    case "$1" in
        --start) START=$2; shift 2 ;;
        --count) COUNT=$2; shift 2 ;;
        --chunk) CHUNK=$2; shift 2 ;;
        -h|--help) awk 'NR>1 && !/^#/{exit} NR>1{sub(/^# ?/,"");print}' "$0"; exit 0 ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done
(( CHUNK >= 1 && CHUNK <= 32 && COUNT >= 1 && START >= 0 )) || { echo "bad numbers" >&2; exit 2; }

frame() { for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] && [ "$(cat "$d/idVendor")" = 1de1 ] && { echo "$d"; return; }; done; }
state() { local f; f=$(frame); [ -n "$f" ] && echo "$(cat "$f/idVendor"):$(cat "$f/idProduct")" || echo gone; }
findsg() { for s in /sys/class/scsi_generic/*; do grep -q "DPF NAND" "$s/device/model" 2>/dev/null && { echo "/dev/$(basename "$s")"; return; }; done; }
SG=$(findsg)
[ -n "$SG" ] || { echo "no SCSI node for DPF NAND: frame not in PC mode, or run make init"; exit 1; }
ID0=$(state)
le16() { printf '%02x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )); }
le32() { printf '%02x%02x%02x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )) $(( ($1 >> 16) & 255 )) $(( ($1 >> 24) & 255 )); }
hexsp() { echo "$1" | sed 's/../& /g; s/ $//'; }

umask 077
mkdir -p "$OUTDIR"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
: > "$OUT.part"

log() { echo "$*" | tee -a "$LOG"; }
log "dump start $(date -u +%FT%TZ) frame=$ID0 node=$SG start=$START count=$COUNT chunk=$CHUNK"
log "output $OUT"
# read_chunk LBA N -> $TMP/data with N*512 bytes; returns 0 on success
read_chunk() {
    le32 "$1" | xxd -r -p > "$TMP/lba"
    rm -f "$TMP/data"
    # RDLBA: b0, CDB[7..8]=4 (LE), CDB[9]=0x0b
    timeout 20 sg_raw -s 4 -i "$TMP/lba" "$SG" $(hexsp "b0000000000000$(le16 4)0b0000") >"$TMP/err" 2>&1 || return 1
    # RDFW: b0, CDB[7..8]=N sectors (LE), CDB[9]=0x0a
    timeout 30 sg_raw -r $(( $2 * 512 )) -o "$TMP/data" "$SG" $(hexsp "b0000000000000$(le16 "$2")0a0000") >"$TMP/err" 2>&1 || return 1
    [ "$(stat -c %s "$TMP/data" 2>/dev/null || echo 0)" = $(( $2 * 512 )) ]
}
# After a failure the frame stalls and the kernel resets it: wait until it
# is back with the same USB ID and answers TEST UNIT READY (max 30 s).
recover() {
    local i
    for i in $(seq 30); do
        sleep 1
        if [ "$(state)" = "$ID0" ]; then
            SG=$(findsg)
            [ -n "$SG" ] && sg_turs "$SG" >/dev/null 2>&1 && return 0
        fi
    done
    return 1
}
BAD="$OUT.bad"; : > "$BAD"
T0=$(date +%s); LAST=0; done_s=0; status=OK; retries=0; nbad=0
while (( done_s < COUNT )); do
    lba=$(( START + done_s ))
    n=$(( COUNT - done_s < CHUNK ? COUNT - done_s : CHUNK ))
    ok=0
    for try in 1 2 3; do
        if read_chunk "$lba" "$n"; then ok=1; break; fi
        retries=$(( retries + 1 ))
        log "[$(date +%H:%M:%S)] chunk at $lba failed (try $try): $(tr '\n' ' ' < "$TMP/err" | cut -c1-120)"
        recover || { status="frame did not come back after error at sector $lba"; break 2; }
    done
    if (( ok )); then
        cat "$TMP/data" >> "$OUT.part"
    else
        log "[$(date +%H:%M:%S)] chunk at $lba: reading sector by sector"
        for (( k = 0; k < n; k++ )); do
            sok=0
            for try in 1 2 3; do
                if read_chunk $(( lba + k )) 1; then sok=1; break; fi
                recover || { status="frame did not come back after error at sector $(( lba + k ))"; break 3; }
            done
            if (( sok )); then cat "$TMP/data" >> "$OUT.part"
            else head -c 512 /dev/zero >> "$OUT.part"; echo $(( lba + k )) >> "$BAD"; nbad=$(( nbad + 1 ))
                 log "[$(date +%H:%M:%S)] sector $(( lba + k )) unreadable, zero-filled"; fi
        done
    fi
    done_s=$(( done_s + n ))
    now=$(date +%s)
    if (( now - LAST >= 5 || done_s == COUNT )); then
        LAST=$now
        id=$(state)
        sg_turs "$SG" >/dev/null 2>&1 && tur=ok || tur=FAIL
        el=$(( now - T0 )); rate=$(( el > 0 ? done_s * 512 / 1024 / el : 0 ))
        eta=$(( rate > 0 ? (COUNT - done_s) * 512 / 1024 / rate : 0 ))
        log "[$(date +%H:%M:%S)] $done_s/$COUNT sectors ($(( done_s * 100 / COUNT ))%) ${rate} KiB/s eta ${eta}s retries=$retries bad=$nbad usb=$id tur=$tur"
        if [ "$id" != "$ID0" ] || [ "$tur" != ok ]; then
            recover || { status="frame changed state (usb $ID0 -> $id, tur=$tur)"; break; }
        fi
    fi
done
mv "$OUT.part" "$OUT"
log "dump end $(date -u +%FT%TZ) status: $status"
log "copied $done_s sectors ($(( done_s * 512 )) bytes) retries=$retries unreadable=$nbad sha256 $(sha256sum "$OUT" | cut -d' ' -f1)"
[ -s "$BAD" ] || rm -f "$BAD"
echo "Log: logs/$(basename "$LOG")"
[ "$status" = OK ]
