extends SceneTree
## The wafer process from batter to pallets: inline lines, pipe tanks, yields, mass balance,
## determinism across a save, and refusal of saves from the old process.
## Run with godot --headless --path . --script res://tests/wafer_line_test.gd

const API = preload("res://agent/agent_api.gd")
const Line = preload("res://simulation/production_line.gd")
const Save = preload("res://erp/save_game.gd")
const Cell = preload("res://simulation/production_cell.gd")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_master_data()
	_full_chain()
	_tank_limit()
	_crate_outfeed()
	_pan_outfeed()
	_save_and_resume()
	_old_saves()
	print("Wafer line: %d checks, %d failures." % [_checks, _failures])
	quit(1 if _failures else 0)


func _master_data() -> void:
	var line := Line.new()
	line.enable_erp()
	_check(line.validation_error.is_empty(), "The new wafer process loads and binds: " + line.validation_error)
	var catalog = line.erp.catalog
	for code in ["DOUGH-01", "RAW-01", "BLOCK-VAN", "COOLED-1001"]:
		_check(not catalog.materials.has(code), "%s is gone" % code)
	for id in ["WC-EXT-01", "WC-OVN-01", "WC-COT-01", "WC-SPR-01", "WC-CUT-01", "WC-CLG-01", "WC-MIX-01"]:
		_check(not catalog.work_centers.has(id), "%s is gone" % id)
	_check(catalog.materials["BATTER-01"].location == "BATTER-TANK", "Batter is held in the batter tank")
	_check(catalog.materials["TEMPERED-1001"].location == "COAT-TANK", "Tempered coating is held in the coating tanks")
	_check(catalog.boms["COATED-1001"].parts.any(func(part: Dictionary) -> bool: return part.code == "CUT-CLS"),
		"Classic wafers are filled with cocoa cream before coating")
	for id in ["BatterMixer", "BakingLine01", "BakingLine02", "FillingLine", "CoatingKitchen", "CoatingLine01", "CoatingLine02"]:
		_check(line.cell_machines.has(StringName(id)), "%s runs as a cell" % id)
	for id in ["Platform", "Hopper", "Extruder", "Oven", "Oven02", "Coater", "Coater02", "Spreader", "Cutter", "CoolingTunnel"]:
		_check(not line.layout.objects.has(StringName(id)), "%s is off the floor plan" % id)
	var bake: Dictionary = catalog.standards["STD-BAKED-01-WC-WBL-01"]
	_check(bake.model == "line" and bake.yield_factor == 0.5, "Baking is an inline line that loses half the batter mass as water")


## MRP, conversion and auto-release run four products from batter to stored pallets.
func _full_chain() -> void:
	var api := _api()
	var line: Line = api.line
	for row in [["FG-1001", 4], ["FG-2001", 4], ["FG-2004", 2], ["FG-2005", 2]]:
		api.handle({"cmd": "create_demand", "args": {"code": row[0], "boxes": row[1], "due": 7200.0}})
	api.handle({"cmd": "run_mrp"})
	var converted := api.handle({"cmd": "convert_all", "args": {}})
	_check(converted.get("failures", []).is_empty(), "Every proposal converts")
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	var carried := {}
	var piped_seen := false
	for step in 48:
		api.handle({"cmd": "advance", "args": {"seconds": 900.0}})
		for cart in line.carts:
			if not cart.material.is_empty():
				carried[cart.material] = true
		for run in line.runs.values():
			if run.has("cell") and not run.cell.piped.is_empty():
				piped_seen = true
		if _open(line) == 0:
			break
	_check(_open(line) == 0, "Every order completes (%d open)" % _open(line))
	var stages := {}
	for order in line.erp.orders.values():
		stages[order.stage] = true
	for stage in ["batter", "bake", "cream", "fill", "temper", "coat", "pack"]:
		_check(stages.has(stage), "The chain includes a %s order" % stage)
	_check(piped_seen, "Tank inputs are pumped into the lines")
	_check(not carried.has("BATTER-01") and not carried.has("TEMPERED-1001") and not carried.has("TEMPERED-1002"),
		"No cart ever carries batter or tempered coating")
	var boxes := 0
	for pallet in line.warehouse:
		if pallet != null:
			boxes += pallet.boxes
	_check(boxes == 12, "All twelve cartons reach the FG warehouse (%d)" % boxes)
	_check(line.erp.stock("BATTER-01", "BATTER-TANK") >= 0.0 and line.erp.tank_room("BATTER-TANK") <= 600.0,
		"The batter tank stays within its capacity")
	# Mass balance: purchased food consumed = what is on site + scrap (water, trim) + shipped.
	var consumed := 0.0
	for order in line.erp.orders.values():
		for code in order.consumed:
			var item: Dictionary = line.erp.catalog.materials[code]
			if item.unit == "kg" and item.procurement == "External":
				consumed += float(order.consumed[code])
	_near(consumed, line.material_on_site() + line.scrapped_kg + line.dispatched_kg, 0.05, "Food mass is conserved")
	var water := 0.0
	var trim := 0.0
	for order in line.erp.orders.values():
		if order.stage == "bake":
			water += order.scrapped
		elif order.stage == "fill":
			trim += order.scrapped
	_check(water > 0.0 and trim > 0.0 and is_equal_approx(water + trim, line.scrapped_kg),
		"Scrap is baking water plus cutting trim (%.1f + %.1f kg)" % [water, trim])


