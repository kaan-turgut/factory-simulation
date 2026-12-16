extends RefCounted
## Wafer line equipment. The batter mixer with its holding tank, the baking lines (tong oven and
## sheet cooler), the book cooler and the coating kitchen are Blender models from
## tools/blender/build_wafer_line.py. The filling line runs spreader, book cooler, cutter and a
## hand-packing belt end to end, with four packers filling crates and the filled-crate stacks at the
## end; the coating line runs enrober, cooling tunnel and a hand-packing belt, with four packers
## laying the bars in pans and two pan rack trolleys at the end (`PackedOutfeed`, shared). Moving
## parts follow the simulation's work-center state. Visual only.

const Industrial = preload("res://world/industrial_models.gd")
const Equipment = preload("res://world/equipment_view.gd")
const NutModels = preload("res://world/nut_models.gd")
const Processing = preload("res://world/processing_models.gd")
const Stock = preload("res://world/stock_models.gd")
const Semi = preload("res://world/semi_models.gd")

const BAKING_LINE := "res://assets/wafer_line/baking_line.glb"
const BATTER_MIXER := "res://assets/wafer_line/batter_mixer.glb"
const BOOK_COOLER := "res://assets/wafer_line/book_cooler.glb"
const COATING_KITCHEN := "res://assets/wafer_line/coating_kitchen.glb"
const BATTER := Color("#ecdcae")
## Filling line sections along its length, infeed first. The book cooler's span includes its 0.5 m
## entry and exit belts, so the sections meet belt to belt.
const SPREADER_LENGTH := 5.7
const COOLER_SPAN := 10.8
const CUTTER_LENGTH := 4.7
## Bay at the discharge end for the filled-crate stacks: four dollies, six crates high.
const STACK_BAY := 1.9
const STACKS := 4
const STACK_LEVELS := 6
const CRATE_HEIGHT := 0.12
const DOLLY_TOP := 0.15
## Coating line sections: the enrober (5.15 m from the infeed end), then the cooling tunnel, the
## packing belt and a bay for the pan rack trolleys: two trolleys, eight pans each.
const ENROBER_SPAN := 5.15
const BAR_PACKING_LENGTH := 4.6
const TROLLEY_BAY := 1.0
const TROLLEYS := 2
const TROLLEY_LEVELS := 8
const TROLLEY_FIRST := 0.24
const TROLLEY_PITCH := 0.15
const PAN_HEIGHT := 0.03
## Packers wear white hygiene coats, unlike the orange floor crew.
const PACKER_VEST := Color("#e8edf0")
const PACKER_MODELS: Array[String] = ["worker_female_light", "worker_male_dark", "worker_female_dark",
	"worker_male_light", "worker_male_light", "worker_female_dark"]


## Batter mixer: the agitator drive turns while a batch mixes, the tank stirrer while batter is held.
class MixerModel:
	var agitator: Node3D
	var stirrer: Node3D

	func animate(mixing: bool, holding: bool, delta: float) -> void:
		if mixing:
			agitator.rotate_y(-delta * 6.0)
		if holding:
			stirrer.rotate_y(-delta * 1.8)


## Baking line: the plate chain and sheet belts move, the cooler fans turn and the burners glow
## while the line bakes.
class BakingModel:
	var belt: StandardMaterial3D
	var glow: StandardMaterial3D
	var takeoff: Node3D
	var fans: Array[Node3D] = []
	var _phase := 0.0

	func animate(running: bool, delta: float) -> void:
		glow.emission_energy_multiplier = 1.6 if running else 0.0
		if not running or delta <= 0.0:
			return
		_phase += delta
		belt.uv1_offset.x = -fposmod(_phase * 0.35, 1.0)
		takeoff.rotate_z(-delta * 3.0)
		for fan in fans:
			fan.rotate_y(-delta * 9.0)


