extends RefCounted
## Work and travel rules for people, carts and vehicles, read from logistics.json. The catalog holds
## the values, so a saved simulation instance keeps the ones it started with.

const Master = preload("res://erp/master_files.gd")

# Minimum, maximum, whole number.
const FIELDS := {
	"workers": {
		"carry_slowdown_per_kg": [0.0, 1.0, false],
		"cart_slowdown_per_kg": [0.0, 1.0, false],
		"empty_cart_kg": [0.0, 1000.0, false],
		"slowest_loaded_pace": [0.05, 1.0, false]
	},
	"carts": {"handling_seconds": [0.0, 3600.0, false]},
	"sfg_store": {
		"trays_per_cart": [1.0, 100.0, true],
		"trays_per_trip": [1.0, 100.0, true],
		"check_seconds": [0.0, 3600.0, false],
		"pick_seconds": [0.0, 3600.0, false],
		"place_seconds": [0.0, 3600.0, false]
	},
	"material_handler": {
		"walking_speed": [0.25, 5.0, false],
		"jack_slowdown_per_kg": [0.0, 1.0, false],
		"empty_jack_kg": [0.0, 1000.0, false],
		"slowest_loaded_pace": [0.05, 1.0, false],
		"unloading_seconds": [0.0, 3600.0, false],
		"staged_batches": [1.0, 100.0, false],
		"cartons_per_lot": [1.0, 1000.0, true]
	},
	"forklift": {
		"handling_seconds": [0.0, 3600.0, false],
		"seconds_per_level": [0.0, 3600.0, false]
	},
	"freight_lift": {"speed": [0.05, 10.0, false]}
}


static func load_values(directory: String = "") -> Dictionary:
	var result := Master.read("logistics", directory)
	if not result.error.is_empty():
		return result
	if not result.data is Dictionary:
		return {"error": "logistics.json: expected named sections."}
	for section in result.data:
		if section != "note" and not FIELDS.has(section):
			return {"error": "logistics.json: unknown section %s." % section}
	var values := {}
	for section in FIELDS:
		var row: Variant = result.data.get(section)
		if not row is Dictionary:
			return {"error": "logistics.json [%s]: required section." % section}
		for field in row:
			if field != "note" and not FIELDS[section].has(field):
				return {"error": "logistics.json [%s].%s: unknown setting." % [section, field]}
		values[section] = {}
		for field in FIELDS[section]:
			var limits: Array = FIELDS[section][field]
			if not Master.number(row.get(field), limits[0], limits[1], limits[2]):
				return {"error": "logistics.json [%s].%s: expected a %snumber from %s to %s." % [
					section, field, "whole " if limits[2] else "", limits[0], limits[1]]}
			values[section][field] = int(row[field]) if limits[2] else float(row[field])
	return {"error": "", "data": values}


## Share of normal walking speed while carrying `kilograms` in both arms.
static func carry_pace(rules: Dictionary, kilograms: float) -> float:
	var row: Dictionary = rules.workers
	return clampf(1.0 - row.carry_slowdown_per_kg * kilograms, row.slowest_loaded_pace, 1.0)


## Share of normal walking speed while pushing a cart holding `load_kg` of stock.
static func cart_pace(rules: Dictionary, load_kg: float) -> float:
	var row: Dictionary = rules.workers
	return clampf(1.0 - row.cart_slowdown_per_kg * (row.empty_cart_kg + load_kg), row.slowest_loaded_pace, 1.0)


## Share of normal walking speed while pulling a pallet jack carrying `load_kg`.
static func jack_pace(rules: Dictionary, load_kg: float) -> float:
	var row: Dictionary = rules.material_handler
	return clampf(1.0 - row.jack_slowdown_per_kg * (row.empty_jack_kg + load_kg), row.slowest_loaded_pace, 1.0)
