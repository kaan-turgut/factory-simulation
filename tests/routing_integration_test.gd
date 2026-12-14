extends SceneTree
## External master-data validation, production versions, independent resource commitments and the
## coated-cart path into Packaging 01.

const Line = preload("res://simulation/production_line.gd")
const Catalog = Line.ERP.Catalog
const Master = Catalog.Master
const Save = preload("res://erp/save_game.gd")

var _failures := 0


func _initialize() -> void:
	_master_data()
	_versions()
	_parallel()
	_coated_transport()
	print("Alternative routing integration checks, %d failures." % _failures)
	quit(int(_failures > 0))


func _master_data() -> void:
	var catalog := Catalog.new()
	var plan := Line.Layout.new()
	_check(catalog.error.is_empty() and plan.validate().is_empty(), "External catalog and layout are valid")
	_check(not catalog.routings.has("WAFER-01") and catalog.work_centers.size() == 21, "Single-stage routings only, twenty-one work centers")
	var folder := "user://routing-fixtures-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	for file in DirAccess.get_files_at(Master.PROJECT_PATH):
		if file.ends_with(".json"):
			DirAccess.copy_absolute(ProjectSettings.globalize_path(Master.PROJECT_PATH.path_join(file)),
				ProjectSettings.globalize_path(folder.path_join(file)))
	var schedule_path := folder.path_join("scheduling.json")
	var schedule_copy := FileAccess.get_file_as_string(schedule_path)
	var broken_calendar: Dictionary = JSON.parse_string(schedule_copy)
	broken_calendar.stages.bake = null
	_write(schedule_path, JSON.stringify(broken_calendar))
	_check("scheduling.json [bake]" in Catalog.new(folder).error, "Report an invalid stage definition")
	_write(schedule_path, schedule_copy)
	var external := Catalog.new(folder)
	var path := folder.path_join("work_centers.json")
	var centers: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var index := centers.find(centers.filter(func(row: Dictionary) -> bool: return row.id == "WC-WBL-02")[0])
	centers[index].technical.internal_kg = 55
	_write(path, JSON.stringify(centers))
	_check(external.work_centers["WC-WBL-02"].technical.internal_kg == 50
		and Catalog.new(folder).work_centers["WC-WBL-02"].technical.internal_kg == 55,
		"Editing JSON affects a new registry and leaves the running registry stable")
	centers[index].technical.internal_kg = -1
	_write(path, JSON.stringify(centers))
	_check("WC-WBL-02].technical.internal_kg" in Catalog.new(folder).error, "Reject an invalid technical capacity")
	_write(path, "{bad")
	_check("work_centers.json:" in Catalog.new(folder).error, "Report a JSON parse error with the filename")
	centers[index].technical.internal_kg = 50
	centers[index].id = centers[index - 1].id
	_write(path, JSON.stringify(centers))
	_check("duplicate identifier" in Catalog.new(folder).error, "Reject duplicate work center IDs")
	centers[index].id = "WC-WBL-02"
	_write(path, JSON.stringify(centers))
	path = folder.path_join("routings.json")
	var routes: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	routes[0].operations[0].work_center = "MISSING"
	_write(path, JSON.stringify(routes))
	_check("%s].operations[0]" % routes[0].id in Catalog.new(folder).error, "Report a broken routing reference")
	DirAccess.copy_absolute(ProjectSettings.globalize_path(Master.PROJECT_PATH.path_join("routings.json")),
		ProjectSettings.globalize_path(path))
	path = folder.path_join("production_versions.json")
	var versions: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var hazelnut: Dictionary = versions.filter(func(row: Dictionary) -> bool: return row.product == "COATED-1004")[0]
	hazelnut.routing = "ROUTE-COATED-1001-WC-COL-02"
	_write(path, JSON.stringify(versions))
	_check("do not match" in Catalog.new(folder).error, "Reject a version that puts hazelnut coating on Coating Line 02")
	DirAccess.copy_absolute(ProjectSettings.globalize_path(Master.PROJECT_PATH.path_join("production_versions.json")),
		ProjectSettings.globalize_path(path))
	path = folder.path_join("boms.json")
	var boms: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	for bom in boms:
		if bom.parent == "BATTER-01":
			bom.parts[0].code = "BAKED-01"
	_write(path, JSON.stringify(boms))
	_check("circular BOM" in Catalog.new(folder).error, "Reject a circular external BOM")
	path = folder.path_join("factory_layout.json")
	var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	for item in layout.objects:
		if item.id == "BakingLine02":
			item.ports.output_dock = [0, 0, 0]
	_write(path, JSON.stringify(layout))
	_check("obstructed" in Line.Layout.new(Vector2i.ZERO, folder).validate(), "Reject an unreachable dock")
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.path_join(file)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))


