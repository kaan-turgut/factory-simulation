"""Build the wafer line's 3D assets in Blender, from scratch (no downloads).

Writes to assets/wafer_line/:
  baking_line.glb     Wafer Baking Line (26 x 4 m): gas-fired tong oven with the batter depositor
                      at the infeed, a chain of hinged baking plates, inspection doors, burner sight
                      glasses and exhaust stacks; sheet take-off and a three-tier sheet cooler with
                      fans and a sheet stacker at the outfeed.
  batter_mixer.glb    Batter Mixer 01 (5 x 5 m): sack-tipping station and flour screw, water meter,
                      high-shear mixing vessel on load cells, transfer pump and a stirred batter
                      holding tank with level gauge, control cabinet with the nameplate.
  book_cooler.glb     Book cooler (10 m): insulated multi-tier cooling cabinet with refrigeration
                      unit and fans, entry and exit belts at the filling line's bed height.
  coating_kitchen.glb Coating Kitchen 01 (7 x 5 m): block-tipping table, two jacketed melting
                      kettles with stirrers, a tempering machine, three heated holding tanks and the
                      insulated ring main toward the enrobers.

Shares the helpers and conventions of build_nut_line.py (Godot axes through G(x, y, z), "kit_"
materials replaced by the game's industrial kit, "accent" by the station paint, "Pivot_" empties
for moving parts). Extra material names used here: "belt" (scrolling wire/plate belt),
"chocolate" (the order's coating colour), "batter", "wafer" (baked sheet), "glow" burner light.

Run from the project root:

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \\
        --python tools/blender/build_wafer_line.py [-- --preview <folder>]
"""
import math, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_nut_line as kit  # noqa: E402
from build_nut_line import G, box, cylinder, tube, torus, pipe, sphere, frustum, quad, foot, leg, handrail, bolts, empty  # noqa: E402,F401
from mathutils import Matrix  # noqa: E402

ROOT = kit.ROOT
kit.OUT = os.path.join(ROOT, "assets", "wafer_line")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
kit.PREVIEW = ARGS[ARGS.index("--preview") + 1] if "--preview" in ARGS else ""
kit.PREVIEW_COLOURS.update({"chocolate": (0.32, 0.19, 0.13), "batter": (0.93, 0.87, 0.7), "wafer": (0.83, 0.65, 0.42),
    "accent": (0.66, 0.36, 0.29), "kit_cladding": (0.75, 0.78, 0.79), "kit_oven_lining": (0.35, 0.22, 0.16)})
SIGN = os.path.join(ROOT, "assets", "brand", "logo_sign.png")
OVEN_PAINT = "paint_#8e4a3a"
FRAME = "paint_#2f3a42"


def flush(name):
    kit.B.flush(name)


def export(name):
    """Mirror front to back before writing: the game places these models with their working
    front toward +Z (the aisle), while the shared helpers author it toward -Z."""
    import bpy
    for obj in bpy.data.objects:
        if obj.type == "EMPTY":
            obj.location.y = -obj.location.y
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            obj.data.transform(Matrix.Diagonal((1.0, -1.0, 1.0, 1.0)))
            obj.data.flip_normals()
            if obj.parent is not None:
                obj.matrix_parent_inverse = Matrix.Translation(obj.parent.location).inverted()
    kit.export(name)


def cabinet(at, size, screen=True, plate=None):
    """Electrical cabinet facing -z with HMI, e-stop and door seams."""
    x, y, z = at
    w, h, d = size
    box(FRAME, (x, 0.05, z), (w + 0.04, 0.1, d + 0.04))
    box("kit_panel_white", (x, 0.1 + h / 2, z), (w, h, d), bevel=0.012)
    box("kit_seam", (x, 0.1 + h / 2, z - d / 2 - 0.002), (0.006, h - 0.1, 0.004))
    if screen:
        box("kit_screen", (x - w * 0.22, 0.1 + h * 0.72, z - d / 2 - 0.006), (w * 0.36, h * 0.13, 0.01))
        box("kit_seam", (x - w * 0.22, 0.1 + h * 0.72, z - d / 2 - 0.003), (w * 0.4, h * 0.16, 0.004))
    cylinder("kit_safety", (x + w * 0.25, 0.1 + h * 0.74, z - d / 2 - 0.01), 0.055, 0.02, axis="z", segments=16)
    cylinder("kit_signal_red", (x + w * 0.25, 0.1 + h * 0.74, z - d / 2 - 0.03), 0.035, 0.04, axis="z", segments=16)
    for i, colour in enumerate(("kit_chrome", "kit_lens", "kit_signal_red")):
        cylinder(colour, (x + w * 0.12 + i * 0.09, 0.1 + h * 0.6, z - d / 2 - 0.01), 0.022, 0.03, axis="z", segments=10)
    for dx in (-w * 0.3, w * 0.3):
        box("kit_chrome", (x + dx, 0.1 + h * 0.45, z - d / 2 - 0.01), (0.025, 0.12, 0.02))
    box("kit_vent", (x + w / 2 + 0.002, 0.1 + h * 0.3, z), (0.006, 0.28, d * 0.6))
    if plate:
        quad(("tex_logo_sign", SIGN), (x, 0.1 + h * 0.36, z - d / 2 - 0.008), plate)


