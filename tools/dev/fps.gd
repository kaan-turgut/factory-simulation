extends SceneTree
## Home view rendering cost: uncapped FPS, draw calls, primitives.

const SCENE = preload("res://scenes/factory.tscn")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.size = Vector2i(1280, 800)
	var factory = SCENE.instantiate()
	root.add_child(factory)
	for i in 60:
		await process_frame
	var times := []
	var draws := []
	var prims := []
	var last := Time.get_ticks_usec()
	for i in 150:
		await process_frame
		var now := Time.get_ticks_usec()
		times.append(now - last)
		last = now
		draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		prims.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	times.sort()
	draws.sort()
	prims.sort()
	print("RESULT frame p50 %.2f ms (%.0f FPS), p95 %.2f ms, draws %d, primitives %d, nodes %d" % [times[75] / 1000.0, 1e6 / times[75], times[142] / 1000.0, draws[75], prims[75], factory.get_tree().get_node_count()])
	quit()
