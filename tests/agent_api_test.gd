extends SceneTree
## Agent API: scenario loading, planning through the ERP, event-driven time, snapshots and scoring
## (unlocked, as tests and dev tools use it), and the locked 5x clock agents get over the link.

const API = preload("res://agent/agent_api.gd")
const Link = preload("res://agent/agent_link.gd")
const Line = preload("res://simulation/production_line.gd")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var started := Time.get_ticks_msec()
	_rejections()
	_full_shift()
	_snapshots()
	await _live()
	await _live_link()
	print("Agent API: %d checks, %d failures (%.1f s)." % [_checks, _failures, (Time.get_ticks_msec() - started) / 1000.0])
	quit(int(_failures > 0))


func _call(api: API, cmd: String, args: Dictionary = {}) -> Dictionary:
	# Round-trip through JSON, as a remote agent would.
	var request: Variant = JSON.parse_string(JSON.stringify({"cmd": cmd, "args": args}))
	var response: Dictionary = api.handle(request)
	return JSON.parse_string(JSON.stringify(response))


func _rejections() -> void:
	var api := API.new()
	_check(_call(api, "describe").commands.has("run_until"), "Describe lists commands")
	_check(not _call(api, "fly").ok, "Unknown command is rejected")
	var created := _call(api, "create_order", {"code": "NOPE", "quantity": 5})
	_check(not created.ok and not String(created.error).is_empty(), "ERP errors are returned to the agent")
	_check(not _call(api, "release", {"id": "MO-404"}).ok, "Releasing a missing order fails")
	_check(not _call(api, "advance", {"seconds": -1}).ok, "Negative time is rejected")


func _plan_everything(api: API) -> int:
	var mrp := _call(api, "run_mrp")
	_check(mrp.ok and mrp.planned_orders.size() > 0, "MRP returns planned orders")
	_check(mrp.planned_orders.all(func(p: Dictionary) -> bool: return String(p.number).begins_with("PLO-")), "Planned orders are numbered")
	var result := _call(api, "convert_all")
	_check(result.ok and result.failed.is_empty(), "Convert all planned orders: " + JSON.stringify(result.get("failed", [])))
	_check(_call(api, "run_mrp").planned_orders.is_empty(), "No planned orders remain after converting all")
	return result.created.size()


func _full_shift() -> void:
	var api := API.new()
	var loaded := _call(api, "load_scenario", {"path": "res://scenarios/filled_wafer_12h.json"})
	_check(loaded.ok and loaded.demands.size() == 4, "Load scenario with four demands: " + String(loaded.get("error", "")))
	_check(_call(api, "material", {"code": "FG-2001", "quantity": 48}).options.size() > 0, "Material lookup lists eligible work centers")
	var converted := _plan_everything(api)
	_check(converted >= 4, "MRP proposals convert into orders (%d)" % converted)
	var orders: Array = _call(api, "orders", {"status": "open"}).orders
	_check(orders.size() > 0 and orders.all(func(o: Dictionary) -> bool: return o.status == "Created"), "Converted orders wait as Created")
	_call(api, "set_auto_release", {"enabled": true})
	var horizon: float = loaded.horizon_seconds
	var completed := 0
	for hop in 400:
		var step := _call(api, "run_until", {"max_seconds": horizon - api.line.erp.now, "stop_on": ["order_completed"]})
		_check(step.ok, "run_until succeeds")
		completed += step.events.filter(func(e: Dictionary) -> bool: return e.kind == "order_completed").size()
		if not step.stopped_by_event or api.line.erp.now >= horizon - 0.5:
			break
	_check(completed > 0, "Orders complete during the shift (%d)" % completed)
	var centers: Array = _call(api, "work_centers").work_centers
	var working: Array = centers.filter(func(c: Dictionary) -> bool: return c.seconds.working > 0.0)
	_check(working.size() >= 3, "Work center accounting records working time on several centers")
	for center in centers:
		var total := 0.0
		for value in center.seconds.values():
			total += value
		_check(absf(total - api.monitor.observed) < 0.5, "Time buckets add up for " + center.id)
	var score := _call(api, "score")
	print("  filled wafer run score: ", JSON.stringify(score))
	_check(score.on_time + score.late + score.open_overdue <= score.demands, "Score counts each demand once")
	_check(score.finished_boxes.size() > 0, "Finished boxes are reported")
	_call(api, "log_decision", {"text": "Test decision"})
	_check(_call(api, "run_log").log.any(func(r: Dictionary) -> bool: return r.kind == "decision"), "Decisions are logged")


