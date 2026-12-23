extends SceneTree
## Run with: godot --headless --path . --script res://tests/factory_scene_test.gd

const Factory = preload("res://scenes/factory.gd")
const SCENE = preload("res://scenes/factory.tscn")
const Line = preload("res://simulation/production_line.gd")

var _factory: Factory
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_factory = SCENE.instantiate()
	root.add_child(_factory)
	# Inactive by default: no button, no shortcut, no Place in the inspector.
	_key(KEY_B)
	_check(not _factory._build_mode and not _factory.hud._build_button.visible, "Build Mode is inactive by default")
	_factory._select(&"BatterMixer")
	_check(_factory.hud.inspector.visible and not _factory.hud.inspector._place.visible, "The inspector offers no Place button")
	_factory._toggle_placement()
	_check(not _factory._placing, "Placement cannot start while layout editing is inactive")
	_factory._select(&"")
	_factory.layout_editing = true
	_factory.set_process(false)
	await process_frame
	await process_frame

	var line := _factory.line
	line.erp.supply_risk.enabled = false
	var camera := _factory.camera
	var original_home := camera.position
	var inspector := _factory.hud.inspector
	_check(not line.playing, "Factory opens paused")

	_click_button("Grid")
	_check(_factory.grid_view.is_grid_visible(), "Grid toolbar button shows the overlay")
	var grid := line.layout.grid
	_check(grid.size == Vector2i(192, 72)
		and camera.is_position_in_frustum(grid.to_world(Vector2(grid.size)))
		and camera.is_position_in_frustum(grid.origin), "Home camera frames the resized factory")
	_hover_world(grid.cell_center(Vector2i(22, 5)))
	_check(_label_with_text("X 22   Z 05   Y 0.0 m") != null, "Ground hover shows grid coordinates")
	for title in ["01  BATTER", "02  BAKING", "03  FILLING", "04  COATING", "05  PACKAGING"]:
		_check(_label_with_text(title) != null, "Dashboard shows the %s card" % title.substr(4))
	_click_label("01  BATTER")
	await process_frame
	_check(_label_with_text("Batter Mixer 01") != null and "Batter holding tank" in inspector._readout.text,
		"The batter card inspects the mixer and its holding tank")
	_click_button("Place")
	_check(_factory._placing, "Station inspector opens placement mode")
	_key(KEY_R)
	_check(_factory._turns == 1, "R rotates the snapped preview")
	var old_cell := line.layout.objects[&"BatterMixer"].cell
	await _pick_world(grid.cell_center(line.layout.objects[&"BakingLine02"].cell + Vector2i(4, 1)))
	_check(_factory._placing and line.layout.objects[&"BatterMixer"].cell == old_cell,
		"Clicking an invalid placement keeps the original station")
	var new_cell := Vector2i(60, 63)
	await _pick_world(grid.cell_center(new_cell))
	var mixer := line.layout.objects[&"BatterMixer"]
	var mixer_view := _factory.floor_view.view_of(&"BatterMixer")
	_check(not _factory._placing and mixer.cell == new_cell and mixer.turns == 1,
		"Valid click commits the rotated, snapped placement")
	_check(mixer_view.position.is_equal_approx(mixer.center(grid)) and is_equal_approx(mixer_view.rotation.y, PI / 2.0),
		"Placement updates both world model and the simulation layout")
	_key(KEY_G)
	_check(not _factory.grid_view.is_grid_visible(), "G hides the grid overlay")
	_key(KEY_ESCAPE)
	await create_timer(0.45).timeout

	await _pick_world(line.floor_crew[0].position + Vector3(0, 1.1, 0))
	_check(inspector.visible and _label_with_text("Floor worker 1") != null, "3D picks a floor worker")
	await _pick_world(line.forklift.position + Vector3(0, 1.1, 0))
	_check(_label_with_text("Forklift") != null, "3D picks the forklift")
	await _pick_world(line.layout.center(&"BakingLine01") + Vector3(-6.0, 1.75, 0))
	_check(_label_with_text("Wafer Baking Line 01") != null, "3D picks a baking line")

	_click_label("05  PACKAGING")
	await process_frame
	_check(inspector.find_child("operating_rate_factor", true, false) == null, "The operating rate factor is not in the interface")
	_factory._select(line.floor_crew[0].id)
	await process_frame
	var normal: float = line.settings[&"floor_speed"]
	var speed_field := inspector.find_child("floor_speed", true, false) as SpinBox
	_check(speed_field != null, "A floor worker shows the crew speed")
	if speed_field != null:
		var slider := speed_field.get_parent().get_child(0) as HSlider
		var slider_rect := slider.get_global_rect()
		_click(slider_rect.position + Vector2(slider_rect.size.x * 0.9, slider_rect.size.y / 2.0))
		_check(line.settings[&"floor_speed"] > normal, "Slider adjusts the crew speed")
		await _edit_setting(&"floor_speed", str(normal))
		_check(is_equal_approx(line.settings[&"floor_speed"], normal), "Numeric crew speed edit")
	_key(KEY_ESCAPE)
	await create_timer(0.45).timeout

	# A short order chain from batter to two pallets of uncoated vanilla wafers on Packaging 01.
	line.erp.auto_release = true
	for row in [["BATTER-01", 130.0], ["BAKED-01", 64.0], ["CREAM-VAN", 27.0], ["CUT-VAN", 80.0], ["FG-2004", 16.0]]:
		var created: Dictionary = line.erp.create_order(row[0], row[1], 0.0, 5, "FG-2004/WC-PKG-01" if row[0] == "FG-2004" else "")
		_check(created.error.is_empty(), "Order for %s is created: %s" % [row[0], created.error])
	_click_button("60×")
	_click_button("▶  Play")
	_check(line.playing and line.multiplier == 60, "Play and speed controls")
	var moving: Line.Cart = null
	for index in 200:
		_factory._process(0.25)
		for cart in line.carts:
			if cart.site == Line.Cart.Site.TRANSIT and not cart.material.is_empty():
				moving = cart
		if moving != null:
			break
	_check(moving != null, "Live scene dispatches a loaded cart")
	if moving != null:
		_click_button("Pause")
		_factory._process(0.05)
		var cart_view := _factory.floor_view.get_node(String(moving.id)) as Node3D
		# The pushing worker stands at one end; click along the cart until the cart itself is hit.
		for offset: Vector3 in [Vector3(0, 0.85, 0.67), Vector3(0, 1.4, 1.2), Vector3(0, 0.3, 1.2), Vector3(0.45, 1.4, 1.0),
				Vector3(-0.45, 1.4, 1.0), Vector3(0, 1.4, 0.9)]:
			await _pick_world(cart_view.to_global(offset))
			if _factory._selected == moving.id:
				break
		_check(_label_with_text(moving.title()) != null, "3D picks a cart during its transport task")
		_check(_label_with_text("●  In transport") != null, "Cart inspector reports live transport state")
		_click_button("▶  Play")
	for index in 400:
		_factory._process(1.0)
		if line.warehouse_count() == 2:
			break
	_check(line.warehouse_count() == 2, "Live scene stores two pallets")
	_click_button("Pause")
	var tick := line.elapsed_ticks
	_factory._process(1.0)
	_check(not line.playing and line.elapsed_ticks == tick, "Pause freezes the live line")
	var daylight = _factory.floor_view.daylight
	var hall = _factory.floor_view._hall
	_check(daylight != null and is_equal_approx(daylight.hour_at(0.0), 8.0)
		and is_equal_approx(daylight.hour_at(16.0 * 3600.0), 0.0), "Simulation time 0 is 08:00")
	_check(line.erp.date(0.0) == "D1 08:00:00" and line.erp.date(16.0 * 3600.0 - 1.0) == "D1 23:59:59"
		and line.erp.date(16.0 * 3600.0) == "D2 00:00:00", "Dates read wall-clock time from 08:00 on day 1")
	var clock = line.erp.Clock
	_check(clock.parse("D1 10:30", 0.0) == 9000.0 and clock.parse("d2 00:00", 0.0) == 57600.0 and clock.parse("09:00", 7200.0) == 86400.0 + 3600.0
		and clock.parse("12", 0.0) == 720.0 and is_nan(clock.parse("D1 07:00", 0.0)) and is_nan(clock.parse("25:00", 0.0))
		and clock.short_text(9000.0) == "D1 10:30", "Form times read as D1 10:30, 10:30 (next one) or minutes since the start")
	var shown: String = _factory.hud._values[&"Clock"].text
	_check(shown == line.erp.Clock.time_text(line.elapsed_seconds()),
		"The HUD clock shows the time of day (%s)" % shown)
	var sun_pose: Vector3 = hall.sun.rotation
	var lamps: float = hall.lamp_light.light_energy
	_factory._process(1.0)
	_check(hall.sun.rotation == sun_pose, "Daylight holds while paused")
	daylight.update(16.0 * 3600.0)
	_check(hall.lamp_light.visible and hall.sun.light_energy < 0.2 and not hall.sun.shadow_enabled
		and hall.atmosphere.ambient_light_energy < 0.2, "Midnight dims the sun and lights the hall lamps")
	daylight.update(line.elapsed_seconds())
	_check(hall.sun.rotation.distance_to(sun_pose) < 0.01 and absf(hall.lamp_light.light_energy - lamps) < 0.01,
		"Daylight follows the clock back")
	_click_label("07  WAREHOUSE")
	await process_frame
	_check(inspector.find_child("warehouse_capacity", true, false) == null,
		"Warehouse has no capacity input")
	_check(_label_with_text("2 / 96") != null and "2 / 96 pallets" in inspector._readout.text,
		"Dashboard and inspector show fixed capacity")
	_click_button("Dispatch one")
	_check(line.warehouse_count() == 1 and line.dispatched_pallets == 1, "Dispatch one via inspector")
	_click_button("Dispatch all")
	_check(line.warehouse_count() == 0 and line.dispatched_pallets == 2, "Dispatch all via inspector")
	_check(_find_button("Reset") == null, "No Reset button in the transport bar")
	_key(KEY_ESCAPE)
	_check(not inspector.visible, "Escape closes inspector")

	var empty := Vector2(100, 400)
	await create_timer(0.55).timeout
	var original := camera.position
	_mouse_button(MOUSE_BUTTON_WHEEL_UP, empty, true)
	await create_timer(0.35).timeout
	_check(camera.position.length() < original.length(), "Wheel zooms in")
	var distance := camera._target_distance
	_key(KEY_Z)
	_check(camera._target_distance < distance, "Z zooms in without modifiers")
	_key(KEY_X)
	_check(is_equal_approx(camera._target_distance, distance), "X zooms out without modifiers")
	_key(KEY_EQUAL)
	_check(camera._target_distance < distance, "Equals key zooms in")
	_key(KEY_MINUS)
	_check(is_equal_approx(camera._target_distance, distance), "Minus key zooms out")
	_click_button("+")
	_check(camera._target_distance < distance, "Toolbar zooms in")
	_click_button("−")
	_check(is_equal_approx(camera._target_distance, distance), "Toolbar zooms out")
	var pinch := InputEventMagnifyGesture.new()
	pinch.position = empty
	pinch.factor = 1.25
	root.push_input(pinch, true)
	_check(camera._target_distance < distance, "Spreading a trackpad pinch zooms in")
	pinch.factor = 0.8
	root.push_input(pinch, true)
	_check(is_equal_approx(camera._target_distance, distance), "Closing a trackpad pinch zooms out")
	original = camera.position
	_drag(MOUSE_BUTTON_RIGHT, empty, Vector2(75, 25))
	await create_timer(0.35).timeout
	_check(absf(camera.position.x - original.x) > 1.0, "Right drag orbits")
	original = camera.position
	_drag(MOUSE_BUTTON_MIDDLE, empty, Vector2(100, 0))
	await create_timer(0.35).timeout
	_check(camera.position.distance_to(original) > 1.0, "Middle drag pans")
	original = camera.position
	await _hold_movement_key(KEY_W, true)
	_check(camera.position.distance_to(original) > 1.0, "WASD pans the camera")
	original = camera.position
	await _hold_movement_key(KEY_RIGHT, false)
	_check(camera.position.distance_to(original) > 1.0, "Arrow keys pan the camera")
	_click_button("Home view")
	await create_timer(0.7).timeout
	_check(camera.position.distance_to(original_home) < 0.1, "Home restores camera")

	print("Chocolate factory scene interaction test, %d failures." % _failures)
	quit(1 if _failures else 0)


