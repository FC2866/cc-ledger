
import os
from PIL import Image, ImageDraw

# 工程根 = 本脚本所在目录的上一级，换机器不用改。
base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
assets = os.path.join(base, "assets", "branding")
os.makedirs(assets, exist_ok=True)

BG    = (14, 15, 19)     # #0E0F13
BLUE  = (47, 107, 255)   # #2F6BFF
WHITE = (255, 255, 255)

SS = 4  # 超采样倍数

def draw_yen(d, cx, cy, h, thick, fill):
    """以 (cx, cy) 为几何中心画一个 ￥，h 为整体高度。"""
    half = h / 2
    # 竖线
    d.rounded_rectangle([cx - thick / 2, cy - half, cx + thick / 2, cy + half],
                        radius=thick / 2, fill=fill)
    # 两道斜杠（从顶部两侧向中心下方汇聚）
    top = cy - half
    meet = cy - h * 0.06
    d.line([cx - h * 0.30, top, cx, meet], fill=fill, width=int(thick))
    d.line([cx + h * 0.30, top, cx, meet], fill=fill, width=int(thick))
    # 两道横杠
    bar_w = h * 0.62
    for y in (cy + h * 0.02, cy + h * 0.24):
        d.rounded_rectangle([cx - bar_w / 2, y - thick / 2, cx + bar_w / 2, y + thick / 2],
                            radius=thick / 2, fill=fill)

def make_mark(size_ratio, with_bg):
    """返回一张 RGBA 图：中心一块 size_ratio 的蓝色圆角方块 + 白色 ￥。"""
    S = 1024 * SS
    img = Image.new("RGBA", (S, S), (BG[0], BG[1], BG[2], 255) if with_bg else (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    side = int(S * size_ratio)
    off = (S - side) // 2
    radius = int(side * 0.235)
    d.rounded_rectangle([off, off, off + side, off + side], radius=radius, fill=BLUE)
    draw_yen(d, S / 2, S / 2, side * 0.46, side * 0.085, WHITE)
    return img.resize((1024, 1024), Image.LANCZOS)

# 1. 主图标：深色底 + 满版蓝方块（iOS 会自动裁圆角，所以留 6% 呼吸）
icon = make_mark(0.86, with_bg=True).convert("RGB")
icon.save(os.path.join(assets, "app_icon.png"))

# 2. Android 自适应前景：透明底 + 缩到 60% 安全区
fg = make_mark(0.60, with_bg=False)
fg.save(os.path.join(assets, "app_icon_foreground.png"))

# 3. 启动图 logo：透明底，同样 60%
splash = make_mark(0.60, with_bg=False).resize((768, 768), Image.LANCZOS)
splash.save(os.path.join(assets, "splash_logo.png"))

for name in ("app_icon.png", "app_icon_foreground.png", "splash_logo.png"):
    p = os.path.join(assets, name)
    im = Image.open(p)
    print(name, im.size, im.mode, os.path.getsize(p), "bytes")
