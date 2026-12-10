#!/usr/bin/env python3
"""Build emulator/custom/sveglia.swf: an elegant desk clock for the SPF4628.

Our own design (no Philips assets): black background, big thin-stroke digits
on the left, a hairline, then the date and the alarm. "No distraction": no
seconds, nothing blinks; the screen changes only when the minute does.
Same technology as the frame's own CLOCKn.SWF (SWF 8, AS2) and the same
firmware natives through the global ExternalInterface:
sys_getHour/Min, sys_getDay/Month/Year/Week, sys_getAlarmHour/Min/Enable.
Digits are vector shapes, so the clock needs no font for the time; the two
text lines use the device font "_sans".

No Flash compiler is needed: this script writes the SWF tags and the AVM1
bytecode directly.
Usage: scripts/make-clock.py [--style=classic|smooth] [--guide] [OUT]
  classic  the first digits, drawn by eye (default)
  smooth   every curve a corner of the classic zero, or an exact piece of one
  --guide  (smooth) draw the classic zero in red over 2 3 5 6 9, to check the fit
"""
import struct
import sys
from pathlib import Path

W, H = 800, 600
TW = 20                                   # twips per pixel


# ---------------------------------------------------------------- bit writer
class Bits:
    def __init__(self): self.s = []

    def u(self, v, n): self.s.append(format(v, f"0{n}b") if n else "")

    def sb(self, v, n): self.u(v & ((1 << n) - 1), n)

    def bytes(self):
        s = "".join(self.s); s += "0" * (-len(s) % 8)
        return int(s, 2).to_bytes(len(s) // 8, "big") if s else b""


def nbits(*vals):
    return max(2, *(((v if v >= 0 else ~v).bit_length() + 1) for v in vals))


def rect(x0, x1, y0, y1):
    b = Bits(); n = nbits(x0, x1, y0, y1)
    b.u(n, 5)
    for v in (x0, x1, y0, y1): b.sb(v, n)
    return b.bytes()


def matrix(tx=0, ty=0, scale=None):
    b = Bits()
    if scale is None: b.u(0, 1)
    else:
        s = int(scale * 65536); n = nbits(s)
        b.u(1, 1); b.u(n, 5); b.sb(s, n); b.sb(s, n)
    b.u(0, 1)                                          # no rotate
    n = nbits(tx, ty) if (tx or ty) else 0
    b.u(n, 5)
    if n: b.sb(tx, n); b.sb(ty, n)
    return b.bytes()


def cxform_grey(level):
    m = int(level * 256); b = Bits(); n = nbits(m, 256)
    b.u(0, 1); b.u(1, 1); b.u(n, 4)
    for v in (m, m, m, 256): b.sb(v, n)
    return b.bytes()


def tag(t, body=b""):
    if len(body) < 63: return struct.pack("<H", (t << 6) | len(body)) + body
    return struct.pack("<H", (t << 6) | 0x3F) + struct.pack("<I", len(body)) + body


# ---------------------------------------------------------------- shapes
def expand_arcs(path):
    """('A', cx, cy, r, deg0, deg1) -> quadratic pieces of at most 45 degrees.
    One quadratic per quarter circle looks like a rounded diamond; 45-degree
    pieces stay within 0.03 % of the radius. Angles: 0 right, 90 down."""
    import math
    out = []
    for seg in path:
        if seg[0] != "A": out.append(seg); continue
        _, cx, cy, r, a0, a1 = seg
        pt = lambda a: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
        if not out: out.append(("M", *pt(a0)))
        n = max(1, math.ceil(abs(a1 - a0) / 45 - 1e-9)); step = (a1 - a0) / n
        for i in range(n):
            ta, mid = a0 + i * step, a0 + (i + 0.5) * step
            k = r / math.cos(math.radians(step / 2))
            out.append(("Q", cx + k * math.cos(math.radians(mid)), cy + k * math.sin(math.radians(mid)),
                        *pt(ta + step)))
    return out


def stroke_shape(cid, paths, width_px, rgb, scale):
    """paths: list of lists of ('M',x,y) ('L',x,y) ('Q',cx,cy,x,y) ('A',cx,cy,r,a0,a1)
    in design units."""
    paths = [expand_arcs(p) for p in paths]
    k = scale * TW
    b = Bits()
    b.u(0, 8)                                          # no fill styles
    body_styles = bytes([1]) + struct.pack("<H", int(width_px * TW)) + bytes(rgb)
    b2 = Bits(); b2.u(0, 4); b2.u(1, 4)                # NumFillBits 0, NumLineBits 1
    rec = Bits()
    xs, ys = [], []
    cx = cy = 0
    first = True
    for path in paths:
        for seg in path:
            if seg[0] == "M":
                x, y = round(seg[1] * k), round(seg[2] * k)
                n = nbits(x, y)
                rec.u(0, 1); rec.u(0, 1)               # style change, no new styles
                rec.u(1 if first else 0, 1)            # line style (first time)
                rec.u(0, 1); rec.u(0, 1); rec.u(1, 1)  # fill1, fill0, moveTo
                rec.u(n, 5); rec.sb(x, n); rec.sb(y, n)
                if first: rec.u(1, 1); first = False
                cx, cy = x, y; xs.append(x); ys.append(y)
            elif seg[0] == "L":
                x, y = round(seg[1] * k), round(seg[2] * k)
                dx, dy = x - cx, y - cy
                n = nbits(dx, dy)
                rec.u(1, 1); rec.u(1, 1); rec.u(n - 2, 4); rec.u(1, 1)
                rec.sb(dx, n); rec.sb(dy, n)
                cx, cy = x, y; xs.append(x); ys.append(y)
            else:
                qx, qy = round(seg[1] * k), round(seg[2] * k)
                x, y = round(seg[3] * k), round(seg[4] * k)
                d = (qx - cx, qy - cy, x - qx, y - qy)
                n = nbits(*d)
                rec.u(1, 1); rec.u(0, 1); rec.u(n - 2, 4)
                for v in d: rec.sb(v, n)
                cx, cy = x, y; xs += [qx, x]; ys += [qy, y]
    rec.u(0, 6)                                        # end of shape
    pad = int(width_px * TW / 2) + 20
    bounds = rect(min(xs) - pad, max(xs) + pad, min(ys) - pad, max(ys) + pad)
    return tag(2, struct.pack("<H", cid) + bounds + bytes([0]) + body_styles + b2.bytes() + rec.bytes())


# "smooth": built on the classic zero, which is the reference. Every curve is
# one of the zero's corners (a quadratic with its control point in the corner of
# a 50 x 50 box), mirrored or moved, or an exact piece of one cut with de
# Casteljau, so it lies on the same curve. No circles, nothing squeezed.
def lerp(a, b, t): return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def qpoint(p0, c, p1, t): return lerp(lerp(p0, c, t), lerp(c, p1, t), t)


def qsplit(p0, c, p1, t):
    """The two exact halves of a quadratic at t, as (p0, c, m) and (m, c, p1)."""
    m = qpoint(p0, c, p1, t)
    return (p0, lerp(p0, c, t), m), (m, lerp(c, p1, t), p1)


def Q(p0, c, p1): return ("Q", *c, *p1)


def corner(x, y, sx, sy):
    """Zero corner whose box corner is (x, y); it starts 50 away along y and
    ends 50 away along x (sx, sy = +1/-1: direction into the digit)."""
    return (x, y + 50 * sy), (x, y), (x + 50 * sx, y)


# the zero's four corners, as in the classic digit
Z_TL = ((0, 50), (0, 0), (50, 0))
Z_TR = ((50, 0), (100, 0), (100, 50))
Z_BR = ((100, 130), (100, 180), (50, 180))
Z_BL = ((50, 180), (0, 180), (0, 130))
TAIL_BL = qsplit(*Z_BL, 0.5)[0]                    # (50,180) -> (12.5,167.5)
TAIL_TL = qsplit(*Z_TL, 0.5)[1]                    # (12.5,12.5) -> (50,0)
TAIL_TR = qsplit(*Z_TR, 0.5)[0]                    # (50,0) -> (87.5,12.5)
# a bowl is a zero without straight sides: 4 corners, 100 tall
UP_BR = ((100, 50), (100, 100), (50, 100))         # lower-right corner of the upper bowl
UP_BL = ((50, 100), (0, 100), (0, 50))
LO_TL = ((0, 130), (0, 80), (50, 80))              # upper corners of the lower bowl
LO_TR = ((50, 80), (100, 80), (100, 130))


def crossing(a, b):
    """t on a and u on b where two quadratics meet (coarse grid, then refine)."""
    best = None
    for i in range(201):
        for j in range(201):
            d = qpoint(*a, i / 200); e = qpoint(*b, j / 200)
            dd = (d[0] - e[0]) ** 2 + (d[1] - e[1]) ** 2
            if best is None or dd < best[0]: best = (dd, i / 200, j / 200)
    _, t, u = best
    h = 1 / 200
    for _ in range(40):
        h /= 2
        cand = [(t + dt, u + du) for dt in (-h, 0, h) for du in (-h, 0, h)]
        t, u = min(cand, key=lambda tu: sum((x - y) ** 2 for x, y in zip(qpoint(*a, tu[0]), qpoint(*b, tu[1]))))
    return t, u


T3, U3 = crossing(UP_BR, LO_TR)
UP_BR_3 = qsplit(*UP_BR, T3)[0]                    # upper bowl down to the waist
LO_TR_3 = qsplit(*LO_TR, U3)[1]                    # lower bowl from the waist
WAIST = UP_BR_3[2]
TWO_DIAG = qsplit(*UP_BR, 0.5)[0]                  # (100,50) -> (87.5,87.5)
FIVE_JOIN = qsplit(*LO_TL, 0.5)[1]                 # (12.5,92.5) -> (50,80)


def M(p): return ("M", *p)
def L(p): return ("L", *p)


SMOOTH = {
    0: [[M(Z_TR[0]), Q(*Z_TR), L(Z_BR[0]), Q(*Z_BR), Q(*Z_BL), L(Z_TL[0]), Q(*Z_TL)]],
    1: [[("M", 28, 28), ("L", 62, 0), ("L", 62, 180)]],
    2: [[M(TAIL_TL[0]), Q(*TAIL_TL), Q(*Z_TR), Q(*TWO_DIAG), ("L", 0, 180), ("L", 100, 180)]],
    3: [[M(TAIL_TL[0]), Q(*TAIL_TL), Q(*Z_TR), Q(*UP_BR_3), ("L", 44, WAIST[1])],
        [M(LO_TR_3[0]), Q(*LO_TR_3), Q(*Z_BR), Q(*TAIL_BL)]],
    4: [[("M", 74, 180), ("L", 74, 0), ("L", 0, 124), ("L", 100, 124)]],
    5: [[("M", 92, 0), ("L", FIVE_JOIN[0][0], 0), L(FIVE_JOIN[0]), Q(*FIVE_JOIN), Q(*LO_TR),
         Q(*Z_BR), Q(*TAIL_BL)]],
    6: [[M(Z_BL[2]), Q(*Z_BL[::-1]), Q(*Z_BR[::-1]), Q(*LO_TR[::-1]), Q(*LO_TL[::-1]),
         L(Z_TL[0]), Q(*Z_TL), Q(*TAIL_TR)]],
    7: [[("M", 0, 0), ("L", 100, 0), ("L", 36, 180)]],
    8: None,                                       # filled from classic below
    9: [[M(Z_TR[2]), Q(*Z_TR[::-1]), Q(*Z_TL[::-1]), Q(*UP_BL[::-1]), Q(*UP_BR[::-1]),
         L(Z_BR[0]), Q(*Z_BR), Q(*TAIL_BL)]],
}
GUIDED = (2, 3, 5, 6, 9)                           # digits drawn with the zero on top (--guide)


# "classic": the first design, one quadratic per curve, drawn by eye
CLASSIC = {
    0: [[("M", 50, 0), ("Q", 100, 0, 100, 50), ("L", 100, 130), ("Q", 100, 180, 50, 180),
         ("Q", 0, 180, 0, 130), ("L", 0, 50), ("Q", 0, 0, 50, 0)]],
    1: [[("M", 28, 28), ("L", 62, 0), ("L", 62, 180)]],
    2: [[("M", 2, 46), ("Q", 4, 0, 50, 0), ("Q", 98, 0, 98, 47), ("Q", 98, 80, 62, 112),
         ("L", 2, 180), ("L", 100, 180)]],
    3: [[("M", 4, 24), ("Q", 18, 0, 50, 0), ("Q", 95, 0, 95, 44), ("Q", 95, 87, 44, 87),
         ("Q", 100, 87, 100, 133), ("Q", 100, 180, 50, 180), ("Q", 14, 180, 0, 154)]],
    4: [[("M", 74, 180), ("L", 74, 0), ("L", 0, 124), ("L", 100, 124)]],
    5: [[("M", 92, 0), ("L", 14, 0), ("L", 6, 80), ("Q", 26, 64, 52, 64),
         ("Q", 100, 64, 100, 122), ("Q", 100, 180, 50, 180), ("Q", 14, 180, 0, 156)]],
    6: [[("M", 88, 18), ("Q", 72, 0, 50, 0), ("Q", 0, 0, 0, 92), ("L", 0, 128),
         ("Q", 0, 180, 50, 180), ("Q", 100, 180, 100, 128), ("Q", 100, 78, 50, 78),
         ("Q", 0, 78, 0, 128)]],
    7: [[("M", 0, 0), ("L", 100, 0), ("L", 36, 180)]],
    8: [[("M", 50, 84), ("Q", 8, 84, 8, 42), ("Q", 8, 0, 50, 0), ("Q", 92, 0, 92, 42),
         ("Q", 92, 84, 50, 84), ("Q", 0, 84, 0, 132), ("Q", 0, 180, 50, 180),
         ("Q", 100, 180, 100, 132), ("Q", 100, 84, 50, 84)]],
    9: [[("M", 12, 162), ("Q", 28, 180, 50, 180), ("Q", 100, 180, 100, 88), ("L", 100, 52),
         ("Q", 100, 0, 50, 0), ("Q", 0, 0, 0, 52), ("Q", 0, 102, 50, 102),
         ("Q", 100, 102, 100, 52)]],
}

SMOOTH[8] = CLASSIC[8]
STYLES = {"classic": CLASSIC, "smooth": SMOOTH}


def dot(cx, cy, r):
    return [("A", cx, cy, r, 0, 360)]


# ---------------------------------------------------------------- AVM1
def P(*vals):
    b = b""
    for v in vals:
        if isinstance(v, str): b += b"\x00" + v.encode() + b"\x00"
        else: b += b"\x07" + struct.pack("<i", v)
    return b"\x96" + struct.pack("<H", len(b)) + b


GV, SV, GM, SM, CM, POP = b"\x1c", b"\x1d", b"\x4e", b"\x4f", b"\x52", b"\x17"
ADD, SUB, MUL, DIV, MOD, NOT, ARR = b"\x47", b"\x0b", b"\x0c", b"\x0d", b"\x3f", b"\x12", b"\x42"
def IF(off): return b"\x9d\x02\x00" + struct.pack("<h", off)
def JMP(off): return b"\x99\x02\x00" + struct.pack("<h", off)
def var(n): return P(n) + GV
def setv(n, expr): return P(n) + expr + SV
def native(name): return P(name, 1) + var("_global") + P("ExternalInterface") + GM + P("call") + CM
def floor(expr): return expr + P(1) + var("Math") + P("floor") + CM
def goto(clip, expr): return expr + P(1) + var(clip) + P("gotoAndStop") + CM + POP
def tens(v): return floor(var(v) + P(10) + DIV) + P(1) + ADD
def ones(v): return var(v) + P(10) + MOD + P(1) + ADD
def pad2(v): return P(1, 1) + P("", 100) + var(v) + ADD + ADD + P("substr") + CM
def array(items): return P(*reversed(items)) + P(len(items)) + ARR
def item(arr, idx): return arr + idx + GM


DAYS = ["Domenica", "Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato"]
MONTHS = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio",
          "agosto", "settembre", "ottobre", "novembre", "dicembre"]

