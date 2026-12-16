extends RefCounted
## Day-night cycle driven by the simulation clock (the line's elapsed simulated seconds),
## never by real time, so it pauses with the simulation and keeps up at 60×.
##
## Simulation time 0 is 08:00 on day 1 (erp/clock.gd, START_HOUR). Sunrise is about 05:15,
## sunset about 19:45. Everything is tuned in KEYS below: one row per hour, linearly blended
## and wrapping round midnight. Between sunrise and sunset the directional light follows a sun
## arc; at night the same light becomes a dim, shadowless moon. The `night` column (0 day …
## 1 night) brightens the hall's emissive lamps, its additive floor light pools and a warm
## downward hall-lamp light that skips the grounds, so the hall reads lit while the outside
## gets dark. The grounds' street lights and gatehouse windows glow by the same column.
##
## Work is only done when the clock has moved at least UPDATE_SECONDS since the last update,
## so at 60× it runs about once a real second and not at all while paused. No real lights
## are added outdoors and nothing here writes simulation state.

const Hall = preload("res://world/hall_models.gd")
const Grounds = preload("res://world/grounds_models.gd")

const Clock = preload("res://erp/clock.gd")
## Time of day at simulation time 0.
const START_HOUR := Clock.START_HOUR
## Retune only after the clock has moved this many simulated seconds.
const UPDATE_SECONDS := 60.0

const SUNRISE := 5.25
const SUNSET := 19.75
## Sun height at the top of its arc (degrees) and the compass yaw it passes at midday.
## The midday pose matches the old fixed sun (-58°, yaw -28°), lit from the camera side.
const NOON_ELEVATION := 58.0
const NOON_YAW := -28.0
const MIN_ELEVATION := 5.0
const MOON_ROTATION := Vector3(-48, 35, 0)

## hour, sky, fog, ambient colour, ambient energy, sun colour, sun energy, night (0…1).
## Fog is kept near the scene's own brightness at dawn and dusk; a fog brighter than the
## lit scene washes everything into a flat veil. Sun energy is 0 at sunrise and sunset,
## where the light swaps between sun and moon.
const KEYS := [
	[0.0, Color("#0e1622"), Color("#0e1622"), Color("#3c4d72"), 0.17, Color("#9fb6dc"), 0.16, 1.0],
	[4.4, Color("#0e1622"), Color("#0e1622"), Color("#3c4d72"), 0.17, Color("#9fb6dc"), 0.16, 1.0],
	[SUNRISE, Color("#4f5670"), Color("#2c3242"), Color("#7b7f9c"), 0.24, Color("#ffae78"), 0.0, 0.75],
	[6.0, Color("#b9a99e"), Color("#7d766f"), Color("#c6bfbd"), 0.34, Color("#ffc490"), 0.45, 0.3],
	[7.5, Color("#a9b4ba"), Color("#a9b4ba"), Color("#d3dde8"), 0.46, Color("#fff0da"), 0.9, 0.0],
	[17.5, Color("#a9b4ba"), Color("#a9b4ba"), Color("#d3dde8"), 0.46, Color("#fff0da"), 0.9, 0.0],
	[19.0, Color("#c9a184"), Color("#8a7465"), Color("#d4bba6"), 0.34, Color("#ffa463"), 0.6, 0.3],
	[SUNSET, Color("#584d68"), Color("#2e2a38"), Color("#6f7296"), 0.22, Color("#ff8a52"), 0.0, 0.75],
	[20.75, Color("#0e1622"), Color("#0e1622"), Color("#3c4d72"), 0.17, Color("#9fb6dc"), 0.16, 1.0],
	[24.0, Color("#0e1622"), Color("#0e1622"), Color("#3c4d72"), 0.17, Color("#9fb6dc"), 0.16, 1.0],
]

