#!/usr/bin/env python3
"""Inventory a local firmware candidate without extracting or executing it."""
import argparse
import hashlib
import json
import stat
import zipfile
from pathlib import Path


def inventory(path):
    if not stat.S_ISREG(path.stat().st_mode):
        raise ValueError("expected a regular file")
    digest = hashlib.sha256()
    with path.open("rb") as source:
        header = source.read(64)
        digest.update(header)
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    result = {
        "filename": path.name,
        "size": path.stat().st_size,
        "sha256": digest.hexdigest(),
        "first_64_bytes_hex": header.hex(),
    }
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            result["zip_directory"] = [
                {"name": item.filename, "size": item.file_size,
                 "compressed_size": item.compress_size, "crc32": f"{item.CRC:08x}"}
                for item in archive.infolist()
            ]
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(inventory(args.file), indent=2))
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f"{args.file}: {error}\n")