## Filling line: spreader, book cooler fans, cutter and packing belt run together. Four packers
## (two a side) put the cut fingers into crates on ledges beside them; full crates go onto the
## stacks at the end, which are the simulation's output buffer.
class FillingModel:
	var spreader: Processing
	var cutter: Processing
	var outfeed: PackedOutfeed
	var belt: StandardMaterial3D
	var fans: Array[Node3D] = []
	var _phase := 0.0

	func animate(running: bool, delta: float) -> void:
		spreader.animate(running, delta)
		cutter.animate(running, delta)
		outfeed.belt.animate(running, delta)
		if not running or delta <= 0.0:
			return
		_phase += delta
		belt.uv1_offset.x = -fposmod(_phase * 0.4, 1.0)
		for fan in fans:
			fan.rotate_y(-delta * 9.0)

	func show_loads(working: bool) -> void:
		spreader.show_loads(working)
		cutter.show_loads(working)
		outfeed.belt.show_loads(working)


## Hand-packed outfeed shared by the filling line (crates of fingers, stacked on dollies) and the
## coating lines (pans of bars, slid into rack trolleys): packers at a packing belt, one open container
## each on a ledge beside them, and the filled containers in the bay at the end of the line.
class PackedOutfeed:
	var belt: Processing
	var packers: Array[AnimationPlayer] = []
	var open: Array[Node3D] = []
	var filled: MultiMeshInstance3D
	var filled_loads: MultiMeshInstance3D
	var _clip := &""
	var _settled := 0.0
	var _code := ""

	## Packers pick while product reaches them and stand otherwise. Their skeletons stop once the
	## idle pose has blended in, while the simulation is paused, and when the camera is far away.
	func pose_packers(working: bool, playing: bool, near: bool, delta: float) -> void:
		var clip := &"PickUp_Table" if working else &"Idle"
		if clip != _clip:
			_clip = clip
			_settled = 0.0
			for index in packers.size():
				var player := packers[index]
				player.play(clip, 0.3 if playing else 0.0)
				if working:
					player.seek(fposmod(index * 0.41, player.current_animation_length), true)
				elif not playing:
					_apply_pose(player)
		_settled = 0.0 if working else _settled + delta
		for player in packers:
			player.speed_scale = 0.8
			player.active = playing and near and _settled < 0.7

	## The packers' containers (`fills`, 0…1 each) and `stored` filled containers, holding `code`.
	func show(code: String, colour: Color, fills: Array, stored: int) -> void:
		if code != _code and not code.is_empty():
			_code = code
			for container in open:
				Semi.dress(container, code, colour)
			filled_loads.multimesh.mesh = (open[0].get_node("Load") as MeshInstance3D).mesh
		for index in open.size():
			var fill: float = fills[index] if index < fills.size() else 0.0
			var contents := open[index].get_node("Load") as Node3D
			contents.visible = fill > 0.02
			contents.scale.y = maxf(0.15, fill)
		var shown := clampi(stored, 0, filled.multimesh.instance_count)
		filled.multimesh.visible_instance_count = shown
		filled_loads.multimesh.visible_instance_count = shown if filled_loads.multimesh.mesh != null else 0

	static func _apply_pose(player: AnimationPlayer) -> void:
		var was_active := player.active
		player.active = true
		player.advance(0.0)
		player.active = was_active


## Coating kitchen: kettle stirrers turn while a melt runs; the chocolate takes the order's colour.
class KitchenModel:
	var stirrers: Array[Node3D] = []
	var chocolate: StandardMaterial3D

	func animate(melting: bool, delta: float) -> void:
		if melting:
			for stirrer in stirrers:
				stirrer.rotate_y(-delta * 1.4)

	func tint(colour: Color) -> void:
		if chocolate.albedo_color != colour:
			chocolate.albedo_color = colour


