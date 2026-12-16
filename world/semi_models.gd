extends RefCounted
## Containers for semi-finished goods, so every intermediate looks like what it is wherever it
## is: on a cart, on a cell's outfeed table, in a worker's hands and in the SFG store.
##
##   kind      materials                          container (assets/semi, 600 x 400 mm)
##   sheets    BAKED-*                            stacked baked sheets (Stock.wafer, no container)
##   cream     CREAM-*                            20 L pail (Stock.cream_pail)
##   fingers   CUT-*                              blue perforated bakery crate, rows of wafer fingers
##   bars      COATED-*                           stainless sheet pan with parchment, coated bars
##   mass      MASS-*                             deep stainless tub, gum loaves
##   cores     CORE-*                             three stacked white conditioning trays, scored
##                                                pellet sheet or rows of fruit centres
##   centres   COND-*                             blue stacking tote, loose centres
##   coated    PELLET-*, FRUIT-*, PANNED-*,       white tote with a poly liner, shiny pieces
##             DRAGEE-*
##   kernels   ROAST-*                            perforated stainless bin, roasted kernels
##   cartons   FG-*                               the product's printed shipping cartons (packer
##                                                output on its way to the palletizer)
##
## A slot is a Node3D with a "Box" (container) and a "Load" (contents) MeshInstance3D; `dress`
## fills the load for a material code and its colour. Meshes are built once per variant and
## shared. Contents are vertex-coloured, so a product's pieces (candy colours, pastel dragees)
## need no extra materials. Visual only: nothing here reads or writes simulation state.

const Stock = preload("res://world/stock_models.gd")

const DIR := "res://assets/semi/"
const NUT_PIECES := "res://assets/nuts/nut_pieces.glb"
## Containers on carts, tables and in hands: [file, height of one unit, units stacked].
const CONTAINERS := {
	"fingers": ["crate", 0.12, 1], "bars": ["pan", 0.03, 1], "mass": ["tub", 0.26, 1],
	"cores": ["tray", 0.068, 3], "centres": ["tote", 0.27, 1], "coated": ["tote", 0.27, 1],
	"kernels": ["bin", 0.24, 1],
}
const BLUE := Color("#2f6fae")
const CRATE_BLUE := Color("#2c78c4")
const TOTE_WHITE := Color("#eeeeea")
const INNER := Vector2(0.37, 0.57)
## Shipping cartons on carts, two per slot along z, turned so the front faces the side.
const CARTON_SCALE := 0.75
## Neutral contents for the SFG store's instanced stacks, which cannot be tinted per product.
const STORE_TOPS := {
	"fingers": Color("#c99a5e"), "bars": Color("#6b4030"), "mass": Color("#e4ddc8"), "cores": Color("#e7e2d2"),
	"centres": Color("#e7e2d2"), "coated": Color("#f2efe6"), "kernels": Color("#b07a45"),
}

static var _parts_cache: Dictionary[String, Dictionary] = {}
static var _boxes: Dictionary[String, ArrayMesh] = {}
static var _loads: Dictionary[String, ArrayMesh] = {}
static var _materials: Dictionary[String, StandardMaterial3D] = {}


## Container kind of a material code, or "" for anything without one.
static func kind_of(code: String) -> String:
	for entry: Array in [["BAKED-", "sheets"], ["RAW-", "sheets"], ["CREAM-", "cream"], ["CUT-", "fingers"],
			["COATED-", "bars"], ["MASS-", "mass"], ["CORE-", "cores"], ["COND-", "centres"], ["PELLET-", "coated"],
			["FRUIT-", "coated"], ["PANNED-", "coated"], ["DRAGEE-", "coated"], ["ROAST-", "kernels"], ["FG-", "cartons"]]:
		if code.begins_with(entry[0]):
			return entry[1]
	return ""