then_ = P("SVEGLIA   ") + pad2("ah") + ADD + P(":") + ADD + pad2("am") + ADD
else_ = P("SVEGLIA SPENTA")
then_ += JMP(len(else_))
code = b"".join([
    setv("h", native("sys_getHour")), setv("m", native("sys_getMin")),
    goto("h1", tens("h")), goto("h2", ones("h")), goto("m1", tens("m")), goto("m2", ones("m")),
    setv("dateTxt", item(array(DAYS), native("sys_getWeek")) + P(" ") + ADD + native("sys_getDay") + ADD
         + P(" ") + ADD + item(array(MONTHS), native("sys_getMonth") + P(1) + SUB) + ADD
         + P(" ") + ADD + native("sys_getYear") + ADD),
    setv("ah", native("sys_getAlarmHour")), setv("am", native("sys_getAlarmMin")),
    P("alarmTxt") + native("sys_getAlarmEnable") + NOT + IF(len(then_)) + then_ + else_ + SV,
])
# One frame, never replayed (going back to frame 1 would rebuild every clip and
# make the whole clock flash): _root.onEnterFrame = function () { update };
func = b"\x9b" + struct.pack("<H", 1 + 2 + 2) + b"\x00" + struct.pack("<HH", 0, len(code)) + code
main_code = var("_root") + P("onEnterFrame") + func + SM + P(0, "stop") + b"\x3d" + POP + b"\x00"
stop = b"\x07\x00"


