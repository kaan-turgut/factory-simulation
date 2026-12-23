extends SceneTree
## Shared semi-finished store (SFG-WH): kg capacity, carts that wait at their machine when it is full,
## the "Waiting for SFG space" delay, and the larger SFG area for old saves.

const API = preload("res://agent/agent_api.gd")
const Layout = preload("res://layout/factory_layout.gd")
const Line = preload("res://simulation/production_line.gd")
const Catalog = preload("res://erp/catalog.gd")
const Master = preload("res://erp/master_files.gd")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_master_data()
	_blocking()
	_over_capacity()
	_layout_upgrade()
	_tray_handling()
	print("SFG capacity: %d checks, %d failures." % [_checks, _failures])
	quit(int(_failures > 0))


func _call(api: API, cmd: String, args: Dictionary = {}) -> Dictionary:
	return api.handle({"cmd": cmd, "args": args})


func _master_data() -> void:
	var catalog := Catalog.new()
	_check(catalog.error.is_empty(), "Catalog loads: " + catalog.error)
	_check(is_equal_approx(catalog.sfg_capacity(), 2000.0), "SFG-WH holds 2000 kg")
	catalog.storage_capacity.erase("SFG-WH")
	_check(is_inf(catalog.sfg_capacity()), "Without a setting the store is unlimited")
	var fresh := Catalog.new()
	catalog.backfill_storage(fresh.materials, fresh.storage_capacity)
	_check(is_equal_approx(catalog.sfg_capacity(), 2000.0), "Saves without the setting gain it on load")


func _blocking() -> void:
	var api := API.new()
	var book = api.line.erp
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 50.0
	_call(api, "create_demand", {"code": "FG-1002", "boxes": 24, "due": 600})
	_call(api, "run_mrp")
	_check(_call(api, "convert_all").failed.is_empty(), "Plan converts")
	_call(api, "set_auto_release", {"enabled": true})
	var peak := 0.0
	var waited := false
	for step in 120:
		_call(api, "advance", {"seconds": 60})
		peak = maxf(peak, book.sfg_used())
		for order in book.orders.values():
			waited = waited or order.get("delay", "") == Line.SFG_FULL
		if waited and step > 30:
			break
	# New material stops at the limit; stages that transform SFG stock may return about one cart over it.
	_check(peak <= 50.0 + 50.0, "SFG stock stays within one cart of the capacity (peak %.1f kg)" % peak)
	_check(waited, "An order reports it is waiting for SFG space")
	_check(_call(api, "status").sfg_warehouse.capacity_kg == 50.0, "Agent status reports the capacity")
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 2000.0
	var met := false
	for step in 300:
		_call(api, "advance", {"seconds": 120})
		met = _call(api, "demands").demands[0].met
		if met:
			break
	_check(met, "With room again the blocked stages finish the demand")
	_check(api.line.sfg_waiting.is_empty(), "No cart waits for space once the store has room")


## A store already over capacity (a lowered limit) must not freeze stages that draw from it: the
## filling line takes sheets and cream out of SFG and returns cut fingers, so it is never held back.
func _over_capacity() -> void:
	var api := API.new()
	var book = api.line.erp
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 100.0
	book._post("BAKED-01", 400.0, "", "SFG-WH", "Opening", "", "Over-capacity test stock")
	book._post("CREAM-VAN", 200.0, "", "SFG-WH", "Opening", "", "Over-capacity test stock")
	var created := _call(api, "create_order", {"code": "CUT-VAN", "quantity": 150})
	_check(created.error.is_empty(), "Filling order created: " + str(created.error))
	_check(_call(api, "release", {"id": created.order.id}).ok, "Filling order releases")
	var order: Dictionary = book.orders[created.order.id]
	var held := false
	for step in 120:
		_call(api, "advance", {"seconds": 60})
		held = held or order.get("delay", "") == Line.SFG_FULL
		if order.status == "Completed":
			break
	_check(not held, "The filling line is never held back by a full store")
	_check(order.status == "Completed", "Filling finishes although the store started over capacity")
	_check(book.stock("CUT-VAN", "SFG-WH") >= 149.0, "Cut fingers went back into SFG")


