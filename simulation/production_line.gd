extends RefCounted
## Authoritative factory line. Only fixed simulation ticks move people or material.
##
## Every manufactured stage runs as its own released order on one work center. Stock-to-stock cells
## (`production_cell.gd`) run the mixers, inline lines, pans and most packers; Packaging 01 keeps its
## own path through Packaging WIP and the carton belt to the palletizer.

const Cell = preload("res://simulation/production_cell.gd")
const SFG_FULL := "Waiting for SFG space"
const ERP = preload("res://erp/operations.gd")
const Machine = preload("res://simulation/machine.gd")
const Storage = preload("res://simulation/storage.gd")
const Layout = preload("res://layout/factory_layout.gd")
const Settings = preload("res://simulation/factory_settings.gd")
const Logistics = preload("res://simulation/logistics.gd")
const MachineSpeed = preload("res://simulation/machine_speed.gd")
const Clock = preload("res://erp/clock.gd")
const Operator = preload("res://simulation/operator.gd")
const Cart = preload("res://simulation/wafer_cart.gd")
const Pallet = preload("res://simulation/pallet.gd")

const SPEEDS := [1, 5, 20, 60]
const STEP_SECONDS := 0.25
const STEP_HOURS := STEP_SECONDS / 3600.0
const EPSILON := Storage.MASS_EPSILON
const STEP_EPSILON := 1e-8
## SFG dock handling. The worker checks the cart label, then carries the trays between the cart and
## the store's shelves a few at a time: pick, carry, place, walk back. The time follows from the
## trays moved and the real walk to the shelf face, so a full cart takes longer than a part load.
## Tray counts and times are in logistics.json.
##
## Where the worker stands beside the cart, toward the store, and how far past the store's centre
## the shelf face is (pulled in for small stores).
const SFG_CART_SIDE := 1.0
const SFG_SHELF_PAST_CENTRE := 1.4
## Furthest the shelf face sits from the dock: large stores keep their tray shelving at the front.
const SFG_SHELF_MAX_REACH := 7.05
## Sideways offsets of successive trips, so trays go to different bays of the shelving.
const SFG_BAY_OFFSETS: Array[float] = [-0.8, 0.5, -1.9]

enum JobKind { MOVE_CART, UNLOAD_PACK_WIP, SFG_LOAD, SFG_UNLOAD, CELL_INPUT, CELL_OUTPUT, CELL_BATCH, CELL_PALLET }
enum LiftPhase { WAIT, TO_PALLET, PICK_UP, TO_STORAGE, DROP_OFF, RETURN }

class FloorJob:
	var kind: JobKind
	var cart: Cart
	var site: Cart.Site
	var point: Vector3
	var title: String
	var run := ""
	var material := ""
	## SFG dock handling: planned kilograms moved and the total handling time.
	var amount := 0.0
	var duration := 0.0

	func _init(
		action: JobKind, tray: Cart, destination: Cart.Site, at: Vector3, description: String
	) -> void:
		kind = action
		cart = tray
		site = destination
		point = at
		title = description


var layout: Layout
var layout_file_stamp := 0.0
var erp: ERP
var validation_error := ""
var runs := {}
var resource_last := {}
var operating_factors := {}
## Random speed settings (machine_speed.json), the last update made (-1 before the first step) and the
## machines whose factor was set by hand, which the random updates leave alone.
var machine_speed := {}
var speed_update := -1
var fixed_factors := {}
var scrapped_kg := 0.0
var cell_machines := {}
var pallet_dock: Cart
var pack_last_recipe := {}
var _run := {}
var settings := Settings.defaults()
var playing := false
var multiplier := 1
var elapsed_ticks := 0
var ingredients_taken := 0.0
var dispatched_kg := 0.0
var dispatched_pallets := 0
var boxes_completed := 0
var forklift_deliveries := 0
## Packaging 01: coated wafers wait in Packaging WIP and are boxed onto the carton belt.
var pack_wip := Storage.new(settings[&"pack_wip_capacity"])
var packer := Machine.new(settings[&"packing_rate"])
var floor_crew: Array[Operator] = []
var carts: Array[Cart] = []
var forklift: Operator
var lift_load: Pallet
var staged_pallets: Array[Pallet] = []
var warehouse: Array[Pallet] = []
var pending_jobs: Array[FloorJob] = []
var floor_assignments: Dictionary[StringName, FloorJob] = {}
var sfg_dock: Cart
## Orders whose loaded cart waits at the machine because SFG-WH has no room for it.
var sfg_waiting := {}
var pack_dock: Cart
var warehouse_reserved_slot := -1
var box_progress := 0.0
var box_target := 0.0

var _pending_seconds := 0.0
var _cart_route_owner: StringName = &""
var _lift_phase := LiftPhase.WAIT
var _lift_pickup_slot := -1


func _init(floor_plan: Layout = null) -> void:
	layout = floor_plan if floor_plan != null else Layout.new()
	validation_error = layout.error
	if validation_error.is_empty():
		validation_error = Settings.load_values().error
	if validation_error.is_empty():
		_reset_floor()


## Loads the ERP and binds every work center to its equipment. The line only runs with the ERP on.
func enable_erp() -> void:
	if erp != null or not validation_error.is_empty():
		return
	validation_error = layout.validate()
	if not validation_error.is_empty():
		return
	var start := Settings.start_hour()
	validation_error = start.error
	if not validation_error.is_empty():
		return
	var speed := MachineSpeed.load_values()
	validation_error = speed.error
	if not validation_error.is_empty():
		return
	machine_speed = speed.data
	erp = ERP.new()
	validation_error = erp.catalog.error
	if not validation_error.is_empty():
		return
	for center in erp.catalog.work_centers.values():
		var id := StringName(center.equipment)
		if not layout.objects.has(id) or not _equipment_implements(id, center):
			validation_error = "work_centers.json [%s].equipment: %s cannot perform %s." % [center.id, id, center.operation]
			return
		if center.get("supply_location", "") != "" and not Layout.supplies(center.supply_location, id):
			validation_error = "work_centers.json [%s].supply_location: expected the station’s physical supply dock." % center.id
			return
		if id != &"Packer":
			cell_machines[id] = Machine.new(0)
		operating_factors[id] = 1.0
	Clock.start_hour = start.data
	erp.initialize_supply(layout)


