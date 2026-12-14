"""Build the cream pail in Blender, from scratch (no downloads).

Writes assets/cream/cream_pail.glb: a 20 L food-grade pail (white HDPE body with a foot ring,
a stacking rib and a rolled rim, wire bail handle folded down at the front with a plastic grip),
its blue tamper-evident lid, a label band and the cream surface inside.

The game (world/stock_models.gd, Stock.cream_pail) builds two variants from the parts by
material name: lidded (everything but "cream") for carts and the SFG store, open (everything
but "lid") at the cream mixer's outfeed so the filling shows. Also writes cream_pail_low.glb, a
lidded pail of about 200 triangles (no handle, plain profile) for the SFG store's pallet bays,
where up to 72 pails stand at once. Material names:
  pail   white HDPE body and handle ears      lid    blue lid
  grip   blue handle grip                     steel  wire bail
  label  label band, tinted per flavour       cream  filling surface, tinted per flavour

Shares the helpers of build_nut_line.py (Godot axes through G(x, y, z)). Origin: centre of the
base on the floor; the handle grip faces Godot +Z. Run from the project root:

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \\
        --python tools/blender/build_cream_pail.py [-- --preview <folder>]
"""
import math, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_nut_line as kit  # noqa: E402
from build_nut_line import G, box, cylinder, pipe  # noqa: E402
import bmesh  # noqa: E402

ROOT = kit.ROOT
kit.OUT = os.path.join(ROOT, "assets", "cream")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
kit.PREVIEW = ARGS[ARGS.index("--preview") + 1] if "--preview" in ARGS else ""
kit.PREVIEW_COLOURS.update({"pail": (0.92, 0.91, 0.88), "lid": (0.16, 0.4, 0.68), "grip": (0.16, 0.4, 0.68),
    "steel": (0.75, 0.77, 0.78), "label": (0.8, 0.62, 0.4), "cream": (0.88, 0.8, 0.6)})

SEGMENTS = 16


def lathe(mat, profile, segments=SEGMENTS):
    """Surface of revolution about Godot y from (radius, height) points. Walk the cross-section
    counter-clockwise (outward along the bottom, up the outside, inward across the top, down the
    inside) and the faces point out of the solid. A radius of 0 closes the surface at the axis."""
    bm = kit.B.bm(None, mat)
    tmp = bmesh.new()
    rings = []
    for r, y in profile:
        if r <= 1e-6:
            rings.append([tmp.verts.new(G(0.0, y, 0.0))])
            continue
        rings.append([tmp.verts.new(G(r * math.cos(k / segments * math.tau), y, r * math.sin(k / segments * math.tau)))
            for k in range(segments)])
    for j in range(len(rings) - 1):
        a, b = rings[j], rings[j + 1]
        for k in range(segments):
            k1 = (k + 1) % segments
            if len(a) == 1:
                face = (a[0], b[k1], b[k])
            elif len(b) == 1:
                face = (a[k], a[k1], b[0])
            else:
                face = (a[k], a[k1], b[k1], b[k])
            # Angles run from +x toward +z, clockwise seen from above: reverse to keep faces outward.
            tmp.faces.new(tuple(reversed(face)))
    kit._merge(bm, tmp)


def wall_radius(y):
    """Outer wall radius at height y (straight taper from the foot to under the rim)."""
    return 0.134 + (0.147 - 0.134) * (y - 0.006) / (0.300 - 0.006)


def cream_pail():
    kit.reset()
    # Body: recessed base and foot ring, tapered wall with a stacking rib, rolled rim, inside skin.
    lathe("pail", [
        (0.0, 0.010), (0.118, 0.010), (0.121, 0.0), (0.131, 0.0), (0.134, 0.006),
        (wall_radius(0.252), 0.252), (0.149, 0.256), (0.149, 0.270), (wall_radius(0.274), 0.274),
        (0.147, 0.300), (0.154, 0.303), (0.155, 0.318), (0.151, 0.322), (0.150, 0.334), (0.146, 0.337),
        (0.141, 0.336), (0.127, 0.016), (0.0, 0.016)])
    # Label band wrapped round the wall (a thin skin just off the surface).
    lathe("label", [(wall_radius(0.085) + 0.0016, 0.085), (wall_radius(0.215) + 0.0016, 0.215)])
    # Cream filling a little under the rim, with a soft mound in the middle.
    lathe("cream", [(0.139, 0.296), (0.10, 0.300), (0.05, 0.305), (0.0, 0.307)])
    # Lid: underside, inner skirt, skirt foot, outer skirt with grip ribs, top with a recessed ring.
    lathe("lid", [
        (0.0, 0.339), (0.148, 0.339), (0.152, 0.312), (0.159, 0.312), (0.160, 0.330), (0.161, 0.334),
        (0.160, 0.342), (0.156, 0.348), (0.138, 0.350), (0.135, 0.346), (0.121, 0.346), (0.118, 0.350),
        (0.0, 0.352)])
    # Handle ears moulded on the wall, wire bail folded down over the front, grip in the middle.
    for side in (-1, 1):
        box("pail", (side * 0.150, 0.286, 0.0), (0.018, 0.046, 0.036), bevel=0.004)
    points = []
    for i in range(13):
        t = i / 12 * math.pi
        points.append((-0.159 * math.cos(t), 0.288 - 0.105 * math.sin(t), 0.161 * math.sin(t)))
    for a, b in zip(points, points[1:]):
        pipe("steel", a, b, 0.0028, segments=6, joints=False)
    cylinder("grip", (0.0, 0.184, 0.163), 0.011, 0.11, axis="x", segments=10)
    kit.B.flush("pail")
    kit.export("cream_pail")


def cream_pail_low():
    kit.reset()
    segments = 10
    lathe("pail", [(0.0, 0.0), (0.134, 0.0), (0.147, 0.300), (0.155, 0.312)], segments)
    lathe("label", [(wall_radius(0.085) + 0.0016, 0.085), (wall_radius(0.215) + 0.0016, 0.215)], segments)
    lathe("lid", [(0.155, 0.312), (0.160, 0.312), (0.160, 0.342), (0.154, 0.350), (0.0, 0.351)], segments)
    kit.B.flush("pail_low")
    kit.export("cream_pail_low")


if __name__ == "__main__":
    os.makedirs(kit.OUT, exist_ok=True)
    if kit.PREVIEW:
        os.makedirs(kit.PREVIEW, exist_ok=True)
    cream_pail()
    cream_pail_low()
