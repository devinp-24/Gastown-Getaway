class_name StreetProps
extends Node3D
## Street furniture you can drive through: lamp posts, newspaper boxes, mailboxes, bins,
## hydrants, parking meters and signs. Any car knocks them flying; they cost it a little
## speed and never any damage. Everything is put back when a race starts, or once you've
## been gone a while.
##
## Standing props have no physics at all: cars look them up in a grid. The small ones near
## the camera are drawn with one MultiMesh per kind (gathered as you move, like the
## trees); lamps are vancouver.gd's. Only what has been hit becomes a physics body, from a
## small pool.

const DATA := ["res://map/props.json", "res://map/west_props.json"]
const CELL := 8.0
const STOPS := "res://races/bus_stops.json"
const STOP := 6
const LAMP := 7
## Nothing stands closer than this to a circuit's barriers.
const WALL_ROOM := 1.0
## In the order of props.json, then bus stops and lamps. r: half its width. mass: of the flying body.
## loss: share of its speed a car loses. low: slower than this (m/s) it just stops you.
## size, mid: the body's box and the height of its middle.
const KINDS := [
	{"name": "news", "r": 0.26, "loss": 0.012, "low": 1.5, "size": Vector3(0.48, 1.05, 0.42), "mid": 0.55},
	{"name": "mail", "r": 0.3, "loss": 0.03, "low": 2.5, "size": Vector3(0.52, 1.25, 0.56), "mid": 0.65},
	{"name": "bin", "r": 0.3, "loss": 0.015, "low": 1.5, "size": Vector3(0.58, 1.0, 0.58), "mid": 0.5},
	{"name": "hydrant", "r": 0.2, "loss": 0.035, "low": 3.0, "size": Vector3(0.36, 0.75, 0.36), "mid": 0.38},
	{"name": "meter", "r": 0.1, "loss": 0.01, "low": 1.5, "size": Vector3(0.2, 1.4, 0.16), "mid": 0.75},
	{"name": "sign", "r": 0.1, "loss": 0.012, "low": 1.5, "size": Vector3(0.45, 2.4, 0.1), "mid": 1.3},
	{"name": "bus stop", "r": 0.1, "loss": 0.0, "low": 1.5, "size": Vector3(0.5, 2.9, 0.1), "mid": 1.5},
	{"name": "lamp", "r": 0.16, "loss": 0.05, "low": 4.0, "size": Vector3(0.24, 7.0, 0.24), "mid": 3.5},
]
const BOXES := [Color(0.95, 0.78, 0.1), Color(0.1, 0.32, 0.75), Color(0.8, 0.12, 0.12), Color(0.12, 0.5, 0.25), Color(0.95, 0.45, 0.1)]

## Small props are drawn within this distance of the camera.
@export var draw_distance := 130.0
@export var pool := 28
## The most speed one prop can take off a car (m/s): under what counts as a crash.
@export var most_loss := 2.2
## Put back this many seconds after being knocked over, once you're far enough away.
@export var back_after := 75.0
@export var back_beyond := 220.0

var city: Node
var player: Node3D
var traffic: Traffic
var sfx: Node
var camera: Camera3D
## For tests.
var knocked := 0

var _kind := PackedByteArray()
var _at := PackedVector3Array()
var _yaw := PackedFloat32Array()
var _colour := PackedByteArray()
var _down := PackedByteArray()
var _grid := {}  # Vector2i -> PackedInt32Array
var _first_lamp := 0
var _fallen: Array = []  # [index, time]
var _cleared := PackedInt32Array()
var _meshes: Array[Mesh] = []
var _near: Array[MultiMesh] = []
var _big := {}  # Vector2i of 50 m -> PackedInt32Array of small props
var _centre := Vector3(1e9, 0, 1e9)
var _stale := false
var _bodies: Array[RigidBody3D] = []
var _next := 0
var _clock := 0.0
var _tick := 0.0
var _paper: CPUParticles3D
var _fountain: CPUParticles3D
var _fountain_off := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 12
	for path: String in DATA:
		var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		for p: Array in d["props"]:
			_add(int(p[0]), Vector3(p[1], 0.0, p[2]), p[3], int(p[4]))
	for s: Array in (JSON.parse_string(FileAccess.get_file_as_string(STOPS)) as Dictionary)["stops"]:
		if s.size() > 3:
			_add(STOP, Vector3(s[3], 0.0, s[4]), s[5], 0)
	_first_lamp = _kind.size()
	for l: Array in city._data.get("lamps", []):
		_add(LAMP, Vector3(l[0], float(l[3]) if l.size() > 3 else 0.0, l[1]), l[2], 0)
	_down.resize(_kind.size())
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.6
	for k in LAMP:
		var m := _mesh(k)
		m.surface_set_material(0, mat)
		_meshes.append(m)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = m
		_near.append(mm)
		var mi := MultiMeshInstance3D.new()
		mi.name = String(KINDS[k]["name"]).capitalize()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mi.custom_aabb = Vancouver.EVERYWHERE
		add_child(mi)
	_meshes.append(city.lamp_mesh)
	for i in pool:
		_bodies.append(_new_body(i))
	_paper = _papers()
	_fountain = _water()