## Height of one carried or stacked unit of a kind (pails 0.35 m).
static func unit_height(kind: String) -> float:
	if kind == "cream":
		return 0.35
	if kind == "cartons":
		return Stock.CARTON_SIZE.y * CARTON_SCALE
	return float(CONTAINERS[kind][1]) * int(CONTAINERS[kind][2]) if CONTAINERS.has(kind) else 0.1


## Piece shape for a material: pellet, berry, orange, apple, hazelnut, almond, peanut, dragee,
## finger, bar or loaf.
static func piece_of(code: String) -> String:
	var kind := kind_of(code)
	if kind == "fingers":
		return "finger"
	if kind == "bars":
		return "bar"
	if kind == "mass":
		return "loaf"
	var nuts := _nut_pieces(code, Color.WHITE)
	if not nuts.is_empty():
		return nuts[0]
	for fruit: Array in [["STRAW", "berry"], ["ORANGE", "orange"], ["APPLE", "apple"]]:
		if code.contains(fruit[0]):
			return fruit[1]
	return "pellet"


## Piece colours for a material: the product colour, or a nut product's candy or pastel set.
static func colours_of(code: String, colour: Color) -> Array:
	var nuts := _nut_pieces(code, colour)
	return [colour] if nuts.is_empty() else nuts[1]


static func _nut_pieces(code: String, colour: Color) -> Array:
	# Loaded at run time: nut_models preloads the industrial kit, which must not load this file.
	return load("res://world/nut_models.gd").pieces_for(code, colour)


## A container slot standing on `at`. Cream gives a pail (open at a mixer's outfeed).
static func slot(parent: Node3D, at: Vector3, kind: String, stock: Stock, open: bool = false) -> Node3D:
	if kind == "cream":
		return stock.cream_pail(parent, at, not open)
	if kind == "cartons":
		var stack := Node3D.new()
		stack.position = at
		parent.add_child(stack)
		var half := Stock.CARTON_SIZE * CARTON_SCALE * 0.5
		for z: float in [-half.x - 0.005, half.x + 0.005]:
			var box := MeshInstance3D.new()
			box.mesh = stock.carton_mesh()
			box.transform = Transform3D(Basis(Vector3.UP, PI * 0.5).scaled(Vector3.ONE * CARTON_SCALE), Vector3(0, half.y, z))
			stack.add_child(box)
		stack.set_meta("kind", kind)
		stack.set_meta("stock", stock)
		return stack
	var root := Node3D.new()
	root.position = at
	parent.add_child(root)
	var container := MeshInstance3D.new()
	container.name = "Box"
	container.mesh = container_mesh(kind)
	root.add_child(container)
	var contents := MeshInstance3D.new()
	contents.name = "Load"
	contents.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(contents)
	root.set_meta("kind", kind)
	return root


## Fills a slot with a material: the right pieces in the product's colours.
static func dress(slot_node: Node3D, code: String, colour: Color) -> void:
	var kind: String = slot_node.get_meta("kind", "cream")
	if kind == "cream":
		Stock.tint_pail(slot_node, colour)
		return
	if kind == "cartons":
		var board: Material = (slot_node.get_meta("stock") as Stock).printed_board(code, colour.to_html(false))
		for box in slot_node.get_children():
			(box as MeshInstance3D).material_override = board
		return
	var contents := slot_node.get_node("Load") as MeshInstance3D
	contents.mesh = load_mesh(kind, piece_of(code), colours_of(code, colour))


# --- Containers --------------------------------------------------------------------------

## The container of a kind (a stack of three trays for cores), one surface per material.
static func container_mesh(kind: String) -> ArrayMesh:
	if _boxes.has(kind):
		return _boxes[kind]
	var spec: Array = CONTAINERS[kind]
	var parts := _parts(DIR + spec[0] + ".glb")
	var result := ArrayMesh.new()
	for name: String in parts:
		if name == "liner" and kind != "coated":
			continue
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		for unit in int(spec[2]):
			tool.append_from(parts[name], 0, Transform3D(Basis.IDENTITY, Vector3(0, unit * float(spec[1]), 0)))
		tool.set_material(container_material(name, kind))
		tool.commit(result)
		result.surface_set_name(result.get_surface_count() - 1, name)
	_boxes[kind] = result
	return result


