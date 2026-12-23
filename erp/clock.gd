extends RefCounted
## Time of day for the simulation clock. Simulated seconds still count from the start of the run
## (saves, scenarios, the agent API and every order time use them); a run always starts on day 1
## at `start_hour`, so simulated second t is start_hour + t on the wall clock and days turn over at
## midnight. Day 1 is therefore shorter than a full day.

## Start hour of saves made before it was stored with them.
const DEFAULT_START_HOUR := 8.0
const DAY := 86400.0

## Hour of day at simulation time 0. New runs take it from simulation_defaults.json; saves keep theirs.
static var start_hour := DEFAULT_START_HOUR


## Seconds since midnight (0 … 86400) at a simulation time.
static func of_day(seconds: float) -> float:
	return fposmod(seconds + start_hour * 3600.0, DAY)


## Hour of day (0 … 24) at a simulation time.
static func hour(seconds: float) -> float:
	return of_day(seconds) / 3600.0


## Day number, 1 for the day the run starts.
static func day(seconds: float) -> int:
	return 1 + floori((seconds + start_hour * 3600.0) / DAY)


## Simulation time of the midnight that starts the day containing `seconds` (negative on day 1).
static func midnight(seconds: float) -> float:
	return (day(seconds) - 1) * DAY - start_hour * 3600.0


## Simulation time of midnight at the start of day `number`.
static func day_start(number: int) -> float:
	return (number - 1) * DAY - start_hour * 3600.0


## "08:00:00", or "08:00" without seconds.
static func time_text(seconds: float, with_seconds: bool = true) -> String:
	var t := floori(of_day(maxf(0.0, seconds)))
	if with_seconds:
		return "%02d:%02d:%02d" % [t / 3600, (t / 60) % 60, t % 60]
	return "%02d:%02d" % [t / 3600, (t / 60) % 60]


## "D1 08:00:00".
static func text(seconds: float) -> String:
	return "D%d %s" % [day(maxf(0.0, seconds)), time_text(seconds)]


## "D1 08:00", for form fields.
static func short_text(seconds: float) -> String:
	return "D%d %s" % [day(maxf(0.0, seconds)), time_text(seconds, false)]


## Reads a time typed in a form as a simulation time: "D2 10:30" (or "D2 10:30:15") is that day and
## time; "10:30" is the next 10:30 at or after `now`; a plain number is still read as minutes since
## the run started. Returns NAN when the text is none of these or the time is before the run.
static func parse(copy: String, now: float) -> float:
	var typed := copy.strip_edges().to_upper()
	if typed.is_valid_float():
		return typed.to_float() * 60.0
	var number := day(now)
	var clock := typed
	if typed.begins_with("D"):
		var parts := typed.substr(1).split(" ", false)
		if parts.size() != 2 or not parts[0].is_valid_int() or parts[0].to_int() < 1:
			return NAN
		number = parts[0].to_int()
		clock = parts[1]
	var fields := clock.split(":")
	if fields.size() < 2 or fields.size() > 3:
		return NAN
	for field in fields:
		if not field.is_valid_int():
			return NAN
	var hours := fields[0].to_int()
	var minutes := fields[1].to_int()
	var secs := fields[2].to_int() if fields.size() == 3 else 0
	if hours < 0 or hours > 23 or minutes < 0 or minutes > 59 or secs < 0 or secs > 59:
		return NAN
	var result := day_start(number) + hours * 3600.0 + minutes * 60.0 + secs
	if not typed.begins_with("D") and result < now:
		result += DAY
	return result if result >= 0.0 else NAN
