"""Build the semi-finished goods containers and pieces in Blender, from scratch (no downloads).

Every intermediate that travels on carts or waits in the SFG store has its own container, so
the player can tell them apart at a glance (see world/semi_models.gd for which material goes
in which). All containers share the 600 x 400 mm Euro footprint (0.40 m along x, 0.60 m along
z) so they fit the cart shelves, the cells' outfeed tables and the store racks alike.

Writes to assets/semi/:
  crate.glb   blue perforated bakery crate, 120 mm: cut wafer fingers
  pan.glb     stainless sheet pan with rolled rim, 30 mm, and a parchment sheet: coated wafers
  tub.glb     deep stainless tub with rolled rim and drop handles, 260 mm: gum mass
  tray.glb    white conditioning tray with stacking corners, 65 mm: gum cores
  tote.glb    moulded stacking tote with ribs and hand holes, 270 mm; a separate "liner"
              (clear poly bag folded over the rim): conditioned centres (blue tote) and
              pan-coated goods (white tote with liner)
  bin.glb     perforated stainless bin, 240 mm: roasted kernels
  pieces.glb  loose pieces, one object each (named): pellet, berry, orange, apple, finger,
              filling, bar, loaf. Sizes are enlarged about 1.6x so heaps read from the
              orbit camera.

Material names (replaced in the game): "plastic" (tinted per use), "white", "kit_stainless",
"kit_polished", "parchment", "liner", "perf" (dark perforations), "hole" (dark hand holes),
"piece" (vertex-coloured contents). Shares the helpers of build_nut_line.py (Godot axes through
G(x, y, z)). Origin: centre of the base on the floor. Run from the project root:

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \\
        --python tools/blender/build_semi_containers.py [-- --preview <folder>]
"""
import math, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_nut_line as kit  # noqa: E402
from build_nut_line import G, box, cylinder, pipe, sphere  # noqa: E402
import bmesh, bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

ROOT = kit.ROOT
kit.OUT = os.path.join(ROOT, "assets", "semi")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
kit.PREVIEW = ARGS[ARGS.index("--preview") + 1] if "--preview" in ARGS else ""
kit.PREVIEW_COLOURS.update({"plastic": (0.18, 0.45, 0.75), "white": (0.93, 0.93, 0.9), "parchment": (0.93, 0.88, 0.76),
    "liner": (0.85, 0.9, 0.95), "perf": (0.12, 0.13, 0.14), "hole": (0.08, 0.1, 0.12), "piece": (0.7, 0.5, 0.35)})

W, D = 0.40, 0.60  # footprint along x and z


def walls(mat, w, d, h, t, y0=0.0, inset=0.0):
    """Four straight walls of thickness t round a w x d footprint, from y0 to y0 + h."""
    for sx in (-1, 1):
        box(mat, (sx * (w / 2 - inset - t / 2), y0 + h / 2, 0), (t, h, d - 2 * inset))
    for sz in (-1, 1):
        box(mat, (0, y0 + h / 2, sz * (d / 2 - inset - t / 2)), (w - 2 * inset - 2 * t, h, t))


def rim(mat, w, d, y, size):
    """Rolled rim: four bars round the top edge."""
    for sx in (-1, 1):
        cylinder(mat, (sx * w / 2, y, 0), size, d + size, axis="z", segments=8)
    for sz in (-1, 1):
        cylinder(mat, (0, y, sz * d / 2), size, w + size, axis="x", segments=8)


def slots_on_walls(mat, w, d, y_rows, along_x, along_z, size, out=0.0015):
    """Dark slots on the outside of the four walls (perforations or vents)."""
    for y in y_rows:
        for i in range(along_x):
            x = -w / 2 + (i + 0.5) * w / along_x
            for sz in (-1, 1):
                box(mat, (x, y, sz * (d / 2 + out)), (size[0], size[1], 0.002))
        for i in range(along_z):
            z = -d / 2 + (i + 0.5) * d / along_z
            for sx in (-1, 1):
                box(mat, (sx * (w / 2 + out), y, z), (0.002, size[1], size[0]))