func _versions() -> void:
	var line := _line()
	var book := line.erp
	var denied := book.create_order("COATED-1004", 20.0, 0, 1, "COATED-1004/WC-COL-02")
	_check(not denied.error.is_empty(), "A version the product does not have is rejected")
	var order := book.create_order("COATED-1001", 20.0, 0, 1)
	_check(order.error.is_empty() and book.orders[order.id].center == "WC-COL-01", "The default version takes Coating Line 01")
	if not order.error.is_empty():
		return
	_check(book.select_version(order.id, "COATED-1001/WC-COL-02").is_empty(), "Override the version before release")
	_check(book.orders[order.id].route.operations[0].equipment == "CoatingLine02", "The version assigns Coating Line 02")
	book._post("CUT-CLS", 16.0, "", "SFG-WH", "Adjustment", "TEST", "Routing test")
	book._post("TEMPERED-1001", 4.0, "", "COAT-TANK", "Adjustment", "TEST", "Routing test")
	_check(book.release(order.id).is_empty(), "Release validates version and materials")
	var frozen: Dictionary = book.orders[order.id].route.duplicate(true)
	book.catalog.routings["ROUTE-COATED-1001-WC-COL-02"].operations[0].handling = "Changed"
	book.catalog.work_centers["WC-COL-02"].technical.internal_kg = 10
	_check(not book.select_version(order.id, "COATED-1001/WC-COL-01").is_empty(), "A released version is locked")
	_check(book.orders[order.id].route == frozen, "Changing the routing or work center leaves the released snapshot unchanged")
	book.catalog.work_centers["WC-WBL-01"].available = false
	var fallback := book.create_order("BAKED-01", 20.0, 0, 1)
	_check(fallback.error.is_empty() and book.orders[fallback.id].center == "WC-WBL-02", "The default version skips an offline line")
	book.catalog.work_centers["WC-COL-01"].available = false
	_check(not book.create_order("COATED-1004", 20.0, 0, 1).error.is_empty(),
		"A material without an available compatible center cannot be routed")


## Both baking lines run at once from the shared batter tank; a third order on one of them queues.
func _parallel() -> void:
	var line := _line()
	var book := line.erp
	book._post("BATTER-01", 400.0, "", "BATTER-TANK", "Adjustment", "TEST", "Routing test")
	var first := book.create_order("BAKED-01", 60.0, 0, 1, "BAKED-01/WC-WBL-01")
	var second := book.create_order("BAKED-01", 50.0, 0, 2, "BAKED-01/WC-WBL-02")
	var waiting := book.create_order("BAKED-01", 40.0, 0, 3, "BAKED-01/WC-WBL-01")
	_check(first.error.is_empty() and second.error.is_empty() and waiting.error.is_empty(), "Create orders on both baking lines")
	if not first.error.is_empty() or not second.error.is_empty() or not waiting.error.is_empty():
		return
	for document in [first, second, waiting]:
		_check(book.release(document.id).is_empty(), "Release " + document.id)
	line.set_playing(true)
	var parallel := false
	var queued := false
	var destinations := {}
	var snapshot := {}
	for tick in 40000:
		line.advance(Line.STEP_SECONDS)
		if book.orders[first.id].status == "In Progress" and book.orders[second.id].status == "In Progress":
			parallel = true
			queued = queued or book.orders[waiting.id].status == "Released"
			if snapshot.is_empty() and line.runs[first.id].cell.inside > 0.0:
				snapshot = Save.snapshot(line)
		for task in line.floor_assignments.values():
			if task.kind == Line.JobKind.MOVE_CART and task.site == Line.Cart.Site.CELL_OUT:
				destinations[task.run] = task.point
		if book.orders[waiting.id].status == "Completed":
			break
	_check(parallel and queued, "Both lines run together and an order for a busy line queues")
	_check(destinations.get(first.id) == line.layout.port(&"BakingLine01", &"output_dock")
		and destinations.get(second.id) == line.layout.port(&"BakingLine02", &"output_dock"), "Carts collect from the assigned lines")
	_check(is_equal_approx(book.orders[first.id].received_kg, 60.0) and is_equal_approx(book.orders[second.id].received_kg, 50.0)
		and is_equal_approx(book.stock("BAKED-01", "SFG-WH"), 150.0) and line.erp_wip().is_empty(), "Every order's sheets arrive separately")
	_check(is_equal_approx(book.stock("BATTER-01", "BATTER-TANK"), 100.0), "The lines drew exactly 300 kg of batter from the tank")
	if snapshot.is_empty():
		return
	var restored := Save.restore(snapshot)
	_check(restored.error.is_empty(), "A save restores concurrent commitments")
	if restored.error.is_empty():
		var resumed: Line = restored.line
		resumed.set_playing(true)
		resumed.advance(line.elapsed_seconds() - resumed.elapsed_seconds())
		_check(Save.snapshot(resumed) == Save.snapshot(line), "A parallel restore preserves exact jobs, material and ledger")


