extends RefCounted
## Stock ledger, documents and line execution policy. Physical WIP and FG remain in the line.

const Scheduling = preload("res://erp/scheduling.gd")
const Clock = preload("res://erp/clock.gd")
const Catalog = preload("res://erp/catalog.gd")
const Operator = preload("res://simulation/operator.gd")
const Storage = preload("res://simulation/storage.gd")
const Master = preload("res://erp/master_files.gd")
const Logistics = preload("res://simulation/logistics.gd")
const EPS := Storage.MASS_EPSILON
const RAW_LOCATIONS := ["BATTER-IN", "CREAM-IN", "TEMPER-IN", "PACK-IN-02", "RM-WH", "PACK-IN", "TRANSIT",
	"GUM-IN", "GUM-PAN-IN", "GUM-PACK-IN", "NUT-IN", "NUT-PACK-IN"]
## Semi-finished stock: the shared store and the two pipe-fed tanks (batter, tempered coating).
const SFG_LOCATIONS := ["SFG-WH", "BATTER-TANK", "COAT-TANK"]
const OPEN := ["Created", "Released", "In Progress"]
const LINE := "LINE-01"
const MATERIAL_HANDLER_ID := &"SupplyShuttle" # Stable ID in existing saves.
const MATERIAL_HANDLER_TITLE := "Material handler"

var auto_release := false
var planning_conversions := {}
var planned_orders := {}
var planned_sequence := 0
var dispatch_queue := {}
var catalog := Catalog.new()
var balances := {}
var orders := {}
var purchases := {}
var demands := {}
var reservations := {}
var movements: Array[Dictionary] = []
var history: Array[Dictionary] = []
var day_output := {}
var pending_events := {}
var now := 0.0
var revision := 0
var schedule_revision := 0
var warehouse_revision := 0
var sequence := 0
var active_id := ""
var scope_id := ""
var pack_id := ""
var last_product := {}
var pack_setup_seconds := 300.0
var pack_remaining := 0.0
var material_handler: Operator
var shipment := {}
var manual_shipments: Array[Dictionary] = []
var _next_sample := 60.0
var _next_flush := 15.0
var _auto_release_checked := -1
var utilization := {"Packer": 0.0}
var delay_seconds := 0.0
var warning := ""
## Late supplier deliveries. Each PO draws, when it is created, whether it will be late, by how much
## and when the supplier announces it. Draws come from a generator seeded by `seed` and the PO number,
## so a run repeats exactly and what-if branches see the same supplier behaviour for the same PO.
## The starting values come from supply_risk.json.
var supply_risk := {}


func _init() -> void:
	for location in RAW_LOCATIONS + SFG_LOCATIONS:
		balances[location] = {}
	if not catalog.error.is_empty():
		return
	var risk := load_supply_risk()
	if not risk.error.is_empty():
		catalog.error = risk.error
		return
	supply_risk = risk.data
	for center in catalog.work_centers.values():
		if center.equipment == "Packer":
			pack_setup_seconds = center.technical.setup_seconds
	for code in catalog.opening:
		_post(code, catalog.opening[code], "", "RM-WH", "Opening", "", "Demonstration opening stock")


func changed() -> void:
	revision += 1


func _id(prefix: String) -> String:
	sequence += 1
	return "%s-%05d" % [prefix, sequence]


func stock(code: String, location: String) -> float:
	return float(balances.get(location, {}).get(code, 0.0))


func total_stock(code: String) -> float:
	var total := 0.0
	for location in RAW_LOCATIONS + SFG_LOCATIONS:
		total += stock(code, location)
	return total


func available(code: String) -> float:
	return maxf(0.0, total_stock(code) - float(reservations.get(code, 0.0)))


func _post(code: String, qty: float, source: String, target: String, kind: String,
		document: String, reason: String) -> void:
	if source == "RM-WH" or target == "RM-WH":
		warehouse_revision += 1
	if balances.has(source):
		balances[source][code] = maxf(0.0, stock(code, source) - qty)
	if not balances.has(target) and target in RAW_LOCATIONS + SFG_LOCATIONS:
		# Saves from before a location existed restore without it.
		balances[target] = {}
	if balances.has(target):
		balances[target][code] = stock(code, target) + qty
	_record(code, qty, source, target, kind, document, reason)
	changed()


func _record(code: String, qty: float, source: String, target: String, kind: String,
		document: String, reason: String) -> void:
	movements.append({"id": _id("GM"), "time": now, "last": now, "code": code, "qty": qty,
		"unit": catalog.materials[code].unit, "from": source, "to": target, "type": kind,
		"document": document, "reason": reason})


