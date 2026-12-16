extends RefCounted
## Primitive models for all material forms. Cart and pallet contents are preallocated.

const Primitives = preload("res://world/primitives.gd")
const Pallet = preload("res://simulation/pallet.gd")

const WOOD := Color("#97714f")
const CARTON := Color("#dba36a")
const PAPER := Color("#f2ebd6")
const SACK := Color("#d9c8a0")
const RAW := Color("#f4dfa9")
const COOKED := Color("#d6aa6e")
const CHOCOLATE := Color("#783c30")
## Baked wafer textures from tools/wafer/build_wafer.py: the sheet face (8 x 8 pockets per
## tile) and the stack edge (two sheets per tile). Tile sizes are in metres.
const WAFER_TOP_ALBEDO := preload("res://assets/wafer/top_albedo.png")
const WAFER_TOP_NORMAL := preload("res://assets/wafer/top_normal.png")
const WAFER_SIDE_ALBEDO := preload("res://assets/wafer/side_albedo.png")
const WAFER_SIDE_NORMAL := preload("res://assets/wafer/side_normal.png")
const WAFER_TOP_TILE := 0.24
const WAFER_SIDE_TILE := 0.06
const WAFER_PITCH := 0.03
const WAFER_RIDGE_WIDTH := 0.008
const WAFER_RIDGE_HEIGHT := 0.006

class PalletView:
	## Cartons are one MultiMesh: one draw call per pallet, the shown count is the
	## visible instance count and the product's printed board is the material.
	var root := Node3D.new()
	var cartons := MultiMeshInstance3D.new()
	var stock
	var shown := -1
	var product := "?"

	func refresh(pallet: Pallet, show_empty: bool = false) -> void:
		root.visible = show_empty or pallet != null
		var count := 0
		if pallet != null:
			var displayed := mini(pallet.target_boxes, cartons.multimesh.instance_count)
			count = ceili(float(pallet.boxes) * displayed / pallet.target_boxes)
		var key := "" if pallet == null else "%s|%s" % [pallet.sku, pallet.tint]
		if product != key:
			product = key
			cartons.material_override = stock.printed_board(pallet.sku if pallet != null else "",
				pallet.tint if pallet != null else "")
		if shown != count:
			shown = count
			cartons.multimesh.visible_instance_count = count
			cartons.visible = count > 0


var _draw: Primitives
var _wood: Dictionary[Color, StandardMaterial3D] = {}
var _board: Dictionary[Color, StandardMaterial3D] = {}
static var _wafer: Dictionary[Color, Array] = {}
static var _wafer_flat: Dictionary[Color, StandardMaterial3D] = {}
static var _wafer_meshes: Dictionary[Vector4, ArrayMesh] = {}
static var _pail_parts: Dictionary[String, Dictionary] = {}
static var _pail_meshes: Dictionary[String, ArrayMesh] = {}
static var _pail_tints: Dictionary[Color, Array] = {}
var _grain: ImageTexture
var _flutes: ImageTexture
var _sack_mesh: ArrayMesh
var _sack_surface: StandardMaterial3D
var _tape: StandardMaterial3D
var _printed: Dictionary[String, StandardMaterial3D] = {}
var _carton_mesh: ArrayMesh


func _init(draw: Primitives) -> void:
	_draw = draw
	_build_textures()
	_tape = StandardMaterial3D.new()
	_tape.albedo_color = Color("#c9a874")
	_tape.roughness = 0.35


## Kiln-dried pallet timber with grain, shared by shade.
func wood(color: Color) -> StandardMaterial3D:
	if not _wood.has(color):
		_wood[color] = _textured(color, _grain, 0.85, 2.0)
	return _wood[color]


## Corrugated board with faint flutes, shared by tint (product cartons are tinted).
func cardboard(color: Color) -> StandardMaterial3D:
	if not _board.has(color):
		_board[color] = _textured(color, _flutes, 0.9, 3.0)
	return _board[color]


## Board surface for instanced rack loads: each instance colour tints the flutes.
func instanced_board() -> StandardMaterial3D:
	var surface := _textured(Color.WHITE, _flutes, 0.9, 3.0)
	surface.vertex_color_use_as_albedo = true
	return surface