## A cell's ports must exist on its placement: an input dock unless every input is pumped from a tank,
## an output dock unless its output is pumped into one. Packaging 01 feeds through Packaging WIP.
func _equipment_implements(id: StringName, center: Dictionary) -> bool:
	var definition: Layout.Placement = layout.objects[id]
	if center.operation == "pack" and id == &"Packer":
		return true
	if not center.has("input_port"):
		return false
	for key in ["input_port", "output_port"]:
		var port := String(center[key])
		if not port.is_empty() and (port != key.replace("_port", "_dock") or not definition.ports.has(StringName(port))):
			return false
	return not (String(center.input_port).is_empty() and String(center.output_port).is_empty())


func layout_edit_problem(moving: Array = []) -> String:
	if playing:
		return "Pause the simulation before moving equipment."
	if not runs.is_empty():
		return "An order is using the line. Finish production before editing."
	if not floor_assignments.is_empty() or _lift_phase != LiftPhase.WAIT or (erp != null and not erp.shipment.is_empty()):
		return "A transport task is active. Let the crew finish before editing."
	if pack_wip.quantity > EPSILON or box_progress > EPSILON:
		return "Production equipment contains work in progress."
	for cart in carts:
		if cart.stock.quantity > EPSILON:
			return "A cart contains work in progress."
	if &"Warehouse" in moving and warehouse_count() > 0:
		return "Dispatch the warehouse stock before moving the warehouse."
	if &"Palletizer" in moving and _pallet_mass(staged_pallets) > EPSILON:
		return "Clear the staged pallets before moving the packaging area."
	return ""


func elapsed_seconds() -> float:
	return elapsed_ticks * STEP_SECONDS


func interpolation() -> float:
	return clampf(_pending_seconds / STEP_SECONDS, 0.0, 1.0)


func set_playing(enabled: bool) -> void:
	playing = enabled
	if not playing:
		packer.idle()


func set_multiplier(value: int) -> void:
	if value in SPEEDS:
		multiplier = value


func set_setting(key: StringName, requested: float) -> bool:
	if not settings.has(key) or not is_finite(requested) or (erp != null and key in [&"box_kg", &"pallet_boxes"]):
		return false
	var spec: Array = Settings.SPECS[key]
	var value := clampf(snappedf(requested, spec[3]), spec[1], spec[2])
	var ref: Array = Settings.TECHNICAL.get(key, [])
	if erp != null and not ref.is_empty() and ref[1] in ["rate", "batch_kg", "cycle_seconds"]:
		return false
	if erp != null and not ref.is_empty() and not order_at(StringName(ref[0])).is_empty():
		return false
	match key:
		&"cooked_capacity", &"coated_cart_capacity":
			if not _resize_carts(key == &"coated_cart_capacity", value):
				return false
		&"pack_wip_capacity":
			if not pack_wip.resize(value):
				return false
		&"packing_rate":
			packer.configured_rate = value
	settings[key] = value
	if erp != null and not ref.is_empty():
		for center in erp.catalog.work_centers.values():
			if center.equipment == ref[0]:
				center.technical[ref[1]] = value * (ref[2] if ref.size() == 3 else 1.0)
				break
		erp.changed()
	return true


## Fixes a machine's factor, which the random updates then leave alone. Backend only: scenarios set
## it, the interface does not show it.
func set_operating_factor(equipment: StringName, percent: float) -> bool:
	if erp == null or not operating_factors.has(equipment) or not is_finite(percent):
		return false
	operating_factors[equipment] = clampf(percent / 100.0, 0.5, 1.2)
	fixed_factors[equipment] = true
	erp.changed()
	return true


## Change the random speed settings from a partial dictionary. Applies from the next update.
func set_machine_speed(changes: Dictionary) -> String:
	var next := machine_speed.duplicate()
	next.merge(changes, true)
	var message := MachineSpeed.problem(next)
	if message.is_empty():
		next.seed = int(next.seed)
		machine_speed = next
	return message


## Draws new machine speeds at the start of the run and then every `update_hours`.
func _update_machine_speeds() -> void:
	if not machine_speed.enabled:
		return
	var update := floori(elapsed_seconds() / (float(machine_speed.update_hours) * 3600.0))
	if update == speed_update:
		return
	speed_update = update
	for id: StringName in operating_factors:
		if not fixed_factors.has(id):
			operating_factors[id] = MachineSpeed.next_factor(machine_speed, id, update, operating_factors[id])
	erp.changed()


func _resize_carts(coated: bool, capacity: float) -> bool:
	for cart in carts:
		if cart.coated == coated and cart.stock.quantity > capacity:
			return false
	for cart in carts:
		if cart.coated == coated:
			cart.stock.resize(capacity)
	return true


func warehouse_count() -> int:
	var count := 0
	for pallet in warehouse:
		if pallet != null:
			count += 1
	return count


func warehouse_mass() -> float:
	return _pallet_mass(warehouse)


func pallets_ready() -> int:
	var count := 0
	for pallet in staged_pallets:
		if pallet != null and pallet.full():
			count += 1
	return count


func dispatch(all_stock: bool) -> int:
	var removed := 0
	for index in warehouse.size():
		var pallet := warehouse[index]
		if pallet == null:
			continue
		if erp != null:
			erp.ship(pallet)
		dispatched_kg += pallet.mass
		warehouse[index] = null
		removed += 1
		if not all_stock:
			break
	dispatched_pallets += removed
	return removed


## Food mass on site: semi-finished stock and tanks, everything inside machines and on carts, and pallets.
func material_on_site() -> float:
	var mass := box_progress + pack_wip.quantity + warehouse_mass() + _pallet_mass(staged_pallets)
	if erp != null:
		for run in runs.values():
			if run.has("cell"):
				mass += run.cell.mass()
		for location in ERP.SFG_LOCATIONS:
			for quantity in erp.balances[location].values():
				mass += float(quantity)
	if lift_load != null:
		mass += lift_load.mass
	for cart in carts:
		mass += cart.stock.quantity
	return mass


