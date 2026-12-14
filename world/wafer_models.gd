extends RefCounted
## Wafer line equipment. The batter mixer with its holding tank, the baking lines (tong oven and
## sheet cooler), the book cooler and the coating kitchen are Blender models from
## tools/blender/build_wafer_line.py. The filling line runs spreader, book cooler, cutter and a
## hand-packing belt end to end, with four packers filling crates and the filled-crate stacks at the
## end; the coating line pairs the enrober with a cooling tunnel. Moving parts follow the
## simulation's work-center state. Visual only.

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
	var packing: Processing
	var belt: StandardMaterial3D
	var fans: Array[Node3D] = []
	var packers: Array[AnimationPlayer] = []
	var open_crates: Array[Node3D] = []
	var stacks: MultiMeshInstance3D
	var stack_loads: MultiMeshInstance3D
	var _phase := 0.0
	var _clip := &""
	var _settled := 0.0
	var _code := ""

	func animate(running: bool, delta: float) -> void:
		spreader.animate(running, delta)
		cutter.animate(running, delta)
		packing.animate(running, delta)
		if not running or delta <= 0.0:
			return
		_phase += delta
		belt.uv1_offset.x = -fposmod(_phase * 0.4, 1.0)
		for fan in fans:
			fan.rotate_y(-delta * 9.0)

	func show_loads(working: bool) -> void:
		spreader.show_loads(working)
		cutter.show_loads(working)
		packing.show_loads(working)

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

	## The packers' crates (`fills`, 0…1 each) and `stacked` crates on the stacks, holding `code`.
	func show_crates(code: String, colour: Color, fills: Array, stacked: int) -> void:
		if code != _code and not code.is_empty():
			_code = code
			for crate in open_crates:
				Semi.dress(crate, code, colour)
			stack_loads.multimesh.mesh = (open_crates[0].get_node("Load") as MeshInstance3D).mesh
		for index in open_crates.size():
			var fill: float = fills[index] if index < fills.size() else 0.0
			var contents := open_crates[index].get_node("Load") as Node3D
			contents.visible = fill > 0.02
			contents.scale.y = maxf(0.15, fill)
		var shown := clampi(stacked, 0, stacks.multimesh.instance_count)
		stacks.multimesh.visible_instance_count = shown
		stack_loads.multimesh.visible_instance_count = shown if stack_loads.multimesh.mesh != null else 0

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
## the tunnel to the outfeed table, where coated bars wait for the output cart (`show_output`).
class CoatingModel:
	const OUTFEED_LENGTH := 1.6
	var enrober: Industrial.EnroberModel
	var tunnel: Processing
	var outfeed: Array[Node3D] = []

	func animate(output_kg: float, running: bool, delta: float) -> void:
		enrober.animate(output_kg, running)
		tunnel.animate(running, delta)

	func tint(colour: Color) -> void:
		enrober.tint(colour)

	## Coated bars on the outfeed table, bottom-up by the output buffer's occupancy (0…1).
	func show_output(fill: float) -> void:
		var occupied := fill * outfeed.size()
		for index in outfeed.size():
			var fraction := clampf(occupied - index, 0.0, 1.0)
			outfeed[index].visible = fraction > 0.0
			outfeed[index].scale.y = maxf(0.12, fraction)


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
	model.packing = Processing.new(_kit, _segment(station, Vector3(belt_centre, 0, 0)), &"PackingBelt", pack_length, accent)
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
	_packing_area(station, model, belt_centre, pack_start, half)
	return model


