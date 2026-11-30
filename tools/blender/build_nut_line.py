"""Build the panned-nut line's 3D assets in Blender, from scratch (no downloads).

Writes to assets/nuts/:
  nut_roaster.glb   Nut Roaster 01: hot-air drum roaster on its burner cabinet, cooling sieve with
                    stirring arms, sack-tipping station, bucket elevator, chaff cyclone, control
                    cabinet with the company nameplate.
  pouch_packer.glb  Pouch Packer 01: incline infeed, 14-head weigher on a mezzanine, vertical
                    form-fill-seal machine with film reel and sealing jaws, outfeed belt,
                    check-weigher and electrical cabinet.
  pouch_stand.glb   150-200 g stand-up pouch with a bottom gusset, UV-mapped to pouch_<code>.png.
  pouch_pillow.glb  200 g pillow bag with crimped ends and a back fin seal, same UV layout.
  nut_pieces.glb    panned pieces (hazelnut, almond, peanut, dragee) at real size.

Conventions shared with world/nut_models.gd:
  * Geometry is authored in Godot axes through G(x, y, z): x right, y up, z back. The machine's
    working front (dock side) faces Godot -Z. Origin: centre of the footprint on the floor.
  * Material names starting with "kit_" are replaced in the game by the shared industrial kit
    materials (generated PBR textures, triplanar mapped), "accent" by the station's paint and
    "paint_#rrggbb" by that paint. "belt" becomes a scrolling belt, "film" the printed film of
    the current order. Materials starting with "tex_" keep their embedded image.
  * Empties named "Pivot_<Name>" carry moving parts; the game animates them from simulation state.

Needs the nameplate images from tools/nuts/build_nut_art.py. Run from the project root:

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \\
        --python tools/blender/build_nut_line.py [-- --preview <folder>]
"""
import bmesh, bpy, math, os, sys
from mathutils import Matrix, Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(ROOT, "assets", "nuts")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
PREVIEW = ARGS[ARGS.index("--preview") + 1] if "--preview" in ARGS else ""

PREVIEW_COLOURS = {
    "kit_stainless": (0.80, 0.83, 0.85), "kit_stainless_dark": (0.58, 0.62, 0.65), "kit_polished": (0.87, 0.9, 0.91),
    "kit_chrome": (0.9, 0.92, 0.94), "kit_frame_dark": (0.17, 0.22, 0.25), "kit_pad": (0.42, 0.44, 0.46),
    "kit_hazard": (0.9, 0.75, 0.1), "kit_safety": (0.9, 0.71, 0.17), "kit_signal_red": (0.75, 0.2, 0.17),
    "kit_motor": (0.25, 0.37, 0.5), "kit_rubber": (0.12, 0.14, 0.15), "kit_glass": (0.11, 0.16, 0.2),
    "kit_screen": (0.1, 0.4, 0.4), "kit_vent": (0.35, 0.37, 0.4), "kit_seam": (0.1, 0.13, 0.16),
    "kit_gauge": (0.94, 0.94, 0.91), "kit_grating": (0.55, 0.57, 0.58), "kit_lens": (0.84, 0.86, 0.85),
    "kit_panel_white": (0.89, 0.91, 0.9), "kit_glow": (1.0, 0.45, 0.15), "accent": (0.65, 0.26, 0.18),
    "belt": (0.85, 0.88, 0.9), "film": (0.12, 0.35, 0.27), "piece": (0.48, 0.29, 0.19),
}


# ---------------------------------------------------------------- scene helpers

