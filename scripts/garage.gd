class_name Garage
extends RefCounted
## Which cars you may drive. Five are yours from the start; the others are earned by
## racing. What counts is your best result in each race since this was added: finishing a
## Blitz counts as a top three, but only beating opponents counts as a win.
## (Opponents drive whatever they like: `in_opponent_pool` in car_stats.gd.)

const TOP_THREE := "top three"
const WINS := "wins"
## Car name -> [what, how many different races]. Cars that aren't here are always open.
const RULES := {
	"Tantalus": [TOP_THREE, 2],
	"Blackcomb": [TOP_THREE, 4],
	"Fiamma": [TOP_THREE, 6],
	"Galvani": [WINS, 3],
	"Velox": [WINS, 6],
}
const FILE_SECTION := "garage"


static func unlock_all() -> bool:
	return bool(SaveData.setting("unlock_all_cars", false))


## How many different races have earned you this, out of the results saved for the garage.
static func tally(what: String) -> int:
	var results := SaveData.section(FILE_SECTION)
	var n := 0
	for id: String in results:
		if int(results[id]) == 1 or what == TOP_THREE:
			n += 1
	return n


static func is_open(stats: CarStats) -> bool:
	if stats.secret != "":
		return Secrets.has(stats.secret)  # "Unlock all cars" doesn't find them for you
	if not RULES.has(stats.display_name) or unlock_all():
		return true
	var rule: Array = RULES[stats.display_name]
	return tally(rule[0]) >= int(rule[1])


## What's still needed, e.g. "Finish in the top three in 2 more races."
static func needs(stats: CarStats) -> String:
	if not RULES.has(stats.display_name):
		return ""
	var rule: Array = RULES[stats.display_name]
	var done := tally(rule[0])
	var left := int(rule[1]) - done
	if rule[0] == WINS:
		return "Win %d %sCheckpoint or Circuit race%s to unlock it." % [left, "more " if done > 0 else "", "" if left == 1 else "s"]
	return "Finish in the top three in %d %srace%s to unlock it. Blitz races count too." % [left, "more " if done > 0 else "", "" if left == 1 else "s"]


## After a race: `place` 1 to 3 against opponents, or 0 for a finished Blitz. Returns the
## cars that opened because of it.
static func record(race_id: String, place: int, cars: Array) -> Array:
	var shut := cars.filter(func(s: CarStats) -> bool: return not is_open(s))
	var worth := place if place > 0 else 3
	if worth <= 3:
		var best := int(SaveData.section(FILE_SECTION).get(race_id, 99))
		if worth < best:
			SaveData.put(FILE_SECTION, race_id, worth)
	return shut.filter(func(s: CarStats) -> bool: return is_open(s))
