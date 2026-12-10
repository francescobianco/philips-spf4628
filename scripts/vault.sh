#!/usr/bin/env bash
# Encrypted archive for original software (firmware, PC tools), kept out
# of the public repo. Files go in firmware/originals/ (git-ignored).
#
# Usage:
#   scripts/vault.sh add FILE [SOURCE] [VERSION]  copy FILE into firmware/originals/
#                                                 and add its line to firmware/MANIFEST.md
#   scripts/vault.sh pack [OUT]       encrypt firmware/originals/ into OUT
#                                     (default firmware/vault-<date>.tar.gpg, git-ignored)
#   scripts/vault.sh unpack ARCHIVE   decrypt ARCHIVE into firmware/originals/
#   scripts/vault.sh verify [DIR]     check files in DIR (default firmware/originals/)
#                                     against the SHA-256 in MANIFEST.md
# Encryption: gpg symmetric, AES256; gpg asks the passphrase.
# Put the .tar.gpg in a PRIVATE place (private repo, personal storage),
# never in this public repo.
set -eu
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ORIG="$REPO_DIR/firmware/originals"
MAN="$REPO_DIR/firmware/MANIFEST.md"
cmd=${1:-}; shift || true
case "$cmd" in
add)
    f=$1; src=${2:-unknown}; ver=${3:-?}
    mkdir -p "$ORIG"; cp --update=none "$f" "$ORIG/"
    n=$(basename "$f"); sum=$(sha256sum "$f" | cut -d' ' -f1)
    grep -q "$sum" "$MAN" && { echo "already in manifest: $n"; exit 0; }
    printf '| %s | %s | %s | %s | %s | |\n' "$n" "$ver" "$(stat -c %s "$f")" "$sum" "$src" >> "$MAN"
    echo "added $n ($sum)" ;;
pack)
    out=${1:-"$REPO_DIR/firmware/vault-$(date -u +%Y%m%d).tar.gpg"}
    [ -d "$ORIG" ] && [ -n "$(ls -A "$ORIG")" ] || { echo "nothing in $ORIG"; exit 1; }
    tar -C "$REPO_DIR/firmware" -cf - originals MANIFEST.md \
        | gpg --symmetric --cipher-algo AES256 --s2k-digest-algo SHA512 --s2k-count 65011712 -o "$out"
    echo "encrypted: $out ($(sha256sum "$out" | cut -c1-16)...)" ;;
unpack)
    gpg --decrypt "$1" | tar -C "$REPO_DIR/firmware" -xf - originals
    echo "decrypted into $ORIG" ;;
verify)
    dir=${1:-$ORIG}; bad=0
    while IFS='|' read -r _ name _ _ sum _; do
        name=$(echo "$name" | xargs); sum=$(echo "$sum" | xargs)
        [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || continue
        if [ ! -f "$dir/$name" ]; then echo "MISSING  $name"
        elif [ "$(sha256sum "$dir/$name" | cut -d' ' -f1)" = "$sum" ]; then echo "OK       $name"
        else echo "MISMATCH $name"; bad=1; fi
    done < "$MAN"
    exit $bad ;;
*) awk 'NR>1 && !/^#/{exit} NR>1{sub(/^# ?/,"");print}' "$0"; exit 2 ;;
esac
