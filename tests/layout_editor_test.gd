extends SceneTree
## Placement transactions, persistence, and the real Build Mode mouse workflow.

const Factory = preload("res://scenes/factory.gd")
const Editor = Factory.Editor
const Line = Factory.Line
const Scene = preload("res://scenes/factory.tscn")
const Save = Factory.SaveGame

var _failures := 0
var _factory: Factory


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_transactions_and_production()
	await _mouse_workflow()
	print("Layout editor checks, %d failures." % _failures)
	quit(int(_failures > 0))


func _transactions_and_production() -> void:
	var line := Line.new()
	line.enable_erp()
	line.erp.supply_risk.enabled = false
	var editor := Editor.new(line)
	var id := &"CoatingKitchen"
	var old: Line.Layout.Placement = line.layout.objects[id]
	var dock := line.layout.port(id, &"input_dock")
	var old_machine: Line.Machine = line.cell_machines[id]
	var settings := line.settings.duplicate()
	var original_nodes := line.layout.objects.size()
	var planned := line.erp.create_order("TEMPERED-1001", 20.0, 0, 1)
	_check(planned.error.is_empty(), "Create an order on the coating kitchen before relocating it")
	var route: Dictionary = line.erp.orders[planned.id].route.duplicate(true)
	var stock := line.erp.balances.duplicate(true)

	var overlap := editor.preview(id, line.layout.objects[&"BakingLine02"].cell, 0)
	_check("overlaps" in overlap.reason and not overlap.conflicts.is_empty(), "Overlapping cells are marked")
	_check("wall" in editor.preview(id, Vector2i(-2, 15), 0).reason, "Reject an outside footprint")
	_check("obstructed" in editor.preview(id, Vector2i(108, 58), 1).reason, "Reject an inaccessible dock")
	_check(not editor.apply(overlap.changes).is_empty() and line.layout.objects[id] == old, "Invalid changes are atomic")

	var rotated := editor.preview(id, Vector2i(107, 59), 1)
	_check(rotated.reason.is_empty(), "A quarter turn with accessible docks validates")
	_check(editor.apply(rotated.changes).is_empty() and line.layout.objects[id].footprint().size == Vector2i(5, 7),
		"A quarter turn swaps the rectangular footprint")
	_check(editor.undo().is_empty() and line.layout.objects[id].turns == 0, "Undo restores the orientation")
	_check(editor.redo().is_empty() and line.layout.objects[id].turns == 1, "Redo restores the quarter turn")
	_check(editor.undo().is_empty(), "Undo again before the move test")

	var moved := editor.preview(id, Vector2i(104, 58), 0)
	_check(moved.reason.is_empty() and editor.apply(moved.changes).is_empty(), "Move the kitchen to a free cell")
	_check(line.layout.port(id, &"input_dock") != dock and line.layout.objects.size() == original_nodes,
		"The dock follows the move without duplicating equipment")
	_check(line.cell_machines[id] == old_machine and line.settings == settings and line.erp.orders[planned.id].route == route,
		"Machine instance, settings and the existing routing stay intact")
	_check(line.erp.balances == stock, "Moving equipment preserves ERP inventory")
	_check(editor.can_undo() and not editor.can_redo(), "A new edit clears the redo history")

	var path := "user://factory-layout-test-%d.json" % OS.get_process_id()
	_check(editor.save(path).is_empty() and not editor.dirty(), "Save an independent placement file")
	var payload: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var saved_pose: Array = payload.placements["CoatingKitchen"]
	_check(saved_pose[0] == 104 and saved_pose[1] == 58 and saved_pose[2] == 0 and not payload.has("materials"),
		"The layout file contains stable IDs and poses")
	var resumed := Line.new()
	resumed.enable_erp()
	resumed.erp.supply_risk.enabled = false
	var new_editor := Editor.new(resumed)
	_check(new_editor.load_layout(path).is_empty(), "Load the saved layout into a fresh simulation")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_check(resumed.layout.objects[id].cell == Vector2i(104, 58), "The kitchen persisted at the new cell")
	_check(new_editor.reset_default().is_empty() and resumed.layout.objects[id].cell == old.cell, "Restore defaults")
	_check(new_editor.undo().is_empty() and resumed.layout.objects[id].cell == Vector2i(104, 58), "Undo the default reset")
	var saved_shift := Save.restore(Save.snapshot(resumed))
	_check(saved_shift.error.is_empty() and saved_shift.line.layout.objects[id].cell == Vector2i(104, 58),
		"Operational snapshots also retain confirmed placements")

	var order := resumed.erp.create_order("TEMPERED-1001", 20.0, 0, 1)
	_check(order.error.is_empty() and resumed.erp.release(order.id).is_empty(), "Release through the relocated kitchen")
	resumed.set_playing(true)
	var delivered := false
	for tick in 8000:
		resumed.advance(Line.STEP_SECONDS)
		for job in resumed.floor_assignments.values():
			if job.kind == Line.JobKind.MOVE_CART and job.site == Line.Cart.Site.CELL_IN:
				delivered = delivered or (job.run == order.id and job.point == resumed.layout.port(id, &"input_dock") and job.point != dock)
		if resumed.erp.orders[order.id].status == "Completed":
			break
		if tick == 50:
			resumed.set_playing(false)
			var mass := resumed.material_on_site()
			var disallowed := new_editor.apply(resumed.layout.proposal(id, old.cell, 0))
			_check("using the line" in disallowed and is_equal_approx(resumed.material_on_site(), mass),
				"Paused work in progress locks editing and retains material")
			resumed.set_playing(true)
	_check(delivered and resumed.erp.orders[order.id].status == "Completed"
		and is_equal_approx(resumed.erp.stock("TEMPERED-1001", "COAT-TANK"), 20.0),
		"Workers charge the kitchen at its saved position and the melt reaches the tanks")
	resumed.advance(30.0)
	resumed.set_playing(false)
	_check(resumed.layout_edit_problem([id]).is_empty(), "The kitchen can move again between orders")

	var coupled := Editor.new(line)
	var packing := coupled.preview(&"Packer", Vector2i(90, 24), 0)
	_check(packing.reason.is_empty() and coupled.apply(packing.changes).is_empty()
		and line.layout.objects[&"PackagingWIP"].cell.x == 89 and line.layout.objects[&"Palletizer"].cell.x == 100,
		"The packaging group moves with WIP and palletizing")