# ---------------------------------------------------------------- fonts, texts
def font(fid, name):
    nm = name.encode()
    return tag(48, struct.pack("<HBB", fid, 0x04, 1) + bytes([len(nm)]) + nm + struct.pack("<HH", 0, 0))


def edit_text(cid, x, y, w, h, fid, size_px, rgba, varname):
    flags1 = 0x08 | 0x04 | 0x01            # ReadOnly, HasTextColor, HasFont
    flags2 = 0x10 | 0x20                   # NoSelect, HasLayout
    body = struct.pack("<H", cid) + rect(0, w * TW, 0, h * TW) + bytes([flags1, flags2])
    body += struct.pack("<HH", fid, size_px * TW) + bytes(rgba)
    body += struct.pack("<BHHHh", 0, 0, 0, 0, 0)
    body += varname.encode() + b"\x00"
    return tag(37, body), (x, y)


def place(depth, cid, x, y, name=None, scale=None, grey=None):
    flags = 0x02 | 0x04 | (0x20 if name else 0) | (0x08 if grey is not None else 0)
    body = bytes([flags]) + struct.pack("<HH", depth, cid) + matrix(x * TW, y * TW, scale)
    if grey is not None: body += cxform_grey(grey)
    if name: body += name.encode() + b"\x00"
    return tag(26, body)


