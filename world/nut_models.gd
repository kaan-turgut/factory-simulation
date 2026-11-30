extends RefCounted
## Panned-nut equipment and packs, modelled in Blender by tools/blender/build_nut_line.py:
## the drum roaster with its cooling sieve, the multihead-weigher pouch packer, the retail
## pouches and the panned pieces. Loads the GLBs, swaps their "kit_" materials for the shared
## industrial kit, merges static parts per material and drives the "Pivot_" nodes from
## simulation state. Visual only.

const Industrial = preload("res://world/industrial_models.gd")
const Equipment = preload("res://world/equipment_view.gd")

const ROASTER := "res://assets/nuts/nut_roaster.glb"
const PACKER := "res://assets/nuts/pouch_packer.glb"
const POUCH := "res://assets/nuts/pouch_stand.glb"
const PILLOW := "res://assets/nuts/pouch_pillow.glb"
const PIECES := "res://assets/nuts/nut_pieces.glb"
const PRINT := "res://assets/nuts/pouch_%s.png"
## Panned pieces are drawn larger than life so they read from the game camera, and only
## from close by: further out the tinted heap stands in for them.
const PIECE_SCALE := 2.2
const PIECE_RANGE := 50.0
## Colours of the candy shells and pastel dragees, by product family code.
const CANDY := [Color("#e23a34"), Color("#f58c28"), Color("#face3c"), Color("#46aa50"), Color("#3278cd"), Color("#9650aa")]
const PASTEL := [Color("#f6cedc"), Color("#ccecd6"), Color("#dcd0f0"), Color("#fcf0be"), Color("#fafaf6"), Color("#c8e2f6")]

## Parsed GLBs: path -> {"parts": [[pivot, mesh, material], ...], "pivots": {name: Transform3D}}.
static var _cache := {}
static var _prints := {}


## Roasted kernels cool on the sieve while the stirring arms turn; the sight glass glows while
## a batch roasts.
class RoasterModel:
	var arms: Node3D
	var bed: MultiMeshInstance3D
	var flame: MeshInstance3D
	var _piece := ""

	func animate(roasting: bool, cooling: bool, delta: float) -> void:
		flame.visible = roasting
		bed.visible = cooling
		if roasting or cooling:
			arms.rotate_y(-delta * 1.6)

	func show_kernels(piece: String, colour: Color, mesh: Mesh) -> void:
		if _piece != piece:
			_piece = piece
			bed.multimesh.mesh = mesh
		if bed.multimesh.get_instance_color(0) != colour:
			for index in bed.multimesh.instance_count:
				var shade := 1.0 + (float(index * 37 % 11) - 5.0) * 0.025
				bed.multimesh.set_instance_color(index, Color(colour.r * shade, colour.g * shade, colour.b * shade))


## Weigher cone and film reel turn, the jaws seal, pouches ride the outfeed belt.
class PackerModel:
	var cone: Node3D
	var reel: Node3D
	var jaws: Array[Node3D] = []
	var jaw_rest: Array[float] = []
	var belts: Array[StandardMaterial3D] = []
	var film: StandardMaterial3D
	var bag: MeshInstance3D
	var travelling: Array[MeshInstance3D] = []
	var samples: Array[MeshInstance3D] = []
	var phase := 0.0
	var product := ""

	func animate(running: bool, delta: float) -> void:
		bag.visible = running
		for pouch in travelling:
			pouch.visible = running
		if not running or delta <= 0.0:
			return
		phase += delta
		cone.rotate_y(delta * 0.9)
		reel.rotate_x(-delta * 1.4)
		for belt in belts:
			belt.uv1_offset.x = -fposmod(phase * 0.8, 1.0)
		# One pouch a second: the jaws close, seal and open while the bag below fills.
		var cycle := fposmod(phase, 1.0)
		var close := smoothstep(0.0, 0.25, cycle) * (1.0 - smoothstep(0.55, 0.8, cycle))
		for index in jaws.size():
			jaws[index].position.z = jaw_rest[index] + (0.07 if index == 0 else -0.07) * close
		bag.scale.y = lerpf(0.35, 1.0, cycle)
		for index in travelling.size():
			var along := fposmod(phase * 0.42 + index / float(travelling.size()), 1.0)
			travelling[index].position.x = lerpf(0.55, 2.35, along)


var _kit: Industrial


func _init(kit: Industrial) -> void:
	_kit = kit


# --- Roaster ------------------------------------------------------------------------

