extends SceneTree

const SCENE = preload("res://scenes/factory.tscn")

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var factory := SCENE.instantiate()
	factory.resume_saved = false
	root.add_child(factory)
	await process_frame
	var terminal = factory.terminal
	var laptop := _button(factory, "ERP")
	_check(laptop != null and laptop.is_visible_in_tree(), "Laptop is available in the factory")
	if laptop == null:
		quit(1)
		return
	factory._set_playing(true)
	laptop.pressed.emit()
	await create_timer(0.55).timeout
	_check(terminal.is_open() and terminal._shell.scale.is_equal_approx(Vector2.ONE), "Laptop opens and animates")
	_check(factory.line.playing and factory.line.elapsed_seconds() >= 0.25, "ERP stays live without auto-pause")
	for name in terminal.MODULES:
		var button := _button(terminal, name)
		_check(button != null, "Workspace exists " + name)
		if button != null:
			button.pressed.emit()
			_check(terminal._title.text == name and (terminal._table.get_root() != null or terminal._board.visible), "Workspace loads " + name)
	var book = factory.line.erp
	book.supply_risk.enabled = false
	book._post("COATED-1001", 5.0, "", "SFG-WH", "Adjustment", "TEST", "Scene test wafers")
	var earlier: Dictionary = book.create_order("FG-1001", 1, book.now, 5, "FG-1001/WC-PKG-02")
	if not earlier.error.is_empty() or not book.release(earlier.id).is_empty():
		_check(false, "Create and release an earlier order")
		quit(1)
		return
	for step in 40:
		factory.line.advance(60.0)
		if book.orders[earlier.id].status == "Completed":
			break
	_check(book.orders[earlier.id].status == "Completed", "Earlier order completes before opening Production Orders")
	_button(terminal, "Production Orders").pressed.emit()
	_check(terminal._rows.has(earlier.id), "Production Orders displays completed orders")
	_button(terminal, "Material Requirements Planning").pressed.emit()
	_check(_button(terminal, "Create demand") == null, "MRP no longer creates demands")
	_button(terminal, "Demand Management").pressed.emit()
	_check(_button(terminal, "Create demand") != null and _button(terminal, "Load example demands") != null,
		"Demand Management creates demands")
	var covered: Dictionary = book.create_demand("FG-1001", 1, book.now + 600.0)
	var later: Dictionary = book.create_demand("FG-1001", 2, book.now + 900.0)
	terminal._render()
	_check(terminal._rows.has(covered.id) and terminal._rows[covered.id].get_text(8) == "Met"
		and terminal._rows[covered.id].get_text(5) == "1 / 1", "A demand covered by received boxes reads Met")
	_check(terminal._rows.has(later.id) and terminal._rows[later.id].get_text(8) == "Open"
		and terminal._rows[later.id].get_text(5) == "0 / 2", "A later demand of the same product stays open")
	var overdue: Dictionary = book.create_demand("FG-1002", 1, 0.0)
	terminal._render()
	_check(terminal._rows.has(overdue.id) and terminal._rows[overdue.id].get_text(8) == "Overdue",
		"An uncovered demand past its due time reads Overdue")
	_button(terminal, "Production Orders").pressed.emit()
	_button(terminal, "Create order").pressed.emit()
	await process_frame
	var dialog: ConfirmationDialog
	for child in terminal.get_children():
		if child is ConfirmationDialog:
			dialog = child
	_check(dialog != null and dialog.visible, "Create order opens the stage order form")
	if dialog != null:
		var code := dialog.find_child("code", true, false) as OptionButton
		var quantity := dialog.find_child("quantity", true, false) as LineEdit
		var version := dialog.find_child("version", true, false) as OptionButton
		_check(code != null and version != null and quantity != null, "The form asks for material, quantity and work center")
		if code != null and version != null and quantity != null:
			for index in code.item_count:
				if code.get_item_metadata(index) == "BAKED-01":
					code.select(index)
					code.item_selected.emit(index)
			quantity.text = "20"
			quantity.text_changed.emit("20")
			await process_frame
			_check(version.item_count == 2, "Baking offers both baking lines (%d)" % version.item_count)
			for index in version.item_count:
				if String(version.get_item_metadata(index)).ends_with("WC-WBL-02"):
					version.select(index)
					version.item_selected.emit(index)
		dialog.get_ok_button().pressed.emit()
		await process_frame
	_check(book.orders.size() == 2, "The order form posts one new ERP document")
	var order: Dictionary = book.orders.values().back()
	_check(order.version == "BAKED-01/WC-WBL-02", "The selected work center is stored: " + String(order.get("version", "")))
	_check(terminal._rows.has(order.id) and terminal._rows.has(earlier.id),
		"New order appears alongside the completed order")
	if not terminal._rows.has(order.id):
		quit(1)
		return
	terminal._rows[order.id].select(0)
	terminal._on_select()
	_button(terminal, "Show route").pressed.emit()
	await create_timer(0.35).timeout
	_check(factory.floor_view._route_overlay != null and not terminal.is_open(), "Selected order is highlighted in 3D")
	_check(factory.floor_view.view_of(&"BakingLine02") != null and factory.floor_view.view_of(&"CoatingLine02") != null,
		"Alternate equipment is present in the scene")
	factory._select(&"BakingLine02")
	_check(factory.hud.inspector._selection == &"BakingLine02", "Baking Line 02 opens an independent inspector")
	laptop.pressed.emit()
	await create_timer(0.35).timeout
	book.adjust("RM-FLOUR", -book.stock("RM-FLOUR", "RM-WH"), "Scene test shortage")
	_button(terminal, "Material Requirements Planning").pressed.emit()
	_button(terminal, "Run MRP").pressed.emit()
	_check(terminal.plan.summary.get("buy", 0) >= 1, "MRP workspace runs actual planning")
	_check(_button(terminal, "Stock/Requirements list") != null, "Stage MRP offers the stock/requirements list")
	var batter: Dictionary = book.create_order("BATTER-01", 40.0, book.now, 5)
	order = book.orders[batter.id]
	_button(terminal, "Production Orders").pressed.emit()
	terminal._rows[order.id].select(0)
	terminal._on_select()
	_button(terminal, "Release").pressed.emit()
	_check(order.status == "Created" and "RM-FLOUR" in terminal._status.text,
		"Release reports the flour shortage")
	_check(book.adjust("RM-FLOUR", 100.0, "Scene test replenishment").is_empty(), "Top up the missing flour")
	terminal._render()
	_check("RM-FLOUR" not in String(order.get("warning", "")) or book.shortages(order).is_empty(), "Replenishment clears the shortage")
	_button(terminal, "Release").pressed.emit()
	_check(order.status == "Released", "Replenished order releases from the same row")
	_button(terminal, "Pause simulation").pressed.emit()
	_check(not factory.line.playing, "ERP pause control pauses the factory")
	_button(terminal, "Play simulation").pressed.emit()
	_check(factory.line.playing, "ERP resume control starts the factory")
	_button(terminal, "Close  ×").pressed.emit()
	await create_timer(0.35).timeout
	_check(not terminal.is_open() and not terminal._root.visible and factory.camera.is_processing(), "Close restores the camera")
	_check(terminal._timer.is_stopped(), "Closed ERP stops table refresh polling")
	factory._select(&"RawWarehouse")
	var stock_link := _button(factory.hud.inspector, "ERP stock")
	_check(stock_link != null and stock_link.is_visible_in_tree(), "Raw warehouse links to ERP")
	if stock_link != null:
		stock_link.pressed.emit()
		await process_frame
		_check(terminal._page == 3 and terminal._search.text == "RM-WH", "Warehouse opens its stock location")
	terminal.close()
	await create_timer(0.35).timeout
	factory._select(&"PackagingWIP")
	var wip_link := _button(factory.hud.inspector, "ERP stock")
	_check(wip_link != null and wip_link.is_visible_in_tree(), "Packaging WIP has a stock inspector")
	if wip_link != null:
		wip_link.pressed.emit()
		await process_frame
		_check(terminal._search.text == "PACK-WIP", "Packaging WIP links to its inventory location")
	# A run that is not a saved instance (or whose instance failed to load) never writes a save.
	factory._save_instance()
	_check(terminal._status.text.begins_with("This run is not a saved simulation instance"), "An unsaved run does not write any save")
	print("ChocoERP scene interaction checks, %d failures." % _failures)
	quit(int(_failures > 0))


func _button(parent: Node, label: String) -> Button:
	for node in parent.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == label:
			return button
	return null


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
