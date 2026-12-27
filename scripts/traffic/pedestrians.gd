class_name Pedestrians
extends Node3D
## People walking the sidewalks near the player. Like the original, they always get out of
## the way: when a car comes at them they leap aside, lie there a moment, get up and carry
## on. Nobody is ever hit. Drawn with one MultiMesh and a small shader that swings arms and
## legs and sets each person's shirt colour and skin tone.

@export var max_people := 60
@export var spawn_min := 30.0
@export var spawn_max := 150.0
@export var despawn_distance := 190.0
## Spawning closer than this only out of view.
@export var hidden_within := 70.0

const WAITING := 5
const BOARDING := 6
const ALIGHTING := 7
## Room kept for riders, over and above the crowd.
const MOST_RIDERS := 28
const SIDEWALK := 1.9  # metres beyond the road edge
const SHADER := """
shader_type spatial;
render_mode cull_back;
varying vec3 shirt;
varying float skin;
void vertex() {
	shirt = INSTANCE_CUSTOM.rgb;
	float a = INSTANCE_CUSTOM.a;
	float waving = step(1.0, a);  // hailing a cab
	a -= waving;
	float walking = step(0.5, a);
	skin = (a - 0.5 * walking) * 2.0;
	// UV2.x: +1 / -1 legs, +0.6 / -0.6 arms; swing about the hip or shoulder.
	float swing = UV2.x;
	if (swing != 0.0) {
		float phase = MODEL_MATRIX[3].x * 1.3 + MODEL_MATRIX[3].z * 0.7;
		float ang = sin(TIME * 7.5 + phase) * 0.5 * swing * walking;
		float pivot = abs(swing) > 0.8 ? 0.82 : 1.38;
		float y = VERTEX.y - pivot;
		float z = VERTEX.z;
		VERTEX.y = pivot + y * cos(ang) - z * sin(ang);
		VERTEX.z = y * sin(ang) + z * cos(ang);
	}
	if (waving > 0.5 && swing > 0.5 && swing < 0.8) {
		float up = VERTEX.y - 1.38;
		float side = sin(TIME * 7.0 + MODEL_MATRIX[3].x) * 0.3 + 0.2;
		VERTEX.y = 1.38 - up * cos(side);
		VERTEX.x += -up * sin(side);
	}
}
void fragment() {
	vec3 skin_col = mix(vec3(0.96, 0.78, 0.64), vec3(0.33, 0.2, 0.13), skin);
	vec3 col = mix(COLOR.rgb, shirt, UV.x);
	ALBEDO = mix(col, skin_col, UV.y);
	ROUGHNESS = 0.85;
}
"""
const SHIRTS := [Color(0.85, 0.15, 0.15), Color(0.15, 0.35, 0.8), Color(0.95, 0.85, 0.2),
	Color(0.15, 0.6, 0.3), Color(0.92, 0.92, 0.9), Color(0.12, 0.12, 0.14), Color(0.9, 0.45, 0.1),
	Color(0.55, 0.25, 0.65), Color(0.35, 0.65, 0.85), Color(0.6, 0.6, 0.62)]

var traffic: Traffic  # for the road network and the player
var density := 1.0
## People who are waiting for a ride, getting in or getting out: scripts/job.gd looks after them.
var riders: Array[Person] = []
var people: Array = []  # Person
## For tests: how many times someone had to leap out of the way, and the closest the
## bodywork of a moving car ever got to anyone (metres).
var dives := 0
var closest := INF
var busy_usec := 0
var busy_frames := 0

var _mm: MultiMesh
var _most := 0  # the biggest crowd
var _rng := RandomNumberGenerator.new()
var _edges: Array = []
var _tick := 0.0
var _scan := 0.0


