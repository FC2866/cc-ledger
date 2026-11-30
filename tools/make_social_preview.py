#!/usr/bin/env python3
"""生成 GitHub Social Preview（1280×640）。

用法： python tools/make_social_preview.py
产物：  docs/screenshots/social-preview.png
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "assets" / "branding" / "app_icon.png"
SHOT = ROOT / "docs" / "screenshots" / "home.png"
OUT = ROOT / "docs" / "screenshots" / "social-preview.png"

W, H = 1280, 640
BG_TOP = (11, 16, 32)
BG_BOTTOM = (26, 34, 62)
ACCENT = (255, 159, 10)


def gradient(size, top, bottom):
    img = Image.new("RGB", size, top)
    d = ImageDraw.Draw(img)
    for y in range(size[1]):
        t = y / max(1, size[1] - 1)
        d.line(
            [(0, y), (size[0], y)],
            fill=(
                round(top[0] + (bottom[0] - top[0]) * t),
                round(top[1] + (bottom[1] - top[1]) * t),
                round(top[2] + (bottom[2] - top[2]) * t),
            ),
        )
    return img


def load_font(size, bold=False):
    names = [
        "msyhbd.ttc" if bold else "msyh.ttc",
        "msyh.ttf",
        "simhei.ttf",
        "arialbd.ttf" if bold else "arial.ttf",
        "DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf",
    ]
    for name in names:
        for base in (Path("C:/Windows/Fonts"), Path("/usr/share/fonts"), Path("/System/Library/Fonts")):
            p = base / name
            if p.exists():
                try:
                    return ImageFont.truetype(str(p), size)
                except OSError:
                    continue
    return ImageFont.load_default()


canvas = gradient((W, H), BG_TOP, BG_BOTTOM)
d = ImageDraw.Draw(canvas)

# 背景斜纹，与 App 内底纹同一手法
stripe = Image.new("RGBA", (W, H), (0, 0, 0, 0))
sd = ImageDraw.Draw(stripe)
for x in range(-H, W + H, 26):
    sd.line([(x, H), (x + H, 0)], fill=(255, 255, 255, 7), width=2)
canvas = Image.alpha_composite(canvas.convert("RGBA"), stripe).convert("RGB")
d = ImageDraw.Draw(canvas)

# 左侧文案
x = 88
icon = Image.open(ICON).convert("RGBA").resize((96, 96), Image.LANCZOS)
canvas.paste(icon, (x, 120), icon)

d.text((x + 118, 132), "CC记账", font=load_font(50, True), fill=(255, 255, 255))
d.text((x + 120, 194), "极速记账 · 个人离线账本", font=load_font(24), fill=(178, 190, 214))

d.text((x, 274), "零后端 · 数据只在你手机上", font=load_font(40, True), fill=(255, 255, 255))
d.text((x, 336), "AES-256 加密备份，只进你自己的 WebDAV", font=load_font(28), fill=(198, 210, 232))

for i, tag in enumerate(["Flutter", "SQLite", "Riverpod", "Android"]):
    tw = d.textlength(tag, font=load_font(22))
    bx = x + i * 150
    d.rounded_rectangle([bx, 408, bx + tw + 36, 456], radius=24, outline=ACCENT, width=2)
    d.text((bx + 18, 418), tag, font=load_font(22), fill=ACCENT)

d.line([(x, 512), (x + 420, 512)], fill=(70, 84, 118), width=2)
d.text((x, 532), "MIT License  ·  1544 tests green", font=load_font(24), fill=(140, 156, 186))

# 右侧截图，带一点投影与圆角
shot = Image.open(SHOT).convert("RGBA")
target_h = 520
shot = shot.resize((round(shot.width * target_h / shot.height), target_h), Image.LANCZOS)
radius = 28
mask = Image.new("L", shot.size, 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, shot.width - 1, shot.height - 1], radius=radius, fill=255)
shot.putalpha(mask)

px = W - shot.width - 96
py = (H - shot.height) // 2

shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle(
    [px - 6, py + 10, px + shot.width + 6, py + shot.height + 16], radius=radius, fill=(0, 0, 0, 130)
)
canvas = Image.alpha_composite(canvas.convert("RGBA"), shadow.filter(ImageFilter.GaussianBlur(18)))
canvas.paste(shot, (px, py), shot)

OUT.parent.mkdir(parents=True, exist_ok=True)
canvas.convert("RGB").save(OUT, "PNG", optimize=True)
print(f"wrote {OUT.relative_to(ROOT)} {OUT.stat().st_size} bytes {canvas.size[0]}x{canvas.size[1]}")