func flow(code: String, qty: float, source: String, target: String, kind: String, reason: String) -> void:
	if qty <= EPS:
		return
	var key := "%s|%s|%s|%s|%s|%s" % [active().get("id", ""), code, source, target, kind, reason]
	if not pending_events.has(key):
		pending_events[key] = {"id": _id("GM"), "time": now, "last": now, "code": code, "qty": 0.0,
			"unit": catalog.materials[code].unit, "from": source, "to": target, "type": kind,
			"document": active().get("id", ""), "reason": reason}
	pending_events[key].qty += qty
	pending_events[key].last = now
	changed()


func flush_flows() -> void:
	for row in pending_events.values():
		movements.append(row)
	pending_events.clear()


func journal(limit: int = 200) -> Array:
	var records: Array = movements.slice(maxi(0, movements.size() - limit))
	records.append_array(pending_events.values())
	records.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.id.get_slice("-", 1)) > int(b.id.get_slice("-", 1)))
	return records.slice(0, limit)


func manual_transfer(code: String, qty: float, source: String, target: String, reason: String) -> String:
	var stations := RAW_LOCATIONS.filter(func(location: String) -> bool: return location not in ["RM-WH", "TRANSIT"])
	if not _quantity(code, qty) or source == target or reason.strip_edges().is_empty() \
			or not ((source == "RM-WH" and target in stations) or (target == "RM-WH" and source in stations)):
		return "Choose a valid external material, the raw store and a station's supply staging, a quantity and a reason."
	if minf(stock(code, source) - _planned_pickups(code, source), available(code)) + EPS < qty:
		return "Insufficient unreserved stock."
	if target == "RM-WH" and qty > raw_room(code) + EPS:
		return "The raw material warehouse has no free pallet position for this return."
	reservations[code] = float(reservations.get(code, 0.0)) + qty
	manual_shipments.append({"source": source, "target": target, "items": {code: qty},
		"order": _id("TR"), "reason": reason, "manual": true})
	changed()
	return ""


func adjust(code: String, qty: float, reason: String) -> String:
	if not _quantity(code, absf(qty)) or reason.strip_edges().is_empty():
		return "Choose an external material, nonzero adjustment and reason."
	if qty < 0 and -qty > minf(stock(code, "RM-WH") - _planned_pickups(code, "RM-WH"), available(code)) + EPS:
		return "Adjustment would consume reserved stock or make stock negative."
	_post(code, absf(qty), "RM-WH" if qty < 0 else "", "RM-WH" if qty > 0 else "",
		"Adjustment", _id("ADJ"), reason)
	return ""


func _planned_pickups(code: String, location: String) -> float:
	var amount := 0.0
	for task in manual_shipments:
		if task.source == location:
			amount += float(task.items.get(code, 0.0))
	if not shipment.is_empty() and shipment.phase <= 0 and shipment.source == location:
		amount += float(shipment.items.get(code, 0.0))
	return amount


func _quantity(code: String, qty: float) -> bool:
	return catalog.materials.has(code) and catalog.materials[code].procurement == "External" \
		and is_finite(qty) and qty > EPS and (catalog.materials[code].unit != "ea" or absf(qty - roundf(qty)) < EPS)


func create_order(code: String, quantity: float, start: float, priority: int, version: String = "") -> Dictionary:
	return Scheduling.create(self, code, quantity, start, priority, version)


func select_version(id: String, version: String) -> String:
	var order: Dictionary = orders.get(id, {})
	if order.is_empty() or order.status != "Created" or not order.has("stage"):
		return "Select a created order."
	return reschedule(id, maxf(now, order.start), version)


func reschedule(id: String, start: float, version: String = "") -> String:
	return Scheduling.reschedule(self, id, start, version)


func accessible(order: Dictionary, code: String) -> float:
	if not order.has("stage"):
		return total_stock(code)
	# Semi-finished inputs come from where their stage receives them (SFG-WH or a pipe tank),
	# purchased ones from the raw store and the station's supply staging.
	var locations := ["RM-WH"]
	if code in order.recipe.get("internals", [order.recipe.input]):
		locations = [catalog.materials[code].location]
	elif not String(order.route.operations[0].get("supply_location", "")).is_empty():
		locations.append(order.route.operations[0].supply_location)
	var total := 0.0
	for location in locations:
		total += stock(code, location)
	return total


func component_available(order: Dictionary, code: String) -> float:
	if not order.has("stage"):
		return available(code)
	return maxf(0.0, accessible(order, code) - float(reservations.get(code, 0.0)))