func _pallet_mass(pallets: Array[Pallet]) -> float:
	var mass := 0.0
	for pallet in pallets:
		if pallet != null:
			mass += pallet.mass
	return mass


func _reset_floor() -> void:
	set_playing(false)
	elapsed_ticks = 0
	_pending_seconds = 0.0
	packer.reset()
	box_progress = 0.0
	box_target = 0.0
	staged_pallets.fill(null)
	staged_pallets.resize(Layout.PALLET_BAYS)
	warehouse.fill(null)
	warehouse.resize(layout.warehouse_slot_count())
	_configure_crews_and_carts()
	forklift = Operator.new(&"Forklift", "Forklift", layout.lift_home())
	lift_load = null
	warehouse_reserved_slot = -1
	_lift_pickup_slot = -1
	_lift_phase = LiftPhase.WAIT


func _fleet_matches() -> bool:
	var coated_count := carts.filter(func(cart: Cart) -> bool: return cart.coated).size()
	return floor_crew.size() == int(settings[&"floor_count"]) and coated_count == int(settings[&"coated_cart_count"]) \
		and carts.size() - coated_count == int(settings[&"cooked_count"])


## Rebuilds the crew and cart fleet to the configured counts once nothing is running.
## Returns true when the fleet matches the settings afterwards.
func sync_fleet() -> bool:
	if _fleet_matches():
		return true
	var busy := not runs.is_empty() or not floor_assignments.is_empty() \
		or carts.any(func(cart: Cart) -> bool: return cart.stock.quantity > EPSILON)
	if busy:
		return false
	_configure_crews_and_carts()
	return true


func _configure_crews_and_carts() -> void:
	pack_dock = null
	sfg_dock = null
	pallet_dock = null
	floor_assignments.clear()
	pending_jobs.clear()
	_cart_route_owner = &""
	floor_crew.clear()
	carts.clear()
	_add_floor_crew(int(settings[&"floor_count"]))
	for index in int(settings[&"cooked_count"]):
		var home := layout.cart_home(index, false)
		var cart := Cart.new(StringName("Cooked%d" % (index + 1)), false, settings[&"cooked_capacity"], home)
		cart.heading = layout.cart_heading(home)
		carts.append(cart)
	for index in int(settings[&"coated_cart_count"]):
		var home := layout.coated_cart_home(index)
		var cart := Cart.new(StringName("Coated%d" % (index + 1)), false, settings[&"coated_cart_capacity"], home, true)
		cart.heading = layout.cart_heading(home)
		carts.append(cart)


func _add_floor_crew(count: int) -> void:
	for index in range(floor_crew.size(), count):
		floor_crew.append(Operator.new(StringName("Worker%d" % (index + 1)),
			"Floor worker %d" % (index + 1), layout.crew_home(index)))


func advance(real_seconds: float) -> void:
	if not validation_error.is_empty() or erp == null or not playing or not is_finite(real_seconds) or real_seconds <= 0.0:
		return
	_pending_seconds += real_seconds * multiplier
	while _pending_seconds + STEP_EPSILON >= STEP_SECONDS:
		_pending_seconds -= STEP_SECONDS
		_step()


func _step() -> void:
	_update_machine_speeds()
	erp.clock(elapsed_seconds() + STEP_SECONDS)
	_retire_routes()
	if elapsed_ticks % 4 == 3:
		_dispatch_stages()
		if runs.is_empty():
			sync_fleet()
	erp.active_id = ""
	erp.pack_remaining = 0.0
	for id in runs:
		if erp.orders[id].status == "In Progress":
			erp.active_id = id
			break
	erp.supply_tick(layout, STEP_SECONDS, runs.keys())
	if erp.pack_id.is_empty():
		packer.idle()
	for id in runs:
		var order: Dictionary = erp.orders[id]
		if order.status != "In Progress":
			continue
		_open_run(id)
		if _run.has("cell"):
			_run.cell.advance(self, order, _run)
		else:
			_advance_packer(order)
		if elapsed_ticks % 4 == 3 and order.status == "In Progress":
			if _run.has("cell"):
				var state: String = SFG_FULL if sfg_waiting.has(id) else _run.cell.state
				var waiting := state.begins_with("Waiting") or state in ["Blocked", "Ready"]
				if waiting:
					order.logistics_seconds += 1.0
				_set_delay(order, state if waiting or _run.setup > EPSILON else "")
			else:
				_monitor_packer(order)
		_close_run()
	for cart in carts:
		cart.previous_position = cart.position
	_advance_floor()
	_advance_forklift()
	elapsed_ticks += 1
	erp.sample_kpis(self, STEP_SECONDS)


## Packaging 01: changeover, then boxing from Packaging WIP onto the carton belt.
func _advance_packer(order: Dictionary) -> void:
	var factor: float = operating_factors.get(_run.equipment, 1.0)
	packer.configured_rate = minf(erp.catalog.Standards.kg_per_hour(order.standard, order.recipe.spec) * factor,
		order.route.operations[0].technical.get("design_rate", INF))
	if _run.setup > EPSILON:
		packer.record(0.0, STEP_HOURS, Machine.State.SETUP)
		_run.setup = maxf(0.0, _run.setup - STEP_SECONDS)
	else:
		_pack()
	erp.pack_remaining = _run.setup


func _monitor_packer(order: Dictionary) -> void:
	var delay := ""
	if _run.setup > EPSILON:
		delay = "Packaging changeover"
	elif packer.state in [Machine.State.BLOCKED, Machine.State.STARVED]:
		delay = "Waiting for carts, packaging supplies or pallet space"
	if order.packed > 0 and order.packed == order.boxes:
		delay = "Waiting for forklift or warehouse capacity"
	if not delay.is_empty() and _run.setup <= EPSILON:
		order.logistics_seconds += 1.0
	_set_delay(order, delay)