## Coating line: enrober curtain and belt by output, cooling tunnel fans and belt while running.
## Product flows from the enrober infeed (cut wafers waiting, the station's `inventory_slots`) through
## the tunnel to the packing belt, where packers lay the coated bars in pans that go into rack
## trolleys at the end of the line (`outfeed`, as on the filling line).
class CoatingModel:
	var enrober: Industrial.EnroberModel
	var tunnel: Processing
	var outfeed: PackedOutfeed

	func animate(output_kg: float, running: bool, delta: float) -> void:
		enrober.animate(output_kg, running)
		tunnel.animate(running, delta)
		outfeed.belt.animate(running, delta)

	func show_loads(working: bool) -> void:
		outfeed.belt.show_loads(working)

	func tint(colour: Color) -> void:
		enrober.tint(colour)
		outfeed.belt.tint(colour, colour)


var _kit: Industrial
var _loader: NutModels
var _coat: StandardMaterial3D


func _init(kit: Industrial) -> void:
	_kit = kit
	_loader = NutModels.new(kit)


func build_mixer(station: Equipment, accent: Color) -> MixerModel:
	var model := MixerModel.new()
	var root := _kit.model_root(station, "BatterMixerModel")
	var pivots := _loader._instantiate(BATTER_MIXER, root, accent, {"batter": _kit.make_surface(BATTER, 0.4, 0.0)})
	model.agitator = pivots["Pivot_Agitator"]
	model.stirrer = pivots["Pivot_TankStirrer"]
	_kit.stack_light(station, root, Vector3(-2.35, 2.0, 1.85))
	_finish(station, root, pivots)
	return model


func build_baking_line(station: Equipment, accent: Color) -> BakingModel:
	var model := BakingModel.new()
	var root := _kit.model_root(station, "BakingLineModel")
	model.belt = _kit.scrolling_belt(Color("#3a3f43"), Vector2(6.0, 1.0))
	model.glow = StandardMaterial3D.new()
	model.glow.albedo_color = Color("#3b1d12")
	model.glow.emission_enabled = true
	model.glow.emission = Color("#ff7a2e")
	model.glow.emission_energy_multiplier = 0.0
	var pivots := _loader._instantiate(BAKING_LINE, root, accent,
		{"belt": model.belt, "glow": model.glow, "wafer": Stock.wafer_triplanar(Stock.COOKED)})
	model.takeoff = pivots["Pivot_TakeOff"]
	for index in 3:
		model.fans.append(pivots["Pivot_Fan%d" % index])
	_kit.stack_light(station, root, Vector3(-12.9, 2.1, -1.45))
	_finish(station, root, pivots, [])
	return model


func build_filling_line(station: Equipment, accent: Color, length: float) -> FillingModel:
	var model := FillingModel.new()
	var half := length * 0.5
	# Sections meet belt to belt from the infeed: spreader, book cooler, cutter, packing belt.
	var start := -half + 0.3
	var cooler := start + SPREADER_LENGTH + COOLER_SPAN * 0.5
	var cut_start := start + SPREADER_LENGTH + COOLER_SPAN
	var pack_start := cut_start + CUTTER_LENGTH
	var pack_length := half - STACK_BAY - pack_start
	model.spreader = Processing.new(_kit, _segment(station, Vector3(start + SPREADER_LENGTH * 0.5, 0, 0)), &"Spreader",
		SPREADER_LENGTH, accent)
	model.cutter = Processing.new(_kit, _segment(station, Vector3(cut_start + CUTTER_LENGTH * 0.5, 0, 0)), &"Cutter",
		CUTTER_LENGTH, accent)
	var belt_centre := pack_start + pack_length * 0.5
	var root := _kit.model_root(station, "BookCoolerModel")
	root.position.x = cooler
	model.belt = _kit.scrolling_belt(Color("#dfe7ea"), Vector2(2.0, 1.0))
	var pivots := _loader._instantiate(BOOK_COOLER, root, accent,
		{"belt": model.belt, "wafer": Stock.wafer_triplanar(Stock.COOKED)})
	for index in 2:
		model.fans.append(pivots["Pivot_Fan%d" % index])
	_kit.stack_light(station, root, Vector3(4.4, 1.95, -1.6))
	_finish(station, root, pivots)
	_share_beacon(station)
	model.outfeed = _packed_outfeed(station, "fingers", accent, pack_start, pack_length, half)
	return model


