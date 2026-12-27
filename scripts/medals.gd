class_name Medals
extends RefCounted
## Bronze, silver and gold times for every race (races/medals.json, made by
## tools/make_medals.py). On a circuit they're for a lap. What you've won is worked out from
## your best times, so it never needs saving. Taxi and Bus have scores instead, where more is
## better: theirs are in races/taxi.json and races/bus.json.

enum {NONE, BRONZE, SILVER, GOLD}

const NAMES := ["", "Bronze", "Silver", "Gold"]
const COLOURS := [Color(1, 1, 1, 0.25), Color(0.85, 0.52, 0.27), Color(0.82, 0.86, 0.92), Color(1.0, 0.8, 0.2)]

static var _times := {}
static var _goals := {}  # job id -> [bronze, silver, gold]


## Whether it's scored (a job) and not timed.
static func scored(id: String) -> bool:
	if _goals.is_empty():
		for path: String in ["res://races/taxi.json", "res://races/bus.json"]:
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			for r: Dictionary in (d["shifts"] if d is Dictionary else d):
				_goals[r["id"]] = r["targets"]
	return _goals.has(id)


## [bronze, silver, gold] in seconds (or dollars, or per cent: see scored()).
static func times(race_id: String) -> Array:
	if scored(race_id):
		return _goals[race_id]
	if _times.is_empty():
		_times = JSON.parse_string(FileAccess.get_file_as_string("res://races/medals.json"))
	return _times.get(race_id, [0.0, 0.0, 0.0])


## The medal a time is worth.
static func worth(race_id: String, seconds: float) -> int:
	if seconds <= 0.0:
		return NONE
	var t := times(race_id)
	if scored(race_id):
		for m in [GOLD, SILVER, BRONZE]:
			if seconds >= float(t[m - 1]) - 0.001:
				return m
		return NONE
	for m in [GOLD, SILVER, BRONZE]:
		# To the tenth, like the clock on screen: 1:20.0 wins a 1:20.0 medal.
		if snappedf(seconds, 0.1) <= float(t[m - 1]) + 0.001:
			return m
	return NONE


static func won(race_id: String) -> int:
	return worth(race_id, SaveData.best_score(race_id) if scored(race_id) else SaveData.best_time(race_id))


## A medal's time or score, for reading.
static func say(id: String, value: float) -> String:
	if not scored(id):
		return clock(value)
	return "%d%%" % roundi(value) if id.begins_with("bus") else "$%d" % floori(value + 0.001)


## A medal's time, for reading: they're whole seconds.
static func clock(seconds: float) -> String:
	return "%d:%02d" % [roundi(seconds) / 60, roundi(seconds) % 60]


## How many of each medal you have in these races: [none, bronze, silver, gold].
static func tally(races: Array) -> Array:
	var out := [0, 0, 0, 0]
	for r in races:
		out[won(r["id"])] += 1
	return out
