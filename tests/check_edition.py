"""Offline smoke test on a local EPUB and matching guide. No provider or device."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "mac"))
from epub_ru import Book


def check(guide, epub):
    book = Book(epub)
    data = json.loads(guide.read_bytes())
    if data["sha256"] != book.id:
        raise ValueError("EPUB and guide do not match")
    # Include internal UTF-16 boundaries independently of the mention index.
    extra = {}
    for xp in [s["xp"] for s in data["steps"]] + list(data.get("introductions", {}).values()):
        if isinstance(xp, str) and re.search(r"/text\(\)\.[1-9]\d*$", xp):
            path, offset = xp.rsplit(".", 1)
            extra.setdefault(path + ".0", set()).add(int(offset))
    segments = []
    for block in book.blocks:
        raw = block.raw.encode("utf-16-le")
        start, xp = 0, block.xp
        for offset in sorted(extra.get(xp, ())):
            if offset > book.text_units[block.key]:
                raise ValueError("Boundary outside the EPUB text node")
            segments.append([xp, raw[start:2*offset].decode("utf-16-le")])
            xp, start = block.xp[:-1] + str(offset), 2*offset
        segments.append([xp, raw[start:].decode("utf-16-le")])
    with tempfile.TemporaryDirectory() as work:
        subprocess.run(["luajit", "tests/edition.lua", str(guide.resolve()), book.id, work],
                       input=json.dumps(segments, ensure_ascii=False).encode(), cwd=ROOT, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("guide", type=Path)
    parser.add_argument("epub", type=Path)
    args = parser.parse_args()
    check(args.guide, args.epub)
