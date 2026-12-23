extends RefCounted
## Setting definitions shared by simulation validation and the station inspector.

const Master = preload("res://erp/master_files.gd")
const TECHNICAL := {&"packing_rate": ["Packer", "rate"]}

# Label, minimum, maximum, increment.
const SPECS := {
	&"floor_speed": ["Floor crew speed (m/s)", 0.25, 5.0, 0.05],
	&"floor_count": ["Floor crew (applies when idle)", 1.0, 9.0, 1.0],
	&"cooked_capacity": ["Tray cart capacity (kg)", 1.0, 300.0, 0.5],
	&"cooked_count": ["Tray carts (applies when idle)", 1.0, 4.0, 1.0],
	&"coated_cart_capacity": ["Coated cart capacity (kg)", 1.0, 300.0, 0.5],
	&"coated_cart_count": ["Coated carts (applies when idle)", 1.0, 4.0, 1.0],
	&"pack_wip_capacity": ["Packaging WIP capacity (kg)", 1.0, 500.0, 0.5],
	&"packing_rate": ["Packaging rate (kg/h)", 0.0, 36000.0, 1.0],
	&"box_kg": ["Box size (kg)", 1.0, 50.0, 0.25],
	&"pallet_boxes": ["Boxes per pallet", 1.0, 32.0, 1.0],
	&"lift_speed": ["Forklift speed (m/s)", 0.25, 8.0, 0.05]
}


static func load_values(directory: String = "") -> Dictionary:
	var result := Master.read("simulation_defaults", directory)
	if not result.error.is_empty():
		return result
	if not result.data is Dictionary:
		return {"error": "simulation_defaults.json: expected named parameters."}
	var centers := Master.index("work_centers", "id", ["equipment", "technical"], directory)
	if not centers.error.is_empty():
		return centers
	var equipment := {}
	for row in centers.data.values():
		equipment[row.equipment] = row.technical
	var values: Dictionary[StringName, float] = {}
	for key in SPECS:
		var spec: Array = SPECS[key]
		var value: Variant = result.data.get(String(key))
		if TECHNICAL.has(key):
			value = null
			var ref: Array = TECHNICAL[key]
			var technical: Variant = equipment.get(ref[0], {})
			if technical is Dictionary:
				var source: Variant = technical.get("max_rate_kg_h", technical.get(ref[1])) if ref[1] == "rate" else technical.get(ref[1])
				if Master.number(source):
					value = float(source) / (ref[2] if ref.size() == 3 else 1.0)
		var whole: bool = key in [&"floor_count", &"cooked_count", &"coated_cart_count", &"pallet_boxes"]
		if not Master.number(value, spec[1], spec[2], whole):
			return {"error": "%s.json [%s]: missing or outside permitted range." % [
				"work_centers" if TECHNICAL.has(key) else "simulation_defaults", key]}
		values[key] = float(value)
	return {"error": "", "data": values}


## Hour of day (0 … 24) at which a new run starts.
static func start_hour(directory: String = "") -> Dictionary:
	var result := Master.read("simulation_defaults", directory)
	if not result.error.is_empty():
		return result
	if not result.data is Dictionary or not Master.number(result.data.get("start_hour"), 0.0, 23.99):
		return {"error": "simulation_defaults.json [start_hour]: expected an hour of day from 0 to 23.99."}
	return {"error": "", "data": float(result.data.start_hour)}


static func defaults() -> Dictionary[StringName, float]:
	var result := load_values()
	var values: Dictionary[StringName, float] = {}
	# Safe construction values allow the scene to display validation errors before running.
	for key in SPECS:
		values[key] = result.get("data", {}).get(key, SPECS[key][1])
	return values