## The shared sack mesh and a tintable copy of its woven surface, for instanced stacks.
func instanced_sack() -> Array:
	if _sack_mesh == null:
		_build_sack()
	var surface: StandardMaterial3D = _sack_surface.duplicate()
	surface.vertex_color_use_as_albedo = true
	return [_sack_mesh, surface]


## Sheet-face and stack-edge materials for a bake shade (texture x colour).
static func wafer_surfaces(color: Color) -> Array:
	if not _wafer.has(color):
		_wafer[color] = [
			_baked(color, WAFER_TOP_ALBEDO, WAFER_TOP_NORMAL, 0.8),
			_baked(color, WAFER_SIDE_ALBEDO, WAFER_SIDE_NORMAL, 0.6),
		]
	return _wafer[color]


## Sheet face mapped in world space, for primitive boxes that have no wafer UVs
## (belt loads in processing_models). Sides show a sliver of the same face.
static func wafer_triplanar(color: Color) -> StandardMaterial3D:
	if not _wafer_flat.has(color):
		var surface := _baked(color, WAFER_TOP_ALBEDO, WAFER_TOP_NORMAL, 0.8)
		surface.uv1_triplanar = true
		surface.uv1_world_triplanar = false
		surface.uv1_triplanar_sharpness = 6.0
		surface.uv1_scale = Vector3.ONE / WAFER_TOP_TILE
		_wafer_flat[color] = surface
	return _wafer_flat[color]


static func _baked(color: Color, albedo: Texture2D, normal: Texture2D, depth: float) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = color
	surface.albedo_texture = albedo
	surface.normal_enabled = true
	surface.normal_texture = normal
	surface.normal_scale = depth
	surface.roughness = 0.82
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return surface


## A wafer stack, base at y = 0. The top sheet carries a real ridge grid (WAFER_PITCH,
## aligned with the texture's pockets) so the pockets have depth and the edges a
## crenellated outline; about 10 triangles per ridge. Surface 0 is the sheet faces and
## ridges, surface 1 the four layered edges. UVs are in metres over the tile sizes.
## `ridges` false gives a plain box (coated or gum stacks).
static func wafer_mesh(size: Vector3, ridges: bool = true) -> ArrayMesh:
	var key := Vector4(size.x, size.y, size.z, 1.0 if ridges else 0.0)
	if _wafer_meshes.has(key):
		return _wafer_meshes[key]
	var h := size * 0.5
	var body := size.y - (WAFER_RIDGE_HEIGHT if ridges else 0.0)
	var faces := SurfaceTool.new()
	faces.begin(Mesh.PRIMITIVE_TRIANGLES)
	var edges := SurfaceTool.new()
	edges.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Pocket floor (or plain top) and underside.
	_wafer_quad(faces, Vector3(0, body, 0), Vector3.UP, Vector3.RIGHT, Vector3.FORWARD, Vector2(h.x, h.z), false)
	_wafer_quad(faces, Vector3.ZERO, Vector3.DOWN, Vector3.RIGHT, Vector3.BACK, Vector2(h.x, h.z), false)
	# Layered edges up to the pocket floor; the stack's top sheet starts at y = body.
	var hb := body * 0.5
	for side in [[Vector3.BACK, Vector3.RIGHT, h.z, h.x], [Vector3.FORWARD, Vector3.LEFT, h.z, h.x],
			[Vector3.RIGHT, Vector3.FORWARD, h.x, h.z], [Vector3.LEFT, Vector3.BACK, h.x, h.z]]:
		var normal: Vector3 = side[0]
		_wafer_quad(edges, Vector3(0, hb, 0) + normal * float(side[2]), normal, side[1], Vector3.UP,
			Vector2(side[3], hb), true, body)
	if ridges:
		var w := WAFER_RIDGE_WIDTH * 0.5
		for axis in 2:
			# Ridges across x (axis 0, running along z) and across z (axis 1, along x).
			var span := h.x if axis == 0 else h.z
			var run := h.z if axis == 0 else h.x
			var lines: Array[float] = [-(span - w), span - w]
			var count := floori((span - w) / WAFER_PITCH)
			for k in range(-count, count + 1):
				if absf(k * WAFER_PITCH) < span - w - WAFER_PITCH * 0.5:
					lines.append(k * WAFER_PITCH)
			for at in lines:
				var centre := Vector3(at, 0, 0) if axis == 0 else Vector3(0, 0, at)
				var across := Vector3.RIGHT if axis == 0 else Vector3.BACK
				var along := Vector3.BACK if axis == 0 else Vector3.RIGHT
				var top := Vector3(0, size.y, 0) + centre
				var mid := Vector3(0, body + WAFER_RIDGE_HEIGHT * 0.5, 0) + centre
				var rh := WAFER_RIDGE_HEIGHT * 0.5
				_wafer_quad(faces, top, Vector3.UP, across, along, Vector2(w, run), false)
				for sign: float in [-1.0, 1.0]:
					var n := across * sign
					_wafer_quad(faces, mid + n * w, n, n.cross(Vector3.UP) * -1.0, Vector3.UP, Vector2(run, rh), false)
					var e := along * sign
					_wafer_quad(faces, mid + e * run, e, e.cross(Vector3.UP) * -1.0, Vector3.UP, Vector2(w, rh), false)
	var mesh := ArrayMesh.new()
	faces.generate_tangents()
	faces.commit(mesh)
	edges.generate_tangents()
	edges.commit(mesh)
	_wafer_meshes[key] = mesh
	return mesh


