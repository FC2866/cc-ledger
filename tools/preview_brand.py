from PIL import Image
import os
OUT = "assets/branding"
icon = Image.open(os.path.join(OUT, "app_icon.png")).convert("RGBA")
fg = Image.open(os.path.join(OUT, "app_icon_foreground.png")).convert("RGBA")
sp = Image.open(os.path.join(OUT, "splash_logo.png")).convert("RGBA")
# 三合一：白底方形 icon | 深底圆形裁切（模拟自适应遮罩） | 深底启动
body = Image.new("RGBA", (1024 * 3 + 64, 1024), (24, 24, 24, 255))
body.alpha_composite(icon.resize((1024, 1024), Image.LANCZOS), (0, 0))
circle = Image.new("RGBA", (1024, 1024), (15, 17, 21, 255))
stage = Image.new("RGBA", (1024, 1024), (15, 17, 21, 255))
stage.alpha_composite(fg, (0, 0))
mask = Image.new("L", (1024, 1024), 0)
from PIL import ImageDraw
ImageDraw.Draw(mask).ellipse((0, 0, 1023, 1023), fill=255)
circle.paste(stage, (0, 0), mask)
body.alpha_composite(circle, (1024 + 32, 0))
body.alpha_composite(sp, (1024 * 2 + 64, 0))
body.convert("RGB").save("artifacts/brand_preview.png", quality=92)
print("preview ok", os.path.getsize("artifacts/brand_preview.png"))
