"""Print artwork for the panned-nut line: retail pouch prints and machine nameplates.

Writes to assets/nuts/:
  pouch_<code>.png   1024 x 768 atlas per panned-nut product. Left half (0, 0, 512, 768) is the
                     front of the pack, right half (512, 0, 512, 768) the back. The pouch and
                     pillow-bag meshes from tools/blender/build_nut_line.py map onto it, so keep
                     the two in step: the top 7 % is the seal, a stand-up pouch's bottom 15 %
                     folds into its gusset, a pillow bag's bottom 7 % is the crimped end seal.
  roaster_plate.png  nameplate of Nut Roaster 01 (1024 x 384)
  packer_plate.png   nameplate of Pouch Packer 01 (1024 x 384)

Brands (Golden Grove, Rainbow Rollers, Chicoletti Confetti), drawings and copy are original.
Fonts are the SIL OFL fonts kept in tools/cartons/fonts. Run from the project root:

    python3 tools/nuts/build_nut_art.py [preview.png]
"""
import json, math, os, random, sys
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools", "cartons"))
import build_cartons as art  # noqa: E402  (shared Canvas, fonts, colour helpers)

from build_cartons import Canvas, font, hexc, dark, light, mix, luminance  # noqa: E402

OUT = os.path.join(ROOT, "assets", "nuts")
S = art.S
W, H = 1024, 768
FRONT = (0, 0, 512, 768)
BACK = (512, 0, 512, 768)
GOLD = (212, 170, 78)
GOLD_DARK = (150, 112, 40)
CREAM = (250, 244, 228)
INK = (34, 30, 28)
CANDY = [(226, 58, 52), (245, 140, 40), (250, 206, 60), (70, 170, 80), (50, 120, 205), (150, 80, 170)]
PASTEL = [(246, 206, 220), (204, 236, 214), (220, 208, 240), (252, 240, 190), (250, 250, 246), (200, 226, 246)]


def logo(name):
    return Image.open(os.path.join(ROOT, "assets", "brand", name)).convert("RGBA")


def paste_logo(image, c, cx, cy, width, name="logo.png"):
    mark = logo(name)
    w = int(width * S)
    h = int(mark.height * w / mark.width)
    mark = mark.resize((w, h), Image.LANCZOS)
    x, y = c.p(cx, cy)
    image.paste(mark, (int(x - w / 2), int(y - h / 2)), mark)


# ------------------------------------------------------------------ product drawings

def choc_nut(c, cx, cy, r, base, rng, almond=False):
    """A glossy panned piece: body, darker lower edge, soft highlight."""
    rx, ry = (r * 1.35, r * 0.85) if almond else (r, r * 0.94)
    angle = rng.uniform(-0.5, 0.5)
    pts = []
    for k in range(40):
        t = k / 40 * math.tau
        x, y = math.cos(t) * rx, math.sin(t) * ry
        if almond:
            x *= 1.0 + 0.18 * math.cos(t)
        pts.append((cx + x * math.cos(angle) - y * math.sin(angle), cy + x * math.sin(angle) + y * math.cos(angle)))
    c.poly(pts, dark(base, 0.25))
    inner = [(cx + (x - cx) * 0.9, cy - r * 0.06 + (y - cy) * 0.9) for x, y in pts]
    c.poly(inner, base)
    c.ellipse(cx - rx * 0.3, cy - ry * 0.42, rx * 0.32, ry * 0.18, light(base, 0.55))
    c.ellipse(cx - rx * 0.38, cy - ry * 0.48, rx * 0.1, ry * 0.07, light(base, 0.85))


def heap(c, x0, y0, x1, y1, colours, rng, r, almond=False, count=26):
    for _ in range(count):
        x = rng.uniform(x0 + r, x1 - r)
        # Pile up towards the bottom of the window.
        y = y1 - r - (rng.random() ** 1.7) * (y1 - y0 - 2 * r)
        choc_nut(c, x, y, r * rng.uniform(0.85, 1.12), rng.choice(colours), rng, almond)


