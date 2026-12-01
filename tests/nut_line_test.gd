extends SceneTree
## Run with: godot --headless --path . --script res://tests/nut_line_test.gd
## Panned nuts and dragées: master data, the roast → pan coat → pouch pack chain on the
## coating pans the gum line also uses, the nut allergen clean-down, and adding the family
## to saves made before it existed.

const Line = preload("res://simulation/production_line.gd")
const API = preload("res://agent/agent_api.gd")
const Save = preload("res://erp/save_game.gd")
const Schedule = preload("res://erp/scheduling.gd")
const Standards = preload("res://erp/production_standards.gd")

const NUT_EQUIPMENT := ["NutRoaster", "PouchPacker"]
const NUT_PREFIXES := ["FG-40", "ROAST-", "PANNED-", "DRAGEE-", "RM-NUT-", "RM-GLAZE", "PK-FILM-40", "PK-BOX-40", "PK-LABEL-40"]
const PANNED := ["PANNED-HAZEL-MILK", "PANNED-ALMOND-DARK", "PANNED-PEANUT-RAINBOW", "DRAGEE-ALMOND"]

var _failures := 0


func _initialize() -> void:
	_master_data()
	_production_chain()
	_allergen_clean()
	_older_save()
	_legacy_plan()
	print("Panned nuts line: %d failures." % _failures)
	quit(int(_failures > 0))


func _master_data() -> void:
	var line := Line.new(Line.Layout.new())
	line.enable_erp()
	_check(line.validation_error.is_empty(), "Nut master data and layout validate: " + line.validation_error)
	if not line.validation_error.is_empty():
		return
	var catalog = line.erp.catalog
	var products: Array = catalog.materials.keys().filter(func(code: String) -> bool: return code.begins_with("FG-40"))
	_check(products.size() == 4, "Four panned nut products")
	for code in products:
		_check(catalog.materials[code].family == "Panned nuts" and catalog.materials[code].cleaning_group == "nuts",
			code + " is a panned nut in the nut cleaning group")
		_check(FileAccess.file_exists("res://assets/cartons/%s.png" % code), code + " has printed carton art")
		_check(FileAccess.file_exists("res://assets/nuts/pouch_%s.png" % code), code + " has printed pouch art")
	var flow := ", ".join(catalog.manufacturing_flow("FG-4001"))
	_check(flow.contains("ROAST-HAZEL") and flow.contains("PANNED-HAZEL-MILK"),
		"Hazelnuts are roasted, then panned in milk chocolate")
	_check(Schedule.stage_for(catalog, "ROAST-ALMOND") == "nut_roast" and Schedule.stage_for(catalog, "DRAGEE-ALMOND") == "gum_coat",
		"Roasting and pan coating stages")
	for code in PANNED:
		_check(Schedule.alternatives(catalog, code, 40.0, 0.0).size() == 3, "All three coating pans can coat " + code)
	_check(catalog.boms["PANNED-HAZEL-MILK"].parts.any(func(part: Dictionary) -> bool: return part.code == "RM-COAT-1001"),
		"Panned hazelnuts share the enrobers' milk coating")
	_check(Schedule.alternatives(catalog, "FG-4003", 4.0, 0.0).size() == 1, "Only the pouch packer packs nuts")
	for id in NUT_EQUIPMENT:
		_check(line.cell_machines.has(StringName(id)), "Cell machine for " + id)
	var room: Dictionary = line.erp.raw_warehouse()
	_check(room.used <= room.capacity, "Opening stock with nuts fits the raw warehouse (%d / %d)" % [room.used, room.capacity])