func _add(kind: int, at: Vector3, yaw: float, colour: int) -> void:
	var i := _kind.size()
	_kind.append(kind)
	_at.append(at)
	_yaw.append(yaw)
	_colour.append(colour)
	_put(_grid, Vector2i(floori(at.x / CELL), floori(at.z / CELL)), i)
	if kind != LAMP:
		_put(_big, Vector2i(floori(at.x / 50.0), floori(at.z / 50.0)), i)


static func _put(grid: Dictionary, cell: Vector2i, i: int) -> void:
	var a: PackedInt32Array = grid.get(cell, PackedInt32Array())
	a.append(i)
	grid[cell] = a


## Draws specks of everything a knock can show for a few frames, so the graphics driver has
## its shaders ready (see CarDamage.warm_up).
func warm_up(on: Node3D) -> void:
	var specks: Array[MeshInstance3D] = []
	for how: Array in [[_paper.mesh, null], [_fountain.mesh, null], [_meshes[0], _tinted(0)], [_meshes[1], null], [_meshes[LAMP], null]]:
		var mi := MeshInstance3D.new()
		mi.mesh = how[0]
		mi.material_override = how[1]
		mi.scale = Vector3.ONE * 0.004
		mi.position.y = 1.0
		on.add_child(mi)
		specks.append(mi)
	for i in 12:
		await get_tree().process_frame
	for mi in specks:
		if is_instance_valid(mi):
			mi.queue_free()


## Everything standing again.
func reset() -> void:
	for f: Array in _fallen:
		_stand(f[0])
	_fallen.clear()
	for b in _bodies:
		_put_away(b)
	_fountain.emitting = false
	_stale = true


## A circuit's barriers go up: takes away whatever they'd touch, or what a car leaning on
## one could reach. (Lamps are still drawn, the night circuits need them, but nothing hits
## them.) `walls`: closed rings of [x, y, z].
func clear_beside(walls: Array) -> void:
	reset()
	for w: Array in walls:
		for n in w.size():
			var a := Vector2(w[n][0], w[n][2])
			var b := Vector2(w[(n + 1) % w.size()][0], w[(n + 1) % w.size()][2])
			var low := a.min(b) - Vector2.ONE * WALL_ROOM
			var high := a.max(b) + Vector2.ONE * WALL_ROOM
			for cx in range(floori(low.x / CELL), floori(high.x / CELL) + 1):
				for cz in range(floori(low.y / CELL), floori(high.y / CELL) + 1):
					for i: int in _grid.get(Vector2i(cx, cz), PackedInt32Array()):
						var p := Vector2(_at[i].x, _at[i].z)
						if _down[i] or absf(_at[i].y - float(w[n][1])) > 4.0 or p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) > WALL_ROOM:
							continue
						_down[i] = 1
						_cleared.append(i)
	_stale = true


func put_back() -> void:
	for i in _cleared:
		_stand(i)
	_cleared.clear()


func _stand(i: int) -> void:
	_down[i] = 0
	if i >= _first_lamp:
		city.show_lamp(i - _first_lamp, true)
	else:
		_stale = true


# --- Hitting them ------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_clock += delta
	if player:
		_check(player)
	for c: Node3D in traffic.racers:
		_check(c)
	for c: Node3D in traffic.cops:
		_check(c)
	_tick -= delta
	if _tick <= 0.0:
		_tick = 1.0
		_tidy()


