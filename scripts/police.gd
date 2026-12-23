class_name Police
extends Node3D
## The police, as in Midtown Madness: patrol cars out in the traffic (traffic.gd drives
## them like anyone else) who come after you if they catch you speeding or see you hit
## something, and ram you until your car gives up. More join in the longer it goes on.
##
## Getting away: be out of everyone's sight for a few seconds, wreck them, or pull over
## and wait to be let off with a warning. They leave you alone if you're in a police car.
##
## A patrol that gives chase swaps its traffic car for a real one (cop.gd), taken from a
## few built before you set off, so the start of a chase never drops a frame.

signal chase_started(why: String)
## how: "lost", "stopped" or "wrecked" (you ran out of car).
signal chase_ended(how: String)

const CRUISER := preload("res://cars/cruiser.tres")
## Per "Police" setting (FrontEnd.DENSITIES): patrol cars nearby, and the most who'll chase.
const FORCE := [[0, 0], [1, 1], [2, 2], [4, 4]]

## Over the limit by this much (m/s) and they'll come after you.
@export var tolerance := 12.0
## How far a patrol sees (metres).
@export var sight := 75.0
## How far off you still count as in sight during a chase.
@export var chase_sight := 130.0
## Seconds out of everyone's sight to lose them.
@export var lose_after := 7.0
## Seconds stopped, with a police car beside you, to be let off.
@export var let_off_after := 4.0
## Seconds into a chase before each extra car joins.
@export var backup_every := 14.0
## Their fastest, in m/s.
@export var top := 47.0

var player: Node3D
var traffic: Traffic
var hud: CanvasLayer
var camera: Camera3D
## Other racing cars' drivers (scripts/racer.gd), for contact. Set by main.
var rivals: Callable

var chasing := false
var chase_time := 0.0
## 0..1: how close you are to having lost them, or to being let off.
var losing := 0.0
var stopping := 0.0
var active: Array[Cop] = []
## For tests.
var chases := 0
var relocations := 0

var _level := 0
var _density := 0.0
var _idle: Array[Cop] = []
var _tick := 0.0
var _over := 0  # checks in a row we've been speeding in view
var _joined := 0
var _met := false  # one of them has had you in sight
var _next_backup := 0.0
var _calm := 0.0
var _call := 0.0  # > 0: someone's on the way to a crash that was called in
var _rng := RandomNumberGenerator.new()


## Which "Police" setting a density is (0 none ... 3 heavy).
func set_density(density: float) -> void:
	_density = density
	_level = 0
	for i in FrontEnd.DENSITIES.size():
		if density >= float(FrontEnd.DENSITIES[i][1]) - 0.01:
			_level = i
	clear()
	traffic.patrols = 0 if player.stats.emergency_lights else int(FORCE[_level][0])
	if traffic.patrols > 0:
		traffic.net.get_ready()
	var want: int = 0 if traffic.patrols == 0 else int(FORCE[_level][1]) + 1
	while _idle.size() < want:
		_idle.append(_new_cop())
	while _idle.size() > want:
		(_idle.pop_back() as Cop).queue_free()


## The player has changed car (police leave a police car alone).
func on_car_changed() -> void:
	set_density(_density)


func on_duty() -> bool:
	return _level > 0 and traffic.patrols > 0


func _new_cop() -> Cop:
	var c := Cop.new()
	c.name = "Cop%d" % _idle.size()
	c.police = self
	c.versus = self
	c.skill = 0.9
	c.top_cap = top
	c.habit = 1.4
	add_child(c)
	c.setup(CRUISER, Color(0, 0, 0, 0))
	c.racer_name = "Police"
	c.car.on_traffic_hit = traffic.on_car_hit
	c.car.armour = 0.6
	c.car.restore_after = 0.0
	c.car.broke_down.connect(_on_cop_wrecked.bind(c))
	c.put_away()
	return c


## Everyone off the road, chase over (a new race, a teleport).
func clear() -> void:
	for c: Cop in active.duplicate():
		_retire(c)
	chasing = false
	losing = 0.0
	stopping = 0.0
	_over = 0
	_calm = 0.0
	_call = 0.0


## The race is over: they stop bothering you.
func stand_down(how := "") -> void:
	if chasing:
		_end_chase(how)
	_calm = 6.0


func _retire(c: Cop) -> void:
	active.erase(c)
	traffic.cops.erase(c.car)
	c.put_away()
	_idle.append(c)


