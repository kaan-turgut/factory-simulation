extends SceneTree
## The zoned floor plan (rooms off a main transfer hall), the aisle plan and the original plan kept for older saves.

const Line = preload("res://simulation/production_line.gd")
const Layout = Line.Layout
const Editor = preload("res://layout/layout_editor.gd")
const Save = preload("res://erp/save_game.gd")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_zoned_plan()
	_room_routes()
	_new_plan()
	_flow_distances()
	_rack_levels()
	_freight_lift()
	_original_plan()
	_persistence()
	_layout_files()
	print("Floor plan: %d checks, %d failures." % [_checks, _failures])
	quit(int(_failures > 0))


func _length(path: Array[Vector3], start: Vector3 = Vector3.INF) -> float:
	var total := 0.0
	var previous := start
	for point in path:
		if previous != Vector3.INF:
			total += previous.distance_to(point)
		previous = point
	return total


func _aisle() -> Layout:
	return Layout.new(Vector2i.ZERO, "", {}, false, "aisle-v1")


func _zoned_plan() -> void:
	var plan := Layout.new()
	_check(plan.validate().is_empty(), "The default plan validates: " + plan.validate())
	_check(plan.grid.size == Vector2i(192, 72) and plan.plan_id == "zones-v1" and not plan.legacy and plan.has_hall(),
		"Default building is 192 × 72 m on the zoned plan")
	_check(plan.hall_band == Vector2(30, 42) and plan.cart_lane > 30.0 and plan.cart_lane < 42.0 and plan.lift_lane > 30.0
		and plan.lift_lane < 42.0, "All hall lanes run inside the 12 m transfer hall")
	var where := {&"Oven": &"WaferRoom", &"Coater02": &"WaferRoom", &"CreamMixer": &"WaferRoom", &"CoolingTunnel": &"WaferRoom",
		&"GumMixer": &"GumRoom", &"GumPan03": &"GumRoom", &"NutRoaster": &"GumRoom", &"SFGWarehouse": &"SFGRoom",
		&"Packer": &"PackagingRoom", &"Palletizer": &"PackagingRoom", &"Packer02": &"PackagingRoom", &"PouchPacker": &"PackagingRoom",
		&"WalletPacker": &"PackagingRoom", &"BottleFiller": &"PackagingRoom"}
	for id: StringName in where:
		var room := plan.room_at(Vector2(plan.objects[id].footprint().get_center()))
		_check(room.get("id") == where[id], "%s stands in %s" % [id, where[id]])
	for id: StringName in [&"RawWarehouse", &"Warehouse"]:
		var area := Rect2(plan.objects[id].footprint())
		_check(area.end.y <= plan.hall_band.x or area.position.y >= plan.hall_band.y, "%s stays out of the transfer hall" % id)
	_check(plan.objects[&"RawWarehouse"].footprint().position.x <= 1 and plan.objects[&"Warehouse"].footprint().end.x >= plan.grid.size.x - 1,
		"Raw materials come in at the west end and finished goods leave at the east end")
	# A machine cannot be moved through a room wall.
	var oven: Layout.Placement = plan.objects[&"Oven"]
	_check("room wall" in plan.validate_move(&"Oven", Vector2i(122, 60), oven.turns), "Equipment cannot straddle a room wall")
	_check(not plan.validate_move(&"Oven", Vector2i(oven.cell.x, 33), oven.turns).is_empty(), "Equipment cannot stand in the transfer hall")
	var data := plan.snapshot()
	_check(data.get("rooms", []).size() == plan.rooms.size() and data.plan == "zones-v1" and data.lanes.has("hall"), "A snapshot carries the rooms")
	var again := Layout.new(Vector2i.ZERO, "", data)
	_check(again.error.is_empty() and again.rooms.size() == plan.rooms.size() and again.wall_runs.size() == plan.wall_runs.size()
		and again.validate().is_empty(), "A zoned snapshot restores its rooms and walls")


func _crosses_wall(plan: Layout, start: Vector3, path: Array[Vector3]) -> bool:
	var from := plan.grid.coordinates(start)
	for point in path:
		var to := plan.grid.coordinates(point)
		for wall: Rect2 in plan._walls:
			if plan._segment_hits(from, to, wall):
				return true
		from = to
	return false


