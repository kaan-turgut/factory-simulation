extends SceneTree
## ChocoERP integration: master data, purchasing and transfers, reservations, MRP, a physical run
## with a mid-run save, changeovers, fleet changes and an order larger than the FG warehouse.

const Line = preload("res://simulation/production_line.gd")
const MRP = preload("res://erp/mrp.gd")
const Save = preload("res://erp/save_game.gd")
const Scheduling = preload("res://erp/scheduling.gd")
const EPS := 1e-6

var _failures := 0


func _initialize() -> void:
	_master_data()
	_purchase_and_transfer()
	_reservations()
	_late_receipt_and_safety()
	_competing_demand()
	_planning_and_manufacturing()
	_changeover()
	_fleet()
	_thousand_box_order()
	print("ChocoERP integration checks, %d failures." % _failures)
	quit(int(_failures > 0))


func _master_data() -> void:
	var catalog := Line.ERP.Catalog.new()
	_check(catalog.error.is_empty(), "Master data validates: " + catalog.error)
	var colors := {}
	for index in range(1001, 1006):
		var code := "FG-%d" % index
		var recipe := Scheduling.recipe(catalog, code, 9)
		_check(recipe.error.is_empty(), code + " has an executable packaging BOM")
		if not recipe.error.is_empty():
			continue
		colors[recipe.spec.package_color] = true
		_near(recipe.spec.pack_kg, 0.1, code + " uses 100 g packs")
		_near(recipe.spec.box_kg, 5.0, code + " uses 5 kg shipping boxes")
		_near(recipe.spec.boxes_per_pallet, 8.0, code + " uses eight-box pallets")
		_near(recipe.needs["PK-BOX-%d" % index], 9.0, code + " uses one carton per box")
		_near(recipe.needs["PK-LABEL-%d" % index], 9.0, code + " uses one label per box")
		_near(recipe.needs["PK-WRAP"], 450.0, code + " uses one wrapper per retail pack")
		_near(recipe.needs["PK-PALLET"], 2.0, code + " rounds up to whole pallets")
		_near(recipe.needs["COATED-%d" % index], 45.0, code + " packs its coated wafers")
		var exploded := catalog.explode(code, 45.0)
		_near(exploded.requirements["RM-COAT-%d" % index], 9.0, code + " explodes 20 % coating")
		# 80 % filled fingers, 80 % of those baked sheets before 6 % trim, sheets from twice their mass of batter.
		_near(exploded.requirements["RM-FLOUR"], 45.0 * 0.8 * 0.8 * 0.44, code + " explodes the flour through the wafer chain")
	_check(colors.size() == 5, "Portfolio distinguishes packaging")
	_check(catalog.clone_product("FG-1002", "FG-1020", "Dark trial").is_empty(), "Clone a stable SKU")
	_check(Scheduling.recipe(catalog, "FG-1020", 4).error.is_empty(), "The clone has a valid packaging recipe")
	_check(not catalog.save_bom("BATTER-01", 1, [{"code": "FG-1002", "qty": 1.0, "unit": "kg", "scrap": 0.0}], true).is_empty(),
		"A BOM cycle is rejected")
	var old_version: int = catalog.boms["FG-1020"].version
	_check(catalog.edit_material("FG-1020", "Dark trial", 0.0, 240.0, true, 0.125, 40, 6).is_empty(), "Dependent product sizes update")
	var edited := Scheduling.recipe(catalog, "FG-1020", 7)
	_check(edited.error.is_empty() and edited.bom_version == old_version + 1, "A changed spec versions its BOM")
	_near(edited.target, 35.0, "Consumer pack weight derives the shipping weight")
	_near(edited.needs["PK-WRAP"], 280.0, "Wrapper BOM follows the packs per carton")


