#!/usr/bin/env python3
"""Copy the shared data into index.html, so the web app stays a single file.

Run from anywhere:  python3 tools/build-web.py
Source of truth:    ios/Sources/TummyGrumbles/Resources/{tummy_data,nzfcd_v1}.json
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "ios/Sources/TummyGrumbles/Resources"


def pack(value):
    # "<" is escaped so no food name could ever close the script tag.
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")


data = json.loads((RES / "tummy_data.json").read_text("utf-8"))
foods = json.loads((RES / "nzfcd_v1.json").read_text("utf-8"))
blocks = {
    "tummy-data": pack(data),
    "food-data": pack([[f["icon"], f["name"], f["category"], f["fatG"]] for f in foods]),
}

page = ROOT / "index.html"
html = page.read_text("utf-8")
for block_id, body in blocks.items():
    pattern = rf'(<script id="{block_id}" type="application/json">).*?(</script>)'
    html, hits = re.subn(pattern, lambda m: m[1] + body + m[2], html, count=1, flags=re.S)
    if hits != 1:
        raise SystemExit(f"Couldn't find the {block_id} block in index.html")
page.write_text(html, "utf-8")
print(f"index.html updated: {len(data['triggers'])} triggers, {len(foods)} foods, {page.stat().st_size // 1024} KB")
