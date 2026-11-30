extends Node3D
## Machine sounds. Visual layer only: reads the simulation's state and never writes it.
##
## Every machine is a sound source with its own loop (assets/audio/, built by
## tools/audio/build_sounds.py). Only a small pool of 3D players exists; every UPDATE_SECONDS it is
## handed to the running sources nearest the listener, so the cost stays flat however many
## machines run. Loops fade in and out with the machine state and fall silent while the simulation
## is paused. The listener sits between the camera and its focus point, so zooming in brings the
## machines closer instead of the whole hall going quiet when zoomed out.

const Line = preload("res://simulation/production_line.gd")
const Operator = preload("res://simulation/operator.gd")

const BUS := &"Machines"
const SETTINGS_PATH := "user://audio.cfg"
const POOL := 8
const UPDATE_SECONDS := 0.25
## Seconds for a loop to fade fully in or out.
const FADE_SECONDS := 0.7
## The listener sits this share of the way from the focus point to the camera.
const LISTENER_SHARE := 0.32
const SOURCE_HEIGHT := 1.4
const SILENT := 0.002

## Equipment id -> [loop, level in dB, pitch]. Twin machines get a slightly different pitch so
## two of the same kind do not sound like copies.
const PROFILES := {
	&"Extruder": ["extruder", -3.0, 1.0],
	&"Oven": ["oven", -5.0, 1.0],
	&"Oven02": ["oven", -5.0, 0.95],
	&"Coater": ["enrober", -4.0, 1.0],
	&"Coater02": ["enrober", -4.0, 1.05],
	&"Packer": ["wrapper", -3.0, 1.0],
	&"Packer02": ["wrapper", -3.0, 1.07],
	&"CreamMixer": ["mixer", -5.0, 1.0],
	&"Spreader": ["spreader", -6.0, 1.0],
	&"Cutter": ["cutter", -3.0, 1.0],
	&"CoolingTunnel": ["cooling_tunnel", -7.0, 1.0],
	&"GumMixer": ["gum_mixer", -4.0, 1.0],
	&"GumSheeter": ["forming", -5.0, 0.93],
	&"FruitFormer": ["forming", -5.0, 1.09],
	&"GumConditioner": ["conditioner", -8.0, 1.0],
	&"GumPan01": ["coating_pan", -5.0, 1.0],
	&"GumPan02": ["coating_pan", -5.0, 0.95],
	&"GumPan03": ["coating_pan", -5.0, 1.05],
	&"WalletPacker": ["wallet_packer", -5.0, 1.0],
	&"BottleFiller": ["bottle_filler", -5.0, 1.0],
	# No recordings of their own yet: the roaster's burner and fans reuse the oven loop lower,
	# the pouch packer the wallet packer's mechanism slower.
	&"NutRoaster": ["oven", -5.0, 0.86],
	&"PouchPacker": ["wallet_packer", -5.0, 0.9],
}
## Cells whose work is a timed batch rather than a running rate.
const BATCH_CELLS := [&"CreamMixer", &"GumMixer", &"GumPan01", &"GumPan02", &"GumPan03", &"NutRoaster"]
const FORKLIFT_DRIVE_DB := -9.0
const FORKLIFT_LIFT_DB := -4.0
const FORKLIFT_BEEP_DB := -14.0
const HALL_DB := -17.0
const DOOR_DB := -2.0


class Source:
	var id: StringName
	var stream: AudioStream
	var level_db := 0.0
	var pitch := 1.0
	var position := Vector3.ZERO
	var gain := 0.0
	var running := false
	## Among the running sources nearest the listener that the pool serves.
	var wanted := false
	var player: AudioStreamPlayer3D


var _sources: Array[Source] = []
var _by_id: Dictionary[StringName, Source] = {}
var _players: Array[AudioStreamPlayer3D] = []
var _streams := {}
var _listener: AudioListener3D
var _hall: AudioStreamPlayer
var _door: AudioStreamPlayer3D
var _door_open := {}
var _equipment := {}
var _clock := UPDATE_SECONDS
var _hall_gain := 0.0
var _hall_target := 0.0
## Headless runs (tests, agent batch runs) have no audio output: everything is tracked but nothing
## plays, so no playback outlives the scene.
var _audible := AudioServer.get_driver_name() != "Dummy"


## Reads the saved volume and mute state and makes sure the machine bus exists. Safe to call twice.
static func apply_settings() -> void:
	_ensure_bus()
	var settings := ConfigFile.new()
	settings.load(SETTINGS_PATH)
	AudioServer.set_bus_mute(0, settings.get_value("audio", "muted", false))
	AudioServer.set_bus_volume_db(0, linear_to_db(settings.get_value("audio", "volume", 0.8)))