# ---------------------------------------------------------------- layout
args = [a for a in sys.argv[1:] if not a.startswith("--")]
STYLE = next((a[8:] for a in sys.argv[1:] if a.startswith("--style=")), "classic")
if STYLE not in STYLES: sys.exit(f"--style must be one of {', '.join(STYLES)}")
DIG_H = 168                       # px, big digits
S = DIG_H / 180                   # design units -> px
TOP, LEFT, PITCH = 186, 58, 114
STROKE = 5.5
WHITE, GREY = (242, 242, 240), (60, 60, 60)

tags = [tag(69, struct.pack("<I", 0)), tag(9, bytes([0, 0, 0]))]
for d, paths in STYLES[STYLE].items():
    tags.append(stroke_shape(1 + d, paths, STROKE, WHITE, S))
GUIDE = "--guide" in sys.argv and STYLE == "smooth"
if GUIDE:   # the classic zero in red, drawn over the digits being checked
    tags.append(stroke_shape(24, CLASSIC[0], 1.5, (235, 60, 50), S))
sprite = [tag(12, stop)]
shown = False
for d in range(10):
    sprite.append(tag(26, bytes([0x02 if d == 0 else 0x03]) + struct.pack("<HH", 1, 1 + d)))
    want = GUIDE and d in GUIDED
    if want and not shown: sprite.append(tag(26, bytes([0x02]) + struct.pack("<HH", 2, 24)))
    if shown and not want: sprite.append(tag(28, struct.pack("<H", 2)))
    shown = want
    sprite.append(tag(1))
