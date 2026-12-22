class_name Versus
extends Blitz
## Checkpoint races, as in Midtown Madness: everyone starts together and has to go
## through every checkpoint, in order; first to the finish wins. No time limit, any route
## you like, through live traffic. Races are in races/checkpoint.json and the opponents'
## racing lines in races/lines/ (both made by tools/make_races.py). Opponents: racer.gd.

const NAMES := ["Priya", "Marcus", "Lena", "Diego", "Aiko", "Tomasz", "Zara", "Owen",
	"Noor", "Felix", "Imani", "Kai", "Sofia", "Ravi", "Chloe", "Mateo"]
## Skill settings on the Races screen: cornering skill, top speed (m/s), how much they
## speed up when behind and ease off when ahead.
const SKILLS := [
	{"name": "Amateur", "skill": 0.35, "top": 25.0, "behind": 0.08, "ahead": 0.42},
	{"name": "Professional", "skill": 0.85, "top": 38.0, "behind": 0.12, "ahead": 0.16},
	{"name": "Legendary", "skill": 0.94, "top": 42.0, "behind": 0.14, "ahead": 0.1},
]
const PAINTS := [Color(0.74, 0.05, 0.07), Color(0.98, 0.76, 0.1), Color(0.08, 0.26, 0.62),
	Color(0.09, 0.45, 0.2), Color(0.96, 0.42, 0.08), Color(0.92, 0.92, 0.9), Color(0.45, 0.16, 0.6),
	Color(0.05, 0.05, 0.06)]

## Set from the Races screen.
var opponents := 5
var level := 0
var traffic: Traffic
## Cars the opponents can turn up in (the police car stays with the police).
var roster: Array[CarStats] = []

var racers: Array[Racer] = []
var player_place := 0
var player_finished := false
var _legs := PackedFloat32Array()  # road metres of each leg
var _stretch := PackedFloat32Array()  # road metres per straight-line metre, by leg
var _tick := 0.0
var _rng := RandomNumberGenerator.new()


func races_file() -> String:
	return "res://races/checkpoint.json"


func mode_id() -> String:
	return "checkpoint"


## Everyone on the grid; you're at the back, as it should be.
func _line_up() -> void:
	_rng.randomize()
	var grid: Array = race["grid"]
	var count := clampi(opponents, 1, grid.size() - 1)
	_measure_legs()
	player_place = count + 1
	player_finished = false
	var mine: Array = grid[count]
	car._teleport(car._surface_below(_grid_spot(mine) + Vector3.UP * 3.0), mine[2])
	var routes := lines()
	var pool := _pool(car.stats)
	var names := NAMES.duplicate()
	var paints := PAINTS.duplicate()
	_shuffle(names)
	_shuffle(paints)
	var how: Dictionary = SKILLS[level]
	for i in count:
		var r := _new_racer()
		r.name = "Racer%d" % (i + 1)
		r.versus = self
		add_child(r)
		r.racer_name = names[i]
		r.colour = paints[i % paints.size()]
		r.setup(pool[i % pool.size()], r.colour)
		# The front of the grid is a touch quicker, so the field spreads out a little.
		r.skill = clampf(float(how["skill"]) + lerpf(0.06, -0.06, float(i) / maxf(count - 1, 1)), 0.0, 1.0)
		r.top_cap = float(how["top"]) * lerpf(1.04, 0.97, float(i) / maxf(count - 1, 1))
		r.habit = _rng.randf_range(-0.8, 1.0)
		r.set_line(routes[i % routes.size()])
		r.start_at(_grid_spot(grid[i]), grid[i][2])
		r.car.on_traffic_hit = traffic.on_car_hit
		racers.append(r)
	traffic.racers = racers.map(func(r): return r.car)
	for g in grid:
		traffic.clear_near(_grid_spot(g), 30.0)
	hud.set_rivals(racers)


## A grid place is [x, z, heading], plus its height if it's not on the ground.
static func _grid_spot(g: Array) -> Vector3:
	return Vector3(g[0], g[3] if g.size() > 3 else 0.0, g[1])


## The opponents' racing lines for this race: [{points: [[x, y, z, left, right]], gates}].
func lines() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://races/lines/%s.json" % race["id"]))


func _new_racer() -> Racer:
	return Racer.new()


## Cars that make a fair race with yours: the ones nearest in pace. Drive the bus and
## you race buses.
func _pool(mine: CarStats) -> Array[CarStats]:
	var out: Array[CarStats] = []
	for s in roster:
		var ratio := s.top_speed_mph / mine.top_speed_mph
		if not s.emergency_lights and ratio > 0.72 and ratio < 1.4:
			out.append(s)
	if out.is_empty():
		out.append(mine)
	_shuffle(out)
	return out


