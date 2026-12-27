class_name BusRun
extends Job
## Bus mode. A real Vancouver route, stop by stop, in a twelve-metre bus. Pull up with the front
## door in the marked bay, wait while people get on and off, and go again. You're marked at
## every stop on three things: keeping to the timetable, how comfortable the ride was since the
## last one, and how neatly you pulled in. Drive past a stop and it scores nothing. Routes,
## stops and timetables are in races/bus.json (made by tools/make_jobs.py from OpenStreetMap).

const BUS := preload("res://cars/metro_bus.tres")
const STEP := 4.0  # spacing of the line
const BLUE := Color(0.35, 0.72, 1.0)
const FRONT_DOOR := 4.6  # metres ahead of the middle of the bus
const BACK_DOOR := -1.6

## How hard you may brake, pull away and corner (m/s2) before anyone minds.
@export var gentle_brake := 5.6
@export var gentle_corner := 5.2
## Comfort lost a second for each m/s2 beyond that, and got back a second of smooth driving.
@export var harsh := 9.0
@export var forgive := 2.2
## On time: up to this many seconds late. No marks for time at all by the second number.
@export var on_time := 12.0
@export var too_late := 110.0
## What each part of a stop is worth.
@export var worth := {"time": 0.4, "comfort": 0.45, "parking": 0.15}
@export var pedals := 2.4

var stops: Array = []
var line := PackedVector3Array()
var run := PackedFloat32Array()  # metres along at each point
var next := 0  # the stop we're heading for
var comfort := 100.0
var riding := 0  # people on board
var marks: Array = []  # what each stop scored, 0 to 100
var missed := 0
var punctual := 0
## The doors are open.
var calling := false

var _here := 0  # line point we're beside
var _sum := 0.0  # comfort over the leg so far, and the time it's added up over
var _time := 0.0
var _last_v := 0.0
var _last_h := 0.0
var _push := 0.0
var _swing := 0.0
var _ignore := 0.0
var _waiting := {}  # stop -> people there
var _boarding: Array = []
var _getting_off := 0
var _off_in := 0.0
var _open := 0.0
var _bay: Node3D
var _after: Node3D
var _lost := 0.0
var _rng := RandomNumberGenerator.new()


func races_file() -> String:
	return "res://races/bus.json"


func mode_id() -> String:
	return "bus"


func vehicle() -> CarStats:
	return BUS


func _build_gates() -> void:
	_rng.randomize()
	stops = race["stops"]
	line.clear()
	run.clear()
	var far := 0.0
	for q: Array in race["line"]:
		var p := Vector3(q[0], q[1], q[2])
		if not line.is_empty():
			far += line[-1].distance_to(p)
		line.append(p)
		run.append(far)
	next = 0
	comfort = 100.0
	riding = 0
	marks = []
	missed = 0
	punctual = 0
	calling = false
	_here = 0
	_sum = 0.0
	_time = 0.0
	_last_v = 0.0
	_push = 0.0
	_swing = 0.0
	_ignore = 1.0
	_lost = 0.0
	_boarding.clear()
	result = {"score": 0.0, "stops": stops.size(), "on_time": 0, "missed": 0, "comfort": 100.0, "carried": 0}
	car.ease_pedals = pedals
	_bay = _new_bay(BLUE, true)
	_after = _new_bay(Color(BLUE, 0.3), false)
	_place_bays()


func _clear_up() -> void:
	for k in _waiting:
		for p in _waiting[k]:
			people.remove_rider(p)
	_waiting.clear()
	for b: Node3D in [_bay, _after]:
		if b and is_instance_valid(b):
			b.queue_free()
	_bay = null
	_after = null
	car.ease_pedals = 0.0
	if hud and hud.has_method("set_job_route"):
		hud.set_job_route(PackedVector3Array())


func stop_at(i: int) -> Vector3:
	return Vector3(stops[i]["pos"][0], 0.0, stops[i]["pos"][1])