func _production_chain() -> void:
	var api := API.new()
	var line: Line = api.line
	var book = line.erp
	book.supply_risk.enabled = false
	var hazel_before: float = book.stock("RM-NUT-HAZEL", "RM-WH")
	var milk_before: float = book.stock("RM-COAT-1001", "RM-WH")
	var syrup_before: float = book.stock("RM-SYRUP-SUGAR", "RM-WH")
	for row in [["FG-4001", 6], ["FG-4003", 6], ["FG-4004", 6]]:
		api.handle({"cmd": "create_demand", "args": {"code": row[0], "boxes": row[1], "due": 30000}})
	api.handle({"cmd": "run_mrp", "args": {}})
	var created: Array = api.handle({"cmd": "convert_all", "args": {}}).get("created", [])
	# Hazelnut, peanut and almond roasts; three pan batches; three pack orders.
	_check(created.size() == 9, "MRP plans roast, pan and pack orders for three products (%d)" % created.size())
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	var roasting := false
	var pan_charged := false
	var packing := false
	for step in 90:
		api.handle({"cmd": "advance", "args": {"seconds": 600}})
		var roaster = line.active_cell(&"NutRoaster")
		roasting = roasting or (roaster != null and roaster.remaining > 0.0)
		for id in [&"GumPan01", &"GumPan02", &"GumPan03"]:
			var cell = line.active_cell(id)
			pan_charged = pan_charged or (cell != null and cell.remaining > 0.0 and cell.batch_output > 0.0
				and line.order_at(id).code in PANNED)
		var packer = line.active_cell(&"PouchPacker")
		packing = packing or (packer != null and packer.machine.state == Line.Machine.State.RUNNING)
		if created.all(func(id: String) -> bool: return book.orders[id].status == "Completed"):
			break
	_check(created.all(func(id: String) -> bool: return book.orders[id].status == "Completed"), "Every nut order completes")
	_check(roasting, "The roaster runs batches of kernels")
	_check(pan_charged, "A coating pan charges roasted kernels from its input stock")
	_check(packing, "The pouch packer runs")
	var boxes := {}
	for pallet in line.warehouse:
		if pallet != null:
			boxes[pallet.sku] = int(boxes.get(pallet.sku, 0)) + pallet.boxes
	_check(boxes.get("FG-4001", 0) == 6 and boxes.get("FG-4003", 0) == 6 and boxes.get("FG-4004", 0) == 6,
		"Six boxes of each nut product reach the warehouse (%s)" % boxes)
	var order_of := func(code: String) -> Dictionary:
		return book.orders[created.filter(func(id: String) -> bool: return book.orders[id].code == code)[0]]
	var hazel: Dictionary = order_of.call("ROAST-HAZEL")
	_check(is_equal_approx(snappedf(hazel_before - book.stock("RM-NUT-HAZEL", "RM-WH"), 0.001), snappedf(hazel.recipe.target, 0.001)),
		"Hazelnut kernel use matches the roast")
	var milk: float = order_of.call("PANNED-HAZEL-MILK").recipe.target * 0.57 + order_of.call("PANNED-PEANUT-RAINBOW").recipe.target * 0.40
	_check(is_equal_approx(snappedf(milk_before - book.stock("RM-COAT-1001", "RM-WH"), 0.001), snappedf(milk, 0.001)),
		"Milk coating use matches the panning BOMs")
	var sugar: float = order_of.call("PANNED-PEANUT-RAINBOW").recipe.target * 0.26 + order_of.call("DRAGEE-ALMOND").recipe.target * 0.47
	_check(is_equal_approx(snappedf(syrup_before - book.stock("RM-SYRUP-SUGAR", "RM-WH"), 0.001), snappedf(sugar, 0.001)),
		"Sugar syrup use matches the panning BOMs")
	_check(book.balances.has("NUT-IN") and book.balances.has("NUT-PACK-IN"), "Nut staging locations are in the ledger")


func _allergen_clean() -> void:
	var line := Line.new(Line.Layout.new())
	line.enable_erp()
	var catalog = line.erp.catalog
	var nuts: Dictionary = catalog.materials["PANNED-HAZEL-MILK"]
	var gum: Dictionary = catalog.materials["PELLET-SPEAR-SF"]
	var fruit: Dictionary = catalog.materials["FRUIT-STRAW"]
	_check(Standards.changeover(catalog, nuts, gum, "gum_coat") >= 1200.0, "Nuts to sugar-free gum needs the allergen clean")
	_check(Standards.changeover(catalog, nuts, fruit, "gum_coat") >= 1200.0, "Nuts to kids gum needs the allergen clean")
	_check(Standards.changeover(catalog, gum, nuts, "gum_coat") < 1200.0, "Gum to nuts needs no allergen clean")
	_check(Standards.changeover(catalog, nuts, catalog.materials["DRAGEE-ALMOND"], "gum_coat") < 1200.0,
		"Nut to nut stays a shell change")


