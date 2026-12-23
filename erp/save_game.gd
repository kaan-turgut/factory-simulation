extends RefCounted
## Versioned native snapshot. Restores authoritative quantities and in-flight jobs without replay.
##
## Version 11 is the rebuilt wafer process (batter mixer, baking, filling and coating lines). Saves
## from older versions describe machines and stages that no longer exist and are refused.

const Line = preload("res://simulation/production_line.gd")
const Clock = preload("res://erp/clock.gd")
## Legacy single-slot save path, kept so the opening page can still find and import it.
const PATH := "user://chocolate-works-erp.save"
const VERSION := 11
const OUTDATED := "This simulation instance was made with an older version of the factory and can no longer be opened. Delete it from the opening page and start a new one."
const LINE_FIELDS := ["elapsed_ticks", "multiplier", "layout_file_stamp", "ingredients_taken", "dispatched_kg",
	"dispatched_pallets", "boxes_completed", "forklift_deliveries", "operating_factors", "machine_speed", "speed_update", "fixed_factors", "resource_last", "scrapped_kg",
	"warehouse_reserved_slot", "box_progress", "box_target", "pack_last_recipe", "_pending_seconds", "_cart_route_owner",
	"_lift_phase", "_lift_pickup_slot"]
const ACTOR_FIELDS := ["id", "title", "position", "previous_position", "heading", "state", "task",
	"destination", "remaining", "cargo_kg", "reserved_kg", "_route"]
const CART_FIELDS := ["id", "raw", "coated", "site", "home", "position", "previous_position", "heading", "owner", "order_id", "material"]
const PALLET_FIELDS := ["target_boxes", "boxes", "mass", "id", "sku", "order_id", "tint", "sealed"]
const CATALOG_FIELDS := ["materials", "boms", "suppliers", "routings", "work_centers", "production_versions", "locations", "scheduling", "standards", "changeovers", "planning_examples", "storage_capacity", "logistics"]
const MACHINE_FIELDS := ["configured_rate", "actual_rate", "state", "total_output"]
const STOCK_FIELDS := ["capacity", "quantity"]
const ERP_FIELDS := ["balances", "orders", "purchases", "demands", "reservations", "movements",
	"history", "day_output", "pending_events", "now", "sequence", "active_id", "last_product", "pack_id",
	"pack_setup_seconds", "pack_remaining", "shipment", "manual_shipments", "dispatch_queue",
	"_next_sample", "_next_flush", "utilization", "delay_seconds", "planning_conversions", "auto_release",
	"planned_orders", "planned_sequence", "supply_risk"]


static func save(line: Line, path: String = PATH) -> String:
	if line.erp == null:
		return "No simulation instance is open."
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return "Could not open the save location."
	file.store_var(snapshot(line), false)
	file.flush()
	var result := file.get_error()
	file.close()
	if result != OK:
		return "Could not write the save."
	result = DirAccess.rename_absolute(ProjectSettings.globalize_path(path + ".tmp"),
		ProjectSettings.globalize_path(path))
	return "" if result == OK else "Could not replace the previous save."


static func load_line(path: String = PATH) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": "No saved simulation instance found."}
	var data: Variant = file.get_var(false)
	file.close()
	if not data is Dictionary:
		return {"error": "The save is invalid."}
	return restore(data)


static func snapshot(line: Line) -> Dictionary:
	var plan := {}
	for id in line.layout.objects:
		var object := line.layout.objects[id]
		if object.movable:
			plan[id] = [object.cell, object.turns]
	var jobs := {}
	for owner in line.floor_assignments:
		var job := line.floor_assignments[owner]
		jobs[owner] = [job.kind, job.cart.id, job.site, job.point, job.title, job.run, job.material, job.amount, job.duration]
	var data := {
		"version": VERSION, "start_hour": Clock.start_hour, "size": line.layout.grid.size, "plan": plan, "settings": line.settings,
		"layout": line.layout.snapshot(), "execution": _execution(line), "line": _fields(line, LINE_FIELDS),
		"pack_wip": _fields(line.pack_wip, STOCK_FIELDS), "packer": _fields(line.packer, MACHINE_FIELDS),
		"floor": line.floor_crew.map(func(actor): return _fields(actor, ACTOR_FIELDS)),
		"forklift": _fields(line.forklift, ACTOR_FIELDS), "jobs": jobs,
		"carts": line.carts.map(func(cart): return {"body": _fields(cart, CART_FIELDS),
			"stock": _fields(cart.stock, STOCK_FIELDS)}),
		"staged": line.staged_pallets.map(_pallet_snapshot), "warehouse": line.warehouse.map(_pallet_snapshot),
		"load": _pallet_snapshot(line.lift_load), "erp": _fields(line.erp, ERP_FIELDS),
		"catalog": _fields(line.erp.catalog, CATALOG_FIELDS),
		"shuttle": _fields(line.erp.material_handler, ACTOR_FIELDS)
	}
	return data.duplicate(true)