static func container_material(name: String, kind: String) -> StandardMaterial3D:
	var key := name + ("|" + kind if name == "plastic" else "")
	if _materials.has(key):
		return _materials[key]
	var surface := StandardMaterial3D.new()
	match name:
		"plastic":
			surface.albedo_color = {"fingers": CRATE_BLUE, "centres": BLUE}.get(kind, TOTE_WHITE)
			surface.roughness = 0.5
		"white":
			surface.albedo_color = Color("#f1f1ed")
			surface.roughness = 0.55
		"kit_stainless":
			surface.albedo_color = Color("#c3c8cb")
			surface.metallic = 0.7
			surface.roughness = 0.38
		"kit_polished":
			surface.albedo_color = Color("#dfe3e5")
			surface.metallic = 0.8
			surface.roughness = 0.22
		"parchment":
			surface.albedo_color = Color("#eee3c8")
			surface.roughness = 0.85
		"liner":
			surface.albedo_color = Color("#dde7ee")
			surface.roughness = 0.2
		_:
			# Perforations and hand holes.
			surface.albedo_color = Color("#1c2024")
			surface.roughness = 0.9
	_materials[key] = surface
	return surface


## A GLB as one single-surface mesh per material name, placed in model space. Read once.
static func _parts(path: String) -> Dictionary:
	if _parts_cache.has(path):
		return _parts_cache[path]
	var tools := {}
	for found: Array in _meshes(path):
		var mesh: Mesh = found[1]
		for index in mesh.get_surface_count():
			var source := mesh.surface_get_material(index)
			var name := source.resource_name if source != null else "white"
			if not tools.has(name):
				tools[name] = SurfaceTool.new()
				(tools[name] as SurfaceTool).begin(Mesh.PRIMITIVE_TRIANGLES)
			(tools[name] as SurfaceTool).append_from(mesh, index, found[2])
	var parts := {}
	for name: String in tools:
		parts[name] = (tools[name] as SurfaceTool).commit()
	_parts_cache[path] = parts
	return parts


## Every mesh in a GLB as [node name, mesh, transform in scene space].
static func _meshes(path: String) -> Array:
	var found: Array = []
	var scene := (load(path) as PackedScene).instantiate() as Node3D
	var pending: Array = [[scene, Transform3D.IDENTITY]]
	while not pending.is_empty():
		var entry: Array = pending.pop_back()
		var node: Node3D = entry[0]
		var placed: Transform3D = entry[1] * node.transform if node != scene else Transform3D.IDENTITY
		for child in node.get_children():
			if child is Node3D:
				pending.append([child, placed])
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			found.append([String(node.name), (node as MeshInstance3D).mesh, placed])
	scene.free()
	return found


# --- Contents ----------------------------------------------------------------------------

