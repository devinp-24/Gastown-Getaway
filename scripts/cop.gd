class_name Cop
extends Racer
## One police car. It drives like an opponent (racer.gd), but its line is a route through
## the streets to wherever you are, worked out again every second or so (police.gd), and
## once it's close it stops following the road and comes for you: alongside, into your
## back corner, or nose to tail.

enum { IDLE, CHASE, LEAVE }

## Closer than this (metres), with nothing in between, it comes straight for you.
@export var close_range := 30.0
## How much faster than you it wants to be going when it hits you (m/s).
@export var ram := 6.0
## Seconds it drops back after hitting you.
@export var ease_off := 1.7

var police: Node3D  # scripts/police.gd
var state := IDLE
var replan := 0.0
## Nothing solid between us and them (police.gd looks a few times a second).
var sees := false
var state_time := 0.0
## For tests: times it has hit the player, and time spent in the chase.
var hits := 0

var _ease := 0.0
var _siren: AudioStreamPlayer3D


func _ready() -> void:
	_siren = AudioStreamPlayer3D.new()
	_siren.stream = _siren_loop()
	_siren.bus = "Effects"
	_siren.unit_size = 13.0
	_siren.max_distance = 260.0
	_siren.volume_db = -7.0
	_siren.pitch_scale = randf_range(0.96, 1.05)
	add_child(_siren)


## Out on the road at `pos`, already moving.
func begin(pos: Vector3, heading: float, velocity: Vector3) -> void:
	visible = true
	process_mode = Node.PROCESS_MODE_INHERIT
	car.repair()
	car._teleport(car._surface_below(pos + Vector3.UP * 2.0), heading)
	car.ball.linear_velocity = velocity
	car._last_vel = velocity
	car.controls_enabled = true
	points.clear()
	hits = 0
	_ease = 0.0
	_backing = 0.0
	_slow = 0.0
	_lost = 0.0
	_careful = 0.0
	sees = false
	_voice.play(randf())
	set_state(CHASE)


func set_state(s: int) -> void:
	state = s
	state_time = 0.0
	replan = 0.0
	var loud: bool = s == CHASE and not car.wrecked
	if car.siren_on != loud:
		car.toggle_siren()
	if loud and not _siren.playing:
		_siren.play(randf_range(0.0, 3.0))
	elif not loud:
		_siren.stop()


## Off the road, out of sight, until it's needed again.
func put_away() -> void:
	set_state(IDLE)
	_voice.stop()
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED


func silence() -> void:
	_siren.stop()


## Follow this route: [points, road widths] from RoadNet.route().
func take(way: Array) -> void:
	points = way[0]
	var n := points.size()
	room_left.resize(n)
	room_right.resize(n)
	for i in n:
		var room := maxf(float(way[1][i]) * 0.5 - 1.5, 0.3)
		room_left[i] = room
		room_right[i] = room
	gates = PackedInt32Array([n - 1])
	at = 0
	next_index = 0
	_plan_speeds()
	_follow_line(position_now())
	_offset = clampf(_side_of_line(position_now()), -6.0, 6.0)


func drive(delta: float) -> void:
	state_time += delta
	_ease -= delta
	replan -= delta
	if car.wrecked:
		car.in_throttle = 0.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		return
	if replan <= 0.0:
		replan = police.plan(self)
	if state == CHASE and sees and _backing <= 0.0 and _close_in(delta):
		return
	super.drive(delta)


## Right behind (or beside, or in front of) them: aim the car, not at the road.
func _close_in(delta: float) -> bool:
	var them: Node3D = police.player
	var pos := position_now()
	var p: Vector3 = them.ball.global_position
	var to := p - pos
	var dist := Vector2(to.x, to.z).length()
	if dist > close_range or absf(to.y) > 3.0:
		return false
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_handbrake = false
	var v: float = car.speed
	var their_v: Vector3 = them.ball.linear_velocity
	their_v.y = 0.0
	var pace_m := their_v.length()
	var f: Vector3 = them.forward()
	var r: Vector3 = them.right()
	var behind := to.dot(f) > 0.0
	var side := signf(-to.dot(r))
	var aim := p
	var want := 0.0
	if pace_m < 8.0:
		# They've stopped, or are pulling over: draw up close, don't batter them.
		var gap: float = dist - them.half_length() - car.half_length() - 1.5
		want = clampf((pace_m * 0.9 if behind else 0.0) + sqrt(2.0 * 6.0 * maxf(gap, 0.0)), 0.0, 13.0)
	elif _ease > 0.0:
		# Drop back for another go.
		aim = p - f * 10.0 + r * side * 1.2
		want = maxf(pace_m - 2.5, 5.0) if behind else pace_m * 0.75
	else:
		var closing := maxf(v - pace_m * signf(their_v.dot(f)), 6.0)
		var lead := clampf(dist / closing, 0.0, 0.9)
		aim = p + their_v * lead * (0.8 if behind else 0.5)
		if behind:
			aim += r * side * them.stats.body_size.x * 0.45 - f * them.half_length() * 0.5
		want = pace_m + ram if behind else maxf(pace_m, 12.0)
	var err := _steer_at(aim, pos, v)
	if absf(err) > 1.0:
		want = minf(want, 9.0)
	_pedals(want, v)
	if not points.is_empty():
		_follow_line(pos)
		_slow = _slow + delta if absf(v) < 1.5 and want > 3.0 else 0.0
		if _slow > 1.4:
			_slow = 0.0
			_backing = 1.2
	return true


## We hit them (police.gd works out the contact).
func bumped(closing: float) -> void:
	if _ease <= 0.0 and closing > 1.5:
		hits += 1
		_ease = ease_off * randf_range(0.8, 1.4)


## Stuck for good: come back round from somewhere else.
func rescue() -> void:
	rescues += 1
	_lost = 0.0
	_slow = 0.0
	_backing = 0.0
	police.relocate(self)


static var _wail: AudioStreamWAV


## Four seconds of siren, sweeping up and down, that loops without a join.
static func _siren_loop() -> AudioStreamWAV:
	if _wail:
		return _wail
	var rate := 16000
	var n := rate * 4
	var data := PackedByteArray()
	data.resize(n * 2)
	# The sweep has to add up to a whole number of cycles, or the loop would click.
	var total := 0.0
	for i in n:
		total += (620.0 + 760.0 * (0.5 - 0.5 * cos(float(i) / n * TAU))) / rate
	var tune := roundf(total) / total
	var phase := 0.0
	for i in n:
		phase = fmod(phase + tune * (620.0 + 760.0 * (0.5 - 0.5 * cos(float(i) / n * TAU))) / rate, 1.0)
		var w := sin(phase * TAU)
		data.encode_s16(i * 2, int(clampf((w + 0.3 * signf(w)) * 0.5, -1.0, 1.0) * 30000.0))
	_wail = AudioStreamWAV.new()
	_wail.format = AudioStreamWAV.FORMAT_16_BITS
	_wail.mix_rate = rate
	_wail.data = data
	_wail.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_wail.loop_end = n
	return _wail