func _room_routes() -> void:
	var plan := Layout.new()
	# Carts, the handler and the forklift reach the hall through doors, never through walls.
	var coated := plan.port(&"Coater", &"coated_dock")
	var wip := plan.port(&"PackagingWIP", &"coated_dock")
	var haul := plan.route(coated, wip, plan.cart_lane)
	_check(not haul.is_empty() and not _crosses_wall(plan, coated, haul), "Coated wafers go to packaging WIP through the doors")
	var cooked := plan.port(&"Oven", &"cooked_dock")
	var coater := plan.port(&"Coater", &"cooked_dock")
	var inside := plan.route(cooked, coater, plan.cart_lane)
	var stays := inside.all(func(point: Vector3) -> bool: return plan.room_at(plan.grid.coordinates(point)).get("id") == &"WaferRoom")
	_check(not inside.is_empty() and stays, "A cart from oven to coater stays inside the wafer room")
	var door := plan.supply_point("RM-WH")
	for location in ["COAT-IN", "GUM-IN", "NUT-IN", "PACK-IN", "PACK-IN-02"]:
		var stop := plan.supply_point(location)
		var trip := plan.supply_route(door, stop)
		_check(not trip.is_empty() and not _crosses_wall(plan, door, trip), "The handler reaches %s through a door" % location)
	var home := plan.lift_home()
	var approach := plan.pallet_approach(1)
	var pickup := plan.route(home, approach, plan.lift_lane)
	_check(not pickup.is_empty() and not _crosses_wall(plan, home, pickup), "The forklift reaches the palletizer through the packaging door")
	for slot in [0, 23, 47, 95]:
		var store := plan.lift_to_slot(approach, slot)
		_check(not _crosses_wall(plan, approach, store) and store.back().is_equal_approx(plan.warehouse_approach(slot)),
			"The forklift drives pallet %d into the FG store through its door" % slot)
	_check(not plan.warehouse_approach(95).is_equal_approx(plan.warehouse_approach(0)) and plan.lift_to_slot(approach, 95).size() == plan.lift_to_slot(approach, 23).size(),
		"Upper-level slots use their ground position's aisle")


func _new_plan() -> void:
	var plan := _aisle()
	_check(plan.validate().is_empty(), "The aisle plan validates: " + plan.validate())
	_check(plan.grid.size == Vector2i(120, 75) and plan.plan_id == "aisle-v1" and not plan.legacy and not plan.has_hall(), "The aisle plan is 120 × 75 m")
	_check(is_equal_approx(plan.cart_lane, 17.2) and is_equal_approx(plan.walk_lane, 16.75) and is_equal_approx(plan.supply_lane, 17.0)
		and is_equal_approx(plan.lift_lane, 17.0), "Lanes come from the layout file")
	var south_row := [&"CreamMixer", &"Spreader", &"Cutter", &"GumMixer", &"GumSheeter", &"GumConditioner", &"GumPan01", &"SFGWarehouse"]
	var north_row := [&"Oven", &"Oven02", &"Coater", &"Coater02", &"CoolingTunnel", &"Packer02", &"WalletPacker", &"BottleFiller", &"Extruder"]
	for id: StringName in south_row:
		_check(plan.objects[id].turns == 2 and plan.objects[id].footprint().end.y <= 14, "%s faces the aisle from the south side" % id)
	for id: StringName in north_row:
		_check(plan.objects[id].turns == 0 and plan.objects[id].cell.y >= 20, "%s faces the aisle from the north side" % id)
	# Every cart dock sits inside the production aisle's six metres between the two rows.
	var docks: Array[Vector3] = plan._dock_points(plan.objects)
	var outside := docks.filter(func(point: Vector3) -> bool:
		var y := plan.grid.coordinates(point).y
		return y < 14.0 or y > 29.0)
	_check(outside.is_empty(), "All cart docks and cart parking bays are around the aisle (%d elsewhere)" % outside.size())
	# Material flows west to east: each cell's input dock is west of its output dock, on either side of the aisle.
	for id: StringName in [&"Spreader", &"Cutter", &"GumSheeter", &"GumConditioner", &"Packer02", &"CoolingTunnel"]:
		var item: Layout.Placement = plan.objects[id]
		_check(plan.grid.coordinates(item.port(plan.grid, &"input_dock")).x < plan.grid.coordinates(item.port(plan.grid, &"output_dock")).x,
			"%s takes material in on its west side" % id)
	var packer: Layout.Placement = plan.objects[&"Packer"]
	var pallets: Layout.Placement = plan.objects[&"Palletizer"]
	_check(pallets.cell.y == 20 and plan.objects[&"PackagingWIP"].cell.y == 21 and packer.cell.y == 24,
		"The packing block keeps its pallet bays on the aisle and the packer behind them")