func _set_delay(order: Dictionary, reason: String) -> void:
	if order.delay != reason:
		order.delay = reason
		erp.changed()


func _dispatch_stages() -> void:
	var ready: Array[Dictionary] = []
	for id in erp.dispatch_queue:
		var order: Dictionary = erp.orders[id]
		if order.start <= erp.now:
			ready.append(order)
	ready.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.start < b.start if a.start != b.start else (a.priority < b.priority if a.priority != b.priority else a.id < b.id))
	for order in ready:
		var equipment := StringName(order.route.operations[0].equipment)
		if not order_at(equipment).is_empty():
			_set_delay(order, "Work center occupied")
		elif not ERP.Scheduling.in_calendar(erp.catalog, order.center, erp.now, erp.now + 1.0):
			_set_delay(order, "Work center calendar is closed")
		else:
			_begin_stage(order)
			erp.dispatch_queue.erase(order.id)
			order.status = "In Progress"
			order.assigned_at = erp.now
			order.delay = "Waiting for setup or physical components"
			erp.changed()


func _begin_stage(order: Dictionary, restoring: bool = false) -> void:
	var op: Dictionary = order.route.operations[0]
	var equipment := StringName(op.equipment)
	var run := {"id": order.id, "stage": order.stage, "equipment": equipment, "intake": null, "outbound": null,
		"pack": null, "store": null, "setup": 0.0}
	runs[order.id] = run
	if equipment != &"Packer":
		run.cell = Cell.new(op, order.recipe, cell_machines[equipment])
	if restoring:
		return
	run.setup = erp.catalog.Standards.changeover(erp.catalog, resource_last.get(equipment, {}),
		order.recipe.spec, order.stage, order.standard.setup_seconds, order.get("setup_rules", {}))
	resource_last[equipment] = order.recipe.spec.duplicate(true)
	if not run.has("cell"):
		erp.pack_id = order.id


func _start_stage() -> void:
	var order := erp.active()
	if order.has("stage") and order.started < 0.0:
		order.started = erp.now
		erp.changed()


## Cart jobs for the active run. Cells plan their own; Packaging 01 needs coated carts from the store.
func _stage_jobs() -> Array[FloorJob]:
	var jobs: Array[FloorJob] = []
	if _run.has("cell"):
		jobs.assign(_run.cell.jobs(self, _run, erp.active()))
		return jobs
	var order := erp.active()
	var active: bool = order.status == "In Progress"
	var stock_point := layout.port(&"SFGWarehouse", &"stock_dock")
	var dock: Cart = _run.store
	var input: Cart = _run.pack
	var destination := layout.port(&"PackagingWIP", &"coated_dock")
	var requesting := active and input == null and float(order.remaining.get(order.recipe.input, 0.0)) > EPSILON
	if _available(dock, Cart.Site.SFG_DOCK):
		var coated := dock.coated
		if coated and dock.stock.quantity > EPSILON:
			jobs.append(_move(dock, Cart.Site.PACK_WIP, destination, "Deliver " + order.recipe.input))
		elif coated and requesting and erp.stock(order.recipe.input, "SFG-WH") > EPSILON:
			jobs.append(_handling(JobKind.SFG_LOAD, dock, "Collect reserved " + order.recipe.input))
		elif not coated and dock.stock.quantity > EPSILON:
			jobs.append(_handling(JobKind.SFG_UNLOAD, dock, "Receive " + order.code + " into stock"))
		else:
			jobs.append(_move(dock, Cart.Site.PARKING, dock.home, "Return stock cart"))
	if _available(input, Cart.Site.PACK_WIP):
		if input.stock.quantity <= EPSILON:
			jobs.append(_move(input, Cart.Site.PARKING, input.home, "Return empty input cart"))
		elif active and pack_wip.free_space() > EPSILON:
			jobs.append(_handling(JobKind.UNLOAD_PACK_WIP, input, "Unload packaging WIP"))
	if requesting and sfg_dock == null:
		var empty := _parked_category("coated")
		if empty != null:
			jobs.append(_move(empty, Cart.Site.SFG_DOCK, stock_point, "Collect a stock cart"))
	return jobs


## True when SFG-WH has room for the cart's load. Otherwise the cart stays at its machine,
## so a full store backs up the stage instead of blocking the shared dock.
##
## Only stages that bring new material into the store are held back (baking, cream and gum mixing,
## nut roasting). A stage that draws its input from SFG-WH frees space only by running, so holding
## it back could deadlock the line; its output always goes back in.
func _sfg_fits(cart: Cart) -> bool:
	var fits := erp == null or erp.sfg_room() + EPSILON >= cart.stock.quantity \
		or _draws_from_sfg(erp.orders.get(erp.scope_id, {}))
	if erp != null:
		if fits:
			sfg_waiting.erase(erp.scope_id)
		else:
			sfg_waiting[erp.scope_id] = true
	return fits


## True when an order's manufactured input comes out of SFG-WH (it transforms stock already counted there).
func _draws_from_sfg(order: Dictionary) -> bool:
	if not order.has("stage"):
		return false
	for code in order.recipe.get("internals", [order.recipe.get("input", "")]):
		if erp.catalog.materials.get(code, {}).get("location", "") == "SFG-WH":
			return true
	return false


func _cart_matches(cart: Cart, category: String) -> bool:
	match category:
		"cooked": return not cart.coated
		"coated": return cart.coated
	return false


func _parked_category(category: String) -> Cart:
	for cart in carts:
		if _cart_matches(cart, category) and _available(cart, Cart.Site.PARKING):
			return cart
	return null


func _stage_wip(order: Dictionary, run: Dictionary) -> Dictionary:
	var totals: Dictionary = run.cell.wip(order) if run.has("cell") else {}
	if not run.has("cell"):
		totals[order.recipe.input] = pack_wip.quantity + box_progress if erp.pack_id == order.id else 0.0
	for cart in carts:
		if cart.order_id == order.id and not cart.material.is_empty():
			totals[cart.material] = float(totals.get(cart.material, 0.0)) + cart.stock.quantity
	for pallet in staged_pallets:
		if pallet != null and pallet.order_id == order.id:
			totals[order.code] = float(totals.get(order.code, 0.0)) + pallet.mass
	if lift_load != null and lift_load.order_id == order.id:
		totals[order.code] = float(totals.get(order.code, 0.0)) + lift_load.mass
	for code in totals.keys():
		if totals[code] <= EPSILON:
			totals.erase(code)
	return totals