## One quad, wound to face `normal` (right x up = normal). Sheet faces are mapped by
## position over WAFER_TOP_TILE; layered edges run their sheets down from `top`.
static func _wafer_quad(tool: SurfaceTool, center: Vector3, normal: Vector3, right: Vector3, up: Vector3,
		half: Vector2, layered: bool, top: float = 0.0) -> void:
	var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var points: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	for corner: Vector2 in corners:
		var p := center + right * corner.x * half.x + up * corner.y * half.y
		points.append(p)
		if layered:
			uvs.append(Vector2(corner.x * half.x, top - p.y) / WAFER_SIDE_TILE)
		elif absf(normal.y) > 0.5:
			uvs.append(Vector2(p.x, p.z) / WAFER_TOP_TILE)
		elif absf(normal.x) > 0.5:
			uvs.append(Vector2(p.z, -p.y) / WAFER_TOP_TILE)
		else:
			uvs.append(Vector2(p.x, -p.y) / WAFER_TOP_TILE)
	# Keep the winding outward whatever axes the caller passed.
	var order := [0, 2, 1, 0, 3, 2] if right.cross(up).dot(normal) > 0.0 else [0, 1, 2, 0, 2, 3]
	for i in order:
		tool.set_normal(normal)
		tool.set_uv(uvs[i])
		tool.add_vertex(points[i])


func _textured(color: Color, texture: Texture2D, roughness: float, scale: float) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = color
	surface.albedo_texture = texture
	surface.roughness = roughness
	surface.uv1_triplanar = true
	surface.uv1_triplanar_sharpness = 4.0
	surface.uv1_scale = Vector3.ONE * scale
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return surface


func _build_textures() -> void:
	# Small generated tiles; values near 1 so the material colour stays in charge.
	var noise := FastNoiseLite.new()
	noise.seed = 71
	noise.frequency = 0.09
	var streaks := noise.get_seamless_image(64, 8)
	var grain := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var value := streaks.get_pixel(x, y % 8).r
			var ring := 0.5 + 0.5 * sin(y * 0.55 + value * 6.0)
			var shade := lerpf(0.78, 1.0, ring * 0.6 + value * 0.4)
			grain.set_pixel(x, y, Color(shade, shade, shade))
	_grain = _tile(grain)
	var flutes := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		var shade := 0.93 + 0.07 * sin(y * TAU / 4.0)
		for x in 32:
			flutes.set_pixel(x, y, Color(shade, shade * 0.99, shade * 0.97))
	_flutes = _tile(flutes)


