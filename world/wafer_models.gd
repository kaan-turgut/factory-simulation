extends RefCounted
## Wafer line equipment. The batter mixer with its holding tank, the baking lines (tong oven and
## sheet cooler), the book cooler and the coating kitchen are Blender models from
## tools/blender/build_wafer_line.py. The filling line puts the book cooler between the existing
## spreader and cutter models; the coating line pairs the enrober with a cooling tunnel. Moving parts
## follow the simulation's work-center state. Visual only.

const Industrial = preload("res://world/industrial_models.gd")
const Equipment = preload("res://world/equipment_view.gd")
const NutModels = preload("res://world/nut_models.gd")
const Processing = preload("res://world/processing_models.gd")
const Stock = preload("res://world/stock_models.gd")

const BAKING_LINE := "res://assets/wafer_line/baking_line.glb"
const BATTER_MIXER := "res://assets/wafer_line/batter_mixer.glb"
const BOOK_COOLER := "res://assets/wafer_line/book_cooler.glb"
const COATING_KITCHEN := "res://assets/wafer_line/coating_kitchen.glb"
const BATTER := Color("#ecdcae")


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


## Filling line: spreader, book cooler fans and cutter run together.
class FillingModel:
	var spreader: Processing
	var cutter: Processing
	var belt: StandardMaterial3D
	var fans: Array[Node3D] = []
	var _phase := 0.0

	func animate(running: bool, delta: float) -> void:
		spreader.animate(running, delta)
		cutter.animate(running, delta)
		if not running or delta <= 0.0:
			return
		_phase += delta
		belt.uv1_offset.x = -fposmod(_phase * 0.4, 1.0)
		for fan in fans:
			fan.rotate_y(-delta * 9.0)

	func show_loads(working: bool) -> void:
		spreader.show_loads(working)
		cutter.show_loads(working)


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
	model.spreader = Processing.new(_kit, _segment(station, Vector3(-half + 3.15, 0, 0)), &"Spreader", 5.7, accent)
	model.cutter = Processing.new(_kit, _segment(station, Vector3(half - 3.0, 0, 0)), &"Cutter", 4.7, accent)
	var root := _kit.model_root(station, "BookCoolerModel")
	model.belt = _kit.scrolling_belt(Color("#dfe7ea"), Vector2(2.0, 1.0))
	var pivots := _loader._instantiate(BOOK_COOLER, root, accent,
		{"belt": model.belt, "wafer": Stock.wafer_triplanar(Stock.COOKED)})
	for index in 2:
		model.fans.append(pivots["Pivot_Fan%d" % index])
	_kit.stack_light(station, root, Vector3(4.4, 1.95, -1.6))
	_finish(station, root, pivots)
	_share_beacon(station)
	return model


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
