class_name JobDriver
extends Racer
## Plays Taxi and Bus for the tests, with the same driving as the opponents: it goes to the
## nearest person waving, takes them where they want to go, and works a bus route stop by stop.
## tools/make_jobs.py's targets are set from what it manages.

var job: Job
var _races: Versus
var _goal := Vector3.INF
var _goal_i := 0  # the line point beside it
var _again_in := 0.0
## For tests: metres driven.
var metres := 0.0
## Drive as if on a keyboard: every pedal and the wheel all the way or not at all.
var keys := false
var _beat := 0.0
var _hold := false  # stay in the kerb lane: there's a stop coming
var _still := 0.0
var _skip := -1
var _pedal := Vector2.ZERO  # gas, brake: where an eased pedal has got to


func begin(the_job: Job, races: Versus, how_well := 0.7) -> void:
	job = the_job
	versus = self
	_races = races
	skill = how_well
	adopt(job.car)
	if job is BusRun:
		var b := job as BusRun
		slip = lerpf(0.4, 0.62, how_well)
		late = lerpf(0.26, 0.38, how_well)
		top_cap = lerpf(11.0, 17.0, how_well)
		points = b.line.duplicate()
		room_left.resize(points.size())
		room_right.resize(points.size())
		for i in points.size():
			room_left[i] = maxf(float(b.race["line"][i][3]) - 1.9, 0.2)
			room_right[i] = maxf(float(b.race["line"][i][4]) - 1.5, 0.1)
		gates = PackedInt32Array([points.size() - 1])
		at = 0
		_plan_speeds()


## Everyone else on the road (racer.gd asks the race for this; there's no race).
func obstacles(_me: Racer, pos: Vector3, reach: float) -> Array:
	return _races.obstacles(self, pos, reach).filter(func(o: Array) -> bool: return o[0] != car.ball.global_position)


func spot_free(_me: Racer, p: Vector3) -> bool:
	return obstacles(self, p, 9.0).is_empty()


func _head_for(goal: Vector3) -> void:
	_goal = goal
	var way: Array = job.traffic.net.route(position_now(), car.forward(), goal, Vector3.ZERO, 4.0, 40.0, 40000.0, true)
	if way.is_empty():
		points.clear()
		return
	points = way[0]
	room_left.resize(points.size())
	room_right.resize(points.size())
	for i in points.size():
		var room := maxf(float(way[1][i]) * 0.5 - 1.5, 0.3)
		room_left[i] = room
		room_right[i] = room
	gates = PackedInt32Array([points.size() - 1])
	at = 0
	next_index = 0
	habit = 2.0
	var best := INF
	for i in points.size():
		var d := Taxi._flat(points[i], goal)
		if d < best:
			best = d
			_goal_i = i
	_plan_speeds()
	_follow_line(position_now())
	_offset = clampf(_side_of_line(position_now()), -6.0, 6.0)