## Stage overlap. A stage with a start quantity (scheduling.json) may release once that much of
## each manufactured input is in stock, if the rest is covered by released upstream orders.
func start_quantity(order: Dictionary, code: String) -> float:
	var need := float(order.recipe.needs[code])
	if not order.has("stage") or not Scheduling.overlaps(catalog, order.stage, code):
		return need
	return minf(need, Scheduling.start_kg(catalog, order.stage))


## Output still to come from released or running orders of a material.
func pending_output(code: String, exclude: String = "") -> float:
	var total := 0.0
	for row in orders.values():
		if row.code == code and row.id != exclude and row.has("stage") and row.status in ["Released", "In Progress"]:
			total += maxf(0.0, float(row.recipe.target) - float(row.received_kg))
	return total


## Stock plus output on its way, minus every claim on the material, for the order's own release.
func outlook(order: Dictionary, code: String) -> float:
	return accessible(order, code) - float(reservations.get(code, 0.0)) + pending_output(code, String(order.get("id", "")))


## What stops an order from releasing: the start quantity of each input, and for inputs that
## release early, cover for the full quantity from stock and released upstream orders.
func shortages(order: Dictionary) -> Dictionary:
	var missing := {}
	for code in order.recipe.needs:
		var need := float(order.recipe.needs[code])
		var first := start_quantity(order, code)
		var gap := first - component_available(order, code)
		if first < need - EPS:
			gap = maxf(gap, need - outlook(order, code))
		if gap > EPS:
			missing[code] = gap
	return missing


func release(id: String) -> String:
	var order: Dictionary = orders.get(id, {})
	if order.is_empty() or order.status != "Created":
		return "Only a created order can be released."
	for code in order.recipe.needs:
		if not catalog.materials[code].active:
			return "Inactive component " + code
	if not catalog.materials[order.code].active:
		return "The manufactured material is inactive."
	if order.has("stage"):
		return _release_stage(order)
	return "This order has no stage. Cancel it and schedule independent stages."


func _release_stage(order: Dictionary) -> String:
	var assignment := Scheduling.assignment(self, order.code, order.quantity, order.start, order.version, order.id)
	if not assignment.error.is_empty():
		return assignment.error
	if assignment.recipe.bom_snapshot != order.recipe.bom_snapshot or assignment.route != order.route:
		return "BOM or routing changed. Confirm the production version again."
	var conflict := Scheduling.conflict(self, order.center, order.start, order.finish, order.id)
	if not conflict.is_empty():
		return conflict
	var missing := shortages(order)
	if not missing.is_empty():
		var reasons := PackedStringArray()
		for code in missing:
			var need := float(order.recipe.needs[code])
			var first := start_quantity(order, code)
			if first < need - EPS:
				reasons.append("%s needs %.3f %s in stock to start (%.3f available) and %.3f %s from stock plus released orders (%.3f short)" % [
					code, first, catalog.materials[code].unit, component_available(order, code), need, catalog.materials[code].unit, missing[code]])
			else:
				reasons.append("%s %.3f %s required, %.3f available, %.3f short" % [
					code, need, catalog.materials[code].unit, component_available(order, code), missing[code]])
		order.warning = ", ".join(reasons)
		changed()
		return order.warning
	order.setup_rules = catalog.changeovers.duplicate(true)
	order.standard = assignment.route.operations[0].standard.duplicate(true)
	order.recipe = order.recipe.duplicate(true)
	order.route = order.route.duplicate(true)
	# Inputs that are still on their way: claimed now, drawn from stock as the upstream stage delivers.
	order.incoming = {}
	for code in order.recipe.needs:
		var short := float(order.recipe.needs[code]) - component_available(order, code)
		if short > EPS:
			order.incoming[code] = short
	order.remaining = order.recipe.needs.duplicate()
	for code in order.remaining:
		reservations[code] = float(reservations.get(code, 0.0)) + float(order.remaining[code])
	order.released_quantity = order.quantity
	order.status = "Released"
	dispatch_queue[order.id] = true
	order.erase("auto_release_error")
	order.warning = ""
	changed()
	return ""


func _auto_release_orders() -> void:
	var ready: Array[Dictionary] = []
	for order in orders.values():
		if order.status == "Created" and order.has("stage") and shortages(order).is_empty():
			ready.append(order)
	ready.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.start != b.start:
			return a.start < b.start
		return a.priority < b.priority if a.priority != b.priority else a.id < b.id)
	for order in ready:
		var problem := release(order.id)
		if not problem.is_empty() and problem != String(order.get("auto_release_error", "")):
			order.auto_release_error = problem
			changed()