def G(x, y, z):
    """Godot axes to Blender axes (glTF export turns them back)."""
    return Vector((x, -z, y))


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def material(name, image=None):
    found = bpy.data.materials.get(name)
    if found:
        return found
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    colour = PREVIEW_COLOURS.get(name)
    if name.startswith("paint_#"):
        h = name[7:]
        colour = tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    if colour:
        bsdf.inputs["Base Color"].default_value = (*colour, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.45
    if name.startswith("kit_") and ("stainless" in name or name in ("kit_polished", "kit_chrome")):
        bsdf.inputs["Metallic"].default_value = 0.6
    if image:
        tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(image)
        mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        bsdf.inputs["Roughness"].default_value = 0.35
    return mat


def empty(name, at=(0, 0, 0), parent=None):
    obj = bpy.data.objects.new(name, None)
    obj.empty_display_size = 0.2
    obj.location = G(*at)
    bpy.context.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
        obj.location = G(*at)
    return obj


class Builder:
    """Collects geometry per material into one bmesh per (parent, material)."""

    def __init__(self):
        self.meshes = {}

    def bm(self, parent, mat):
        key = (parent.name if parent else "", mat)
        if key not in self.meshes:
            self.meshes[key] = (parent, bmesh.new(), [])
        return self.meshes[key][1]

    def flush(self, prefix):
        index = 0
        for (pname, mat), (parent, bm, _) in self.meshes.items():
            mesh = bpy.data.meshes.new("%s_%d" % (prefix, index))
            bm.normal_update()
            bm.to_mesh(mesh)
            bm.free()
            mesh.materials.append(material(mat) if not isinstance(mat, tuple) else material(mat[0], mat[1]))
            obj = bpy.data.objects.new("%s_%s_%d" % (prefix, mat if isinstance(mat, str) else mat[0], index), mesh)
            bpy.context.collection.objects.link(obj)
            if parent is not None:
                obj.parent = parent
                # Children are authored in world (Godot) space; undo the parent's offset.
                obj.matrix_parent_inverse = Matrix.Translation(parent.location).inverted()
            for poly in mesh.polygons:
                poly.use_smooth = True
            mesh.set_sharp_from_angle(angle=math.radians(38))
            index += 1
        self.meshes = {}


B = Builder()


def _place(bm, geom_verts, matrix):
    bmesh.ops.transform(bm, matrix=matrix, verts=geom_verts)


def _axis_matrix(axis):
    if axis == "x":
        return Matrix.Rotation(math.radians(90), 4, "Y")
    if axis == "z":  # Godot z is Blender -y
        return Matrix.Rotation(math.radians(90), 4, "X")
    return Matrix.Identity(4)


def box(mat, at, size, parent=None, rot=(0, 0, 0), bevel=0.0):
    """Axis-aligned box in Godot space, optionally rotated (radians about Godot x, y, z)."""
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    bmesh.ops.create_cube(tmp, size=1.0)
    sx, sy, sz = size
    scale = Matrix.Diagonal((sx, sz, sy, 1.0))
    rx, ry, rz = rot
    rotation = Matrix.Rotation(rx, 4, "X") @ Matrix.Rotation(-rz, 4, "Y") @ Matrix.Rotation(ry, 4, "Z")
    rotation = Matrix.Rotation(ry, 4, "Z") @ Matrix.Rotation(rx, 4, "X") @ Matrix.Rotation(-rz, 4, "Y")
    bmesh.ops.transform(tmp, matrix=Matrix.Translation(G(*at)) @ rotation @ scale, verts=tmp.verts)
    if bevel > 0:
        bmesh.ops.bevel(tmp, geom=list(tmp.edges), offset=bevel, segments=1, affect="EDGES", profile=0.5)
    _merge(bm, tmp)


def cylinder(mat, at, radius, depth, parent=None, axis="y", segments=24, radius2=None, caps=True, rot=None):
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    bmesh.ops.create_cone(tmp, cap_ends=caps, cap_tris=False, segments=segments, radius1=radius,
        radius2=radius if radius2 is None else radius2, depth=depth)
    # create_cone builds along Blender z (Godot y).
    m = Matrix.Translation(G(*at)) @ (rot if rot is not None else _axis_matrix(axis))
    bmesh.ops.transform(tmp, matrix=m, verts=tmp.verts)
    _merge(bm, tmp)


def tube(mat, at, radius, depth, wall, parent=None, axis="y", segments=32):
    """Open cylinder with wall thickness: outer and inner skins plus a top lip."""
    cylinder(mat, at, radius, depth, parent, axis, segments, caps=False)
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    bmesh.ops.create_cone(tmp, cap_ends=False, segments=segments, radius1=radius - wall, radius2=radius - wall, depth=depth)
    bmesh.ops.reverse_faces(tmp, faces=tmp.faces)
    bmesh.ops.transform(tmp, matrix=Matrix.Translation(G(*at)) @ _axis_matrix(axis), verts=tmp.verts)
    _merge(bm, tmp)
    # Lip ring.
    lip_at = Vector(at) + Vector((0, depth / 2, 0)) if axis == "y" else Vector(at)
    torus(mat, tuple(lip_at), radius - wall / 2, wall / 2, parent, axis, segments, 6)


def torus(mat, at, major, minor, parent=None, axis="y", segments=32, rings=8):
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    verts = []
    for i in range(segments):
        a = i / segments * math.tau
        ring = []
        for j in range(rings):
            b = j / rings * math.tau
            r = major + minor * math.cos(b)
            ring.append(tmp.verts.new((r * math.cos(a), r * math.sin(a), minor * math.sin(b))))
        verts.append(ring)
    for i in range(segments):
        for j in range(rings):
            a, b = verts[i][j], verts[(i + 1) % segments][j]
            c, d = verts[(i + 1) % segments][(j + 1) % rings], verts[i][(j + 1) % rings]
            tmp.faces.new((a, b, c, d))
    bmesh.ops.transform(tmp, matrix=Matrix.Translation(G(*at)) @ _axis_matrix(axis), verts=tmp.verts)
    _merge(bm, tmp)


def pipe(mat, a, b, radius, parent=None, segments=14, joints=True):
    a, b = Vector(a), Vector(b)
    d = b - a
    length = d.length
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    bmesh.ops.create_cone(tmp, cap_ends=True, segments=segments, radius1=radius, radius2=radius, depth=length)
    ga, gb = G(*a), G(*b)
    direction = (gb - ga).normalized()
    rot = direction.to_track_quat("Z", "Y").to_matrix().to_4x4()
    bmesh.ops.transform(tmp, matrix=Matrix.Translation((ga + gb) / 2) @ rot, verts=tmp.verts)
    _merge(bm, tmp)
    if joints:
        sphere(mat, tuple(b), radius * 1.08, parent, 12, 6)


def sphere(mat, at, radius, parent=None, u=16, v=8, scale=(1, 1, 1)):
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    bmesh.ops.create_uvsphere(tmp, u_segments=u, v_segments=v, radius=radius)
    sx, sy, sz = scale
    bmesh.ops.transform(tmp, matrix=Matrix.Translation(G(*at)) @ Matrix.Diagonal((sx, sz, sy, 1)), verts=tmp.verts)
    _merge(bm, tmp)


def frustum(mat, at, bottom, top, height, parent=None):
    """Square hopper: `bottom` and `top` are (x, z) sizes; `at` is the centre of the bottom face."""
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    x, y, z = at
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    low = [tmp.verts.new(G(x + cx * bottom[0] / 2, y, z + cz * bottom[1] / 2)) for cx, cz in corners]
    high = [tmp.verts.new(G(x + cx * top[0] / 2, y + height, z + cz * top[1] / 2)) for cx, cz in corners]
    for i in range(4):
        tmp.faces.new((low[i], low[(i + 1) % 4], high[(i + 1) % 4], high[i]))
    tmp.faces.new(list(reversed(low)))
    bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces)
    # Inside skin so the open top shows the hopper wall from inside.
    inner = bmesh.ops.duplicate(tmp, geom=list(tmp.faces))
    bmesh.ops.reverse_faces(tmp, faces=[f for f in inner["geom"] if isinstance(f, bmesh.types.BMFace)])
    _merge(bm, tmp)


def quad(mat, at, size, normal="-z", parent=None):
    """Flat textured plate facing `normal` in Godot space ("-z" faces the front)."""
    bm = B.bm(parent, mat)
    tmp = bmesh.new()
    w, h = size
    uv = tmp.loops.layers.uv.new("UVMap")
    x, y, z = at
    # Seen from the front (-z), the viewer's right is Godot -x.
    if normal == "-z":
        pts = [G(x + w / 2, y - h / 2, z), G(x - w / 2, y - h / 2, z), G(x - w / 2, y + h / 2, z), G(x + w / 2, y + h / 2, z)]
    elif normal == "+z":
        pts = [G(x - w / 2, y - h / 2, z), G(x + w / 2, y - h / 2, z), G(x + w / 2, y + h / 2, z), G(x - w / 2, y + h / 2, z)]
    elif normal == "-x":
        pts = [G(x, y - h / 2, z + w / 2), G(x, y - h / 2, z - w / 2), G(x, y + h / 2, z - w / 2), G(x, y + h / 2, z + w / 2)]
    else:  # +x
        pts = [G(x, y - h / 2, z - w / 2), G(x, y - h / 2, z + w / 2), G(x, y + h / 2, z + w / 2), G(x, y + h / 2, z - w / 2)]
    face = tmp.faces.new([tmp.verts.new(p) for p in pts])
    for loop, coords in zip(face.loops, ((0, 0), (1, 0), (1, 1), (0, 1))):
        loop[uv].uv = coords
    _merge(bm, tmp)


def _merge(bm, tmp):
    """Append tmp into bm, keeping UVs when present."""
    src_uv = tmp.loops.layers.uv.active
    dst_uv = bm.loops.layers.uv.active or bm.loops.layers.uv.new("UVMap")
    vmap = {v: bm.verts.new(v.co) for v in tmp.verts}
    for f in tmp.faces:
        try:
            nf = bm.faces.new([vmap[v] for v in f.verts])
        except ValueError:
            continue
        nf.smooth = True
        if src_uv is not None:
            for l_src, l_dst in zip(f.loops, nf.loops):
                l_dst[dst_uv].uv = l_src[src_uv].uv
    tmp.free()


def foot(at, parent=None):
    x, y, z = at
    cylinder("kit_rubber", (x, 0.015, z), 0.05, 0.03, parent, segments=12)
    cylinder("kit_chrome", (x, 0.07, z), 0.015, 0.08, parent, segments=8)


def leg(at, height, parent=None, mat="kit_stainless", size=0.06):
    x, y, z = at
    box(mat, (x, y + height / 2, z), (size, height, size), parent, bevel=0.004)