def crate():
    kit.reset()
    h = 0.12
    box("plastic", (0, 0.008, 0), (W - 0.01, 0.016, D - 0.01))
    walls("plastic", W, D, h - 0.016, 0.012, 0.016)
    rim("plastic", W - 0.006, D - 0.006, h - 0.006, 0.009)
    # Perforated walls: two rows of slots; hand holes at the short ends.
    slots_on_walls("perf", W, D, [0.045, 0.08], 6, 9, (0.03, 0.022))
    for sz in (-1, 1):
        box("hole", (0, h - 0.028, sz * (D / 2 + 0.002)), (0.11, 0.024, 0.002))
    # Grid floor seen from inside: dark slots between ribs.
    for i in range(5):
        box("perf", (-W / 2 + (i + 0.5) * W / 5, 0.0175, 0), (0.05, 0.002, D - 0.06))
    kit.B.flush("crate")
    kit.export("crate")


def pan():
    kit.reset()
    h = 0.03
    box("kit_stainless", (0, 0.003, 0), (W, 0.006, D))
    for sx in (-1, 1):
        box("kit_stainless", (sx * (W / 2 - 0.002), h / 2, 0), (0.004, h, D), rot=(0, 0, 0))
    for sz in (-1, 1):
        box("kit_stainless", (0, h / 2, sz * (D / 2 - 0.002)), (W, h, 0.004))
    rim("kit_polished", W, D, h, 0.005)
    box("parchment", (0, 0.0075, 0), (W - 0.02, 0.002, D - 0.02))
    kit.B.flush("pan")
    kit.export("pan")


def tub():
    kit.reset()
    h = 0.26
    box("kit_stainless", (0, 0.006, 0), (W - 0.03, 0.012, D - 0.03), bevel=0.004)
    # Slightly tapered walls: build as a frustum skin (outside and inside) with the nut kit.
    kit.frustum("kit_stainless", (0, 0.0, 0), (W - 0.03, D - 0.03), (W, D), h)
    rim("kit_polished", W, D, h, 0.008)
    for sz in (-1, 1):
        # Drop handles on the short ends.
        pipe("kit_polished", (-0.08, h - 0.05, sz * (D / 2 + 0.012)), (0.08, h - 0.05, sz * (D / 2 + 0.012)), 0.006, joints=False)
        for sx in (-1, 1):
            pipe("kit_polished", (sx * 0.08, h - 0.05, sz * (D / 2 + 0.012)), (sx * 0.08, h - 0.02, sz * (D / 2 + 0.002)), 0.006, joints=False)
    kit.B.flush("tub")
    kit.export("tub")


def tray():
    kit.reset()
    h = 0.065
    box("white", (0, 0.005, 0), (W, 0.01, D))
    walls("white", W, D, h - 0.01, 0.008, 0.01)
    rim("white", W - 0.004, D - 0.004, h - 0.004, 0.006)
    # Stacking corner posts and a vent row on the long sides.
    for sx in (-1, 1):
        for sz in (-1, 1):
            box("white", (sx * (W / 2 - 0.018), h / 2 + 0.006, sz * (D / 2 - 0.018)), (0.03, h + 0.012, 0.03))
    slots_on_walls("perf", W, D, [0.035], 0, 7, (0.05, 0.012))
    kit.B.flush("tray")
    kit.export("tray")


def tote():
    kit.reset()
    h = 0.27
    box("plastic", (0, 0.01, 0), (W - 0.02, 0.02, D - 0.02))
    kit.frustum("plastic", (0, 0.0, 0), (W - 0.024, D - 0.024), (W, D), h)
    rim("plastic", W, D, h - 0.006, 0.01)
    # Vertical ribs on the outside and hand holes at the short ends.
    for i in range(1, 4):
        x = -W / 2 + i * W / 4
        for sz in (-1, 1):
            box("plastic", (x, h / 2, sz * (D / 2 - 0.002)), (0.012, h - 0.04, 0.012))
    for i in range(1, 6):
        z = -D / 2 + i * D / 6
        for sx in (-1, 1):
            box("plastic", (sx * (W / 2 - 0.002), h / 2, z), (0.012, h - 0.04, 0.012))
    for sz in (-1, 1):
        box("hole", (0, h - 0.045, sz * (D / 2 + 0.003)), (0.12, 0.03, 0.002))
    kit.B.flush("tote")
    # Liner: clear poly bag folded over the rim, with a soft drape below it.
    for sx in (-1, 1):
        box("liner", (sx * (W / 2 + 0.006), h - 0.035, 0), (0.006, 0.07, D + 0.006))
    for sz in (-1, 1):
        box("liner", (0, h - 0.035, sz * (D / 2 + 0.006)), (W + 0.018, 0.07, 0.006))
    kit.B.flush("liner")
    kit.export("tote")