func _check(car: Node3D) -> void:
	var v: Vector3 = car.ball.linear_velocity
	var speed := Vector2(v.x, v.z).length()
	if speed < 0.5:
		return
	var p: Vector3 = car.ball.global_position
	var f: Vector3 = car.forward()
	var half_l: float = car.half_length()
	var half_w: float = car.stats.body_size.x * 0.5
	var reach := half_l + 0.4
	for cx in range(floori((p.x - reach) / CELL), floori((p.x + reach) / CELL) + 1):
		for cz in range(floori((p.z - reach) / CELL), floori((p.z + reach) / CELL) + 1):
			var cell := Vector2i(cx, cz)
			if not _grid.has(cell):
				continue
			for i: int in _grid[cell]:
				if _down[i]:
					continue
				var d := _at[i] - p
				var along := d.x * f.x + d.z * f.z
				var side := d.z * f.x - d.x * f.z
				var r: float = KINDS[_kind[i]]["r"]
				if absf(along) < half_l + r and absf(side) < half_w + r and absf(d.y) < 2.2:
					_hit(i, car, v, speed, d)


func _hit(i: int, car: Node3D, v: Vector3, speed: float, d: Vector3) -> void:
	var k: Dictionary = KINDS[_kind[i]]
	d.y = 0.0
	var towards := v.dot(d.normalized())
	if towards < 0.2:
		return  # moving away from it, or it's beside us
	if speed < k["low"]:
		# Too slow to break it: it stops you.
		car.ball.linear_velocity -= d.normalized() * towards
		return
	_down[i] = 1
	knocked += 1
	_fallen.append([i, _clock])
	car.ball.linear_velocity -= Vector3(v.x, 0.0, v.z) / speed * minf(speed * float(k["loss"]), most_loss)
	if i >= _first_lamp:
		city.show_lamp(i - _first_lamp, false)
	else:
		_stale = true
	_throw(i, v, d, car)


## Swaps a standing prop for a tumbling one.
func _throw(i: int, v: Vector3, d: Vector3, car: Node3D) -> void:
	var kind := _kind[i]
	var k: Dictionary = KINDS[kind]
	var far := camera.global_position.distance_to(_at[i]) if camera else 0.0
	if far > 160.0:
		return  # nobody would see it
	var b := _bodies[_next]
	_next = (_next + 1) % _bodies.size()
	var mi := b.get_child(1) as MeshInstance3D
	mi.mesh = _meshes[kind]
	mi.position = Vector3(0, -float(k["mid"]), 0)
	mi.material_override = _tinted(_colour[i]) if kind == 0 else null
	((b.get_child(0) as CollisionShape3D).shape as BoxShape3D).size = k["size"]
	b.global_transform = Transform3D(Basis(Vector3.UP, _yaw[i]), _at[i] + Vector3.UP * (float(k["mid"]) + 0.05))
	b.process_mode = Node.PROCESS_MODE_INHERIT
	b.visible = true
	b.freeze = false
	b.sleeping = false
	var flat := Vector3(v.x, 0.0, v.z)
	var out := (d.normalized() * 0.35 + flat.normalized()).normalized()
	var right := Vector3.UP.cross(out)
	if kind == LAMP:
		# Hit at the foot: the foot goes, the top comes down over the car.
		b.linear_velocity = out * flat.length() * 0.42 + Vector3.UP * 1.5
		b.angular_velocity = -right * clampf(flat.length() * 0.11, 0.8, 3.2) + Vector3.UP * _rng.randf_range(-0.8, 0.8)
	else:
		b.linear_velocity = out * flat.length() * _rng.randf_range(0.7, 1.05) + Vector3.UP * clampf(flat.length() * 0.2, 1.0, 6.5)
		b.angular_velocity = right * _rng.randf_range(3.0, 9.0) + Vector3(_rng.randf_range(-4, 4), _rng.randf_range(-6, 6), _rng.randf_range(-4, 4))
	b.reset_physics_interpolation()
	mi.reset_physics_interpolation()
	if sfx and far < 90.0:
		sfx.clatter(kind, clampf(flat.length() / 25.0, 0.25, 1.0) * clampf(1.2 - far / 90.0, 0.0, 1.0))
	if car == player and camera:
		camera.shake(2.0 + (6.0 if kind == LAMP else 3.0))
	if kind == 0:
		_paper.global_position = _at[i] + Vector3.UP * 0.9
		_paper.direction = (out + Vector3.UP * 0.9).normalized()
		_paper.initial_velocity_max = clampf(flat.length() * 0.6, 4.0, 16.0)
		_paper.initial_velocity_min = _paper.initial_velocity_max * 0.35
		_paper.restart()
	elif kind == 3:
		_fountain.global_position = _at[i] + Vector3.UP * 0.35
		_fountain.restart()
		_fountain.emitting = true
		_fountain_off = _clock + 9.0