func order_at(equipment: StringName) -> Dictionary:
	if erp == null:
		return {}
	if equipment == &"Packer":
		return erp.orders.get(erp.pack_id, {})
	for run in runs.values():
		if equipment == run.equipment:
			return erp.orders[run.id]
	return {}


func active_cell(equipment: StringName) -> Cell:
	if not cell_machines.has(equipment):
		return null
	var order := order_at(equipment)
	return runs.get(order.get("id", ""), {}).get("cell")


func standard_readout(equipment: StringName, order: Dictionary) -> String:
	var standard: Dictionary = order.get("standard", {})
	if standard.is_empty():
		return "Standard Rate · Assign a material order to this work center."
	var factor: float = operating_factors.get(equipment, 1.0)
	var output: float = order.get("progress", {}).get(order.stage, 0)
	var end: float = order.completed if order.completed >= 0 else erp.now
	var actual := output * 3600 / maxf(STEP_SECONDS, end - order.started) if order.started >= 0 else 0.0
	var equivalent := erp.catalog.Standards.kg_per_hour(standard, order.recipe.spec)
	var op: Dictionary = order.route.operations[0]
	var effective := minf(equivalent * factor, op.technical.get("design_rate", INF))
	var rate_text := "%.1f %s" % [standard.rate * effective / equivalent, standard.unit] if equivalent > 0 \
		else "%.1f s cycle" % (standard.cycle_seconds / factor)
	if equivalent > 0 and standard.unit != "kg/h":
		actual *= standard.rate / equivalent
	return "Standard Rate   %s\nEffective Rate   %s\nActual average   %.1f %s" % [
		erp.catalog.Standards.caption(standard), rate_text, actual, standard.get("unit", "kg/h")]


func work_center_status(equipment: StringName) -> String:
	var order := order_at(equipment)
	var run: Dictionary = runs.get(order.get("id", ""), {})
	if run.has("cell"):
		return run.cell.state
	if cell_machines.has(equipment):
		return "Idle"
	return Machine.State.keys()[packer.state].capitalize()


func _retire_routes() -> void:
	for id in runs.keys():
		var run: Dictionary = runs[id]
		if erp.orders[id].status in ["Completed", "Closed"] and run.intake == null \
			and run.outbound == null and run.pack == null and run.get("store") == null \
			and not floor_assignments.values().any(func(job: FloorJob) -> bool: return job.run == id):
			if run.has("cell"):
				run.cell.machine.idle()
			if erp.pack_id == id:
				pack_last_recipe = erp.orders[id].recipe
				erp.pack_id = ""
			runs.erase(id)


func _open_run(id: String) -> void:
	# Bind the station and berth routines to one order for this operation.
	_run = runs[id]
	erp.scope_id = id


func _close_run() -> void:
	_run = {}
	erp.scope_id = ""


func _stage_transform(input: String, amount: float, output: String, produced: float, reason: String) -> void:
	erp.flow(input, amount, "WIP", "", "WIP Used", reason)
	erp.flow(output, produced, "", "WIP", "WIP Produced", reason)


func _record_scrap(order: Dictionary, produced: float, yield_factor: float) -> void:
	var loss := produced * (1.0 / yield_factor - 1.0)
	if loss > EPSILON:
		order.scrapped += loss
		scrapped_kg += loss
		var reason: String = order.get("standard", {}).get("yield_loss_reason", "Standard yield loss")
		erp.flow(order.code, loss, "WIP", "", "Scrap", reason)


func _machine_state(target: float, actual: float, output_limited: bool) -> Machine.State:
	if target == 0.0:
		return Machine.State.IDLE
	if actual + EPSILON >= target:
		return Machine.State.RUNNING
	return Machine.State.BLOCKED if output_limited else Machine.State.STARVED


func _pack() -> void:
	if erp.active_id.is_empty():
		packer.idle()
		return
	var supply_short := false
	var target := packer.configured_rate * STEP_HOURS
	var available := minf(target, pack_wip.quantity)
	var packed := 0.0
	while available > EPSILON:
		var index := _packing_bay()
		if index < 0:
			break
		if not erp.can_pack(staged_pallets[index] == null):
			supply_short = true
			break
		if box_progress == 0.0:
			box_target = erp.active().recipe.spec.box_kg
		var amount := minf(available, box_target - box_progress)
		box_progress += amount
		_start_stage()
		packed += amount
		available -= amount
		if box_progress + EPSILON >= box_target:
			var new_pallet := staged_pallets[index] == null
			if new_pallet:
				staged_pallets[index] = _new_pallet()
			var pallet := staged_pallets[index]
			pallet.add_box(box_progress)
			_add_progress("pack", box_progress)
			erp.flow(erp.active().recipe.input, box_progress, "PACK-WIP", "", "WIP Used", "Carton packed")
			erp.flow(pallet.sku, box_progress, "", "WIP", "Packed Receipt", "Carton packed")
			if erp.pack_box(new_pallet):
				pallet.sealed = true
			boxes_completed += 1
			box_progress = 0.0
	pack_wip.remove(packed)
	packer.record(packed, STEP_HOURS, _machine_state(target, packed, not supply_short and _packing_bay() < 0))


func _new_pallet() -> Pallet:
	var order := erp.active()
	var pallet := Pallet.new(int(order.recipe.spec.boxes_per_pallet))
	pallet.id = "%s-P%04d" % [order.id, floori(float(order.packed) / pallet.target_boxes) + 1]
	pallet.sku = order.code
	pallet.order_id = order.id
	pallet.tint = order.recipe.spec.package_color
	return pallet


