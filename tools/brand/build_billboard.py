"""Poster for the roadside billboard at the main gate (world/grounds_models.gd, _billboard).

Composes assets/brand/logo.png (made by build_logo.py, run that first) on a warm white
poster with the product range underneath and the brand blue/red bands, at the billboard's
12 x 4.8 m proportions (2.5 : 1). Fonts are the OFL fonts in tools/cartons/fonts.

Run from the project root:  python3 tools/brand/build_billboard.py
Writes assets/brand/billboard.png (2048 x 820).
"""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
FONTS = os.path.join(ROOT, "tools", "cartons", "fonts")
OUT = os.path.join(ROOT, "assets", "brand")
W, H = 2048, 820
BLUE = (24, 62, 150)
RED = (214, 37, 46)
PAPER = (250, 248, 242)


def main():
    poster = Image.new("RGB", (W, H), PAPER)
    draw = ImageDraw.Draw(poster)
    # Brand bands: blue along the bottom with a thin red rule above it.
    draw.rectangle((0, H - 150, W, H), fill=BLUE)
    draw.rectangle((0, H - 168, W, H - 156), fill=RED)
    # Logo, as large as fits above the bands.
    logo = Image.open(os.path.join(OUT, "logo.png")).convert("RGBA")
    width = int(W * 0.80)
    height = int(logo.height * width / logo.width)
    logo = logo.resize((width, height), Image.LANCZOS)
    top = (H - 168 - height) // 2
    poster.paste(logo, ((W - width) // 2, top), logo)
    # Product range in the blue band.
    font = ImageFont.truetype(os.path.join(FONTS, "Oswald[wght].ttf"), 86)
    font.set_variation_by_axes([500])
    text = "WAFERS   ·   CHOCOLATE   ·   CHEWING GUM"
    box = draw.textbbox((0, 0), text, font=font)
    draw.text(((W - (box[2] - box[0])) // 2 - box[0], H - 75 - (box[1] + box[3]) // 2), text,
              font=font, fill=(255, 255, 255))
    poster.save(os.path.join(OUT, "billboard.png"))
    print("wrote", os.path.join(OUT, "billboard.png"))


if __name__ == "__main__":
    main()
