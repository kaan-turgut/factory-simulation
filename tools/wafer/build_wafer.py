"""Baked wafer sheet textures, generated from a height field.

Writes tileable textures to assets/wafer/:
  top_albedo.png, top_normal.png    the sheet face: raised ridges around sunken square
                                    pockets, toasted ridge tops, pores; 8 x 8 cells per tile
  side_albedo.png, side_normal.png  the stack edge: two sheets per tile with porous crumb,
                                    browned skins and a shadowed seam between sheets

Albedo stays light (about 0.85-1.0 of white with a warm cast) so the material colour in
world/stock_models.gd (Stock.COOKED or an order tint) sets the bake shade.
No downloads: nothing suitable is published under CC0, so it is made here.

Run from the project root:  python3 tools/wafer/build_wafer.py
"""
import os
import numpy as np
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(ROOT, "assets", "wafer")
RNG = np.random.default_rng(17)


def periodic_noise(size, scale):
    """Seamless smooth noise: white noise low-passed in the frequency domain."""
    white = RNG.standard_normal((size, size))
    fy = np.fft.fftfreq(size)[:, None]
    fx = np.fft.fftfreq(size)[None, :]
    falloff = np.exp(-((fx ** 2 + fy ** 2) * (scale ** 2)))
    out = np.real(np.fft.ifft2(np.fft.fft2(white) * falloff))
    out -= out.min()
    return out / max(out.max(), 1e-6)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def normal_map(height, strength):
    dx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5 * strength
    dy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5 * strength
    n = np.stack([-dx, dy, np.ones_like(height)], axis=-1)  # OpenGL convention (Godot)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).round().astype(np.uint8), "RGB")


def to_rgb(shade, tone):
    rgb = np.clip(shade[..., None] * np.array(tone)[None, None, :], 0, 1)
    return Image.fromarray((rgb * 255).round().astype(np.uint8), "RGB")


def top(size=512, cells=8):
    pitch = size / cells
    y, x = np.mgrid[0:size, 0:size].astype(float)
    # Distance to the nearest cell border (ridge centre line), in cell units 0..0.5.
    u = np.abs(((x + 0.5) / pitch) % 1.0 - 0.5)
    v = np.abs(((y + 0.5) / pitch) % 1.0 - 0.5)
    edge = 0.5 - np.maximum(u, v)            # 0 on the ridge line, 0.5 in the pocket centre
    ridge = 1.0 - smoothstep(0.07, 0.17, edge)  # rounded ridge, ~1/4 of the pitch wide
    # Pocket floors carry a faint finer cross-hatch from the baking plate.
    fine = 0.5 + 0.5 * np.cos(x / pitch * 4 * 2 * np.pi) * np.cos(y / pitch * 4 * 2 * np.pi)
    pores = periodic_noise(size, 90.0)
    grain = periodic_noise(size, 6.0)
    # The ridges are real geometry in Stock.wafer_mesh; keep only a soft hint of them here.
    height = ridge * 0.12 + (1 - ridge) * (0.04 * fine) + 0.05 * pores + 0.03 * grain
    # Ambient occlusion in the pocket corners and along the ridge feet.
    occl = smoothstep(0.17, 0.30, edge)      # 0 at ridge foot, 1 in the open floor
    corner = smoothstep(0.30, 0.42, np.minimum(u, v)) * (1 - occl)  # where two ridges meet
    ao = (0.90 + 0.10 * occl) * (1.0 - 0.08 * corner)
    toast = periodic_noise(size, 40.0)       # broad uneven browning across the sheet
    shade = (0.96 - 0.04 * ridge             # ridge tops touched the hot plate: darker
             - 0.10 * (toast - 0.5)
             - 0.05 * (grain - 0.5)) * ao
    tone = (1.0, 0.99, 0.95)
    return to_rgb(shade, tone), normal_map(height, 8.0)


def side(size=256, sheets=2):
    y, x = np.mgrid[0:size, 0:size].astype(float)
    period = size / sheets
    t = (y % period) / period                # 0..1 through one sheet, top to bottom
    crumb = periodic_noise(size, 3.0)
    bubbles = periodic_noise(size, 5.0)
    holes = smoothstep(0.66, 0.74, bubbles)  # air cells in the crumb
    skin = np.maximum(1 - smoothstep(0.0, 0.10, t), smoothstep(0.86, 0.96, t))
    seam = smoothstep(0.955, 0.99, t) + (1 - smoothstep(0.0, 0.02, t)) * 0.6
    shade = 0.98 - 0.12 * skin - 0.12 * holes * (1 - skin) - 0.06 * (crumb - 0.5)
    shade *= 1.0 - 0.55 * np.clip(seam, 0, 1)
    height = 0.6 - 0.5 * np.clip(seam, 0, 1) - 0.25 * holes * (1 - skin) + 0.08 * crumb
    tone = (1.0, 0.98, 0.93)
    return to_rgb(shade, tone), normal_map(height, 3.0)


def main():
    os.makedirs(OUT, exist_ok=True)
    albedo, normal = top()
    albedo.save(os.path.join(OUT, "top_albedo.png"))
    normal.save(os.path.join(OUT, "top_normal.png"))
    albedo, normal = side()
    albedo.save(os.path.join(OUT, "side_albedo.png"))
    normal.save(os.path.join(OUT, "side_normal.png"))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
