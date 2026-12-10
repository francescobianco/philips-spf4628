#!/usr/bin/env bash
# Local preview of the frame's Flash UI (emulator/): links Ruffle, the UI files
# extracted from the frame's hidden user area and the product photo into
# emulator/ (all git-ignored), then serves it on http://127.0.0.1:${PORT:-12080}/
#
#   RUFFLE  Ruffle self-hosted web build   (default ~/opt/ruffle/web)
#   ASSETS  extracted user-area files      (default firmware/originals/spf4628/userC-good)
#   PHOTO   folder with front.jpg          (default ~/opt/spf4628-frame)
set -eu
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"; E="$REPO_DIR/emulator"
RUFFLE=${RUFFLE:-$HOME/opt/ruffle/web}
ASSETS=${ASSETS:-$REPO_DIR/firmware/originals/spf4628/userC-good}
PHOTO=${PHOTO:-$HOME/opt/spf4628-frame}
# the owner's real photos, extracted from a backup (scripts/fat-extract.py ... --only jpg,jpeg)
PHOTOS=${PHOTOS:-$(ls -d "$REPO_DIR"/backups/photos/*/ 2>/dev/null | tail -1)}
PORT=${PORT:-12080}
HOST=${HOST:-127.0.0.1}   # HOST=0.0.0.0 to reach it from the LAN
for x in "$RUFFLE/ruffle.js" "$ASSETS/CLOCK0.SWF" "$PHOTO/front.jpg"; do
    [ -e "$x" ] || { echo "missing $x (see DIARY: emulatore)" >&2; exit 1; }; done
ln -sfn "$RUFFLE" "$E/ruffle"; ln -sfn "$ASSETS" "$E/assets"; ln -sfn "$PHOTO" "$E/photo"
if [ -n "$PHOTOS" ] && [ -d "$PHOTOS" ]; then
    ln -sfn "${PHOTOS%/}" "$E/photos"
    (cd "$PHOTOS" && find . -type f -iregex '.*\.\(jpe?g\|bmp\|png\)' -printf '%P\n' | sort |
        python3 -c 'import json,sys; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))') > "$E/photos-index.json"
fi
(cd "$ASSETS" && find . -type f ! -path './VMODEPIC/*' -printf '%P\n' | sort |
    python3 -c 'import json,sys; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))') > "$E/assets-index.json"
exec python3 "$REPO_DIR/scripts/emulator-server.py" "$E" "$HOST" "$PORT" "$REPO_DIR/backups/.emulator-key"