class Person:
	var edge := 0
	var side := 1.0
	var s := 0.0
	var dir := 1.0
	var speed := 1.3
	var slot := 0
	var shirt := Color.WHITE
	var skin := 0.0
	var pos := Vector3.ZERO
	var yaw := 0.0
	var off := Vector3.ZERO  # pushed off the sidewalk line (after a leap); walks back
	var state := 0  # 0 walking, 1 leaping, 2 lying, 3 getting up, 4 standing still, WAITING, BOARDING, ALIGHTING
	var timer := 0.0
	var rider := false  # waiting for you (Taxi and Bus modes)
	var wave := false
	var home := Vector3.ZERO  # where a rider stands
	var gone := false  # got in, or walked off
	var door: Callable  # -> where to get in
	var leap := Vector3.ZERO
	var leap_from := Vector3.ZERO


func _ready() -> void:
	_rng.seed = 1999
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = _person_mesh()
	_most = roundi(max_people * Traffic.MAX_DENSITY) + 4
	_mm.instance_count = _most + MOST_RIDERS
	_mm.visible_instance_count = 0
	var mi := MultiMeshInstance3D.new()
	# The engine's interpolation blends each instance slot between ticks; slots here get
	# reused for other things, so blending would draw ghosts. Smoothing is done per object.
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mi.multimesh = _mm
	mi.custom_aabb = Vancouver.EVERYWHERE
	add_child(mi)


## A simple person: legs, body, arms and head, 1.75 m tall, facing -Z.
static func _person_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pants := Color(0.16, 0.18, 0.26)
	var shoes := Color(0.08, 0.08, 0.08)
	var hair := Color(0.12, 0.09, 0.06)
	# [centre, size, colour, uv (x shirt, y skin), swing]
	var parts := [
		[Vector3(-0.1, 0.42, 0), Vector3(0.15, 0.8, 0.17), pants, Vector2(0, 0), 1.0],
		[Vector3(0.1, 0.42, 0), Vector3(0.15, 0.8, 0.17), pants, Vector2(0, 0), -1.0],
		[Vector3(-0.1, 0.04, -0.03), Vector3(0.15, 0.08, 0.24), shoes, Vector2(0, 0), 1.0],
		[Vector3(0.1, 0.04, -0.03), Vector3(0.15, 0.08, 0.24), shoes, Vector2(0, 0), -1.0],
		[Vector3(0, 1.1, 0), Vector3(0.42, 0.6, 0.24), Color.WHITE, Vector2(1, 0), 0.0],
		[Vector3(-0.27, 1.1, 0), Vector3(0.11, 0.56, 0.13), Color.WHITE, Vector2(1, 0), -0.6],
		[Vector3(0.27, 1.1, 0), Vector3(0.11, 0.56, 0.13), Color.WHITE, Vector2(1, 0), 0.6],
		[Vector3(0, 1.55, 0), Vector3(0.22, 0.25, 0.22), Color.WHITE, Vector2(0, 1), 0.0],
		[Vector3(0, 1.69, 0.01), Vector3(0.24, 0.07, 0.24), hair, Vector2(0, 0), 0.0],
	]
	for p in parts:
		var box := BoxMesh.new()
		box.size = p[1]
		var arrays := box.get_mesh_arrays()
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in idx:
			st.set_color(p[2])
			st.set_uv(p[3])
			st.set_uv2(Vector2(p[4], 0))
			st.set_normal(normals[i])
			st.add_vertex(verts[i] + p[0])
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER
	mat.shader = sh
	mesh.surface_set_material(0, mat)
	return mesh


func reset_around() -> void:
	people.clear()
	_mm.visible_instance_count = 0
	_refresh()
	_fill(true)


func _refresh() -> void:
	_edges.clear()
	if traffic == null or traffic.player == null:
		return
	var net := traffic.net
	for e in net.edges_near(traffic.player.ball.global_position, spawn_max):
		var t := net.e_type[e]
		# Sidewalks along ordinary streets at ground level (not highways or bridges).
		if t in ["trunk", "motorway"] or t.ends_with("_link") or net.e_len[e] < 20.0:
			continue
		if net.e_pts[e][0].y > 0.5 or net.e_pts[e][-1].y > 0.5:
			continue
		_edges.append(e)


func _target() -> int:
	return mini(roundi(max_people * density * clampf(_edges.size() / 50.0, 0.2, 1.0)), _most)


func _fill(anywhere: bool) -> void:
	var tries := 0
	while people.size() < _target() and tries < 200:
		tries += 1
		_try_spawn(anywhere)