func _packing_bay() -> int:
	for index in staged_pallets.size():
		var pallet := staged_pallets[index]
		if pallet != null and not pallet.full() and pallet.order_id == erp.pack_id:
			return index
	return staged_pallets.find(null)


func _advance_floor() -> void:
	for worker in floor_crew:
		var pace := 1.0
		if worker.state == Operator.State.PUSHING and floor_assignments.has(worker.id):
			pace = Logistics.cart_pace(erp.catalog.logistics, floor_assignments[worker.id].cart.stock.quantity)
		worker.advance(STEP_SECONDS, settings[&"floor_speed"] * pace)
		if not floor_assignments.has(worker.id):
			continue
		var job := floor_assignments[worker.id]
		if worker.state == Operator.State.PUSHING:
			job.cart.position = worker.position
			job.cart.heading = worker.heading
		if worker.finished():
			if not job.run.is_empty():
				_open_run(job.run)
			_continue_job(worker, job)
			if not job.run.is_empty():
				_close_run()
	_assign_floor_jobs()


func _assign_floor_jobs() -> void:
	pending_jobs = _eligible_jobs()
	var idle: Array[Operator] = []
	for worker in floor_crew:
		if worker.state == Operator.State.IDLE:
			idle.append(worker)
	while not idle.is_empty():
		var next: FloorJob
		for job in pending_jobs:
			if job.kind != JobKind.MOVE_CART or _cart_route_owner == &"":
				next = job
				break
		if next == null:
			return
		var closest := idle[0]
		for worker in idle:
			if worker.position.distance_squared_to(next.cart.position) \
					< closest.position.distance_squared_to(next.cart.position):
				closest = worker
		if not next.run.is_empty():
			_open_run(next.run)
		_claim_job(closest, next)
		if not next.run.is_empty():
			_close_run()
		idle.erase(closest)
		pending_jobs = _eligible_jobs()


func _eligible_jobs() -> Array[FloorJob]:
	var result: Array[FloorJob] = []
	if erp == null:
		return result
	for id in runs:
		_open_run(id)
		for job in _stage_jobs():
			job.run = id
			result.append(job)
		_close_run()
	return result


func _available(cart: Cart, site: Cart.Site) -> bool:
	return cart != null and cart.owner == &"" and cart.site == site


func _move(cart: Cart, site: Cart.Site, point: Vector3, title: String) -> FloorJob:
	return FloorJob.new(JobKind.MOVE_CART, cart, site, point, title)


func _handling(kind: JobKind, cart: Cart, title: String) -> FloorJob:
	return FloorJob.new(kind, cart, cart.site, cart.position, title)


func _claim_job(worker: Operator, job: FloorJob) -> void:
	var path := layout.route(worker.position, job.cart.position, layout.walk_lane)
	if path.is_empty() and not worker.position.is_equal_approx(job.cart.position):
		return
	floor_assignments[worker.id] = job
	if not job.material.is_empty():
		job.cart.material = job.material
	job.cart.owner = worker.id
	if job.kind == JobKind.MOVE_CART:
		_cart_route_owner = worker.id
		_set_berth(job.site, job.cart)
	elif job.kind == JobKind.CELL_BATCH:
		_run.cell.handling = true
	worker.travel(path, Operator.State.WALKING, job.title, _job_destination(job.cart.site))


func _continue_job(worker: Operator, job: FloorJob) -> void:
	var cart := job.cart
	if worker.state == Operator.State.WALKING:
		if job.kind == JobKind.MOVE_CART:
			var path := layout.route(worker.position, job.point, layout.cart_lane)
			if path.is_empty() and not worker.position.is_equal_approx(job.point):
				return
			_set_berth(cart.site, null)
			cart.site = Cart.Site.TRANSIT
			worker.travel(path, Operator.State.PUSHING, job.title, _job_destination(job.site))
		elif job.kind in [JobKind.CELL_INPUT, JobKind.CELL_OUTPUT, JobKind.CELL_BATCH, JobKind.CELL_PALLET]:
			var duration: float = erp.catalog.logistics.carts.handling_seconds
			if _run.cell.standard.model == "batch":
				duration = _run.cell.standard.loading_seconds if job.kind == JobKind.CELL_BATCH else _run.cell.standard.unloading_seconds
			worker.work(duration, Operator.State.LOADING if job.kind == JobKind.CELL_BATCH else Operator.State.UNLOADING)
		elif job.kind in [JobKind.SFG_LOAD, JobKind.SFG_UNLOAD]:
			job.amount = _sfg_issue_amount(cart) if job.kind == JobKind.SFG_LOAD else cart.stock.quantity
			job.duration = sfg_handling_seconds(cart, job.amount)
			worker.work(job.duration, Operator.State.LOADING if job.kind == JobKind.SFG_LOAD else Operator.State.UNLOADING)
		else:
			worker.work(erp.catalog.logistics.carts.handling_seconds, Operator.State.UNLOADING)
		return
	match job.kind:
		JobKind.MOVE_CART:
			cart.site = job.site
			_cart_route_owner = &""
		JobKind.UNLOAD_PACK_WIP:
			var amount := cart.stock.remove(pack_wip.free_space())
			pack_wip.apply_transfer(amount, 0.0)
			erp.flow(erp.active().recipe.input, amount, "WIP", "PACK-WIP", "Transfer", "Coated cart unloaded")
		JobKind.CELL_INPUT, JobKind.CELL_OUTPUT, JobKind.CELL_BATCH, JobKind.CELL_PALLET:
			_run.cell.handle(self, _run, erp.active(), job)
		JobKind.SFG_LOAD:
			var order := erp.active()
			var code: String = cart.material if _run.has("cell") else order.recipe.input
			# Only what the worker actually carried over, and never more than is there now.
			var amount := minf(job.amount, _sfg_issue_amount(cart))
			if amount > EPSILON:
				erp._consume(order, code, amount, "SFG-WH", "Issue reserved material to production cart")
				cart.stock.apply_transfer(amount, 0.0)
				cart.order_id = job.run
				cart.material = code
		JobKind.SFG_UNLOAD:
			erp.receive_stage(erp.active(), cart.stock.remove(cart.stock.quantity))
	if cart.stock.quantity <= EPSILON:
		cart.order_id = ""
		if job.kind != JobKind.MOVE_CART or job.site != Cart.Site.SFG_DOCK:
			cart.material = ""
	cart.owner = &""
	floor_assignments.erase(worker.id)
	worker.idle()


