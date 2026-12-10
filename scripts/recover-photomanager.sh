#!/usr/bin/env bash
# Recover the PhotoManager installer from its extent in the archived ISO.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
originals="$root/firmware/originals"
name=PhotoManager-CD3-setup.exe
digest=948f767ef0a419b8483f175d5759e7df428e7c1479d385d37b430db6d2daf8c7
url='https://archive.org/download/philips-photo-frame-v-3.0/Philips%20PhotoFrame%20v3.0.iso'
case "${1:-}" in
    '') ;;
    --alternate) url='https://archive.org/download/pf-edfu/PF_edfu.iso' ;;
    *) echo "Usage: $0 [--alternate]" >&2; exit 2 ;;
esac
mkdir -p "$originals"
verify() {
    printf '%s  %s\n' "$digest" "$1" | sha256sum --check
}
if [[ -e "$originals/$name" ]]; then
    verify "$originals/$name"
    exit 0
fi
tmp=$(mktemp "$originals/.photomanager.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
start=$((162316 * 2048))
size=13040733
status=$(curl --fail --location --silent --show-error --retry 2 --max-time 300 \
    --range "$start-$((start + size - 1))" --max-filesize "$size" \
    --output "$tmp" --write-out '%{http_code}' "$url")
[[ $status == 206 && $(stat -c %s "$tmp") == "$size" ]] || {
    echo 'Incomplete or unexpected HTTP range response' >&2
    exit 1
}
verify "$tmp"
# Publish only a complete file, preserving any concurrent download.
if ! ln "$tmp" "$originals/$name"; then
    verify "$originals/$name"
fi
