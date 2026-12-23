class_name CarDamage
extends Node3D
## What damage looks like on a car (scripts/car.gd works out how much there is): dents
## where it was hit, sparks, smoke from under the bonnet that thickens as things get
## worse, and fire when it's wrecked. Nothing is made until the car first needs it.

## Deepest a panel can be pushed in, in metres.
@export var max_dent := 0.42
## Damage at which it starts to smoke, and to smoke badly.
@export var smoke_at := 0.45
@export var smoke_bad := 0.75
## Dents further than this from the camera aren't worth working out.
@export var dent_range := 90.0
## Panels are cut into pieces no longer than this (metres) before they're bent. Otherwise
## a big flat panel bends only at its corners and swallows the lights and trim on it.
@export var panel_size := 0.17

var car: Node3D
## For tests: how many dents have been beaten into the bodywork.
var dents := 0

var _parts: Array = []  # {mi, original mesh, xf, surfaces: [[arrays, first positions, material]]}
var _smoke: CPUParticles3D
var _sparks: CPUParticles3D
var _level := 0
var _task := -1
var _result: Array = []
var _wait := 0.0


## Smoke for this much damage: 0 none, 1 light, 2 heavy, 3 on fire.
func show_level(damage: float, wrecked: bool) -> void:
	var level := 3 if wrecked else (2 if damage >= smoke_bad else (1 if damage >= smoke_at else 0))
	if level == _level:
		return
	_level = level
	if level == 0:
		if _smoke:
			_smoke.emitting = false
		return
	if _smoke == null:
		_smoke = _make_smoke()
	_smoke.position = Vector3(0, car.stats.body_size.y * 0.5 + 0.5, -car.half_length() * 0.68)
	var dim := 0.45 if car._headlights_on else 1.0
	var tone: float = [0.0, 0.8, 0.3, 0.12][level]
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.18, 1.0])
	var c := Color(tone * dim, tone * dim, tone * dim)
	ramp.colors = PackedColorArray([Color(1.0, 0.5, 0.1, 0.95) if level == 3 else Color(c, 0.0),
			Color(c, [0.0, 0.36, 0.62, 0.8][level]), Color(c, 0.0)])
	_smoke.color_ramp = ramp
	_smoke.lifetime = [1.0, 1.1, 1.5, 2.2][level]
	_smoke.scale_amount_min = [0.5, 0.55, 0.8, 1.1][level]
	_smoke.scale_amount_max = _smoke.scale_amount_min * 1.5
	_smoke.emitting = true