func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := _rng.randi() % (i + 1)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t


func _measure_legs() -> void:
	_legs.clear()
	_stretch.clear()
	var g: Array = race["grid"][0]
	var prev := Vector2(g[0], g[1])
	for cp in race["checkpoints"]:
		var here := Vector2(cp["pos"][0], cp["pos"][1])
		_legs.append(float(cp["leg_m"]))
		_stretch.append(clampf(float(cp["leg_m"]) / maxf(prev.distance_to(here), 1.0), 1.0, 2.5))
		prev = here


func _go() -> void:
	for r in racers:
		r.car.controls_enabled = true


func stop() -> void:
	for r in racers:
		r.queue_free()
	racers.clear()
	if traffic:
		traffic.racers = []
	if hud:
		hud.set_rivals([])
	super.stop()


## Roughly how far there is to drive to the finish from `p`, with `done` gates passed.
func metres_left(p: Vector3, done: int) -> float:
	if done >= _legs.size():
		return 0.0
	var g := _gates[done].position
	var left := minf(Vector2(p.x - g.x, p.z - g.z).length() * _stretch[done], _legs[done] * 1.5)
	for k in range(done + 1, _legs.size()):
		left += _legs[k]
	return left


## Everyone in race order: finishers first, then by checkpoints passed and distance.
## [{name, car, you, place, time (0 = still racing), left, colour}]
func standings() -> Array:
	var all: Array = [{"name": "You", "car": car.stats.display_name, "you": true, "colour": Color(1, 0.2, 0.15),
			"time": elapsed if player_finished else 0.0, "place": player_place if player_finished else 0,
			"left": metres_left(car.ball.global_position, next_index), "done": next_index}]
	for r in racers:
		all.append({"name": r.racer_name, "car": r.car.stats.display_name, "you": false, "colour": r.colour,
				"time": r.finish_time, "place": r.place, "left": metres_left(r.position_now(), r.next_index),
				"done": r.next_index})
	all.sort_custom(func(a, b):
		if (a["place"] > 0) != (b["place"] > 0):
			return a["place"] > 0
		if a["place"] > 0:
			return a["place"] < b["place"]
		if a["done"] != b["done"]:
			return a["done"] > b["done"]
		return a["left"] < b["left"])
	return all


func _finishers() -> int:
	var n := 1 if player_finished else 0
	for r in racers:
		if r.finished:
			n += 1
	return n


var _clock := 0.0


func _physics_process(delta: float) -> void:
	if not in_race():
		return
	_contacts()
	if running or player_finished:
		_clock += delta
	for r in racers:
		if not r.finished and r.next_index >= _legs.size():
			r.finished = true
			r.finish_time = _clock
			r.place = _finishers()
			if running:
				hud.toast("%s finishes %s" % [r.racer_name, ordinal(r.place)], 1.6)
	if not running:
		return
	elapsed += delta
	var gate := _gates[next_index]
	var p: Vector3 = car.ball.global_position
	if Vector2(p.x - gate.position.x, p.z - gate.position.z).length() < GATE_RADIUS and absf(p.y - gate.position.y) < 8.0:
		_pass_checkpoint()
	if not running:
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.2
		_update_race()
	_push_hud()


## Your position, and each opponent's pace: a bit quicker if they're behind you, easing
## off if they're well ahead, so the race stays alive.
func _update_race() -> void:
	var order := standings()
	for i in order.size():
		if order[i]["you"]:
			player_place = i + 1
	var how: Dictionary = SKILLS[level]
	var mine := metres_left(car.ball.global_position, next_index)
	for r in racers:
		var gap := metres_left(r.position_now(), r.next_index) - mine  # + means they're behind
		r.pace = 1.0 + clampf((gap - 40.0) / 300.0, 0.0, 1.0) * float(how["behind"]) \
				- clampf((-gap - 40.0) / 220.0, 0.0, 1.0) * float(how["ahead"])


func start(i: int) -> void:
	_clock = 0.0
	await super.start(i)


func _end(success: bool) -> void:
	player_place = _finishers() + 1
	player_finished = true
	running = false
	_over = true
	car.controls_enabled = false
	if player_place == 1:
		sfx.finish()
		hud.toast("YOU WIN!", 2.0)
	else:
		sfx.finish() if player_place <= 3 else sfx.fail()
		hud.toast("%s PLACE" % ordinal(player_place).to_upper(), 2.0)
	_push_hud()
	finished.emit(race, success and player_place <= 3, elapsed)


func _push_hud() -> void:
	if not in_race():
		return
	var cps: Array = race["checkpoints"]
	var i := mini(next_index, cps.size() - 1)
	hud.update_versus(elapsed, player_place, racers.size() + 1, next_index, cps.size(), cps[i]["label"], _gates[i].position)