func _enlist(pos: Vector3, heading: float, velocity: Vector3) -> Cop:
	if _idle.is_empty():
		return null
	var c: Cop = _idle.pop_back()
	active.append(c)
	traffic.cops.append(c.car)
	c.begin(pos, heading, velocity)
	c.car.set_headlights(player._headlights_on)
	return c


# --- Watching ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if player == null or not on_duty() and active.is_empty():
		return
	_contacts()
	_calm -= delta
	if chasing:
		_chase(delta)
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.2
	for c in active:
		c.sees = _clear_view(c.position_now(), player.ball.global_position)
	_share_lights()
	if not chasing and player.controls_enabled and not player.wrecked:
		_watch()
	_tidy_up()


func _chasers() -> int:
	var n := 0
	for c in active:
		if c.state == Cop.CHASE and not c.car.wrecked:
			n += 1
	return n


## Is the player doing something worth chasing, in front of a patrol?
func _watch() -> void:
	if _call > 0.0:
		_call -= 0.2
		if _call <= 0.0:
			_start_chase("HIT AND RUN!")
			_send_backup()
		return
	var fast := _speeding() and _calm <= 0.0
	if not fast:
		_over = 0
		return
	if _witness(sight):
		_over += 1
		if _over >= 2:
			_join_from(sight, "SPEEDING!")


func _speeding() -> bool:
	var v := absf(player.speed)
	if v < 19.0:
		return false
	var here := traffic.net.locate(player.ball.global_position, 25.0)
	return not here.is_empty() and v > traffic.net.speed_limit(here[0]) + tolerance


## A patrol car (or one on its way home) within `reach` that can see the player, nearest
## first. Returns a Traffic.TrafficCar, a Cop, or null.
func _witness(reach: float) -> Variant:
	var p: Vector3 = player.ball.global_position
	var best: Variant = null
	var best_d := reach
	for c: Traffic.TrafficCar in traffic.cars:
		if c.kind != Traffic.POLICE or c.knocked:
			continue
		var d := c.pos.distance_to(p)
		if d < best_d and (d < 14.0 or _clear_view(c.pos, p)):
			best = c
			best_d = d
	for c in active:
		if c.state != Cop.LEAVE or c.car.wrecked:
			continue
		var d := c.position_now().distance_to(p)
		if d < best_d and c.sees:
			best = c
			best_d = d
	return best


## The nearest witness joins the chase (starting one if need be).
func _join_from(reach: float, why := "") -> bool:
	var who: Variant = _witness(reach)
	if who == null or _chasers() >= int(FORCE[_level][1]):
		return false
	if who is Cop:
		(who as Cop).set_state(Cop.CHASE)
	elif not _promote(who as Traffic.TrafficCar):
		return false
	_joined += 1
	if not chasing:
		_start_chase(why)
	return true


## Swaps a patrol's traffic car for a real one, where it is.
func _promote(t: Traffic.TrafficCar) -> bool:
	if _idle.is_empty() or t.knocked or not t in traffic.cars:
		return false
	var pos := t.pos
	var f := t.fwd
	var v := f * t.speed
	traffic._remove(t)
	_enlist(pos, atan2(-f.x, -f.z), v)
	return true


## Traffic tells us when a patrol car is about to be hit: it becomes a real car first, so
## it takes the knock like one, and comes after whoever did it.
func on_patrol_hit(t: Traffic.TrafficCar, who: Node3D) -> bool:
	if _idle.is_empty() or t.knocked:
		return false
	(func():
		if _promote(t):
			var c: Cop = active[-1]
			if who == player and player.controls_enabled:
				_joined += 1
				if not chasing:
					_start_chase("YOU HIT A POLICE CAR!")
			if not chasing or _chasers() > int(FORCE[_level][1]):
				c.set_state(Cop.LEAVE)).call_deferred()
	return true


## The player hit someone else's car, hard.
func on_crash(who: Node3D) -> void:
	if who != player or chasing or _calm > 3.0 or not on_duty() or not player.controls_enabled:
		return
	if not _join_from(sight * 1.2, "HIT AND RUN!") and _level >= 3 and _calm <= 0.0 and _call <= 0.0 and _rng.randf() < 0.35:
		_call = 5.0  # nobody saw, but somebody phoned


# --- The chase ----------------------------------------------------------------------------