func _try_spawn(anywhere: bool) -> bool:
	if _edges.is_empty() or people.size() >= _most:
		return false
	var net := traffic.net
	var e: int = _edges[_rng.randi() % _edges.size()]
	var p := Person.new()
	p.edge = e
	p.side = 1.0 if _rng.randf() < 0.5 else -1.0
	p.s = _rng.randf_range(3.0, net.e_len[e] - 3.0)
	p.dir = 1.0 if _rng.randf() < 0.5 else -1.0
	p.speed = _rng.randf_range(1.1, 1.6)
	p.shirt = SHIRTS[_rng.randi() % SHIRTS.size()]
	p.skin = _rng.randf()
	_walk_pose(p)
	var ppos: Vector3 = traffic.player.ball.global_position
	var d := p.pos.distance_to(ppos)
	if d < (12.0 if anywhere else spawn_min) or d > spawn_max:
		return false
	var cam := traffic.camera
	if not anywhere and cam and d < hidden_within and cam.is_position_in_frustum(p.pos):
		return false
	p.slot = people.size()
	people.append(p)
	return true


## Position and facing on the sidewalk line (plus any leftover push from a leap).
func _walk_pose(p: Person) -> void:
	var net := traffic.net
	var c := net.centre_at(p.edge, p.s)
	var t := net.tangent_at(p.edge, p.s, 1)
	var right := Vector3(-t.z, 0.0, t.x).normalized()
	p.pos = c + right * p.side * (net.e_width[p.edge] * 0.5 + SIDEWALK) + p.off
	p.pos.y = c.y
	p.yaw = atan2(-t.x * p.dir, -t.z * p.dir)


func _process(delta: float) -> void:
	if traffic == null or traffic.player == null:
		return
	var t0 := Time.get_ticks_usec()
	_scan -= delta
	_tick -= delta
	if _scan <= 0.0:
		_scan = 2.0
		_refresh()
	if _tick <= 0.0:
		_tick = 0.4
		var ppos: Vector3 = traffic.player.ball.global_position
		for p in people.duplicate():
			if (p as Person).pos.distance_to(ppos) > despawn_distance:
				_remove(p)
		_fill(false)
	var car_pos: Vector3 = traffic.player.ball.global_position
	var car_vel: Vector3 = traffic.player.ball.linear_velocity
	car_vel.y = 0.0
	# Racing opponents near enough to matter: each person watches whoever is closest.
	var others: Array[Node3D] = []
	for r in traffic.racers + traffic.cops:
		if (r as Node3D).ball.global_position.distance_squared_to(car_pos) < 250.0 * 250.0:
			others.append(r)
	for r in riders.duplicate():
		if (r as Person).gone:
			riders.erase(r)
	for i in people.size() + riders.size():
		var p: Person = people[i] if i < people.size() else riders[i - people.size()]
		p.slot = i
		var at := car_pos
		var vel := car_vel
		var best := p.pos.distance_squared_to(car_pos)
		var who: Node3D = traffic.player
		for b in others:
			var d := p.pos.distance_squared_to(b.ball.global_position)
			if d < best:
				best = d
				who = b
				at = b.ball.global_position
				vel = b.ball.linear_velocity
				vel.y = 0.0
		_update(p, delta, at, vel)
		if best < 64.0:
			_keep_clear(p, who, vel.length())
			_draw(p)
	_mm.visible_instance_count = people.size() + riders.size()
	busy_usec += Time.get_ticks_usec() - t0
	busy_frames += 1