## Packaging 01 is fed by coated carts through Packaging WIP; a small buffer takes part of a cart.
func _coated_transport() -> void:
	var line := _line()
	line.erp._post("COATED-1001", 65.0, "", "SFG-WH", "Adjustment", "TEST", "Routing test")
	line.set_setting(&"pack_wip_capacity", 8.0)
	line.set_setting(&"coated_cart_capacity", 17.0)
	var order := line.erp.create_order("FG-1001", 13, 0, 1, "FG-1001/WC-PKG-01")
	if not order.error.is_empty() or not line.erp.release(order.id).is_empty():
		_check(false, "Create a coated transport order")
		return
	line.set_playing(true)
	var in_transit := {}
	var in_buffer := {}
	for tick in 20000:
		line.advance(Line.STEP_SECONDS)
		for cart in line.carts:
			if cart.coated and cart.site == Line.Cart.Site.TRANSIT and cart.stock.quantity > 0.0 and in_transit.is_empty():
				_check(cart.order_id == order.id, "A loaded cart keeps its production order")
				in_transit = Save.snapshot(line)
		if line.pack_dock != null and line.pack_dock.stock.quantity > 0.0 and is_equal_approx(line.pack_wip.quantity, 8.0) and in_buffer.is_empty():
			_check(line.erp_pack_wip() == {"COATED-1001": 8.0}, "The physical packaging buffer posts stock at PACK-WIP")
			_check(not line.set_setting(&"pack_wip_capacity", 7.0), "Capacity cannot drop below the stock on hand")
			in_buffer = Save.snapshot(line)
		if line.erp.orders[order.id].status == "Completed":
			break
	_check(not in_buffer.is_empty(), "A small packaging buffer unloads only part of the cart")
	_check(is_equal_approx(line.warehouse_mass(), 65.0) and line.erp_wip().is_empty(),
		"The cart-fed order completes with its full mass and no residual WIP")
	var delivered := 0.0
	for movement in line.erp.movements:
		if movement.document == order.id and movement.to == "PACK-WIP":
			delivered += movement.qty
	_check(is_equal_approx(delivered, 65.0), "Coated cart unloading is posted once per delivered quantity")
	for snapshot in [in_transit, in_buffer]:
		if snapshot.is_empty():
			continue
		var restored := Save.restore(snapshot)
		_check(restored.error.is_empty(), "Restore the cart or WIP buffer during packaging")
		if restored.error.is_empty():
			var resumed: Line = restored.line
			resumed.set_playing(true)
			resumed.advance(line.elapsed_seconds() - resumed.elapsed_seconds())
			_check(Save.snapshot(resumed) == Save.snapshot(line), "A packaging restore preserves carts, WIP and the ledger")


func _line() -> Line:
	var line := Line.new()
	line.enable_erp()
	line.erp.supply_risk.enabled = false
	return line


func _write(path: String, contents: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(contents)
	file.close()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