func _pick_world(point: Vector3) -> void:
	_click(_factory.camera.unproject_position(point))
	await physics_frame
	await process_frame
	await process_frame


func _hover_world(point: Vector3) -> void:
	var event := InputEventMouseMotion.new()
	event.position = _factory.camera.unproject_position(point)
	root.push_input(event, true)
	_factory._update_cursor(event.position)


func _click_label(copy: String) -> void:
	var label := _label_with_text(copy)
	_check(label != null, "Dashboard card exists " + copy)
	if label != null:
		_click(label.get_global_rect().get_center())


func _edit_setting(key: StringName, value: String) -> void:
	var spin := _factory.hud.inspector.find_child(String(key), true, false) as SpinBox
	_check(spin != null, "Inspector setting exists " + String(key))
	if spin == null:
		return
	await _enter_setting(spin.get_line_edit(), value)


func _find_button(copy: String) -> Button:
	for node in _factory.find_children("*", "Button", true, false):
		if (node as Button).text == copy:
			return node
	return null


func _click_button(copy: String) -> void:
	for node in _factory.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == copy:
			_click(button.get_global_rect().get_center())
			return
	_check(false, "Button exists: " + copy)


func _enter_setting(edit: LineEdit, copy: String) -> void:
	_click(edit.get_global_rect().get_center())
	await process_frame
	_check(edit.is_editing(), "Numeric field accepts editing")
	edit.text = copy
	_key(KEY_ENTER)
	await process_frame


func _label_with_text(copy: String) -> Label:
	for node in _factory.find_children("*", "Label", true, false):
		var label := node as Label
		if label.text == copy:
			return label
	return null


func _click(point: Vector2) -> void:
	_mouse_button(MOUSE_BUTTON_LEFT, point, true)
	_mouse_button(MOUSE_BUTTON_LEFT, point, false)


func _drag(button: MouseButton, start: Vector2, movement: Vector2) -> void:
	_mouse_button(button, start, true)
	var event := InputEventMouseMotion.new()
	event.position = start + movement
	event.relative = movement
	root.push_input(event, true)
	_mouse_button(button, event.position, false)


func _mouse_button(button: MouseButton, point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = point
	event.pressed = pressed
	root.push_input(event, true)


func _key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	root.push_input(event, true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event, true)


func _hold_movement_key(keycode: Key, physical: bool) -> void:
	var event := InputEventKey.new()
	if physical:
		event.physical_keycode = keycode
	else:
		event.keycode = keycode
	event.pressed = true
	Input.parse_input_event(event)
	await create_timer(0.25).timeout
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await create_timer(0.25).timeout


func _check(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + description)