## A hit: `push` is the way the car was shoved (level, world space), `hit` its strength
## in m/s of speed lost.
func strike(push: Vector3, hit: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam and cam.global_position.distance_to(car.model.global_position) > dent_range:
		return
	var local: Vector3 = (car.model.global_basis.inverse() * push).normalized()
	var half := Vector2(car.stats.body_size.x * 0.5, car.half_length())
	# Where on the outline of the body that push came in.
	var reach := minf(half.x / maxf(absf(local.x), 0.01), half.y / maxf(absf(local.z), 0.01))
	var at := Vector3(-local.x * reach, 0.62, -local.z * reach)
	_spark(car.model.global_transform * at, hit)
	if hit > 5.0 and _task < 0 and _wait <= 0.0:
		_wait = 0.25
		_dent(at, local, clampf((hit - 3.0) * 0.016, 0.03, 0.3))


## Good as new.
func repair() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	for p in _parts:
		if is_instance_valid(p["mi"]):
			(p["mi"] as MeshInstance3D).mesh = p["mesh"]
	_parts.clear()
	dents = 0
	_wait = 0.0
	show_level(0.0, false)
	if _smoke:
		_smoke.restart()
		_smoke.emitting = false


## The car has a new body (another car, or a new colour): forget the old one's dents.
func new_body() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_parts.clear()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _process(delta: float) -> void:
	_wait -= delta
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_show_dent()


# --- Dents ---------------------------------------------------------------------------

## The body's own copies of its meshes, to push about.
func _take_parts() -> void:
	var body: Node3D = car._body_pivot
	var inv := body.global_transform.affine_inverse()
	for n in body.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if not mi.mesh is ArrayMesh or mi.mesh.get_surface_count() == 0:
			continue
		var surfaces: Array = []
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			surfaces.append([arrays, arrays[Mesh.ARRAY_VERTEX], mi.get_active_material(s)])
		_parts.append({"mi": mi, "mesh": mi.mesh, "xf": inv * mi.global_transform, "surfaces": surfaces})


func _dent(at: Vector3, push: Vector3, depth: float) -> void:
	if _parts.is_empty():
		_take_parts()
	if _parts.is_empty():
		return
	_result = []
	var parts := _parts
	var size: float = panel_size * maxf(car.half_length() / 2.5, 1.0)
	var most := max_dent
	# Off the main thread, so a crash never drops a frame.
	_task = WorkerThreadPool.add_task(func(): _result = _work(parts, size, at, push, depth, most))


static func _work(parts: Array, size: float, at: Vector3, push: Vector3, depth: float, most: float) -> Array:
	var job: Array = []
	for p in parts:
		for s in p["surfaces"]:
			if s.size() < 4:  # first dent
				s[0] = refine(s[0], size / maxf((p["xf"] as Transform3D).basis.get_scale().x, 0.001))
				s[1] = (s[0][Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
				s.append(true)
			job.append([p["xf"], s[0][Mesh.ARRAY_VERTEX], s[0][Mesh.ARRAY_NORMAL], s[1]])
	return crumple(job, at, push, depth, most)


## Splits every edge longer than `longest` in half, a few times over. Whether an edge is
## split depends on nothing but its length, so neighbouring panels always agree and no
## cracks open up.
static func refine(arrays: Array, longest: float) -> Array:
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX].duplicate()
	var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL].duplicate() if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var c: PackedColorArray = arrays[Mesh.ARRAY_COLOR].duplicate() if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
	var u: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV].duplicate() if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var idx: PackedInt32Array
	if arrays[Mesh.ARRAY_INDEX] != null:
		idx = arrays[Mesh.ARRAY_INDEX]
	else:
		idx = PackedInt32Array(range(v.size()))
	var l2 := longest * longest
	for turn in 4:
		var out := PackedInt32Array()
		var mids := {}
		var cut := false
		for t in range(0, idx.size() - 2, 3):
			var k := [idx[t], idx[t + 1], idx[t + 2]]
			var m := [-1, -1, -1]
			for e in 3:
				var a: int = k[e]
				var b: int = k[(e + 1) % 3]
				if v[a].distance_squared_to(v[b]) <= l2:
					continue
				var key := mini(a, b) * 1000003 + maxi(a, b)
				if not mids.has(key):
					mids[key] = v.size()
					v.append((v[a] + v[b]) * 0.5)
					if not n.is_empty():
						n.append((n[a] + n[b]).normalized())
					if not c.is_empty():
						c.append(c[a].lerp(c[b], 0.5))
					if not u.is_empty():
						u.append((u[a] + u[b]) * 0.5)
				m[e] = mids[key]
				cut = true
			var cuts := int(m[0] >= 0) + int(m[1] >= 0) + int(m[2] >= 0)
			match cuts:
				0:
					out.append_array(k)
				1:
					var e := 0 if m[0] >= 0 else (1 if m[1] >= 0 else 2)
					var a: int = k[e]
					var b: int = k[(e + 1) % 3]
					var far: int = k[(e + 2) % 3]
					out.append_array([a, m[e], far, m[e], b, far])
				2:
					# The corner between the two cut edges, then the four-sided rest.
					var whole := 0 if m[0] < 0 else (1 if m[1] < 0 else 2)
					var a: int = k[whole]
					var b: int = k[(whole + 1) % 3]
					var tip: int = k[(whole + 2) % 3]
					var mb: int = m[(whole + 1) % 3]
					var ma: int = m[(whole + 2) % 3]
					out.append_array([mb, tip, ma, a, b, mb, a, mb, ma])
				3:
					out.append_array([k[0], m[0], m[2], m[0], k[1], m[1], m[2], m[1], k[2], m[0], m[1], m[2]])
		idx = out
		if not cut:
			break
	var made := []
	made.resize(Mesh.ARRAY_MAX)
	made[Mesh.ARRAY_VERTEX] = v
	if not n.is_empty():
		made[Mesh.ARRAY_NORMAL] = n
	if not c.is_empty():
		made[Mesh.ARRAY_COLOR] = c
	if not u.is_empty():
		made[Mesh.ARRAY_TEX_UV] = u
	made[Mesh.ARRAY_INDEX] = idx
	return made


