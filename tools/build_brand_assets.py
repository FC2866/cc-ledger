# 从用户给的原图（蓝底白背 logo）提取 alpha，重绘三张品牌资源。
# 原图：1024x1024 JPEG，白底 + 蓝色 #65A2FD 图形，图形包围盒 x221-896 / y208-793。
import os
from PIL import Image

SRC = r"C:/Users/75983/.local/state/billion-context/retrieve/img/session-743140b7-1506-4ddf-9c11-75cb6e1a7a29/m17848-27bcc551.jpg"
OUT = "assets/branding"
BLUE = (101, 162, 253)          # 原图主色 #65A2FD
BASE = 255 - BLUE[0]            # 红通道分离度最大（255-101=154），用它反推覆盖率

os.makedirs(OUT, exist_ok=True)


def art_rgba() -> Image.Image:
    """把 JPEG 反解成「纯色蓝 + 覆盖率 alpha」的干净 RGBA 图形。"""
    im = Image.open(SRC).convert("RGB")
    w, h = im.size
    src = im.load()
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dst = out.load()
    for y in range(h):
        for x in range(w):
            r = src[x, y][0]
            a = (255 - r) / BASE
            if a <= 0.02:
                continue
            if a > 1.0:
                a = 1.0
            dst[x, y] = (BLUE[0], BLUE[1], BLUE[2], int(round(a * 255)))
    return out.crop(out.getbbox())


def place(art: Image.Image, box: float, canvas: int = 1024, bg=None) -> Image.Image:
    """等比缩放到 box（图形最长边占比），居中。bg=None 走透明。"""
    aw, ah = art.size
    scale = (canvas * box) / max(aw, ah)
    nw, nh = max(1, round(aw * scale)), max(1, round(ah * scale))
    small = art.resize((nw, nh), Image.LANCZOS)
    layer = Image.new("RGBA", (canvas, canvas), bg if bg else (0, 0, 0, 0))
    layer.alpha_composite(small, ((canvas - nw) // 2, (canvas - nh) // 2))
    return layer


art = art_rgba()
print("art bbox:", art.size)

# 1) 桌面图标：白底 + 蓝图形，图形最长边占 68%
icon = place(art, 0.68, bg=(255, 255, 255, 255))
icon.save(os.path.join(OUT, "app_icon.png"))

# 2) 自适应图标前景：透明底，图形最长边占 56%（Android 安全区 66%，留余量）
fg = place(art, 0.56)
fg.save(os.path.join(OUT, "app_icon_foreground.png"))

# 3) 启动图：深底 #0F1115 上放蓝色图形，最长边占 52%
splash = place(art, 0.52)
splash.save(os.path.join(OUT, "splash_logo.png"))

for name in ("app_icon.png", "app_icon_foreground.png", "splash_logo.png"):
    p = os.path.join(OUT, name)
    print(name, os.path.getsize(p), Image.open(p).mode, Image.open(p).size)
