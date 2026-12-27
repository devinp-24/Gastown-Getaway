class_name SaveData
extends RefCounted
## Progress between sessions: best times and places, how many races are unlocked in each
## mode, and settings
## (volumes, display, the last choices made in the menus, each car's colour).

static var path := "user://progress.cfg"


static func _load() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(path)  # missing file just means a fresh start
	return cfg


## Best time for a race in seconds, or 0.0 if never finished.
static func best_time(race_id: String) -> float:
	return float(_load().get_value("best", race_id, 0.0))


## Stores a finish time. Returns true if it's a new record.
static func record_time(race_id: String, seconds: float) -> bool:
	var cfg := _load()
	var best := float(cfg.get_value("best", race_id, 0.0))
	if best > 0.0 and seconds >= best:
		return false
	cfg.set_value("best", race_id, seconds)
	cfg.save(path)
	return true


## Best score in a job (Taxi: dollars, Bus: per cent), or 0.0 if never done.
static func best_score(id: String) -> float:
	return float(_load().get_value("score", id, 0.0))


static func record_score(id: String, score: float) -> bool:
	var cfg := _load()
	if score <= float(cfg.get_value("score", id, 0.0)):
		return false
	cfg.set_value("score", id, score)
	cfg.save(path)
	return true


## Best finishing place in a race against opponents, or 0 if never finished.
static func best_place(race_id: String) -> int:
	return int(_load().get_value("place", race_id, 0))


static func record_place(race_id: String, place: int) -> void:
	var cfg := _load()
	var best := int(cfg.get_value("place", race_id, 0))
	if best == 0 or place < best:
		cfg.set_value("place", race_id, place)
		cfg.save(path)


## Everything in one part of the file (key -> value).
static func section(name: String) -> Dictionary:
	var cfg := _load()
	var out := {}
	if cfg.has_section(name):
		for k in cfg.get_section_keys(name):
			out[k] = cfg.get_value(name, k)
	return out


static func put(name: String, key: String, value: Variant) -> void:
	var cfg := _load()
	cfg.set_value(name, key, value)
	cfg.save(path)


static func _unlock_key(mode: String) -> String:
	return "unlocked" if mode == "blitz" else "unlocked_" + mode


## How many races are open in a mode (the first one always is).
static func unlocked(mode := "blitz") -> int:
	return int(_load().get_value("progress", _unlock_key(mode), 1))


static func unlock(count: int, mode := "blitz") -> void:
	var cfg := _load()
	if count > int(cfg.get_value("progress", _unlock_key(mode), 1)):
		cfg.set_value("progress", _unlock_key(mode), count)
		cfg.save(path)


static func reset() -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	Ghosts.forget_mine()


## A saved setting, or `default` if it was never set.
static func setting(key: String, default: Variant) -> Variant:
	return _load().get_value("settings", key, default)


static func set_setting(key: String, value: Variant) -> void:
	var cfg := _load()
	cfg.set_value("settings", key, value)
	cfg.save(path)


## How many races against opponents have been won outright.
static func firsts(race_ids: Array) -> int:
	var cfg := _load()
	var n := 0
	for id in race_ids:
		if int(cfg.get_value("place", id, 0)) == 1:
			n += 1
	return n


## How many Blitz races have been won (finished at least once).
static func wins(race_ids: Array) -> int:
	var cfg := _load()
	var n := 0
	for id in race_ids:
		if float(cfg.get_value("best", id, 0.0)) > 0.0:
			n += 1
	return n
