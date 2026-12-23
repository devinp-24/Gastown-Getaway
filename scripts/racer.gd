class_name Racer
extends Node3D
## One AI opponent. It drives a real car (scenes/car.tscn, the same physics as yours) by
## working the throttle, brake and steering: following a racing line worked out ahead of
## time (races/lines/, from tools/race_lines.py), braking for corners, moving over for
## traffic and other racers, and backing out when it gets stuck.

const CAR_SCENE := preload("res://scenes/car.tscn")
const STEP := 4.0  # spacing of line points (tools/race_lines.py)

## How far ahead (seconds) it looks for something to avoid.
@export var look_ahead := 3.0
## Seconds without moving before it tries to back out, and before it's put back on the road.
@export var stuck_time := 2.0
## Metres it leaves behind the car in front before it brakes.
@export var manners := 4.0
@export var give_up_time := 7.0

var car: Node3D
var racer_name := ""
var colour := Color.WHITE
var versus: Node3D  # scripts/versus.gd: the race, for everyone's positions
## 0..1: how hard it corners and brakes, and how fast it dares go.
var skill := 0.8
var top_cap := 40.0  # m/s
## How far it lets the car slide in a corner (m/s of sideways slip): more is faster. 0:
## worked out from `skill`.
var slip := 0.0
## How much of the car's braking it uses, 0..1 (0: from `skill`).
var late := 0.0
## Never lifts on a straight, however far ahead it is.
var flat_out := false
## Set by the race a few times a second to keep things close (about 0.8 to 1.12).
var pace := 1.0
## Where in the lane it likes to be, so they don't all drive the very same line.
var habit := 0.0

var points := PackedVector3Array()
var room_left := PackedFloat32Array()
var room_right := PackedFloat32Array()
var gates := PackedInt32Array()
var speeds := PackedFloat32Array()  # target speed at each point
var at := 0  # line point we're next to
var next_index := 0
var finished := false
## If set: after the finish it carries on at this much of its pace (to the end of its line)
## instead of parking just past it. Circuits use this, to keep the road clear.
var cool_down := 0.0
## Between barriers there's no sidewalk to run onto: keep closer to the line and leave a
## little in hand in the corners (circuits).
var tidy := false
var finish_time := 0.0
var place := 0
## For tests: how often it was put back on the road, and got itself unstuck.
var rescues := 0
var backups := 0

var _cap := 40.0
var _offset := 0.0
var _want_offset := 0.0
var _follow := INF  # speed limit from something we can't get round
var _think := 0.0
var _slow := 0.0
var _backing := 0.0
var _careful := 0.0
var _again := 0  # times stuck around the same spot
var _stuck_at := Vector3.INF
var _lost := 0.0
var _boxed := 0.0  # time spent held up
var _bold := 0.0  # while > 0: held up long enough, squeeze past on the sidewalk
var _voice: AudioStreamPlayer3D


## Drives a car that already exists (tests: an AI in your seat).
func adopt(existing: Node3D) -> void:
	car = existing
	car.driver = self


func setup(stats: CarStats, paint: Color) -> void:
	car = CAR_SCENE.instantiate()
	car.driver = self
	car.paint_override = paint
	add_child(car)
	car.set_stats(stats)
	car.merge_body()
	_voice = AudioStreamPlayer3D.new()
	_voice.stream = _engine_loop()
	_voice.bus = "Engine"
	_voice.unit_size = 7.0
	_voice.max_distance = 110.0
	_voice.volume_db = -4.0
	add_child(_voice)
	_voice.play(randf())


## Takes a racing line: {points: [[x, y, z, left, right]], gates: [index]}.
func set_line(line: Dictionary) -> void:
	var list: Array = line["points"]
	points.resize(list.size())
	room_left.resize(list.size())
	room_right.resize(list.size())
	for i in list.size():
		var p: Array = list[i]
		points[i] = Vector3(p[0], p[1], p[2])
		room_left[i] = p[3]
		room_right[i] = p[4]
	gates = PackedInt32Array(line["gates"])
	_plan_speeds()