func build_roaster(station: Equipment, accent: Color) -> RoasterModel:
	var model := RoasterModel.new()
	var root := _kit.model_root(station, "NutRoasterModel")
	var pivots := _instantiate(ROASTER, root, accent)
	model.arms = pivots["Pivot_CoolerArms"]
	# Kernels on the sieve: one multimesh scattered over the perforated tray.
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.mesh = piece_mesh("hazelnut")
	multi.instance_count = 180
	var rng := RandomNumberGenerator.new()
	rng.seed = 2611
	var centre := Vector3(-1.45, 0.885, -1.55)
	for index in multi.instance_count:
		var radius := sqrt(rng.randf()) * 0.86
		var angle := rng.randf() * TAU
		var basis := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3.RIGHT, rng.randf_range(-0.4, 0.4))
		var at := centre + Vector3(cos(angle) * radius, 0.012 + rng.randf() * 0.03 * (1.0 - radius), sin(angle) * radius)
		multi.set_instance_transform(index, Transform3D(basis.scaled(Vector3.ONE * PIECE_SCALE), at))
		multi.set_instance_color(index, Color("#a8703f"))
	model.bed = MultiMeshInstance3D.new()
	model.bed.multimesh = multi
	model.bed.material_override = _pieces_material()
	model.bed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	model.bed.visibility_range_end = PIECE_RANGE
	model.bed.visible = false
	root.add_child(model.bed)
	# Burner glow behind the drum's sight glass.
	model.flame = _kit.cylinder(root, Vector3(-1.4, 1.8, -0.368), 0.24, 0.006, _kit.glow, Industrial.Z, 28)
	model.flame.visible = false
	_kit.stack_light(station, root, Vector3(2.95, 2.12, 1.55))
	var dynamic: Array[MeshInstance3D] = [station.beacon, model.flame]
	_kit.finish(root, dynamic)
	_kit.finish(model.arms)
	return model


# --- Pouch packer ---------------------------------------------------------------------

func build_packer(station: Equipment, accent: Color) -> PackerModel:
	var model := PackerModel.new()
	var root := _kit.model_root(station, "PouchPackerModel")
	model.film = _kit.make_surface(Color("#1f5a45"), 0.3, 0.15)
	_kit.mark_flat(model.film)
	var belt := _kit.scrolling_belt(Color("#dfe7ea"), Vector2(4.0, 1.0))
	model.belts.append(belt)
	var pivots := _instantiate(PACKER, root, accent, {"film": model.film, "belt": belt})
	model.cone = pivots["Pivot_WeigherCone"]
	model.reel = pivots["Pivot_FilmReel"]
	for key in ["Pivot_JawFront", "Pivot_JawBack"]:
		model.jaws.append(pivots[key])
		model.jaw_rest.append(pivots[key].position.z)
	# The bag being formed under the jaws, and finished pouches lying on the outfeed belt.
	var pouch := pack_mesh("stand_pouch")
	model.bag = _pack(root, pouch, Transform3D(Basis.IDENTITY, Vector3(0.55, 0.64, 0.33)))
	# Face up, top towards +x, along the belt.
	var lying := Basis(Vector3.RIGHT, PI * 0.5).rotated(Vector3.UP, PI * 0.5)
	for index in 4:
		model.travelling.append(_pack(root, pouch, Transform3D(lying, Vector3(0.6 + index * 0.45, 0.815, -0.6))))
	# Retained samples on a small stainless shelf past the check-weigher, facing the aisle.
	_kit.box(root, Vector3(2.68, 0.77, -0.98), Vector3(0.56, 0.03, 0.3), _kit.stainless)
	for x: float in [2.44, 2.92]:
		_kit.leg(root, Vector3(x, 0, -0.98), 0.75)
	for index in 3:
		model.samples.append(_pack(root, pouch, Transform3D(Basis(Vector3.UP, (index - 1) * 0.2),
			Vector3(2.5 + index * 0.18, 0.785, -0.98))))
	_kit.stack_light(station, root, Vector3(-2.35, 2.12, 1.15))
	var dynamic: Array[MeshInstance3D] = [station.beacon, model.bag]
	dynamic.append_array(model.travelling)
	dynamic.append_array(model.samples)
	_kit.finish(root, dynamic)
	for key in pivots:
		_kit.finish(pivots[key])
	return model


## Point the packer's film, bag and pouches at an order's product.
func show_product(model: PackerModel, code: String, format: String, package: Color) -> void:
	if model.product == code:
		return
	model.product = code
	if model.film.albedo_color != package:
		model.film.albedo_color = package
	var surface := print_material(code)
	var mesh := pack_mesh(format)
	for pouch: MeshInstance3D in [model.bag] + model.travelling + model.samples:
		pouch.mesh = mesh
		pouch.material_override = surface


func _pack(parent: Node3D, mesh: Mesh, place: Transform3D) -> MeshInstance3D:
	var pouch := MeshInstance3D.new()
	pouch.mesh = mesh
	pouch.transform = place
	pouch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pouch.visibility_range_end = Industrial.DETAIL_RANGE
	parent.add_child(pouch)
	return pouch


# --- Packs and pieces -----------------------------------------------------------------