## The packing belt from `pack_start`, its packers and their open containers, the stacks of empty
## containers at the start of the belt and the filled containers in the bay at the end of the line:
## crates on dollies for fingers, pans in rack trolleys for coated bars.
func _packed_outfeed(station: Equipment, kind: String, accent: Color, pack_start: float, pack_length: float,
		half: float) -> PackedOutfeed:
	var k := _kit
	var outfeed := PackedOutfeed.new()
	var belt_centre := pack_start + pack_length * 0.5
	outfeed.belt = Processing.new(k, _segment(station, Vector3(belt_centre, 0, 0)),
		&"PackingBelt" if kind == "fingers" else &"BarPackingBelt", pack_length, accent)
	_share_beacon(station)
	var root := k.model_root(station, "PackingArea")
	var across := Basis(Vector3.UP, PI * 0.5)
	for x in outfeed.belt.stations:
		for side: float in [-1.0, 1.0]:
			var container := Semi.slot(station, Vector3(belt_centre + x + 0.6, 0.8525, side * 0.98), kind, null)
			container.basis = across
			outfeed.open.append(container)
			outfeed.packers.append(_packer(station, Vector3(belt_centre + x, 0, side * 1.12), side, outfeed.packers.size()))
	# Empty containers on a dolly each side of the belt's start: they never run out. Crates stack,
	# pans nest.
	var height := CRATE_HEIGHT if kind == "fingers" else PAN_HEIGHT
	var levels := 8 if kind == "fingers" else 14
	var empty := MultiMesh.new()
	empty.transform_format = MultiMesh.TRANSFORM_3D
	empty.mesh = Semi.container_mesh(kind)
	empty.instance_count = levels * 2
	var index := 0
	for side: float in [-1.0, 1.0]:
		var spot := Vector3(pack_start + 0.35, 0, side * 1.55)
		_dolly(root, spot, true)
		for level in levels:
			empty.set_instance_transform(index, Transform3D(across, spot + Vector3(0, DOLLY_TOP + level * height, 0)))
			index += 1
	_multimesh(station, empty, "EmptyContainers")
	var places: Array[Transform3D] = _crate_bay(root, half) if kind == "fingers" else _trolley_bay(root, half)
	var full := MultiMesh.new()
	full.transform_format = MultiMesh.TRANSFORM_3D
	full.mesh = Semi.container_mesh(kind)
	full.instance_count = places.size()
	var loads := MultiMesh.new()
	loads.transform_format = MultiMesh.TRANSFORM_3D
	loads.instance_count = places.size()
	for place in places.size():
		full.set_instance_transform(place, places[place])
		loads.set_instance_transform(place, places[place])
	full.visible_instance_count = 0
	loads.visible_instance_count = 0
	outfeed.filled = _multimesh(station, full, "FilledContainers")
	outfeed.filled_loads = _multimesh(station, loads, "FilledContainerLoads")
	outfeed.filled_loads.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	k.finish(root)
	return outfeed


## Filled-crate bay: a painted outline and four dollies; crates fill one stack at a time. Returns the
## crate places in fill order.
func _crate_bay(root: Node3D, half: float) -> Array[Transform3D]:
	var bay := half - STACK_BAY * 0.5
	_bay_outline(root, bay, STACK_BAY)
	var places: Array[Transform3D] = []
	for stack in STACKS:
		var spot := Vector3(bay, 0, 1.35 - stack * 0.9)
		_dolly(root, spot, false)
		for level in STACK_LEVELS:
			places.append(Transform3D(Basis.IDENTITY, spot + Vector3(0, DOLLY_TOP + level * CRATE_HEIGHT, 0)))
	return places