def sprig(c, cx, cy, s, leaf_col, nut=True):
    """A hazelnut sprig: two serrated leaves and a husked nut."""
    for angle, length in ((-0.9, 1.0), (0.5, 0.85)):
        pts = []
        for k in range(21):
            t = k / 20
            w = math.sin(t * math.pi) * 0.32 * (1 + 0.12 * math.sin(t * 40))
            pts.append((t, w))
        pts += [(t, -w) for t, w in reversed(pts)]
        out = []
        for t, w in pts:
            x, y = t * s * length, w * s * length
            out.append((cx + x * math.cos(angle) - y * math.sin(angle), cy + x * math.sin(angle) + y * math.cos(angle)))
        c.poly(out, leaf_col)
        c.line([(cx, cy), (cx + s * length * math.cos(angle), cy + s * length * math.sin(angle))], dark(leaf_col, 0.3), 2)
    if nut:
        art.hazelnut(c, cx - s * 0.05, cy + s * 0.15, s * 0.32)


def almond_icon(c, cx, cy, r):
    pts = []
    for k in range(40):
        t = k / 40 * math.tau
        x, y = math.cos(t) * r * 0.62, math.sin(t) * r
        x *= 1.0 - 0.35 * max(0.0, -math.sin(t))
        pts.append((cx + x, cy + y))
    c.poly(pts, (176, 118, 70))
    for k in range(5):
        y = cy - r * 0.6 + k * r * 0.3
        c.line([(cx - r * 0.25, y), (cx + r * 0.2, y + r * 0.08)], (140, 88, 48), 2)
    c.ellipse(cx - r * 0.18, cy - r * 0.35, r * 0.12, r * 0.25, (210, 160, 110))


def peanut_icon(c, cx, cy, r):
    for dy in (-r * 0.5, r * 0.5):
        c.ellipse(cx, cy + dy, r * 0.55, r * 0.6, (214, 172, 112))
    c.ellipse(cx, cy, r * 0.42, r * 0.3, (214, 172, 112))
    for k in range(6):
        y = cy - r * 0.9 + k * r * 0.36
        c.line([(cx - r * 0.35, y), (cx + r * 0.35, y)], (176, 132, 78), 2)


def window(c, x0, y0, x1, y1, frame, fill):
    """An arched clear window into the pack, with a printed frame."""
    r = (x1 - x0) / 2
    c.d.rounded_rectangle(c.box(x0 - 8, y0 - 8, x1 + 8, y1 + 8), radius=int((r + 8) * S), fill=frame)
    c.d.rounded_rectangle(c.box(x0, y0, x1, y1), radius=int(r * S), fill=fill)