## The fastest speed for each point: what the bend allows, and no faster than we can
## brake from before the next one.
func _plan_speeds() -> void:
	var s: CarStats = car.stats
	var n := points.size()
	speeds.resize(n)
	# Sideways slip we're happy with (m/s) times grip is the cornering force.
	var corner := s.grip * Weather.grip * (slip if slip > 0.0 else lerpf(1.6, 3.0, skill)) * (0.86 if tidy else 1.0)
	var turn := s.steer_rate * 0.72
	var cap := minf(car.top_speed() * 0.97, top_cap)
	_cap = cap
	for i in n:
		var a := points[maxi(i - 2, 0)]
		var b := points[i]
		var c := points[mini(i + 2, n - 1)]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var bc := Vector2(c.x - b.x, c.z - b.z)
		var ac := Vector2(c.x - a.x, c.z - a.z)
		var k := 2.0 * absf(ab.cross(ac)) / maxf(ab.length() * bc.length() * ac.length(), 0.001)
		speeds[i] = minf(cap, minf(sqrt(corner / maxf(k, 0.0001)), turn / maxf(k, 0.0001)))
	var brake := s.brake_strength * Weather.brake * (late if late > 0.0 else lerpf(0.4, 0.62, skill))
	for i in range(n - 2, -1, -1):
		speeds[i] = minf(speeds[i], sqrt(speeds[i + 1] * speeds[i + 1] + 2.0 * brake * STEP))


func start_at(pos: Vector3, heading: float) -> void:
	car._teleport(car._surface_below(pos + Vector3.UP * 3.0), heading)
	car.controls_enabled = false
	at = 0
	next_index = 0
	finished = false
	_offset = _side_of_line(pos)
	_want_offset = _offset


func position_now() -> Vector3:
	return car.ball.global_position


## Direction of the line at a point (level, unit).
func line_dir(i: int) -> Vector3:
	var d := points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
	d.y = 0.0
	return d.normalized() if d.length_squared() > 0.001 else Vector3.FORWARD


## Metres right of the line (negative: left) of a spot next to point `at`.
func _side_of_line(p: Vector3) -> float:
	var d := line_dir(at)
	return (p - points[at]).dot(Vector3(-d.z, 0.0, d.x))


## Called by the car every physics tick for its controls.
func drive(delta: float) -> void:
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_steer = 0.0
	car.in_handbrake = false
	if points.is_empty() or car.wrecked:
		return
	var pos: Vector3 = car.ball.global_position
	_follow_line(pos)
	var v: float = car.speed
	var last := points.size() - 1
	var stop_at := last - 8 - place * 4 if cool_down > 0.0 else mini(gates[-1] + 5 + place * 5, last - 6)
	if finished and at >= stop_at:
		car.in_brake = 1.0 if v > 0.6 else 0.0  # park up, spread out
		car.in_handbrake = v < 3.0
		return
	_think -= delta
	if _think <= 0.0:
		_think = 0.1
		_look_around(pos, v)
	if v < 3.0 and _follow < 6.0 and car.controls_enabled:
		_boxed += delta
		if _boxed > 0.9:
			_bold = 3.0
			_boxed = 0.0
			_think = 0.0
	elif v > 6.0:
		_boxed = 0.0
	_bold -= delta
	_offset = move_toward(_offset, _want_offset, delta * clampf(absf(v) * 0.45, 1.5, 7.0))

	# Steer at a point ahead on the line (further ahead the faster we go).
	var ahead := clampf(5.0 + absf(v) * 0.42, 7.0, 32.0)
	if tidy:
		ahead = clampf(4.0 + absf(v) * 0.36, 5.5, 26.0)
	var f := minf(at + ahead / STEP, last - 0.01)
	var i := int(f)
	var d := line_dir(i)
	var extra := _squeeze(i)
	var side := clampf(_offset, -room_left[i] - extra, room_right[i] + extra)
	var target := points[i].lerp(points[i + 1], f - i) + Vector3(-d.z, 0.0, d.x) * side
	var to := target - pos
	if _backing > 0.0:
		var err_back := angle_difference(car.heading, atan2(-to.x, -to.z))
		_backing -= delta
		car.in_brake = 1.0
		car.in_steer = -signf(err_back) if absf(err_back) > 0.1 else 0.0
		if _backing <= 0.0:
			_slow = 0.0
			_careful = 1.6
		return
	var err := _steer_at(target, pos, v)

	# Speed: what the line allows here and just ahead, or whatever is in the way.
	var line := minf(speeds[at], speeds[mini(at + 1, last)])
	var want := line * pace
	if flat_out and pace < 1.0:
		# Eases off in the corners only: on the straights it's the car's real speed.
		want = lerpf(want, line, smoothstep(0.6, 0.85, line / maxf(_cap, 1.0)))
	_careful -= delta
	if _careful > 0.0:
		want = minf(want, 7.0)  # just backed out of something: don't charge back into it
	if finished and cool_down > 0.0:
		want *= cool_down
	want = minf(want, _follow if _bold <= 0.0 else maxf(_follow, 5.0))
	if absf(err) > 0.5:
		want = minf(want, lerpf(12.0, 5.0, clampf((absf(err) - 0.5) / 1.0, 0.0, 1.0)))
	_pedals(want, v)
	_watch_progress(delta, pos, v, want)