sprite.append(tag(0))
tags.append(tag(39, struct.pack("<HH", 20, 10) + b"".join(sprite)))
tags.append(stroke_shape(21, [dot(0, 62, 2.5), dot(0, 118, 2.5)], 6, WHITE, S))
# a shape cannot be addressed from ActionScript: wrap the colon in a sprite
tags.append(tag(39, struct.pack("<HH", 23, 1) + tag(26, bytes([0x02]) + struct.pack("<HH", 1, 21)) + tag(1) + tag(0)))
tags.append(stroke_shape(22, [[("M", 0, 0), ("L", 466, 0)]], 1, GREY, 1))
tags.append(font(30, "_sans"))
t_date, p_date = edit_text(31, 0, 0, 520, 44, 30, 26, (200, 200, 196, 255), "dateTxt")
t_alarm, p_alarm = edit_text(32, 0, 0, 520, 30, 30, 15, (120, 120, 116, 255), "alarmTxt")
tags += [t_date, t_alarm]

xs = [LEFT, LEFT + PITCH, LEFT + 2 * PITCH + 54, LEFT + 3 * PITCH + 54]
colon_x = LEFT + 2 * PITCH + 8
tags += [
    place(10, 20, xs[0], TOP, "h1"), place(11, 20, xs[1], TOP, "h2"),
    place(12, 23, colon_x, TOP, "colon"),
    place(13, 20, xs[2], TOP, "m1"), place(14, 20, xs[3], TOP, "m2"),
    place(20, 22, LEFT, TOP + DIG_H + 38),
    place(21, 31, LEFT - 2, TOP + DIG_H + 54, "dateField"),
    place(22, 32, LEFT, TOP + DIG_H + 98, "alarmField"),
    tag(12, main_code), tag(1),
    tag(0),
]

body = rect(0, W * TW, 0, H * TW) + struct.pack("<HH", 12 << 8, 1) + b"".join(tags)
swf = b"FWS" + bytes([8]) + struct.pack("<I", 8 + len(body)) + body
out = Path(args[0]) if args else \
    Path(__file__).resolve().parent.parent / "emulator" / "custom" / f"sveglia-{STYLE}.swf"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_bytes(swf)
print(f"wrote {out} ({len(swf)} bytes)")