func _flow_distances() -> void:
	var plan := _aisle()
	var door := plan.supply_point("RM-WH")
	var stage := plan.supply_point("RM-STAGE")
	var route := plan.supply_route(door, stage)
	_check(not route.is_empty() and _length(route, door) < 55.0,
		"The shuttle reaches the ingredient mezzanine in %.0f m (it was about 90)" % _length(route, door))
	var approach := plan.pallet_approach(0)
	var slot_path := plan.lift_to_slot(approach, 0)
	_check(slot_path.size() > 2 and _length(slot_path, approach) < 110.0, "A pallet reaches its warehouse slot in %.0f m" % _length(slot_path, approach))
	var cooling := plan.port(&"CoolingTunnel", &"output_dock")
	var wip := plan.port(&"PackagingWIP", &"coated_dock")
	var haul := plan.route(cooling, wip, plan.cart_lane)
	_check(not haul.is_empty() and _length(haul, cooling) < 25.0, "A cart from the cooling tunnel to packaging WIP drives %.0f m" % _length(haul, cooling))


func _rack_levels() -> void:
	var plan := _aisle()
	_check(plan.warehouse_slot_count() == 96 and plan.warehouse_position_count() == 24, "The FG warehouse holds 96 pallets on 24 positions, four levels")
	_check(plan.warehouse_slot(5).is_equal_approx(plan.warehouse_slot(5 + 24 * 3)) and plan.warehouse_approach(5).is_equal_approx(plan.warehouse_approach(53)),
		"Upper levels share the ground position and the forklift approach")
	_check(plan.warehouse_height(5) == 0.0 and is_equal_approx(plan.warehouse_height(24), 1.95) and is_equal_approx(plan.warehouse_height(95), 5.82),
		"Levels sit on the rack beams (0, 1.95, 3.90, 5.82 m)")
	var room := Layout.WarehouseRoom.new(plan.objects[&"Warehouse"].size, true)
	_check(room.rack_levels.size() == 3 and is_equal_approx(room.rack_levels[2], plan.warehouse_height(95)), "The drawn rack beams match the storage heights")
	var line := Line.new()
	line.enable_erp(false)
	_check(line.warehouse.size() == 96 and line.warehouse.find(null) == 0, "A new line fills the floor level first")
	_check(is_equal_approx(line.storage_handling_seconds(0), Line.LIFT_HANDLING_SECONDS)
		and is_equal_approx(line.storage_handling_seconds(95), Line.LIFT_HANDLING_SECONDS + 3.0 * Line.LIFT_LEVEL_SECONDS), "Each level adds mast time to storing a pallet")
	var original := Layout.new(Vector2i.ZERO, "", {}, true)
	_check(original.warehouse_slot_count() == 96 and original.validate().is_empty(), "The original plan has the four-level racks too")


func _freight_lift() -> void:
	var plan := Layout.new()
	_check(plan.has_freight_lift(), "The zoned plan keeps the freight lift to the mezzanine")
	var door := plan.supply_point("RM-WH")
	var stage := plan.supply_point("RM-STAGE")
	_check(stage.y > 3.0 and is_equal_approx(plan.freight_lift_base().y, 0.0), "The lift lands on the hall floor")
	for route: Array[Vector3] in [plan.supply_route(door, stage), plan.supply_route(stage, door)]:
		var previous: Vector3 = door if route.back() == stage else stage
		var climbs := 0
		var diagonal := false
		for point in route:
			var step := point - previous
			if absf(step.y) > 0.01:
				climbs += 1
				diagonal = diagonal or Vector2(step.x, step.z).length() > 0.01
			previous = point
		_check(climbs == 1 and not diagonal, "A trip changes level once, straight up or down the lift shaft")
	var handler := Line.Operator.new(&"Handler", "Handler", plan.freight_lift_base())
	handler.travel(plan.supply_route(plan.freight_lift_base(), stage), Line.Operator.State.MOVING_PALLET_JACK, "Lift", "Deck")
	var seconds := 0.0
	while not handler.finished() and seconds < 60.0:
		handler.advance(0.25, 2.4)
		seconds += 0.25
	_check(handler.position.is_equal_approx(stage) and seconds > plan.freight_lift_top().y / Line.Operator.LIFT_SPEED - 0.5,
		"The cage rises at lift speed (%.1f s for %.1f m)" % [seconds, stage.y])
	var original := Layout.new(Vector2i.ZERO, "", {}, true)
	_check(not original.has_freight_lift(), "The original plan has no freight lift")