func drive(delta: float) -> void:
	metres += absf(car.speed) * delta
	var left := INF  # metres before we have to be stopped
	if job is Taxi:
		var t := job as Taxi
		var goal := _goal
		match t.phase:
			Taxi.LOOKING:
				var best := INF
				for f in t.waiting:
					var d := Taxi._flat(t.at(f.from), position_now())
					if t.at(f.from) == _goal:
						d *= 0.5  # don't dither
					if d < best:
						best = d
						goal = t.at(f.from)
			Taxi.CARRYING:
				goal = t.at(t.aboard.to)
			_:
				car.in_throttle = 0.0
				car.in_brake = 0.0 if absf(car.speed) < 0.5 else 1.0
				car.in_steer = 0.0
				return
		_again_in -= delta
		if goal != _goal:
			_head_for(goal)
		if points.is_empty():
			return
		var way := line_dir(_goal_i)
		var short := (goal - position_now()).dot(way)
		left = maxf(short, float(_goal_i - at) * STEP - 6.0)
		if left < 45.0:  # pull over to their side
			habit = clampf((goal - points[_goal_i]).dot(Vector3(-way.z, 0.0, way.x)), -room_left[_goal_i], room_right[_goal_i])
		if Taxi._flat(goal, position_now()) < 7.0:
			left = 0.0
		elif left < -5.0 and _again_in <= 0.0:
			_again_in = 4.0  # missed it: round again
			_head_for(goal)
			left = INF
	else:
		var b := job as BusRun
		_hold = false
		var rel := b.stop_at(b.next) - b.front_door()
		var near := b.metres_to_stop()
		var way := b.stop_dir(b.next)
		left = rel.dot(way) if near < 30.0 else near
		habit = 0.0
		_still = _still + delta if near < 16.0 and absf(car.speed) < 0.7 and not b.calling else 0.0
		if _still > 9.0:
			_skip = b.next  # can't get in there: carry on
		if _skip == b.next:
			left = INF
		elif near < 50.0:  # in to the kerb
			_hold = true
			habit = clampf((b.stop_at(b.next) - points[int(b.stops[b.next]["at"])]).dot(Vector3(-way.z, 0.0, way.x)), 0.0, 3.5)
	super.drive(delta)
	if "--debug-racers" in OS.get_cmdline_user_args() and Engine.get_physics_frames() % 300 == 0:
		var b := job as BusRun
		var off: Vector3 = (b.stop_at(b.next) - b.front_door()) if b else _goal - position_now()
		var dir: Vector3 = b.stop_dir(b.next) if b else car.forward()
		print("    %5.0f s  v %.1f  goal %d  ahead %.1f side %.1f  line %d  offset %.1f habit %.1f  pos %s" % [job.elapsed, car.speed, b.next if b else 0, off.dot(dir), off.dot(Vector3(-dir.z, 0, dir.x)), at, _offset, habit, position_now()])
	if _backing > 0.0:
		return
	var v: float = car.speed
	var cap := sqrt(2.0 * car.stats.brake_strength * (0.3 if job is BusRun else 0.4) * maxf(left, 0.0))
	if left < 0.4:
		cap = 0.0
	elif job is BusRun:
		cap = maxf(cap, 0.7)
	if v > cap - 0.3:
		car.in_throttle = 0.0
		car.in_brake = clampf((v - cap) * 0.3, 0.0, 1.0) if v > cap else 0.0
	if keys:
		_tap(delta)


## Turns what it would do with a gamepad into key presses.
func _tap(delta: float) -> void:
	var ease: float = car.ease_pedals if car.ease_pedals > 0.0 else 60.0
	_beat = fposmod(_beat + delta, 0.4)
	var gas := 1.0 if car.in_throttle > 0.08 + _beat / 0.4 * 0.9 else 0.0  # held for a share of the time
	var stop := 1.0 if car.in_brake > 0.04 + _beat / 0.4 * 0.9 else 0.0
	_pedal.x = minf(gas, _pedal.x + ease * delta)
	_pedal.y = minf(stop, _pedal.y + ease * delta)
	car.in_throttle = _pedal.x
	car.in_brake = _pedal.y
	car.in_steer = signf(car.in_steer) if absf(car.in_steer) > 0.1 + fposmod(_beat, 0.2) / 0.2 * 0.85 else 0.0


func _look_around(pos: Vector3, v: float) -> void:
	super._look_around(pos, v)
	if not _hold:
		return
	# Wait behind whoever's in the way.
	_want_offset = habit
	for o in obstacles(self, pos, 30.0):
		var to: Vector3 = o[0] - pos
		var ahead := to.dot(car.forward())
		if ahead > 0.0 and absf(to.dot(car.right())) < 2.2:
			_follow = minf(_follow, sqrt(2.0 * 3.0 * maxf(ahead - car.half_length() - float(o[4]) - 2.5, 0.0)))


func rescue() -> void:
	_goal = Vector3.INF if job is Taxi else _goal
	super.rescue()