## Pushes in every vertex near `at`. Works from positions alone, so panels that share an
## edge move together and don't tear.
static func crumple(job: Array, at: Vector3, push: Vector3, depth: float, most: float) -> Array:
	var out: Array = []
	var radius := 0.85 + depth * 2.6
	for j in job:
		var xf: Transform3D = j[0]
		var pts: PackedVector3Array = j[1]
		var nrm: PackedVector3Array = j[2]
		var first: PackedVector3Array = j[3]
		var back := xf.basis.inverse()
		var here := xf.affine_inverse() * at
		var r_local := radius * back.get_scale().x
		var r2 := r_local * r_local
		var touched := false
		for i in pts.size():
			var d2 := pts[i].distance_squared_to(here)
			if d2 > r2:
				continue
			touched = true
			var o := xf * first[i]
			var k := 1.0 - sqrt(d2) / r_local
			k = k * k * (3.0 - 2.0 * k)
			var rough := Vector3(sin(o.x * 9.0 + o.z * 6.0), sin(o.z * 8.0 + o.y * 11.0) * 0.6,
					sin(o.x * 7.0 - o.z * 8.0 + o.y * 5.0))
			var to := xf * pts[i] + (push * (1.0 + rough.x * 0.4) + rough * 0.22) * depth * k
			pts[i] = first[i] + (back * (to - o)).limit_length(most * back.get_scale().x)
			if not nrm.is_empty():
				nrm[i] = (nrm[i] + rough * k * minf(depth * 3.0, 0.6)).normalized()
		out.append([pts, nrm, touched])
	return out


func _show_dent() -> void:
	var i := 0
	for p in _parts:
		var changed := false
		for s in p["surfaces"]:
			if i >= _result.size():
				return
			var r: Array = _result[i]
			i += 1
			if r[2]:
				s[0][Mesh.ARRAY_VERTEX] = r[0]
				s[0][Mesh.ARRAY_NORMAL] = r[1]
				changed = true
		if not changed or not is_instance_valid(p["mi"]):
			continue
		var mesh := ArrayMesh.new()
		for s in p["surfaces"]:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s[0])
			mesh.surface_set_material(mesh.get_surface_count() - 1, s[2])
		(p["mi"] as MeshInstance3D).mesh = mesh
	dents += 1
	_result = []


## Draws a speck of smoke, sparks and flasher light on `on` for a few frames, so the graphics
## driver gets its shaders ready before you set off and not in the middle of a crash.
static func warm_up(on: Node3D) -> void:
	var n := CarDamage.new()
	on.add_child(n)
	n._make_smoke()
	n._smoke_speck()
	var l := OmniLight3D.new()
	l.light_energy = 0.002
	l.omni_range = 18.0
	l.position.y = 1.5
	n.add_child(l)
	for i in 12:
		await on.get_tree().process_frame
		if not is_instance_valid(n):
			return
	n.queue_free()


func _smoke_speck() -> void:
	_spark(global_position, 5.0)
	_sparks.mesh = _quad(_glint, 0.004)
	var p := get_child(0) as CPUParticles3D
	p.mesh = _quad(_puff, 0.004)
	p.emitting = true


# --- Smoke and sparks -------------------------------------------------------------------

static var _puff: StandardMaterial3D
static var _glint: StandardMaterial3D


func _make_smoke() -> CPUParticles3D:
	if _puff == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 64
		t.height = 64
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_puff = StandardMaterial3D.new()
		_puff.albedo_texture = t
		_puff.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_puff.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_puff.vertex_color_use_as_albedo = true
		_puff.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_puff.billboard_keep_scale = true
	var p := CPUParticles3D.new()
	p.amount = 22
	p.mesh = _quad(_puff, 1.0)
	p.local_coords = false
	p.emitting = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.3
	p.direction = Vector3.UP
	p.spread = 18.0
	p.gravity = Vector3(0.4, 1.2, 0.0)
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 2.0
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.45))
	grow.add_point(Vector2(1, 1.0))
	p.scale_amount_curve = grow
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


func _spark(at: Vector3, hit: float) -> void:
	if hit < 4.0:
		return
	if _sparks == null:
		if _glint == null:
			_glint = StandardMaterial3D.new()
			_glint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_glint.albedo_color = Color(1.0, 0.78, 0.3)
			_glint.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
			_glint.billboard_keep_scale = true
		_sparks = CPUParticles3D.new()
		_sparks.amount = 16
		_sparks.one_shot = true
		_sparks.emitting = false
		_sparks.explosiveness = 0.95
		_sparks.lifetime = 0.5
		_sparks.local_coords = false
		_sparks.mesh = _quad(_glint, 0.07)
		_sparks.direction = Vector3.UP
		_sparks.spread = 75.0
		_sparks.initial_velocity_min = 3.0
		_sparks.initial_velocity_max = 8.0
		_sparks.gravity = Vector3(0, -14.0, 0)
		_sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_sparks.top_level = true
		add_child(_sparks)
	_sparks.global_position = at
	_sparks.reset_physics_interpolation()
	_sparks.restart()


static func _quad(mat: Material, size: float) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = mat
	return q