func _start_chase(why: String) -> void:
	chasing = true
	chases += 1
	chase_time = 0.0
	_met = false
	losing = 0.0
	stopping = 0.0
	_over = 0
	_next_backup = backup_every
	chase_started.emit(why)


func _end_chase(how: String) -> void:
	chasing = false
	losing = 0.0
	stopping = 0.0
	_joined = 0
	_calm = 8.0
	for c in active:
		if c.state == Cop.CHASE:
			c.set_state(Cop.LEAVE)
	if how != "":
		chase_ended.emit(how)


func _chase(delta: float) -> void:
	chase_time += delta
	if player.wrecked:
		# Job done. (In a circuit or Cruise you're soon running again.)
		_end_chase("wrecked")
		return
	var p: Vector3 = player.ball.global_position
	var seen := false
	var beside := false
	for c in active:
		if c.state != Cop.CHASE or c.car.wrecked:
			continue
		var d := c.position_now().distance_to(p)
		if d < 35.0 or (d < chase_sight and c.sees):
			seen = true
		if d < 14.0:
			beside = true
	_met = _met or seen
	if seen:
		losing = 0.0
	elif _met or chase_time > 15.0:  # a car that was called in gets time to arrive
		losing += delta / lose_after
	if losing >= 1.0:
		_end_chase("lost")
		return
	stopping = stopping + delta / let_off_after if beside and absf(player.speed) < 1.5 else maxf(stopping - delta, 0.0)
	if stopping >= 1.0:
		_end_chase("stopped")
		_calm = 14.0
		return
	if chase_time > _next_backup and seen:
		_next_backup = chase_time + backup_every
		if _chasers() < int(FORCE[_level][1]) and not _join_from(sight * 1.6):
			_send_backup()


## One more, from round the corner.
func _send_backup() -> void:
	if _chasers() >= int(FORCE[_level][1]) or _idle.is_empty():
		return
	var spot := _hidden_spot()
	if spot.is_empty():
		return
	_joined += 1
	_enlist(spot[0], spot[1], Vector3(-sin(spot[1]), 0, -cos(spot[1])) * 10.0)


## A police car that got left behind or stuck comes back in from another street. Only while
## someone still has you in sight: lose them all and they stay lost.
func relocate(c: Cop) -> void:
	if c.state != Cop.CHASE or losing > 0.0 or _on_screen(c.position_now(), 90.0):
		c._backing = 1.6
		if c.state == Cop.LEAVE and not _on_screen(c.position_now(), 200.0):
			_retire.call_deferred(c)
		return
	var spot := _hidden_spot()
	if spot.is_empty():
		c._backing = 1.6
		return
	relocations += 1
	c.begin(spot[0], spot[1], Vector3(-sin(spot[1]), 0, -cos(spot[1])) * 10.0)


## A bit of road near the player that they can't see, for choice up ahead: [point, heading].
func _hidden_spot() -> Array:
	var net := traffic.net
	var p: Vector3 = player.ball.global_position
	var v: Vector3 = player.ball.linear_velocity
	var edges := net.edges_near(p, 220.0)
	if edges.is_empty():
		return []
	var fallback := []
	for k in 60:
		var e: int = edges[_rng.randi() % edges.size()]
		var dir := 1 if _rng.randf() < 0.5 else -1
		if net.lanes(e, dir) == 0:
			dir = -dir
		var span := net.lane_span(e, dir)
		var s := _rng.randf_range(span.x, maxf(span.x, span.y))
		var along := s if dir > 0 else net.e_len[e] - s
		var at := net.lane_point(e, dir, net.lanes(e, dir) - 1, s)
		var d := at.distance_to(p)
		if d < 90.0 or d > 220.0 or _on_screen(at, 260.0) or not _room_at(at):
			continue
		var t := net.tangent_at(e, along, dir)
		var spot := [at, atan2(-t.x, -t.z)]
		if v.length() < 5.0 or (at - p).dot(v) > 0.0:
			return spot
		fallback = spot
	return fallback


func _room_at(p: Vector3) -> bool:
	for c: Traffic.TrafficCar in traffic.cars:
		if c.pos.distance_squared_to(p) < 100.0:
			return false
	for c in active:
		if c.position_now().distance_squared_to(p) < 100.0:
			return false
	return true


func _on_screen(p: Vector3, within: float) -> bool:
	if camera == null or camera.global_position.distance_to(p) > within:
		return false
	return camera.is_position_in_frustum(p) and _clear_view(p, camera.global_position)


