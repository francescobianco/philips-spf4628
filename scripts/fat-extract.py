#!/usr/bin/env python3
"""Extract files from a FAT12/16/32 image (read-only, no mtools needed).

Usage: scripts/fat-extract.py IMAGE OUTDIR [--only EXT,EXT]   e.g. --only jpg,jpeg
Long names are used when present (VFAT LFN), else 8.3. Uses the first FAT.
"""
import mmap
import struct
import sys
from pathlib import Path


def main(img, out, only=None):
    f = open(img, "rb"); d = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    bps, spc, rsv, nfat, nroot, tot16, _, fatsz = struct.unpack_from("<HBHBHHBH", d, 11)
    fat32 = fatsz == 0
    if fat32:
        fatsz, root_clus = struct.unpack_from("<I", d, 36)[0], struct.unpack_from("<I", d, 44)[0]
    fat = d[rsv * bps:(rsv + fatsz) * bps]
    root_off = (rsv + nfat * fatsz) * bps
    data_off = root_off + nroot * 32
    csize = spc * bps
    fat12 = not fat32 and (tot16 or struct.unpack_from("<I", d, 32)[0]) // spc < 4085

    def nxt(c):
        if fat12:
            v = struct.unpack_from("<H", fat, c * 3 // 2)[0]
            v = v >> 4 if c & 1 else v & 0xFFF
            return v if v < 0xFF8 else None
        if fat32:
            v = struct.unpack_from("<I", fat, c * 4)[0] & 0x0FFFFFFF
            return v if v < 0x0FFFFFF8 else None
        v = struct.unpack_from("<H", fat, c * 2)[0]
        return v if v < 0xFFF8 else None

    def chain(c):
        seen = set()
        while c and c >= 2 and c not in seen:
            seen.add(c); yield c; c = nxt(c)

    def read(c, size=None):
        b = b"".join(d[data_off + (x - 2) * csize:data_off + (x - 1) * csize] for x in chain(c))
        return b if size is None else b[:size]

    def entries(raw):
        lfn = {}
        for i in range(0, len(raw), 32):
            e = raw[i:i + 32]
            if e[0] == 0: break
            if e[0] == 0xE5: lfn = {}; continue
            if e[11] == 0x0F:
                seq = e[0] & 0x1F
                lfn[seq] = (e[1:11] + e[14:26] + e[28:32]).decode("utf-16le", "ignore").split("\0")[0]
                continue
            if e[11] & 0x08: lfn = {}; continue
            short = e[0:8].decode("latin1").rstrip() + ("." + e[8:11].decode("latin1").rstrip() if e[8:11].strip() else "")
            name = "".join(lfn[k] for k in sorted(lfn)) if lfn else short
            lfn = {}
            if name in (".", ".."): continue
            clus = struct.unpack_from("<H", e, 26)[0]
            if fat32:                           # FAT32: high 16 bits of the start cluster at 20
                clus |= struct.unpack_from("<H", e, 20)[0] << 16
            yield name, e[11], clus, struct.unpack_from("<I", e, 28)[0]

    def walk(raw, path):
        for name, attr, clus, size in entries(raw):
            name = "".join(ch for ch in name if ch.isprintable() and ch != "\uffff").strip() or f"_noname_{clus}"
            p = path / name.replace("/", "_")
            if attr & 0x10:
                p.mkdir(parents=True, exist_ok=True)
                walk(read(clus), p)
            elif only is None or p.suffix.lower().lstrip(".") in only:
                p.write_bytes(read(clus, size) if clus else b"")
                print(f"{size:9d} {p.relative_to(out)}")

    out = Path(out); out.mkdir(parents=True, exist_ok=True)
    walk(read(root_clus) if fat32 else d[root_off:data_off], out)


if __name__ == "__main__":
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        i = a.index("--only"); only = set(a[i + 1].lower().split(",")); del a[i:i + 2]
    if len(a) != 2: sys.exit(__doc__)
    main(*a, only=only)
