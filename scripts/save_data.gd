class_name SaveData
extends RefCounted
## Progress between sessions: best Blitz times, how many races are unlocked, and settings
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


## How many races are open (the first one always is).
static func unlocked() -> int:
	return int(_load().get_value("progress", "unlocked", 1))


static func unlock(count: int) -> void:
	var cfg := _load()
	if count > int(cfg.get_value("progress", "unlocked", 1)):
		cfg.set_value("progress", "unlocked", count)
		cfg.save(path)


static func reset() -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## A saved setting, or `default` if it was never set.
static func setting(key: String, default: Variant) -> Variant:
	return _load().get_value("settings", key, default)


static func set_setting(key: String, value: Variant) -> void:
	var cfg := _load()
	cfg.set_value("settings", key, value)
	cfg.save(path)


## How many races have been won (finished at least once).
static func wins(race_ids: Array) -> int:
	var cfg := _load()
	var n := 0
	for id in race_ids:
		if float(cfg.get_value("best", id, 0.0)) > 0.0:
			n += 1
	return n