def handrail(a, b, height=1.05, parent=None, mat="kit_safety"):
    ax, ay, az = a
    bx, by, bz = b
    pipe(mat, (ax, ay + height, az), (bx, by + height, bz), 0.022, parent, joints=False)
    pipe(mat, (ax, ay + height * 0.5, az), (bx, by + height * 0.5, bz), 0.018, parent, joints=False)
    n = max(1, int(Vector((bx - ax, 0, bz - az)).length / 1.1))
    for i in range(n + 1):
        t = i / n
        x, z = ax + (bx - ax) * t, az + (bz - az) * t
        pipe(mat, (x, ay, z), (x, ay + height, z), 0.022, parent, joints=False)
    # Toe board.
    mid = ((ax + bx) / 2, ay + 0.06, (az + bz) / 2)
    length = Vector((bx - ax, 0, bz - az)).length
    along_x = abs(bx - ax) > abs(bz - az)
    box(mat, mid, (length, 0.12, 0.012) if along_x else (0.012, 0.12, length), parent)


def bolts(mat, centre, radius, count, axis_normal, parent=None, size=0.018):
    cx, cy, cz = centre
    for i in range(count):
        a = i / count * math.tau
        if axis_normal == "z":
            at = (cx + math.cos(a) * radius, cy + math.sin(a) * radius, cz)
        else:
            at = (cx, cy + math.sin(a) * radius, cz + math.cos(a) * radius)
        cylinder(mat, at, size, 0.02, parent, axis=axis_normal, segments=6)


def export(name):
    for obj in bpy.data.objects:
        obj.select_set(True)
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True, export_yup=True,
        export_materials="EXPORT", export_image_format="AUTO", export_extras=False, export_cameras=False,
        export_lights=False, export_animations=False)
    tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in bpy.data.objects if o.type == "MESH")
    print("Wrote %s (%d triangles)" % (path, tris))
    if PREVIEW:
        render_preview(name)