func _tidy() -> void:
	if _clock > _fountain_off:
		_fountain.emitting = false
	var p: Vector3 = player.ball.global_position if player else Vector3.ZERO
	for b in _bodies:
		if b.visible and (b.global_position.distance_to(p) > 170.0 or b.global_position.y < -30.0):
			_put_away(b)
	while not _fallen.is_empty():
		var f: Array = _fallen[0]
		if _clock - float(f[1]) < back_after or _at[f[0]].distance_to(p) < back_beyond:
			break
		_stand(f[0])
		_fallen.pop_front()


func _new_body(i: int) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.name = "Loose%d" % i
	b.collision_layer = 0
	b.collision_mask = 1
	b.mass = 20.0
	b.linear_damp = 0.25
	b.angular_damp = 0.6
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.25
	pm.friction = 0.7
	b.physics_material_override = pm
	var cs := CollisionShape3D.new()
	cs.shape = BoxShape3D.new()
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	b.add_child(mi)
	add_child(b)
	_put_away(b)
	return b


func _put_away(b: RigidBody3D) -> void:
	b.freeze = true
	b.visible = false
	b.process_mode = Node.PROCESS_MODE_DISABLED


# --- Drawing -------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var at := cam.global_position
	at.y = 0.0
	if _stale or at.distance_to(_centre) > 12.0:
		_gather(at)


func _gather(at: Vector3) -> void:
	_centre = at
	_stale = false
	var reach := draw_distance + 12.0
	var bufs: Array[PackedFloat32Array] = []
	for k in LAMP:
		bufs.append(PackedFloat32Array())
	for cx in range(floori((at.x - reach) / 50.0), floori((at.x + reach) / 50.0) + 1):
		for cz in range(floori((at.z - reach) / 50.0), floori((at.z + reach) / 50.0) + 1):
			var cell := Vector2i(cx, cz)
			if not _big.has(cell):
				continue
			for i: int in _big[cell]:
				if _down[i] or _at[i].distance_squared_to(at) > reach * reach:
					continue
				var c := cos(_yaw[i])
				var s := sin(_yaw[i])
				var p := _at[i]
				var col: Color = BOXES[_colour[i]] if _kind[i] == 0 else Color.WHITE
				bufs[_kind[i]].append_array([c, 0, s, p.x, 0, 1, 0, p.y, -s, 0, c, p.z, col.r, col.g, col.b, 1.0])
	for k in LAMP:
		_near[k].instance_count = bufs[k].size() / 16
		if not bufs[k].is_empty():
			_near[k].buffer = bufs[k]


var _tints := {}


func _tinted(colour: int) -> StandardMaterial3D:
	if not _tints.has(colour):
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.albedo_color = BOXES[colour]
		m.vertex_color_is_srgb = true
		m.roughness = 0.6
		_tints[colour] = m
	return _tints[colour]