## Night look of the parts the `night` column drives.
## At night the hall reads as lit by cool fluorescent fittings: an even white light from
## above, cool white lenses, and no warm light circles on the floor (the pools fade out).
const LAMP_LENS := Vector2(1.4, 2.4)          # emission energy day → night
const LENS_DAY := Color("#fff0d0")
const LENS_NIGHT := Color("#eef6ff")
const HALL_POOL_ALPHA := Vector2(0.075, 0.0)
const HALL_LAMP_LIGHT := 1.5                  # energy of the hall's overhead light at night
const GLAZING_DAY := Color("#d3e6f2")
const GLAZING_NIGHT := Color("#1d2a3a")
const GLAZING_ENERGY := Vector2(0.45, 0.25)
const MOON_SPECULAR := 0.15
const SHADOW_FADE := Vector2(0.2, 0.42)       # sun energy over which shadows fade in (off at night)

var _hall: Hall
var _grounds: Grounds
var _last := -INF


func _init(hall: Hall, grounds: Grounds) -> void:
	_hall = hall
	_grounds = grounds


## Hour of day (0 … 24) at a simulation time.
static func hour_at(seconds: float) -> float:
	return Clock.hour(seconds)


## Follows the simulation clock. Cheap when the clock has not moved far enough.
func update(seconds: float) -> void:
	if absf(seconds - _last) < UPDATE_SECONDS:
		return
	_last = seconds
	apply(hour_at(seconds))


## Sets the whole scene to an hour of day (0 … 24).
func apply(hour: float) -> void:
	hour = fposmod(hour, 24.0)
	var row := _sample(hour)
	var environment := _hall.atmosphere
	environment.background_color = row[0]
	environment.fog_light_color = row[1]
	environment.ambient_light_color = row[2]
	environment.ambient_light_energy = row[3]
	var night: float = row[6]
	var sun := _hall.sun
	sun.light_color = row[4]
	sun.light_energy = row[5]
	# Glossy, double-sided leaves catch the low moon as bright spots; damp its highlights.
	sun.light_specular = lerpf(1.0, MOON_SPECULAR, night)
	if hour > SUNRISE and hour < SUNSET:
		var t := (hour - SUNRISE) / (SUNSET - SUNRISE)
		var elevation := maxf(MIN_ELEVATION, NOON_ELEVATION * sin(PI * t))
		# East to west through the midday yaw.
		sun.rotation_degrees = Vector3(-elevation, NOON_YAW + 90.0 - 180.0 * t, 0)
	else:
		sun.rotation_degrees = MOON_ROTATION
	var shadow := clampf(inverse_lerp(SHADOW_FADE.x, SHADOW_FADE.y, row[5]), 0.0, 1.0)
	sun.shadow_enabled = shadow > 0.0
	sun.shadow_opacity = shadow
	var lamps := _hall.lamp_light
	lamps.light_energy = HALL_LAMP_LIGHT * night
	lamps.visible = night > 0.01
	var lens := _hall.lamp_lens()
	lens.emission = LENS_DAY.lerp(LENS_NIGHT, night)
	lens.emission_energy_multiplier = lerpf(LAMP_LENS.x, LAMP_LENS.y, night)
	_hall.pool_glow().albedo_color.a = lerpf(HALL_POOL_ALPHA.x, HALL_POOL_ALPHA.y, night)
	var glass := _hall.glazing()
	glass.emission = GLAZING_DAY.lerp(GLAZING_NIGHT, night)
	glass.emission_energy_multiplier = lerpf(GLAZING_ENERGY.x, GLAZING_ENERGY.y, night)
	if _grounds != null:
		_grounds.set_night(night)


func _sample(hour: float) -> Array:
	for index in range(1, KEYS.size()):
		var next: Array = KEYS[index]
		if hour <= next[0]:
			var previous: Array = KEYS[index - 1]
			var t := inverse_lerp(previous[0], next[0], hour)
			var row := []
			for column in range(1, next.size()):
				if next[column] is Color:
					row.append((previous[column] as Color).lerp(next[column], t))
				else:
					row.append(lerpf(previous[column], next[column], t))
			return row
	return KEYS[0].slice(1)