func _purchase_and_transfer() -> void:
	var line := _line()
	var b := line.erp
	var opening_coating := b.stock("RM-COAT-1002", "RM-WH")
	var po := b.purchase("SUP-02", "RM-COAT-1002", 12.0)
	_check(po.error.is_empty(), "Create a purchase order")
	_near(b.stock("RM-COAT-1002", "RM-WH"), opening_coating, "A purchase creates no early stock")
	_check(not b.receive(po.id, 5.0).is_empty(), "Early manual receipt is blocked")
	b.now = b.purchases[po.id].due
	_check(b.receive(po.id, 5.0).is_empty() and b.purchases[po.id].status == "Partial", "Partial receipt")
	_check(not b.receive(po.id, 8.0).is_empty(), "Over-receipt is blocked")
	_check(b.receive(po.id, 7.0).is_empty() and b.purchases[po.id].status == "Received", "Complete the remainder")
	_near(b.stock("RM-COAT-1002", "RM-WH"), opening_coating + 12.0, "Actual receipts update stock")
	var opening := b.stock("RM-FLOUR", "RM-WH")
	_check(not b.manual_transfer("RM-FLOUR", 25.0, "RM-WH", "FG-WH", "Not a station").is_empty(), "Transfers only go to station staging")
	_check(b.manual_transfer("RM-FLOUR", 25.0, "RM-WH", "BATTER-IN", "Physical transfer test").is_empty(),
		"Queue a transfer to the batter mixer's staging")
	_near(b.stock("RM-FLOUR", "BATTER-IN"), 0.0, "A transfer does not teleport")
	line.set_playing(true)
	for second in 90:
		line.advance(1.0)
		if b.stock("RM-FLOUR", "TRANSIT") > 0.0:
			break
	_near(b.stock("RM-FLOUR", "TRANSIT"), 25.0, "Material travels on the pallet jack")
	_near(b.stock("RM-FLOUR", "RM-WH"), opening - 25.0, "Pickup decrements the warehouse once")
	var saved := Save.restore(Save.snapshot(line))
	_check(saved.error.is_empty() and saved.line.erp.material_handler.state == Line.Operator.State.MOVING_PALLET_JACK,
		"A supply trip survives save and load")
	if not saved.error.is_empty():
		return
	line = saved.line
	b = line.erp
	line.set_playing(true)
	line.advance(200.0)
	_near(b.stock("RM-FLOUR", "BATTER-IN"), 25.0, "Travel and handling complete the transfer")
	_near(b.stock("RM-FLOUR", "TRANSIT"), 0.0, "Transit is cleared after the drop")
	_near(b.reservations["RM-FLOUR"], 0.0, "The transfer reservation is released")
	_check(not b.adjust("RM-FLOUR", -100000.0, "Count").is_empty(), "Negative inventory is rejected")


func _reservations() -> void:
	var line := _line()
	var b := line.erp
	var opening := b.stock("RM-COAT-1001", "RM-WH")
	var id: String = b.create_order("TEMPERED-1001", 8.0, 400.0, 5).id
	_check(b.release(id).is_empty(), "Release a fully covered order")
	_check(not b.release(id).is_empty(), "Release is not repeatable")
	_near(b.reservations["RM-COAT-1001"], 8.0, "Release reserves the exact coating quantity")
	_near(b.stock("RM-COAT-1001", "RM-WH"), opening, "Release does not consume physical stock")
	_check(not b.adjust("RM-COAT-1001", -opening, "Count").is_empty(), "Adjustment protects reservations")
	_check(not b.transition(id, "Closed").is_empty(), "A released order cannot close directly")
	var plan := MRP.new()
	plan.run(b, line.erp_fg())
	_check(not plan.proposals.values().any(func(item: Dictionary) -> bool: return item.code == "RM-COAT-1001"),
		"MRP buys nothing for an order that is already covered")
	_check(b.transition(id, "Cancelled").is_empty(), "Cancel a released order")
	_near(b.reservations["RM-COAT-1001"], 0.0, "Cancellation releases the reservation")


func _late_receipt_and_safety() -> void:
	var line := _line()
	var b := line.erp
	b.adjust("RM-COAT-1002", -b.stock("RM-COAT-1002", "RM-WH"), "Shortage test")
	var material: Dictionary = b.catalog.materials["RM-COAT-1002"]
	material.minimum = 2.0
	material.lead = 120.0
	b.create_demand("FG-1002", 2, 300.0)
	var plan := MRP.new()
	plan.run(b, {})
	var buys := plan.proposals.values().filter(func(item: Dictionary) -> bool: return item.code == "RM-COAT-1002")
	_check(buys.size() == 1 and buys[0].qty >= 4.0, "MRP replenishes the need plus safety stock (%s)" % (buys[0].qty if not buys.is_empty() else -1))
	if buys.is_empty():
		return
	_check(not plan.exceptions.is_empty(), "A plan that cannot make the date raises exceptions")
	_check(plan.convert(buys[0].id, b, {}).error.is_empty(), "Convert the purchase proposal")
	_check(not plan.proposals.values().any(func(item: Dictionary) -> bool: return item.code == "RM-COAT-1002"),
		"The open purchase order nets the need without a duplicate")


