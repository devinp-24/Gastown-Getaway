class_name GhostRace
extends Node3D
## Records every race you drive, and races you against a ghost: your own best run, or a
## friend's. The race modes (blitz.gd, versus.gd, circuit.gd) tell it when a race is lined
## up, starts and stops; checkpoints come from their signals. Files are in ghosts.gd.
##
## Everything is counted in physics ticks, so a ghost plays back exactly as it was driven
## whatever the frame rate.

## Physics ticks between samples.
const EVERY := 4
## Ghost cars to keep ready between races.
const KEEP := 3

var car: Node3D
var hud: CanvasLayer
## Cars a ghost can be in.
var roster: Array = []
## Who to race: "mine", "off" or a friend's name.
var choice := "mine"
var mode: Blitz

## How the race went against the ghost, for the results:
## {who, gap (seconds, + is slower than the ghost)}, or empty if there wasn't one.
var result := {}

var _race := {}  # as in the race list
var _laps := false  # a circuit: ghosts are laps
var _rival := {}  # slot -> ghost
var _mine := {}  # slot -> your best so far, this race included
var _better := false
var _now := {}  # the ghost you're racing at the moment
var _cars := {}  # car and colour -> GhostCar
var _shown: GhostCar
var _on := false
var _tick := 0
var _from := 0.0  # when this lap (or the race) began, on the race's clock
var _path := PackedFloat32Array()
var _splits := PackedFloat32Array()
var _lap := 1


func watch(m: Blitz) -> void:
	m.ghost = self
	m.checkpoint_passed.connect(_on_checkpoint.bind(m))
	m.finished.connect(_on_finished.bind(m))


## A race is on the line.
func line_up(m: Blitz) -> void:
	clear()
	mode = m
	_race = m.races[int(m.race["index"])]
	_laps = m is Circuit
	_mine = Ghosts.mine(_race).duplicate()
	if choice == "off":
		_rival = {}
	elif choice == "mine":
		_rival = _mine
	else:
		_rival = Ghosts.friend(choice, _race)
	# Build the cars now, not halfway round.
	for s in _rival:
		_car_for(_rival[s])
	_pick("first" if _laps else "run")


func who() -> String:
	return "your best" if choice == "mine" else choice


func go() -> void:
	_on = true
	_begin(0.0)
	_sample()


func clear() -> void:
	_on = false
	_now = {}
	_rival = {}
	_mine = {}
	_better = false
	result = {}
	_lap = 1
	_shown = null
	# Kept for next time (a restart is quick), but not a car park full of them.
	for k in _cars.keys():
		(_cars[k] as GhostCar).show_at(0.0)
		if _cars.size() > KEEP:
			(_cars[k] as Node).queue_free()
			_cars.erase(k)
	if hud:
		hud.set_ghost(null)


## Your speed, place and time against theirs start again from here.
func _begin(at: float) -> void:
	_from = at
	_tick = 0
	_path = PackedFloat32Array()
	_splits = PackedFloat32Array()


## The ghost for this lap (or race), if there is one.
func _pick(slot: String) -> void:
	var g: Dictionary = _rival.get(slot, _rival.get("lap" if slot == "first" else "first", {}) if _laps else {})
	_now = g
	var next: GhostCar = _car_for(g) if not g.is_empty() else null
	if _shown and _shown != next:
		_shown.show_at(0.0)
	_shown = next
	if _shown:
		_shown.pose(g["path"], 0.0, true)
	hud.set_ghost(_shown)


func _car_for(g: Dictionary) -> GhostCar:
	var key := "%s %s" % [g["car"], (g["paint"] as Color).to_html()]
	if not _cars.has(key):
		var stats: CarStats = roster[0]
		for s: CarStats in roster:
			if s.display_name == g["car"]:
				stats = s
		var c := GhostCar.new()
		c.name = "Ghost%d" % _cars.size()
		add_child(c)
		c.setup(stats, g["paint"])
		_cars[key] = c
	return _cars[key]


func _physics_process(_delta: float) -> void:
	if not _on:
		return
	_tick += 1
	if _tick % EVERY == 0:
		_sample()
	if _shown == null:
		return
	var path: PackedFloat32Array = _now["path"]
	var f := float(_tick) / EVERY
	var last := path.size() / Ghosts.FIELDS - 1
	_shown.pose(path, f)
	# Out of the way when it's on top of you, and gone once it's finished.
	var gap: float = _shown.car.model.global_position.distance_to(car.model.global_position) - car.half_length() - _shown.car.half_length()
	_shown.show_at(smoothstep(-1.5, 4.0, gap) * clampf(1.0 - (f - last) / 12.0, 0.0, 1.0))


func _sample() -> void:
	var t: Transform3D = car.model.global_transform
	var e := t.basis.get_euler()
	var lean: Vector3 = car._body_pivot.rotation
	_path.append_array([t.origin.x, t.origin.y, t.origin.z, e.y, e.x, e.z, car._steer * 0.45, lean.z, lean.x])


func _on_checkpoint(_index: int, _total: int, m: Blitz) -> void:
	if not _on or m != mode:
		return
	var t := mode.elapsed - _from
	_splits.append(t)
	var theirs: PackedFloat32Array = _now.get("splits", PackedFloat32Array())
	if _splits.size() <= theirs.size():
		hud.show_gap(t - theirs[_splits.size() - 1], who())
	if _splits.size() == _race["checkpoints"].size():
		_done(t)


## Across the line: a lap, or the whole race.
func _done(t: float) -> void:
	_sample()
	var slot := "run" if not _laps else ("first" if _lap == 1 else "lap")
	var best: Dictionary = _mine.get(slot, {})
	# The ghosts you were up against, before this one takes over.
	var rival := Ghosts.best(_rival)
	if rival > 0.0:
		var gap := t - rival
		if result.is_empty() or gap < float(result["gap"]):
			result = {"who": who(), "gap": gap}
	if best.is_empty() or t < float(best["time"]):
		var mine := {"race": _race["id"], "course": Ghosts.course(_race), "slot": slot, "time": t,
				"splits": _splits.duplicate(), "car": car.stats.display_name, "paint": car.paint_override, "path": _path.duplicate()}
		_mine[slot] = mine
		_better = true
	if _laps and mode.next_index < mode._gates.size():
		if choice == "mine":
			_rival = _mine  # from now on, beat that
		_lap += 1
		_begin(mode.elapsed)
		_sample()
		_pick("lap")
	else:
		_on = false
		if _shown:
			_shown.show_at(0.0)


func _on_finished(_r: Dictionary, success: bool, _seconds: float, m: Blitz) -> void:
	if m != mode:
		return
	_on = false
	if _shown:
		_shown.show_at(0.0)
	if _better and (success or (m is Versus and not m.wrecked_out)):
		Ghosts.keep(_race, _mine)
	_better = false