func _tile(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


func sack(parent: Node3D, at: Vector3, scale_factor: float = 1.0) -> Node3D:
	# 25 kg woven sack lying flat. One shared mesh and material, so stacks merge cheaply.
	var bag := Node3D.new()
	bag.position = at
	bag.scale = Vector3.ONE * scale_factor
	parent.add_child(bag)
	if _sack_mesh == null:
		_build_sack()
	var body := MeshInstance3D.new()
	body.mesh = _sack_mesh
	body.material_override = _sack_surface
	bag.add_child(body)
	return bag


## Filled sack: a slumped pillow whose thickness falls to the stitched seams at both
## ends, with pinched corners, a slightly flatter underside and a short seam flange.
func _build_sack() -> void:
	const LENGTH := 1.0
	const WIDTH := 0.6
	const THICK := 0.34
	const FLANGE := 0.025
	const COLUMNS := 14
	const ROWS := 9
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(0)
	for face: float in [1.0, -1.0]:
		var grid: Array[Vector3] = []
		var uvs: Array[Vector2] = []
		for row in ROWS + 1:
			var v := lerpf(-1.0, 1.0, float(row) / ROWS)
			for column in COLUMNS + 1:
				var u := lerpf(-1.0, 1.0, float(column) / COLUMNS)
				# Fuller in the middle, pinched to the seam at the ends, rounded at the sides.
				var fill := pow(maxf(0.0, 1.0 - pow(absf(u), 4.0)), 0.55) \
					* pow(maxf(0.0, 1.0 - pow(absf(v), 2.6)), 0.5)
				var slump := 1.0 - 0.1 * (1.0 - u * u) * (1.0 - v * v)
				var height := THICK * 0.5 * fill * slump * (1.0 if face > 0.0 else 0.82)
				var x := u * LENGTH * 0.5 * (1.0 - 0.07 * v * v)
				var z := v * WIDTH * 0.5 * (1.0 - 0.1 * pow(absf(u), 6.0))
				grid.append(Vector3(x, height * face, z))
				uvs.append(Vector2((u + 1.0) * 0.5, (v + 1.0) * 0.25 + (0.0 if face > 0.0 else 0.5)))
		for row in ROWS:
			for column in COLUMNS:
				var a := row * (COLUMNS + 1) + column
				var quad := [a, a + 1, a + COLUMNS + 2, a + COLUMNS + 1]
				var order := [0, 1, 2, 0, 2, 3] if face > 0.0 else [0, 2, 1, 0, 3, 2]
				for index in order:
					tool.set_uv(uvs[quad[index]])
					tool.add_vertex(grid[quad[index]])
	# Stitched seam flanges at both ends, visible from above and below.
	tool.set_smooth_group(1)
	for end: float in [-1.0, 1.0]:
		for face: float in [1.0, -1.0]:
			var inner := end * LENGTH * 0.5
			var outer := end * (LENGTH * 0.5 + FLANGE)
			var y := 0.004 * face
			var corners := [Vector3(inner, y, -WIDTH * 0.36), Vector3(outer, y, -WIDTH * 0.34),
				Vector3(outer, y, WIDTH * 0.34), Vector3(inner, y, WIDTH * 0.36)]
			var order := [0, 1, 2, 0, 2, 3] if (end * face) > 0.0 else [0, 2, 1, 0, 3, 2]
			for index in order:
				tool.set_uv(Vector2(0.985, 0.985))
				tool.add_vertex(corners[index])
	tool.generate_normals()
	_sack_mesh = tool.commit()
	_sack_mesh.set_meta("mergeable", true)
	_sack_surface = StandardMaterial3D.new()
	_sack_surface.albedo_texture = _sack_texture()
	_sack_surface.roughness = 0.92
	_sack_surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC


func _sack_texture() -> ImageTexture:
	# Top half of the image is the printed face, bottom half the plain back.
	const W := 256
	const H := 256
	var image := Image.create_empty(W, H, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.frequency = 0.035
	var base := Color("#d6c8a6")
	for y in H:
		for x in W:
			# Fine woven tape: alternating warp and weft every 2 px, plus faint soiling.
			var weave := 0.035 if ((x >> 1) + (y >> 1)) % 2 == 0 else -0.035
			var soil := (noise.get_noise_2d(x, y) + 1.0) * 0.5
			var shade := 1.0 + weave - soil * 0.08
			var edge := minf(minf(x, W - 1 - x) / 10.0, 1.0)
			shade -= (1.0 - edge) * 0.12
			image.set_pixel(x, y, Color(base.r * shade, base.g * shade, base.b * shade))
	# Printed panel on the face: coloured bands, a product block and text lines.
	var ink := Color("#a23a2c")
	var navy := Color("#22406b")
	image.fill_rect(Rect2i(70, 20, 116, 6), ink)
	image.fill_rect(Rect2i(70, 102, 116, 6), ink)
	image.fill_rect(Rect2i(88, 36, 80, 22), navy)
	for line in 3:
		image.fill_rect(Rect2i(92 + line * 4, 66 + line * 9, 72 - line * 8, 4), navy.lightened(0.15))
	image.fill_rect(Rect2i(150, 88, 22, 8), Color("#1d1d1d"))
	# Stitch lines near both ends.
	for y in range(0, H, 6):
		for x in [6, W - 7]:
			image.fill_rect(Rect2i(x, y, 2, 3), Color("#9a8a66"))
	# Swatch used by the seam flanges: folded, stitched edge.
	image.fill_rect(Rect2i(W - 8, H - 8, 8, 8), Color("#a99a76"))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## A stack of baked wafer sheets. Child 0 is the mesh, so callers can tint a coated
## stack with `material_override` and clear it to show the bare bake again.
## `plain` stacks have no bake texture: enrobed chocolate hides the pockets, and gum
## sheets borrow this shape.
func wafer(parent: Node3D, at: Vector3, color: Color, size: Vector3, plain: bool = false) -> Node3D:
	var stack := Node3D.new()
	stack.position = at
	parent.add_child(stack)
	var sheets := MeshInstance3D.new()
	sheets.mesh = wafer_mesh(size, not plain)
	stack.add_child(sheets)
	if plain:
		sheets.material_override = _draw.material(color)
	else:
		var surfaces := wafer_surfaces(color)
		sheets.set_surface_override_material(0, surfaces[0])
		sheets.set_surface_override_material(1, surfaces[1])
	return stack


## A 20 L cream pail standing on `at` (base centre), handle grip toward +Z. Lidded on carts and in
## the store; open at the mixer's outfeed so the filling shows. `tint_pail` colours the label and
## filling by flavour. One mesh per pail, a surface per material.
func cream_pail(parent: Node3D, at: Vector3, lidded: bool = true) -> Node3D:
	var pail := Node3D.new()
	pail.position = at
	parent.add_child(pail)
	var body := MeshInstance3D.new()
	body.mesh = pail_mesh("lidded" if lidded else "open")
	pail.add_child(body)
	return pail


## Label and filling of a `cream_pail` in the flavour's colour (the material's `coating_color`).
static func tint_pail(pail: Node3D, flavour: Color) -> void:
	var body := pail.get_child(0) as MeshInstance3D
	if not _pail_tints.has(flavour):
		var label := StandardMaterial3D.new()
		label.albedo_color = flavour.lightened(0.12)
		label.roughness = 0.7
		var cream := StandardMaterial3D.new()
		cream.albedo_color = flavour
		cream.roughness = 0.32
		_pail_tints[flavour] = [label, cream]
	for index in body.mesh.get_surface_count():
		match body.mesh.surface_get_name(index):
			"label": body.set_surface_override_material(index, _pail_tints[flavour][0])
			"cream": body.set_surface_override_material(index, _pail_tints[flavour][1])


## Cream pail mesh: "lidded", "open" (no lid, filling shows) or "low" (about 140 triangles, no
## handle; for the SFG store's instanced pallets). Surfaces are named after their materials.
static func pail_mesh(variant: String) -> ArrayMesh:
	if _pail_meshes.has(variant):
		return _pail_meshes[variant]
	var surfaces := pail_surfaces(variant == "low")
	var result := ArrayMesh.new()
	for name: String in surfaces:
		if name == ("cream" if variant != "open" else "lid"):
			continue
		var part: ArrayMesh = surfaces[name]
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, part.surface_get_arrays(0))
		result.surface_set_material(result.get_surface_count() - 1, part.surface_get_material(0))
		result.surface_set_name(result.get_surface_count() - 1, name)
	_pail_meshes[variant] = result
	return result


## The pail GLB (tools/blender/build_cream_pail.py) as one single-surface mesh per material name,
## placed in pail space, each with the game's material for it. Read once.
static func pail_surfaces(low: bool = false) -> Dictionary:
	var path := "res://assets/cream/cream_pail_low.glb" if low else "res://assets/cream/cream_pail.glb"
	if _pail_parts.has(path):
		return _pail_parts[path]
	var tools := {}
	var scene := (load(path) as PackedScene).instantiate() as Node3D
	var pending: Array = [[scene, Transform3D.IDENTITY]]
	while not pending.is_empty():
		var entry: Array = pending.pop_back()
		var node: Node3D = entry[0]
		var placed: Transform3D = entry[1] * node.transform if node != scene else Transform3D.IDENTITY
		for child in node.get_children():
			if child is Node3D:
				pending.append([child, placed])
		var piece := node as MeshInstance3D
		if piece == null or piece.mesh == null:
			continue
		for index in piece.mesh.get_surface_count():
			var source := piece.mesh.surface_get_material(index)
			var name := source.resource_name if source != null else "pail"
			if not tools.has(name):
				tools[name] = SurfaceTool.new()
				(tools[name] as SurfaceTool).begin(Mesh.PRIMITIVE_TRIANGLES)
			(tools[name] as SurfaceTool).append_from(piece.mesh, index, placed)
	scene.free()
	var parts := {}
	for name: String in tools:
		var tool: SurfaceTool = tools[name]
		tool.set_material(_pail_material(name))
		var mesh := tool.commit()
		mesh.set_meta("mergeable", true)
		parts[name] = mesh
	_pail_parts[path] = parts
	return parts


static func _pail_material(name: String) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	match name:
		"lid", "grip":
			surface.albedo_color = Color("#2f6fae")
			surface.roughness = 0.45
		"steel":
			surface.albedo_color = Color("#b9bec2")
			surface.metallic = 0.8
			surface.roughness = 0.35
		"label":
			surface.albedo_color = Color("#e3d3ad")
			surface.roughness = 0.7
		"cream":
			surface.albedo_color = Color("#e9d6a1")
			surface.roughness = 0.32
		_:
			# Natural HDPE: off-white, a soft sheen.
			surface.albedo_color = Color("#efede6")
			surface.roughness = 0.5
	return surface


func carton(parent: Node3D, at: Vector3, size: Vector3) -> MeshInstance3D:
	# Regular slotted carton: tape over the centre seam and a shipping label.
	var box := _draw.box(parent, at, size, CARTON)
	box.material_override = cardboard(CARTON)
	var tape := _draw.box(box, Vector3(0, size.y * 0.5 + 0.003, 0), Vector3(0.06, 0.006, size.z + 0.004), CARTON)
	tape.material_override = _tape
	_draw.box(box, Vector3(0, size.y * 0.5 + 0.002, 0), Vector3(size.x - 0.01, 0.002, 0.004), CARTON.darkened(0.3))
	_draw.box(box, Vector3(size.x * 0.19, 0, size.z * 0.5 + 0.004),
		Vector3(size.x * 0.32, size.y * 0.4, 0.006), PAPER)
	_draw.box(box, Vector3(size.x * 0.19, -size.y * 0.07, size.z * 0.5 + 0.008),
		Vector3(size.x * 0.22, size.y * 0.08, 0.002), Color("#2a2a2a"))
	return box


## Block pallet: bottom boards, nine blocks, stringer boards and a slatted top deck.
func pallet_deck(parent: Node3D, at: Vector3, size: Vector2, height: float = 0.144) -> void:
	var board := height * 0.15
	var block := height - board * 3.0
	var light := wood(WOOD)
	var dark := wood(WOOD.darkened(0.2))
	for z: float in [-0.5, 0.0, 0.5]:
		var row := Vector3(at.x, at.y + board * 0.5, at.z + z * (size.y - 0.1))
		_draw.box(parent, row, Vector3(size.x, board, 0.1), WOOD).material_override = light
		for x: float in [-0.5, 0.0, 0.5]:
			var post := _draw.box(parent, row + Vector3(x * (size.x - 0.14), board * 0.5 + block * 0.5, 0),
				Vector3(0.14, block, 0.1), WOOD)
			post.material_override = dark
		_draw.box(parent, row + Vector3(0, board + block, 0), Vector3(size.x, board, 0.1), WOOD).material_override = light
	var slats := 7
	for index in slats:
		var x := at.x - size.x * 0.5 + 0.055 + index * (size.x - 0.11) / (slats - 1)
		_draw.box(parent, Vector3(x, at.y + height - board * 0.5, at.z), Vector3(0.11, board, size.y), WOOD).material_override = light


const CARTON_SIZE := Vector3(0.74, 0.34, 0.55)
const CARTON_ART := "res://assets/cartons/%s.png"
## Atlas regions in assets/cartons/*.png (1024 x 768), kept in step with
## tools/cartons/build_cartons.py: long sides, short ends, top flaps, underside.
const ART_FRONT := Rect2(0.0 / 1024, 0.0 / 768, 1024.0 / 1024, 472.0 / 768)
const ART_END := Rect2(0.0 / 1024, 476.0 / 768, 472.0 / 1024, 292.0 / 768)
const ART_TOP := Rect2(480.0 / 1024, 476.0 / 768, 392.0 / 1024, 292.0 / 768)
const ART_BASE := Rect2(884.0 / 1024, 480.0 / 768, 136.0 / 1024, 284.0 / 768)


func pallet(parent: Node3D, at: Vector3) -> PalletView:
	var view := PalletView.new()
	view.stock = self
	view.root.position = at
	parent.add_child(view.root)
	pallet_deck(view.root, Vector3.ZERO, Vector2(1.69, 1.36), 0.23)
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.mesh = carton_mesh()
	multi.instance_count = 12
	var index := 0
	for level in 3:
		for z in 2:
			for x in 2:
				multi.set_instance_transform(index, Transform3D(Basis.IDENTITY,
					Vector3(-0.385 + x * 0.77, 0.40 + level * 0.36, -0.30 + z * 0.60)))
				index += 1
	view.cartons.multimesh = multi
	view.cartons.name = "Cartons"
	view.root.add_child(view.cartons)
	_draw.batch_static(view.root)
	view.refresh(null)
	return view


## Shipping carton with its print mapped from the product atlas: both long sides show
## the brand panel, both ends the flavour panel, the top the taped flaps.
func carton_mesh() -> ArrayMesh:
	if _carton_mesh != null:
		return _carton_mesh
	var h := CARTON_SIZE * 0.5
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Each face: centre normal, right and up axes (as seen from outside), half extents, atlas rect.
	var faces := [
		[Vector3.BACK, Vector3.RIGHT, Vector3.UP, Vector2(h.x, h.y), ART_FRONT],
		[Vector3.FORWARD, Vector3.LEFT, Vector3.UP, Vector2(h.x, h.y), ART_FRONT],
		[Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, Vector2(h.z, h.y), ART_END],
		[Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector2(h.z, h.y), ART_END],
		[Vector3.UP, Vector3.RIGHT, Vector3.FORWARD, Vector2(h.x, h.z), ART_TOP],
		[Vector3.DOWN, Vector3.RIGHT, Vector3.BACK, Vector2(h.x, h.z), ART_BASE],
	]
	for face in faces:
		var normal: Vector3 = face[0]
		var right: Vector3 = face[1]
		var up: Vector3 = face[2]
		var half: Vector2 = face[3]
		var art: Rect2 = face[4]
		var center := normal * h
		var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
		var points: Array[Vector3] = []
		var uvs: Array[Vector2] = []
		for corner: Vector2 in corners:
			points.append(center + right * corner.x * half.x + up * corner.y * half.y)
			uvs.append(art.position + art.size * Vector2((corner.x + 1.0) * 0.5, (1.0 - corner.y) * 0.5))
		for i in [0, 2, 1, 0, 3, 2]:
			tool.set_normal(normal)
			tool.set_uv(uvs[i])
			tool.add_vertex(points[i])
	tool.generate_tangents()
	_carton_mesh = tool.commit()
	return _carton_mesh


## Printed board for a product's cartons, shared by every pallet of it. Products without
## artwork (and sandbox pallets) get plain kraft board with a label, tinted by package colour.
func printed_board(sku: String, tint: String) -> StandardMaterial3D:
	var key := "%s|%s" % [sku, tint]
	if _printed.has(key):
		return _printed[key]
	var path := CARTON_ART % sku
	var art := not sku.is_empty() and ResourceLoader.exists(path)
	var surface := StandardMaterial3D.new()
	surface.albedo_texture = load(path if art else CARTON_ART % "generic")
	if not art and not tint.is_empty():
		surface.albedo_color = Color(tint).lightened(0.35)
	surface.roughness = 0.88
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_printed[key] = surface
	return surface