static func restore(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != VERSION:
		return {"error": OUTDATED}
	for key in ["size", "plan", "settings", "layout", "execution", "line", "pack_wip", "packer", "floor", "forklift",
			"jobs", "carts", "staged", "warehouse", "load", "erp", "catalog", "shuttle"]:
		if not data.has(key):
			return {"error": "The save is missing " + key + "."}
	if not data.erp is Dictionary or not data.erp.get("balances") is Dictionary or not data.size is Vector2i \
			or not data.plan is Dictionary or not data.layout is Dictionary or not data.catalog is Dictionary:
		return {"error": "Invalid save structure."}
	for location in data.erp.balances.values():
		for qty in location.values():
			if not is_finite(float(qty)) or float(qty) < 0.0:
				return {"error": "Invalid stock in save."}
	var plan := _restore_layout(data)
	if not plan.error.is_empty():
		return {"error": plan.error}
	var line := Line.new(plan)
	line.enable_erp()
	if not line.validation_error.is_empty():
		return {"error": line.validation_error}
	for key in data.settings:
		if line.settings.has(key):
			line.settings[key] = data.settings[key]
	_set_fields(line, data.line, LINE_FIELDS)
	_set_fields(line.pack_wip, data.pack_wip, STOCK_FIELDS)
	if not is_finite(line.pack_wip.quantity) or line.pack_wip.quantity < 0.0 or line.pack_wip.quantity > line.pack_wip.capacity:
		return {"error": "Invalid packaging WIP balance in save."}
	_set_fields(line.packer, data.packer, MACHINE_FIELDS)
	line.floor_crew.clear()
	for row in data.floor:
		line.floor_crew.append(_actor(row))
	line.forklift = _actor(data.forklift)
	line.carts.clear()
	for row in data.carts:
		var cart := Line.Cart.new(row.body.id, false, row.stock.capacity, row.body.home)
		_set_fields(cart, row.body, CART_FIELDS)
		cart.stock.quantity = row.stock.quantity
		line.carts.append(cart)
	for owner in data.jobs:
		var job: Array = data.jobs[owner]
		var task := Line.FloorJob.new(job[0], line.find_cart(job[1]), job[2], job[3], job[4])
		task.run = job[5]
		task.material = job[6]
		task.amount = job[7]
		task.duration = job[8]
		line.floor_assignments[owner] = task
	line.staged_pallets.assign(data.staged.map(_pallet))
	var slots := plan.warehouse_slot_count()
	if not data.warehouse is Array or data.warehouse.size() > slots:
		return {"error": "Saved pallets exceed the warehouse's physical slot count."}
	line.warehouse.assign(data.warehouse.map(_pallet))
	line.warehouse.resize(slots)
	line.lift_load = _pallet(data.load)
	_set_fields(line.erp.catalog, data.catalog, CATALOG_FIELDS)
	_set_fields(line.erp, data.erp, ERP_FIELDS)
	var handler := _actor(data.shuttle)
	handler.title = Line.ERP.MATERIAL_HANDLER_TITLE
	line.erp.material_handler = handler
	if line.pack_wip.quantity > Line.EPSILON and line.erp.pack_id.is_empty():
		return {"error": "Saved packaging WIP has no production order."}
	var error := _restore_execution(line, data.execution)
	if not error.is_empty():
		return {"error": error}
	line.set_playing(false)
	Clock.start_hour = float(data.get("start_hour", Clock.DEFAULT_START_HOUR))
	return {"error": "", "line": line, "refitted": false}


static func _restore_layout(data: Dictionary) -> Line.Layout:
	var plan := Line.Layout.new(data.size, "", data.layout)
	if not plan.error.is_empty():
		return plan
	for id in data.plan:
		if not plan.objects.has(id) or not plan.objects[id].movable:
			plan.error = "Unknown saved placement."
			return plan
		plan.objects[id] = plan.objects[id].at(data.plan[id][0], data.plan[id][1])
	plan.error = plan.validate()
	return plan


static func _execution(line: Line) -> Dictionary:
	var runs := {}
	for id in line.runs:
		var run: Dictionary = line.runs[id]
		runs[id] = {"setup": run.setup}
		for key in ["intake", "outbound", "pack", "store"]:
			runs[id][key] = run[key].id if run[key] != null else &""
		if run.has("cell"):
			runs[id].cell = run.cell.snapshot()
	return {"runs": runs}


static func _restore_execution(line: Line, data: Dictionary) -> String:
	if not data.get("runs") is Dictionary:
		return "Invalid saved execution data."
	var occupied := {}
	for id in data.runs:
		var order: Dictionary = line.erp.orders.get(id, {})
		if order.is_empty() or not order.has("stage") or not order.get("route", {}).get("operations") is Array \
				or order.route.operations.size() != 1:
			return "Missing saved route for " + id
		var op: Dictionary = order.route.operations[0]
		var equipment := StringName(op.get("equipment", ""))
		var center: Dictionary = line.erp.catalog.work_centers.get(order.get("center", ""), {})
		if center.get("equipment", "") != op.get("equipment") or op.get("type") != order.stage \
				or not line.layout.objects.has(equipment) or not line._equipment_implements(equipment, center) \
				or occupied.has(equipment):
			return "Saved stage has an invalid or duplicate equipment commitment for " + id
		occupied[equipment] = true
		line._begin_stage(order, true)
		var run: Dictionary = line.runs[id]
		var saved: Dictionary = data.runs[id]
		run.setup = saved.setup
		for key in ["intake", "outbound", "pack", "store"]:
			run[key] = line.find_cart(saved.get(key, &""))
		if run.store != null:
			if line.sfg_dock != null:
				return "Saved routes claim the same SFG dock."
			line.sfg_dock = run.store
		if run.has("cell"):
			if not saved.has("cell"):
				return "Saved order is missing its production cell state: " + id
			run.cell.restore(saved.cell)
			if run.pack != null:
				if line.pallet_dock != null:
					return "Saved routes claim the same palletizing dock."
				line.pallet_dock = run.pack
		elif run.pack != null:
			if line.pack_dock != null:
				return "Saved routes claim the same packaging dock."
			line.pack_dock = run.pack
	for id in [line.erp.active_id, line.erp.pack_id]:
		if not id.is_empty() and not line.runs.has(id):
			return "Saved commitment points to missing route " + id
	for task in line.floor_assignments.values():
		if (not task.run.is_empty() and not line.runs.has(task.run)) or task.cart == null:
			return "Saved cart task points to missing route or cart."
	return ""


static func _actor(data: Dictionary) -> Line.Operator:
	var actor := Line.Operator.new(data.id, data.title, data.position)
	_set_fields(actor, data, ACTOR_FIELDS)
	return actor


static func _pallet_snapshot(pallet: Line.Pallet) -> Dictionary:
	return {} if pallet == null else _fields(pallet, PALLET_FIELDS)


static func _pallet(data: Dictionary) -> Line.Pallet:
	if data.is_empty():
		return null
	var pallet := Line.Pallet.new(data.target_boxes)
	_set_fields(pallet, data, PALLET_FIELDS)
	return pallet


static func _fields(object: Object, fields: Array) -> Dictionary:
	var values := {}
	for field in fields:
		values[field] = object.get(field)
	return values


static func _set_fields(object: Object, data: Dictionary, fields: Array) -> void:
	for field in fields:
		if not data.has(field):
			continue
		if object.get(field) is Array:
			object.get(field).assign(data[field])
		else:
			object.set(field, data[field])