## Turns the wheel towards a spot. Returns how far off it we're pointing (radians).
func _steer_at(target: Vector3, pos: Vector3, v: float) -> float:
	var to := target - pos
	var err := angle_difference(car.heading, atan2(-to.x, -to.z))
	var s: CarStats = car.stats
	var most := minf(s.steer_rate * lerpf(1.0, 0.55, clampf(absf(v) / car.top_speed(), 0.0, 1.0)),
			absf(v) / (s.wheelbase * 2.2))
	var need := 2.0 * maxf(absf(v), 3.0) * sin(clampf(err, -PI * 0.5, PI * 0.5)) / maxf(Vector2(to.x, to.z).length(), 3.0)
	car.in_steer = clampf(need / maxf(most, 0.05), -1.0, 1.0)
	return err


## Works the throttle and brake towards a speed.
func _pedals(want: float, v: float) -> void:
	if want > v:
		car.in_throttle = clampf((want - v) * 0.6 + 0.15, 0.0, 1.0)
	elif v > want + 0.8:
		car.in_brake = clampf((v - want) * 0.25, 0.0, 1.0)


## How far onto the sidewalk it will go to get round a jam (nowhere, on a bridge).
func _squeeze(i: int) -> float:
	return 3.2 if _bold > 0.0 and points[i].y < 0.5 and room_left[i] + room_right[i] > 1.0 else 0.0


## Moves `at` along to the nearest line point, and counts the gates passed.
func _follow_line(pos: Vector3) -> void:
	var best := INF
	var pick := at
	for i in range(maxi(at - 3, 0), mini(at + 14, points.size())):
		var p := points[i]
		var d := Vector2(p.x - pos.x, p.z - pos.z).length_squared() + absf(p.y - pos.y) * 4.0
		if d < best:
			best = d
			pick = i
	at = pick
	while next_index < gates.size() and at >= gates[next_index]:
		next_index += 1


## Picks the best place across the road for the next few seconds: near the line, but not
## where a traffic car, a wreck or another racer will be. If everything is blocked, slows
## to match what's in front.
func _look_around(pos: Vector3, v: float) -> void:
	_follow = INF
	var s: CarStats = car.stats
	var half_w: float = s.body_size.x * 0.5
	var half_l: float = car.half_length()
	var mine := _side_of_line(pos)
	var things: Array = []  # [metres ahead, metres right of the line, speed along it, half width, half length]
	var reach := 14.0 + maxf(v, 0.0) * look_ahead + 10.0
	for o in versus.obstacles(self, pos, reach):
		var q: Vector3 = o[0]
		# Which line point is it beside?
		var best := INF
		var k := at
		for i in range(maxi(at - 2, 0), mini(at + int(reach / STEP) + 2, points.size())):
			var dd := Vector2(points[i].x - q.x, points[i].z - q.z).length_squared()
			if dd < best:
				best = dd
				k = i
		if best > 14.0 * 14.0 or absf(points[k].y - q.y) > 3.0:
			continue
		var d := line_dir(k)
		var r := Vector3(-d.z, 0.0, d.x)
		var rel := q - points[k]
		var ahead := (k - at) * STEP + rel.dot(d) - (pos - points[at]).dot(line_dir(at))
		# A car across our path is as wide as it is long.
		var along := absf((o[2] as Vector3).dot(d))
		var hw := lerpf(o[4], o[3], along)
		var hl := lerpf(o[3], o[4], along)
		var side_speed := (o[1] as Vector3).dot(r)
		things.append([ahead, rel.dot(r), (o[1] as Vector3).dot(d), hw, hl, side_speed])
	var i := mini(at + int(clampf(v * 0.6, 6.0, 24.0) / STEP), points.size() - 1)
	var extra := _squeeze(at)
	var low := -minf(room_left[at], room_left[i]) - extra
	var high := minf(room_right[at], room_right[i]) + extra
	var best_cost := INF
	var best_side := clampf(habit, low, high)
	var best_block := INF
	for step in 13:
		var c := lerpf(low, high, step / 12.0)
		var cost := absf(c - habit) * 0.5 + absf(c - mine) * 0.35 + absf(c - _want_offset) * 0.3
		var block := INF
		for t in things:
			var ahead: float = t[0]
			var gap_l: float = half_l + float(t[4])
			if ahead < -gap_l:
				continue
			var closing: float = v - float(t[2])
			var clear_w: float = half_w + float(t[3]) + 0.7
			if ahead < gap_l + 1.0:
				# Alongside: don't turn into it.
				var o_side: float = t[1]
				if (mine < o_side and c > o_side - clear_w) or (mine >= o_side and c < o_side + clear_w):
					cost += 25.0
				continue
			if closing < 0.5 and ahead > gap_l + 5.0:
				continue
			var when := (ahead - gap_l) / maxf(closing, 0.5)
			if when > look_ahead:
				continue
			var there: float = float(t[1]) + float(t[5]) * minf(when, 1.2)
			var overlap := clear_w - absf(c - there)
			if overlap > 0.0:
				cost += (8.0 + 14.0 * (look_ahead - when)) * clampf(overlap / clear_w + 0.3, 0.0, 1.0)
				var stop := maxf(float(t[2]), 0.0)
				var room := maxf(ahead - gap_l - manners, 0.0)
				block = minf(block, sqrt(stop * stop + 2.0 * s.brake_strength * Weather.brake * 0.55 * room))
		if cost < best_cost:
			best_cost = cost
			best_side = c
			best_block = block
	_want_offset = best_side
	if best_block < v + 3.0:
		_follow = best_block