## A batter order bigger than the tank fills it, then the mixer waits for room.
func _tank_limit() -> void:
	var api := _api()
	var line: Line = api.line
	var created := api.handle({"cmd": "create_order", "args": {"code": "BATTER-01", "quantity": 900.0, "start": 0.0}})
	_check(created.ok, "A large batter order is created: " + String(created.get("error", "")))
	var id := String(created.get("order", {}).get("id", ""))
	var released := api.handle({"cmd": "release", "args": {"id": id}})
	_check(released.ok, "It releases: " + String(released.get("error", "")))
	api.handle({"cmd": "advance", "args": {"seconds": 3600.0}})
	_near(line.erp.stock("BATTER-01", "BATTER-TANK"), 600.0, 0.01, "The tank holds its 600 kg and no more")
	var cell: Cell = line.active_cell(&"BatterMixer")
	_check(cell != null and cell.state == "Waiting for tank space", "The mixer waits for tank space")
	_check(line.erp.orders[id].delay == "Waiting for tank space", "The order shows why it waits")


## The filling line's four packers put cut fingers into 7.5 kg crates. Full crates go onto stacks of
## 24; a cart is called at 80 % and takes six whole crates; with the stacks full and every packer's
## crate full the line stops, and it starts again when a cart makes room.
func _crate_outfeed() -> void:
	var api := _api()
	var line: Line = api.line
	api.handle({"cmd": "create_demand", "args": {"code": "FG-2004", "boxes": 70, "due": 14400.0}})
	api.handle({"cmd": "run_mrp"})
	api.handle({"cmd": "convert_all", "args": {}})
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	var cell: Cell = null
	for step in 4000:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		cell = line.active_cell(&"FillingLine")
		if cell != null and cell.produced > 20.0:
			break
	_check(cell != null and cell.crated() and cell.crate_capacity() == 24 and cell.packers == 4 and is_equal_approx(cell.crate_kg, 7.5),
		"The filling line packs into 7.5 kg crates with four packers and room for 24 filled crates")
	if cell == null:
		return
	# No cart comes while the stacks are below 80 %: let them fill completely.
	cell.collect_at = 2.0
	var stopped := false
	for step in 600:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		if cell.blocked():
			stopped = true
			break
	_check(stopped and cell.crates() == 24 and is_equal_approx(cell.packing, 30.0), "With 24 crates stacked the packers fill their own crates, then the line stops (%d crates, %.1f kg open)" % [cell.crates(), cell.packing])
	_check(cell.state == "Stopped: crate stacks full" and cell.machine.state == cell.Machine.State.BLOCKED, "The line reports why it stopped")
	var fed := cell.fed
	api.handle({"cmd": "advance", "args": {"seconds": 300.0}})
	_check(is_equal_approx(cell.fed, fed), "Nothing enters a stopped line")
	cell.collect_at = 0.8
	var run: Dictionary = {}
	var target := 0.0
	for id in line.runs:
		if line.runs[id].get("cell") == cell:
			run = line.runs[id]
			target = line.erp.orders[id].recipe.target
	var calls: Array = []
	var loads: Array = []
	var biggest := 0.0
	var open_max := 0.0
	var cart = null
	var counted := false
	for step in 4000:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		if line.active_cell(&"FillingLine") != cell:
			break
		if run.outbound != cart:
			cart = run.outbound
			counted = false
			if cart != null:
				calls.append([cell.output.quantity, cell.produced + 0.01 >= target])
		if cart != null and not counted and cart.stock.quantity > 0.0:
			counted = true
			loads.append(cart.stock.quantity)
		biggest = maxf(biggest, cell.output.quantity)
		open_max = maxf(open_max, cell.packing)
	var regular := calls.filter(func(row: Array) -> bool: return not row[1])
	_check(regular.size() >= 3 and regular.all(func(row: Array) -> bool: return row[0] + 0.01 >= 144.0),
		"A cart is called only once the stacks reach 80 %% (%s)" % str(regular.slice(0, 4)))
	_check(loads.size() >= 3 and loads.slice(0, regular.size()).all(func(kg: float) -> bool: return is_equal_approx(kg, 45.0)),
		"Each cart takes six whole crates (%s)" % str(loads.slice(0, 5)))
	_check(biggest <= 180.0 + 0.01 and open_max <= 30.0 + 0.01, "The stacks never exceed 24 crates nor the open crates four")
	for step in 1500:
		if _open(line) == 0:
			break
		api.handle({"cmd": "advance", "args": {"seconds": 60.0}})
	_check(_open(line) == 0, "The order chain still completes (%d open)" % _open(line))


