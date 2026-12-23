extends RefCounted
## Random machine speed, read from machine_speed.json. At each update a machine's operating factor
## moves back towards normal and gets a normally distributed change on top. Every draw is seeded by
## the seed, the machine and the update number, so a run repeats exactly whatever else happens.

const Master = preload("res://erp/master_files.gd")

# Minimum, maximum.
const FIELDS := {
	"update_hours": [0.25, 8760.0],
	"normal_percent": [10.0, 200.0],
	"carry_over": [0.0, 1.0],
	"luck_sd": [0.0, 50.0],
	"lowest_percent": [10.0, 200.0],
	"highest_percent": [10.0, 200.0],
	"seed": [-INF, INF]
}


static func load_values(directory: String = "") -> Dictionary:
	var result := Master.read("machine_speed", directory)
	if not result.error.is_empty():
		return result
	if not result.data is Dictionary:
		return {"error": "machine_speed.json: expected named settings."}
	var values: Dictionary = result.data
	values.erase("note")
	var message := problem(values)
	if not message.is_empty():
		return {"error": "machine_speed.json " + message}
	values.seed = int(values.seed)
	return {"error": "", "data": values}


## Why a complete set of settings is not usable, or "".
static func problem(values: Dictionary) -> String:
	for key in values:
		if key != "enabled" and not FIELDS.has(key):
			return "[%s]: unknown setting." % key
	if not values.get("enabled") is bool:
		return "[enabled]: expected true or false."
	for key in FIELDS:
		if not Master.number(values.get(key), FIELDS[key][0], FIELDS[key][1]):
			return "[%s]: expected a number from %s to %s." % [key, FIELDS[key][0], FIELDS[key][1]]
	if values.lowest_percent > values.normal_percent or values.normal_percent > values.highest_percent:
		return "[normal_percent]: must lie between lowest_percent and highest_percent."
	return ""


## The factor (1.0 = standard rate) that follows `factor` at update number `update`.
static func next_factor(values: Dictionary, equipment: StringName, update: int, factor: float) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(values.seed), String(equipment), update])
	var normal: float = values.normal_percent
	var percent: float = normal + values.carry_over * (factor * 100.0 - normal) + rng.randfn(0.0, values.luck_sd)
	return clampf(percent, values.lowest_percent, values.highest_percent) / 100.0