func receive_stage(order: Dictionary, quantity: float) -> void:
	var location: String = order.recipe.spec.location
	flush_flows()
	_post(order.code, quantity, "WIP", location, "SFG Receipt", order.id, "Stage output received")
	order.received_kg += quantity
	order.received = order.received_kg
	if order.received_kg + EPS >= order.recipe.target:
		_release_remainder(order)
		order.status = "Completed"
		order.completed = now
		order.delay = ""
	changed()


func transition(id: String, status: String) -> String:
	var order: Dictionary = orders.get(id, {})
	if order.is_empty():
		return "Order does not exist."
	if status == "Cancelled" and order.status in ["Created", "Released"]:
		var depended := _output_relied_on(order)
		if not depended.is_empty():
			return depended
		dispatch_queue.erase(id)
		_release_remainder(order)
		var demand: Dictionary = demands.get(order.get("demand", ""), {})
		if not demand.is_empty():
			if demand.has("converted_orders"):
				demand.converted_orders.erase(id)
			if demand.converted == id:
				demand.converted = ""
	elif status != "Closed" or order.status != "Completed":
		return "Invalid order transition. In-progress orders must finish."
	order.status = status
	schedule_revision += 1
	changed()
	return ""


## An upstream order cannot be cancelled while released orders have claimed more of its material
## than stock and the other released supply can deliver.
func _output_relied_on(order: Dictionary) -> String:
	if order.status != "Released" or not order.has("stage") or catalog.materials[order.code].procurement != "In-house":
		return ""
	var held := stock(order.code, catalog.materials[order.code].location)
	if float(reservations.get(order.code, 0.0)) > held + pending_output(order.code, order.id) + EPS:
		var claimants := PackedStringArray()
		for row in orders.values():
			if row.status in ["Released", "In Progress"] and float(row.get("remaining", {}).get(order.code, 0.0)) > EPS:
				claimants.append(row.id)
		return "%s already count on the output of this order. Cancel them first." % ", ".join(claimants)
	return ""


func prioritize(id: String, priority: int) -> String:
	var order: Dictionary = orders.get(id, {})
	if order.is_empty() or order.status not in ["Created", "Released"]:
		return "Priority is available for pending orders."
	order.priority = clampi(priority, 1, 9)
	changed()
	return ""


func create_demand(code: String, boxes: int, due: float) -> Dictionary:
	if not is_finite(due) or due < 0.0 or boxes > 100000:
		return {"error": "Invalid requirement date or quantity."}
	var recipe := Scheduling.recipe(catalog, code, boxes)
	if not recipe.error.is_empty():
		return recipe
	var id := _id("DEM")
	demands[id] = {"id": id, "code": code, "boxes": boxes, "due": due, "converted": "", "recipe": recipe}
	_mark_met_demands()
	changed()
	return {"error": "", "id": id}


## Shipping boxes received into FG-WH per finished good, from packaging orders that were not cancelled.
func finished_boxes() -> Dictionary:
	var boxes := {}
	for order in orders.values():
		if order.get("unit") == "box" and order.status != "Cancelled" and int(order.received) > 0:
			boxes[order.code] = int(boxes.get(order.code, 0)) + int(order.received)
	return boxes


## Received boxes assigned to demands of the same product, earliest due first: demand id → covered boxes.
func demand_coverage() -> Dictionary:
	var supply := finished_boxes()
	var list: Array = demands.values()
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.due < b.due or (a.due == b.due and a.id < b.id))
	var covered := {}
	for demand in list:
		var have: int = supply.get(demand.code, 0)
		var take := mini(have, int(demand.boxes))
		supply[demand.code] = have - take
		covered[demand.id] = take
	return covered


## Stamps `met_at` on demands that became fully covered. A demand that an earlier-due demand
## takes the boxes from loses it again.
func _mark_met_demands() -> void:
	var covered := demand_coverage()
	for id in demands:
		var demand: Dictionary = demands[id]
		if int(covered[id]) >= int(demand.boxes):
			if not demand.has("met_at"):
				demand.met_at = now
		else:
			demand.erase("met_at")


func purchase(supplier_id: String, code: String, qty: float) -> Dictionary:
	var supplier: Dictionary = catalog.suppliers.get(supplier_id, {})
	if not _quantity(code, qty) or not catalog.materials[code].active \
			or supplier.is_empty() or code not in supplier.codes or qty + EPS < supplier.minimum:
		return {"error": "Check supplier, material, base unit and minimum order quantity."}
	var id := _id("PO")
	var lead := maxf(supplier.lead, catalog.materials[code].lead)
	purchases[id] = {"id": id, "supplier": supplier_id, "code": code, "qty": qty, "received": 0.0,
		"due": now + lead, "status": "Open", "price": supplier.price, "created": now, "lead": lead}
	_draw_delivery_risk(purchases[id])
	changed()
	return {"error": "", "id": id}