def stack(at, radius, height):
    """Exhaust stack with a flange and a rain cap."""
    x, y, z = at
    pipe("kit_polished", (x, y, z), (x, y + height, z), radius, joints=False)
    torus("kit_polished", (x, y + 0.08, z), radius + 0.01, 0.025, segments=24, rings=6)
    cylinder("kit_stainless_dark", (x, y + height + 0.12, z), radius * 2.1, 0.14, radius2=radius * 0.3, segments=20)
    for i in range(4):
        a = i / 4 * math.tau + math.pi / 4
        pipe("kit_stainless_dark", (x + math.cos(a) * radius * 0.8, y + height - 0.02, z + math.sin(a) * radius * 0.8),
            (x + math.cos(a) * radius * 0.8, y + height + 0.06, z + math.sin(a) * radius * 0.8), 0.01, joints=False)


def fan(name, at, radius, parent_name=None):
    """Axial fan on top of a housing: guard ring, motor, blades on a pivot."""
    x, y, z = at
    cylinder("kit_stainless_dark", (x, y + 0.06, z), radius + 0.05, 0.12, segments=28)
    torus("kit_polished", (x, y + 0.13, z), radius + 0.04, 0.02, segments=28, rings=6)
    for i in range(6):
        a = i / 6 * math.tau
        box("kit_chrome", (x + math.cos(a) * radius * 0.5, y + 0.2, z + math.sin(a) * radius * 0.5),
            (radius, 0.012, 0.012), rot=(0, -a, 0))
    pivot = empty(name, (x, y + 0.14, z))
    cylinder("kit_motor", (x, y + 0.18, z), radius * 0.22, 0.12, pivot, segments=16)
    for i in range(5):
        a = i / 5 * math.tau
        box("kit_frame_dark", (x + math.cos(a) * radius * 0.55, y + 0.15, z + math.sin(a) * radius * 0.55),
            (radius * 0.75, 0.01, radius * 0.28), pivot, rot=(0.35, -a, 0))
    return pivot


# ---------------------------------------------------------------- baking line