## Called by each police car every so often for its orders. Returns seconds until the next.
func plan(c: Cop) -> float:
	var me := c.position_now()
	var to: Vector3
	var going := Vector3.ZERO
	if c.state == Cop.CHASE:
		to = player.ball.global_position
		going = player.ball.linear_velocity
		var d := me.distance_to(to)
		if d > 260.0:
			relocate(c)
			me = c.position_now()
			d = me.distance_to(to)
		# A little quicker when they've dropped back, like the opponents.
		c.pace = lerpf(1.0, 1.15, clampf((d - 50.0) / 120.0, 0.0, 1.0))
	else:
		# Going home: off down the road at an ordinary speed.
		if not c.points.is_empty() and c.at < c.points.size() - 25:
			return 2.0
		c.pace = 0.42
		var away: Vector3 = c.car.forward()
		to = me + away * 220.0 + c.car.right() * _rng.randf_range(-120.0, 120.0)
		var there := traffic.net.locate(to, 120.0)
		if not there.is_empty():
			to = traffic.net.centre_at(there[0], there[1])
	var way := traffic.net.route(me, c.car.forward(), to, going)
	if way.is_empty():
		return 0.5
	c.take(way)
	return 0.7 if c.state == Cop.CHASE else 3.0


func _on_cop_wrecked(c: Cop) -> void:
	c.silence()
	if hud and chasing and c.position_now().distance_to(player.ball.global_position) < 120.0:
		hud.toast("POLICE CAR DOWN!", 1.4)
	_next_backup = minf(_next_backup, chase_time + 5.0)


## Puts away police cars nobody can see any more.
func _tidy_up() -> void:
	var p: Vector3 = player.ball.global_position
	for c: Cop in active.duplicate():
		if c.state == Cop.CHASE and not c.car.wrecked:
			continue
		var d := c.position_now().distance_to(p)
		if d > 280.0 or (c.state_time > 6.0 and d > 40.0 and not _on_screen(c.position_now(), 280.0)):
			_retire(c)


## Only the nearest one's flashers light up the street: real lights are costly.
func _share_lights() -> void:
	var near: Cop = null
	var best := INF
	for c in active:
		var d := c.position_now().distance_squared_to(player.ball.global_position)
		if c.car.siren_on and d < best:
			best = d
			near = c
	for c in active:
		c.car.flash_street = c == near


## Nothing solid (buildings, bridges) between two spots, at bonnet height.
func _clear_view(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a + Vector3.UP * 1.1, b + Vector3.UP * 1.1, 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _contacts() -> void:
	var others: Array = rivals.call() if rivals.is_valid() else []
	for i in active.size():
		var c := active[i]
		var closing := Contacts.bump(c.car, player)
		if closing >= 0.0:
			c.bumped(closing)
			if not chasing and closing > 2.0 and _calm <= 6.0 and player.controls_enabled and not player.wrecked \
					and not c.car.wrecked and c.state == Cop.LEAVE and absf(player.speed) > absf(c.car.speed):
				c.set_state(Cop.CHASE)
				_start_chase("YOU HIT A POLICE CAR!")
		for r: Racer in others:
			Contacts.bump(c.car, r.car)
		for j in range(i + 1, active.size()):
			Contacts.bump(c.car, active[j].car)


# --- What police cars can see (racer.gd asks; same as versus.gd's) ---------------------------

## Everything in the way but the player, who is rather the point.
func obstacles(me: Racer, pos: Vector3, reach: float) -> Array:
	var out: Array = []
	var r2 := reach * reach
	for t: Traffic.TrafficCar in traffic.cars:
		if t.pos.distance_squared_to(pos) < r2:
			var box: AABB = traffic._kinds[t.kind]["box"]
			out.append([t.pos, t.body.linear_velocity if t.knocked else t.fwd * t.speed, t.fwd,
					box.size.x * 0.5, box.size.z * 0.5])
	for list: Array in [traffic.racers, traffic.cops]:
		for c: Node3D in list:
			if c != me.car and c.ball.global_position.distance_squared_to(pos) < r2:
				out.append([c.ball.global_position, c.ball.linear_velocity, c.forward(),
						c.stats.body_size.x * 0.5, c.half_length()])
	return out


func spot_free(me: Racer, p: Vector3) -> bool:
	return obstacles(me, p, 9.0).is_empty()