## Decide at PO creation whether the delivery will be late, the new arrival and when that becomes known.
## Arrival = created + (1 + lateness) x lead, lateness ~ Normal(mean, sd) floored at 0 so a late
## delivery never comes early. Notice = created + U(0, reveal_max) x lead. The outcome stays hidden in
## `po.risk` (planning, MRP and the agent see only `due`) until the notice time.
func _draw_delivery_risk(po: Dictionary) -> void:
	if not bool(supply_risk.get("enabled", false)):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(supply_risk.get("seed", 1)), String(po.id)])
	# Always draw all three numbers so each draw keeps its meaning whatever the probability is.
	var late := rng.randf() < float(supply_risk.get("probability", 0.25))
	var lateness := maxf(0.0, rng.randfn(float(supply_risk.get("lateness_mean", 1.0)), float(supply_risk.get("lateness_sd", 1.0))))
	var notice := rng.randf_range(0.0, float(supply_risk.get("reveal_max", 0.8)))
	po.risk = {"late": late, "lateness": lateness, "late_due": float(po.created) + (1.0 + lateness) * float(po.lead),
		"reveal_at": float(po.created) + notice * float(po.lead), "revealed": false}


const SUPPLY_RISK_FIELDS := ["enabled", "probability", "lateness_mean", "lateness_sd", "reveal_max", "seed"]


static func load_supply_risk(directory: String = "") -> Dictionary:
	var result := Master.read("supply_risk", directory)
	if not result.error.is_empty():
		return result
	if not result.data is Dictionary:
		return {"error": "supply_risk.json: expected named settings."}
	for key in result.data:
		if key != "note" and key not in SUPPLY_RISK_FIELDS:
			return {"error": "supply_risk.json: unknown setting %s." % key}
	var values := {}
	for key in SUPPLY_RISK_FIELDS:
		if not result.data.has(key):
			return {"error": "supply_risk.json [%s]: required setting." % key}
		values[key] = result.data[key]
	var problem := _supply_risk_problem(values)
	if not problem.is_empty():
		return {"error": "supply_risk.json: " + problem}
	values.seed = int(values.seed)
	return {"error": "", "data": values}


static func _supply_risk_problem(next: Dictionary) -> String:
	if not next.enabled is bool:
		return "enabled must be true or false."
	for key in ["probability", "lateness_mean", "lateness_sd", "reveal_max", "seed"]:
		if not (next[key] is float or next[key] is int) or not is_finite(float(next[key])):
			return "%s must be a number." % key
	if float(next.probability) < 0.0 or float(next.probability) > 1.0 or float(next.reveal_max) < 0.0 \
			or float(next.reveal_max) > 1.0 or float(next.lateness_sd) < 0.0:
		return "probability and reveal_max must be within 0-1 and lateness_sd nonnegative."
	return ""


## Change the late-delivery settings from a partial dictionary. Applies to purchase orders placed afterwards.
func set_supply_risk(changes: Dictionary) -> String:
	var next := supply_risk.duplicate()
	for key in changes:
		if not next.has(key):
			return "Unknown supply risk setting %s." % key
		next[key] = changes[key]
	var problem := _supply_risk_problem(next)
	if not problem.is_empty():
		return problem
	next.seed = int(next.seed)
	supply_risk = next
	changed()
	return ""


## Announce a late delivery at its notice time: the PO's expected arrival moves to the late date.
func _reveal_delivery_risk(po: Dictionary) -> void:
	var risk: Variant = po.get("risk")
	if not risk is Dictionary or risk.revealed or now + EPS < float(risk.reveal_at):
		return
	risk.revealed = true
	if not risk.late or float(risk.late_due) <= float(po.due) + EPS:
		return
	po.original_due = po.due
	po.due = risk.late_due
	po.late_notice = now
	changed()


