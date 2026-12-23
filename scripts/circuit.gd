class_name Circuit
extends Versus
## Circuit races, as in Midtown Madness: laps of a closed course against other drivers.
## Barriers (barriers.gd) shut off every side street and there's no traffic or anyone on
## foot. Courses are in races/circuit.json (made by tools/make_races.py), one lap each;
## the checkpoints, racing lines and distances are repeated here for every lap.

## Speed (of normal) opponents drive at once they've finished.
const COOL_DOWN := 0.55

var people: Node3D
## From the Races screen (0 = the course's own number of laps).
var lap_choice := 0

var laps := 1
var lap := 1
var lap_time := 0.0
var best_lap := 0.0  # yours, in this race
var _lap_start := 0.0
var _per_lap := 1  # checkpoints in a lap
var _ring := PackedVector3Array()  # the middle of the road, once round
var _gate_at := PackedInt32Array()  # ring index of every checkpoint, counting on through the laps
var _lap_data := {}
var _barriers: Barriers
var _was_open: Array = []  # traffic and pedestrian density before the streets were closed
var _finder: Callable
var _wrong := 0.0


func races_file() -> String:
	return "res://races/circuit.json"


func mode_id() -> String:
	return "circuit"


## The marshals get a wrecked car going again: it only costs you time.
func restore_time() -> float:
	return 4.0


func closed_course() -> bool:
	return true


## One set of gates, used again every lap.
func _build_gates() -> void:
	laps = lap_choice if lap_choice > 0 else int(race["laps"])
	race["laps"] = laps
	race["route_m"] = int(race["lap_m"]) * laps
	_lap_data = JSON.parse_string(FileAccess.get_file_as_string("res://races/lines/%s.json" % race["id"]))
	_ring = _to_points(_lap_data["ring"])
	super._build_gates()
	var one := _gates.duplicate()
	var once: Array = race["checkpoints"]
	_per_lap = once.size()
	var all: Array = []
	_gates.clear()
	_gate_at.clear()
	for l in laps:
		all.append_array(once)
		_gates.append_array(one)
		for cp in once:
			_gate_at.append(l * _ring.size() + int(cp["at"]))
	race["checkpoints"] = all
	lap = 1
	lap_time = 0.0
	best_lap = 0.0
	_lap_start = 0.0
	_wrong = 0.0
	_close_streets()


func _finish_text() -> String:
	return "START / FINISH"