func _snapshots() -> void:
	var api := API.new()
	_call(api, "load_scenario", {"path": "res://scenarios/constrained_12h.json"})
	_check(is_equal_approx(api.line.operating_factors[&"BakingLine01"], 0.5), "Scenario operating factor applied")
	_plan_everything(api)
	_call(api, "set_auto_release", {"enabled": true})
	_check(_call(api, "snapshot", {"name": "base"}).ok, "Snapshot saved")
	_call(api, "advance", {"seconds": 1800})
	var after := _call(api, "status")
	var journal_size: int = api.line.erp.movements.size()
	_check(_call(api, "restore", {"name": "base"}).ok, "Snapshot restored")
	_check(is_zero_approx(api.line.erp.now) and api.monitor.observed == 0.0, "Restore rewinds the clock and monitor")
	_call(api, "advance", {"seconds": 1800})
	_check(api.line.erp.movements.size() == journal_size and _call(api, "status").orders_by_status == after.orders_by_status,
		"Replaying from a snapshot is deterministic")


## A game frame: advance the shown line in real time and report played simulation time.
func _frame(api: API, delta: float) -> void:
	var before: int = api.line.elapsed_ticks
	api.line.advance(delta)
	api.clock_step((api.line.elapsed_ticks - before) * Line.STEP_SECONDS)


