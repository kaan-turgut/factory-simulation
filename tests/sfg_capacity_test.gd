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
	_layout_upgrade()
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
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 120.0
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
	_check(peak <= 120.0 + 0.01, "SFG stock never exceeds the capacity (peak %.1f kg)" % peak)
	_check(waited, "An order reports it is waiting for SFG space")
	_check(_call(api, "status").sfg_warehouse.capacity_kg == 120.0, "Agent status reports the capacity")
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 2000.0
	var met := false
	for step in 300:
		_call(api, "advance", {"seconds": 120})
		met = _call(api, "demands").demands[0].met
		if met:
			break
	_check(met, "With room again the blocked stages finish the demand")
	_check(api.line.sfg_waiting.is_empty(), "No cart waits for space once the store has room")


func _layout_upgrade() -> void:
	var fresh := Layout.new()
	_check(fresh.error.is_empty() and fresh.validate().is_empty(), "Default plan with the SFG area validates")
	var area: Vector2i = fresh.objects[&"SFGWarehouse"].size
	_check(area == Vector2i(13, 10), "Default SFG area is 13 x 10 m")
	var data: Dictionary = Master.read("factory_layout").data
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


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: " + label)