func receive(id: String, qty: float) -> String:
	var po: Dictionary = purchases.get(id, {})
	if po.is_empty() or po.status == "Received" or now + EPS < po.due \
			or not _quantity(po.code, qty) or qty > po.qty - po.received + EPS:
		return "Receipt is early, already complete, or outside the open quantity."
	qty = minf(qty, po.qty - po.received)
	# Put away only what fits on the raw-material racks; the rest waits on the truck at the dock.
	var room := raw_room(po.code)
	if room <= EPS:
		po.at_dock = po.qty - po.received
		return "The raw material warehouse is full. %s waits at the dock." % id
	var stored := minf(qty, room)
	if catalog.materials[po.code].unit == "ea":
		stored = floorf(stored + EPS)
	if stored <= EPS:
		po.at_dock = po.qty - po.received
		return "The raw material warehouse is full. %s waits at the dock." % id
	po.received += stored
	po.status = "Received" if po.received + EPS >= po.qty else "Partial"
	po.at_dock = 0.0 if po.status == "Received" else po.qty - po.received
	_post(po.code, stored, "", "RM-WH", "PO Receipt", id, "Supplier delivery")
	return "" if stored + EPS >= qty else "Only %s %s fitted in the warehouse. The rest waits at the dock." % [
		String.num(stored, 3), catalog.materials[po.code].unit]


# --- Semi-finished store capacity ------------------------------------------------

## Kilograms held in the shared semi-finished store (SFG-WH).
func sfg_used() -> float:
	var kg := 0.0
	for quantity in balances["SFG-WH"].values():
		kg += float(quantity)
	return kg


## Kilograms that still fit in a pipe tank (storage_capacity.json capacity_kg).
func tank_room(location: String) -> float:
	var used := 0.0
	for quantity in balances.get(location, {}).values():
		used += float(quantity)
	return maxf(0.0, float(catalog.storage_capacity.get(location, {}).get("capacity_kg", 0.0)) - used)


## Kilograms that still fit in SFG-WH. Carts only head for the SFG dock with a load that fits.
func sfg_room() -> float:
	return maxf(0.0, catalog.sfg_capacity() - sfg_used())


# --- Raw-material warehouse capacity -------------------------------------------

## Pallet positions occupied in RM-WH, optionally ignoring one material.
func raw_positions_used(except: String = "") -> int:
	var used := 0
	for code in balances["RM-WH"]:
		if code != except:
			used += catalog.positions(code, stock(code, "RM-WH"))
	return used


## Base-unit quantity of a material that still fits in RM-WH. Unlimited for materials not stored on racks.
func raw_room(code: String) -> float:
	var per_pallet: float = catalog.pallet_qty(code)
	if per_pallet <= 0.0:
		return INF
	var free_positions := catalog.raw_capacity() - raw_positions_used(code)
	return maxf(0.0, free_positions * per_pallet - stock(code, "RM-WH"))


func raw_warehouse() -> Dictionary:
	var waiting := []
	for po in purchases.values():
		if po.status != "Received" and float(po.get("at_dock", 0.0)) > EPS:
			waiting.append({"po": po.id, "code": po.code, "qty": po.at_dock, "pallets": catalog.positions(po.code, po.at_dock),
				"seconds": float(po.get("dock_seconds", 0.0))})
	var used := raw_positions_used()
	return {"capacity": catalog.raw_capacity(), "used": used, "free": maxi(0, catalog.raw_capacity() - used), "waiting": waiting}


func active() -> Dictionary:
	return orders.get(scope_id if not scope_id.is_empty() else active_id, {})


func clock(seconds: float) -> void:
	now = seconds
	# Check scheduled receipts and optional release once per simulated second.
	if fposmod(seconds, 1.0) < EPS:
		for po in purchases.values():
			if po.status != "Received" and po.has("risk"):
				_reveal_delivery_risk(po)
			if po.status != "Received" and po.due <= now:
				receive(po.id, po.qty - po.received)
				if po.status != "Received":
					po.dock_seconds = float(po.get("dock_seconds", 0.0)) + 1.0
		if auto_release and revision != _auto_release_checked:
			_auto_release_orders()
			_auto_release_checked = revision
	if now >= _next_flush:
		flush_flows()
		_next_flush = now + 15.0


func sample_kpis(line, seconds: float) -> void:
	if line.packer.actual_rate > EPS:
		utilization.Packer += seconds
	for id in line.cell_machines:
		if line.cell_machines[id].state == line.Machine.State.RUNNING:
			utilization[String(id)] = float(utilization.get(String(id), 0.0)) + seconds
	if now < _next_sample:
		return
	var short_orders := 0
	for order in orders.values():
		if order.status == "Created" and order.start <= now and not shortages(order).is_empty():
			short_orders += 1
			if order.has("stage"):
				order.material_wait_seconds += minf(60.0, now - order.start)
	if short_orders > 0 and active_id.is_empty():
		delay_seconds += 60.0
	history.append({"time": now, "kg": today_kg(), "warehouse": line.warehouse_mass(),
		"order": active_id, "shortages": short_orders, "delay": delay_seconds})
	_next_sample = now + 60.0
	changed()


