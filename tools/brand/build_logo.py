"""Draw the Chicoletti Van Miller company logo.

An original mark in the manner of a classic European confectionery house: a royal-blue oval
badge carrying a white twist-wrapped sweet under a red ribbon, next to a two-line wordmark
("Chicoletti" in rounded blue lettering, "VAN MILLER" spaced out in red). Fonts are the SIL
OFL fonts already kept for the carton art (tools/cartons/fonts); only pixels ship.

Run from the project root:  python3 tools/brand/build_logo.py

Writes to assets/brand/:
  logo.png          colour logo on transparent, for light backgrounds
  logo_reverse.png  white wordmark on transparent, for the dark UI
  logo_sign.png     colour logo on a white enamel plate with a blue rim, for 3D signs
"""
import math, os
from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
FONTS = os.path.join(ROOT, "tools", "cartons", "fonts")
OUT = os.path.join(ROOT, "assets", "brand")
S = 4  # supersampling

BLUE = (24, 62, 150, 255)
BLUE_DARK = (14, 40, 104, 255)
RED = (214, 37, 46, 255)
WHITE = (255, 255, 255, 255)
SIGN = (250, 250, 247, 255)


def font(name, size, weight=None):
    f = ImageFont.truetype(os.path.join(FONTS, name), int(size * S))
    if weight is not None:
        f.set_variation_by_axes([weight] if "Oswald" in name else [weight, 100])
    return f


def rotate(points, center, angle):
    c, s = math.cos(angle), math.sin(angle)
    return [(center[0] + (x - center[0]) * c - (y - center[1]) * s,
             center[1] + (x - center[0]) * s + (y - center[1]) * c) for x, y in points]


def emblem(draw, cx, cy, h, sweet, ribbon, badge):
    """Oval badge with a twist-wrapped sweet and a ribbon sweeping under it. Sizes in pixels at S."""
    w = h * 1.22
    draw.ellipse((cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2), fill=badge)
    rim = h * 0.035
    draw.ellipse((cx - w / 2 + rim * 2, cy - h / 2 + rim * 2, cx + w / 2 - rim * 2, cy + h / 2 - rim * 2),
                 outline=sweet, width=int(rim))
    # Ribbon: a tapering crescent swoosh under the sweet, kept inside the rim.
    layer = Image.new("L", draw.im.size, 0)
    d = ImageDraw.Draw(layer)
    d.ellipse((cx - w * 0.42, cy - h * 0.30, cx + w * 0.42, cy + h * 0.36), fill=255)
    d.ellipse((cx - w * 0.44, cy - h * 0.40, cx + w * 0.40, cy + h * 0.25), fill=0)
    clip = Image.new("L", draw.im.size, 0)
    ImageDraw.Draw(clip).ellipse((cx - w / 2 + rim * 4, cy - h / 2 + rim * 4, cx + w / 2 - rim * 4, cy + h / 2 - rim * 4), fill=255)
    layer = ImageChops.multiply(layer, clip)
    return layer, (cx, cy, w, h)


def sweet_shape(draw, cx, cy, h, fill, badge):
    """A round sweet with two pleated wrapper ends, tilted."""
    r = h * 0.17
    tilt = -0.32
    ends = []
    for side in (-1, 1):
        base_x = cx + side * r * 0.8
        tip_x = cx + side * r * 2.25
        fan = [(base_x, cy - r * 0.32), (tip_x, cy - r * 0.95), (tip_x - side * r * 0.18, cy),
               (tip_x, cy + r * 0.95), (base_x, cy + r * 0.32)]
        ends.append(rotate(fan, (cx, cy), tilt))
    for poly in ends:
        draw.polygon(poly, fill=fill)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill)
    # Pleats on the wrapper ends and a highlight swirl on the sweet.
    for side in (-1, 1):
        for k in (-0.5, 0.0, 0.5):
            a = rotate([(cx + side * r * 1.1, cy + k * r * 0.25), (cx + side * r * 2.05, cy + k * r * 1.5)], (cx, cy), tilt)
            draw.line(a, fill=badge, width=max(1, int(r * 0.07)))
    # Shine: a short curved highlight near the upper left of the sweet.
    draw.arc((cx - r * 0.72, cy - r * 0.72, cx + r * 0.72, cy + r * 0.72), 195, 245, fill=badge, width=int(r * 0.13))


def logo(word_color, sub_color, badge, sweet, ribbon, plate=None):
    h = 220 * S
    word = font("Fredoka[wdth,wght].ttf", 128, 600)
    sub = font("Oswald[wght].ttf", 50, 500)
    tracking = 15 * S
    word_box = word.getbbox("Chicoletti")
    sub_text = "VAN MILLER"
    sub_w = sum(sub.getlength(ch) for ch in sub_text) + tracking * (len(sub_text) - 1)
    text_w = max(word_box[2], sub_w)
    pad = 26 * S
    emblem_h = h - pad * 2
    emblem_w = emblem_h * 1.22
    gap = 34 * S
    width = int(pad + emblem_w + gap + text_w + pad * 1.3)
    image = Image.new("RGBA", (width, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    if plate is not None:
        r = h * 0.16
        draw.rounded_rectangle((0, 0, width - 1, h - 1), radius=r, fill=BLUE_DARK)
        draw.rounded_rectangle((7 * S, 7 * S, width - 7 * S, h - 7 * S), radius=r * 0.85, fill=plate)
        draw.rounded_rectangle((13 * S, 13 * S, width - 13 * S, h - 13 * S), radius=r * 0.75, outline=RED, width=2 * S)
    cx = pad + emblem_w / 2
    cy = h / 2
    mask, _ = emblem(draw, cx, cy, emblem_h, sweet, ribbon, badge)
    sweet_shape(draw, cx, cy - emblem_h * 0.06, emblem_h, sweet, badge)
    image.paste(Image.new("RGBA", image.size, ribbon), (0, 0), mask)
    # Wordmark: baseline-aligned two lines, the second spaced out under the first.
    tx = pad + emblem_w + gap
    word_h = word_box[3] - word_box[1]
    top = cy - (word_h + 14 * S + sub.getbbox("V")[3]) / 2
    draw.text((tx, top - word_box[1]), "Chicoletti", font=word, fill=word_color)
    x = tx + 4 * S
    y = top + word_h + 14 * S
    rule_y = y + sub.getbbox("V")[3] * 0.55
    for ch in sub_text:
        draw.text((x, y), ch, font=sub, fill=sub_color)
        x += sub.getlength(ch) + tracking
    end = tx + word_box[2]
    if x + 10 * S < end:
        draw.line((x + 6 * S, rule_y, end, rule_y), fill=sub_color, width=3 * S)
    return image.resize((width // S, h // S), Image.LANCZOS)


def main():
    os.makedirs(OUT, exist_ok=True)
    logo(BLUE, RED, BLUE, WHITE, RED).save(os.path.join(OUT, "logo.png"))
    logo(WHITE, (255, 120, 112, 255), BLUE, WHITE, RED).save(os.path.join(OUT, "logo_reverse.png"))
    logo(BLUE, RED, BLUE, WHITE, RED, plate=SIGN).save(os.path.join(OUT, "logo_sign.png"))
    print("Wrote", OUT)


if __name__ == "__main__":
    main()