## Each kind as one surface, coloured per vertex.
func _mesh(kind: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dark := Color(0.13, 0.13, 0.14)
	var steel := Color(0.5, 0.52, 0.54)
	match kind:
		0:
			for x: float in [-0.18, 0.18]:
				_box(st, Vector3(0.05, 0.28, 0.34), Vector3(x, 0.14, 0), dark)
			_box(st, Vector3(0.48, 0.78, 0.42), Vector3(0, 0.66, 0), Color.WHITE)
			_box(st, Vector3(0.38, 0.34, 0.03), Vector3(0, 0.78, -0.21), dark)
			_box(st, Vector3(0.34, 0.26, 0.02), Vector3(0, 0.76, -0.225), Color(0.85, 0.85, 0.82))
			_box(st, Vector3(0.4, 0.1, 0.03), Vector3(0, 0.5, -0.21), Color(0.92, 0.92, 0.9))
		1:
			var red := Color(0.72, 0.07, 0.09)
			for x: float in [-0.2, 0.2]:
				_box(st, Vector3(0.07, 0.22, 0.4), Vector3(x, 0.11, 0), dark)
			_box(st, Vector3(0.52, 0.8, 0.54), Vector3(0, 0.6, 0), red)
			_tube(st, 0.27, 0.52, Transform3D(Basis(Vector3(0, 0, 1), PI * 0.5), Vector3(0, 1.0, 0)), red, 10)
			_box(st, Vector3(0.36, 0.05, 0.03), Vector3(0, 1.0, -0.26), dark)
			_box(st, Vector3(0.3, 0.16, 0.02), Vector3(0, 0.72, -0.275), Color(0.95, 0.95, 0.95))
		2:
			_tube(st, 0.28, 0.85, Transform3D(Basis(), Vector3(0, 0.45, 0)), Color(0.16, 0.24, 0.2), 10)
			_tube(st, 0.31, 0.1, Transform3D(Basis(), Vector3(0, 0.92, 0)), dark, 10)
			_box(st, Vector3(0.26, 0.2, 0.02), Vector3(0, 0.6, -0.28), Color(0.3, 0.55, 0.85))
		3:
			var paint := Color(0.75, 0.13, 0.1)
			_tube(st, 0.17, 0.08, Transform3D(Basis(), Vector3(0, 0.04, 0)), paint, 8)
			_tube(st, 0.12, 0.5, Transform3D(Basis(), Vector3(0, 0.32, 0)), paint, 8)
			_tube(st, 0.14, 0.14, Transform3D(Basis(), Vector3(0, 0.62, 0)), Color(0.9, 0.75, 0.15), 8)
			_tube(st, 0.07, 0.36, Transform3D(Basis(Vector3(0, 0, 1), PI * 0.5), Vector3(0, 0.45, 0)), Color(0.9, 0.75, 0.15), 6)
		4:
			_tube(st, 0.035, 1.1, Transform3D(Basis(), Vector3(0, 0.55, 0)), steel, 6)
			_box(st, Vector3(0.19, 0.32, 0.14), Vector3(0, 1.25, 0), Color(0.3, 0.32, 0.35))
			_box(st, Vector3(0.13, 0.1, 0.02), Vector3(0, 1.32, 0.075), Color(0.7, 0.8, 0.7))
		5:
			_tube(st, 0.035, 2.45, Transform3D(Basis(), Vector3(0, 1.22, 0)), steel, 6)
			_box(st, Vector3(0.44, 0.6, 0.03), Vector3(0, 2.1, -0.04), Color(0.95, 0.95, 0.95))
			_box(st, Vector3(0.3, 0.3, 0.02), Vector3(0, 2.18, -0.06), Color(0.1, 0.45, 0.25))
		STOP:
			_tube(st, 0.04, 2.9, Transform3D(Basis(), Vector3(0, 1.45, 0)), steel, 6)
			_box(st, Vector3(0.5, 0.7, 0.04), Vector3(0, 2.5, 0), Color(0.05, 0.2, 0.5))
			for z: float in [-0.025, 0.025]:  # a little white bus on both faces
				_box(st, Vector3(0.34, 0.2, 0.012), Vector3(0, 2.62, z), Color(0.95, 0.95, 0.95))
				_box(st, Vector3(0.28, 0.07, 0.022), Vector3(0, 2.65, z), Color(0.05, 0.2, 0.5))
				_box(st, Vector3(0.4, 0.09, 0.012), Vector3(0, 2.28, z), Color(1.0, 0.8, 0.12))
	var m := ArrayMesh.new()
	st.commit(m)
	return m


func _box(st: SurfaceTool, size: Vector3, at: Vector3, c: Color) -> void:
	var b := BoxMesh.new()
	b.size = size
	city._append_coloured(st, b, Transform3D(Basis(), at), c)


func _tube(st: SurfaceTool, r: float, h: float, xf: Transform3D, c: Color, sides: int) -> void:
	var t := CylinderMesh.new()
	t.top_radius = r
	t.bottom_radius = r
	t.height = h
	t.radial_segments = sides
	t.rings = 1
	city._append_coloured(st, t, xf, c)


## A newspaper box's contents, all over the street.
func _papers() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.3, 0.38)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.86, 0.85, 0.8)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 1.0
	q.material = m
	p.mesh = q
	p.amount = 18
	p.lifetime = 2.6
	p.one_shot = true
	p.explosiveness = 0.92
	p.emitting = false
	p.local_coords = false
	p.spread = 38.0
	p.gravity = Vector3(0, -3.4, 0)
	p.damping_min = 2.0
	p.damping_max = 5.0
	p.angular_velocity_min = -420.0
	p.angular_velocity_max = 420.0
	p.particle_flag_rotate_y = true
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


## A broken hydrant.
func _water() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.5, 0.5)
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 1, 1, 0.9), Color(1, 1, 1, 0)])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 32
	t.height = 32
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	var m := StandardMaterial3D.new()
	m.albedo_texture = t
	m.albedo_color = Color(0.82, 0.9, 1.0, 0.6)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	q.material = m
	p.mesh = q
	p.amount = 60
	p.lifetime = 1.7
	p.emitting = false
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 7.0
	p.initial_velocity_min = 8.5
	p.initial_velocity_max = 11.0
	p.gravity = Vector3(0, -11.0, 0)
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.6
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p