def baking_line():
    kit.reset()
    half = 13.0
    # Floor pad and the hazard edge on the aisle side.
    box("kit_pad", (0, 0.025, 0), (26.0, 0.05, 4.0))
    box("kit_hazard", (0, 0.052, -1.95), (25.8, 0.004, 0.08))

    # --- Tong oven: x -12.8 .. 4.4
    ox0, ox1 = -11.0, 4.4
    length = ox1 - ox0
    mid = (ox0 + ox1) / 2
    base_y, body_h, depth = 0.42, 2.05, 2.5
    top = base_y + body_h
    # Base frame on feet.
    box(FRAME, (mid, base_y / 2, 0), (length, base_y - 0.06, depth - 0.1))
    for x in [ox0 + 0.3 + i * 1.55 for i in range(int(length / 1.55) + 1)]:
        for z in (-depth / 2 + 0.15, depth / 2 - 0.15):
            foot((x, 0, z))
    # Insulated casing: painted panels with seams, a stainless top and a polished rail.
    box(OVEN_PAINT, (mid, base_y + body_h / 2, 0), (length, body_h, depth), bevel=0.03)
    box("kit_stainless", (mid, top + 0.04, 0), (length + 0.04, 0.08, depth + 0.04), bevel=0.01)
    for x in [ox0 + 1.2 * i for i in range(1, int(length / 1.2) + 1)]:
        box("kit_seam", (x, base_y + body_h / 2, -depth / 2 - 0.002), (0.012, body_h - 0.1, 0.004))
        box("kit_seam", (x, base_y + body_h / 2, depth / 2 + 0.002), (0.012, body_h - 0.1, 0.004))
    box("kit_polished", (mid, base_y + body_h * 0.62, -depth / 2 - 0.03), (length - 0.2, 0.035, 0.035))
    # Inspection doors with sight glasses showing the burner glow; handles and hinges.
    for i in range(10):
        x = ox0 + 1.0 + i * (length - 2.0) / 9
        box("kit_stainless", (x, base_y + 0.85, -depth / 2 - 0.012), (0.95, 1.05, 0.02), bevel=0.006)
        box("kit_seam", (x, base_y + 0.85, -depth / 2 - 0.004), (0.99, 1.09, 0.004))
        box("kit_glass", (x, base_y + 1.08, -depth / 2 - 0.025), (0.3, 0.16, 0.006))
        box("glow", (x, base_y + 1.08, -depth / 2 - 0.02), (0.26, 0.12, 0.004))
        box("kit_chrome", (x + 0.38, base_y + 0.82, -depth / 2 - 0.045), (0.03, 0.22, 0.03))
        for dy in (0.3, 1.4):
            cylinder("kit_chrome", (x - 0.49, base_y + dy - 0.05, -depth / 2 - 0.02), 0.02, 0.12, segments=8)
    # Gas train along the front: yellow manifold, burner drops, valves and gauges.
    gy = base_y - 0.06
    pipe("kit_safety", (ox0 + 0.4, gy, -depth / 2 - 0.16), (ox1 - 0.4, gy, -depth / 2 - 0.16), 0.04, joints=False)
    for i in range(10):
        x = ox0 + 1.0 + i * (length - 2.0) / 9
        pipe("kit_safety", (x, gy, -depth / 2 - 0.16), (x, gy + 0.25, -depth / 2 - 0.05), 0.02)
        box("kit_signal_red", (x + 0.15, gy, -depth / 2 - 0.16), (0.09, 0.09, 0.09))
    cylinder("kit_gauge", (ox0 + 0.6, gy + 0.18, -depth / 2 - 0.22), 0.06, 0.02, axis="z", segments=16)
    # Exhaust hood and three stacks.
    box("kit_stainless_dark", (mid, top + 0.22, 0.35), (length - 1.0, 0.3, 1.0), bevel=0.02)
    for x in (ox0 + 2.5, mid, ox1 - 2.5):
        stack((x, top + 0.37, 0.35), 0.16, 1.1)
    # Infeed end: open plate run with hinged baking plates, batter depositor and batter supply.
    plate_y = base_y + 0.95
    box(FRAME, (-12.0, base_y / 2 + 0.3, 0), (2.0, base_y + 0.55, depth - 0.2))
    box("kit_stainless", (-12.0, plate_y - 0.08, 0), (2.0, 0.1, 1.9))
    box("belt", (-12.0, plate_y, 0), (2.0, 0.025, 1.6))
    for z in (-0.9, 0.9):
        box("kit_frame_dark", (-12.0, plate_y + 0.02, z), (2.0, 0.08, 0.12))
    cylinder("kit_frame_dark", (-12.95, plate_y - 0.05, 0), 0.18, 1.95, axis="z", segments=20)
    # Depositor: stainless head with nozzle bar and a pneumatic lift.
    box("kit_stainless", (-11.7, plate_y + 0.55, 0), (0.6, 0.5, 1.75), bevel=0.02)
    box("kit_polished", (-11.7, plate_y + 0.26, 0), (0.08, 0.06, 1.6))
    for i in range(14):
        cylinder("kit_chrome", (-11.7, plate_y + 0.2, -0.7 + i * 0.108), 0.012, 0.06, segments=8)
    for z in (-0.95, 0.95):
        pipe("kit_polished", (-11.7, plate_y, z), (-11.7, plate_y + 1.0, z), 0.04, joints=False)
    box("kit_stainless_dark", (-11.7, plate_y + 1.0, 0), (0.2, 0.1, 2.0))
    # Batter feed: stainless pipe rising from the floor duct, pump, buffer vessel with sight glass.
    cylinder("kit_stainless", (-12.4, 1.7, 1.25), 0.32, 0.8, segments=28)
    cylinder("kit_polished", (-12.4, 2.12, 1.25), 0.33, 0.04, segments=28)
    box("kit_glass", (-12.4, 1.7, 0.92), (0.06, 0.5, 0.02))
    for a in (0, math.tau / 3, 2 * math.tau / 3):
        leg((-12.4 + math.cos(a) * 0.25, 0, 1.25 + math.sin(a) * 0.25), 1.3)
    pipe("kit_polished", (-12.4, 0.05, 1.85), (-12.4, 1.4, 1.85), 0.045)
    pipe("kit_polished", (-12.4, 1.4, 1.85), (-12.4, 1.4, 1.5), 0.045)
    pipe("kit_polished", (-12.4, 1.3, 1.25), (-12.4, 1.0, 1.25), 0.04)
    pipe("kit_polished", (-12.4, 1.0, 1.25), (-11.7, 1.0, 1.25), 0.04)
    pipe("kit_polished", (-11.7, 1.0, 1.25), (-11.7, plate_y + 0.55, 0.85), 0.035)
    box("kit_motor", (-12.6, 0.3, 1.25), (0.5, 0.35, 0.3), bevel=0.01)
    # Infeed control cabinet with the nameplate.
    cabinet((-12.25, 0, -1.35), (1.2, 2.0, 0.5), plate=(0.8, 0.22))
    # Outfeed: sheet take-off roller and an inclined transfer to the cooler.
    box(FRAME, (5.0, 0.55, 0), (1.2, 1.0, 1.9))
    box("kit_stainless", (5.0, 1.08, 0), (1.25, 0.06, 1.8))
    box("belt", (5.0, 1.115, 0), (1.2, 0.012, 1.6))
    flush("oven")
    takeoff = empty("Pivot_TakeOff", (4.55, 1.18, 0))
    cylinder("kit_polished", (4.55, 1.18, 0), 0.08, 1.75, takeoff, axis="z", segments=18)
    for i in range(6):
        a = i / 6 * math.tau
        box("kit_frame_dark", (4.55 + math.cos(a) * 0.08, 1.18 + math.sin(a) * 0.08, 0), (0.02, 0.02, 1.7), takeoff)
    flush("takeoff")

    # --- Sheet cooler: x 5.6 .. 12.8, three tiers of wire belts behind glazed doors.
    cx0, cx1 = 5.6, 12.8
    cl = cx1 - cx0
    cmid = (cx0 + cx1) / 2
    cdepth, ch = 2.3, 2.4
    for x in [cx0 + 0.1 + i * (cl - 0.2) / 4 for i in range(5)]:
        for z in (-cdepth / 2 + 0.08, cdepth / 2 - 0.08):
            leg((x, 0, z), ch + 0.15, mat="kit_stainless")
            foot((x, 0, z))
    for tier, y in enumerate((0.9, 1.45, 2.0)):
        box("kit_stainless", (cmid, y - 0.05, 0), (cl, 0.06, cdepth - 0.2))
        box("belt", (cmid, y, 0), (cl - 0.1, 0.014, cdepth - 0.4))
        for x in (cx0 + 0.05, cx1 - 0.05):
            cylinder("kit_polished", (x, y - 0.02, 0), 0.05, cdepth - 0.3, axis="z", segments=14)
    box("kit_cladding", (cmid, ch + 0.2, 0), (cl + 0.1, 0.12, cdepth + 0.1), bevel=0.01)
    box("kit_cladding", (cmid, (ch + 0.25) / 2 + 0.3, cdepth / 2), (cl, ch - 0.3, 0.04))
    for i in range(4):
        x = cx0 + 0.9 + i * (cl - 1.8) / 3
        box("kit_glass", (x, 1.45, -cdepth / 2 - 0.01), (1.6, 1.5, 0.012))
        box("kit_stainless_dark", (x, 1.45, -cdepth / 2 - 0.004), (1.66, 1.56, 0.004))
        box("kit_chrome", (x + 0.72, 1.45, -cdepth / 2 - 0.03), (0.025, 0.3, 0.025))
    # Sheet stacker at the end: lift table with a stack of baked sheets.
    box("kit_stainless", (12.55, 0.4, -0.2), (0.5, 0.8, 1.2))
    box("kit_polished", (12.55, 0.82, -0.2), (0.55, 0.04, 1.25))
    box("wafer", (12.55, 0.9, -0.2), (0.47, 0.12, 0.95))
    flush("cooler")
    for i, x in enumerate((cx0 + 1.2, cmid, cx1 - 1.2)):
        fan("Pivot_Fan%d" % i, (x, ch + 0.26, 0.2), 0.42)
        flush("fan%d" % i)
    export("baking_line")