func stop_dir(i: int) -> Vector3:
	return Vector3(stops[i]["dir"][0], 0.0, stops[i]["dir"][1])


func front_door() -> Vector3:
	return car.ball.global_position + car.forward() * FRONT_DOOR


# --- Stops ---------------------------------------------------------------------------------------

## A bay the length of the bus, seen from its front door.
func _new_bay(colour: Color, main: bool) -> Node3D:
	var n := Node3D.new()
	n.add_child(_halo(PackedVector2Array([Vector2(-1.8, -3.2), Vector2(1.8, -3.2), Vector2(1.8, 12.4), Vector2(-1.8, 12.4)]), 1.1, colour))
	if main:
		var b := _beam(colour, 1.6, 60.0)
		b.position.z = -1.0
		n.add_child(b)
		n.add_child(_words("", Color(1, 1, 1), 4.4))
		n.get_child(-1).name = "Words"
	add_child(n)
	return n


func _place_bays() -> void:
	for k in 2:
		var b: Node3D = [_bay, _after][k]
		var i := next + k
		b.visible = i < stops.size()
		if b.visible:
			var d := stop_dir(i)
			b.transform = Transform3D(Basis.looking_at(d, Vector3.UP), stop_at(i))
	if next < stops.size():
		(_bay.get_node("Words") as Label3D).text = stops[next]["label"]
	# People at the next two stops (nobody gets on at the last).
	for i in range(next, mini(next + 2, stops.size() - 1)):
		if _waiting.has(i):
			continue
		var there: Array = []
		var d := stop_dir(i)
		var kerb := Vector3(stops[i]["kerb"][0], 0.0, stops[i]["kerb"][1])
		for n in _rng.randi_range(1, 5):
			var away := Vector3(-d.z, 0.0, d.x) * _rng.randf_range(0.0, 0.8)
			there.append(people.add_waiting(kerb - d * (0.9 * n + _rng.randf_range(-0.2, 0.2)) + away, false))
		_waiting[i] = there


func _physics_process(delta: float) -> void:
	_moaned -= delta
	if not running:
		return
	elapsed += delta
	_follow_line(delta)
	_feel(delta)
	if calling:
		_attend(delta)
	elif next < stops.size():
		_look_for_stop()
	if running:
		_push_hud()


## Which point of the line we're beside. Looks further afield if we've strayed.
func _follow_line(delta: float) -> void:
	var p: Vector3 = car.ball.global_position
	var last := int(stops[mini(next, stops.size() - 1)]["at"]) + 14
	var best := INF
	var pick := _here
	var stray := _lost > 1.5
	for i in range(0 if stray else maxi(_here - 4, 0), mini(last if stray else _here + 14, line.size())):
		var d := Vector2(line[i].x - p.x, line[i].z - p.z).length_squared()
		if d < best:
			best = d
			pick = i
	_here = pick
	_lost = _lost + delta if best > 26.0 * 26.0 else 0.0


## Metres still to go to the next stop, along the route.
func metres_to_stop() -> float:
	if next >= stops.size():
		return 0.0
	var straight := Taxi._flat(front_door(), stop_at(next))
	var along := run[int(stops[next]["at"])] - run[_here] - FRONT_DOOR
	# (Near isn't always nearly there: the road may go round a loop first.)
	return straight if straight < 40.0 and along < 70.0 else maxf(along, straight * 0.5)


## Seconds behind the timetable: over where we'd be now if we kept to it.
func late() -> float:
	if next >= stops.size():
		return 0.0
	var due := float(stops[next]["due"])
	var from := float(stops[next - 1]["due"]) if next > 0 else 0.0
	var a := run[int(stops[next - 1]["at"])] if next > 0 else 0.0
	var b := run[int(stops[next]["at"])]
	return elapsed - lerpf(from, due, clampf(1.0 - metres_to_stop() / maxf(b - a, 1.0), 0.0, 1.0))