func _competing_demand() -> void:
	var line := _line()
	var book := line.erp
	book.create_demand("FG-1001", 8, 8000.0)
	var plan := MRP.new()
	plan.run(book, {})
	var first: Array = plan.proposals.values().filter(func(item: Dictionary) -> bool: return item.code == "FG-1001")
	_check(first.size() == 1 and plan.convert(first[0].id, book, {}).error.is_empty(), "Convert the first demand's packaging order")
	book.create_demand("FG-1001", 8, 9000.0)
	plan.run(book, {})
	_check(plan.proposals.values().filter(func(item: Dictionary) -> bool: return item.code == "FG-1001").size() == 1,
		"A second demand cannot reuse the first demand's future output")


## A coated product from purchase to dispatch on a moved coating kitchen, with a save mid-run.
func _planning_and_manufacturing() -> void:
	var layout := Line.Layout.new()
	_check(layout.move(&"CoatingKitchen", Vector2i(115, 58), 0).is_empty(), "The ERP uses the placed factory layout")
	var line := Line.new(layout)
	line.enable_erp()
	var b := line.erp
	b.supply_risk.enabled = false
	b.adjust("RM-COAT-1002", -b.stock("RM-COAT-1002", "RM-WH"), "Shortage test")
	var demand := b.create_demand("FG-1002", 13, 7200.0)
	var plan := MRP.new()
	var converted := plan.convert_all(b, line.erp_fg())
	_check(converted.failed.is_empty(), "Every proposal converts: " + str(converted.failed))
	_check(b.purchases.values().any(func(po: Dictionary) -> bool: return po.code == "RM-COAT-1002"), "MRP buys the missing dark coating")
	var temper: Dictionary = b.orders.values().filter(func(o: Dictionary) -> bool: return o.code == "TEMPERED-1002")[0]
	_check("RM-COAT-1002" in b.release(temper.id), "Release names the missing ingredient")
	line.set_playing(true)
	line.advance(60.0)
	_check(line.warehouse_count() == 0 and not line.runs.has(temper.id), "No production without release")
	b.auto_release = true
	var path := "user://choco-erp-test-%d.save" % OS.get_process_id()
	var saved_at := -1.0
	var copy: Line = null
	for step in 120:
		line.advance(120.0)
		if copy == null and line.runs.size() >= 2:
			_check(Save.save(line, path).is_empty(), "Write a versioned local save mid-run")
			var loaded := Save.load_line(path)
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
			_check(loaded.error.is_empty(), "Load the saved documents, inventory, jobs and layout: " + String(loaded.get("error", "")))
			if loaded.error.is_empty():
				copy = loaded.line
				saved_at = b.now
				_check(not copy.playing and copy.layout.objects[&"CoatingKitchen"].cell == Vector2i(115, 58), "Restore paused with the same placement")
				copy.set_playing(true)
		elif copy != null:
			copy.advance(120.0)
		if b.orders.values().all(func(o: Dictionary) -> bool: return o.status == "Completed"):
			break
	_check(saved_at > 0.0 and copy != null, "A save was taken while two stages ran")
	if copy != null:
		while copy.elapsed_ticks < line.elapsed_ticks:
			copy.advance(Line.STEP_SECONDS)
		_check(Save.snapshot(copy) == Save.snapshot(line), "The reload resumes with exact stock, jobs and movement IDs")
	var order: Dictionary = b.orders.values().filter(func(o: Dictionary) -> bool: return o.code == "FG-1002")[0]
	_check(order.status == "Completed" and order.received == 13 and order.packed == 13, "The finished goods arrive through the forklift before completion")
	_check(b.demands[demand.id].get("converted", "") == order.id or order.get("demand", "") == demand.id, "The packaging order is linked to its demand")
	_near(order.received_kg, 65.0, "Finished quantity in kg")
	_near(line.erp_fg().get("FG-1002", 0.0), 65.0, "ERP reads physical warehouse stock")
	_check(line.warehouse_count() == 2, "The final partial pallet occupies real warehouse space")
	_near(order.consumed.get("PK-BOX-1002", 0.0), 13.0, "Cartons are consumed as boxes form")
	_near(order.consumed.get("PK-WRAP", 0.0), 650.0, "Film is consumed as retail packs form")
	_near(order.consumed.get("PK-PALLET", 0.0), 2.0, "Actual pallets are consumed")
	var coating := 0.0
	for row in b.orders.values():
		coating += float(row.consumed.get("RM-COAT-1002", 0.0))
	_check(coating >= 13.0 - EPS, "The kitchen melts at least the coating the wafers need (%.2f kg)" % coating)
	var ids := {}
	var fg_kg := 0.0
	for row in b.movements:
		_check(not ids.has(row.id), "Movement ID %s is unique" % row.id)
		ids[row.id] = true
		if row.type == "FG Receipt" and row.document == order.id:
			fg_kg += row.qty
	_near(fg_kg, 65.0, "The order document traces its warehouse receipts")
	_check(line.erp_wip().is_empty(), "WIP drains when every order completes")
	_check(b.transition(order.id, "Closed").is_empty(), "A completed document can close")
	_check(line.dispatch(false) == 1, "Dispatch removes one physical pallet")
	_near(line.erp_fg().get("FG-1002", 0.0), 25.0, "ERP dispatch derives from the pallet inventory")
	for stock in b.balances.values():
		for value in stock.values():
			_check(value >= 0.0, "All stock stays nonnegative")