# ---------------------------------------------------------------- batter mixer

def batter_mixer():
    kit.reset()
    box("kit_pad", (0, 0.025, 0), (4.9, 0.05, 4.9))
    box("kit_hazard", (0, 0.052, -2.38), (4.7, 0.004, 0.08))
    # Mixing vessel on load cells: cylindrical body, dished bottom, drive on the lid.
    v = (-1.0, 0, 0.55)
    for a in (math.pi / 4, 3 * math.pi / 4, 5 * math.pi / 4, 7 * math.pi / 4):
        x, z = v[0] + math.cos(a) * 0.78, v[2] + math.sin(a) * 0.78
        leg((x, 0, z), 1.15, size=0.08)
        box("kit_frame_dark", (x, 1.17, z), (0.16, 0.06, 0.16))
    cylinder("kit_stainless", (v[0], 1.95, v[2]), 0.85, 1.4, segments=40)
    cylinder("kit_stainless", (v[0], 1.12, v[2]), 0.85, 0.26, radius2=0.85, segments=40)
    sphere("kit_stainless", (v[0], 1.0, v[2]), 0.85, u=40, v=12, scale=(1, 0.32, 1))
    for y in (1.35, 2.55):
        torus("kit_polished", (v[0], y, v[2]), 0.86, 0.025, segments=40, rings=6)
    cylinder("kit_stainless_dark", (v[0], 2.68, v[2]), 0.88, 0.08, segments=40)
    cylinder("kit_polished", (v[0], 2.76, v[2]), 0.6, 0.06, segments=32)
    # Lid manway and spray ball, dosing pipes from the flour screw and the water meter.
    cylinder("kit_stainless", (v[0] + 0.45, 2.83, v[2] - 0.3), 0.22, 0.1, segments=24)
    cylinder("kit_glass", (v[0] + 0.45, 2.89, v[2] - 0.3), 0.15, 0.02, segments=24)
    pipe("kit_polished", (v[0] - 0.4, 2.76, v[2] + 0.4), (v[0] - 0.4, 3.15, v[2] + 0.4), 0.05)
    pipe("kit_polished", (v[0] - 0.4, 3.15, v[2] + 0.4), (1.0, 3.15, v[2] + 0.4), 0.05)
    box("kit_stainless", (v[0], 3.0, v[2]), (0.5, 0.36, 0.5), bevel=0.02)
    cylinder("kit_motor", (v[0], 3.42, v[2]), 0.2, 0.5, segments=20)
    flush("mixer")
    agitator = empty("Pivot_Agitator", (v[0], 3.72, v[2]))
    cylinder("kit_frame_dark", (v[0], 3.72, v[2]), 0.16, 0.06, agitator, segments=18)
    for i in range(6):
        a = i / 6 * math.tau
        box("kit_frame_dark", (v[0] + math.cos(a) * 0.12, 3.76, v[2] + math.sin(a) * 0.12), (0.12, 0.015, 0.02),
            agitator, rot=(0, -a, 0))
    flush("agitator")
    # Sack-tipping station with a dust hood and a flour screw up to the vessel.
    t = (1.0, 0, 1.55)
    box("kit_stainless", (t[0], 0.45, t[2]), (1.0, 0.9, 0.9), bevel=0.01)
    frustum("kit_stainless", (t[0], 0.9, t[2]), (0.5, 0.5), (0.95, 0.85), 0.35)
    box("kit_grating", (t[0], 1.255, t[2]), (0.95, 0.012, 0.85))
    box("kit_stainless", (t[0], 1.75, t[2] + 0.35), (1.0, 0.9, 0.15))
    box("kit_stainless", (t[0], 2.15, t[2]), (1.0, 0.1, 0.85))
    pipe("kit_stainless", (t[0], 2.2, t[2] + 0.2), (t[0], 3.05, t[2] + 0.2), 0.09)
    pipe("kit_stainless", (t[0] + 0.1, 0.4, t[2] - 0.2), (1.0, 3.15, v[2] + 0.4), 0.09)
    box("kit_motor", (t[0] + 0.55, 0.35, t[2] - 0.25), (0.3, 0.3, 0.4), bevel=0.01)
    # Water meter and dosing valve on the wall-side pipe.
    pipe("kit_polished", (-2.3, 0.3, 2.3), (-2.3, 2.6, 2.3), 0.04)
    pipe("kit_polished", (-2.3, 2.6, 2.3), (v[0] - 0.5, 2.6, 2.3), 0.04)
    pipe("kit_polished", (v[0] - 0.5, 2.6, 2.3), (v[0] - 0.5, 2.76, v[2] + 0.5), 0.04)
    box("kit_motor", (-2.3, 1.4, 2.3), (0.18, 0.28, 0.18))
    cylinder("kit_gauge", (-2.3, 1.7, 2.2), 0.07, 0.03, axis="z", segments=16)
    # Discharge valve, transfer pump and pipe to the holding tank.
    pipe("kit_polished", (v[0], 0.75, v[2]), (v[0], 0.4, v[2]), 0.06)
    box("kit_stainless_dark", (v[0], 0.4, v[2]), (0.22, 0.22, 0.22))
    pipe("kit_polished", (v[0], 0.4, v[2]), (0.3, 0.4, v[2] - 1.2), 0.055)
    box("kit_motor", (0.3, 0.3, v[2] - 1.2), (0.55, 0.36, 0.3), bevel=0.01)
    cylinder("kit_motor", (0.65, 0.3, v[2] - 1.2), 0.13, 0.3, axis="x", segments=16)
    # Stirred batter holding tank (the BATTER-TANK location) with a level tube and outlet to the ovens.
    k = (1.45, 0, -0.85)
    for a in (0, math.tau / 3, 2 * math.tau / 3):
        leg((k[0] + math.cos(a) * 0.55, 0, k[2] + math.sin(a) * 0.55), 0.7, size=0.07)
    cylinder("kit_stainless", (k[0], 1.65, k[2]), 0.72, 1.9, segments=36)
    sphere("kit_stainless", (k[0], 0.72, k[2]), 0.72, u=36, v=12, scale=(1, 0.3, 1))
    sphere("kit_stainless", (k[0], 2.6, k[2]), 0.72, u=36, v=12, scale=(1, 0.22, 1))
    torus("kit_polished", (k[0], 1.0, k[2]), 0.73, 0.022, segments=36, rings=6)
    torus("kit_polished", (k[0], 2.3, k[2]), 0.73, 0.022, segments=36, rings=6)
    pipe("kit_polished", (k[0] - 0.73, 0.95, k[2] - 0.2), (k[0] - 0.73, 2.45, k[2] - 0.2), 0.03, joints=False)
    box("kit_glass", (k[0] - 0.74, 1.7, k[2] - 0.2), (0.02, 1.4, 0.03))
    box("batter", (k[0] - 0.745, 1.35, k[2] - 0.2), (0.012, 0.7, 0.024))
    pipe("kit_polished", (0.3, 0.4, v[2] - 1.2), (0.3, 2.85, v[2] - 1.2), 0.05)
    pipe("kit_polished", (0.3, 2.85, v[2] - 1.2), (k[0], 2.85, k[2]), 0.05)
    pipe("kit_polished", (k[0], 0.62, k[2]), (k[0], 0.25, k[2]), 0.06)
    pipe("kit_polished", (k[0], 0.25, k[2]), (k[0], 0.25, -2.3), 0.06)
    box("kit_stainless_dark", (k[0], 0.25, -1.75), (0.2, 0.2, 0.2))
    cylinder("kit_motor", (k[0], 2.95, k[2]), 0.16, 0.36, segments=18)
    flush("tank")
    stirrer = empty("Pivot_TankStirrer", (k[0], 3.15, k[2]))
    cylinder("kit_frame_dark", (k[0], 3.15, k[2]), 0.12, 0.05, stirrer, segments=16)
    for i in range(4):
        a = i / 4 * math.tau
        box("kit_frame_dark", (k[0] + math.cos(a) * 0.09, 3.19, k[2] + math.sin(a) * 0.09), (0.09, 0.012, 0.018),
            stirrer, rot=(0, -a, 0))
    flush("stirrer")
    # Platform with steps up to the lid, and the control cabinet.
    box("kit_grating", (-1.0, 1.95, -0.95), (2.0, 0.04, 0.9))
    for x in (-1.9, -0.1):
        for z in (-1.35, -0.55):
            leg((x, 0, z), 1.95, mat="kit_frame_dark", size=0.07)
    handrail((-1.95, 1.95, -1.38), (-0.05, 1.95, -1.38))
    for i in range(7):
        box("kit_grating", (-2.25, 0.28 * (i + 1), -0.6 + i * 0.05 - 0.0), (0.6, 0.03, 0.25))
    cabinet((-1.95, 0, 2.15), (0.9, 1.9, 0.45), plate=(0.7, 0.2))
    flush("cabinet")
    export("batter_mixer")


