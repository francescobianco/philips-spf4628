#!/usr/bin/env python3
"""Build and check an SD upgrade file for the Philips SPF46x8 frames.

The frame's UPGRADE.APP looks for E:\\Philips_SPF46x8e.BIN in the card root and
hands it to UPGRADE.DRV, which expects an "ActionsFirmware" container
(reverse-engineered, see firmware/PROTOCOLLO.md):

  0x000  "ActionsFirmware\\0", "UpdateVer:v1.12\\0"
  0x020+ 32-byte items: type(4) name(12) offset(u32) size(u32) para1(u32) para2(u32)
         "CHECKSUM": offset 0x40, size = file length - 0x40, para2 = 32-bit LE
                     word sum of that range (para1 != 0 would mean a scrambled header)
         "FIRM":     the LFI image (header + file table + modules); para1 = bytes
                     to write (0 = size)
  Items are looked up by their first 4 bytes, 32 slots from offset 0.

build: only CHECKSUM and FIRM. With no MBREC/BREC item, Write_MBREC and
Write_BREC stop with "Item is not found" before writing, so the boot loader
is left alone. The photo disk is reformatted only if the capacities in the
LFI header (0x80..0x98) move its offset; check compares them with a
reference LFI read from the frame.

check: replays UPGRADE.DRV's checks on any container (also an official one).
Never talks to the frame.
"""
import argparse
import struct
import sys
from pathlib import Path

ITEM = struct.Struct("<4s12s4I")


def sum32(b):
    b = b + b"\0" * (-len(b) % 4)
    return sum(struct.unpack(f"<{len(b) // 4}I", b)) & 0xFFFFFFFF


def slots(d):
    for i in range(32):
        t, name, off, size, p1, p2 = ITEM.unpack_from(d, i * 32)
        yield t, name.split(b"\0")[0].decode("latin1"), off, size, p1, p2, i * 32


def items(d):
    """First slot per 4-byte type, as FUN_05200874 finds it."""
    out = {}
    for t, name, off, size, p1, p2, at in slots(d):
        out.setdefault(t, (at, name, off, size, p1, p2))
    return out


