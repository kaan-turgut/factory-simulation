extends SceneTree
## Run with: godot --headless --path . --script res://tests/machine_audio_test.gd
## Headless runs use the dummy audio driver, so nothing is heard; the test checks which sources
## exist, how the player pool is handed out, the fades and that sound never touches the simulation.

const Factory = preload("res://scenes/factory.gd")
const SCENE = preload("res://scenes/factory.tscn")
const MachineAudio = preload("res://world/machine_audio.gd")
const Line = preload("res://simulation/production_line.gd")

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var factory: Factory = SCENE.instantiate()
	root.add_child(factory)
	factory.set_process(false)
	await process_frame
	await process_frame
	var line := factory.line
	var audio: MachineAudio = factory.floor_view.get_node("MachineAudio")
	_check(audio != null, "The floor builds a machine audio node")

	var missing: Array[StringName] = []
	for id: StringName in MachineAudio.PROFILES:
		if not audio._by_id.has(id):
			missing.append(id)
	_check(missing.is_empty(), "Every machine in the ERP plan has a sound source %s" % [missing])
	_check(audio._players.size() == MachineAudio.POOL, "Only a fixed pool of 3D players exists")
	var not_looping: Array[String] = []
	for loop: String in audio._streams:
		var stream: AudioStreamOggVorbis = audio._streams[loop]
		if stream.loop != (loop != "oven_door"):
			not_looping.append(loop)
	_check(not_looping.is_empty(), "Machine loops loop and the door clunk does not %s" % [not_looping])
	_check(AudioServer.get_bus_index(MachineAudio.BUS) >= 0, "Machine sounds have their own reverb bus")

	var extruder: MachineAudio.Source = audio._by_id[&"Extruder"]
	var camera := factory.camera
	var ticks := line.elapsed_ticks
	var output := line.extruder.total_output
	line.playing = true
	line.extruder.state = Line.Machine.State.RUNNING
	_listen(audio, line, camera, extruder.position, 1.5)
	_check(extruder.running and extruder.player != null and extruder.gain > 0.99,
		"A running machine near the listener gets a player and fades in")
	_check(extruder.player.stream == extruder.stream and is_equal_approx(extruder.player.pitch_scale, extruder.pitch),
		"The player takes the machine's loop and pitch")

	var oven: MachineAudio.Source = audio._by_id[&"Oven"]
	_check(not oven.running and oven.player == null, "An idle oven stays silent")

	var far := extruder.position + Vector3(400, 0, 0)
	_listen(audio, line, camera, far, 2.0)
	_check(extruder.player == null and extruder.gain == 0.0, "A machine far from the listener gives its player back")

	_listen(audio, line, camera, extruder.position, 1.5)
	line.playing = false
	_listen(audio, line, camera, extruder.position, 1.5)
	_check(not extruder.running and extruder.gain == 0.0, "Pausing the simulation fades the machines out")
	_check(audio._hall_target == 0.0, "The hall ambience fades while paused")

	_check(line.elapsed_ticks == ticks and line.extruder.total_output == output,
		"Sound updates never advance or change the simulation")
	print("Machine audio test, %d failures." % _failures)
	root.remove_child(factory)
	factory.free()
	quit(1 if _failures > 0 else 0)


## Points the camera at `focus` and runs the audio for `seconds` in display frames.
func _listen(audio: MachineAudio, line: Line, camera: Camera3D, focus: Vector3, seconds: float) -> void:
	camera.global_position = focus + Vector3(0, 20, 20)
	camera.look_at(focus)
	var step := 1.0 / 30.0
	var elapsed := 0.0
	while elapsed < seconds:
		audio.update(line, camera, focus, step)
		elapsed += step


func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS ", message)
	else:
		_failures += 1
		push_error("FAIL " + message)