func _layout_upgrade() -> void:
	_check(Layout.new().objects[&"SFGWarehouse"].size == Vector2i(25, 26), "The zoned plan's SFG store fills its room (25 x 26 m)")
	# Saves with the old 7 x 3 m rack predate the zoned plan: they are on the aisle plan.
	var fresh := Layout.new(Vector2i.ZERO, "", {}, false, "aisle-v1")
	_check(fresh.error.is_empty() and fresh.validate().is_empty(), "Default plan with the SFG area validates")
	var area: Vector2i = fresh.objects[&"SFGWarehouse"].size
	_check(area == Vector2i(13, 10), "Default SFG area is 13 x 10 m")
	var data: Dictionary = Master.read("factory_layout_aisle").data
	var old := _with_old_rack(data.duplicate(true))
	var upgraded := Layout.new(Vector2i.ZERO, "", old)
	_check(upgraded.error.is_empty() and upgraded.objects[&"SFGWarehouse"].size == area, "An old save gains the larger SFG area")
	_check(upgraded.port(&"SFGWarehouse", &"stock_dock").is_equal_approx(fresh.port(&"SFGWarehouse", &"stock_dock")),
		"The dock stays where it was")
	_check(upgraded.validate().is_empty(), "The upgraded save validates: " + upgraded.validate())
	var crowded := _with_old_rack(data.duplicate(true))
	for row in crowded.objects:
		if row.id == "Cutter":
			row.cell = [41, 6]
	var kept := Layout.new(Vector2i.ZERO, "", crowded)
	_check(kept.error.is_empty() and kept.objects[&"SFGWarehouse"].size == Vector2i(7, 3),
		"A save with equipment in the way keeps the original rack")


func _with_old_rack(data: Dictionary) -> Dictionary:
	for row in data.objects:
		if row.id == "SFGWarehouse":
			row.cell = [40, 11]
			row.size = [7, 3]
			row.height = 2.0
			row.ports = {"stock_dock": [0, 0, -2.15]}
	return data


## Carts at the SFG dock are handled tray by tray: the worker walks into the store and back, so the
## time grows with the load, and the view sees him at the shelf with trays in hand mid-job.
func _tray_handling() -> void:
	var api := API.new()
	var line: Line = api.line
	var cart: Line.Cart = line.carts[0]
	cart.position = line.layout.port(&"SFGWarehouse", &"stock_dock")
	var full := cart.stock.capacity
	var empty := line.sfg_handling_seconds(cart, 0.0)
	var part := line.sfg_handling_seconds(cart, full / line.erp.catalog.logistics.sfg_store.trays_per_cart)
	var whole := line.sfg_handling_seconds(cart, full)
	_check(empty < part and part < whole, "Handling time grows with the trays moved (%.1f / %.1f / %.1f s)" % [empty, part, whole])
	_check(whole > 20.0 and whole < 90.0, "A full cart takes a realistic time at the dock (%.1f s)" % whole)
	var shelf := line.sfg_shelf_point(cart, 0)
	var store := Vector2(line.layout.objects[&"SFGWarehouse"].size)
	var area: Rect2 = Rect2(line.layout.center(&"SFGWarehouse").x - store.x * 0.5, line.layout.center(&"SFGWarehouse").z - store.y * 0.5, store.x, store.y)
	_check(cart.position.distance_to(shelf) <= Line.SFG_SHELF_MAX_REACH + 2.0, "A large store keeps the shelf face near the dock")
	_check(area.has_point(Vector2(shelf.x, shelf.z)), "The shelf face is inside the store")
	for loading in [true, false]:
		var steps := line.sfg_handling_steps(cart, full, loading)
		_check((steps[0][2] as Vector3).is_equal_approx(cart.position) and (steps[-1][3] as Vector3).is_equal_approx(cart.position),
			"Handling starts and ends at the cart")
		var trays := 0
		for step: Array in steps:
			if step[0] == "pick":
				trays += int(step[4])
		_check(trays == line.erp.catalog.logistics.sfg_store.trays_per_cart, "Every tray of a full cart is carried once")
	# Mid-job pose, from the line's own job bookkeeping.
	var worker: Line.Operator = line.floor_crew[0]
	var job := Line.FloorJob.new(Line.JobKind.SFG_UNLOAD, cart, cart.site, cart.position, "Receive")
	job.amount = full
	job.duration = whole
	line.floor_assignments[worker.id] = job
	worker.work(whole, Line.Operator.State.UNLOADING)
	var far := 0.0
	var held := false
	var moved := 0.0
	var t := 0.0
	while t < whole:
		worker.remaining = whole - t
		var pose := line.sfg_handling_pose(worker)
		far = maxf(far, (pose.position as Vector3).distance_to(cart.position))
		held = held or int(pose.in_hand) > 0
		_check(pose.moved_kg >= moved - 0.001, "Trays moved never go back")
		moved = pose.moved_kg
		t += 0.5
	_check(far > 4.0, "The worker walks into the store (%.1f m from the cart)" % far)
	_check(held, "The worker is seen carrying trays")
	_check(is_equal_approx(moved, full), "All trays have left the cart by the end")
	line.floor_assignments.erase(worker.id)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: " + label)