static func ordinal(n: int) -> String:
	if n % 100 in [11, 12, 13]:
		return "%dth" % n
	return "%d%s" % [n, {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th")]


# --- What the opponents can see --------------------------------------------------------

## Everything a racer may run into within `reach` metres:
## [[position, velocity, facing, half width, half length]].
func obstacles(me: Racer, pos: Vector3, reach: float) -> Array:
	var out: Array = []
	var r2 := reach * reach
	for c in traffic.cars:
		var t := c as Traffic.TrafficCar
		if t.pos.distance_squared_to(pos) < r2:
			var box: AABB = traffic._kinds[t.kind]["box"]
			out.append([t.pos, t.body.linear_velocity if t.knocked else t.fwd * t.speed, t.fwd,
					box.size.x * 0.5, box.size.z * 0.5])
	for r in racers:
		if r != me and r.position_now().distance_squared_to(pos) < r2:
			out.append(_as_obstacle(r.car))
	if car.ball.global_position.distance_squared_to(pos) < r2:
		out.append(_as_obstacle(car))
	return out


func _as_obstacle(c: Node3D) -> Array:
	return [c.ball.global_position, c.ball.linear_velocity, c.forward(), c.stats.body_size.x * 0.5, c.half_length()]


func spot_free(me: Racer, p: Vector3) -> bool:
	for o in obstacles(me, p, 9.0):
		return false
	return true


# --- Racers bumping into each other ------------------------------------------------------

## The cars' physics balls are much shorter than their bodies, so contact between racing
## cars (yours too) is worked out here: each car is a row of circles along its length.
## Overlapping cars are pushed apart, share momentum by weight, and a knock off-centre
## turns them, so you can tip a rival into a spin.
func _contacts() -> void:
	var all: Array[Node3D] = [car]
	for r in racers:
		all.append(r.car)
	for i in all.size():
		for j in range(i + 1, all.size()):
			_contact(all[i], all[j])


func _contact(a: Node3D, b: Node3D) -> void:
	var pa: Vector3 = a.ball.global_position
	var pb: Vector3 = b.ball.global_position
	var la: float = a.half_length()
	var lb: float = b.half_length()
	var d := Vector2(pb.x - pa.x, pb.z - pa.z)
	if absf(pb.y - pa.y) > 2.0 or d.length_squared() > (la + lb + 1.0) * (la + lb + 1.0):
		return
	var ra: float = a.stats.body_size.x * 0.5
	var rb: float = b.stats.body_size.x * 0.5
	var fa: Vector3 = a.forward()
	var fb: Vector3 = b.forward()
	var na := ceili(la / ra)
	var nb := ceili(lb / rb)
	var deep := 0.0
	var normal := Vector2.ZERO
	var arm_a := 0.0
	var arm_b := 0.0
	for i in na:
		var oa := lerpf(-la + ra, la - ra, float(i) / maxf(na - 1, 1))
		var ca := Vector2(pa.x + fa.x * oa, pa.z + fa.z * oa)
		for j in nb:
			var ob := lerpf(-lb + rb, lb - rb, float(j) / maxf(nb - 1, 1))
			var cb := Vector2(pb.x + fb.x * ob, pb.z + fb.z * ob)
			var gap := ca.distance_to(cb)
			if ra + rb - gap > deep:
				deep = ra + rb - gap
				normal = (cb - ca) / maxf(gap, 0.01) if gap > 0.01 else d.normalized()
				arm_a = oa
				arm_b = ob
	if deep <= 0.0:
		return
	var n := Vector3(normal.x, 0.0, normal.y)
	var ma: float = a.stats.mass
	var mb: float = b.stats.mass
	var share_a := mb / (ma + mb)
	var share_b := ma / (ma + mb)
	var closing: float = (a.ball.linear_velocity - b.ball.linear_velocity).dot(n)
	var hit := maxf(closing, 0.0) * 1.25
	var push := minf(deep * 5.0, 3.0)
	var apart := maxf(push + minf(closing, 0.0), 0.0) if closing <= 0.0 else push
	a.ball.linear_velocity -= n * (hit + apart) * share_a
	b.ball.linear_velocity += n * (hit + apart) * share_b
	if hit > 0.5:
		# Turning effect: knocked at one end, a car swings round.
		a.knock_turn(_twist(fa, arm_a, -n) * hit * share_a)
		b.knock_turn(_twist(fb, arm_b, n) * hit * share_b)


## Yaw from a push `n` at `arm` metres ahead of a car's middle, facing `f`.
static func _twist(f: Vector3, arm: float, n: Vector3) -> float:
	var left := Vector3(f.z, 0.0, -f.x)
	return clampf(arm * n.dot(left) * 0.09, -0.35, 0.35)
