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
PORT=${PORT:-12080}
HOST=${HOST:-127.0.0.1}   # HOST=0.0.0.0 to reach it from the LAN
for x in "$RUFFLE/ruffle.js" "$ASSETS/CLOCK0.SWF" "$PHOTO/front.jpg"; do
    [ -e "$x" ] || { echo "missing $x (see DIARY: emulatore)" >&2; exit 1; }; done
ln -sfn "$RUFFLE" "$E/ruffle"; ln -sfn "$ASSETS" "$E/assets"; ln -sfn "$PHOTO" "$E/photo"
(cd "$ASSETS" && find . -type f ! -path './VMODEPIC/*' -printf '%P\n' | sort |
    python3 -c 'import json,sys; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))') > "$E/assets-index.json"
echo "SPF4628 emulator on http://$HOST:$PORT/  (Ctrl+C to stop)"
cd "$E" && exec python3 -m http.server "$PORT" --bind "$HOST"