## Agents never control time: a live API locks the clock at AGENT_SPEED and refuses time commands.
func _live() -> void:
	var shown := Line.new()
	shown.enable_erp()
	var api := API.new(shown)
	var replaced := []
	api.on_line_replaced = func(next: Line) -> void: replaced.append(next)
	_check(api.live and api.clock_locked and api.line == shown, "Live API attaches to the shown line with a locked clock")
	_check(shown.playing and shown.multiplier == API.AGENT_SPEED, "The shown line plays at %dx" % API.AGENT_SPEED)
	var listed: Dictionary = _call(api, "describe").commands
	for command in API.CLOCK_COMMANDS + ["set_speed"]:
		_check(not listed.has(command), "Agents are not offered %s" % command)
		_check(not _call(api, command, {"seconds": 60, "name": "s", "path": "res://scenarios/filled_wafer_12h.json"}).ok,
			"Agents cannot call %s" % command)
	_check(listed.has("events") and listed.has("status"), "Observation commands stay available")
	_check(_call(api, "describe").clock.locked and _call(api, "status").clock.speed == API.AGENT_SPEED, "Describe and status report the locked clock")
	# The game may still load a scenario at startup; the new line keeps the locked clock.
	var loaded := api.load_scenario_data(JSON.parse_string(FileAccess.get_file_as_string("res://scenarios/filled_wafer_12h.json")))
	_check(loaded.get("error", "").is_empty() and replaced.size() == 1 and replaced[0] == api.line and api.line != shown,
		"A startup scenario hands the game a new line")
	_check(api.line.playing and api.line.multiplier == API.AGENT_SPEED and api.line.erp.demands.size() == 4,
		"The scenario line runs at %dx with its demands" % API.AGENT_SPEED)
	_call(api, "convert_all")
	_call(api, "set_auto_release", {"enabled": true})
	for frame in 30 * 60:
		_frame(api, 1.0 / 30.0)
	_check(absf(api.line.erp.now - 60.0 * API.AGENT_SPEED) < 1.0,
		"One real minute plays %d simulated seconds (%.2f)" % [60 * API.AGENT_SPEED, api.line.erp.now])
	_check(api.monitor.observed >= 299.0, "Work center accounting follows played time")
	var events := _call(api, "events")
	_check(events.ok and events.events.any(func(e: Dictionary) -> bool: return e.kind == "order_released"),
		"Events report releases that happened on their own")
	var later := _call(api, "events", {"since": api.line.erp.now})
	_check(later.ok and later.events.is_empty(), "Events since now are empty")
	_check(not _call(api, "events", {"kinds": ["coffee_break"]}).ok, "Unknown event kinds are rejected")
	var saved := _call(api, "save_instance", {"path": "user://agent_test.save"})
	_check(saved.ok and FileAccess.file_exists("user://agent_test.save"), "Save the agent's run to a named file")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://agent_test.save"))
	# Saving as an instance goes to a test folder, never the player's list.
	API.Instances.directory = "user://agent_test_instances"
	API.Instances.import_legacy = false
	var listed_instance := _call(api, "save_instance", {"name": "Agent test run"})
	_check(listed_instance.ok and API.Instances.find(listed_instance.instance).name == "Agent test run"
		and FileAccess.file_exists(API.Instances.path(listed_instance.instance)), "Save the agent's run as a named simulation instance")
	_check(not _call(api, "save_instance", {"name": "Agent test run"}).ok, "Instance names stay unique")
	for file in DirAccess.get_files_at("user://agent_test_instances"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://agent_test_instances".path_join(file)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://agent_test_instances"))
	API.Instances.directory = "user://instances"


## A headless API served over TCP: the link locks its clock, replies at once and refuses time commands.
func _live_link() -> void:
	var link := Link.new(API.new())
	link.allow_shutdown = false
	_check(link.api.clock_locked and link.api.line.multiplier == API.AGENT_SPEED, "Serving an API locks its clock")
	var port := 18765
	_check(link.listen(port).is_empty(), "Link listens")
	var client := StreamPeerTCP.new()
	client.connect_to_host("127.0.0.1", port)
	var replies: Array = []
	var send := func(cmd: String, args: Dictionary) -> void:
		client.put_data((JSON.stringify({"cmd": cmd, "args": args}) + "\n").to_utf8_buffer())
	var buffer := PackedByteArray()
	for frame in 600:
		await process_frame
		client.poll()
		if frame == 5:
			send.call("advance", {"seconds": 10})
		if frame == 6:
			send.call("status", {})
		if frame == 7:
			send.call("shutdown", {})
		var before: int = link.api.line.elapsed_ticks
		link.api.line.advance(1.0 / 30.0)
		link.tick((link.api.line.elapsed_ticks - before) * Line.STEP_SECONDS)
		link.poll()
		if client.get_status() == StreamPeerTCP.STATUS_CONNECTED and client.get_available_bytes() > 0:
			buffer.append_array(client.get_partial_data(client.get_available_bytes())[1])
		var text := buffer.get_string_from_utf8()
		replies = Array(text.split("\n", false)).map(func(row: String) -> Variant: return JSON.parse_string(row))
		if replies.size() >= 3:
			break
	_check(replies.size() >= 3 and not replies[0].ok and "on its own" in String(replies[0].get("error", "")),
		"The link refuses advance: " + str(replies.slice(0, 1)))
	_check(replies.size() >= 3 and replies[1].ok and replies[1].now > 0.0, "Status answers at once while time runs")
	_check(replies.any(func(r: Dictionary) -> bool: return not r.ok and "stays open" in String(r.get("error", ""))) and not link.shutdown_requested,
		"An agent cannot shut the live game down")
	client.disconnect_from_host()
	link.stop()


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: " + message)