func _look_for_stop() -> void:
	var rel := stop_at(next) - front_door()
	var d := stop_dir(next)
	var ahead := rel.dot(d)
	var side := rel.dot(Vector3(-d.z, 0.0, d.x))
	if absf(car.speed) < 0.6 and car.grounded and absf(ahead) < 5.0 and absf(side) < 1.9 and car.forward().dot(d) > 0.86:
		_open_doors(ahead, side)
	elif absf(car.speed) < 0.6 and absf(ahead) < 14.0 and absf(side) < 9.0 and running:
		_moan(["PULL UP TO THE FRONT OF THE BAY" if absf(ahead) >= 5.0 else "PULL IN CLOSER TO THE KERB"], 1.5)
	elif ahead < -34.0 and _here > int(stops[next]["at"]) + 4 or _here > int(stops[next]["at"]) + 22:
		_missed()


func _open_doors(ahead: float, side: float) -> void:
	calling = true
	_open = 0.0
	car.controls_enabled = false
	var behind := maxf(elapsed - float(stops[next]["due"]), 0.0)
	var time := 100.0 * clampf(1.0 - (behind - on_time) / (too_late - on_time), 0.0, 1.0)
	var smooth := _sum / _time if _time > 0.5 else comfort
	var parked := 100.0 * clampf(1.0 - maxf(absf(ahead) - 1.2, 0.0) / 6.0 - maxf(absf(side) - 0.5, 0.0) / 2.5, 0.0, 1.0)
	var got: float = time * worth["time"] + smooth * worth["comfort"] + parked * worth["parking"]
	marks.append(got)
	if behind <= on_time:
		punctual += 1
	_tot_up(smooth)
	_sum = 0.0
	_time = 0.0
	sfx.doors(true)
	var say := "PERFECT STOP" if got >= 95.0 else ("GOOD STOP" if got >= 80.0 else ("OK" if got >= 60.0 else "ROUGH RIDE" if smooth < time else "RUNNING LATE"))
	hud.toast("%s   %d%%" % [say, roundi(got)], 1.8)
	# On and off.
	var last := next == stops.size() - 1
	_getting_off = riding if last else mini(_rng.randi_range(0, 3), riding)
	_off_in = 0.3
	_boarding = _waiting.get(next, [])
	_waiting.erase(next)


func _tot_up(smooth := -1.0) -> void:
	var sum := 0.0
	for m: float in marks:
		sum += m
	result["score"] = sum / maxi(marks.size(), 1)
	result["on_time"] = punctual
	result["missed"] = missed
	if smooth >= 0.0:
		var n := marks.size() - missed
		result["comfort"] = (float(result["comfort"]) * (n - 1) + smooth) / maxi(n, 1)


## Doors open: a few off, then the queue gets on, one after another.
func _attend(delta: float) -> void:
	_open += delta
	_off_in -= delta
	var side := Vector3(stops[next]["kerb"][0], 0.0, stops[next]["kerb"][1])
	if _off_in <= 0.0 and _getting_off > 0:
		_off_in = 0.45
		_getting_off -= 1
		riding -= 1
		var d := stop_dir(next)
		people.add_leaving(door(BACK_DOOR if riding % 2 else FRONT_DOOR, 1.0), side - d * _rng.randf_range(2.0, 9.0))
	for n in _boarding.size():
		var p: Pedestrians.Person = _boarding[n]
		if p.state == Pedestrians.WAITING and _open > 0.5 + n * 0.55:
			people.board(p, func() -> Vector3: return door(FRONT_DOOR, 1.0))
	for p: Pedestrians.Person in _boarding.duplicate():
		if p.gone:
			_boarding.erase(p)
			riding += 1
			result["carried"] = int(result["carried"]) + 1
	var last := next == stops.size() - 1
	if _open < 1.6 or (_open < 8.0 and (_getting_off > 0 or not _boarding.is_empty())):
		return
	for p: Pedestrians.Person in _boarding:
		people.remove_rider(p)
	_boarding.clear()
	calling = false
	next += 1
	if last:
		_end_of_the_line()
		return
	sfx.doors(false)
	comfort = lerpf(comfort, 100.0, 0.5)
	car.controls_enabled = true
	_ignore = 0.3
	_place_bays()


