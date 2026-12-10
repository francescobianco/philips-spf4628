#!/usr/bin/env python3
"""Rebuild a verified SPF4628 firmware image from one or more LFI dumps.

The hidden area read by scripts/dump-firmware.sh holds three copies of the
firmware (at sectors 0, 22528 and 61440 on the reference frame). Each copy
starts with a 512-byte header (55 aa, version, checksum = 16-bit LE word sum
of bytes 0..509 stored at 510) and a file table in sectors 1..5: 32-byte
entries of 8.3 name, then u32 LE start sector, allocated bytes, size,
checksum = 32-bit LE word sum of the file (zero-padded to 4 bytes).

The worn NAND sometimes returns wrong data without an error, so for every
file this picks, among all dumps and all copies, a version whose checksum
matches, and writes:
  OUT.bin        one copy laid out like copy 0 (header + table + files)
  OUT.files/     each file extracted
  OUT.report.txt which source verified each file
Never writes to the frame. Exit status 1 if any file has no verified copy.
"""
import argparse
import struct
import sys
from pathlib import Path

SECTOR = 512


def sum32(b):
    b = b + b"\0" * (-len(b) % 4)
    return sum(struct.unpack(f"<{len(b) // 4}I", b)) & 0xFFFFFFFF


def header_ok(h):
    return h[:2] == b"\x55\xaa" and (sum(struct.unpack("<255H", h[:510])) & 0xFFFF) == struct.unpack("<H", h[510:512])[0]


def table(d, base):
    ents = []
    for o in range(base * SECTOR + SECTOR, base * SECTOR + 6 * SECTOR, 32):
        e = d[o:o + 32]
        if len(e) < 32 or not e[:11].strip(b"\0"):
            continue
        name = e[:8].decode("latin1").rstrip() + "." + e[8:11].decode("latin1").rstrip()
        sec, alloc, size, ck = struct.unpack("<4I", e[16:32])
        ents.append((name, sec, alloc, size, ck))
    return ents


def find_copies(d):
    return [s for s in range(0, len(d) // SECTOR) if d[s * SECTOR:s * SECTOR + 2] == b"\x55\xaa"
            and d[s * SECTOR + 4:s * SECTOR + 9] == d[4:9] and header_ok(d[s * SECTOR:(s + 1) * SECTOR])]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dumps", nargs="+", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True, help="output prefix")
    a = ap.parse_args()

    dumps = [(p.name, p.read_bytes()) for p in a.dumps]
    sources = []  # (label, data, base)
    for name, d in dumps:
        for base in find_copies(d):
            sources.append((f"{name}@{base}", d, base))
    if not sources:
        sys.exit("no firmware header found")

    # Header + table: take the most common version of sectors 0..15 among copies with a valid header.
    heads = {}
    for label, d, base in sources:
        heads.setdefault(d[base * SECTOR:(base + 16) * SECTOR], []).append(label)
    head, head_from = max(heads.items(), key=lambda kv: len(kv[1]))
    ents = table(head, 0)
    end = max(sec + alloc // SECTOR for _, sec, alloc, _, _ in ents)
    img = bytearray(end * SECTOR)
    img[:16 * SECTOR] = head

    files_dir = Path(str(a.out) + ".files")
    files_dir.mkdir(parents=True, exist_ok=True)
    report = [f"header+table from {len(head_from)} of {len(sources)} copies: {', '.join(head_from)}",
              f"{len(heads)} distinct header/table versions seen"]
    missing = []
    for name, sec, alloc, size, ck in ents:
        found = None
        for label, d, base in sources:
            t = {e[0]: e for e in table(d, base)}
            if name not in t:
                continue
            _, s2, al2, sz2, ck2 = t[name]
            blob = d[(base + s2) * SECTOR:(base + s2) * SECTOR + al2]
            if sz2 == size and ck2 == ck and sum32(blob[:size]) == ck:
                found = (label, blob)
                break
        if found:
            img[sec * SECTOR:sec * SECTOR + alloc] = found[1][:alloc]
            (files_dir / name).write_bytes(found[1][:size])
            report.append(f"OK   {name:13s} {size:8d} ck {ck:08x} from {found[0]}")
        else:
            missing.append(name)
            report.append(f"MISS {name:13s} {size:8d} ck {ck:08x} no copy matches")
    Path(str(a.out) + ".bin").write_bytes(img)
    Path(str(a.out) + ".report.txt").write_text("\n".join(report) + "\n")
    print("\n".join(report))
    print(f"{len(ents) - len(missing)}/{len(ents)} files verified; image {len(img)} bytes -> {a.out}.bin")
    sys.exit(1 if missing else 0)


if __name__ == "__main__":
    main()