func _older_save() -> void:
	# A save written before the nut family: catalog, ledger locations and layout rows removed.
	# Saves from before this family are on the aisle plan.
	var line := Line.new(Line.Layout.new(Vector2i.ZERO, "", {}, false, "aisle-v1"))
	line.enable_erp()
	var data := Save.snapshot(line)
	for field in ["materials", "boms", "routings", "production_versions", "standards"]:
		for key in data.catalog[field].keys():
			var code: String = data.catalog[field][key].get("material", data.catalog[field][key].get("product", key)) \
				if field in ["standards", "production_versions"] else key
			if field == "routings":
				code = data.catalog[field][key].operations[0].output
			if NUT_PREFIXES.any(func(prefix: String) -> bool: return code.begins_with(prefix)):
				data.catalog[field].erase(key)
	for id in data.catalog.work_centers.keys():
		var center: Dictionary = data.catalog.work_centers[id]
		if center.equipment in NUT_EQUIPMENT:
			data.catalog.work_centers.erase(id)
			continue
		center.materials = center.materials.filter(func(code: String) -> bool: return code not in PANNED)
		center.categories = center.categories.filter(func(family: String) -> bool: return family != "Panned nuts")
	data.catalog.scheduling.stages.erase("nut_roast")
	var pans: Dictionary = data.catalog.scheduling.stages.gum_coat
	pans.materials = pans.materials.filter(func(code: String) -> bool: return code not in PANNED)
	data.catalog.scheduling.stages.pack.centers.erase("WC-PKG-05")
	for id in ["NUT-ALLERGEN", "ROAST-NUT"]:
		data.catalog.changeovers.erase(id)
	for location in ["NUT-IN", "NUT-PACK-IN"]:
		data.catalog.locations.erase(location)
		data.erp.balances.erase(location)
	for location in data.erp.balances.values():
		for code in location.keys():
			if NUT_PREFIXES.any(func(prefix: String) -> bool: return code.begins_with(prefix)):
				location.erase(code)
	for supplier in data.catalog.suppliers.values():
		supplier.codes = supplier.codes.filter(func(code: String) -> bool:
			return not NUT_PREFIXES.any(func(prefix: String) -> bool: return code.begins_with(prefix)))
	data.catalog.suppliers.erase("SUP-06")
	data.layout.objects = data.layout.objects.filter(func(row: Dictionary) -> bool: return row.id not in NUT_EQUIPMENT)
	for id in NUT_EQUIPMENT:
		data.plan.erase(StringName(id))
	# The owner moved equipment into both default spots of the nut line.
	data.plan[&"Spreader"] = [Vector2i(56, 33), 0]
	var restored := Save.restore(data)
	_check(restored.error.is_empty(), "An older save loads with the nut family added")
	if not restored.error.is_empty():
		printerr(restored.error)
		return
	var loaded: Line = restored.line
	var catalog = loaded.erp.catalog
	_check(catalog.materials.has("FG-4004") and catalog.work_centers.has("WC-RST-01") and catalog.work_centers.has("WC-PKG-05")
		and catalog.scheduling.stages.has("nut_roast") and "DRAGEE-ALMOND" in catalog.work_centers["WC-PAN-02"].materials
		and "Panned nuts" in catalog.work_centers["WC-PAN-02"].categories,
		"Nut products, work centers, stages and pan eligibility are merged")
	_check(catalog.changeovers.has("NUT-ALLERGEN") and catalog.suppliers.has("SUP-06")
		and "RM-GLAZE" in catalog.suppliers["SUP-05"].codes, "Allergen rule and nut suppliers are merged")
	_check(is_equal_approx(loaded.erp.stock("RM-NUT-HAZEL", "RM-WH"), catalog.opening["RM-NUT-HAZEL"]), "New kernels get opening stock")
	_check(loaded.layout.objects[&"Spreader"].cell == Vector2i(56, 33), "Saved placements are kept")
	_check(loaded.layout.objects[&"NutRoaster"].cell != Vector2i(56, 33) and loaded.layout.validate().is_empty(),
		"The roaster moves clear of the saved layout and the plan validates")
	_check(loaded.erp.create_order("FG-4002", 4, loaded.erp.now, 5, "").error.is_empty(), "Nut orders can be planned in the older save")


func _legacy_plan() -> void:
	var line := Line.new(Line.Layout.new(Vector2i.ZERO, "", {}, true))
	line.enable_erp()
	_check(line.validation_error.is_empty(), "The original floor plan validates with the nut line: " + line.validation_error)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
