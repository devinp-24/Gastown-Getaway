class_name Medals
extends RefCounted
## Bronze, silver and gold times for every race (races/medals.json, made by
## tools/make_medals.py). On a circuit they're for a lap. What you've won is worked out from
## your best times, so it never needs saving.

enum {NONE, BRONZE, SILVER, GOLD}

const NAMES := ["", "Bronze", "Silver", "Gold"]
const COLOURS := [Color(1, 1, 1, 0.25), Color(0.85, 0.52, 0.27), Color(0.82, 0.86, 0.92), Color(1.0, 0.8, 0.2)]

static var _times := {}


## [bronze, silver, gold] in seconds.
static func times(race_id: String) -> Array:
	if _times.is_empty():
		_times = JSON.parse_string(FileAccess.get_file_as_string("res://races/medals.json"))
	return _times.get(race_id, [0.0, 0.0, 0.0])


## The medal a time is worth.
static func worth(race_id: String, seconds: float) -> int:
	if seconds <= 0.0:
		return NONE
	var t := times(race_id)
	for m in [GOLD, SILVER, BRONZE]:
		# To the tenth, like the clock on screen: 1:20.0 wins a 1:20.0 medal.
		if snappedf(seconds, 0.1) <= float(t[m - 1]) + 0.001:
			return m
	return NONE


static func won(race_id: String) -> int:
	return worth(race_id, SaveData.best_time(race_id))


## A medal's time, for reading: they're whole seconds.
static func clock(seconds: float) -> String:
	return "%d:%02d" % [roundi(seconds) / 60, roundi(seconds) % 60]


## How many of each medal you have in these races: [none, bronze, silver, gold].
static func tally(races: Array) -> Array:
	var out := [0, 0, 0, 0]
	for r in races:
		out[won(r["id"])] += 1
	return out