## Kilograms an SFG_LOAD job can issue to `cart` now: the cart's room, the stock, what the order still
## needs, and for a cell the room in its input buffer.
func _sfg_issue_amount(cart: Cart) -> float:
	var order := erp.active()
	var code: String = cart.material if _run.has("cell") else order.recipe.input
	var amount := minf(cart.stock.free_space(), minf(erp.stock(code, "SFG-WH"), order.remaining.get(code, 0.0)))
	if _run.has("cell"):
		amount = minf(amount, _run.cell.inputs[code].free_space())
	return maxf(amount, 0.0)


## Trays a cart load of `kilograms` fills (a part-filled tray counts as one).
func sfg_trays(cart: Cart, kilograms: float) -> int:
	if kilograms <= EPSILON or cart.stock.capacity <= EPSILON:
		return 0
	return ceili(kilograms / cart.stock.capacity * erp.catalog.logistics.sfg_store.trays_per_cart - 0.001)


## Where the worker stands beside a cart at the SFG dock, on the store side.
func sfg_cart_side(cart: Cart) -> Vector3:
	return cart.position + _sfg_inward(cart) * SFG_CART_SIDE


## Shelf face for trip `trip`: straight into the store past its centre, shifted sideways per trip.
func sfg_shelf_point(cart: Cart, trip: int) -> Vector3:
	var centre := layout.center(&"SFGWarehouse")
	var inward := _sfg_inward(cart)
	var reach := Vector2(centre.x - cart.position.x, centre.z - cart.position.z).length()
	reach = minf(reach + clampf(reach - 4.25, 0.0, SFG_SHELF_PAST_CENTRE), SFG_SHELF_MAX_REACH)
	var side := Vector3(-inward.z, 0.0, inward.x) * SFG_BAY_OFFSETS[trip % SFG_BAY_OFFSETS.size()]
	var point := cart.position + inward * reach + side
	point.y = cart.position.y
	return point


func _sfg_inward(cart: Cart) -> Vector3:
	var offset := layout.center(&"SFGWarehouse") - cart.position
	offset.y = 0.0
	return offset.normalized() if offset.length() > 0.01 else Vector3.FORWARD


## The handling as a timeline of steps: [kind, seconds, from, to, trays carried]. Kinds: "check",
## "walk", "carry", "pick", "place". Both directions start and end at the cart, where the job
## started. Pure function of the cart and amount, so the view can replay it from the time left.
func sfg_handling_steps(cart: Cart, kilograms: float, loading: bool) -> Array:
	var rules: Dictionary = erp.catalog.logistics.sfg_store
	var speed: float = settings[&"floor_speed"]
	var at_cart := cart.position
	var side := sfg_cart_side(cart)
	var steps: Array = [["walk", at_cart.distance_to(side) / speed, at_cart, side, 0],
		["check", rules.check_seconds, side, side, 0]]
	var trays := sfg_trays(cart, kilograms)
	var tray_kg: float = cart.stock.capacity / rules.trays_per_cart
	var trip := 0
	while trays > 0:
		var carried := mini(trays, rules.trays_per_trip)
		trays -= carried
		var shelf := sfg_shelf_point(cart, trip)
		var walk := side.distance_to(shelf) / speed
		var carry := side.distance_to(shelf) / (speed * Logistics.carry_pace(erp.catalog.logistics, carried * tray_kg))
		if loading:
			steps.append(["walk", walk, side, shelf, 0])
			steps.append(["pick", rules.pick_seconds, shelf, shelf, carried])
			steps.append(["carry", carry, shelf, side, carried])
			steps.append(["place", rules.place_seconds, side, side, carried])
		else:
			steps.append(["pick", rules.pick_seconds, side, side, carried])
			steps.append(["carry", carry, side, shelf, carried])
			steps.append(["place", rules.place_seconds, shelf, shelf, carried])
			steps.append(["walk", walk, shelf, side, 0])
		trip += 1
	steps.append(["walk", side.distance_to(at_cart) / speed, side, at_cart, 0])
	return steps


func sfg_handling_seconds(cart: Cart, kilograms: float, loading: bool = true) -> float:
	var total := 0.0
	for step: Array in sfg_handling_steps(cart, kilograms, loading):
		total += float(step[1])
	return total


## Where a worker handling a cart at the SFG dock is `ahead` seconds after the last fixed step, for the
## view: position, facing target, step kind, trays in hand and trays already moved. Empty when the
## worker is not on an SFG handling job.
func sfg_handling_pose(worker: Operator, ahead: float = 0.0) -> Dictionary:
	var job: FloorJob = floor_assignments.get(worker.id)
	if job == null or not job.kind in [JobKind.SFG_LOAD, JobKind.SFG_UNLOAD] \
			or not worker.state in [Operator.State.LOADING, Operator.State.UNLOADING] or job.duration <= 0.0:
		return {}
	var loading := job.kind == JobKind.SFG_LOAD
	var elapsed := clampf(job.duration - worker.remaining + ahead, 0.0, job.duration)
	var moved := 0
	for step: Array in sfg_handling_steps(job.cart, job.amount, loading):
		var seconds: float = step[1]
		if elapsed <= seconds:
			var t := 0.0 if seconds <= 0.0 else elapsed / seconds
			var from: Vector3 = step[2]
			var to: Vector3 = step[3]
			var kind: String = step[0]
			# Trays leave the cart when picked from it and arrive when placed on it.
			if kind == ("place" if loading else "pick") and t >= 0.5:
				moved += int(step[4])
			# Moving: face the way. Standing: face the cart beside it, otherwise the shelf.
			var face := to
			if from.is_equal_approx(to):
				var by_cart := from.distance_to(job.cart.position) < SFG_CART_SIDE + 0.1
				face = job.cart.position if by_cart else from + _sfg_inward(job.cart)
			return {"position": from.lerp(to, t), "face": face, "kind": kind,
				"in_hand": int(step[4]) if kind == "carry" or (kind == "pick" and t >= 0.5) or (kind == "place" and t < 0.5) else 0,
				"moved_kg": minf(job.amount, moved * job.cart.stock.capacity / erp.catalog.logistics.sfg_store.trays_per_cart),
				"loading": loading}
		elapsed -= seconds
		if step[0] == ("place" if loading else "pick"):
			moved += int(step[4])
	return {}