# ---------------------------------------------------------------- book cooler

def book_cooler():
    kit.reset()
    length, depth, h = 9.8, 2.6, 2.7
    bed = 0.97
    # Insulated cabinet on stainless legs, glazed access doors on the aisle side.
    for x in [-length / 2 + 0.15 + i * (length - 0.3) / 5 for i in range(6)]:
        for z in (-depth / 2 + 0.1, depth / 2 - 0.1):
            leg((x, 0, z), 0.4)
            foot((x, 0, z))
    box("kit_cladding", (0, 0.4 + h / 2, 0), (length, h, depth), bevel=0.03)
    box("kit_stainless", (0, 0.42, 0), (length + 0.06, 0.06, depth + 0.06))
    box("kit_stainless", (0, 0.4 + h + 0.03, 0), (length + 0.06, 0.06, depth + 0.06))
    for i in range(5):
        x = -length / 2 + 1.0 + i * (length - 2.0) / 4
        box("kit_stainless", (x, 0.4 + h * 0.5, -depth / 2 - 0.012), (1.5, h - 0.4, 0.02), bevel=0.006)
        box("kit_glass", (x, 0.4 + h * 0.55, -depth / 2 - 0.026), (1.1, 1.4, 0.008))
        box("kit_chrome", (x + 0.6, 0.4 + h * 0.45, -depth / 2 - 0.05), (0.03, 0.4, 0.03))
        box("kit_seam", (x, 0.4 + h * 0.5, -depth / 2 - 0.003), (1.54, h - 0.36, 0.004))
    # Tiers of cooled books behind the glass.
    for y in (1.0, 1.55, 2.1, 2.65):
        box("kit_stainless_dark", (0, y, -0.2), (length - 0.4, 0.03, depth - 0.8))
        for i in range(14):
            box("wafer", (-length / 2 + 0.6 + i * 0.62, y + 0.07, -0.2), (0.48, 0.1, 0.36))
    # Entry and exit belts at the filling line's bed height.
    for side in (-1, 1):
        x = side * (length / 2 + 0.25)
        box("kit_stainless", (x, bed - 0.05, 0), (0.5, 0.08, 1.25))
        box("belt", (x, bed, 0), (0.5, 0.012, 1.15))
        box("kit_stainless_dark", (x, bed - 0.4, 0), (0.06, 0.8, 1.0))
        box("kit_seam", (side * (length / 2 + 0.002), bed + 0.15, 0), (0.004, 0.32, 1.3))
    # Refrigeration unit on the roof with condenser coil, piping and two fans.
    box("kit_panel_white", (-1.6, 0.4 + h + 0.4, 0.3), (3.0, 0.7, 1.6), bevel=0.02)
    box("kit_vent", (-1.6, 0.4 + h + 0.4, -0.51), (2.6, 0.5, 0.01))
    for z in (0.9, 0.95):
        pipe("kit_polished", (-0.1, 0.4 + h + 0.2, z), (2.5, 0.4 + h + 0.2, z), 0.025, joints=False)
    pipe("kit_polished", (2.5, 0.4 + h + 0.2, 0.9), (2.5, 0.4 + h - 0.6, depth / 2 + 0.04), 0.025)
    cabinet((length / 2 - 0.6, 0, -depth / 2 - 0.35), (0.8, 1.5, 0.35), plate=None)
    flush("cooler")
    for i, x in enumerate((-2.4, -0.8)):
        fan("Pivot_Fan%d" % i, (x, 0.4 + h + 0.75, 0.3), 0.36)
        flush("fan%d" % i)
    export("book_cooler")