def render_preview(name):
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in [e.identifier for e in
        bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE"
    sc.render.resolution_x, sc.render.resolution_y = 1200, 900
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.55, 0.6, 0.65, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.9
    sc.world = world
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 3.5
    sun.rotation_euler = (math.radians(50), 0, math.radians(30))
    bpy.context.collection.objects.link(sun)
    lo = Vector((1e9,) * 3)
    hi = Vector((-1e9,) * 3)
    for o in bpy.data.objects:
        if o.type == "MESH":
            for corner in o.bound_box:
                w = o.matrix_world @ Vector(corner)
                lo = Vector(map(min, lo, w))
                hi = Vector(map(max, hi, w))
    centre = (lo + hi) / 2
    span = (hi - lo).length
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    bpy.context.collection.objects.link(cam)
    sc.camera = cam
    for tag, direction in (("front", Vector((-0.55, 1.0, 0.55))), ("back", Vector((0.7, -1.0, 0.6)))):
        cam.location = centre + direction.normalized() * span * 1.05
        cam.rotation_euler = (centre - cam.location).to_track_quat("-Z", "Y").to_euler()
        cam.data.lens = 40
        sc.render.filepath = os.path.join(PREVIEW, "%s_%s.png" % (name, tag))
        bpy.ops.render.render(write_still=True)


# ---------------------------------------------------------------- nut roaster

def nut_roaster():
    reset()
    root = None
    # Floor pad and hazard edge along the dock side.
    box("kit_pad", (0, 0.025, 0), (6.9, 0.05, 4.9))
    box("kit_hazard", (0, 0.052, -2.38), (6.6, 0.004, 0.09))
    drum = Vector((-1.45, 1.92, 0.3))
    # Burner cabinet carrying the drum: panels, vents, access doors, feet.
    cab = (-1.45, 0.62, 0.35)
    box("paint_#2f3a42", cab, (1.95, 1.1, 2.0), bevel=0.02)
    for x in (-2.3, -0.6):
        for z in (-0.55, 1.25):
            foot((x, 0, z))
    for x in (-1.95, -0.95):
        box("kit_vent", (x, 0.55, -0.66), (0.62, 0.42, 0.012))
        box("kit_seam", (x, 0.55, -0.667), (0.66, 0.46, 0.004))
    box("kit_seam", (-1.45, 0.62, -0.662), (0.008, 1.0, 0.004))
    box("kit_seam", (-0.47, 0.62, 0.35), (0.004, 0.9, 1.7))
    box("kit_vent", (-0.465, 0.45, 0.35), (0.008, 0.3, 1.2))
    quad(("tex_logo_sign", os.path.join(ROOT, "assets", "brand", "logo_sign.png")), (-1.45, 0.98, -0.668), (1.1, 0.28))
    # Cradle saddles.
    for z in (-0.25, 0.95):
        box("paint_#2f3a42", (drum.x, 1.25, z), (1.3, 0.2, 0.18), bevel=0.01)
    # Drum housing: painted shell, polished bands, front and back plates.
    cylinder("accent", (drum.x, drum.y, drum.z + 0.35), 0.84, 1.7, axis="z", segments=40)
    for dz in (-0.42, 0.35, 1.12):
        torus("kit_polished", (drum.x, drum.y, drum.z + dz + 0.0), 0.855, 0.03, axis="z", segments=40, rings=6)
    cylinder("kit_polished", (drum.x, drum.y, drum.z - 0.55), 0.92, 0.08, axis="z", segments=40)
    bolts("kit_chrome", (drum.x, drum.y, drum.z - 0.595), 0.86, 20, "z")
    cylinder("kit_stainless_dark", (drum.x, drum.y, drum.z + 1.25), 0.88, 0.1, axis="z", segments=40)
    # Door with sight glass, hinge and latch handle.
    door = (drum.x + 0.05, drum.y - 0.12, drum.z - 0.62)
    cylinder("kit_stainless", door, 0.4, 0.06, axis="z", segments=32)
    cylinder("kit_glass", (door[0], door[1], door[2] - 0.035), 0.27, 0.02, axis="z", segments=32)
    torus("kit_polished", (door[0], door[1], door[2] - 0.04), 0.3, 0.022, axis="z", segments=32, rings=6)
    box("kit_chrome", (door[0] - 0.43, door[1], door[2]), (0.08, 0.22, 0.08))
    pipe("kit_chrome", (door[0] + 0.25, door[1] + 0.05, door[2] - 0.05), (door[0] + 0.25, door[1] + 0.05, door[2] - 0.15), 0.018)
    pipe("kit_chrome", (door[0] + 0.25, door[1] + 0.05, door[2] - 0.15), (door[0] + 0.55, door[1] + 0.05, door[2] - 0.15), 0.018)
    sphere("kit_rubber", (door[0] + 0.58, door[1] + 0.05, door[2] - 0.15), 0.035)
    # Sampling trier, two thermometer dials, inspection lamp.
    pipe("kit_chrome", (drum.x - 0.5, drum.y + 0.35, drum.z - 0.6), (drum.x - 0.5, drum.y + 0.35, drum.z - 0.82), 0.03, joints=False)
    sphere("kit_rubber", (drum.x - 0.5, drum.y + 0.35, drum.z - 0.84), 0.04, scale=(1, 1, 1.4))
    for dx in (0.42, -0.62):
        cylinder("kit_chrome", (drum.x + dx, drum.y + 0.48, drum.z - 0.6), 0.085, 0.04, axis="z", segments=20)
        cylinder("kit_gauge", (drum.x + dx, drum.y + 0.48, drum.z - 0.625), 0.07, 0.01, axis="z", segments=20)
        box("kit_seam", (drum.x + dx + 0.02, drum.y + 0.5, drum.z - 0.632), (0.05, 0.006, 0.003))
    cylinder("kit_lens", (drum.x + 0.45, drum.y - 0.45, drum.z - 0.6), 0.05, 0.03, axis="z", segments=14)
    # Drive at the back: motor, gearbox and a yellow chain guard.
    box("paint_#2f3a42", (drum.x, drum.y - 0.2, drum.z + 1.45), (0.42, 0.42, 0.3), bevel=0.01)
    cylinder("kit_motor", (drum.x + 0.45, drum.y - 0.2, drum.z + 1.5), 0.17, 0.42, axis="x", segments=20)
    for i in range(8):
        a = i / 8 * math.tau
        box("kit_motor", (drum.x + 0.45, drum.y - 0.2 + math.sin(a) * 0.17, drum.z + 1.5 + math.cos(a) * 0.17),
            (0.36, 0.025, 0.025), rot=(a, 0, 0))
    box("kit_safety", (drum.x - 0.3, drum.y - 0.45, drum.z + 1.33), (0.12, 0.95, 0.32), bevel=0.01)
    # Charging hopper with slide gate on top of the drum.
    hop = (drum.x, drum.y + 0.82, drum.z + 0.55)
    cylinder("kit_stainless", (hop[0], hop[1] - 0.06, hop[2]), 0.13, 0.16, segments=16)
    box("kit_stainless_dark", (hop[0], hop[1] + 0.05, hop[2]), (0.4, 0.06, 0.3))
    box("kit_chrome", (hop[0] + 0.3, hop[1] + 0.05, hop[2]), (0.25, 0.03, 0.04))
    frustum("kit_stainless", (hop[0], hop[1] + 0.08, hop[2]), (0.28, 0.28), (0.95, 0.95), 0.62)
    box("kit_polished", (hop[0], hop[1] + 0.71, hop[2]), (1.0, 0.035, 1.0))
    # Exhaust duct to the chaff cyclone and up through a rain cap.
    cy = (-2.95, 0, 1.75)
    pipe("kit_polished", (drum.x + 0.35, drum.y + 0.7, drum.z + 1.05), (drum.x + 0.35, 3.55, drum.z + 1.05), 0.13)
    pipe("kit_polished", (drum.x + 0.35, 3.55, drum.z + 1.05), (cy[0], 3.55, drum.z + 1.05), 0.13)
    pipe("kit_polished", (cy[0], 3.55, drum.z + 1.05), (cy[0], 3.55, cy[2]), 0.13)
    cylinder("kit_stainless", (cy[0], 3.05, cy[2]), 0.42, 0.95, segments=28)
    cylinder("kit_stainless", (cy[0], 2.2, cy[2]), 0.42, 0.75, radius2=0.42, segments=28)
    cylinder("kit_stainless", (cy[0], 2.2, cy[2]), 0.42, 0.75, segments=28, radius2=0.09,
        rot=Matrix.Rotation(math.radians(180), 4, "X"))
    torus("kit_polished", (cy[0], 3.52, cy[2]), 0.42, 0.025, segments=28, rings=6)
    pipe("kit_polished", (cy[0], 3.5, cy[2]), (cy[0], 4.15, cy[2]), 0.14)
    cylinder("kit_stainless_dark", (cy[0], 4.28, cy[2]), 0.28, 0.16, radius2=0.04, segments=20)
    for i in range(4):
        a = i / 4 * math.tau + math.pi / 4
        pipe("kit_stainless_dark", (cy[0] + math.cos(a) * 0.12, 4.17, cy[2] + math.sin(a) * 0.12),
            (cy[0] + math.cos(a) * 0.12, 4.23, cy[2] + math.sin(a) * 0.12), 0.012, joints=False)
    for i in range(4):
        a = i / 4 * math.tau + math.pi / 4
        x, z = cy[0] + math.cos(a) * 0.46, cy[2] + math.sin(a) * 0.46
        leg((x, 0, z), 3.0, mat="kit_stainless_dark", size=0.06)
    box("kit_stainless_dark", (cy[0], 2.62, cy[2]), (0.98, 0.05, 0.98))
    # Chaff drawer under the cone.
    pipe("kit_stainless", (cy[0], 1.5, cy[2]), (cy[0], 0.75, cy[2]), 0.07, joints=False)
    box("paint_#2f3a42", (cy[0], 0.38, cy[2]), (0.55, 0.62, 0.5), bevel=0.01)
    box("kit_chrome", (cy[0], 0.5, cy[2] - 0.26), (0.2, 0.03, 0.03))
    # Cooling sieve in front of the drum door: base with suction fan, perforated tray, rim, arms.
    cool = (drum.x, 0.0, -1.55)
    cylinder("kit_stainless_dark", (cool[0], 0.35, cool[2]), 0.58, 0.7, segments=32)
    cylinder("kit_stainless", (cool[0], 0.78, cool[2]), 0.96, 0.16, segments=48, radius2=0.98)
    cylinder("kit_grating", (cool[0], 0.865, cool[2]), 0.92, 0.012, segments=48)
    tube("kit_polished", (cool[0], 0.96, cool[2]), 0.98, 0.22, 0.02, segments=48)
    box("kit_motor", (cool[0] + 0.55, 0.32, cool[2] + 0.25), (0.35, 0.35, 0.35), bevel=0.01)
    pipe("kit_stainless_dark", (cool[0] + 0.55, 0.32, cool[2] + 0.42), (cool[0] + 0.55, 0.32, cool[2] + 1.0), 0.11)
    pipe("kit_stainless_dark", (cool[0] + 0.55, 0.32, cool[2] + 1.0), (cool[0] - 1.25, 0.32, cool[2] + 1.0), 0.11)
    pipe("kit_stainless_dark", (cool[0] - 1.25, 0.32, cool[2] + 1.0), (cy[0], 0.32, cy[2] - 0.6), 0.11)
    pipe("kit_stainless_dark", (cy[0], 0.32, cy[2] - 0.6), (cy[0], 2.1, cy[2] - 0.6), 0.11)
    pipe("kit_stainless_dark", (cy[0], 2.1, cy[2] - 0.6), (cy[0], 2.4, cy[2] - 0.35), 0.11)
    # Discharge door on the tray rim and a chute to the output totes.
    box("kit_stainless", (cool[0] + 0.98, 0.93, cool[2] - 0.2), (0.12, 0.18, 0.34))
    box("kit_signal_red", (cool[0] + 1.06, 1.06, cool[2] - 0.2), (0.05, 0.05, 0.05))
    box("kit_polished", (cool[0] + 1.33, 0.8, cool[2] - 0.3), (0.62, 0.025, 0.3), rot=(0, 0, -0.35))
    # Drum door chute down to the sieve.
    box("kit_polished", (door[0], 1.38, -1.0), (0.34, 0.025, 0.7), rot=(0.62, 0, 0))
    for side in (-1, 1):
        box("kit_polished", (door[0] + side * 0.17, 1.42, -1.0), (0.02, 0.1, 0.7), rot=(0.62, 0, 0))
    # Stirring arms (turn while roasted kernels cool).
    arms = empty("Pivot_CoolerArms", (cool[0], 0.9, cool[2]))
    cylinder("kit_polished", (cool[0], 1.02, cool[2]), 0.09, 0.26, arms, segments=16)
    cylinder("kit_motor", (cool[0], 1.25, cool[2]), 0.13, 0.22, arms, segments=16)
    for i in range(4):
        a = i / 4 * math.tau
        for r in (0.25, 0.5, 0.75):
            x, z = cool[0] + math.cos(a) * r, cool[2] + math.sin(a) * r
            box("kit_stainless", (x, 0.93, z), (0.03, 0.1, 0.16), arms, rot=(0, a + 0.6, 0))
        box("kit_polished", (cool[0] + math.cos(a) * 0.45, 1.0, cool[2] + math.sin(a) * 0.45), (0.9, 0.035, 0.05), arms,
            rot=(0, -a, 0))
    B.flush("arms")
    # Sack tipping station, screw feeder and Z-bucket elevator up to the hopper.
    elev = (1.65, 0, 0.75)
    box("kit_stainless", (elev[0], 0.42, elev[2]), (0.7, 0.84, 0.7), bevel=0.01)
    frustum("kit_stainless", (elev[0], 0.55, -0.15), (0.3, 0.3), (0.9, 0.8), 0.45)
    box("kit_grating", (elev[0], 1.005, -0.15), (0.9, 0.012, 0.8))
    for x in (-0.38, 0.38):
        for z in (-0.5, 0.2):
            leg((elev[0] + x, 0, z), 0.55)
    pipe("kit_stainless", (elev[0], 0.45, -0.15), (elev[0], 0.45, 0.4), 0.1)
    box("kit_stainless", (elev[0], 2.25, elev[2]), (0.38, 3.3, 0.38), bevel=0.008)
    for y in (0.9, 2.0, 3.1):
        box("kit_glass", (elev[0], y, elev[2] - 0.195), (0.2, 0.32, 0.01))
        box("kit_seam", (elev[0], y, elev[2] - 0.198), (0.24, 0.36, 0.004))
    box("kit_stainless", (elev[0] - 1.45, 3.85, elev[2]), (3.3, 0.36, 0.38), bevel=0.008)
    box("kit_stainless", (hop[0], 3.6, hop[2] + 0.2), (0.26, 0.36, 0.26))
    pipe("kit_stainless", (hop[0], 3.42, hop[2] + 0.2), (hop[0], 3.42 - 0.18, hop[2] + 0.1), 0.08)
    box("kit_stainless_dark", (elev[0] + 0.1, 4.12, elev[2]), (0.55, 0.22, 0.45), bevel=0.01)
    cylinder("kit_motor", (elev[0] + 0.45, 4.12, elev[2]), 0.11, 0.3, axis="x", segments=16)
    for y in (1.5, 2.9):
        pipe("kit_stainless_dark", (elev[0] - 0.19, y, elev[2]), (drum.x + 0.85, y - 0.4, drum.z + 0.4), 0.025, joints=False)
    pipe("kit_stainless_dark", (elev[0] - 1.45, 3.67, elev[2]), (elev[0] - 1.45, 2.75, elev[2]), 0.04, joints=False)
    # Control cabinet with HMI, e-stop, nameplate and a cable tray to the roaster.
    cc = (2.72, 0, 1.68)
    box("paint_#2f3a42", (cc[0], 0.06, cc[2]), (1.0, 0.12, 0.56))
    box("kit_panel_white", (cc[0], 1.12, cc[2]), (0.96, 2.0, 0.52), bevel=0.012)
    box("kit_seam", (cc[0], 1.12, cc[2] - 0.262), (0.006, 1.9, 0.004))
    box("kit_screen", (cc[0] - 0.22, 1.55, cc[2] - 0.265), (0.34, 0.24, 0.01))
    box("kit_seam", (cc[0] - 0.22, 1.55, cc[2] - 0.262), (0.38, 0.28, 0.004))
    cylinder("kit_safety", (cc[0] + 0.24, 1.6, cc[2] - 0.27), 0.06, 0.02, axis="z", segments=16)
    cylinder("kit_signal_red", (cc[0] + 0.24, 1.6, cc[2] - 0.29), 0.04, 0.04, axis="z", segments=16)
    for i, colour in enumerate(("kit_chrome", "kit_lens", "kit_signal_red")):
        cylinder(colour, (cc[0] + 0.12 + i * 0.1, 1.4, cc[2] - 0.27), 0.025, 0.03, axis="z", segments=10)
    quad(("tex_roaster_plate", os.path.join(OUT, "roaster_plate.png")), (cc[0], 1.05, cc[2] - 0.268), (0.72, 0.27))
    for x in (-0.3, 0.3):
        box("kit_chrome", (cc[0] + x, 0.6, cc[2] - 0.27), (0.03, 0.12, 0.02))
    box("kit_vent", (cc[0] + 0.483, 0.5, cc[2]), (0.006, 0.3, 0.3))
    box("kit_grating", (0.65, 3.15, 1.7), (3.6, 0.04, 0.3))
    for x in (-1.0, 0.6, 2.2):
        pipe("kit_stainless_dark", (x, 3.13, 1.7), (x, 3.6, 1.7), 0.02, joints=False)
    pipe("kit_frame_dark", (cc[0], 2.12, cc[2]), (cc[0], 3.13, 1.7), 0.04, joints=False)
    # Operator pendant on a swing arm beside the door.
    pipe("kit_polished", (-0.35, 1.25, -0.4), (-0.35, 2.4, -0.4), 0.035)
    pipe("kit_polished", (-0.35, 2.4, -0.4), (-0.35, 2.4, -0.85), 0.03)
    box("paint_#2f3a42", (-0.35, 2.2, -0.9), (0.32, 0.36, 0.14), bevel=0.01)
    box("kit_screen", (-0.35, 2.24, -0.972), (0.22, 0.14, 0.006))
    cylinder("kit_signal_red", (-0.35, 2.08, -0.98), 0.028, 0.03, axis="z", segments=12)
    # Gas train: yellow pipe, valves, pressure gauge.
    gas = [(0.0, 0.25, 1.9), (-0.42, 0.25, 1.9), (-0.42, 0.25, 0.9), (-0.42, 0.85, 0.9), (-0.47, 0.85, 0.6)]
    for a, b in zip(gas, gas[1:]):
        pipe("kit_safety", a, b, 0.035)
    box("kit_signal_red", (-0.42, 0.5, 0.9), (0.12, 0.12, 0.12))
    box("kit_frame_dark", (-0.42, 0.5, 1.2), (0.1, 0.18, 0.1))
    cylinder("kit_gauge", (-0.36, 0.72, 0.9), 0.05, 0.02, axis="x", segments=14)
    B.flush("roaster")
    export("nut_roaster")


# ---------------------------------------------------------------- pouch packer

def pouch_packer():
    reset()
    box("kit_pad", (0, 0.025, 0), (5.9, 0.05, 3.9))
    box("kit_hazard", (0, 0.052, -1.88), (5.6, 0.004, 0.09))
    c = (0.55, 0.4)  # x, z of the weigher axis
    # Mezzanine: four posts, braces, grating deck, handrails, ladder.
    posts = [(c[0] - 1.05, c[1] - 0.95), (c[0] + 1.05, c[1] - 0.95), (c[0] - 1.05, c[1] + 1.05), (c[0] + 1.05, c[1] + 1.05)]
    for x, z in posts:
        box("accent", (x, 1.2, z), (0.12, 2.4, 0.12), bevel=0.006)
        box("kit_frame_dark", (x, 0.01, z), (0.24, 0.02, 0.24))
    for (x0, z0), (x1, z1) in ((posts[0], posts[2]), (posts[1], posts[3]), (posts[2], posts[3])):
        pipe("accent", (x0, 0.3, z0), (x1, 2.2, z1), 0.03, joints=False)
    deck_y = 2.42
    box("accent", (c[0], deck_y - 0.06, c[1] + 0.05), (2.3, 0.12, 2.2))
    box("kit_grating", (c[0], deck_y + 0.005, c[1] + 0.05), (2.28, 0.012, 2.18))
    box("kit_grating", (c[0], deck_y - 0.1, c[1] + 0.05), (0.7, 0.13, 0.7))
    handrail((c[0] - 1.15, deck_y, c[1] - 1.05), (c[0] + 1.15, deck_y, c[1] - 1.05))
    handrail((c[0] - 1.15, deck_y, c[1] - 1.05), (c[0] - 1.15, deck_y, c[1] + 1.15))
    handrail((c[0] - 1.15, deck_y, c[1] + 1.15), (c[0] + 0.55, deck_y, c[1] + 1.15))
    handrail((c[0] + 1.15, deck_y, c[1] - 1.05), (c[0] + 1.15, deck_y, c[1] + 0.35))
    lx = c[0] + 1.2
    for side in (-0.22, 0.22):
        pipe("kit_safety", (lx, 0.0, c[1] + 0.75 + side), (lx, deck_y + 1.0, c[1] + 0.75 + side), 0.022, joints=False)
    for i in range(1, 9):
        y = i * 0.29
        pipe("kit_safety", (lx, y, c[1] + 0.53), (lx, y, c[1] + 0.97), 0.016, joints=False)
    # Company banner on the front rail.
    quad(("tex_logo_sign", os.path.join(ROOT, "assets", "brand", "logo_sign.png")), (c[0], deck_y + 0.62, c[1] - 1.075),
        (1.5, 0.38))
    # Multihead weigher.
    wy = deck_y
    for i in range(4):
        a = i / 4 * math.tau + math.pi / 4
        leg((c[0] + math.cos(a) * 0.42, wy, c[1] + math.sin(a) * 0.42), 0.55, size=0.07)
    # Drive housing: a drum carrying the ring of hoppers, polished bands top and bottom.
    cylinder("kit_stainless", (c[0], wy + 1.1, c[1]), 0.7, 0.9, segments=42)
    torus("kit_polished", (c[0], wy + 1.55, c[1]), 0.7, 0.022, segments=42, rings=6)
    torus("kit_polished", (c[0], wy + 0.65, c[1]), 0.7, 0.022, segments=42, rings=6)
    cylinder("kit_stainless", (c[0], wy + 0.55, c[1]), 0.62, 0.2, radius2=0.7, segments=42)
    heads = 14
    for i in range(heads):
        a = (i + 0.5) / heads * math.tau
        ca, sa = math.cos(a), math.sin(a)
        # Pool hopper over a weigh hopper, side by side all round the drum, with their gates.
        for y, depth, mat in ((wy + 1.4, 0.24, "kit_stainless"), (wy + 1.05, 0.26, "kit_polished")):
            box(mat, (c[0] + ca * 0.79, y, c[1] + sa * 0.79), (0.18, depth, 0.28), rot=(0, -a, 0), bevel=0.006)
            box("kit_stainless_dark", (c[0] + ca * 0.79, y - depth / 2 - 0.015, c[1] + sa * 0.79), (0.16, 0.02, 0.24),
                rot=(0, -a, 0))
        box("kit_seam", (c[0] + ca * 0.932, wy + 1.4, c[1] + sa * 0.932), (0.006, 0.16, 0.2), rot=(0, -a, 0))
    # Feed table on top: a shallow polished cone with low radial dividers for the linear feeders.
    cylinder("kit_polished", (c[0], wy + 1.62, c[1]), 0.94, 0.1, radius2=0.3, segments=42)
    torus("kit_polished", (c[0], wy + 1.575, c[1]), 0.94, 0.018, segments=42, rings=6)
    for i in range(heads):
        a = i / heads * math.tau
        # Follow the table's slope down and out (it falls 0.1 m over 0.64 m).
        box("kit_stainless_dark", (c[0] + math.cos(a) * 0.6, wy + 1.645, c[1] + math.sin(a) * 0.6), (0.52, 0.035, 0.008),
            rot=(0, -a, -0.155))
    # Collating funnel and timing hopper down through the deck into the forming tube.
    cylinder("kit_stainless", (c[0], wy + 0.12, c[1]), 0.72, 0.36, radius2=0.18,
        rot=Matrix.Rotation(math.radians(180), 4, "X"))
    cylinder("kit_stainless", (c[0], wy + 0.32, c[1]), 0.72, 0.04, segments=36)
    cylinder("kit_stainless", (c[0], wy - 0.25, c[1]), 0.17, 0.4, segments=20)
    # Top cone turns slowly and vibrates product onto the feed pans.
    cone = empty("Pivot_WeigherCone", (c[0], wy + 1.72, c[1]))
    cylinder("kit_polished", (c[0], wy + 1.8, c[1]), 0.32, 0.22, cone, segments=28, radius2=0.04)
    cylinder("kit_stainless_dark", (c[0], wy + 1.7, c[1]), 0.34, 0.04, cone, segments=28)
    for i in range(6):
        a = i / 6 * math.tau
        box("kit_stainless_dark", (c[0] + math.cos(a) * 0.16, wy + 1.83, c[1] + math.sin(a) * 0.16), (0.17, 0.012, 0.02), cone,
            rot=(0, -a, 0.6))
    B.flush("cone")
    # Weigher HMI on a pole at the deck front corner.
    pipe("kit_polished", (c[0] - 0.95, wy, c[1] - 0.85), (c[0] - 0.95, wy + 1.35, c[1] - 0.85), 0.03)
    box("kit_stainless_dark", (c[0] - 0.95, wy + 1.45, c[1] - 0.88), (0.42, 0.3, 0.06), rot=(-0.25, 0.5, 0), bevel=0.008)
    box("kit_screen", (c[0] - 0.96, wy + 1.45, c[1] - 0.915), (0.36, 0.24, 0.01), rot=(-0.25, 0.5, 0))
    # Incline infeed conveyor from a floor tote tipper up to the cone.
    start = Vector((-2.45, 0.95, -0.85))
    end = Vector((c[0] - 0.15, wy + 2.0, c[1]))
    d = end - start
    flat = math.atan2(-(d.z), d.x)
    rise = math.atan2(d.y, math.hypot(d.x, d.z))
    mid = (start + end) / 2
    length = d.length
    box("kit_stainless", tuple(mid), (length, 0.16, 0.42), rot=(0, flat, rise))
    box("belt", tuple(mid + Vector((0, 0.085, 0))), (length - 0.05, 0.01, 0.36), rot=(0, flat, rise))
    for side in (-1, 1):
        offset = Vector((-math.sin(flat) * 0, 0, 0))
        n = Vector((math.sin(flat), 0, math.cos(flat))) * side * 0.21
        box("kit_polished", tuple(mid + n + Vector((0, 0.16, 0))), (length, 0.16, 0.012), rot=(0, flat, rise))
    steps = 16
    for i in range(steps):
        t = (i + 0.5) / steps
        p = start + d * t + Vector((0, 0.13, 0))
        box("kit_stainless_dark", tuple(p), (0.025, 0.06, 0.34), rot=(0, flat, rise))
    for t in (0.18, 0.55):
        p = start + d * t
        pipe("kit_stainless_dark", (p.x, 0.0, p.z), (p.x, p.y - 0.09, p.z), 0.035, joints=False)
    box("kit_stainless", (start.x, 0.55, start.z), (0.8, 0.5, 0.7), bevel=0.01)
    frustum("kit_stainless", (start.x, 0.8, start.z), (0.5, 0.5), (0.95, 0.85), 0.4)
    for x in (-0.33, 0.33):
        for z in (-0.28, 0.28):
            leg((start.x + x, 0, start.z + z), 0.3)
    box("kit_motor", (end.x - 0.05, end.y - 0.05, end.z + 0.3), (0.22, 0.2, 0.25), rot=(0, flat, 0))
    # Vertical form-fill-seal machine under the deck.
    v = (c[0], c[1] + 0.25)
    box("kit_stainless", (v[0], 1.12, v[1] + 0.35), (1.35, 2.04, 0.9), bevel=0.015)
    box("kit_seam", (v[0], 1.12, v[1] - 0.102), (1.25, 1.94, 0.004))
    box("kit_stainless_dark", (v[0], 1.2, v[1] - 0.1), (1.1, 0.06, 0.06))
    # Forming shoulder and tube.
    cylinder("kit_polished", (v[0], 2.08, v[1] - 0.32), 0.2, 0.22, radius2=0.08, segments=24,
        rot=Matrix.Rotation(math.radians(180), 4, "X"))
    cylinder("kit_polished", (v[0], 1.55, v[1] - 0.32), 0.075, 1.05, segments=20)
    box("kit_stainless_dark", (v[0], 1.6, v[1] - 0.2), (0.08, 0.5, 0.12))
    box("kit_signal_red", (v[0], 1.6, v[1] - 0.25), (0.03, 0.42, 0.02))
    # Film reel on its spindle with dancer rollers and the web up to the shoulder.
    reel = empty("Pivot_FilmReel", (v[0], 0.62, v[1] + 1.05))
    cylinder("film", (v[0], 0.62, v[1] + 1.05), 0.3, 0.5, reel, axis="x", segments=32)
    cylinder("kit_chrome", (v[0], 0.62, v[1] + 1.05), 0.06, 0.56, reel, axis="x", segments=14)
    for side in (-1, 1):
        cylinder("kit_stainless_dark", (v[0] + side * 0.27, 0.62, v[1] + 1.05), 0.12, 0.02, reel, axis="x", segments=14)
    B.flush("reel")
    for side in (-1, 1):
        box("kit_stainless_dark", (v[0] + side * 0.33, 0.62, v[1] + 0.92), (0.03, 0.12, 0.3))
    rollers = [(0.95, v[1] + 1.12), (1.45, v[1] + 0.95), (1.85, v[1] + 0.82), (2.22, v[1] + 0.2)]
    for y, z in rollers:
        cylinder("kit_chrome", (v[0], y, z), 0.04, 0.58, axis="x", segments=12)
    web = [(0.9, v[1] + 1.3)] + rollers + [(2.12, v[1] - 0.25)]
    for (y0, z0), (y1, z1) in zip(web, web[1:]):
        dy, dz = y1 - y0, z1 - z0
        box("film", (v[0], (y0 + y1) / 2, (z0 + z1) / 2), (0.5, math.hypot(dy, dz), 0.004), rot=(math.atan2(-dz, dy) * -1, 0, 0))
    # Sealing jaws: closing towards the tube from front and back.
    for name, z in (("Pivot_JawFront", -0.12), ("Pivot_JawBack", 0.12)):
        jaw = empty(name, (v[0], 0.92, v[1] - 0.32 + z))
        box("kit_stainless_dark", (v[0], 0.92, v[1] - 0.32 + z * 1.4), (0.36, 0.11, 0.08), jaw, bevel=0.005)
        box("kit_signal_red", (v[0], 0.92, v[1] - 0.32 + z * 0.95), (0.34, 0.05, 0.015), jaw)
        box("kit_chrome", (v[0], 0.92, v[1] - 0.32 + z * 2.4), (0.06, 0.06, 0.16), jaw)
        B.flush(name)
    # Guarding: frame with side panels, front left open for the camera.
    g = (v[0], v[1] - 0.32)
    for x in (-0.5, 0.5):
        for z in (-0.32, 0.12):
            pipe("accent", (g[0] + x, 0.3, g[1] + z), (g[0] + x, 1.42, g[1] + z), 0.02, joints=False)
    for y in (0.3, 1.42):
        for x in (-0.5, 0.5):
            pipe("accent", (g[0] + x, y, g[1] - 0.32), (g[0] + x, y, g[1] + 0.12), 0.02, joints=False)
        pipe("accent", (g[0] - 0.5, y, g[1] + 0.12), (g[0] + 0.5, y, g[1] + 0.12), 0.02, joints=False)
    for x in (-0.5, 0.5):
        box("kit_glass", (g[0] + x, 0.86, g[1] - 0.1), (0.006, 1.08, 0.42))
    # Outfeed: takeaway belt to the check-weigher and the packing table.
    out_z = -0.6
    box("kit_stainless", (1.25, 0.72, out_z), (2.4, 0.1, 0.42))
    box("belt", (1.25, 0.775, out_z), (2.36, 0.01, 0.36))
    for x in (0.2, 1.2, 2.3):
        for z in (-0.17, 0.17):
            leg((x, 0, out_z + z), 0.68)
    for side in (-1, 1):
        box("kit_polished", (1.25, 0.84, out_z + side * 0.2), (2.4, 0.1, 0.01))
    box("kit_stainless", (v[0], 0.62, v[1] - 0.32), (0.32, 0.05, 0.32), rot=(0, 0, 0))
    box("kit_polished", (v[0], 0.7, v[1] - 0.5), (0.3, 0.02, 0.4), rot=(0.5, 0, 0))
    # Check-weigher head and reject bin.
    pipe("kit_polished", (2.0, 0.78, out_z + 0.3), (2.0, 1.5, out_z + 0.3), 0.025)
    box("kit_stainless_dark", (2.0, 1.55, out_z + 0.28), (0.36, 0.24, 0.08), bevel=0.006)
    box("kit_screen", (2.0, 1.55, out_z + 0.237), (0.3, 0.18, 0.006))
    box("kit_signal_red", (2.0, 0.3, out_z - 0.48), (0.4, 0.5, 0.36), bevel=0.01)
    box("kit_seam", (2.0, 0.56, out_z - 0.48), (0.36, 0.01, 0.32))
    # Electrical cabinet with nameplate and stack of cable trays.
    cab = (-2.05, 0, 1.25)
    box("kit_frame_dark", (cab[0], 0.06, cab[1] if False else cab[2]), (1.0, 0.12, 0.56))
    box("kit_panel_white", (cab[0], 1.12, cab[2]), (0.96, 2.0, 0.52), bevel=0.012)
    box("kit_seam", (cab[0], 1.12, cab[2] - 0.262), (0.006, 1.9, 0.004))
    quad(("tex_packer_plate", os.path.join(OUT, "packer_plate.png")), (cab[0], 1.5, cab[2] - 0.268), (0.72, 0.27))
    box("kit_screen", (cab[0], 1.08, cab[2] - 0.265), (0.34, 0.22, 0.01))
    cylinder("kit_safety", (cab[0] + 0.28, 1.08, cab[2] - 0.27), 0.06, 0.02, axis="z", segments=16)
    cylinder("kit_signal_red", (cab[0] + 0.28, 1.08, cab[2] - 0.29), 0.04, 0.04, axis="z", segments=16)
    box("kit_grating", (-0.8, 2.25, 1.35), (2.4, 0.04, 0.3))
    pipe("kit_frame_dark", (cab[0], 2.12, cab[2]), (cab[0], 2.25, 1.35), 0.04, joints=False)
    B.flush("packer")
    export("pouch_packer")


# ---------------------------------------------------------------- retail packs

def pack_mesh(name, width, height, depth, gusset):
    """Front and back panels that bulge to `depth`, joined at the side seams.
    UV: front on u 0-0.5, back mirrored on u 0.5-1, v = 0 at the top seal."""
    reset()
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    nx, ny = 12, 18
    seal = 0.07 * height
    end_seal = 0.0 if gusset else 0.07 * height

    def bulge(u, t):
        # u: -1..1 across, t: 0 at the bottom .. 1 at the top.
        across = max(0.0, 1.0 - u * u) ** 0.5
        if gusset:
            along = 1.0 - smooth((t - 0.15) / 0.78) if t > 0.15 else 1.0
            along = max(0.0, min(1.0, along)) ** 0.8 * 0.85 + (0.15 if t < 0.5 else 0.15 * (1 - (t - 0.5) / 0.43))
            if t > 0.93:
                along = 0.0
        else:
            along = math.sin(math.pi * min(1.0, max(0.0, (t - 0.07) / 0.86))) ** 0.7
        return depth / 2 * across * along

    def smooth(x):
        x = max(0.0, min(1.0, x))
        return x * x * (3 - 2 * x)

    grids = []
    for side in (1, -1):
        rows = []
        for j in range(ny + 1):
            t = j / ny
            row = []
            for i in range(nx + 1):
                u = -1 + 2 * i / nx
                x = u * width / 2
                # Pillow bags pinch slightly at the crimped ends.
                if not gusset:
                    x *= 1.0 - 0.06 * (1 - math.sin(math.pi * t))
                z = side * bulge(u, t)
                row.append(bm.verts.new(G(x, t * height, -z)))
            rows.append(row)
        grids.append(rows)
    for g, side in zip(grids, (1, -1)):
        for j in range(ny):
            for i in range(nx):
                quad_v = [g[j][i], g[j][i + 1], g[j + 1][i + 1], g[j + 1][i]]
                if side == -1:
                    quad_v.reverse()
                f = bm.faces.new(quad_v)
                for loop in f.loops:
                    vx = loop.vert.co.x
                    vy = loop.vert.co.z  # Blender z = Godot y
                    u0 = (vx / width + 0.5)
                    # The front faces -z, where the viewer's right is -x; the back faces +z.
                    if side == 1:
                        loop[uv].uv = ((1 - u0) * 0.5, vy / height)
                    else:
                        loop[uv].uv = (0.5 + u0 * 0.5, vy / height)
    if gusset:
        # Oval base joining the two panels' bottom rows.
        front, back = grids[0][0], grids[1][0]
        centre = bm.verts.new(G(0, 0.0, 0))
        ring = front + list(reversed(back[1:-1]))
        for a, b in zip(ring, ring[1:] + ring[:1]):
            f = bm.faces.new((centre, b, a))
            for loop in f.loops:
                loop[uv].uv = (0.25, 0.02)
    else:
        # Back fin seal along the centre of the back panel.
        fin = bmesh.new()
        bmesh.ops.create_cube(fin, size=1.0)
        bmesh.ops.transform(fin, matrix=Matrix.Translation(G(0, height / 2, depth / 2 * 0.98 + 0.004))
            @ Matrix.Diagonal((0.012, 0.006, height * 0.86, 1)), verts=fin.verts)
        _merge(bm, fin)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.0002)
    bm.normal_update()
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(material("print"))
    for poly in mesh.polygons:
        poly.use_smooth = True
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    export(name)


