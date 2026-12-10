#!/usr/bin/env bash
# Sends SCSI commands (CDBs) to the frame one at a time and records how the
# firmware answers, to find which vendor commands it implements.
#
# EXPERIMENTAL: an unknown vendor command can change the frame's mode or
# damage its firmware. Use only on a frame you accept to lose.
#
# For each CDB: sends it with sg_raw (no data phase unless --in N is given),
# logs SCSI status and sense, then checks the frame is still there with the
# same USB ID and that the NAND unit answers TEST UNIT READY. On any change
# it stops. Needs make init (no sudo).
#
# Usage: scripts/probe.sh [--in N] [--lun nand|sd] CDB [CDB...]
#   CDB as hex bytes without spaces, e.g. ff02 or ff0200000000000000000000
#   (6/10/12/16 bytes sent as given; shorter vendor forms padded to 12)
#   --in N   expect N bytes from the device and save them in the log (hex)
# Example: scripts/probe.sh ff00 ff01 ff02
# Log: logs/probe-<UTC>.log

set -u
export LC_ALL=C
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LOG="$REPO_DIR/logs/probe-$(date -u +%Y%m%dT%H%M%SZ).log"
IN=0; LUN=nand; CDBS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --in) IN=$2; shift 2 ;;
        --lun) LUN=$2; shift 2 ;;
        -h|--help) awk 'NR>1 && !/^#/{exit} NR>1{sub(/^# ?/,"");print}' "$0"; exit 0 ;;
        *) CDBS+=("$1"); shift ;;
    esac
done
[ ${#CDBS[@]} -gt 0 ] || { echo "no CDB given (see --help)"; exit 2; }

for i in "${!CDBS[@]}"; do
    c=${CDBS[i],,}
    [[ $c =~ ^([0-9a-f]{2})+$ ]] || { echo "invalid hex CDB: $c" >&2; exit 2; }
    case ${#c} in
        12|20|24|32) ;;
        *) if (( ${#c} < 24 && 16#${c:0:2} >= 192 )); then
               while (( ${#c} < 24 )); do c+=00; done
           else echo "invalid CDB length: $c" >&2; exit 2; fi ;;
    esac
    CDBS[i]=$c
done

frame() { for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] && [ "$(cat "$d/idVendor")" = 1de1 ] && { echo "$d"; return; }; done; }
sgnode() { # $1 = model substring
    for s in /sys/class/scsi_generic/*; do
        grep -q "$1" "$s/device/model" 2>/dev/null && { echo "/dev/$(basename "$s")"; return; }; done; }
state() { local f; f=$(frame); [ -n "$f" ] && echo "$(cat "$f/idVendor"):$(cat "$f/idProduct")" || echo gone; }

F=$(frame); [ -n "$F" ] || { echo "frame not found"; exit 1; }
MODEL=$([ "$LUN" = sd ] && echo "SD/MMC" || echo "DPF NAND")
SG=$(sgnode "$MODEL"); [ -n "$SG" ] || { echo "no SCSI node for $MODEL: run make init"; exit 1; }
ID0=$(state)
TMP=$(mktemp); trap 'rm -f "$TMP" "$TMP.err" "$TMP.data"' EXIT

{
echo "probe start $(date -u +%FT%TZ) frame=$ID0 node=$SG lun=$LUN in=$IN"
for c in "${CDBS[@]}"; do
    bytes=$(echo "$c" | sed 's/../& /g; s/ $//')
    # Each CDB is sent exactly once: a vendor command must never repeat by accident.
    rm -f "$TMP.data"
    if [ "$IN" -gt 0 ]; then timeout 20 sg_raw -r "$IN" -o "$TMP.data" "$SG" $bytes >"$TMP.err" 2>&1; rc=$?
    else timeout 20 sg_raw "$SG" $bytes >"$TMP.err" 2>&1; rc=$?; fi
    received=0
    [ -f "$TMP.data" ] && received=$(stat -c %s "$TMP.data")
    details="received=$received"
    if [[ ${#c} = 20 && $c = 28* ]]; then
        details+=" lba=$((16#${c:4:8})) blocks=$((16#${c:14:4}))"
    fi
    out=$([ -s "$TMP.data" ] && od -An -tx1 -v "$TMP.data" | tr -s ' \n' ' ')
    key=$(sed -n 's/.*Sense key: //p' "$TMP.err" | head -1)
    asc=$(sed -n 's/^ *Additional sense: //p' "$TMP.err" | head -1)
    sense=${key:+"key=[$key] asc=[$asc]"}
    status=$(sed -n "s/^SCSI Status: *\(.*[^ ]\) *$/\1/p" "$TMP.err" | head -1)
    [ -z "$status" ] && [ "$rc" = 0 ] && status="Good"
    [ "$rc" = 124 ] && status="TIMEOUT"
    sleep 1
    ID=$(state); tur=$(sg_turs "$(sgnode "DPF NAND")" >/dev/null 2>&1 && echo ok || echo FAIL)
    printf 'cdb=%s rc=%s %s %s %s | after: usb=%s tur=%s\n' "$c" "$rc" "${status:-?}" "${sense:-}" "$details" "$ID" "$tur"
    [ -n "$out" ] && printf '  data: %s\n' "$out"
    if [ "$ID" != "$ID0" ] || [ "$tur" != ok ]; then
        echo "STOP: frame changed state after cdb=$c (usb $ID0 -> $ID, tur=$tur)"
        sleep 5; echo "after 5 s: usb=$(state)"; break
    fi
done
echo "probe end $(date -u +%FT%TZ)"
} 2>&1 | sed -u "s/\b$(hostname)\b/<host>/g" | tee "$LOG"
echo "Log: logs/$(basename "$LOG")"