func _original_plan() -> void:
	var original := Layout.new(Vector2i.ZERO, "", {}, true)
	_check(original.validate().is_empty() and original.legacy and original.plan_id == "legacy", "The original plan still validates as the legacy plan")
	_check(original.grid.size == Vector2i(120, 100) and is_equal_approx(original.cart_lane, Layout.CART_LANE)
		and is_equal_approx(original.supply_lane, Layout.SUPPLY_LANE) and original.cart_aisle_end() == 97, "It keeps its size and constant lanes")
	_check(original.snapshot().has("lanes") == false and original.lanes_snapshot().is_empty(), "A legacy layout saves without lane data")
	var shipped: Layout = Layout.new()
	_check(original.objects[&"Oven"].cell != shipped.objects[&"Oven"].cell and original.objects[&"Oven"].cell != _aisle().objects[&"Oven"].cell,
		"The three plans differ")


func _persistence() -> void:
	var plan := _aisle()
	var data := plan.snapshot()
	_check(data.lanes.cart == 17.2 and data.plan == "aisle-v1" and data.size == [120, 75], "A snapshot carries lanes, plan and size")
	var again := Layout.new(Vector2i.ZERO, "", data)
	_check(again.error.is_empty() and not again.legacy and again.plan_id == "aisle-v1" and is_equal_approx(again.cart_lane, 17.2)
		and again.validate().is_empty(), "A snapshot restores to the same plan")
	var legacy_data := Layout.new(Vector2i.ZERO, "", {}, true).snapshot()
	var old := Layout.new(Vector2i.ZERO, "", legacy_data)
	_check(old.error.is_empty() and old.legacy and is_equal_approx(old.cart_lane, Layout.CART_LANE) and old.validate().is_empty(),
		"A save without lanes restores as the original plan")
	var line := Line.new(Layout.new(Vector2i.ZERO, "", {}, true))
	line.enable_erp(false)
	var restored := Save.restore(Save.snapshot(line))
	_check(restored.error.is_empty() and restored.line.layout.legacy and restored.line.layout.grid.size == Vector2i(120, 100),
		"A saved simulation on the original plan resumes on it")
	var modern := Line.new(_aisle())
	modern.enable_erp(false)
	var modern_restored := Save.restore(Save.snapshot(modern))
	_check(modern_restored.error.is_empty() and not modern_restored.line.layout.legacy and modern_restored.line.layout.plan_id == "aisle-v1"
		and modern_restored.line.layout.objects[&"Oven"].cell == _aisle().objects[&"Oven"].cell and not modern_restored.line.layout.has_hall(),
		"A saved simulation on the aisle plan resumes on it, at its own positions")
	var zoned := Line.new()
	zoned.enable_erp(false)
	var zoned_restored := Save.restore(Save.snapshot(zoned))
	_check(zoned_restored.error.is_empty() and zoned_restored.line.layout.plan_id == "zones-v1" and zoned_restored.line.layout.has_hall()
		and zoned_restored.line.layout.rooms.size() == zoned.layout.rooms.size(), "A saved simulation on the zoned plan resumes with its rooms")
	var aisle_editor := Editor.new(Line.new(_aisle()))
	_check(aisle_editor.reset_default().is_empty() and aisle_editor.line.layout.plan_id == "aisle-v1"
		and aisle_editor.line.layout.objects[&"Oven"].cell == _aisle().objects[&"Oven"].cell, "Default on an aisle-plan instance keeps the aisle positions")
	var broken := plan.snapshot()
	broken.lanes.cart = "north"
	_check(not Layout.new(Vector2i.ZERO, "", broken).error.is_empty(), "A lane that is not a number is rejected")
	var editor := Editor.new(Line.new(Layout.new(Vector2i.ZERO, "", {}, true)))
	_check(editor.reset_default().is_empty() and editor.line.layout.legacy, "Default on an original-plan instance restores the original positions")


func _layout_files() -> void:
	var line := Line.new()
	line.enable_erp(false)
	var editor := Editor.new(line)
	var path := "user://floor-plan-test-%d.json" % OS.get_process_id()
	_check(editor.save(path).is_empty(), "Save the layout file")
	var payload: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(payload.get("plan") == "zones-v1", "The layout file names its floor plan")
	_check(Editor.new(Line.new()).load_layout(path).is_empty(), "It loads on the same plan")
	payload.erase("plan")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(payload))
	file.close()
	var message := Editor.new(Line.new()).load_layout(path)
	_check("different floor plan" in message, "A file from the original plan is not applied: " + message)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: " + message)
