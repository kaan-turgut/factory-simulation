extends SceneTree
## Run with: godot --headless --path . --script res://tests/machine_speed_test.gd
## Random machine speeds: timing of updates, the pull back to normal, long-run spread, limits,
## repeatability, saves, fixed machines and the scenario switch.

const Line = preload("res://simulation/production_line.gd")
const Speed = Line.MachineSpeed
const Save = preload("res://erp/save_game.gd")
const API = preload("res://agent/agent_api.gd")
const BAKE := &"BakingLine01"

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_rule()
	_long_run()
	_timing()
	_repeatable_and_saved()
	_fixed_and_off()
	_settings()
	print("Machine speed: %d checks, %d failures." % [_checks, _failures])
	quit(int(_failures > 0))


func _line(changes: Dictionary = {}) -> Line:
	var line := Line.new()
	line.enable_erp()
	_check(line.validation_error.is_empty() and line.set_machine_speed(changes).is_empty(), "Line starts " + line.validation_error)
	line.set_playing(true)
	return line


func _rule() -> void:
	var values: Dictionary = Speed.load_values().data
	_check(values.enabled and values.update_hours == 8 and values.normal_percent == 100 and is_equal_approx(values.carry_over, 0.7)
		and values.luck_sd == 5, "Shipped settings are the agreed ones")
	values.luck_sd = 0.0
	_check(is_equal_approx(Speed.next_factor(values, BAKE, 1, 0.9), 0.93), "Without luck 90 % recovers to 93 %")
	_check(is_equal_approx(Speed.next_factor(values, BAKE, 1, 1.1), 1.07), "Without luck 110 % settles to 107 %")


func _long_run() -> void:
	var values: Dictionary = Speed.load_values().data
	var count := 20000
	var factor := 1.0
	var total := 0.0
	var squares := 0.0
	var inside := true
	for update in count:
		factor = Speed.next_factor(values, BAKE, update, factor)
		total += factor * 100.0
		squares += pow(factor * 100.0 - 100.0, 2.0)
		inside = inside and factor >= 0.5 and factor <= 1.2
	var mean := total / count
	var spread := sqrt(squares / count)
	print("  long run: mean %.2f %%, spread %.2f points" % [mean, spread])
	_check(absf(mean - 100.0) < 0.5, "Speeds stay centred on normal (%.2f)" % mean)
	_check(absf(spread - 7.0) < 0.4, "Long-run spread is about 7 points (%.2f)" % spread)
	values.luck_sd = 50.0
	for update in 500:
		factor = Speed.next_factor(values, BAKE, update, factor)
		inside = inside and factor >= 0.5 and factor <= 1.2
	_check(inside, "Speeds never leave the limits")


func _timing() -> void:
	var line := _line()
	_check(line.operating_factors.values().all(func(f: float) -> bool: return f == 1.0), "Nothing is drawn before the run starts")
	line.advance(Line.STEP_SECONDS)
	var first := line.operating_factors.duplicate()
	var different := {}
	for value in first.values():
		different[value] = true
	_check(different.size() == first.size(), "Every machine draws its own speed at the start")
	# Jump to just before 16:00 instead of playing eight idle hours.
	line.elapsed_ticks = roundi(8 * 3600 / Line.STEP_SECONDS) - 2
	line.advance(Line.STEP_SECONDS * 2)
	_check(line.operating_factors == first, "Speeds hold for the whole eight hours")
	line.advance(Line.STEP_SECONDS)
	_check(line.speed_update == 1 and line.operating_factors.keys().all(func(id) -> bool: return line.operating_factors[id] != first[id]),
		"All machines change at eight hours")


func _repeatable_and_saved() -> void:
	var quick := {"update_hours": 0.25}
	var a := _line(quick)
	var b := _line(quick)
	var other := _line({"update_hours": 0.25, "seed": 2})
	for line in [a, b, other]:
		line.advance(1000.0)
	_check(a.operating_factors == b.operating_factors, "The same seed repeats the same speeds")
	_check(a.operating_factors != other.operating_factors, "Another seed gives other speeds")
	var saved := Save.snapshot(a)
	var restored := Save.restore(saved)
	_check(restored.error.is_empty() and restored.line.operating_factors == a.operating_factors and restored.line.machine_speed == a.machine_speed,
		"A save keeps speeds and settings")
	restored.line.set_playing(true)
	for line in [a, restored.line]:
		line.advance(1000.0)
	_check(a.speed_update == 2 and restored.line.operating_factors == a.operating_factors, "A restored run draws the same next speeds")
	for key in ["machine_speed", "speed_update", "fixed_factors"]:
		saved.line.erase(key)
	restored = Save.restore(saved)
	restored.line.set_playing(true)
	restored.line.advance(1.0)
	_check(restored.error.is_empty() and restored.line.machine_speed.enabled and restored.line.speed_update == 0,
		"A save from before random speeds opens and starts using them")


func _fixed_and_off() -> void:
	var line := _line({"update_hours": 0.25})
	line.set_operating_factor(BAKE, 50.0)
	line.advance(1000.0)
	_check(line.operating_factors[BAKE] == 0.5 and line.operating_factors[&"BakingLine02"] != 1.0, "A factor set by hand stays, the others vary")
	var off := _line({"enabled": false})
	off.advance(10.0)
	_check(off.operating_factors.values().all(func(f: float) -> bool: return f == 1.0), "Switched off, machines run at 100 %")
	var api := API.new()
	_check(not api.load_scenario_data({"machine_speed": {"enabled": false}}).has("error") and not api.line.machine_speed.enabled,
		"A scenario can switch it off")
	_check(api.load_scenario_data({"machine_speed": {"luck": 3}}).has("error"), "A scenario with an unknown setting is refused")


func _settings() -> void:
	var line := _line()
	for bad in [{"luck_sd": -1}, {"carry_over": 1.2}, {"update_hours": 0}, {"enabled": "yes"}, {"lowest_percent": 110}, {"seed": "x"}]:
		_check(not line.set_machine_speed(bad).is_empty(), "Refused: " + str(bad))


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAILED: " + description)