func _job_destination(site: Cart.Site) -> String:
	if not _run.is_empty() and site in [Cart.Site.CELL_IN, Cart.Site.CELL_OUT]:
		return erp.active().route.operations[0].description + " · " + Cart.SITE_NAMES[site]
	return Cart.SITE_NAMES[site]


func _set_berth(site: Cart.Site, cart: Cart) -> void:
	match site:
		Cart.Site.CELL_IN:
			_run.intake = cart
		Cart.Site.CELL_OUT:
			_run.outbound = cart
		Cart.Site.PALLET_DOCK:
			_run.pack = cart
			pallet_dock = cart
		Cart.Site.SFG_DOCK:
			_run.store = cart
			sfg_dock = cart
		Cart.Site.PACK_WIP:
			_run.pack = cart
			pack_dock = cart


func _advance_forklift() -> void:
	forklift.advance(STEP_SECONDS, settings[&"lift_speed"])
	if not forklift.finished():
		return
	match _lift_phase:
		LiftPhase.WAIT:
			_request_forklift_job()
		LiftPhase.TO_PALLET:
			_lift_phase = LiftPhase.PICK_UP
			forklift.work(erp.catalog.logistics.forklift.handling_seconds, Operator.State.LOADING)
		LiftPhase.PICK_UP:
			lift_load = staged_pallets[_lift_pickup_slot]
			staged_pallets[_lift_pickup_slot] = null
			_lift_pickup_slot = -1
			_lift_phase = LiftPhase.TO_STORAGE
			forklift.travel(layout.lift_to_slot(forklift.position, warehouse_reserved_slot),
				Operator.State.DRIVING, "Deliver finished pallet", slot_name(warehouse_reserved_slot))
		LiftPhase.TO_STORAGE:
			_lift_phase = LiftPhase.DROP_OFF
			forklift.work(storage_handling_seconds(warehouse_reserved_slot), Operator.State.UNLOADING)
		LiftPhase.DROP_OFF:
			var return_path := layout.lift_from_slot(warehouse_reserved_slot)
			warehouse[warehouse_reserved_slot] = lift_load
			if erp != null:
				erp.receive_pallet(lift_load)
			lift_load = null
			warehouse_reserved_slot = -1
			forklift_deliveries += 1
			_lift_phase = LiftPhase.RETURN
			forklift.travel(return_path, Operator.State.DRIVING,
				"Return to dispatch lane", "Forklift parking")
		LiftPhase.RETURN:
			forklift.idle()
			_lift_phase = LiftPhase.WAIT


## Time to lift a pallet into the slot and clear the forks: the floor takes the base time, each rack level adds mast travel.
func storage_handling_seconds(slot: int) -> float:
	var rules: Dictionary = erp.catalog.logistics.forklift
	return rules.handling_seconds + rules.seconds_per_level * layout.warehouse_level(slot)


func slot_name(slot: int) -> String:
	var level := layout.warehouse_level(slot)
	var position := slot % layout.warehouse_position_count()
	return "Warehouse slot %02d" % (position + 1) if layout.warehouse_slot_count() == layout.warehouse_position_count() \
		else "Warehouse bay %02d · %s" % [position + 1, "floor" if level == 0 else "level %d" % level]


func _request_forklift_job() -> void:
	for index in staged_pallets.size():
		var pallet := staged_pallets[index]
		if pallet == null or not pallet.full():
			continue
		var slot := warehouse.find(null)
		if slot < 0:
			forklift.task = "Waiting for warehouse space"
			forklift.destination = "Forklift parking"
			return
		warehouse_reserved_slot = slot
		_lift_pickup_slot = index
		_lift_phase = LiftPhase.TO_PALLET
		forklift.travel(layout.route(forklift.position, layout.pallet_approach(index), layout.lift_lane),
			Operator.State.DRIVING, "Collect full pallet", "Palletizing bay %02d" % (index + 1))
		return
	forklift.idle()


func find_operator(id: StringName) -> Operator:
	if erp != null and id == ERP.MATERIAL_HANDLER_ID:
		return erp.material_handler
	if id == forklift.id:
		return forklift
	for worker: Operator in floor_crew:
		if worker.id == id:
			return worker
	return null


func find_cart(id: StringName) -> Cart:
	for cart in carts:
		if cart.id == id:
			return cart
	return null


func _add_progress(operation: String, kg: float) -> void:
	var order := erp.active()
	if not order.has("progress"):
		order.progress = {}
	order.progress[operation] = float(order.progress.get(operation, 0.0)) + kg


func order_wip(id: String) -> Dictionary:
	var run: Dictionary = runs.get(id, {})
	if run.is_empty():
		return {}
	return _stage_wip(erp.orders[id], run)


func erp_wip() -> Dictionary:
	var totals := {}
	for id in runs:
		var stock := order_wip(id)
		for code in stock:
			totals[code] = float(totals.get(code, 0.0)) + stock[code]
	return totals


func erp_pack_wip() -> Dictionary:
	if erp == null or erp.pack_id.is_empty() or pack_wip.quantity <= EPSILON:
		return {}
	return {erp.orders[erp.pack_id].recipe.input: pack_wip.quantity}


func erp_fg() -> Dictionary:
	var totals := {}
	for pallet in warehouse:
		if pallet != null and not pallet.sku.is_empty():
			totals[pallet.sku] = float(totals.get(pallet.sku, 0.0)) + pallet.mass
	return totals