static func _to_points(list: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(list.size())
	for i in list.size():
		out[i] = Vector3(list[i][0], list[i][1], list[i][2])
	return out


func _close_streets() -> void:
	_barriers = Barriers.new()
	_barriers.name = "Barriers"
	add_child(_barriers)
	_barriers.build(race["walls"], race["turns"], _ring)
	if props:
		props.clear_beside(race["walls"])
	_was_open = [traffic.density, people.density, traffic.patrols]
	traffic.patrols = 0
	traffic.density = 0.0
	people.density = 0.0
	traffic.reset_around()
	people.reset_around()
	_finder = car.road_finder
	car.road_finder = _back_on_course


func stop() -> void:
	if _barriers:
		_barriers.queue_free()
		_barriers.get_node("Solid").process_mode = Node.PROCESS_MODE_DISABLED
		_barriers = null
		car.road_finder = _finder
		if props:
			props.put_back()
		traffic.density = _was_open[0]
		people.density = _was_open[1]
		traffic.patrols = _was_open[2]
		super.stop()
		traffic.reset_around()
		people.reset_around()
	else:
		super.stop()


## The lap's racing lines, joined end to end for every lap and one more to slow down in.
func lines() -> Array:
	var out: Array = []
	for one: Array in _lap_data["lines"]:
		var pts: Array = []
		for l in laps + 1:
			pts.append_array(one)
		var once: Array = []
		for k in _per_lap:
			var g := _gates[k].position
			var best := INF
			var at := 0
			for i in one.size():
				var d := Vector2(float(one[i][0]) - g.x, float(one[i][2]) - g.z).length_squared()
				if d < best:
					best = d
					at = i
			once.append(at)
		if once[-1] < one.size() / 2:
			once[-1] += one.size()  # the finish line is at the very end of the lap, or just past it
		var gates: Array = []
		for l in laps:
			for i in once:
				gates.append(i + l * one.size())
		out.append({"points": pts, "gates": gates})
	return out


func _line_up() -> void:
	super._line_up()
	for r in racers:
		r.cool_down = COOL_DOWN


func _new_racer() -> Racer:
	var r := super._new_racer()
	r.tidy = true
	return r


## Ring index nearest `p`, looking only between two (which can run on past a lap).
func _along(p: Vector3, from: int, to: int) -> int:
	var n := _ring.size()
	var best := INF
	var pick := from
	for k in range(from, to + 1):
		var q := _ring[posmod(k, n)]
		var d := Vector2(q.x - p.x, q.z - p.z).length_squared()
		if d < best:
			best = d
			pick = k
	return pick


func _heading_at(k: int) -> Vector3:
	var n := _ring.size()
	var d := _ring[posmod(k + 1, n)] - _ring[posmod(k - 1, n)]
	return Vector3(d.x, 0.0, d.z).normalized()


## Exact here: the course is fixed, so it's just how far round you are.
func metres_left(p: Vector3, done: int) -> float:
	if done >= _gate_at.size():
		return 0.0
	var from := _gate_at[done - 1] - 4 if done > 0 else -14
	var k := _along(p, from, _gate_at[done] + 4)
	var step := float(race["lap_m"]) / _ring.size()
	return maxf((laps * _ring.size() - k) * step - (p - _ring[posmod(k, _ring.size())]).dot(_heading_at(k)), 0.0)


## Reset puts you in the middle of the road where you are, facing the right way.
func _back_on_course(pos: Vector3, _heading: float) -> Dictionary:
	var i := mini(next_index, _gate_at.size() - 1)
	var k := _along(pos, _gate_at[i - 1] - 4 if i > 0 else -14, _gate_at[i] + 4)
	var d := _heading_at(k)
	return {"pos": _ring[posmod(k, _ring.size())], "heading": atan2(-d.x, -d.z), "exact": true}


func _update_race() -> void:
	super._update_race()
	# Going the wrong way?
	var i := mini(next_index, _gate_at.size() - 1)
	var p: Vector3 = car.ball.global_position
	var k := _along(p, _gate_at[i - 1] - 14 if i > 0 else -14, _gate_at[i] + 4)
	var v: Vector3 = car.ball.linear_velocity
	_wrong = _wrong + 0.2 if v.dot(_heading_at(k)) < -3.0 else 0.0
	if _wrong > 0.9:
		hud.toast("WRONG WAY!", 1.0)


func _pass_checkpoint() -> void:
	next_index += 1
	checkpoint_passed.emit(next_index, _gates.size())
	if next_index % _per_lap == 0:
		var t := elapsed - _lap_start
		_lap_start = elapsed
		if best_lap <= 0.0 or t < best_lap:
			best_lap = t
		if next_index >= _gates.size():
			_gates[-1].visible = false
			lap_time = t
			_end(true)
			return
		lap += 1
		hud.toast("%s\n%s" % ["FINAL LAP" if lap == laps else "LAP %d" % lap, Menu.clock(t)], 2.0)
	sfx.checkpoint()
	_update_gates()


func _update_gates() -> void:
	for k in _per_lap:
		_gates[k].visible = false
	# The one after next first, so the next one wins if they share a gate.
	for i: int in [next_index + 1, next_index]:
		if i >= _gates.size():
			continue
		var g := _gates[i]
		var is_next := i == next_index
		g.visible = true
		var mat := (_mat_finish if i == _gates.size() - 1 else _mat_next) if is_next else _mat_later
		for c in g.get_children():
			if c is MeshInstance3D and c.name != "Beam":
				(c as MeshInstance3D).material_override = mat
		g.get_node("Beam").visible = false  # you can't miss them: there's only one way to go


func _push_hud() -> void:
	if not in_race():
		return
	if running:
		lap_time = elapsed - _lap_start
	var i := mini(next_index, _gates.size() - 1)
	hud.update_circuit(elapsed, player_place, racers.size() + 1, lap, laps, lap_time, best_lap, _gates[i].position)