func _missed() -> void:
	marks.append(0.0)
	missed += 1
	_tot_up()
	sfx.fail()
	hud.toast("YOU MISSED A STOP!", 2.0)
	for p in _waiting.get(next, []):
		people.remove_rider(p)
	_waiting.erase(next)
	_sum = 0.0
	_time = 0.0
	next += 1
	if next >= stops.size():
		_end_of_the_line()
	else:
		_place_bays()


func _end_of_the_line() -> void:
	next = stops.size() - 1  # for the display
	_bay.visible = false
	_finish_up("END OF THE LINE")


# --- The ride ----------------------------------------------------------------------------------------

## What it's like to be standing up on the bus.
func _feel(delta: float) -> void:
	var v: float = car.speed
	var turn := angle_difference(_last_h, car.heading) / delta
	var a := (v - _last_v) / delta
	_last_v = v
	_last_h = car.heading
	_time += delta
	_sum += comfort * delta
	if _ignore > 0.0:
		_ignore -= delta
		return
	if absf(a) > 25.0:
		return  # that was a crash: _jolt()
	_push = lerpf(_push, a, minf(delta * 7.0, 1.0))
	_swing = lerpf(_swing, v * turn, minf(delta * 5.0, 1.0))
	var brake := maxf(-_push * signf(v) - gentle_brake, 0.0) if absf(v) > 0.5 else 0.0
	var corner := maxf(absf(_swing) - gentle_corner, 0.0)
	var bad := brake + corner
	if bad > 0.0:
		comfort = maxf(comfort - bad * harsh * delta, 0.0)
		if bad > 1.0:
			_moan(["EASY ON THE BRAKES!", "WHOA! GENTLY!", "PEOPLE ARE STANDING BACK HERE!"] if brake > corner else ["SLOW DOWN FOR THE CORNERS!", "HOLD ON, EVERYONE!"], 1.2)
	else:
		comfort = minf(comfort + forgive * delta, 100.0)


func _jolt(hit: float) -> void:
	comfort = maxf(comfort - clampf(hit * 2.6, 8.0, 45.0), 0.0)
	_ignore = 0.4
	_moan(["WHAT WAS THAT?!", "OW! MY GROCERIES!", "IS EVERYONE ALL RIGHT?"])


func map_marks() -> Array:
	var out: Array = []
	for i in range(next, stops.size()):
		out.append([stops[i]["label"], stop_at(i), Color(1, 1, 1) if i == next else BLUE])
	return out


func _push_hud() -> void:
	if not in_race():
		return
	var i := mini(next, stops.size() - 1)
	var l := late()
	var goal := stop_at(i)
	var to := metres_to_stop()
	if to > 60.0:
		goal = line[mini(_here + 12, line.size() - 1)]  # which way the route goes, not where the stop is
	var clock := "ON TIME"
	if l > on_time:
		clock = "%d:%02d LATE" % [int(l) / 60, int(l) % 60]
	elif l < -5.0:
		clock = "%d:%02d EARLY" % [int(-l) / 60, int(-l) % 60]
	var note := "%d / %d   ·   %s" % [i + 1, stops.size(), stops[i]["label"]]
	if calling:
		note = "Doors open"
	elif _lost > 1.5:
		note = "Off the route: follow the arrow"
	hud.set_job_route(line)
	hud.update_job({"timer": clock, "hurry": l > on_time, "line": note, "target": goal, "metres": to, "big": "%d%%" % roundi(score()) if not marks.is_empty() else "—",
			"small": "%d on board   ·   gold %s" % [riding, Medals.say(race["id"], Medals.times(race["id"])[2])],
			"bar": comfort / 100.0, "bar_name": "COMFORT", "marks": [[stop_at(i), BLUE]], "colour": BLUE})
