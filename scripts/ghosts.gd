class_name Ghosts
extends RefCounted
## Ghosts on disk: your best run of every race, and the ones friends have sent you.
##
## A ghost is {race, course, slot, time, splits, car, paint, path}. `path` is where the car
## was, RATE times a second, FIELDS numbers each time (see GhostRace). `splits` are the times
## at each checkpoint. A Blitz or Checkpoint race has one ghost (slot "run"). A circuit's is
## a single lap, and has two: "first" from the grid, "lap" with a flying start, so every lap
## is against one that started the same way.
##
## Yours are in user://progress_ghosts/mine, one file a race. Sharing puts them all in one
## file; a friend's file goes in .../friends as it is. Files from other people are only ever
## read as plain values and checked before use.

const RATE := 15
const FIELDS := 9
const MAGIC := "GGGHOST1"
const EXTENSION := "ghosts"
const LONGEST := 3600.0  # seconds
const MOST_BYTES := 96 * 1024 * 1024
const NAME_LENGTH := 18

static var _mine := {}  # race id -> {slot: ghost}
static var _friends := {}  # name -> {race id: {slot: ghost}}
static var _friends_read := false
static var _folder := ""


## Next to the save file, so tests with their own save have their own ghosts.
static func folder() -> String:
	var f := SaveData.path.get_basename() + "_ghosts"
	if f != _folder:
		_folder = f
		_mine.clear()
		_friends.clear()
		_friends_read = false
	return f


## What the course was when a ghost was made: if the checkpoints ever move, old ghosts
## don't fit any more. `race` as it is in the race lists.
static func course(race: Dictionary) -> String:
	var s := ""
	for cp in race["checkpoints"]:
		s += "%d,%d;" % [roundi(float(cp["pos"][0])), roundi(float(cp["pos"][1]))]
	return s.md5_text()


## Your ghosts for a race: {slot: ghost}.
static func mine(race: Dictionary) -> Dictionary:
	var f := folder()
	var id := String(race["id"])
	if not _mine.has(id):
		var all: Dictionary = _read("%s/mine/%s.%s" % [f, id, EXTENSION]).get("races", {})
		_mine[id] = _checked(all.get(id, {}), id)
	return _fitting(_mine[id], race)


## Keeps these as your best for a race.
static func keep(race: Dictionary, slots: Dictionary) -> void:
	var f := folder()
	var id := String(race["id"])
	_mine[id] = slots.duplicate()
	_write("%s/mine/%s.%s" % [f, id, EXTENSION], {"races": {id: slots}})


static func forget_mine() -> void:
	var f := folder() + "/mine"
	_mine.clear()
	for name in _files(f):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f.path_join(name)))


## The quickest there is among a race's ghosts, or 0.
static func best(slots: Dictionary) -> float:
	var t := 0.0
	for s in slots:
		if t <= 0.0 or slots[s]["time"] < t:
			t = slots[s]["time"]
	return t


# --- Friends ------------------------------------------------------------------------------

static func friends() -> Array:
	var f := folder()
	if not _friends_read:
		_friends_read = true
		for name in _files(f + "/friends"):
			var data := _pack(_read(f + "/friends/" + name))
			if not data.is_empty():
				_friends[data["name"]] = data["races"]
	var names := _friends.keys()
	names.sort()
	return names


static func friend(name: String, race: Dictionary) -> Dictionary:
	friends()
	return _fitting((_friends.get(name, {}) as Dictionary).get(String(race["id"]), {}), race)


static func count(name: String) -> int:
	friends()
	return (_friends.get(name, {}) as Dictionary).size()


## Adds a file someone sent you (instead of their last one). Returns {name, count}, or
## {error} to show.
static func add_friend(path: String) -> Dictionary:
	var data := _pack(_read(path))
	if data.is_empty():
		return {"error": "That isn't a ghost file."}
	if (data["races"] as Dictionary).is_empty():
		return {"error": "There are no ghosts in that file."}
	friends()
	var f := folder()
	if not _write("%s/friends/%s.%s" % [f, String(data["name"]).md5_text(), EXTENSION], data):
		return {"error": "The ghosts couldn't be saved."}
	_friends[data["name"]] = data["races"]
	return {"name": data["name"], "count": (data["races"] as Dictionary).size()}