func today_kg() -> float:
	return float(day_output.get(Clock.day(now) - 1, 0.0))


func can_pack(pallet_needed: bool) -> bool:
	var order := active()
	if order.is_empty() or order.packed >= order.boxes:
		return false
	var location: String = order.route.operations[0].supply_location if order.has("standard") else "PACK-IN"
	var per_box: Dictionary = order.recipe.get("packaging_per_box", {})
	for code in order.recipe.packaging:
		if stock(code, location) < float(per_box.get(code, 1)) - EPS:
			return false
	return not pallet_needed or stock("PK-PALLET", location) >= 1.0 - EPS


func pack_box(new_pallet: bool) -> bool:
	var order := active()
	var location: String = order.route.operations[0].supply_location if order.has("standard") else "PACK-IN"
	var per_box: Dictionary = order.recipe.get("packaging_per_box", {})
	for code in order.recipe.packaging:
		_consume(order, code, float(per_box.get(code, 1)), location, "Carton formed")
	if new_pallet:
		_consume(order, "PK-PALLET", 1.0, location, "Pallet opened")
	order.packed += 1
	changed()
	return order.packed == order.boxes


func _consume(order: Dictionary, code: String, qty: float, source: String, reason: String) -> void:
	balances[source][code] = maxf(0.0, stock(code, source) - qty)
	order.remaining[code] = maxf(0.0, float(order.remaining[code]) - qty)
	reservations[code] = maxf(0.0, float(reservations[code]) - qty)
	order.consumed[code] = float(order.consumed.get(code, 0.0)) + qty
	flow(code, qty, source, "", "Consumption", reason)


func receive_pallet(pallet) -> void:
	var order: Dictionary = orders[pallet.order_id]
	flush_flows()
	_record(pallet.sku, pallet.mass, "WIP", "FG-WH", "FG Receipt", pallet.order_id,
		"%d cartons received on %s" % [pallet.boxes, pallet.id])
	order.received += pallet.boxes
	order.received_kg += pallet.mass
	var day := Clock.day(now) - 1
	day_output[day] = float(day_output.get(day, 0.0)) + pallet.mass
	if order.received == order.boxes:
		_release_remainder(order)
		order.status = "Completed"
		order.completed = now
		if order.has("stage"):
			order.delay = ""
		last_product = order.recipe
	_mark_met_demands()
	changed()


func ship(pallet) -> void:
	var order: Dictionary = orders[pallet.order_id]
	order.dispatched_kg = float(order.get("dispatched_kg", 0.0)) + pallet.mass
	_record(pallet.sku, pallet.mass, "FG-WH", "", "Dispatch", pallet.order_id, pallet.id)
	changed()


func _release_remainder(order: Dictionary) -> void:
	for code in order.remaining:
		reservations[code] = maxf(0.0, float(reservations[code]) - float(order.remaining[code]))
	order.remaining.clear()


func initialize_supply(layout) -> void:
	if layout.has_handler_desk():
		material_handler = Operator.new(MATERIAL_HANDLER_ID, MATERIAL_HANDLER_TITLE, layout.handler_desk())
		material_handler.heading = -PI * 0.5  # facing the desk
	else:
		material_handler = Operator.new(MATERIAL_HANDLER_ID, MATERIAL_HANDLER_TITLE, layout.supply_point("RM-WH"))