## A coating change in the kitchen costs its changeover before the next melt.
func _changeover() -> void:
	var line := _line()
	var b := line.erp
	var first: String = b.create_order("TEMPERED-1001", 40.0, 0.0, 1).id
	var second: String = b.create_order("TEMPERED-1002", 40.0, 0.0, 1).id
	_check(b.release(first).is_empty() and b.release(second).is_empty(), "Queue two coatings on the kitchen")
	line.set_playing(true)
	for step in 200:
		line.advance(10.0)
		if b.orders[second].status == "In Progress":
			break
	var machine: Line.Machine = line.cell_machines[&"CoatingKitchen"]
	_check(b.orders[first].status == "Completed" and line.runs.has(second) and line.runs[second].setup > 0.0,
		"A different coating starts a changeover")
	line.advance(5.0)
	_check(machine.state == Line.Machine.State.SETUP, "The kitchen visibly enters Setup")
	var produced: float = line.runs[second].cell.produced
	line.advance(60.0)
	_near(line.runs[second].cell.produced, produced, "Setup blocks processing")
	for step in 120:
		line.advance(10.0)
		if b.orders[second].status == "Completed":
			break
	_check(b.orders[second].status == "Completed", "The second coating completes after its changeover")
	_near(b.stock("TEMPERED-1001", "COAT-TANK"), 40.0, "The first coating stays separate")
	_near(b.stock("TEMPERED-1002", "COAT-TANK"), 40.0, "The second coating stays separate")


func _fleet() -> void:
	var line := _line()
	_check(line.set_setting(&"floor_count", 2.0) and line.sync_fleet() and line.floor_crew.size() == 2, "A smaller crew applies while idle")
	var restored := Save.restore(Save.snapshot(line))
	_check(restored.error.is_empty() and restored.line.floor_crew.size() == 2 and restored.line.settings[&"floor_count"] == 2.0,
		"Saves preserve a chosen crew size")


## 1,000 boxes from stock: the 96-pallet warehouse fills, the order waits, dispatch lets it finish.
func _thousand_box_order() -> void:
	var line := _line()
	var book := line.erp
	book._post("COATED-1001", 5000.0, "", "SFG-WH", "Adjustment", "TEST", "Large order fixture")
	book.catalog.storage_capacity["SFG-WH"].capacity_kg = 10000.0
	var created: Dictionary = book.create_order("FG-1001", 1000.0, 0.0, 1, "FG-1001/WC-PKG-01")
	_check(created.error.is_empty() and book.release(created.id).is_empty(), "Release 1,000 boxes from stock")
	var id: String = created.get("id", "")
	line.set_playing(true)
	for interval in 200:
		line.advance(600.0)
		if line.warehouse_count() == 96:
			break
	_check(line.warehouse_count() == 96 and book.orders[id].status == "In Progress", "A full physical warehouse holds a large order")
	for interval in 400:
		line.dispatch(true)
		line.advance(600.0)
		if book.orders[id].status == "Completed":
			break
	var order: Dictionary = book.orders[id]
	_check(order.status == "Completed" and order.received == 1000, "Dispatch lets the 1,000-box order finish")
	_near(order.received_kg, 5000.0, "The 1,000-box order ships its full mass")
	_near(order.consumed.get("COATED-1001", 0.0), 5000.0, "The large order consumes its reserved wafers exactly")
	_check(line.erp_wip().is_empty(), "The large order drains all WIP")


func _line() -> Line:
	var line := Line.new()
	line.enable_erp()
	line.erp.supply_risk.enabled = false
	return line


func _near(actual: float, expected: float, message: String) -> void:
	_check(absf(actual - expected) < 1e-3, "%s (%.6f vs %.6f)" % [message, actual, expected])


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