def nut_pieces():
    reset()
    shapes = {
        # name: (scale x, y, z in metres, taper)
        "hazelnut": ((0.019, 0.018, 0.019), 0.12),
        "almond": ((0.027, 0.013, 0.018), 0.35),
        "peanut": ((0.019, 0.014, 0.015), 0.05),
        "dragee": ((0.026, 0.012, 0.017), 0.18),
    }
    # All pieces sit at the origin; the game picks one by its object name.
    for name, (size, taper) in shapes.items():
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=10, v_segments=6, radius=0.5)
        for v in bm.verts:
            x, y, z = v.co  # Blender axes: x, y (depth), z (up)
            # Taper one end along x for the almond/teardrop shapes.
            k = 1.0 - taper * (x + 0.5)
            v.co = Vector((x * size[0], y * size[2] * k, z * size[1] * k))
        mesh = bpy.data.meshes.new(name)
        bm.to_mesh(mesh)
        bm.free()
        mesh.materials.append(material("piece"))
        for poly in mesh.polygons:
            poly.use_smooth = True
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
    export("nut_pieces")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    if PREVIEW:
        os.makedirs(PREVIEW, exist_ok=True)
    nut_roaster()
    pouch_packer()
    pack_mesh("pouch_stand", 0.14, 0.21, 0.07, True)
    pack_mesh("pouch_pillow", 0.16, 0.24, 0.06, False)
    nut_pieces()
