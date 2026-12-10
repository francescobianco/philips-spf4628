#!/usr/bin/env python3
"""Static server for emulator/ that guards the owner's photos.

Everything is served as files from emulator/, except /photos/ and
/photos-index.json, which need the access key: open the page once as
http://HOST:PORT/?k=KEY and a cookie keeps it. The key is kept in
backups/.emulator-key (git-ignored) and printed at start.
/screen/PATH serves photos/PATH as the frame's photo engine hands it to
Flash: fitted into 800x600 on black (letterbox), as a baseline JPEG.
Usage: emulator-server.py DIR HOST PORT KEYFILE
"""
import functools
import http.server
import io
import os
import secrets
import sys
from http.cookies import SimpleCookie
from pathlib import Path
from urllib.parse import parse_qs, urlparse

root, host, port, keyfile = sys.argv[1], sys.argv[2], int(sys.argv[3]), Path(sys.argv[4])
if not keyfile.exists():
    keyfile.write_text(secrets.token_urlsafe(12)); keyfile.chmod(0o600)
KEY = keyfile.read_text().strip()


@functools.lru_cache(maxsize=128)
def screen_jpeg(real, mtime):
    from PIL import Image, ImageOps
    im = ImageOps.exif_transpose(Image.open(real)).convert("RGB")
    im.thumbnail((800, 600), Image.LANCZOS)
    out = Image.new("RGB", (800, 600))
    out.paste(im, ((800 - im.width) // 2, (600 - im.height) // 2))
    b = io.BytesIO(); out.save(b, "JPEG", quality=88); return b.getvalue()


class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)

    def authorized(self):
        q = parse_qs(urlparse(self.path).query).get("k", [""])[0]
        c = SimpleCookie(self.headers.get("Cookie", "")).get("spfk")
        return secrets.compare_digest(q, KEY) or (c is not None and secrets.compare_digest(c.value, KEY))

    def do_GET(self):
        path = urlparse(self.path).path
        q = parse_qs(urlparse(self.path).query).get("k", [""])[0]
        if path.startswith(("/photos", "/screen")) and not self.authorized():
            self.send_error(403, "photos need the access key"); return
        if q and secrets.compare_digest(q, KEY) and path == "/":
            self.send_response(302)
            self.send_header("Set-Cookie", f"spfk={KEY}; Path=/; HttpOnly; SameSite=Strict; Max-Age=2592000")
            self.send_header("Location", "/"); self.end_headers(); return
        if path.startswith("/screen/"):
            real = self.translate_path("/photos/" + self.path.split("/screen/", 1)[1])
            if not os.path.isfile(real):
                self.send_error(404); return
            try:
                data = screen_jpeg(real, os.path.getmtime(real))
            except Exception as e:
                self.send_error(500, str(e)[:80]); return
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers(); self.wfile.write(data); return
        super().do_GET()

    def translate_path(self, path):
        """The frame's FAT is case-insensitive and the UI asks for 'play.swf'
        while the file is PLAY.SWF: resolve each path part ignoring case."""
        real = super().translate_path(path)
        if os.path.exists(real):
            return real
        base = os.path.abspath(root)
        cur = base
        for part in os.path.relpath(real, base).split(os.sep):
            try:
                hit = next((n for n in os.listdir(cur) if n.lower() == part.lower()), None)
            except OSError:
                return real
            if hit is None:
                return real
            cur = os.path.join(cur, hit)
        return cur

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


print(f"SPF4628 emulator on http://{host}:{port}/?k={KEY}", flush=True)
http.server.ThreadingHTTPServer((host, port), H).serve_forever()