## Pan rack trolleys side by side across the end of the coating line: stainless frames on castors
## with a pair of runners per level. Pans go in bottom-up, one trolley at a time. Returns the pan
## places in fill order.
func _trolley_bay(root: Node3D, half: float) -> Array[Transform3D]:
	var k := _kit
	var bay := half - TROLLEY_BAY * 0.5
	_bay_outline(root, bay, TROLLEY_BAY)
	var across := Basis(Vector3.UP, PI * 0.5)
	var depth := 0.66
	var width := 0.46
	var top := TROLLEY_FIRST + (TROLLEY_LEVELS - 1) * TROLLEY_PITCH + 0.14
	var places: Array[Transform3D] = []
	for trolley in TROLLEYS:
		var spot := Vector3(bay, 0, 0.55 - trolley * 1.1)
		for dx: float in [-1.0, 1.0]:
			for dz: float in [-1.0, 1.0]:
				var corner := spot + Vector3(dx * (depth * 0.5 - 0.015), 0, dz * (width * 0.5 - 0.015))
				k.box(root, corner + Vector3(0, (0.1 + top) * 0.5, 0), Vector3(0.03, top - 0.1, 0.03), k.stainless)
				k.caster(root, Vector3(corner.x - dx * 0.03, 0, corner.z - dz * 0.03), 0.045)
		for y: float in [0.11, top]:
			for dz: float in [-1.0, 1.0]:
				k.box(root, spot + Vector3(0, y, dz * (width * 0.5 - 0.015)), Vector3(depth, 0.03, 0.03), k.stainless)
			for dx: float in [-1.0, 1.0]:
				k.box(root, spot + Vector3(dx * (depth * 0.5 - 0.015), y, 0), Vector3(0.03, 0.03, width), k.stainless)
		k.box(root, spot + Vector3(0, 0.11, 0), Vector3(depth - 0.04, 0.012, width - 0.04), k.stainless_dark)
		for level in TROLLEY_LEVELS:
			var y := TROLLEY_FIRST + level * TROLLEY_PITCH
			for dz: float in [-1.0, 1.0]:
				k.box(root, spot + Vector3(0, y - 0.008, dz * (width * 0.5 - 0.03)), Vector3(depth - 0.03, 0.006, 0.04), k.polished)
			places.append(Transform3D(across, spot + Vector3(0, y - 0.005, 0)))
	return places


func _bay_outline(root: Node3D, centre: float, length: float) -> void:
	var k := _kit
	for z: float in [-1.85, 1.85]:
		k.box(root, Vector3(centre, 0.004, z), Vector3(length - 0.1, 0.006, 0.06), k.safety)
	for x: float in [centre - length * 0.5 + 0.08, centre + length * 0.5 - 0.08]:
		k.box(root, Vector3(x, 0.004, 0), Vector3(0.06, 0.006, 3.7), k.safety)


func _multimesh(station: Node3D, multimesh: MultiMesh, title: String) -> MultiMeshInstance3D:
	var node := MultiMeshInstance3D.new()
	node.name = title
	node.multimesh = multimesh
	station.add_child(node)
	return node


## Low four-wheel crate dolly; `across` turns it with the crate's long side along the line.
func _dolly(root: Node3D, at: Vector3, across: bool) -> void:
	var k := _kit
	var size := Vector3(0.62, 0.04, 0.42) if across else Vector3(0.42, 0.04, 0.62)
	k.box(root, at + Vector3(0, DOLLY_TOP - 0.02, 0), size, k.paint(Semi.CRATE_BLUE.darkened(0.35)))
	for dx: float in [-1.0, 1.0]:
		for dz: float in [-1.0, 1.0]:
			k.caster(root, at + Vector3(dx * (size.x * 0.5 - 0.06), 0, dz * (size.z * 0.5 - 0.06)), 0.045)


