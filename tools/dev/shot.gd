extends SceneTree
## Dev helper: renders the factory from a few camera poses and saves PNGs.
## godot --path . --script res://tools/dev/shot.gd -- <out_dir> [run <seconds>]

const AgentAPI = preload("res://agent/agent_api.gd")
const SCENE = preload("res://scenes/factory.tscn")

func _initialize() -> void:
	_run.call_deferred()

func _pose(cam, focus: Vector3, yaw: float, pitch: float, distance: float) -> void:
	cam._focus = focus
	cam._target_focus = focus
	cam._yaw = yaw
	cam._target_yaw = yaw
	cam._pitch = pitch
	cam._target_pitch = pitch
	cam._distance = distance
	cam._target_distance = distance
	cam._update_transform()

func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "/tmp"
	root.size = Vector2i(1600, 900)
	var factory = SCENE.instantiate()
	root.add_child(factory)
	for i in 30:
		await process_frame
	# Optional: "-- <folder> run <seconds>" plays a wafer order chain first, so the lines are working.
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2 and args[1] == "run":
		var api = AgentAPI.new(factory.line)
		api.live = false  # advance directly instead of waiting for the game's frames
		api.clock_locked = false  # attaching to the game's line locks the clock, which refuses `advance`
		factory.line.erp.supply_risk.enabled = false
		factory.line.set_playing(true)
		factory.line.multiplier = 1
		for row in [["FG-1001", 6], ["FG-2001", 6], ["FG-2004", 4]]:
			print("demand ", api.handle({"cmd": "create_demand", "args": {"code": row[0], "boxes": row[1], "due": 7200.0}}).get("error", "ok"))
		print("mrp ", api.handle({"cmd": "run_mrp"}).get("error", "ok"))
		var converted: Dictionary = api.handle({"cmd": "convert_all", "args": {}})
		print("convert ", converted.get("error", "ok"), " ", converted.get("failures", []), " orders ", factory.line.erp.orders.size())
		api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
		var seconds := float(args[2]) if args.size() >= 3 else 6000.0
		var done := 0.0
		while done < seconds:
			api.handle({"cmd": "advance", "args": {"seconds": 300.0}})
			done += 300.0
			await process_frame
		factory.line.set_playing(true)
		for i in 30:
			await process_frame
	var cam = factory.camera
	var grid = factory.line.layout.grid
	var shots := {
		"home": null,
		"overview": [grid.to_world(Vector2(96, 36)), 0.0, 1.15, 175.0],
		"wafer": [grid.to_world(Vector2(78, 52)), 0.25, 0.75, 55.0],
		"wafer_west": [grid.to_world(Vector2(58, 55)), 0.35, 0.7, 34.0],
		"wafer_east": [grid.to_world(Vector2(100, 55)), -0.3, 0.7, 34.0],
		"gum": [grid.to_world(Vector2(158, 52)), -0.2, 0.75, 55.0],
		"packaging": [grid.to_world(Vector2(112, 16)), 0.2, 0.8, 55.0],
		"staff": [grid.to_world(Vector2(28, 16)), 0.3, 0.8, 50.0],
		"staff_rear": [grid.to_world(Vector2(24, 21)), 3.3, 0.75, 34.0],
		"hall": [grid.to_world(Vector2(100, 36)), 0.9, 0.45, 40.0],
		"raw_store": [grid.to_world(Vector2(22, 56)), -0.3, 0.8, 50.0],
		"fg_store": [grid.to_world(Vector2(170, 16)), 0.3, 0.8, 50.0],
		"sfg_store": [grid.to_world(Vector2(70, 15)), 0.2, 0.85, 40.0],
	}
	for key in shots:
		if shots[key] == null:
			cam.home()
			cam._focus = cam._target_focus
			cam._yaw = cam._target_yaw
			cam._pitch = cam._target_pitch
			cam._distance = cam._target_distance
			cam._update_transform()
		else:
			var p: Array = shots[key]
			_pose(cam, p[0], p[1], p[2], p[3])
		for i in 12:
			await process_frame
		RenderingServer.force_draw()  # a covered window stops drawing and would save an old frame
		var image := root.get_texture().get_image()
		image.save_png(out.path_join(key + ".png"))
		print("saved ", key)
	quit()