## The coating lines pack the same way: four packers lay the bars in 7.5 kg pans, which go into two
## rack trolleys of eight; the line stops when both are full and calls a cart at 13 pans.
func _pan_outfeed() -> void:
	var api := _api()
	var line: Line = api.line
	for id: StringName in [&"CoatingLine01", &"CoatingLine02"]:
		var center: Dictionary = line.erp.catalog.center_at(id)
		_check(center.get("technical", {}).get("container") == "pan" and int(center.technical.get("packers", 0)) == 4,
			"%s has four packers filling pans" % id)
	api.handle({"cmd": "create_demand", "args": {"code": "FG-1001", "boxes": 40, "due": 14400.0}})
	api.handle({"cmd": "run_mrp"})
	api.handle({"cmd": "convert_all", "args": {}})
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	var cell: Cell = null
	var equipment := &""
	for step in 4000:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		for id: StringName in [&"CoatingLine01", &"CoatingLine02"]:
			var active := line.active_cell(id)
			if active != null and active.produced > 10.0:
				cell = active
				equipment = id
		if cell != null:
			break
	_check(cell != null and cell.crated() and cell.container == "pan" and cell.crate_capacity() == 16 and cell.packers == 4
		and is_equal_approx(cell.crate_kg, 7.5), "A coating line packs into 7.5 kg pans with four packers and room for 16 pans")
	if cell == null:
		return
	cell.collect_at = 2.0
	var stopped := false
	for step in 600:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		if cell.blocked():
			stopped = true
			break
	_check(stopped and cell.crates() == 16 and is_equal_approx(cell.packing, 30.0),
		"With both trolleys full the packers fill their own pans, then the line stops (%d pans, %.1f kg open)" % [cell.crates(), cell.packing])
	_check(cell.state == "Stopped: pan trolleys full" and cell.machine.state == cell.Machine.State.BLOCKED, "The coating line reports why it stopped")
	cell.collect_at = 0.8
	var run: Dictionary = {}
	for id in line.runs:
		if line.runs[id].get("cell") == cell:
			run = line.runs[id]
	var calls: Array = []
	var cart = null
	for step in 4000:
		api.handle({"cmd": "advance", "args": {"seconds": 10.0}})
		if line.active_cell(equipment) != cell:
			break
		if run.outbound != cart:
			cart = run.outbound
			if cart != null:
				calls.append(cell.output.quantity)
	_check(not calls.is_empty() and calls[0] + 0.01 >= 96.0, "The first cart is called at 13 pans (%s)" % str(calls.slice(0, 4)))
	for step in 1500:
		if _open(line) == 0:
			break
		api.handle({"cmd": "advance", "args": {"seconds": 60.0}})
	_check(_open(line) == 0, "The coated order chain completes (%d open)" % _open(line))


## Saving halfway and continuing ends exactly where the uninterrupted run ends.
func _save_and_resume() -> void:
	var first := _api()
	var second := _api()
	for api in [first, second]:
		api.handle({"cmd": "create_demand", "args": {"code": "FG-1002", "boxes": 3, "due": 5400.0}})
		api.handle({"cmd": "run_mrp"})
		api.handle({"cmd": "convert_all", "args": {}})
		api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
		api.handle({"cmd": "advance", "args": {"seconds": 4200.0}})
	_check(not first.line.runs.is_empty(), "Production is under way when the save is taken")
	var data := Save.snapshot(second.line)
	var restored := Save.restore(data)
	_check(restored.error.is_empty(), "The save restores: " + String(restored.get("error", "")))
	if not restored.error.is_empty():
		return
	var resumed: Line = restored.line
	resumed.set_playing(true)
	resumed.multiplier = 1
	for step in 40:
		first.handle({"cmd": "advance", "args": {"seconds": 300.0}})
		resumed.advance(300.0)
	_near(resumed.warehouse_mass(), first.line.warehouse_mass(), 0.001, "Stored pallets match the uninterrupted run")
	_near(resumed.scrapped_kg, first.line.scrapped_kg, 0.001, "Scrap matches the uninterrupted run")
	_check(resumed.elapsed_ticks == first.line.elapsed_ticks, "Both runs reach the same tick")
	_check(resumed.warehouse_count() > 0, "The resumed run finishes pallets")


func _old_saves() -> void:
	var result := Save.restore({"version": 10})
	_check(result.error == Save.OUTDATED, "Saves from the old wafer process are refused with a clear message")


func _api() -> API:
	var api := API.new()
	api.line.erp.supply_risk.enabled = false
	return api


func _open(line: Line) -> int:
	return line.erp.orders.values().filter(func(order: Dictionary) -> bool:
		return order.status in ["Created", "Released", "In Progress"]).size()


func _near(actual: float, expected: float, tolerance: float, message: String) -> void:
	_check(absf(actual - expected) <= tolerance, "%s (%.4f vs %.4f)" % [message, actual, expected])


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)
		print("FAIL: " + message)
