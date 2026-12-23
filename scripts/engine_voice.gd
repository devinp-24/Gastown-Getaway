class_name EngineVoice
extends RefCounted
## The recordings behind each engine (made by tools/make_sounds.py): loops at a few speeds,
## on and off the throttle, listed in sounds/engines.json.

static var _info := {}
static var _cache := {}


static func info(id: String) -> Dictionary:
	if _info.is_empty():
		_info = JSON.parse_string(FileAccess.get_file_as_string("res://sounds/engines.json"))
	return _info.get(id, _info["cascade"])


static func loop(id: String, i: int, on: bool) -> AudioStream:
	var key := "%s_%d_%s" % [id if _info.has(id) else "cascade", i, "on" if on else "off"]
	if not _cache.has(key):
		_cache[key] = load("res://sounds/engines/%s.wav" % key)
	return _cache[key]
