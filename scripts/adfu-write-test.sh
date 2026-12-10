#!/usr/bin/env bash
# Write test of the frame's ADFU firmware-area write path (FSG.DRV, see
# firmware/PROTOCOLLO.md "Scrittura via USB"), rewriting sectors with the
# content they already have, so the NAND content does not change.
#
#   1. reads the target sectors 3 times (B0 0b/0a); all reads must agree
#      with each other and with the reference image
#   2. CB on LUN 0 (enter update mode, as the official tool does)
#   3. B0 09 (start sector, 4 bytes LE) + B0 08 (the same data back)
#   4. B0 01: flush the NAND driver, leave update mode, no reboot
#   5. reads the sectors 3 times again and compares
#
# Safety limits, not options: only sectors of copy 3 (61440..80737), at
# most 32 sectors aligned to 32, only sub-commands 08/09/01 besides the
# read ones; refuses to write unless the data equals what the frame returns.
#
# Usage: scripts/adfu-write-test.sh REFERENCE_IMAGE LBA [COUNT]
# Log:   logs/adfu-write-<UTC>.log

set -u
export LC_ALL=C
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG="$REPO_DIR/logs/adfu-write-$STAMP.log"
REF=${1:?reference image}; LBA=${2:?lba}; N=${3:-32}
C3=61440; C3END=80738
(( LBA >= C3 && LBA + N <= C3END && N >= 1 && N <= 32 && LBA % 32 == 0 )) ||
    { echo "refused: only up to 32 sectors aligned to 32 inside copy 3 ($C3..$((C3END-1)))" >&2; exit 2; }

findsg() { for s in /sys/class/scsi_generic/*; do grep -q "DPF NAND" "$s/device/model" 2>/dev/null && { echo "/dev/$(basename "$s")"; return; }; done; }
SG=$(findsg); [ -n "$SG" ] || { echo "no SCSI node for DPF NAND" >&2; exit 1; }
le16() { printf '%02x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )); }
le32() { printf '%02x%02x%02x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )) $(( ($1 >> 16) & 255 )) $(( ($1 >> 24) & 255 )); }
hexsp() { echo "$1" | sed 's/../& /g; s/ $//'; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
sg() { log "  sg_raw $*"; timeout 30 sg_raw "$@" >"$TMP/err" 2>&1; local r=$?; sed 's/^/    /' "$TMP/err" | tee -a "$LOG" >/dev/null; return $r; }

readn() { # readn FILE
    le32 "$LBA" | xxd -r -p > "$TMP/lba"
    sg -s 4 -i "$TMP/lba" "$SG" $(hexsp "b0000000000000$(le16 4)0b0000") || return 1
    sg -r $(( N * 512 )) -o "$1" "$SG" $(hexsp "b0000000000000$(le16 "$N")0a0000") || return 1
    [ "$(stat -c %s "$1")" = $(( N * 512 )) ]
}

log "adfu write test: node=$SG lba=$LBA count=$N ref=$REF"
dd if="$REF" of="$TMP/ref" bs=512 skip="$LBA" count="$N" status=none
log "reference md5 $(md5sum < "$TMP/ref" | cut -c1-32)"
for i in 1 2 3; do
    readn "$TMP/pre$i" || { log "FAIL: read $i before the write"; exit 1; }
    log "read $i before: md5 $(md5sum < "$TMP/pre$i" | cut -c1-32)"
    cmp -s "$TMP/pre$i" "$TMP/ref" || { log "STOP: read $i differs from the reference, nothing written"; exit 1; }
done

log "CB (enter update mode)"
sg -r 2 -o "$TMP/cb" "$SG" cb 00 00 00 00 00 00 00 00 00 00 00 || { log "FAIL: CB"; exit 1; }
log "CB reply: $(xxd -p "$TMP/cb")"
log "B0 09 (write start sector $LBA) + B0 08 ($N sectors, identical data)"
le32 "$LBA" | xxd -r -p > "$TMP/lba"
sg -s 4 -i "$TMP/lba" "$SG" $(hexsp "b0000000000000$(le16 4)090000") || { log "FAIL: B0 09"; exit 1; }
sg -s $(( N * 512 )) -i "$TMP/ref" "$SG" $(hexsp "b0000000000000$(le16 "$N")080000"); w=$?
log "B0 08 exit $w"
log "B0 01 (flush, leave update mode, no reboot)"
sg "$SG" $(hexsp "b00000000000000000010000"); log "B0 01 exit $?"
sleep 1
ok=1
for i in 1 2 3; do
    readn "$TMP/post$i" || { log "FAIL: read $i after the write"; ok=0; continue; }
    if cmp -s "$TMP/post$i" "$TMP/ref"; then log "read $i after: identical"
    else log "read $i after: DIFFERENT ($(cmp -l "$TMP/post$i" "$TMP/ref" | wc -l) bytes)"; ok=0; fi
done
sg_turs "$SG" >/dev/null 2>&1 && log "TEST UNIT READY ok" || log "TEST UNIT READY failed"
(( ok && w == 0 )) && log "RESULT: write path works, content unchanged" || log "RESULT: check the log"
echo "Log: logs/$(basename "$LOG")"