## Packers, their crates, the empty-crate stacks at the start of the packing belt and the
## filled-crate stacks on dollies in the bay at the end.
func _packing_area(station: Equipment, model: FillingModel, belt_centre: float, pack_start: float, half: float) -> void:
	var k := _kit
	var root := k.model_root(station, "PackingArea")
	var across := Basis(Vector3.UP, PI * 0.5)
	for x in model.packing.stations:
		for side: float in [-1.0, 1.0]:
			var crate := Semi.slot(station, Vector3(belt_centre + x + 0.6, 0.8525, side * 0.98), "fingers", null)
			crate.basis = across
			model.open_crates.append(crate)
			model.packers.append(_packer(station, Vector3(belt_centre + x, 0, side * 1.12), side, model.packers.size()))
	# Empty crates, stacked eight high on a dolly each side of the cutter's discharge: they never run out.
	var empty := MultiMesh.new()
	empty.transform_format = MultiMesh.TRANSFORM_3D
	empty.mesh = Semi.container_mesh("fingers")
	empty.instance_count = 16
	var index := 0
	for side: float in [-1.0, 1.0]:
		var spot := Vector3(pack_start + 0.35, 0, side * 1.55)
		_dolly(root, spot, true)
		for level in 8:
			empty.set_instance_transform(index, Transform3D(across, spot + Vector3(0, DOLLY_TOP + level * CRATE_HEIGHT, 0)))
			index += 1
	_multimesh(station, empty, "EmptyCrates")
	# Filled-crate bay: a painted outline and four dollies; crates fill one stack at a time.
	var bay := half - STACK_BAY * 0.5
	for z: float in [-1.85, 1.85]:
		k.box(root, Vector3(bay, 0.004, z), Vector3(STACK_BAY - 0.1, 0.006, 0.06), k.safety)
	for x: float in [bay - STACK_BAY * 0.5 + 0.08, bay + STACK_BAY * 0.5 - 0.08]:
		k.box(root, Vector3(x, 0.004, 0), Vector3(0.06, 0.006, 3.7), k.safety)
	var full := MultiMesh.new()
	full.transform_format = MultiMesh.TRANSFORM_3D
	full.mesh = Semi.container_mesh("fingers")
	full.instance_count = STACKS * STACK_LEVELS
	var loads := MultiMesh.new()
	loads.transform_format = MultiMesh.TRANSFORM_3D
	loads.instance_count = full.instance_count
	index = 0
	for stack in STACKS:
		var spot := Vector3(bay, 0, 1.35 - stack * 0.9)
		_dolly(root, spot, false)
		for level in STACK_LEVELS:
			var place := Transform3D(Basis.IDENTITY, spot + Vector3(0, DOLLY_TOP + level * CRATE_HEIGHT, 0))
			full.set_instance_transform(index, place)
			loads.set_instance_transform(index, place)
			index += 1
	full.visible_instance_count = 0
	loads.visible_instance_count = 0
	model.stacks = _multimesh(station, full, "FilledCrates")
	model.stack_loads = _multimesh(station, loads, "FilledCrateLoads")
	model.stack_loads.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	k.finish(root)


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
	FillingModel._apply_pose(player)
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
	var tunnel_length := length - 5.3 - CoatingModel.OUTFEED_LENGTH
	model.tunnel = Processing.new(_kit, _segment(station, Vector3(-half + 5.15 + tunnel_length * 0.5, 0, 0)),
		&"CoolingTunnel", tunnel_length, accent)
	_coating_outfeed(station, model, Vector3(half - 0.1 - CoatingModel.OUTFEED_LENGTH * 0.5, 0, 0))
	station.beacon = (enrober as Equipment).beacon
	_share_beacon(station)
	return model


## Stainless take-off table after the cooling tunnel, level with its belt. The coated bars on it share
## the enrober's chocolate material, so they take the order's coating colour.
func _coating_outfeed(station: Equipment, model: CoatingModel, centre: Vector3) -> void:
	var k := _kit
	var root := k.model_root(station, "CoatingOutfeed")
	root.position = centre
	var span := CoatingModel.OUTFEED_LENGTH - 0.1
	var top := Processing.BED_Y + 0.05
	k.box(root, Vector3(0, top - 0.02, 0), Vector3(span, 0.04, 1.3), k.stainless)
	for z: float in [-0.64, 0.64]:
		k.box(root, Vector3(0, top + 0.03, z), Vector3(span, 0.06, 0.02), k.polished)
	k.box(root, Vector3(span * 0.5 - 0.01, top + 0.03, 0), Vector3(0.02, 0.06, 1.3), k.polished)
	for x: float in [-span * 0.5 + 0.08, span * 0.5 - 0.08]:
		for z: float in [-0.55, 0.55]:
			k.leg(root, Vector3(x, 0, z), top - 0.04)
	k.box(root, Vector3(0, 0.28, 0), Vector3(span - 0.1, 0.02, 1.0), k.stainless_dark)
	for index in 6:
		var bar := k.pivot(root, Vector3(-span * 0.5 + 0.17 + index * 0.23, top, 0), "CoatedBar%d" % index)
		k.box(bar, Vector3(0, 0.05, 0), Vector3(0.17, 0.1, 0.95), model.enrober.chocolate)
		bar.visible = false
		model.outfeed.append(bar)
	k.finish(root)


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