## Retail pack mesh for a packaging format: stand-up pouch or pillow bag.
func pack_mesh(format: String) -> Mesh:
	return _single_mesh(PILLOW if format == "pillow_bag" else POUCH)


## Printed laminate for a product; falls back to a plain film in the package colour.
func print_material(code: String) -> StandardMaterial3D:
	if not _prints.has(code):
		var surface := _kit.make_surface(Color.WHITE, 0.32, 0.05)
		var path := PRINT % code
		if ResourceLoader.exists(path):
			surface.albedo_texture = load(path)
		_prints[code] = surface
	return _prints[code]


## One panned piece ("hazelnut", "almond", "peanut", "dragee") at real size.
func piece_mesh(piece: String) -> Mesh:
	for part: Array in _parsed(PIECES).parts:
		if part[3] == piece:
			return part[1]
	return null


## Piece shape and instance colours for an order's material, or [] for non-nut materials.
static func pieces_for(code: String, colour: Color) -> Array:
	if code.begins_with("ROAST-HAZEL") or code == "PANNED-HAZEL-MILK" or code == "FG-4001":
		return ["hazelnut", [colour]]
	if code.begins_with("ROAST-ALMOND") or code == "PANNED-ALMOND-DARK" or code == "FG-4002":
		return ["almond", [colour]]
	if code.begins_with("ROAST-PEANUT"):
		return ["peanut", [colour]]
	if code == "PANNED-PEANUT-RAINBOW" or code == "FG-4003":
		return ["peanut", CANDY]
	if code == "DRAGEE-ALMOND" or code == "FG-4004":
		return ["dragee", PASTEL]
	return []


static func _pieces_material() -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.vertex_color_use_as_albedo = true
	surface.roughness = 0.28
	surface.metallic_specular = 0.6
	return surface


func pieces_material() -> StandardMaterial3D:
	return _pieces_material()


# --- GLB loading ------------------------------------------------------------------------

## Adds a GLB's meshes under `root`, one MeshInstance3D per surface with the game material,
## and returns its pivots by name.
func _instantiate(path: String, root: Node3D, accent: Color, extra: Dictionary = {}) -> Dictionary:
	var data: Dictionary = _parsed(path)
	var pivots := {}
	for name: String in data.pivots:
		var pivot := Node3D.new()
		pivot.name = name
		pivot.transform = data.pivots[name]
		root.add_child(pivot)
		pivots[name] = pivot
	for part: Array in data.parts:
		var piece := MeshInstance3D.new()
		piece.mesh = part[1]
		piece.material_override = _material(part[2], accent, extra)
		(pivots[part[0]] if pivots.has(part[0]) else root).add_child(piece)
	return pivots


func _material(source: Material, accent: Color, extra: Dictionary) -> Material:
	var name := source.resource_name if source != null else ""
	if extra.has(name):
		return extra[name]
	if name == "accent":
		return _kit.paint(accent)
	if name.begins_with("paint_#"):
		return _kit.paint(Color(name.trim_prefix("paint_")))
	if name.begins_with("kit_"):
		var surface = _kit.get(name.trim_prefix("kit_"))
		if surface is Material:
			return surface
	if name.begins_with("tex_") and source is StandardMaterial3D:
		_kit.mark_flat(source)
	return source


func _single_mesh(path: String) -> Mesh:
	var parts: Array = _parsed(path).parts
	return parts[0][1] if not parts.is_empty() else null


## Reads a GLB once: every mesh surface as its own mergeable mesh, placed relative to its pivot
## (or the scene root), plus the pivots' transforms.
static func _parsed(path: String) -> Dictionary:
	if _cache.has(path):
		return _cache[path]
	var data := {"parts": [], "pivots": {}}
	var scene := load(path) as PackedScene
	if scene != null:
		var root := scene.instantiate()
		for node in root.find_children("Pivot_*", "Node3D", true, false):
			data.pivots[String(node.name)] = _relative(root, node)
		for node in root.find_children("*", "MeshInstance3D", true, false):
			var source := node as MeshInstance3D
			var pivot := source.get_parent()
			while pivot != root and not String(pivot.name).begins_with("Pivot_"):
				pivot = pivot.get_parent()
			var place := _relative(pivot, source) if pivot != root else _relative(root, source)
			for surface in source.mesh.get_surface_count():
				var tool := SurfaceTool.new()
				tool.append_from(source.mesh, surface, place)
				var mesh := tool.commit()
				mesh.set_meta("mergeable", true)
				data.parts.append([String(pivot.name) if pivot != root else "", mesh,
					source.get_active_material(surface), String(source.name)])
		root.free()
	_cache[path] = data
	return data


static func _relative(root: Node, node: Node3D) -> Transform3D:
	var placed := node.transform
	var parent := node.get_parent()
	while parent != root and parent is Node3D:
		placed = (parent as Node3D).transform * placed
		parent = parent.get_parent()
	return placed
