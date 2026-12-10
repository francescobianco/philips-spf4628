#!/usr/bin/env python3
"""Build emulator/shim.swf: a tiny AS2 loader for the frame's UI SWFs in Ruffle.

The frame's Flash player exposes ExternalInterface as a global; the UI's
SystemInfo wrappers call it by that bare name, which Ruffle does not define
(only flash.external.ExternalInterface). The shim runs
    _global.ExternalInterface = flash.external.ExternalInterface;
    loadMovieNum(swf, 0);          // swf comes from FlashVars
so the real screen replaces it with the global in place.
"""
import struct
from pathlib import Path


def push_str(*ss):
    b = b"".join(b"\x00" + s.encode() + b"\x00" for s in ss)
    return b"\x96" + struct.pack("<H", len(b)) + b


GETVAR, GETMEMBER, SETMEMBER = b"\x1c", b"\x4e", b"\x4f"
code = (push_str("_global") + GETVAR + push_str("ExternalInterface") +
        push_str("flash") + GETVAR + push_str("external") + GETMEMBER +
        push_str("ExternalInterface") + GETMEMBER + SETMEMBER +
        push_str("swf") + GETVAR + push_str("_level0") +
        b"\x9a" + struct.pack("<HB", 1, 0) +      # GetURL2: load movie into level
        b"\x00")


def tag(t, body):
    return struct.pack("<H", (t << 6) | 0x3F) + struct.pack("<I", len(body)) + body


# RECT 0..16000 x 0..12000 twips (800x600): nbits=15
bits = "01111" + "".join(format(v, "015b") for v in (0, 16000, 0, 12000))
bits += "0" * (-len(bits) % 8)
rect = int(bits, 2).to_bytes(len(bits) // 8, "big")
body = rect + struct.pack("<HH", 12 << 8, 1)
body += tag(69, struct.pack("<I", 0))      # FileAttributes: AS2, local network off
body += tag(12, code) + tag(1, b"") + tag(0, b"")
swf = b"FWS" + bytes([8]) + struct.pack("<I", 8 + len(body)) + body
out = Path(__file__).resolve().parent.parent / "emulator" / "shim.swf"
out.write_bytes(swf)
print(f"wrote {out} ({len(swf)} bytes)")