## Contents of a container: a fill level plus a top layer of pieces, vertex-coloured (fingers
## also carry the baked-wafer surface). Cached by kind, piece and colours.
static func load_mesh(kind: String, piece: String, colours: Array) -> ArrayMesh:
	var key := "%s|%s|%s" % [kind, piece, ",".join(colours.map(func(c: Color) -> String: return c.to_html(false)))]
	if _loads.has(key):
		return _loads[key]
	var pieces := _Batch.new()
	var wafer := _Batch.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var fill: Color = colours[0]
	if colours.size() > 1:
		fill = colours[0].lerp(colours[1], 0.5).darkened(0.1)
	match kind:
		"fingers":
			# Three layers of fingers: a solid block below, the top layer as single fingers with
			# their filling stripe showing.
			wafer.add(_box(), Transform3D(Basis.from_scale(Vector3(INNER.x, 0.06, INNER.y)), Vector3(0, 0.046, 0)), Color.WHITE)
			for column: float in [-0.093, 0.093]:
				for row in 15:
					var at := Vector3(column, 0.089, -0.266 + row * 0.038)
					wafer.add(_piece("finger"), Transform3D(Basis.IDENTITY, at), Color.WHITE)
					pieces.add(_piece("filling"), Transform3D(Basis.IDENTITY, at), colours[0])
		"bars":
			for column: float in [-0.097, 0.097]:
				for row in 11:
					pieces.add(_piece("bar"), Transform3D(Basis.IDENTITY, Vector3(column, 0.0245, -0.25 + row * 0.05)),
						colours[row % colours.size()])
		"mass":
			pieces.add(_box(), Transform3D(Basis.from_scale(Vector3(0.37, 0.09, 0.57)), Vector3(0, 0.057, 0)), fill.darkened(0.08))
			for index in 3:
				var turn := Basis(Vector3.UP, rng.randf_range(-0.12, 0.12))
				pieces.add(_piece("loaf"), Transform3D(turn, Vector3(rng.randf_range(-0.02, 0.02), 0.13, -0.19 + index * 0.19)), fill)
		"cores":
			var base := 0.068 * 2 + 0.011
			if piece == "pellet":
				# A scored sheet: the slab and its grid of score lines.
				pieces.add(_box(), Transform3D(Basis.from_scale(Vector3(0.37, 0.012, 0.57)), Vector3(0, base + 0.006, 0)), fill)
				var line := fill.darkened(0.25)
				for index in 11:
					pieces.add(_box(), Transform3D(Basis.from_scale(Vector3(0.003, 0.002, 0.57)),
						Vector3(-0.185 + index * 0.037, base + 0.0125, 0)), line)
				for index in 16:
					pieces.add(_box(), Transform3D(Basis.from_scale(Vector3(0.37, 0.002, 0.003)),
						Vector3(0, base + 0.0125, -0.285 + index * 0.038)), line)
			else:
				for column in 5:
					for row in 8:
						pieces.add(_piece(piece), Transform3D(Basis(Vector3.UP, rng.randf() * TAU),
							Vector3(-0.148 + column * 0.074, base + 0.017, -0.245 + row * 0.07)), fill)
		_:
			# Loose pieces heaped in a tote or bin: a fill level and a jumbled top layer.
			var level := 0.17 if kind != "kernels" else 0.15
			pieces.add(_box(), Transform3D(Basis.from_scale(Vector3(0.36, level - 0.02, 0.56)), Vector3(0, (level + 0.02) * 0.5, 0)),
				fill.darkened(0.12))
			var scale := 1.0 if piece in ["pellet", "berry", "orange", "apple"] else 1.7
			for index in 46:
				var turn := Basis.from_euler(Vector3(rng.randf_range(-0.6, 0.6), rng.randf() * TAU, rng.randf_range(-0.6, 0.6)))
				var at := Vector3(rng.randf_range(-0.16, 0.16), level + rng.randf_range(0.0, 0.012), rng.randf_range(-0.26, 0.26))
				pieces.add(_piece(piece), Transform3D(turn.scaled(Vector3.ONE * scale), at), colours[index % colours.size()])
	var result := ArrayMesh.new()
	if not wafer.empty():
		wafer.commit(result, Stock.wafer_triplanar(Stock.COOKED))
	pieces.commit(result, _contents_material(kind in ["bars", "coated"]))
	_loads[key] = result
	return result


static func _contents_material(glossy: bool) -> StandardMaterial3D:
	var key := "contents|%s" % glossy
	if not _materials.has(key):
		var surface := StandardMaterial3D.new()
		surface.vertex_color_use_as_albedo = true
		surface.roughness = 0.24 if glossy else 0.62
		_materials[key] = surface
	return _materials[key]


static func _piece(name: String) -> Array:
	var key := "piece|" + name
	if not _parts_cache.has(key):
		var arrays := []
		for path: String in [DIR + "pieces.glb", NUT_PIECES]:
			for found: Array in _meshes(path):
				if found[0] == name:
					var mesh: Mesh = found[1]
					arrays = mesh.surface_get_arrays(0)
		_parts_cache[key] = {"arrays": arrays}
	return _parts_cache[key].arrays


