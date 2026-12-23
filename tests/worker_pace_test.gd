extends SceneTree
## Run with: godot --headless --path . --script res://tests/worker_pace_test.gd
## Crew walking speeds are realistic and drop with the load being carried, pushed or pulled.

const Line = preload("res://simulation/production_line.gd")
const Operator = Line.Operator
const Logistics = Line.Logistics
const API = preload("res://agent/agent_api.gd")
const Save = preload("res://erp/save_game.gd")
const STEP := Line.STEP_SECONDS

var _failures := 0


func _initialize() -> void:
	_pace_functions()
	_defaults()
	_speeds_in_a_running_order()
	_old_saves()
	print("Worker pace: %d failures." % _failures)
	quit(int(_failures > 0))


func _pace_functions() -> void:
	var rules: Dictionary = Logistics.load_values().data
	_check(is_equal_approx(Logistics.carry_pace(rules, 0.0), 1.0), "No load, no slowdown")
	_check(is_equal_approx(Logistics.carry_pace(rules, 25.0), 0.8), "A 25 kg sack in both arms costs 20% of the pace")
	_check(Logistics.cart_pace(rules, 0.0) < 1.0, "Even an empty cart is slower than walking")
	_check(Logistics.cart_pace(rules, 0.0) > Logistics.cart_pace(rules, 65.0), "A loaded cart is slower than an empty one")
	_check(Logistics.cart_pace(rules, 1000.0) >= rules.workers.slowest_loaded_pace, "The slowdown has a floor")
	_check(Logistics.jack_pace(rules, 500.0) < Logistics.jack_pace(rules, 0.0), "A loaded pallet jack is slower than an empty one")
	_check(Logistics.jack_pace(rules, 5000.0) >= rules.material_handler.slowest_loaded_pace, "The pallet jack slowdown has a floor")


func _defaults() -> void:
	var line := Line.new()
	line.enable_erp()
	var walking: float = line.settings[&"floor_speed"]
	_check(walking >= 1.2 and walking <= 1.6, "Floor crew walk at a normal pace (%.2f m/s)" % walking)


## Every step is checked against the pace its situation allows. A step on which the state changed
## belongs to the previous state, so it is skipped.
func _speeds_in_a_running_order() -> void:
	var api := API.new()
	var line: Line = api.line
	var book = line.erp
	api.handle({"cmd": "create_demand", "args": {"code": "FG-1001", "boxes": 16, "due": 600}})
	api.handle({"cmd": "run_mrp", "args": {}})
	api.handle({"cmd": "convert_all", "args": {}})
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	line.set_playing(true)
	var floor_speed: float = line.settings[&"floor_speed"]
	var last := {}
	var top_walking := 0.0
	var top_empty_cart := 0.0
	var top_loaded_cart := 0.0
	var top_jack_loaded := 0.0
	var top_jack_empty := 0.0
	var wrong := []
	for tick in 40000:
		line.advance(STEP)
		for worker in line.floor_crew:
			var before = last.get(worker.id, -1)
			last[worker.id] = worker.state
			var speed := worker.position.distance_to(worker.previous_position) / STEP
			if before != worker.state or speed <= 0.001:
				continue
			if worker.state == Operator.State.WALKING and worker in line.floor_crew:
				top_walking = maxf(top_walking, speed)
				if speed > floor_speed + 1e-3:
					wrong.append("walking %.2f" % speed)
			elif worker.state == Operator.State.PUSHING and line.floor_assignments.has(worker.id):
				var load: float = line.floor_assignments[worker.id].cart.stock.quantity
				var allowed := floor_speed * Logistics.cart_pace(book.catalog.logistics, load)
				if speed > allowed + 1e-3:
					wrong.append("pushing %.2f > %.2f" % [speed, allowed])
				if load > 40.0:
					top_loaded_cart = maxf(top_loaded_cart, speed)
				else:
					top_empty_cart = maxf(top_empty_cart, speed)
		var handler = book.material_handler
		var handler_before = last.get(&"handler", -1)
		last[&"handler"] = handler.state
		if handler.state == Operator.State.MOVING_PALLET_JACK and handler_before == handler.state:
			var speed: float = handler.position.distance_to(handler.previous_position) / STEP
			if speed > 0.001:
				if int(book.shipment.get("phase", -1)) >= 1:
					top_jack_loaded = maxf(top_jack_loaded, speed)
				else:
					top_jack_empty = maxf(top_jack_empty, speed)
		if book.orders.values().all(func(order: Dictionary) -> bool: return order.status == "Completed"):
			break
	_check(wrong.is_empty(), "No step is faster than its load allows: " + ", ".join(wrong.slice(0, 4)))
	_check(top_walking > 0.0 and top_walking <= floor_speed + 1e-3, "Floor crew walk at their set speed (%.2f)" % top_walking)
	_check(top_loaded_cart > 0.0 and top_loaded_cart < top_walking - 0.2 and top_loaded_cart < 1.1,
		"A loaded cart moves at about a metre a second (%.2f vs %.2f walking)" % [top_loaded_cart, top_walking])
	_check(top_empty_cart == 0.0 or top_empty_cart < top_walking, "An empty cart is slower than walking too")
	_check(top_jack_loaded > 0.0 and top_jack_empty > 0.0 and top_jack_loaded < top_jack_empty - 0.05,
		"A loaded pallet jack is slower than an empty one (%.2f vs %.2f)" % [top_jack_loaded, top_jack_empty])
	_check(top_jack_empty <= 1.4 + 1e-3, "The material handler walks at a normal pace (%.2f)" % top_jack_empty)


func _old_saves() -> void:
	var line := Line.new()
	line.enable_erp()
	line.settings[&"floor_speed"] = 2.4
	var restored := Save.restore(Save.snapshot(line).duplicate(true))
	_check(restored.error.is_empty() and is_equal_approx(restored.line.settings[&"floor_speed"], 2.4),
		"A save keeps the crew speed the owner set")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