static func save_settings(muted: bool, volume: float) -> void:
	var settings := ConfigFile.new()
	settings.set_value("audio", "muted", muted)
	settings.set_value("audio", "volume", volume)
	settings.save(SETTINGS_PATH)
	AudioServer.set_bus_mute(0, muted)
	AudioServer.set_bus_volume_db(0, linear_to_db(volume))


static func is_muted() -> bool:
	return AudioServer.is_bus_mute(0)


static func volume() -> float:
	return db_to_linear(AudioServer.get_bus_volume_db(0))


## A bus with a light hall reverb: one shared effect instead of per-source processing.
static func _ensure_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, BUS)
	AudioServer.set_bus_send(index, &"Master")
	var reverb := AudioEffectReverb.new()
	reverb.room_size = 0.62
	reverb.damping = 0.55
	reverb.spread = 0.8
	reverb.hipass = 0.15
	reverb.dry = 1.0
	reverb.wet = 0.14
	AudioServer.add_bus_effect(index, reverb)


## `equipment` maps equipment ids to their view nodes; only ids with a profile get a source.
## Positions are in the floor's space, which is also the simulation's space (this node sits at
## the floor's origin).
func configure(equipment: Dictionary) -> void:
	name = "MachineAudio"
	apply_settings()
	_equipment = equipment
	for id: StringName in PROFILES:
		if equipment.has(id):
			var profile: Array = PROFILES[id]
			_add_source(id, profile[0], profile[1], profile[2], equipment[id].position)
	_add_source(&"Forklift", "forklift", FORKLIFT_DRIVE_DB, 0.8, Vector3.ZERO)
	_add_source(&"ForkliftBeep", "forklift_beep", FORKLIFT_BEEP_DB, 1.0, Vector3.ZERO)
	for index in POOL:
		var player := AudioStreamPlayer3D.new()
		player.bus = BUS
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.unit_size = 12.0
		player.max_distance = 75.0
		player.panning_strength = 0.8
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		player.volume_db = -80.0
		add_child(player)
		_players.append(player)
	_door = AudioStreamPlayer3D.new()
	_door.bus = BUS
	_door.stream = _stream("oven_door")
	_door.unit_size = 12.0
	_door.max_distance = 60.0
	_door.max_polyphony = 2
	_door.volume_db = DOOR_DB
	add_child(_door)
	_hall = AudioStreamPlayer.new()
	_hall.bus = BUS
	_hall.stream = _stream("hall")
	_hall.volume_db = -80.0
	add_child(_hall)
	_listener = AudioListener3D.new()
	add_child(_listener)
	_listener.make_current()


## Stop playback before the node goes, so the audio server lets go of the streams.
func _exit_tree() -> void:
	for player in _players:
		player.stop()
	if _door != null:
		_door.stop()
	if _hall != null:
		_hall.stop()


func _add_source(id: StringName, loop: String, level_db: float, pitch: float, at: Vector3) -> void:
	var source := Source.new()
	source.id = id
	source.stream = _stream(loop)
	source.level_db = level_db
	source.pitch = pitch
	source.position = at + Vector3.UP * SOURCE_HEIGHT
	_sources.append(source)
	_by_id[id] = source


func _stream(loop: String) -> AudioStream:
	if not _streams.has(loop):
		var stream := load("res://assets/audio/%s.ogg" % loop) as AudioStreamOggVorbis
		stream.loop = loop != "oven_door"
		_streams[loop] = stream
	return _streams[loop]


## Called every frame, also while paused, so loops can fade out.
func update(line: Line, camera: Camera3D, focus: Vector3, delta: float) -> void:
	if _listener == null:
		return
	var eye := camera.global_position
	_listener.global_transform = Transform3D(camera.global_basis, focus.lerp(eye, LISTENER_SHARE))
	_clock += delta
	if _clock >= UPDATE_SECONDS:
		_clock = 0.0
		_read_states(line)
		_assign_players()
	_fade(delta, line)