def windowed_heap(image, c, x0, y0, x1, y1, frame, fill, colours, rng, r, almond=False, count=24):
    window(c, x0, y0, x1, y1, frame, fill)
    # Draw the heap on a layer and keep it inside the window.
    layer = Image.new("RGBA", image.size, (0, 0, 0, 0))
    lc = Canvas(layer, (c.ox, c.oy, c.w, c.h))
    heap(lc, x0, y0 + (y1 - y0) * 0.25, x1, y1, colours, rng, r, almond, count)
    mask = Image.new("L", image.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(c.box(x0, y0, x1, y1), radius=int((x1 - x0) / 2 * S), fill=255)
    alpha = Image.composite(layer.split()[3], Image.new("L", image.size, 0), mask)
    layer.putalpha(alpha)
    image.paste(layer, (0, 0), layer)
    # Window glare.
    c.line([(x0 + (x1 - x0) * 0.18, y0 + (y1 - y0) * 0.2), (x0 + (x1 - x0) * 0.3, y0 + (y1 - y0) * 0.08)],
        (255, 255, 255), 5)


# ------------------------------------------------------------------ shared panels

def seal_band(c, col, notch=True, top=True, height=54):
    y0 = 0 if top else c.h - height
    c.rect(0, y0, c.w, y0 + height, dark(col, 0.18))
    for x in range(0, int(c.w), 10):
        c.line([(x, y0 + 4), (x, y0 + height - 4)], dark(col, 0.28), 2)
    if notch and top:
        for x in (16, c.w - 16):
            c.poly([(x - 9, height + 6), (x + 9, height + 6), (x, height + 22)], dark(col, 0.45))
        c.line([(30, height + 14), (c.w - 30, height + 14)], light(col, 0.35), 2)


def gusset(c, col, height=115):
    c.rect(0, c.h - height, c.w, c.h, dark(col, 0.12))
    c.line([(0, c.h - height), (c.w, c.h - height)], dark(col, 0.3), 3)


def back_panel(image, c, p, brand, colour, ingredients, allergens, rng, pillow=False):
    c.rect(0, 0, c.w, c.h, CREAM)
    seal_band(c, colour, notch=not pillow)
    if pillow:
        seal_band(c, colour, notch=False, top=False)
    else:
        gusset(c, colour)
    c.rect(0, 60, c.w, 132, colour)
    c.text(c.w / 2, 96, brand, c.fit(brand, "Oswald[wght].ttf", 40, c.w - 60, 600), (255, 255, 255))
    y = 160
    c.text(34, y, "INGREDIENTS", font("Oswald[wght].ttf", 22, 700), INK, anchor="lm")
    y += 22
    words = ingredients.split(" ")
    line = ""
    f = font("Oswald[wght].ttf", 17, 400)
    for word in words:
        trial = (line + " " + word).strip()
        if c.d.textlength(trial, font=f) / S > c.w - 70:
            c.text(34, y + 12, line, f, (60, 56, 52), anchor="lm")
            y += 22
            line = word
        else:
            line = trial
    c.text(34, y + 12, line, f, (60, 56, 52), anchor="lm")
    y += 34
    c.rect(28, y, c.w - 28, y + 40, light(colour, 0.8))
    c.text(40, y + 20, "ALLERGENS: " + allergens, c.fit("ALLERGENS: " + allergens, "Oswald[wght].ttf", 19, c.w - 90, 700),
        dark(colour, 0.4), anchor="lm")
    y += 52
    # Nutrition table.
    c.text(34, y, "NUTRITION  per 100 g", font("Oswald[wght].ttf", 20, 700), INK, anchor="lm")
    y += 16
    rows = [("Energy", "%d kJ / %d kcal" % (rng.randint(2150, 2350), rng.randint(515, 560))), ("Fat", "%.1f g" % rng.uniform(28, 38)),
        ("  of which saturates", "%.1f g" % rng.uniform(8, 16)), ("Carbohydrate", "%.1f g" % rng.uniform(40, 55)),
        ("  of which sugars", "%.1f g" % rng.uniform(34, 50)), ("Protein", "%.1f g" % rng.uniform(7, 12)), ("Salt", "0.1 g")]
    for name, value in rows:
        c.line([(34, y), (c.w - 34, y)], (190, 182, 170), 1)
        c.text(40, y + 13, name, font("Oswald[wght].ttf", 15, 400), (50, 46, 42), anchor="lm")
        c.text(c.w - 40, y + 13, value, font("Oswald[wght].ttf", 15, 500), (50, 46, 42), anchor="rm")
        y += 25
    c.line([(34, y), (c.w - 34, y)], (190, 182, 170), 1)
    y += 12
    paste_logo(image, c, 140, y + 24, 210)
    c.text(140, y + 62, "Chicoletti Van Miller · Confectioners since 1931", font("Oswald[wght].ttf", 11, 400), (90, 84, 78))
    art.barcode(c, c.w - 200, y + 4, 150, 40, p["code"] + "pouch")
    y += 76
    c.rect(34, y, 220, y + 46, None, outline=(150, 142, 130), width=2)
    c.text(127, y + 14, "BEST BEFORE", font("Oswald[wght].ttf", 13, 600), (110, 104, 96))
    c.text(127, y + 32, "%02d.%02d.2027  L%04d" % (rng.randint(1, 28), rng.randint(1, 12), rng.randint(100, 9999)),
        font("Oswald[wght].ttf", 14, 500), INK)
    # Recycling mark: three chasing arrows in a triangle.
    rx, ry = c.w - 90, y + 24
    for k in range(3):
        a = -math.pi / 2 + k * math.tau / 3
        b = a + math.tau / 3
        p0 = (rx + math.cos(a) * 22, ry + math.sin(a) * 22)
        p1 = (rx + math.cos(b) * 22, ry + math.sin(b) * 22)
        c.line([p0, (p0[0] + (p1[0] - p0[0]) * 0.7, p0[1] + (p1[1] - p0[1]) * 0.7)], (90, 120, 90), 4)
    c.text(rx, ry + 2, "5", font("Oswald[wght].ttf", 14, 700), (90, 120, 90))
    c.text(rx, ry + 34, "PP", font("Oswald[wght].ttf", 12, 600), (90, 120, 90))


# ------------------------------------------------------------------ fronts

def golden_grove(image, c, p, rng, nut, title, subtitle, cocoa=None):
    col = hexc(p["package_color"])
    coat = hexc(p["coating_color"])
    # Rich vertical gradient.
    for y in range(0, int(c.h), 4):
        c.rect(0, y, c.w, y + 4, mix(light(col, 0.12), dark(col, 0.28), y / c.h))
    # Fine diagonal guilloche lines.
    for k in range(-20, 40):
        x = k * 26
        c.line([(x, 0), (x + 260, c.h)], light(col, 0.06), 1)
    seal_band(c, col)
    gusset(c, col)
    c.rect(18, 72, c.w - 18, c.h - 128, None, outline=GOLD, width=3)
    c.rect(26, 80, c.w - 26, c.h - 136, None, outline=GOLD_DARK, width=1)
    paste_logo(image, c, c.w / 2, 116, 210, "logo_reverse.png")
    c.text(c.w / 2, 196, "Golden Grove", font("Lobster-Regular.ttf", 74), GOLD, shadow=(3, 4, dark(col, 0.55)))
    c.line([(110, 244), (c.w - 110, 244)], GOLD, 2)
    c.text(c.w / 2, 266, "SINCE 1931 · PANNED BY HAND", font("Oswald[wght].ttf", 15, 500), light(GOLD, 0.35))
    pieces = [coat, light(coat, 0.06), dark(coat, 0.08)]
    windowed_heap(image, c, 96, 290, c.w - 96, 500, GOLD, (238, 230, 214), pieces, rng, 25, nut == "almond", 26)
    if nut == "hazelnut":
        sprig(c, 92, 452, 70, (98, 140, 72))
    else:
        almond_icon(c, 84, 466, 44)
    c.text(c.w / 2, 536, title, c.fit(title, "Oswald[wght].ttf", 40, c.w - 70, 700), CREAM)
    c.text(c.w / 2, 580, subtitle, c.fit(subtitle, "Lobster-Regular.ttf", 50, c.w - 80), GOLD,
        shadow=(2, 3, dark(col, 0.55)))
    if cocoa:
        c.ellipse(c.w - 74, 330, 46, 46, GOLD)
        c.ellipse(c.w - 74, 330, 40, 40, dark(col, 0.25))
        c.text(c.w - 74, 322, cocoa, font("Oswald[wght].ttf", 24, 700), GOLD)
        c.text(c.w - 74, 346, "COCOA", font("Oswald[wght].ttf", 11, 600), GOLD)
    c.text(c.w - 46, 630, "%d g ℮" % round(p["pack_kg"] * 1000), font("Oswald[wght].ttf", 24, 600), CREAM, anchor="rm")
    c.text(46, 630, "Roasted in-house", font("Lobster-Regular.ttf", 22), light(GOLD, 0.3), anchor="lm")


def rainbow_rollers(image, c, p, rng):
    col = hexc(p["package_color"])
    c.rect(0, 0, c.w, c.h, col)
    # Sunburst rays from the pile.
    cx, cy = c.w / 2, c.h * 0.78
    for k in range(28):
        a0 = k / 28 * math.tau
        a1 = a0 + math.tau / 56
        c.poly([(cx, cy), (cx + math.cos(a0) * 900, cy + math.sin(a0) * 900), (cx + math.cos(a1) * 900, cy + math.sin(a1) * 900)],
            light(col, 0.22))
    seal_band(c, col, notch=False)
    seal_band(c, col, notch=False, top=False, height=54)
    c.rect(c.w / 2 - 120, 74, c.w / 2 + 120, 140, (255, 255, 255), radius=33)
    paste_logo(image, c, c.w / 2, 107, 200)
    f = font("Fredoka[wdth,wght].ttf", 92, 700)
    word = "Rainbow"
    x = c.w / 2 - c.d.textlength(word, font=f) / S / 2
    for k, ch in enumerate(word):
        wch = c.d.textlength(ch, font=f) / S
        y = 214 + math.sin(k * 0.9) * 8
        c.text(x + wch / 2, y, ch, f, (255, 255, 255), stroke=12, stroke_fill=(40, 52, 120))
        c.text(x + wch / 2, y, ch, f, CANDY[k % len(CANDY)])
        x += wch
    c.rect(96, 268, c.w - 96, 340, (40, 52, 120), radius=16)
    c.text(c.w / 2, 306, "ROLLERS", font("BebasNeue-Regular.ttf", 78), (255, 255, 255))
    c.text(c.w / 2, 372, "Candy-coated milk chocolate peanuts", c.fit("Candy-coated milk chocolate peanuts",
        "Fredoka[wdth,wght].ttf", 26, c.w - 60, 600), (40, 52, 120))
    heap(c, 40, 470, c.w - 40, c.h - 70, CANDY, rng, 30, False, 46)
    # Starburst badge.
    bx, by = c.w - 92, 470
    pts = []
    for k in range(32):
        rad = 64 if k % 2 == 0 else 52
        a = k / 32 * math.tau
        pts.append((bx + math.cos(a) * rad, by + math.sin(a) * rad))
    c.poly(pts, (226, 58, 52))
    c.text(bx, by - 14, "SHARING", font("Oswald[wght].ttf", 16, 700), (255, 255, 255))
    c.text(bx, by + 12, "%d g" % round(p["pack_kg"] * 1000), font("Oswald[wght].ttf", 30, 700), (255, 255, 255))
    peanut_icon(c, 74, 452, 40)


def confetti(image, c, p, rng):
    col = hexc(p["package_color"])
    c.rect(0, 0, c.w, c.h, light(col, 0.55))
    # Lace dots.
    for y in range(90, int(c.h) - 120, 36):
        for x in range(18 + (y // 36) % 2 * 18, int(c.w), 36):
            c.ellipse(x, y, 4, 4, light(col, 0.75))
    seal_band(c, col)
    gusset(c, col)
    # Satin ribbon band.
    c.poly([(0, 250), (c.w, 180), (c.w, 236), (0, 306)], GOLD)
    c.poly([(0, 258), (c.w, 188), (c.w, 228), (0, 298)], light(GOLD, 0.25))
    c.text(c.w / 2, 140, "Confetti", font("Lobster-Regular.ttf", 98), (255, 255, 255), stroke=6, stroke_fill=dark(col, 0.25),
        shadow=(3, 4, dark(col, 0.35)))
    paste_logo(image, c, c.w / 2, 244, 220)
    windowed_heap(image, c, 96, 330, c.w - 112, 548, GOLD, (252, 250, 246), PASTEL, rng, 25, True, 24)
    almond_icon(c, 72, 520, 36)
    c.text(c.w / 2, 588, "PASTEL SUGARED ALMONDS", c.fit("PASTEL SUGARED ALMONDS", "Oswald[wght].ttf", 34, c.w - 60, 700), dark(col, 0.45))
    c.text(c.w / 2, 628, "for weddings & celebrations", font("Lobster-Regular.ttf", 30), dark(col, 0.3))
    c.ellipse(c.w - 52, 372, 40, 40, GOLD)
    c.ellipse(c.w - 52, 372, 34, 34, (255, 255, 255))
    c.text(c.w - 52, 372, "%d g" % round(p["pack_kg"] * 1000), font("Oswald[wght].ttf", 22, 700), dark(col, 0.45))


# code: (front, brand line, ingredients, allergens, pillow bag)
DESIGNS = {
    "FG-4001": (lambda im, c, p, r: golden_grove(im, c, p, r, "hazelnut", "MILK CHOCOLATE", "Hazelnuts"), "GOLDEN GROVE",
        "Milk chocolate 57% (sugar, cocoa butter, whole milk powder, cocoa mass, emulsifier: soy lecithin, vanilla), roasted hazelnuts 40%, glazing agents: gum arabic, shellac.",
        "hazelnut, milk, soy", False),
    "FG-4002": (lambda im, c, p, r: golden_grove(im, c, p, r, "almond", "DARK CHOCOLATE", "Almonds", "70%"), "GOLDEN GROVE",
        "Dark chocolate 52% (cocoa mass, sugar, cocoa butter, emulsifier: soy lecithin), roasted almonds 45%, glazing agents: gum arabic, shellac.",
        "almond, soy. May contain milk", False),
    "FG-4003": (rainbow_rollers, "RAINBOW ROLLERS",
        "Milk chocolate 40% (sugar, cocoa butter, whole milk powder, cocoa mass, emulsifier: soy lecithin), roasted peanuts 30%, sugar, colours: beetroot red, paprika extract, spirulina, glazing agent: carnauba wax.",
        "peanut, milk, soy", True),
    "FG-4004": (confetti, "CHICOLETTI CONFETTI",
        "Sugar, roasted almonds 50%, glucose syrup, colour: beetroot red, glazing agent: carnauba wax.",
        "almond", False),
}


def build_pouch(code, product, out):
    image = Image.new("RGB", (W * S, H * S), CREAM)
    front, brand, ingredients, allergens, pillow = DESIGNS[code]
    rng = random.Random(code)
    front(image, Canvas(image, FRONT), product, rng)
    back_panel(image, Canvas(image, BACK), product, brand, hexc(product["package_color"]), ingredients, allergens,
        random.Random(code + "back"), pillow)
    # Laminate sheen: a soft vertical highlight on both faces.
    sheen = Image.new("L", image.size, 0)
    sd = ImageDraw.Draw(sheen)
    for x0 in (0, 512):
        sd.rectangle([(x0 + 70) * S, 0, (x0 + 120) * S, H * S], fill=26)
    sheen = sheen.filter(ImageFilter.GaussianBlur(30 * S))
    image = Image.composite(Image.new("RGB", image.size, (255, 255, 255)), image, sheen)
    image = image.resize((W, H), Image.LANCZOS)
    image.save(out, optimize=True)
    return image


def build_plate(out, title, lines, serial):
    w, h = 1024, 384
    image = Image.new("RGB", (w * S, h * S), (196, 202, 206))
    c = Canvas(image, (0, 0, w, h))
    # Brushed stainless plate with screws and an enamel field.
    rng = random.Random(title)
    for y in range(0, h, 2):
        c.line([(0, y), (w, y)], (186 + rng.randint(-6, 6),) * 3, 1)
    c.rect(28, 28, w - 28, h - 28, (250, 250, 247), radius=18)
    c.rect(28, 28, w - 28, 196, (24, 62, 150), radius=18)
    c.rect(28, 150, w - 28, 196, (24, 62, 150))
    paste_logo(image, c, 300, 112, 500, "logo_reverse.png")
    c.text(780, 112, title, c.fit(title, "Oswald[wght].ttf", 64, 400, 700), (255, 255, 255))
    y = 236
    for text in lines:
        c.text(70, y, text, font("Oswald[wght].ttf", 30, 500), (40, 46, 56), anchor="lm")
        y += 44
    c.text(w - 70, 236, serial, font("Oswald[wght].ttf", 26, 500), (110, 116, 124), anchor="rm")
    c.rect(w - 230, 266, w - 70, 330, (214, 37, 46), radius=8)
    c.text(w - 150, 298, "FOOD GRADE", font("Oswald[wght].ttf", 24, 700), (255, 255, 255))
    for x, y in ((14, 14), (w - 14, 14), (14, h - 14), (w - 14, h - 14)):
        c.ellipse(x, y, 9, 9, (150, 156, 160))
        c.line([(x - 6, y), (x + 6, y)], (110, 116, 120), 2)
    image = image.resize((w, h), Image.LANCZOS)
    image.save(out, optimize=True)


def main():
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(ROOT, "master_data", "products.json")) as f:
        products = {p["code"]: p for p in json.load(f)}
    missing = [code for code in products if code.startswith("FG-40") and code not in DESIGNS]
    if missing:
        sys.exit("No pouch design for: " + ", ".join(missing))
    shots = [build_pouch(code, products[code], os.path.join(OUT, "pouch_%s.png" % code)) for code in sorted(DESIGNS)]
    build_plate(os.path.join(OUT, "roaster_plate.png"), "NUT ROASTER 01",
        ["Hot-air drum roaster · batch 80 kg", "Cooling sieve with stirring arms", "Gas 120 kW · 400 V 3~ 50 Hz"], "SN 26-0417")
    build_plate(os.path.join(OUT, "packer_plate.png"), "POUCH PACKER 01",
        ["14-head weigher · vertical form-fill-seal", "Stand-up pouch and pillow bag formats", "60 packs/min · 400 V 3~ 50 Hz"], "SN 26-0522")
    if len(sys.argv) > 1:
        sheet = Image.new("RGB", (W, H * ((len(shots) + 1) // 2) // 2), (40, 40, 40))
        for i, shot in enumerate(shots):
            sheet.paste(shot.resize((W // 2, H // 2)), ((i % 2) * W // 2, (i // 2) * H // 2))
        sheet.save(sys.argv[1])
    print("Wrote %d pouch prints and 2 nameplates to %s" % (len(shots), OUT))


if __name__ == "__main__":
    main()