## Backs out if we're wedged, and if that fails gets put back on the road.
func _watch_progress(delta: float, pos: Vector3, v: float, want: float) -> void:
	if not car.controls_enabled:
		_slow = 0.0
		return
	var off := Vector2(points[at].x - pos.x, points[at].z - pos.z).length()
	_lost = _lost + delta if (off > 18.0 or (absf(v) < 1.5)) else maxf(_lost - delta * 2.0, 0.0)
	_slow = _slow + delta if absf(v) < 1.5 and want > 2.0 else 0.0
	if _lost > give_up_time:
		rescue()
	elif _slow > stuck_time:
		# Stuck here just now as well? Back out further.
		_again = _again + 1 if pos.distance_to(_stuck_at) < 12.0 else 0
		_stuck_at = pos
		_backing = 1.1 + minf(_again, 3) * 0.6
		_slow = 0.0
		backups += 1
		if OS.is_debug_build() and "--debug-racers" in OS.get_cmdline_user_args():
			print("    STUCK %s at %s heading %.0f line %d offset %.1f/%.1f want %.1f, speed limit %.1f follow %.1f; near %s" % [racer_name, pos,
					rad_to_deg(car.heading), at, _side_of_line(pos), _offset, want, speeds[at], _follow, versus.obstacles(self, pos, 9.0)])


## Put back on the line where we are (or the first free spot after it).
func rescue() -> void:
	rescues += 1
	if OS.is_debug_build() and "--debug-racers" in OS.get_cmdline_user_args():
		print("    RESCUE %s at %s speed %.1f, line %d %s, next %d, lost %.1f" % [racer_name, position_now(), car.speed, at, points[at], next_index, _lost])
	_lost = 0.0
	_slow = 0.0
	_backing = 0.0
	var i := at
	for k in 12:
		if versus.spot_free(self, points[i]):
			break
		i = mini(i + 2, points.size() - 2)
	at = i
	var d := line_dir(i)
	car._teleport(car._surface_below(points[i] + Vector3.UP * 2.5), atan2(-d.x, -d.z))
	_offset = 0.0
	_want_offset = 0.0


func _process(_delta: float) -> void:
	if _voice == null or car == null or car.stats == null:
		return
	_voice.global_position = car.model.global_position
	_voice.pitch_scale = clampf((0.45 + 1.5 * car.engine_rpm()) * car.stats.engine_pitch, 0.2, 3.0)


static var _loop: AudioStreamWAV


## A seamless second of engine note, shared by every racer and pitched by its revs.
static func _engine_loop() -> AudioStreamWAV:
	if _loop:
		return _loop
	var rate := 22050
	var data := PackedByteArray()
	data.resize(rate * 2)
	for i in rate:
		var p := TAU * 62.0 * i / rate
		var v := sin(p) + 0.6 * sin(2.0 * p + 0.4) + 0.35 * sin(3.0 * p) + 0.22 * sin(5.0 * p) + 0.3 * sin(0.5 * p)
		data.encode_s16(i * 2, int(clampf(v * 0.28, -1.0, 1.0) * 30000.0))
	_loop = AudioStreamWAV.new()
	_loop.format = AudioStreamWAV.FORMAT_16_BITS
	_loop.mix_rate = rate
	_loop.data = data
	_loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_loop.loop_end = rate
	return _loop