static func forget_friend(name: String) -> void:
	var f := folder()
	_friends.erase(name)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/friends/%s.%s" % [f, name.md5_text(), EXTENSION]))


## Puts all your ghosts in one file to send to someone. Returns how many races are in it
## (-1: the file couldn't be written).
static func share(path: String, races: Array) -> int:
	var all := {}
	for r in races:
		var g := mine(r)
		if not g.is_empty():
			all[r["id"]] = g
	return all.size() if _write(path, {"name": my_name(), "races": all}) else -1


## What friends see on your ghosts: from Records, or else your name on this computer.
static func my_name() -> String:
	var n := tidy_name(String(SaveData.setting("player_name", "")))
	if n == "":
		n = tidy_name(OS.get_environment("USERNAME") if OS.has_environment("USERNAME") else OS.get_environment("USER"))
	return n if n != "" else "Driver"


## Short, on one line, and nothing odd in it.
static func tidy_name(n: String) -> String:
	var out := ""
	for i in mini(n.length(), 200):
		if n.unicode_at(i) >= 32 and n.unicode_at(i) != 127:
			out += n[i]
	return out.strip_edges().left(NAME_LENGTH).strip_edges()


static func _files(dir: String) -> PackedStringArray:
	return DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()


# --- Files --------------------------------------------------------------------------------

static func _write(path: String, data: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var bytes := var_to_bytes(data)
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(bytes.size())
	f.store_buffer(bytes.compress(FileAccess.COMPRESSION_ZSTD))
	f.close()
	return f.get_error() == OK


## What's in a file, or {} if it isn't one of ours. (var_to_bytes can't carry objects or
## code, only values.)
static func _read(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 16 or f.get_length() > MOST_BYTES:
		return {}
	if f.get_buffer(MAGIC.length()).get_string_from_ascii() != MAGIC:
		return {}
	var size := f.get_32()
	if size < 4 or size > MOST_BYTES:
		return {}
	var bytes := f.get_buffer(f.get_length() - f.get_position()).decompress(size, FileAccess.COMPRESSION_ZSTD)
	if bytes.size() != size:
		return {}
	var data: Variant = bytes_to_var(bytes)
	return data if data is Dictionary else {}


## A friend's file, with anything that isn't right left out: {name, races}, or {}.
static func _pack(data: Dictionary) -> Dictionary:
	if not data.get("name") is String or not data.get("races") is Dictionary:
		return {}
	var who := tidy_name(data["name"])
	if who == "":
		return {}
	var races := {}
	for id in data["races"]:
		if id is String and races.size() < 200:
			var slots := _checked(data["races"][id], id)
			if not slots.is_empty():
				races[id] = slots
	return {"name": who, "races": races}


static func _checked(slots: Variant, id: String) -> Dictionary:
	var out := {}
	if slots is Dictionary:
		for s in ["run", "first", "lap"]:
			if slots.has(s) and _sound(slots[s], id):
				out[s] = slots[s]
	return out


static func _sound(g: Variant, id: String) -> bool:
	if not g is Dictionary or not g.get("race") is String or g["race"] != id or not g.get("course") is String \
			or not g.get("time") is float or not g.get("splits") is PackedFloat32Array or not g.get("car") is String \
			or not g.get("paint") is Color or not g.get("path") is PackedFloat32Array:
		return false
	var time: float = g["time"]
	var path: PackedFloat32Array = g["path"]
	var splits: PackedFloat32Array = g["splits"]
	if not is_finite(time) or time <= 0.0 or time > LONGEST or splits.is_empty() or splits.size() > 500:
		return false
	if path.size() % FIELDS != 0 or path.size() < FIELDS * 2 or path.size() > int(LONGEST + 2.0) * RATE * FIELDS:
		return false
	var last := 0.0
	for t in splits:
		if not is_finite(t) or t < last:
			return false
		last = t
	for v in path:
		if not is_finite(v) or absf(v) > 1e5:
			return false
	return true


## Only the ghosts made on the course as it is now.
static func _fitting(slots: Dictionary, race: Dictionary) -> Dictionary:
	var now := course(race)
	var out := {}
	for s in slots:
		if slots[s]["course"] == now and (slots[s]["splits"] as PackedFloat32Array).size() == race["checkpoints"].size():
			out[s] = slots[s]
	return out