static func _box() -> Array:
	if not _parts_cache.has("piece|box"):
		var cube := BoxMesh.new()
		_parts_cache["piece|box"] = {"arrays": cube.get_mesh_arrays()}
	return _parts_cache["piece|box"].arrays


## Vertex-coloured triangles gathered from mesh arrays, committed as one surface.
class _Batch:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	func add(arrays: Array, place: Transform3D, colour: Color) -> void:
		if arrays.is_empty():
			return
		var source: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var source_normals = arrays[Mesh.ARRAY_NORMAL]
		var start := vertices.size()
		var turn := place.basis.inverse().transposed()
		for index in source.size():
			vertices.append(place * source[index])
			normals.append((turn * source_normals[index]).normalized() if source_normals != null else Vector3.UP)
			colors.append(colour)
		var source_indices = arrays[Mesh.ARRAY_INDEX]
		if source_indices == null or (source_indices as PackedInt32Array).is_empty():
			for index in source.size():
				indices.append(start + index)
		else:
			for index: int in source_indices:
				indices.append(start + index)

	func empty() -> bool:
		return vertices.is_empty()

	func commit(mesh: ArrayMesh, surface: Material) -> void:
		if vertices.is_empty():
			return
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, surface)


# --- SFG store ---------------------------------------------------------------------------

## [mesh, transform, material] parts of one stack of a kind for the SFG store's instanced
## holders, cheap enough for 100+ instances: the lower units as plain blocks, the top unit as an
## open shell (four walls and a floor) with its goods showing a little below the rim, in a
## neutral colour per kind (instances cannot be tinted per product). `turn` lays the 600 mm side
## along x.
static func store_stack(kind: String, at: Vector3, layers: int, turn: bool = false) -> Array:
	var parts: Array = []
	var height: float = CONTAINERS[kind][1]
	var size := Vector3(0.6, height * 0.94, 0.4) if turn else Vector3(0.4, height * 0.94, 0.6)
	var walls := container_material("plastic" if kind in ["fingers", "centres", "coated"] else
		("white" if kind == "cores" else "kit_stainless"), kind)
	var cube := BoxMesh.new()
	cube.size = Vector3.ONE
	for layer in layers - 1:
		parts.append([cube, Transform3D(Basis.from_scale(size), at + Vector3(0, height * (layer + 0.47), 0)), walls])
	if not _materials.has("top|" + kind):
		var top := StandardMaterial3D.new()
		top.albedo_color = STORE_TOPS[kind]
		top.roughness = 0.3 if kind in ["bars", "coated"] else 0.7
		_materials["top|" + kind] = top
	var base := at + Vector3(0, height * (layers - 1), 0)
	var wall := 0.014
	var shell: Array = [
		[Vector3(size.x, 0.01, size.z), Vector3(0, 0.005, 0)],
		[Vector3(wall, size.y, size.z), Vector3(-(size.x - wall) * 0.5, size.y * 0.5, 0)],
		[Vector3(wall, size.y, size.z), Vector3((size.x - wall) * 0.5, size.y * 0.5, 0)],
		[Vector3(size.x - 2.0 * wall, size.y, wall), Vector3(0, size.y * 0.5, -(size.z - wall) * 0.5)],
		[Vector3(size.x - 2.0 * wall, size.y, wall), Vector3(0, size.y * 0.5, (size.z - wall) * 0.5)]]
	for piece: Array in shell:
		parts.append([cube, Transform3D(Basis.from_scale(piece[0]), base + piece[1]), walls])
	var level: float = {"bars": 0.45, "cores": 0.45}.get(kind, 0.72)
	var goods := Vector3(size.x - 2.0 * wall, size.y * level, size.z - 2.0 * wall)
	parts.append([cube, Transform3D(Basis.from_scale(goods), base + Vector3(0, goods.y * 0.5 + 0.004, 0)), _materials["top|" + kind]])
	return parts