## A packer at the belt, facing it, in a white coat. Model and clip handling follow the floor crew
## (logistics_view): the worker GLBs' `Tint` material is the coat.
func _packer(station: Node3D, at: Vector3, side: float, index: int) -> AnimationPlayer:
	var scene: PackedScene = load("res://assets/characters/%s.glb" % PACKER_MODELS[index % PACKER_MODELS.size()])
	var rig := scene.instantiate() as Node3D
	rig.name = "Packer%d" % index
	rig.position = at
	rig.rotation.y = PI if side > 0.0 else 0.0
	station.add_child(rig)
	var player := rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	player.get_animation(&"PickUp_Table").loop_mode = Animation.LOOP_LINEAR
	for mesh: MeshInstance3D in rig.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.mesh.surface_get_material(surface) as StandardMaterial3D
			if source != null and source.resource_name == "Tint":
				if _coat == null:
					_coat = source.duplicate() as StandardMaterial3D
					_coat.albedo_color = PACKER_VEST
				mesh.set_surface_override_material(surface, _coat)
	player.play(&"Idle")
	PackedOutfeed._apply_pose(player)
	player.active = false
	return player


func build_kitchen(station: Equipment, accent: Color) -> KitchenModel:
	var model := KitchenModel.new()
	var root := _kit.model_root(station, "CoatingKitchenModel")
	model.chocolate = _kit.make_surface(Color("#86533f"), 0.18, 0.0)
	var pivots := _loader._instantiate(COATING_KITCHEN, root, accent, {"chocolate": model.chocolate})
	for index in 2:
		model.stirrers.append(pivots["Pivot_Stirrer%d" % index])
	_kit.stack_light(station, root, Vector3(-3.25, 2.0, 0.6))
	_finish(station, root, pivots)
	return model


func build_coating_line(station: Equipment, title: String, accent: Color, length: float) -> CoatingModel:
	var model := CoatingModel.new()
	var half := length * 0.5
	var enrober := _segment(station, Vector3(-half + 2.5, 0, 0))
	model.enrober = _kit.build_enrober(enrober, title, accent)
	# Tunnel, packing belt and trolley bay follow the enrober belt to belt.
	var pack_start := half - TROLLEY_BAY - BAR_PACKING_LENGTH
	var tunnel_start := -half + ENROBER_SPAN
	model.tunnel = Processing.new(_kit, _segment(station, Vector3((tunnel_start + pack_start) * 0.5, 0, 0)),
		&"CoolingTunnel", pack_start - tunnel_start, accent)
	station.beacon = (enrober as Equipment).beacon
	_share_beacon(station)
	model.outfeed = _packed_outfeed(station, "bars", accent, pack_start, BAR_PACKING_LENGTH, half)
	return model


## A sub-assembly placed along a line, built like a station of its own.
func _segment(station: Equipment, offset: Vector3) -> Equipment:
	var part := Equipment.new()
	part.name = "Segment%d" % station.get_child_count()
	part.position = offset
	station.add_child(part)
	return part


## All status lights on a composite line follow the station's own lamp.
func _share_beacon(station: Equipment) -> void:
	for child in station.get_children():
		var part := child as Equipment
		if part == null or part.beacon == null:
			continue
		if station.beacon == null:
			station.beacon = part.beacon
		elif part.beacon != station.beacon:
			part.beacon.material_override = station.beacon.material_override
		station.inventory_slots.append_array(part.inventory_slots)
		part.inventory_slots.clear()


func _finish(station: Equipment, root: Node3D, pivots: Dictionary, dynamic: Array[MeshInstance3D] = []) -> void:
	dynamic.append(station.beacon)
	_kit.finish(root, dynamic)
	for key in pivots:
		_kit.finish(pivots[key])