func _mouse_workflow() -> void:
	_factory = Scene.instantiate()
	_factory.resume_saved = false
	_check(not _factory.layout_editing, "Layout editing is inactive by default")
	_factory.layout_editing = true
	root.add_child(_factory)
	await process_frame
	_factory.line.set_playing(true)
	_key(KEY_B)
	await create_timer(0.45).timeout
	_check(_factory._build_mode and not _factory.line.playing and _factory.grid_view.is_grid_visible(),
		"B enters Build Mode, pauses, and shows the grid")
	var id := &"CoatingKitchen"
	var grid := _factory.line.layout.grid
	var place: Line.Layout.Placement = _factory.line.layout.objects[id]
	# The whole building fits the home view, where a grid cell is only a few pixels: work close up.
	var camera := _factory.camera
	camera._focus = place.center(grid)
	camera._target_focus = camera._focus
	camera._distance = 45.0
	camera._target_distance = 45.0
	camera._update_transform()
	await process_frame
	var start := _factory.camera.unproject_position(place.center(grid) + Vector3.UP * 1.8)
	_button(start, true)
	await physics_frame
	await process_frame
	_check(_factory._selected == id and _factory._drag_armed, "Mouse selects the coating kitchen and arms drag")
	if _factory._selected != id:
		return
	var anchor := place.cell + Vector2i(1, 0)
	var center := Vector2(anchor) + Vector2(place.footprint().size) * 0.5
	var target := _factory.camera.unproject_position(grid.to_world(center + _factory._grab_offset))
	_motion(target, start)
	await process_frame
	_check(_factory._dragging and _factory._preview_cell == anchor and _factory._preview_reason.is_empty(),
		"Dragged preview snaps to the valid grid cell")
	_button(target, false)
	await physics_frame
	await process_frame
	_check(not _factory._placing and _factory.line.layout.objects[id].cell == anchor, "Release commits the drag")
	_check(_factory.floor_view.find_children("CoatingKitchen", "", true, false).size() == 1, "Confirmed move has one world model")
	_key(KEY_Z, true)
	_check(_factory.line.layout.objects[id].cell == place.cell, "Cmd+Z undoes the drag")
	_key(KEY_Z, true, true)
	_check(_factory.line.layout.objects[id].cell == anchor, "Cmd+Shift+Z redoes the drag")

	var current: Line.Layout.Placement = _factory.line.layout.objects[id]
	start = _factory.camera.unproject_position(current.center(grid) + Vector3.UP * 1.8)
	_button(start, true)
	await physics_frame
	await process_frame
	var blocked := Vector2(_factory.line.layout.objects[&"BakingLine02"].cell) + Vector2(current.size) * 0.5
	target = _factory.camera.unproject_position(grid.to_world(blocked + _factory._grab_offset))
	_motion(target, start)
	await process_frame
	_check(_factory._placing and not _factory._preview_reason.is_empty(), "An invalid drag shows the reason")
	_key(KEY_R, false, true)
	_check(_factory._turns == 3, "Shift+R rotates counterclockwise")
	_key(KEY_ESCAPE)
	_button(target, false)
	await physics_frame
	await process_frame
	_check(_factory._build_mode and not _factory._placing and _factory.line.layout.objects[id].cell == anchor,
		"Escape cancels a drag without leaving Build Mode")
	_key(KEY_B)
	_check(not _factory._build_mode and not _factory.grid_view.is_grid_visible(), "Exit restores the previous grid setting")


func _key(code: Key, command: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.meta_pressed = command and OS.has_feature("macos")
	event.ctrl_pressed = command and not OS.has_feature("macos")
	event.shift_pressed = shift
	root.push_input(event, true)


func _button(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	root.push_input(event, true)


func _motion(point: Vector2, previous: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.relative = point - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