func supply_tick(layout, seconds: float, running: Array) -> void:
	var rules: Dictionary = catalog.logistics.material_handler
	var pace := 1.0
	if material_handler.state == Operator.State.MOVING_PALLET_JACK and int(shipment.get("phase", -1)) >= 1:
		pace = Logistics.jack_pace(catalog.logistics, _shipment_kg())
	material_handler.advance(seconds, rules.walking_speed * pace, catalog.logistics.freight_lift.speed)
	if not material_handler.finished():
		return
	if shipment.is_empty():
		if not manual_shipments.is_empty():
			shipment = manual_shipments.pop_front()
		elif fposmod(now, 1.0) < EPS and not active_id.is_empty():
			for id in running:
				var order: Dictionary = orders[id]
				if order.status != "In Progress":
					continue
				shipment = _supply_request(order)
				if not shipment.is_empty():
					break
		if shipment.is_empty():
			_handler_home(layout)
			return
		shipment.phase = -1
	if shipment.phase == -1:
		if layout.has_handler_desk() and material_handler.position.is_equal_approx(layout.handler_desk()):
			var fetch: Array[Vector3] = [layout.handler_jack_spot()]
			material_handler.travel(fetch, Operator.State.WALKING, "Fetch pallet jack", "Raw material warehouse")
			return
		var pickup: Vector3 = layout.supply_point(shipment.source)
		var path: Array[Vector3] = layout.supply_route(material_handler.position, pickup)
		if path.is_empty() and not material_handler.position.is_equal_approx(pickup):
			return
		shipment.phase = 0
		material_handler.travel(path, Operator.State.MOVING_PALLET_JACK, "Collect supplies", catalog.locations[shipment.source])
	elif shipment.phase == 0:
		for code in shipment.items:
			# Recheck the source before creating in-transit stock.
			if stock(code, shipment.source) + EPS < shipment.items[code]:
				if shipment.get("manual", false):
					_release_manual_shipment()
				warning = "Material pickup short at " + shipment.source
				shipment.clear()
				material_handler.idle()
				changed()
				return
		var destination: Vector3 = layout.supply_point(shipment.target)
		var path: Array[Vector3] = layout.supply_route(material_handler.position, destination)
		if path.is_empty() and not material_handler.position.is_equal_approx(destination):
			return
		for code in shipment.items:
			_post(code, shipment.items[code], shipment.source, "TRANSIT", "Transfer", shipment.order, "Pallet jack pickup")
		shipment.phase = 1
		material_handler.travel(path, Operator.State.MOVING_PALLET_JACK, "Deliver supplies", catalog.locations[shipment.target])
	elif shipment.phase == 1:
		shipment.phase = 2
		material_handler.work(rules.unloading_seconds, Operator.State.UNLOADING)
	else:
		for code in shipment.items:
			var reason := String(shipment.get("reason", "Supplies delivered to station"))
			_post(code, shipment.items[code], "TRANSIT", shipment.target, "Transfer", shipment.order, reason)
		if shipment.get("manual", false):
			_release_manual_shipment()
		shipment.clear()
		material_handler.idle()


## With nothing to move, the handler parks the pallet jack and goes back to his desk.
func _handler_home(layout) -> void:
	if not layout.has_handler_desk():
		return
	var desk: Vector3 = layout.handler_desk()
	var jack: Vector3 = layout.handler_jack_spot()
	var handler := material_handler
	if handler.position.is_equal_approx(desk):
		handler.idle()
	elif handler.position.is_equal_approx(jack):
		var walk: Array[Vector3] = [desk]
		handler.travel(walk, Operator.State.WALKING, "Back to desk", "Raw material warehouse")
	else:
		var path: Array[Vector3] = layout.supply_route(handler.position, jack)
		if not path.is_empty():
			handler.travel(path, Operator.State.MOVING_PALLET_JACK, "Park pallet jack", "Raw material warehouse")


## Mass on the pallet jack: the kilogram items of the current shipment.
func _shipment_kg() -> float:
	var total := 0.0
	for code in shipment.get("items", {}):
		if catalog.materials[code].unit == "kg":
			total += float(shipment.items[code])
	return total


func _release_manual_shipment() -> void:
	for code in shipment.items:
		reservations[code] = maxf(0.0, float(reservations[code]) - float(shipment.items[code]))


## What the material handler should bring next for a running order: a few batches of a batch cell's
## ingredients or lots of packaging (`staged_batches` in logistics.json). Restocks below one.
func _supply_request(order: Dictionary) -> Dictionary:
	var location: String = order.route.operations[0].get("supply_location", "")
	if location.is_empty() or not order.has("standard"):
		return {}
	var rules: Dictionary = catalog.logistics.material_handler
	var items := {}
	var per_box: Dictionary = order.recipe.get("packaging_per_box", {})
	for code in order.remaining:
		if catalog.materials[code].procurement != "External":
			continue
		var on_hand := stock(code, location)
		var per_batch: float = order.standard.batch_kg * order.standard.yield_factor * order.recipe.mass_inputs[code] \
			if order.standard.model == "batch" else rules.cartons_per_lot * float(per_box.get(code, 1))
		var required := minf(order.remaining[code], rules.staged_batches * per_batch)
		if on_hand + EPS >= minf(required, per_batch):
			continue
		var amount := minf(stock(code, "RM-WH"), required - on_hand)
		if amount > EPS:
			items[code] = amount
	return {} if items.is_empty() else {"source": "RM-WH", "target": location, "items": items, "order": order.id}


## Wall-clock date of a simulation time: "D1 08:00:00" (see clock.gd).
static func date(seconds: float) -> String:
	return Clock.text(seconds)
