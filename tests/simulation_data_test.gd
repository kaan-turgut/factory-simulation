extends SceneTree
## Run with: godot --headless --path . --script res://tests/simulation_data_test.gd
## logistics.json, supply_risk.json and the start hour drive new runs, bad values name the file and
## field, and saved instances keep the values they started with.

const Line = preload("res://simulation/production_line.gd")
const Logistics = Line.Logistics
const Clock = Line.Clock
const Master = preload("res://erp/master_files.gd")
const Save = preload("res://erp/save_game.gd")

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_edits_apply()
	_bad_values()
	_saves_keep_values()
	print("Simulation data: %d checks, %d failures." % [_checks, _failures])
	quit(int(_failures > 0))


## Starts a line as if the file `name` had been edited, then puts the shipped data back.
func _line_with(name: String, edit: Callable) -> Line:
	var original: Dictionary = Master.read(name)
	var edited: Dictionary = original.duplicate(true)
	edit.call(edited.data)
	Master._cache[name] = edited
	var line := Line.new()
	line.enable_erp()
	Master._cache[name] = original
	return line


func _edits_apply() -> void:
	var shipped := Line.new()
	shipped.enable_erp()
	var cart: Line.Cart = shipped.carts[0]
	cart.position = shipped.layout.port(&"SFGWarehouse", &"stock_dock")
	var load := cart.stock.capacity
	var line := _line_with("logistics", func(data: Dictionary) -> void:
		data.sfg_store.pick_seconds = 10.0
		data.forklift.seconds_per_level = 4.0
		data.workers.cart_slowdown_per_kg = 0.0
		data.material_handler.walking_speed = 2.0)
	_check(line.validation_error.is_empty(), "Edited logistics load")
	_check(line.sfg_handling_seconds(cart, load) > shipped.sfg_handling_seconds(cart, load) + 20.0, "Slower picking lengthens SFG handling")
	var top := line.warehouse.size() - 1
	_check(is_equal_approx(line.storage_handling_seconds(top) - line.storage_handling_seconds(0), 4.0 * line.layout.warehouse_level(top)),
		"Forklift time per level comes from the file")
	_check(Logistics.cart_pace(line.erp.catalog.logistics, 100.0) == 1.0, "Cart slowdown can be switched off")
	var handler := line.erp.material_handler
	var away: Array[Vector3] = [handler.position + Vector3(50, 0, 0)]
	handler.travel(away, Line.Operator.State.WALKING, "Walk", "Away")
	line.erp.supply_tick(line.layout, 1.0, [])
	_check(is_equal_approx(handler.position.distance_to(handler.previous_position), 2.0), "The material handler walks at the edited speed")
	line = _line_with("supply_risk", func(data: Dictionary) -> void:
		data.probability = 1.0
		data.seed = 5)
	_check(line.erp.supply_risk.probability == 1.0 and line.erp.supply_risk.seed is int and line.erp.supply_risk.seed == 5,
		"Supplier delays come from the file")
	line = _line_with("simulation_defaults", func(data: Dictionary) -> void: data.start_hour = 6.5)
	_check(line.erp.date(0.0) == "D1 06:30:00", "A new run starts at the edited hour")


func _bad_values() -> void:
	var cases := [
		["logistics", func(data: Dictionary) -> void: data.carts.handling_seconds = "fast", "logistics.json [carts].handling_seconds"],
		["logistics", func(data: Dictionary) -> void: data.sfg_store.trays_per_trip = 0, "logistics.json [sfg_store].trays_per_trip"],
		["logistics", func(data: Dictionary) -> void: data.forklift.hadling_seconds = 2, "logistics.json [forklift].hadling_seconds"],
		["logistics", func(data: Dictionary) -> void: data.erase("workers"), "logistics.json [workers]"],
		["supply_risk", func(data: Dictionary) -> void: data.probability = 25, "supply_risk.json"],
		["supply_risk", func(data: Dictionary) -> void: data.erase("seed"), "supply_risk.json [seed]"],
		["simulation_defaults", func(data: Dictionary) -> void: data.start_hour = 25, "simulation_defaults.json [start_hour]"],
		["scheduling", func(data: Dictionary) -> void: data.reschedule_tolerance_seconds = -1, "scheduling.json: reschedule_tolerance_seconds"],
	]
	for case in cases:
		var line := _line_with(case[0], case[1])
		_check(line.validation_error.begins_with(case[2]), "Refused with its location: %s (%s)" % [case[2], line.validation_error])


func _saves_keep_values() -> void:
	var line := _line_with("logistics", func(data: Dictionary) -> void: data.carts.handling_seconds = 9)
	Clock.start_hour = 6.0
	var data := Save.snapshot(line)
	Clock.start_hour = 8.0
	var restored := Save.restore(data)
	_check(restored.error.is_empty() and restored.line.erp.catalog.logistics.carts.handling_seconds == 9.0, "A save keeps its logistics")
	_check(Clock.start_hour == 6.0, "A save keeps its start hour")
	data.erase("start_hour")
	data.catalog.erase("logistics")
	data.catalog.scheduling.erase("reschedule_tolerance_seconds")
	restored = Save.restore(data)
	_check(restored.error.is_empty() and restored.line.erp.catalog.logistics.carts.handling_seconds == 3.0 and Clock.start_hour == 8.0,
		"Saves from before these files take the current logistics and start at 08:00")


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAILED: " + description)