func _read_states(line: Line) -> void:
	var playing := line.playing
	var count := 0
	for source in _sources:
		source.running = playing and _running(line, source.id)
		count += int(source.running and source.id in PROFILES)
	var lift := line.forklift
	var forklift := _by_id[&"Forklift"]
	var moving := not lift.position.is_equal_approx(lift.previous_position)
	var handling := lift.state in [Operator.State.LOADING, Operator.State.UNLOADING]
	forklift.running = playing and (moving or handling)
	forklift.level_db = FORKLIFT_LIFT_DB if handling else FORKLIFT_DRIVE_DB
	forklift.pitch = 1.0 if handling else 0.8
	_by_id[&"ForkliftBeep"].running = playing and moving
	# The hall bed follows how busy the floor is, with a quiet floor while anything runs.
	_hall_target = 0.0 if count == 0 else clampf(0.35 + count * 0.08, 0.0, 1.0)
	for id: StringName in [&"Oven", &"Oven02"]:
		if not line.ovens.has(id) or not _equipment.has(id):
			continue
		var oven: Line.Oven = line.ovens[id]
		var worker := line.find_operator(oven.owner) if oven.owner != &"" else null
		var open := worker != null and worker.state in [Operator.State.LOADING, Operator.State.UNLOADING]
		if playing and open != _door_open.get(id, false):
			_door.position = _equipment[id].position + Vector3.UP * SOURCE_HEIGHT
			if _audible:
				_door.play()
		_door_open[id] = open


func _running(line: Line, id: StringName) -> bool:
	match id:
		&"Extruder":
			return line.extruder.state == Line.Machine.State.RUNNING
		&"Oven", &"Oven02":
			return line.ovens.has(id) and line.ovens[id].state == Line.Oven.State.COOKING
		&"Coater", &"Coater02":
			return line.coaters.has(id) and line.coaters[id].state == Line.Machine.State.RUNNING
		&"Packer":
			return line.packer.state == Line.Machine.State.RUNNING
		&"Forklift", &"ForkliftBeep":
			return false
	if line.erp == null:
		return false
	var cell := line.active_cell(id)
	if cell == null:
		return false
	if id in BATCH_CELLS:
		return cell.remaining > 0.0
	return cell.machine.state == Line.Machine.State.RUNNING


## Gives the pool to the running sources nearest the listener. A player leaving a source fades out
## first and is reused once silent, so nothing cuts off mid-sound.
func _assign_players() -> void:
	var lift := _by_id[&"Forklift"]
	var hear := to_local(_listener.global_position)
	var wanted: Array[Source] = []
	for source in _sources:
		if source.running and source.position.distance_to(hear) < 75.0:
			wanted.append(source)
	wanted.sort_custom(func(a: Source, b: Source) -> bool:
		return a.position.distance_squared_to(hear) < b.position.distance_squared_to(hear))
	wanted = wanted.slice(0, POOL)
	for source in _sources:
		source.wanted = source in wanted
	var free: Array[AudioStreamPlayer3D] = []
	for player in _players:
		var holder := _holder_of(player)
		if holder == null or (holder not in wanted and holder.gain <= SILENT):
			if holder != null:
				holder.player = null
				holder.gain = 0.0
			player.stop()
			free.append(player)
	for source in wanted:
		if source.player != null or free.is_empty():
			continue
		var player: AudioStreamPlayer3D = free.pop_back()
		source.player = player
		player.stream = source.stream
		player.pitch_scale = source.pitch
		player.position = source.position
		player.volume_db = -80.0
		# Start each machine at its own place in the loop so twins never play in step.
		if _audible:
			player.play(fposmod(float(hash(source.id) % 1000) * 0.0137, source.stream.get_length()))
	if lift.player != null:
		lift.player.pitch_scale = lift.pitch


func _holder_of(player: AudioStreamPlayer3D) -> Source:
	for source in _sources:
		if source.player == player:
			return source
	return null


func _fade(delta: float, line: Line) -> void:
	var step := delta / FADE_SECONDS
	var lift := line.forklift
	var at := lift.previous_position.lerp(lift.position, line.interpolation()) + Vector3.UP * SOURCE_HEIGHT
	_by_id[&"Forklift"].position = at
	_by_id[&"ForkliftBeep"].position = at + Vector3.UP * 0.8
	for source in _sources:
		var player := source.player
		var target := 1.0 if source.running and source.wanted and player != null else 0.0
		source.gain = move_toward(source.gain, target, step)
		if player == null:
			continue
		if source.id in [&"Forklift", &"ForkliftBeep"]:
			player.position = source.position
		player.volume_db = source.level_db + linear_to_db(maxf(source.gain, 0.0001))
		player.stream_paused = source.gain <= SILENT and not (source.running and source.wanted)
	_hall_gain = move_toward(_hall_gain, _hall_target, step * 0.5)
	if _hall_gain > SILENT and not _hall.playing and _audible:
		_hall.play()
	elif _hall_gain <= SILENT and _hall.playing:
		_hall.stop()
	_hall.volume_db = HALL_DB + linear_to_db(maxf(_hall_gain, 0.0001))