func _update(p: Person, delta: float, car_pos: Vector3, car_vel: Vector3) -> void:
	var net := traffic.net
	var flat := Vector3(p.pos.x - car_pos.x, 0.0, p.pos.z - car_pos.z)
	var dist := flat.length()
	match p.state:
		0, 4:
			if p.state == 4:
				p.timer -= delta
				if p.timer <= 0.0:
					p.state = 0
			else:
				p.s += p.dir * p.speed * delta
				if p.s < 2.0 or p.s > net.e_len[p.edge] - 2.0:
					p.dir = -p.dir  # turn round at the end of the block
					p.s = clampf(p.s, 2.0, net.e_len[p.edge] - 2.0)
				elif _rng.randf() < delta * 0.02:
					p.state = 4  # stop to look at something
					p.timer = _rng.randf_range(1.5, 4.0)
			p.off = p.off.move_toward(Vector3.ZERO, delta * 0.8)
			_walk_pose(p)
			if _in_danger(p, car_pos, car_vel, dist):
				_start_leap(p, car_pos, car_vel)
		1:
			p.timer += delta / 0.5
			var t := minf(p.timer, 1.0)
			p.pos = p.leap_from + p.leap * t + Vector3.UP * sin(t * PI) * 0.7
			if t >= 1.0:
				p.state = 2
				p.timer = _rng.randf_range(0.8, 1.4)
				p.off += p.leap
		2:
			p.timer -= delta
			if p.timer <= 0.0:
				p.state = 3
				p.timer = 0.0
		3:
			p.timer += delta / 0.45
			if p.timer >= 1.0:
				p.state = WAITING if p.rider else 0
		WAITING:
			p.off = p.off.move_toward(Vector3.ZERO, delta * 1.4)
			p.pos = p.home + p.off
			if _in_danger(p, car_pos, car_vel, dist, 2.2):
				_start_leap(p, car_pos, car_vel)
			elif dist < 60.0:
				p.yaw = lerp_angle(p.yaw, atan2(flat.x, flat.z), minf(delta * 4.0, 1.0))  # watching you come
		BOARDING, ALIGHTING:
			var goal: Vector3 = p.door.call() if p.state == BOARDING else p.home
			var to := Vector3(goal.x - p.pos.x, 0.0, goal.z - p.pos.z)
			var step := (4.2 if p.state == BOARDING else 1.9) * delta
			if to.length() <= step + 0.05:
				p.gone = true
				if p.state == ALIGHTING:
					_walk_off(p)
			else:
				p.pos += to.normalized() * step
				p.yaw = atan2(-to.x, -to.z)
	# Never let a car through anyone: push them clear (and make them leap) if it's close.
	if p.state != 1 and p.state < BOARDING and dist < 1.6 and car_vel.length() > 1.0:
		_start_leap(p, car_pos, car_vel)
	_draw(p)


## The last word: nobody is ever under a car. If one gets right up to them anyway (it
## swerved, or they'd just landed), they're bundled clear of its bodywork.
func _keep_clear(p: Person, who: Node3D, speed: float) -> void:
	var at: Vector3 = who.ball.global_position
	if absf(at.y - p.pos.y) > 2.5:
		return
	var f: Vector3 = who.forward()
	var r := Vector3(-f.z, 0.0, f.x)
	var rel := p.pos - at
	var along := rel.dot(f)
	var side := rel.dot(r)
	var half_w: float = who.stats.body_size.x * 0.5
	var out := Vector2(maxf(absf(side) - half_w, 0.0), maxf(absf(along) - who.half_length(), 0.0)).length()
	if out < 0.35 and speed > 0.5:
		var push := r * (signf(side) if side != 0.0 else 1.0) * (half_w + 0.4 - absf(side))
		if p.state == 1:
			p.leap_from += push
		else:
			p.off += push
		p.pos += push
		out = 0.35
	if speed > 3.0:
		closest = minf(closest, out)


## A car coming at us: where it'll be in the next 0.8 s passes within 3.2 m.
func _in_danger(p: Person, car_pos: Vector3, car_vel: Vector3, dist: float, near := 3.2) -> bool:
	var v := car_vel.length()
	if v < 4.0 or dist > v * 0.9 + 6.0:
		return false
	for k in 5:
		var at := car_pos + car_vel * (k * 0.2)
		if Vector2(at.x - p.pos.x, at.z - p.pos.z).length() < near:
			return true
	return false