# ---------------------------------------------------------------- coating kitchen

def coating_kitchen():
    kit.reset()
    box("kit_pad", (0, 0.025, 0), (6.9, 0.05, 4.9))
    box("kit_hazard", (0, 0.052, -2.38), (6.7, 0.004, 0.08))
    # Block-tipping table with a guard, beside the first kettle.
    box("kit_stainless", (-2.75, 0.45, -1.2), (1.1, 0.9, 1.0), bevel=0.01)
    box("kit_polished", (-2.75, 0.92, -1.2), (1.15, 0.04, 1.05))
    for i in range(3):
        box("paint_#5a3a2c", (-2.95 + i * 0.22, 0.98, -1.25), (0.2, 0.08, 0.32))
    # Two jacketed melting kettles with open tops, chocolate inside and stirrers.
    stirrers = []
    for index, kx in enumerate((-1.55, -0.05)):
        kz = -0.6
        for a in (math.pi / 4, 3 * math.pi / 4, 5 * math.pi / 4, 7 * math.pi / 4):
            leg((kx + math.cos(a) * 0.5, 0, kz + math.sin(a) * 0.5), 0.55, size=0.06)
        cylinder("kit_stainless", (kx, 0.95, kz), 0.62, 0.8, segments=36, caps=False)
        cylinder("kit_stainless_dark", (kx, 0.95, kz), 0.6, 0.8, segments=36, caps=False)
        sphere("kit_stainless", (kx, 0.55, kz), 0.62, u=36, v=10, scale=(1, 0.28, 1))
        tube("kit_polished", (kx, 1.35, kz), 0.63, 0.06, 0.025, segments=36)
        cylinder("chocolate", (kx, 1.22, kz), 0.58, 0.02, segments=32)
        box("kit_stainless_dark", (kx, 1.55, kz + 0.42), (1.3, 0.08, 0.16))
        for side in (-1, 1):
            leg((kx + side * 0.6, 0, kz + 0.42), 1.55, mat="kit_stainless_dark", size=0.06)
        cylinder("kit_motor", (kx, 1.78, kz + 0.42), 0.13, 0.36, segments=18)
        pipe("kit_safety", (kx + 0.62, 0.6, kz), (kx + 0.62, 0.6, kz + 0.9), 0.025)
        cylinder("kit_gauge", (kx, 0.95, kz - 0.63), 0.06, 0.02, axis="z", segments=14)
        pipe("kit_polished", (kx, 0.45, kz), (kx, 0.2, kz), 0.045)
        flush("kettle%d" % index)
        pivot = empty("Pivot_Stirrer%d" % index, (kx, 1.3, kz))
        pipe("kit_polished", (kx, 1.6, kz + 0.42), (kx, 1.6, kz), 0.025, pivot, joints=False)
        pipe("kit_polished", (kx, 1.6, kz), (kx, 1.05, kz), 0.025, pivot, joints=False)
        for i in range(2):
            a = i * math.pi
            box("kit_polished", (kx + math.cos(a) * 0.28, 1.08, kz + math.sin(a) * 0.28), (0.5, 0.12, 0.02), pivot,
                rot=(0, -a, 0))
        flush("stirrer%d" % index)
        stirrers.append(pivot)
    # Tempering machine: cabinet with heat-exchanger columns, HMI and the outlet pipe.
    tm = (1.55, 0, -0.75)
    box("kit_stainless", (tm[0], 0.9, tm[2]), (1.0, 1.8, 0.9), bevel=0.015)
    box("kit_screen", (tm[0] - 0.2, 1.45, tm[2] - 0.456), (0.34, 0.22, 0.01))
    box("kit_seam", (tm[0], 0.9, tm[2] - 0.452), (0.006, 1.7, 0.004))
    for dz in (-0.2, 0.2):
        cylinder("kit_polished", (tm[0] + 0.25, 2.05, tm[2] + dz), 0.1, 0.5, segments=16)
    cylinder("kit_safety", (tm[0] + 0.25, 1.4, tm[2] - 0.47), 0.05, 0.02, axis="z", segments=16)
    cylinder("kit_signal_red", (tm[0] + 0.25, 1.4, tm[2] - 0.49), 0.032, 0.04, axis="z", segments=16)
    # Three heated holding tanks at the back (the COAT-TANK location), with level gauges.
    for i, hx in enumerate((-2.3, -0.7, 0.9)):
        hz = 1.55
        for a in (0, math.tau / 3, 2 * math.tau / 3):
            leg((hx + math.cos(a) * 0.38, 0, hz + math.sin(a) * 0.38), 0.55, size=0.06)
        cylinder("kit_stainless", (hx, 1.35, hz), 0.5, 1.6, segments=32)
        sphere("kit_stainless", (hx, 2.15, hz), 0.5, u=32, v=10, scale=(1, 0.24, 1))
        sphere("kit_stainless", (hx, 0.55, hz), 0.5, u=32, v=10, scale=(1, 0.24, 1))
        torus("kit_polished", (hx, 1.75, hz), 0.51, 0.02, segments=32, rings=6)
        box("kit_glass", (hx, 1.35, hz - 0.505), (0.04, 1.1, 0.012))
        box("chocolate", (hx, 1.15, hz - 0.51), (0.025, 0.7, 0.006))
        cylinder("kit_motor", (hx, 2.35, hz), 0.12, 0.3, segments=16)
        box("kit_panel_white", (hx, 2.0, hz - 0.52), (0.36, 0.16, 0.02))
        pipe("kit_polished", (hx, 0.45, hz), (hx, 0.3, hz), 0.04)
    # Insulated ring main: kettles -> tempering machine -> holding tanks -> out toward the enrobers.
    ring = [(-1.55, 0.2, -0.6), (-1.55, 0.2, 0.55), (1.55, 0.2, 0.55), (1.55, 0.2, -0.3)]
    for a, b in zip(ring, ring[1:]):
        pipe("kit_safety", a, b, 0.05)
    pipe("kit_safety", (-0.05, 0.2, -0.6), (-0.05, 0.2, 0.55), 0.05)
    main = [(2.1, 1.0, -0.75), (2.9, 1.0, -0.75), (2.9, 2.6, -0.75), (2.9, 2.6, 1.55), (-2.3, 2.6, 1.55)]
    for a, b in zip(main, main[1:]):
        pipe("kit_safety", a, b, 0.05)
    for hx in (-2.3, -0.7, 0.9):
        pipe("kit_safety", (hx, 2.6, 1.55), (hx, 2.3, 1.55), 0.04)
    pipe("kit_safety", (0.9, 0.3, 1.55), (3.3, 0.3, 1.55), 0.05)
    pipe("kit_safety", (3.3, 0.3, 1.55), (3.3, 0.3, -2.3), 0.05)
    box("kit_motor", (2.5, 0.3, 1.55), (0.5, 0.34, 0.3), bevel=0.01)
    cabinet((-2.75, 0, 1.0), (0.8, 1.8, 0.45), plate=(0.62, 0.18))
    flush("kitchen")
    export("coating_kitchen")


if __name__ == "__main__":
    os.makedirs(kit.OUT, exist_ok=True)
    if kit.PREVIEW:
        os.makedirs(kit.PREVIEW, exist_ok=True)
    baking_line()
    batter_mixer()
    book_cooler()
    coating_kitchen()
