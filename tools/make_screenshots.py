#!/usr/bin/env python3
"""把 artifacts/ui_shots 里的精选截图压成宽 780 的 png，放到 docs/screenshots/。"""
import os, sys
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "artifacts", "ui_shots")
OUT = os.path.join(ROOT, "docs", "screenshots")
TARGET_W = 780

PICK = [
    ("01-dashboard.png", "home.png"),
    ("15-dashboard-light.png", "home-light.png"),
    ("03-add-transaction.png", "add-transaction.png"),
    ("06-analytics.png", "analytics.png"),
    ("62-analytics-segment-ledger.png", "ledger.png"),
    ("41-dashboard-budget-ring.png", "budget.png"),
    ("44-operation-log.png", "operation-log.png"),
    ("34-ledger-settings.png", "settings.png"),
]

os.makedirs(OUT, exist_ok=True)
rows = []
for src_name, out_name in PICK:
    src = os.path.join(SRC, src_name)
    if not os.path.isfile(src):
        print("MISS", src_name)
        continue
    im = Image.open(src).convert("RGB")
    w, h = im.size
    nh = round(h * TARGET_W / w)
    im = im.resize((TARGET_W, nh), Image.LANCZOS)
    dst = os.path.join(OUT, out_name)
    im.save(dst, "PNG", optimize=True)
    rows.append((out_name, w, h, nh, os.path.getsize(dst)))

for n, w, h, nh, b in rows:
    print(f"{n:24s} {w}x{h} -> {TARGET_W}x{nh}  {b/1024:.0f} KB")
print("total", len(rows))