def bin_():
    kit.reset()
    h = 0.24
    box("kit_stainless", (0, 0.006, 0), (W, 0.012, D))
    walls("kit_stainless", W, D, h - 0.012, 0.004, 0.012)
    rim("kit_polished", W, D, h, 0.006)
    slots_on_walls("perf", W, D, [0.06, 0.11, 0.16], 5, 8, (0.014, 0.014))
    for sz in (-1, 1):
        box("hole", (0, h - 0.035, sz * (D / 2 + 0.002)), (0.1, 0.026, 0.002))
    kit.B.flush("bin")
    kit.export("bin")


def _object(name, mat, build):
    """One named object at the origin from a bmesh builder."""
    bm = bmesh.new()
    build(bm)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(kit.material(mat))
    for poly in mesh.polygons:
        poly.use_smooth = True
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)


def _blob(size, u=8, v=5, squash=None):
    """Ellipsoid of `size` (Godot x, y, z), optionally reshaped by squash(x, y, z) on unit coords."""
    def build(bm):
        bmesh.ops.create_uvsphere(bm, u_segments=u, v_segments=v, radius=0.5)
        for vert in bm.verts:
            x, by, bz = vert.co  # Blender axes: by = -Godot z, bz = Godot y
            gx, gy, gz = x, bz, -by
            if squash:
                gx, gy, gz = squash(gx, gy, gz)
            vert.co = G(gx * size[0], gy * size[1], gz * size[2])
    return build


def _rounded_box(size, bevel):
    def build(bm):
        bmesh.ops.create_cube(bm, size=1.0)
        for vert in bm.verts:
            x, by, bz = vert.co
            vert.co = G(x * size[0], bz * size[1], -by * size[2])
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel, segments=1, affect="EDGES", profile=0.5)
    return build


def pieces():
    kit.reset()
    # Pillow pellet (gum cores and coated pellets), flattened ellipsoid.
    _object("pellet", "piece", _blob((0.032, 0.016, 0.022), 8, 5))
    # Fruit centres: a strawberry (tapered), an orange (round), an apple (squat, dimpled top).
    _object("berry", "piece", _blob((0.036, 0.034, 0.036), 8, 6,
        lambda x, y, z: (x * (1.0 - 0.45 * (0.5 - y)), y, z * (1.0 - 0.45 * (0.5 - y)))))
    _object("orange", "piece", _blob((0.036, 0.034, 0.036), 8, 6))
    _object("apple", "piece", _blob((0.038, 0.032, 0.038), 8, 6,
        lambda x, y, z: (x, y - 0.25 * max(0.0, 0.45 - math.hypot(x, z)) * (1 if y > 0 else 0), z)))
    # Wafer finger and its filling stripe (two objects, placed together by the game).
    _object("finger", "piece", _rounded_box((0.19, 0.026, 0.034), 0.002))
    _object("filling", "piece", _rounded_box((0.188, 0.006, 0.035), 0.001))
    # Coated wafer bar: rounded top, enrobed feet.
    _object("bar", "piece", _rounded_box((0.19, 0.032, 0.042), 0.007))
    # Gum mass loaf: a soft slab.
    _object("loaf", "piece", _blob((0.30, 0.09, 0.20), 12, 6,
        lambda x, y, z: (x, max(y, -0.32) if y < 0 else y * 0.8, z)))
    kit.export("pieces")


if __name__ == "__main__":
    os.makedirs(kit.OUT, exist_ok=True)
    if kit.PREVIEW:
        os.makedirs(kit.PREVIEW, exist_ok=True)
    crate()
    pan()
    tub()
    tray()
    tote()
    bin_()
    pieces()