def relayout(hdr, firm_size, udat_p1, iso_size, logical, bs):
    """FUN_0520168c: the upgrade recomputes the capacities in the LFI header.
    Returns the new caps 0x80..0x9c, or None ("flash's capability not enough")."""
    up = lambda n: -(-n // bs) * bs
    c = list(struct.unpack_from("<8I", hdr, 0x80))  # Scode Scodebak Appinfo Lic Mi Dsp Auto Ucode
    s = up(firm_size) >> 9
    if logical < s: return None
    c[0] = s; left = logical - s
    if c[1]:
        if left < s: return None
        c[1] = s; left -= s
    c[2] = up(c[2] << 9) >> 9
    if left < c[2]: return None
    left -= c[2]
    if c[3]: c[3] = s
    if left < c[3]: return None
    left -= c[3]
    c[4] = up(udat_p1) >> 9
    if left < c[4]: return None
    left -= c[4]
    if c[5]: c[5] = up(udat_p1) >> 9
    if left < c[5]: return None
    left -= c[5]
    c[6] = up(iso_size) >> 9
    if left < c[6]: return None
    c[7] = ((left - c[6]) * 512 // bs) * (bs >> 9)
    return c


def lfi_caps(h):
    caps = struct.unpack_from("<7I", h, 0x80)  # Scode, Scodebak, Appinfo, Lic, Mi, Dsp, Auto
    return caps, sum(caps[:6]) + caps[6]


def build(lfi_path, out_path, ref=None):
    """With ref (the frame's current LFI header) try to keep the layout: FIRM size
    = current Scodecap (file padded), plus a UDAT item of size 0 (nothing written
    to the user area) whose para1 = current Micap, which FUN_0520168c uses for
    Micap and Dspcap."""
    lfi = Path(lfi_path).read_bytes()
    if lfi[:2] != b"\x55\xaa":
        sys.exit("not an LFI image (no 55aa header)")
    if len(lfi) % 512:
        lfi += b"\0" * (-len(lfi) % 512)
    firm_off = 0x400
    wlen = len(lfi)
    hdr = bytearray(firm_off)
    hdr[0:16] = b"ActionsFirmware\0"
    hdr[16:32] = b"UpdateVer:v1.12\0"
    if ref is not None:
        rc = struct.unpack_from("<8I", ref, 0x80)
        if rc[0] * 512 < wlen:
            sys.exit("image larger than the frame's Scodecap")
        lfi += b"\0" * (rc[0] * 512 - wlen)
        ITEM.pack_into(hdr, 0x60, b"UDAT", b"", 0, 0, rc[4] * 512, 0)
    total = firm_off + len(lfi)
    ITEM.pack_into(hdr, 0x40, b"FIRM", b"", firm_off, len(lfi), wlen, 0)
    body = bytes(hdr[0x40:]) + lfi
    ITEM.pack_into(hdr, 0x20, b"CHEC", b"KSUM", 0x40, total - 0x40, 0, sum32(body))
    data = bytes(hdr) + lfi
    Path(out_path).write_bytes(data)
    return data


def check(d, ref=None):
    ok = True
    def say(good, msg):
        nonlocal ok
        ok &= good
        print(("ok   " if good else "FAIL ") + msg)
    say(d[:15] == b"ActionsFirmware", "container magic 'ActionsFirmware'")
    it = items(d[:0x400])
    if b"CHEC" not in it:
        say(False, "CHECKSUM item in the first 0x400 bytes"); return False
    _, name, off, size, p1, ck = it[b"CHEC"]
    say(name.startswith("KSUM"), f"CHECKSUM item at 0x{it[b'CHEC'][0]:x}")
    say(p1 == 0, f"para1 = {p1} (0 = header not scrambled)")
    s = sum32(d[off:off + size])
    say(s == ck and off + size == len(d), f"sum32 LE of 0x{off:x}+0x{size:x} = 0x{s:08x}, stored 0x{ck:08x}, file 0x{len(d):x}")
    for t in ("mbrec", "brec"):
        hits = [f"{k.decode('latin1')}/{n}" for k, n, *_ in slots(d[:0x400]) if n == t]
        print(f"info {t} item: {'present ' + str(hits) + ' -> boot loader rewritten if type = boot disk' if hits else 'absent -> Write_' + t.upper() + ' stops before writing'}")
    if b"FIRM" not in it:
        say(False, "FIRM item"); return ok
    _, _, foff, fsize, fp1, _ = it[b"FIRM"]
    wlen = fp1 or fsize
    lfi = d[foff:foff + fsize]
    say(foff + fsize <= len(d) and wlen and wlen <= fsize, f"FIRM at 0x{foff:x} size 0x{fsize:x} write 0x{wlen:x}")
    if lfi[:2] == b"\x55\xaa":
        caps, udisk = lfi_caps(lfi)
        print(f"info LFI header caps {caps}, version {lfi[4:17]!r}")
        if ref is not None:
            udat = it.get(b"UDAT"); iso = it.get(b"ISO\0")
            udat_p1 = udat[4] if udat else 0
            rcaps = struct.unpack_from("<8I", ref, 0x80); logical = struct.unpack_from("<I", ref, 0xa0)[0]
            rudisk = sum(rcaps[:7])
            print(f"info frame now: caps {list(rcaps)}, Logicalcap {logical}, photo disk offset {rudisk}, exposed {rcaps[7]}")
            print("info the upgrade recomputes the caps (FUN_0520168c) with the NAND block size, unknown here:")
            safe = []
            for kb in (16, 32, 64, 128, 256, 512, 1024, 2048):
                c = relayout(lfi, fsize, udat_p1, iso[3] if iso else 0, logical, kb * 1024)
                if c is None:
                    print(f"     block {kb:4} KiB: flash's capability not enough"); continue
                off = sum(c[:7])
                same = off == rudisk and c[7] >= rcaps[7]
                safe.append(same)
                print(f"     block {kb:4} KiB: caps {c[:7]} offset {off} {'=' if off == rudisk else '!= -> photo disk FORMATTED,'} exposed {c[7]} ({c[7] - rcaps[7]:+d})")
            say(all(safe) and safe, "layout preserved for every block size (no format, photo disk not shrunk)")
    else:
        print("info FIRM payload is not an LFI (55aa) image: Linux-type firmware, caps not checked")
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build"); b.add_argument("lfi"); b.add_argument("out"); b.add_argument("--ref")
    c = sub.add_parser("check"); c.add_argument("file"); c.add_argument("--ref")
    a = ap.parse_args()
    ref = Path(a.ref).read_bytes()[:512] if a.ref else None
    if a.cmd == "build":
        d = build(a.lfi, a.out, Path(a.ref).read_bytes()[:512] if a.ref else None)
        print(f"wrote {a.out} ({len(d)} bytes)")
    else:
        d = Path(a.file).read_bytes()
    sys.exit(0 if check(d, ref) else 1)


if __name__ == "__main__":
    main()