func _start_leap(p: Person, car_pos: Vector3, car_vel: Vector3) -> void:
	var v := Vector2(car_vel.x, car_vel.z)
	var n := Vector2(-v.y, v.x).normalized() if v.length() > 0.1 else Vector2(1, 0)
	var rel := Vector2(p.pos.x - car_pos.x, p.pos.z - car_pos.z)
	var away := signf(rel.dot(n))
	if away == 0.0:
		away = 1.0 if _rng.randf() < 0.5 else -1.0
	var dir2 := n * away
	p.leap = Vector3(dir2.x, 0.0, dir2.y) * 3.6
	p.leap_from = p.pos
	p.yaw = atan2(-dir2.x, -dir2.y)
	p.state = 1
	p.timer = 0.0
	dives += 1


func _draw(p: Person) -> void:
	var basis := Basis(Vector3.UP, p.yaw)
	var lean := 0.0
	match p.state:
		1:
			lean = minf(p.timer, 1.0) * 1.35  # diving forward
		2:
			lean = 1.45  # lying flat
		3:
			lean = (1.0 - p.timer) * 1.45  # getting up
	if lean > 0.0:
		basis = basis * Basis(Vector3.RIGHT, -lean)
	var pos := p.pos
	if lean > 0.0:
		pos.y = maxf(pos.y, traffic.net.centre_at(p.edge, p.s).y) + sin(lean) * 0.18
	_mm.set_instance_transform(p.slot, Transform3D(basis, pos))
	var walking := 0.5 if p.state == 0 or p.state >= BOARDING else (1.0 if p.wave and p.state == WAITING else 0.0)
	_mm.set_instance_custom_data(p.slot, Color(p.shirt.r, p.shirt.g, p.shirt.b, walking + p.skin * 0.49))


# --- Riders ------------------------------------------------------------------------------------

func _new_rider(kerb: Vector3) -> Person:
	if riders.size() >= MOST_RIDERS:
		riders.pop_front()
	var p := Person.new()
	p.rider = true
	p.home = kerb
	p.pos = kerb
	p.shirt = SHIRTS[_rng.randi() % SHIRTS.size()]
	p.skin = _rng.randf()
	p.speed = _rng.randf_range(1.1, 1.6)
	var on := traffic.net.locate(kerb, 40.0)
	if not on.is_empty():
		p.edge = on[0]
		p.s = clampf(on[1], 2.0, maxf(traffic.net.e_len[p.edge] - 2.0, 2.0))
	riders.append(p)
	return p


## Someone waiting at the kerb; `wave` to hail you.
func add_waiting(kerb: Vector3, wave: bool) -> Person:
	var p := _new_rider(kerb)
	p.state = WAITING
	p.wave = wave
	return p


## They walk over and get in: `door` says where that is. `gone` once they have.
func board(p: Person, door: Callable) -> void:
	p.door = door
	p.state = BOARDING


## You drove off without them: back to the kerb.
func leave_behind(p: Person) -> void:
	if p.gone:
		return
	p.off = p.pos - p.home
	p.off.y = 0.0
	p.state = WAITING


## Someone getting out at `door` and heading for the sidewalk, to walk off with everyone else.
func add_leaving(door: Vector3, kerb: Vector3) -> Person:
	var p := _new_rider(kerb)
	p.pos = Vector3(door.x, kerb.y, door.z)
	p.state = ALIGHTING
	return p


func remove_rider(p: Person) -> void:
	p.gone = true


## Back into the crowd (if there's one to join), wherever along the street they are.
func _walk_off(p: Person) -> void:
	if people.size() >= _most or density <= 0.0:
		return
	var c := traffic.net.centre_at(p.edge, p.s)
	var t := traffic.net.tangent_at(p.edge, p.s, 1)
	var w := Person.new()
	w.edge = p.edge
	w.s = p.s
	w.side = 1.0 if (p.pos - c).dot(Vector3(-t.z, 0.0, t.x)) >= 0.0 else -1.0
	w.dir = 1.0 if _rng.randf() < 0.5 else -1.0
	w.speed = p.speed
	w.shirt = p.shirt
	w.skin = p.skin
	_walk_pose(w)
	w.off = p.pos - w.pos
	w.off.y = 0.0
	_walk_pose(w)
	w.slot = _mm.visible_instance_count - 1
	people.append.call_deferred(w)


func _remove(p: Person) -> void:
	people.erase(p)
