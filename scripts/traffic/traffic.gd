class_name Traffic
extends Node3D
## City traffic. A bubble of cars around the player drives the real street network
## (scripts/traffic/road_net.gd): keeping to their lane, slowing for corners, keeping a
## gap, stopping for red lights and stop signs, taking turns at junctions, and waiting
## (and honking) when you block them. Hit one and it becomes a physics wreck that
## tumbles and can knock into others, like the original.
##
## Drawing: one MultiMesh per car model and material (a few draw calls for all of them),
## and plain boxes beyond `far_lod` metres. Each car has a frozen kinematic RigidBody3D
## for collisions, set free when it's hit.

const LAYER := 8
const CAR_SCRIPT := preload("res://scripts/car.gd")
## Kinds of traffic: car settings, how common, repaint with traffic colours, main roads only.
const KINDS := [
	["res://cars/traffic/kerrisdale.tres", 0.27, true, false],
	["res://cars/traffic/lonsdale.tres", 0.23, true, false],
	["res://cars/traffic/fraser.tres", 0.21, true, false],
	["res://cars/traffic/capilano.tres", 0.11, true, false],
	["res://cars/traffic/taxi.tres", 0.1, false, false],
	["res://cars/metro_bus.tres", 0.08, false, true],
	["res://cars/cruiser.tres", 0.0, false, false],
]
## The police car's place in that list: `patrols` says how many, not chance.
const POLICE := 6
const BUS := 5
## How often a bus is what comes along on a street with bus stops, when they're serving them.
const BUS_STREET := 0.28
## Everyday car colours: mostly white, black, silver and grey.
const PAINTS := [
	[Color(0.92, 0.92, 0.9), 22], [Color(0.05, 0.05, 0.06), 20], [Color(0.62, 0.64, 0.67), 17],
	[Color(0.35, 0.36, 0.38), 14], [Color(0.1, 0.22, 0.5), 8], [Color(0.6, 0.06, 0.06), 8],
	[Color(0.12, 0.3, 0.18), 4], [Color(0.85, 0.55, 0.15), 3], [Color(0.45, 0.6, 0.75), 4],
]
const ACCEL := 2.6
const BRAKE := 5.0
## Cars wait with their nose at the stop line, which is painted 4 m before the end of the
## lane (tools/build_city.py STOP_LINE_BACK), so their middle is about 6.5 m back.
const STOP_BACK := 6.5
const HARD_BRAKE := 9.0

## Most cars at once (at full density in a busy area).
@export var max_cars := 90
## The "Heavy" setting on the Races screen.
const MAX_DENSITY := 1.4
@export var spawn_min := 120.0
@export var spawn_max := 250.0
@export var despawn_distance := 310.0
## Cars further than this from the player think every few frames (they're small on
## screen), which keeps a busy city cheap.
@export var lod_ai := 150.0
## Beyond this, cars are drawn as simple boxes.
@export var far_lod := 140.0
## Seconds a light stays green for each direction.
@export var green_time := 13.0

## Turning left, a car gives way to anyone this many seconds from the junction, but after
## waiting `give_way_most` seconds it goes in the first gap between cars already crossing.
@export var give_way_time := 2.6
@export var give_way_most := 5.0
## A car waits to enter a junction until there's this much clear road (m) beyond it, but
## not longer than `exit_wait_most` seconds.
@export var exit_room := 11.0
@export var exit_wait_most := 15.0

## 0 = no traffic, 1 = normal, 1.5 = heavy. Set from the Races screen.
var density := 1.0
## Fewer cars at night.
var night := false
var player: Node3D  # the player's car (scripts/car.gd)
var camera: Camera3D
## Other racing cars (scripts/racer.gd's): traffic brakes for them and gets hit by them.
var racers: Array = []
## Police cars in a chase (scripts/police.gd's), likewise.
var cops: Array = []
## Police cars on patrol to keep around the player.
var patrols := 0
## Says whether the buses pull in at their stops. (Not in races: they stay as they were tuned.)
var stops_wanted: Callable
var stops_on := false
## For tests: times a bus has pulled in.
var calls := 0
## Called with (TrafficCar, car that hit it) when a patrol is hit; true if it's dealt with.
var on_patrol_hit: Callable
## Called with the car that knocked one of ours flying.
var on_crash: Callable
var net := RoadNet.new()
var cars: Array = []  # TrafficCar
var clock := 0.0

var _kinds: Array = []  # Dictionary per kind
var _mmis := {}  # MultiMesh -> its MultiMeshInstance3D
## For tests: car models drawn last frame (near, far boxes).
var drawn_near := 0
var drawn_far := 0
var _claims := {}  # junction -> Array of cars crossing it
var _groups := {}  # approach (edge * 2 + dir side) -> light group 0/1
var _axis := {}  # junction -> main axis angle
var _near_edges: Array = []
var _near_len := 0.0
var _stops := {}  # edge * 2 + (1 for dir 1) -> metres along of each bus stop, in order
var _area_centre := Vector3(1e9, 0, 1e9)
var _tick := 0.0
var _scan := 0.0
var _horns: Array[AudioStreamPlayer3D] = []
var _horn_wav: AudioStreamWAV
var _rng := RandomNumberGenerator.new()
var _paint_total := 0
## For tests: red lights run, horns honked, and time spent driving the traffic.
var red_runs := 0
var honks := 0
var busy_usec := 0
var busy_frames := 0


class TrafficCar:
	var kind := 0
	var slot := 0
	var colour := Color.WHITE
	var edge := 0
	var dir := 1
	var lane := 0
	var s := 0.0
	var speed := 0.0
	var factor := 1.0
	var turning := false
	var bez := PackedVector3Array()
	var bez_len := 1.0
	var t := 0.0
	var next_edge := -1
	var next_dir := 1
	var next_lane := 0
	var pos := Vector3.ZERO
	var fwd := Vector3.FORWARD
	var xf := Transform3D()  # where it's drawn, as of this physics tick
	var prev_xf := Transform3D()  # ...and the tick before, to draw smoothly in between
	var drawn_once := false
	var body: RigidBody3D
	var knocked := false
	var age := 0.0
	var still := 0.0
	var wait := 0.0
	var stop_time := 0.0
	var claim := -1
	var honk_cool := 0.0
	var blocked_by_player := 0.0
	var span := Vector2.ZERO  # usable stretch of the current lane
	var bend := 0.0  # how sharp the coming turn is
	var left := false  # ...and whether it's to the left, across oncoming traffic
	var route := PackedVector3Array()  # points along the coming turn, to see whose way it crosses
	var route_key := -1
	var phase := 0  # which frame a far car thinks on
	var skipped := 0.0  # time since it last thought
	var called := -1.0  # metres along of the bus stop it's just been to on this street
	var dwell := 0.0


func _ready() -> void:
	_rng.seed = 2026
	if not net.load_file("res://map/roads.json", "res://map/west_roads.json"):
		push_error("traffic: map/roads.json missing (run tools/build_city.py)")
		return
	var stops: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://races/bus_stops.json"))
	if int(stops["edges"]) == net.e_from.size():
		for s: Array in stops["stops"]:
			var key := int(s[0]) * 2 + (1 if int(s[1]) > 0 else 0)
			if not _stops.has(key):
				_stops[key] = []
			(_stops[key] as Array).append(float(s[2]))
		for key in _stops:
			(_stops[key] as Array).sort()
	else:
		push_error("races/bus_stops.json was made for another map: run tools/make_jobs.py")
	for p in PAINTS:
		_paint_total += int(p[1])
	for k in KINDS:
		_kinds.append(_build_kind(load(k[0]) as CarStats, k[2]))
	_horn_wav = _make_horn()
	for i in 3:
		var h := AudioStreamPlayer3D.new()
		h.bus = "Effects"
		h.unit_size = 12.0
		h.max_distance = 120.0
		add_child(h)
		_horns.append(h)


# --- Public ----------------------------------------------------------------------

## Clears all traffic and fills the area around the player again (after a teleport).
func reset_around() -> void:
	stops_on = stops_wanted.is_valid() and stops_wanted.call()
	for c in cars.duplicate():
		_remove(c)
	_refresh_area()
	_fill(true)


## After the player is teleported: refill around them if they've gone somewhere new.
func on_player_teleported() -> void:
	if player == null or density <= 0.0:
		return
	if player.ball.global_position.distance_to(_area_centre) > 200.0:
		reset_around()


func active_count() -> int:
	var n := 0
	for c in cars:
		if not (c as TrafficCar).knocked and (c as TrafficCar).kind != POLICE:
			n += 1
	return n


func patrol_count() -> int:
	var n := 0
	for c in cars:
		if not (c as TrafficCar).knocked and (c as TrafficCar).kind == POLICE:
			n += 1
	return n


## Light colour for an approach to a junction: 0 red, 1 amber, 2 green.
func light_state(node: int, group: int) -> int:
	var cycle := (green_time + 4.0) * 2.0
	var t := fmod(clock + float(node * 7919 % 97) * 0.37, cycle)
	if group == 1:
		t = fmod(t + cycle * 0.5, cycle)
	if t < green_time:
		return 2
	if t < green_time + 3.0:
		return 1
	return 0


## Which light group (0 or 1) an approach into a junction belongs to.
func approach_group(edge: int, dir: int) -> int:
	var key := edge * 2 + (1 if dir > 0 else 0)
	if _groups.has(key):
		return _groups[key]
	var node := net.end_node(edge, dir)
	var span := net.lane_span(edge, dir)
	var t := net.tangent_at(edge, span.y if dir > 0 else net.e_len[edge] - span.y, dir)
	var g := 0 if absf(cos(atan2(t.x, t.z) - _junction_axis(node))) >= 0.7071 else 1
	_groups[key] = g
	return g


## Takes away traffic within `radius` of a spot (a starting grid).
func clear_near(p: Vector3, radius: float) -> void:
	for c in cars.duplicate():
		if (c as TrafficCar).pos.distance_to(p) < radius:
			_remove(c)


## Called by a racing car (yours or an opponent's) when it hits one of ours.
## `vel`: its velocity just before.
func on_car_hit(body: Node, vel: Vector3, who: Node3D) -> void:
	if not body.has_meta("traffic_car") or who == null:
		return
	var c: TrafficCar = body.get_meta("traffic_car")
	var mine := c.fwd * c.speed if not c.knocked else c.body.linear_velocity
	if c.kind == POLICE and on_patrol_hit.is_valid() and on_patrol_hit.call(c, who):
		return
	var rel := vel - mine
	var mp: float = who.stats.mass
	var mt: float = _kinds[c.kind]["mass"]
	if rel.length() < 3.0 and not c.knocked:
		c.speed = 0.0  # a nudge: it stops (and honks)
		c.wait = maxf(c.wait, 2.0)
		return
	_knock(c, mine + rel * (2.0 * mp / (mp + mt)) * 0.85)
	# They carry on, slowed by how heavy the other car was.
	who.ball.linear_velocity = vel - rel * (mt / (mp + mt)) * 0.9
	if on_crash.is_valid():
		on_crash.call(who)


# --- Building the car kinds -----------------------------------------------------------

func _build_kind(stats: CarStats, recolour: bool) -> Dictionary:
	var inst: Node3D = stats.model.instantiate()
	var paint := SurfaceTool.new()
	paint.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_paint := false
	var rest := {}  # material name -> [SurfaceTool, Material]
	var box := AABB()
	var first := true
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var xf := _relative(inst, mi)
		var wheel: bool = CAR_SCRIPT._wheel_key(String(mi.name)) != "" or CAR_SCRIPT._wheel_key(String(mi.get_parent().name)) != ""
		var b := xf * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si)
			var nm := mat.resource_name.to_lower() if mat else "trim"
			if nm.begins_with("paint") and not wheel and recolour:
				paint.append_from(mi.mesh, si, xf)
				has_paint = true
			else:
				var key := nm.get_slice(".", 0) + ("_wheel" if wheel and nm.begins_with("paint") else "")
				if not rest.has(key):
					var st := SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					rest[key] = [st, _traffic_material(mat, mi.mesh, si)]
				(rest[key][0] as SurfaceTool).append_from(mi.mesh, si, xf)
	if stats.emergency_lights or stats.door_text != "":
		for bit in CAR_SCRIPT.police_bits(inst, stats):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			st.append_from(bit[0], 0, bit[1])
			rest["bit%d" % rest.size()] = [st, bit[2]]
	inst.free()
	var rest_mesh := ArrayMesh.new()
	for key in rest:
		(rest[key][0] as SurfaceTool).commit(rest_mesh)
		rest_mesh.surface_set_material(rest_mesh.get_surface_count() - 1, rest[key][1])
	var kind := {"box": box, "mass": stats.mass, "colour": stats.body_color, "recolour": recolour,
			"name": stats.display_name}
	var cap := roundi(max_cars * MAX_DENSITY) + 12
	kind["near_rest"] = _multimesh(rest_mesh, false, cap)
	if has_paint:
		var pm := paint.commit()
		CAR_SCRIPT._repaint_surface(pm, 0, Color(1, 1, 1))  # shades of white, tinted per car
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.roughness = 0.4
		mat.metallic_specular = 0.6
		pm.surface_set_material(0, mat)
		kind["near_paint"] = _multimesh(pm, true, cap)
	kind["far"] = _multimesh(_far_mesh(box), true, cap, false)
	kind["free"] = range(cap)
	return kind


func _traffic_material(mat: Material, mesh: Mesh, si: int) -> Material:
	if mat == null:
		return StandardMaterial3D.new()
	var m := mat.duplicate() as StandardMaterial3D
	if m == null:
		return mat
	var nm := m.resource_name.to_lower()
	var vc: bool = CAR_SCRIPT._has_vertex_colours(mesh, si)
	m.vertex_color_use_as_albedo = vc
	if nm.begins_with("lights"):
		if vc and m.albedo_color.v > 0.95 and m.albedo_color.s < 0.05:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		else:
			m.emission_enabled = true
			m.emission = m.emission if m.emission_enabled and m.emission.v > 0.05 else m.albedo_color
			m.emission_energy_multiplier = 1.5
	elif nm.begins_with("paint"):
		m.metallic = 0.0
		m.roughness = clampf(m.roughness, 0.3, 0.5)
	return m


## A plain box car for far away: body and cabin, tinted per car.
func _far_mesh(box: AABB) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var body := BoxMesh.new()
	body.size = Vector3(box.size.x * 0.9, box.size.y * 0.5, box.size.z * 0.97)
	st.append_from(body, 0, Transform3D(Basis(), Vector3(0, box.position.y + box.size.y * 0.3, box.get_center().z)))
	var cab := BoxMesh.new()
	cab.size = Vector3(box.size.x * 0.75, box.size.y * 0.42, box.size.z * 0.5)
	st.append_from(cab, 0, Transform3D(Basis(), Vector3(0, box.position.y + box.size.y * 0.74, box.get_center().z + 0.1)))
	var m := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.6
	m.surface_set_material(0, mat)
	return m


func _multimesh(mesh: Mesh, colours: bool, count: int, shadows := true) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colours
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	# The engine's interpolation blends each instance slot between ticks; slots here get
	# reused for other things, so blending would draw ghosts. Smoothing is done per object.
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	add_child(mmi)
	_mmis[mm] = mmi
	return mm


func _relative(root: Node3D, n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p and p != root:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


# --- Spawning ------------------------------------------------------------------------

func _refresh_area() -> void:
	if player == null:
		return
	_area_centre = player.ball.global_position
	_near_edges = net.edges_near(_area_centre, spawn_max)
	_near_len = 0.0
	for e in _near_edges:
		_near_len += net.e_len[e]


func _target_count() -> int:
	# Busier where there are more streets around (downtown), fewer at night.
	var busy := clampf(_near_len / 8500.0, 0.25, 1.0)
	return roundi(max_cars * density * busy * (0.6 if night else 1.0))


func _fill(anywhere: bool) -> void:
	var want := _target_count() - active_count()
	var tries := 0
	while want > 0 and tries < want * 12 + 20:
		tries += 1
		if _try_spawn(anywhere):
			want -= 1
	want = patrols - patrol_count()
	tries = 0
	while want > 0 and tries < 40:
		tries += 1
		if _try_spawn(anywhere, POLICE):
			want -= 1


func _try_spawn(anywhere: bool, which := -1) -> bool:
	if _near_edges.is_empty():
		return false
	var e: int = _near_edges[_rng.randi() % _near_edges.size()]
	var dirs: Array[int] = []
	if net.lanes(e, 1) > 0 and net.e_oneway[e] != -1:
		dirs.append(1)
	if net.lanes(e, -1) > 0 and net.e_oneway[e] != 1:
		dirs.append(-1)
	if dirs.is_empty():
		return false
	var dir: int = dirs[_rng.randi() % dirs.size()]
	var span := net.lane_span(e, dir)
	if span.y - span.x < 6.0:
		return false
	var lane := _rng.randi() % net.lanes(e, dir)
	var s := _rng.randf_range(span.x, span.y - 3.0)
	var p := net.lane_point(e, dir, lane, s)
	var d := p.distance_to(player.ball.global_position)
	if d > spawn_max or d < (35.0 if anywhere else spawn_min):
		return false
	if not anywhere and camera and d < 200.0 and camera.is_position_in_frustum(p):
		return false  # don't pop into view
	for r in racers + cops:
		if (r as Node3D).ball.global_position.distance_to(p) < 45.0:
			return false
	for c in cars:
		if (c as TrafficCar).pos.distance_to(p) < 18.0:
			return false
	var kind := which if which >= 0 else _pick_kind(e)
	if kind < 0:
		return false
	if stops_on and kind == BUS and lane != net.lanes(e, dir) - 1:
		lane = net.lanes(e, dir) - 1  # by the kerb
		p = net.lane_point(e, dir, lane, s)
		for o in cars:
			if (o as TrafficCar).pos.distance_to(p) < 18.0:
				return false
	var c := TrafficCar.new()
	c.kind = kind
	c.edge = e
	c.dir = dir
	c.lane = lane
	c.s = s
	c.factor = _rng.randf_range(0.82, 1.08)
	c.speed = net.speed_limit(e) * c.factor * 0.8
	c.colour = _pick_paint() if _kinds[kind]["recolour"] else (_kinds[kind]["colour"] as Color)
	var free: Array = _kinds[kind]["free"]
	if free.is_empty():
		return false
	c.slot = free.pop_back()
	c.span = span
	c.phase = _rng.randi() % 4
	c.body = _make_body(c)
	cars.append(c)
	_place(c)
	return true


func _pick_kind(edge: int) -> int:
	var major := net.e_type[edge] in ["trunk", "primary", "secondary"]
	if stops_on and (_stops.has(edge * 2) or _stops.has(edge * 2 + 1)) and _fits(BUS, edge) and _rng.randf() < BUS_STREET:
		return BUS
	var r := _rng.randf()
	for i in KINDS.size():
		r -= float(KINDS[i][1])
		if r <= 0.0:
			if KINDS[i][3] and (not major or not _fits(i, edge)):
				return 0
			return i
	return 0


## Whether this kind of vehicle fits under whatever crosses over a street.
func _fits(kind: int, edge: int) -> bool:
	return net.e_room[edge] > (_kinds[kind]["box"] as AABB).size.y + 0.3


func _pick_paint() -> Color:
	var r := _rng.randi() % _paint_total
	for p in PAINTS:
		r -= int(p[1])
		if r < 0:
			return p[0]
	return Color.WHITE


func _make_body(c: TrafficCar) -> RigidBody3D:
	var k: Dictionary = _kinds[c.kind]
	var box: AABB = k["box"]
	var b := RigidBody3D.new()
	b.collision_layer = LAYER
	b.collision_mask = 1 | 2 | LAYER
	b.mass = k["mass"]
	b.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	b.freeze = true
	b.gravity_scale = 1.6
	b.linear_damp = 0.2
	b.angular_damp = 0.8
	b.continuous_cd = true
	b.contact_monitor = true
	b.max_contacts_reported = 4
	var pm := PhysicsMaterial.new()
	pm.friction = 0.9
	pm.bounce = 0.15
	b.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(box.size.x * 0.88, box.size.y * 0.8, box.size.z * 0.95)
	cs.shape = shape
	cs.position = Vector3(0, box.position.y + box.size.y * 0.5, box.get_center().z)
	b.add_child(cs)
	b.set_meta("traffic_car", c)
	b.body_entered.connect(_on_wreck_contact.bind(c))
	add_child(b)
	return b


func _remove(c: TrafficCar) -> void:
	_release(c)
	var k: Dictionary = _kinds[c.kind]
	(k["free"] as Array).append(c.slot)
	if is_instance_valid(c.body):
		c.body.queue_free()
	cars.erase(c)


# --- Driving -------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if player == null or net.e_len.is_empty():
		return
	clock += delta
	_tick -= delta
	_scan -= delta
	if _scan <= 0.0:
		_scan = 2.0
		stops_on = stops_wanted.is_valid() and stops_wanted.call()
		_refresh_area()
	if _tick <= 0.0:
		_tick = 0.5
		_housekeeping()
		_fill(false)
	var started := Time.get_ticks_usec()
	var ppos: Vector3 = player.ball.global_position
	var pvel: Vector3 = player.ball.linear_velocity
	var frame := Engine.get_physics_frames() % 4
	_survey_lanes()
	for c in cars:
		(c as TrafficCar).prev_xf = (c as TrafficCar).xf
	for c in cars:
		var car := c as TrafficCar
		car.age += delta
		if car.knocked:
			_follow_body(car, delta)
			continue
		car.skipped += delta
		var far := car.pos.distance_squared_to(ppos) > lod_ai * lod_ai
		if far and car.phase != frame:
			continue
		_drive(car, car.skipped, ppos, pvel)
		_place(car)
		car.skipped = 0.0
	busy_usec += Time.get_ticks_usec() - started
	busy_frames += 1


## Once a tick: how many cars are in (or turning into) each lane, and where the last one is.
## Cars about to turn look their lane up here instead of searching through everyone.
var _lane_cars := PackedInt32Array()
var _lane_tail := PackedFloat32Array()  # distance along the lane
var _lane_tail_speed := PackedFloat32Array()
var _lanes_used := PackedInt32Array()


static func _lane_key(edge: int, dir: int, lane: int) -> int:
	return (edge * 2 + (1 if dir > 0 else 0)) * 8 + mini(lane, 7)


func _survey_lanes() -> void:
	if _lane_cars.is_empty():
		_lane_cars.resize(net.e_len.size() * 16)
		_lane_tail.resize(_lane_cars.size())
		_lane_tail_speed.resize(_lane_cars.size())
	for k in _lanes_used:
		_lane_cars[k] = 0
	_lanes_used.clear()
	for u in cars:
		var c := u as TrafficCar
		if c.knocked:
			continue
		var k := _lane_key(c.next_edge, c.next_dir, c.next_lane) if c.turning else _lane_key(c.edge, c.dir, c.lane)
		if _lane_cars[k] == 0:
			_lanes_used.append(k)
			_lane_tail[k] = INF
			_lane_tail_speed[k] = INF
		_lane_cars[k] += 1
		if not c.turning and c.s < _lane_tail[k]:
			_lane_tail[k] = c.s
			_lane_tail_speed[k] = c.speed


func _drive(c: TrafficCar, delta: float, ppos: Vector3, pvel: Vector3) -> void:
	var limit := net.speed_limit(c.edge if not c.turning else c.next_edge) * c.factor * Weather.traffic
	var want := limit
	var span := c.span
	var to_end := span.y - c.s if not c.turning else 0.0
	if not c.turning:
		if c.next_edge < 0 and to_end < 70.0:
			_choose_next(c)
			if c.next_edge >= 0:
				c.bend = _bend(c)
		if c.next_edge >= 0:
			# Slow for the corner, and stop at the line if we may not go.
			var corner := lerpf(limit, 5.5, clampf(c.bend / (PI * 0.5), 0.0, 1.0))
			want = minf(want, sqrt(corner * corner + 2.0 * BRAKE * maxf(to_end, 0.0)))
			# Where to wait: behind the painted stop line at lights and stop signs.
			var end := net.end_node(c.edge, c.dir)
			var hold := STOP_BACK if net.is_junction(end) \
					and net.node_flags[end] & (RoadNet.FLAG_LIGHTS | RoadNet.FLAG_STOP) else 0.5
			hold = minf(hold, maxf(span.y - span.x - 1.0, 0.5))
			if not _may_enter(c, to_end - hold + 0.5):
				want = minf(want, sqrt(2.0 * BRAKE * maxf(to_end - hold, 0.0)))
				if to_end - hold < 2.5 and c.speed < 0.8:
					c.stop_time += delta
			elif to_end < 1.0:
				c.stop_time = 0.0
		elif to_end < 25.0:
			want = minf(want, sqrt(2.0 * BRAKE * maxf(to_end - 1.0, 0.0)))  # dead end
		if stops_on and c.kind == BUS:
			want = minf(want, _call_at_stops(c, delta))
	# Keep a gap to whatever is ahead: cars, wrecks, the player.
	var gap := _gap_ahead(c, ppos)
	if gap < INF:
		want = minf(want, sqrt(2.0 * BRAKE * maxf(gap - 7.5, 0.0)))
	var blocked_by_you := _player_ahead(c, ppos, pvel)
	if blocked_by_you < INF:
		want = minf(want, sqrt(2.0 * BRAKE * maxf(blocked_by_you - 9.5, 0.0)))
	for r in racers:
		var other := _player_ahead(c, (r as Node3D).ball.global_position, pvel)
		if other < INF:
			want = minf(want, sqrt(2.0 * BRAKE * maxf(other - 9.5, 0.0)))
	for r in cops:
		var other := _player_ahead(c, (r as Node3D).ball.global_position, pvel)
		if other < INF:
			want = minf(want, sqrt(2.0 * BRAKE * maxf(other - 9.5, 0.0)))
	# Speed toward what we want.
	if want > c.speed:
		c.speed = minf(want, c.speed + ACCEL * delta)
	else:
		var hard := HARD_BRAKE if want < c.speed - 6.0 else BRAKE
		c.speed = maxf(want, c.speed - hard * delta)
	if c.speed < 0.5:
		c.wait += delta
	else:
		c.wait = 0.0
	# Honk at the player for blocking us.
	c.honk_cool -= delta
	if blocked_by_you < 14.0 and c.speed < 0.5:
		c.blocked_by_player += delta
		if c.blocked_by_player > 2.5 and c.honk_cool <= 0.0:
			_honk(c)
			c.honk_cool = 4.5 + _rng.randf() * 2.0
	else:
		c.blocked_by_player = 0.0
	# Move.
	var step := c.speed * delta
	if c.turning:
		c.t += step / c.bez_len
		if c.t >= 1.0:
			var over := (c.t - 1.0) * c.bez_len
			_release(c)
			c.turning = false
			c.edge = c.next_edge
			c.dir = c.next_dir
			c.lane = c.next_lane
			c.next_edge = -1
			c.span = net.lane_span(c.edge, c.dir)
			c.s = c.span.x + over
			c.called = -1.0
			c.stop_time = 0.0
	else:
		c.s += step
		if c.s >= span.y:
			if c.next_edge >= 0 and _may_enter(c, 0.0):
				_start_turn(c)
			elif c.next_edge < 0 and (net.leaving[net.end_node(c.edge, c.dir)] as Array).is_empty():
				c.s = span.y  # dead end: wait to be cleared away
			else:
				c.s = span.y


## A bus slowing for its next stop, or standing at it: the fastest it may go.
func _call_at_stops(c: TrafficCar, delta: float) -> float:
	var list: Array = _stops.get(c.edge * 2 + (1 if c.dir > 0 else 0), [])
	if list.is_empty() or c.lane != net.lanes(c.edge, c.dir) - 1:
		return INF
	for s: float in list:
		if s <= c.called + 1.0 or s < c.s - 1.5:
			continue
		var to := s - c.s
		if to > 60.0:
			return INF
		if to < 1.2 and c.speed < 0.6:
			if c.dwell <= 0.0:
				c.dwell = _rng.randf_range(4.0, 8.0)
				calls += 1
			c.dwell -= delta
			c.wait = 0.0  # it isn't stuck
			if c.dwell <= 0.0:
				c.called = s
			return 0.0
		return sqrt(2.0 * 2.2 * maxf(to - 0.4, 0.0)) + 0.25
	return INF


## Angle between the road here and where we're turning to.
func _bend(c: TrafficCar) -> float:
	var span := net.lane_span(c.edge, c.dir)
	var t0 := net.tangent_at(c.edge, span.y if c.dir > 0 else net.e_len[c.edge] - span.y, c.dir)
	var s1 := net.lane_span(c.next_edge, c.next_dir).x
	var t1 := net.tangent_at(c.next_edge, s1 if c.next_dir > 0 else net.e_len[c.next_edge] - s1, c.next_dir)
	return absf(Vector2(t0.x, t0.z).angle_to(Vector2(t1.x, t1.z)))


func _choose_next(c: TrafficCar) -> void:
	var node := net.end_node(c.edge, c.dir)
	var opts: Array = net.leaving[node]
	var best := []
	var weights: Array[float] = []
	var total := 0.0
	var span := net.lane_span(c.edge, c.dir)
	var t0 := net.tangent_at(c.edge, span.y if c.dir > 0 else net.e_len[c.edge] - span.y, c.dir)
	for o in opts:
		var e: int = o[0]
		var d: int = o[1]
		if e == c.edge and d == -c.dir:
			continue  # no U-turns unless there's no other way
		if KINDS[c.kind][3] and not net.e_type[e] in ["trunk", "primary", "secondary", "tertiary"] and opts.size() > 2:
			continue  # buses keep to main roads
		if not _fits(c.kind, e):
			continue
		var s1 := net.lane_span(e, d).x
		var t1 := net.tangent_at(e, s1 if d > 0 else net.e_len[e] - s1, d)
		var straight := Vector2(t0.x, t0.z).normalized().dot(Vector2(t1.x, t1.z).normalized())
		var w := 0.6 + maxf(straight, 0.0) * 2.5
		if net.e_type[e] in ["primary", "secondary", "trunk"]:
			w *= 1.4
		best.append(o)
		weights.append(w)
		total += w
	if best.is_empty():
		for o in opts:
			if _fits(c.kind, o[0]) or opts.size() == 1:
				best.append(o)
				weights.append(1.0)
				total += 1.0
	if best.is_empty():
		return
	var r := _rng.randf() * total
	var pick: Array = best[-1]
	for i in best.size():
		r -= weights[i]
		if r <= 0.0:
			pick = best[i]
			break
	c.next_edge = pick[0]
	c.next_dir = pick[1]
	c.next_lane = mini(c.lane, net.lanes(c.next_edge, c.next_dir) - 1)
	if stops_on and c.kind == BUS:
		c.next_lane = net.lanes(c.next_edge, c.next_dir) - 1


## Whether a car may drive into the junction at the end of its lane.
func _may_enter(c: TrafficCar, to_end: float) -> bool:
	var node := net.end_node(c.edge, c.dir)
	if not net.is_junction(node):
		return true
	# Someone from the next lane, or another street, is already turning into the lane we
	# want, or across our path to it: let them in first.
	if c.claim != node and c.next_edge >= 0:
		for u in _claims.get(node, []):
			var o := u as TrafficCar
			if o != c and o.turning and o.next_edge == c.next_edge and o.next_dir == c.next_dir \
					and (o.next_lane == c.next_lane and (o.edge != c.edge or o.lane != c.lane)
					or o.edge == c.edge and o.dir == c.dir and (o.lane - c.lane) * (o.next_lane - c.next_lane) < 0):
				return false
	if c.next_edge >= 0 and to_end < 14.0 and (_way_crossed(c, node) or _exit_full(c)):
		return false
	var flags := net.node_flags[node]
	if flags & RoadNet.FLAG_LIGHTS:
		var state := light_state(node, approach_group(c.edge, c.dir))
		if state == 2:
			return true
		if state == 1:
			# Amber: go if too close to stop comfortably.
			return to_end < c.speed * c.speed / (2.0 * BRAKE) or to_end < 2.0 and c.speed > 3.0
		return c.claim == node
	if flags & RoadNet.FLAG_STOP and c.stop_time < 0.8 and c.claim != node:
		return false
	# Unsignalled: one direction at a time (cars from the same lane can follow on).
	if c.claim == node or c.wait > 6.0:
		return true
	var users: Array = _claims.get(node, [])
	for u in users:
		var o := u as TrafficCar
		if o != c and not (o.edge == c.edge and o.dir == c.dir):
			return false
	return true


## Someone's in the junction whose path crosses ours (wait till they've passed), or we're
## turning left and someone's coming the other way.
func _way_crossed(c: TrafficCar, node: int) -> bool:
	var users: Array = _claims.get(node, [])
	for u in users:
		var o := u as TrafficCar
		if o == c or not o.turning or o.edge == c.edge and o.dir == c.dir and o.lane == c.lane:
			continue
		_plan(c)
		if _routes_cross(c.route, o.route, int(o.t * ROUTE_STEPS)):
			return true
	if not net.node_flags[node] & RoadNet.FLAG_LIGHTS or c.wait > give_way_most:
		return false
	_plan(c)
	if not c.left:
		return false
	for u in cars:
		var o := u as TrafficCar
		if o.turning or o.knocked or o == c or o.next_edge < 0 or c.fwd.dot(o.fwd) > -0.5 \
				or absf(o.pos.x - c.pos.x) + absf(o.pos.z - c.pos.z) > 90.0 or net.end_node(o.edge, o.dir) != node:
			continue
		if o.span.y - o.s > maxf(o.speed * give_way_time, 9.0):
			continue
		_plan(o)
		if not o.left and _routes_cross(c.route, o.route, 0):
			return true
	return false


## No room for us on the far side: someone's standing just inside the lane we'd turn into,
## or it's a short block that would be full once everyone in it has stopped.
## (After a long wait we go anyway, so nothing locks up for good.)
func _exit_full(c: TrafficCar) -> bool:
	if c.wait > exit_wait_most:
		return false
	var lane := net.lane_span(c.next_edge, c.next_dir)
	var k := _lane_key(c.next_edge, c.next_dir, c.next_lane)
	var there := _lane_cars[k]
	if there > 0 and _lane_tail_speed[k] < 4.0 and _lane_tail[k] - lane.x < exit_room:
		return true
	return there > 0 and lane.y - lane.x - STOP_BACK - 7.5 * there < 2.0


const ROUTE_STEPS := 9
## How near two routes' points come where they cross (m): less than a lane's width.
const ROUTE_ROOM := 2.4


static func _routes_cross(a: PackedVector3Array, b: PackedVector3Array, from: int) -> bool:
	for j in range(from, b.size()):
		for p in a:
			if p.distance_squared_to(b[j]) < ROUTE_ROOM * ROUTE_ROOM:
				return true
	return false


## The curve a car will take through the junction ahead.
func _plan(c: TrafficCar) -> void:
	var key := ((c.edge * 2 + (1 if c.dir > 0 else 0)) * 8 + c.lane) * 1000000 + (c.next_edge * 2 + (1 if c.next_dir > 0 else 0)) * 8 + c.next_lane
	if c.route_key == key:
		return
	c.route_key = key
	var span := net.lane_span(c.edge, c.dir)
	var p0 := net.lane_point(c.edge, c.dir, c.lane, span.y)
	var t0 := net.tangent_at(c.edge, span.y if c.dir > 0 else net.e_len[c.edge] - span.y, c.dir)
	var s1 := net.lane_span(c.next_edge, c.next_dir).x
	var p3 := net.lane_point(c.next_edge, c.next_dir, c.next_lane, s1)
	var t3 := net.tangent_at(c.next_edge, s1 if c.next_dir > 0 else net.e_len[c.next_edge] - s1, c.next_dir)
	var L := maxf(p0.distance_to(p3), 1.0)
	c.bez = PackedVector3Array([p0, p0 + t0 * L * 0.4, p3 - t3 * L * 0.4, p3])
	c.left = t0.x * t3.z - t0.z * t3.x < -0.5
	c.route.resize(ROUTE_STEPS + 1)
	var len := 0.0
	for i in ROUTE_STEPS + 1:
		c.route[i] = _bezier(c.bez, float(i) / ROUTE_STEPS)
		if i > 0:
			len += c.route[i - 1].distance_to(c.route[i])
	c.bez_len = maxf(len, 0.5)


func _start_turn(c: TrafficCar) -> void:
	var node := net.end_node(c.edge, c.dir)
	if net.is_junction(node) and net.node_flags[node] & RoadNet.FLAG_LIGHTS \
			and light_state(node, approach_group(c.edge, c.dir)) == 0:
		red_runs += 1
	if net.is_junction(node) and c.claim != node:
		if not _claims.has(node):
			_claims[node] = []
		(_claims[node] as Array).append(c)
		c.claim = node
	_plan(c)
	c.t = 0.0
	c.turning = true


func _release(c: TrafficCar) -> void:
	if c.claim >= 0 and _claims.has(c.claim):
		(_claims[c.claim] as Array).erase(c)
		if (_claims[c.claim] as Array).is_empty():
			_claims.erase(c.claim)
	c.claim = -1


## Distance to the nearest car or wreck ahead in our path (INF if none within 50 m).
func _gap_ahead(c: TrafficCar, _ppos: Vector3) -> float:
	var best := INF
	var right := Vector3(-c.fwd.z, 0.0, c.fwd.x)
	# Round the corner: we also watch the last car in the lane we're turning into, along our
	# way there.
	if c.next_edge >= 0 and (c.turning or c.span.y - c.s < 25.0):
		var k := _lane_key(c.next_edge, c.next_dir, c.next_lane)
		if _lane_cars[k] > 0 and _lane_tail[k] < INF:
			var to_go := (1.0 - c.t) * c.bez_len if c.turning else c.span.y - c.s + 12.0
			best = maxf(to_go + _lane_tail[k] - net.lane_span(c.next_edge, c.next_dir).x, 0.5)
	for o in cars:
		var other := o as TrafficCar
		if other == c:
			continue
		var d := other.pos - c.pos
		var ahead := d.dot(c.fwd)
		if ahead <= 0.5 or ahead > 50.0 or ahead >= best:
			continue
		var side := absf(d.dot(right))
		if side < (2.4 if other.knocked else 1.7) and absf(d.y) < 3.0:
			best = ahead
			continue
		# Paths crossing or merging (tight junctions): if we'd meet within the next
		# second, the one further from the meeting point waits.
		if ahead < 16.0 and not other.knocked and absf(d.y) < 3.0:
			for t in [0.5, 1.0]:
				var mine: Vector3 = c.pos + c.fwd * c.speed * t
				var theirs: Vector3 = other.pos + other.fwd * other.speed * t
				if mine.distance_to(theirs) < 3.0:
					var my_way := mine.distance_to(c.pos)
					var their_way := theirs.distance_to(other.pos)
					if my_way > their_way or (is_equal_approx(my_way, their_way) and c.slot + c.kind * 1000 > other.slot + other.kind * 1000):
						best = minf(best, maxf(ahead, 7.6))
					break
	return best


## Distance to the player if they're in our way ahead, else INF.
func _player_ahead(c: TrafficCar, ppos: Vector3, _pvel: Vector3) -> float:
	var d := ppos - c.pos
	var ahead := d.dot(c.fwd)
	if ahead <= 0.0 or ahead > 45.0 or absf(d.y) > 3.0:
		return INF
	var right := Vector3(-c.fwd.z, 0.0, c.fwd.x)
	return ahead if absf(d.dot(right)) < 2.2 else INF


static func _bezier(b: PackedVector3Array, t: float) -> Vector3:
	var u := 1.0 - t
	return b[0] * u * u * u + b[1] * 3.0 * u * u * t + b[2] * 3.0 * u * t * t + b[3] * t * t * t


## Puts a driving car's model and collision body where it is on its lane or turn.
func _place(c: TrafficCar) -> void:
	var p: Vector3
	var f: Vector3
	if c.turning:
		p = _bezier(c.bez, c.t)
		f = _bezier(c.bez, minf(c.t + 0.04, 1.0)) - _bezier(c.bez, maxf(c.t - 0.04, 0.0))
	else:
		p = net.lane_pose(c.edge, c.dir, c.lane, c.s)
		f = net.pose_tangent
	if f.length_squared() < 1e-6:
		f = c.fwd
	c.fwd = f.normalized()
	c.pos = p
	var basis := Basis.looking_at(c.fwd, Vector3.UP)
	var xf := Transform3D(basis, p)
	# Always move the body with the car, even far away: a body left behind is an invisible
	# car you can crash into (and the crash then snaps the car onto it).
	c.body.global_transform = xf
	_draw(c, xf)


func _draw(c: TrafficCar, xf: Transform3D) -> void:
	c.xf = xf
	if not c.drawn_once:
		c.prev_xf = xf  # new car: nothing to blend from
		c.drawn_once = true


## Once a rendered frame: pack the cars in view into each kind's MultiMeshes, so only
## real, visible cars are drawn (near: full model; past far_lod: a box). Cars just out of
## view but close still go in, so their shadows stay on screen. Each MultiMesh gets a box
## that fits its cars, so the engine can cull it (and its shadows) properly.
func _process(_delta: float) -> void:
	var near_n: Array[int] = []
	var far_n: Array[int] = []
	var near_box: Array[AABB] = []
	var far_box: Array[AABB] = []
	for k in _kinds.size():
		near_n.append(0)
		far_n.append(0)
		near_box.append(AABB())
		far_box.append(AABB())
	drawn_near = 0
	drawn_far = 0
	if camera != null:
		var eye := camera.global_position
		var planes := camera.get_frustum()
		var far2 := far_lod * far_lod
		var blend := Engine.get_physics_interpolation_fraction() if get_tree().physics_interpolation else 1.0
		for c in cars:
			var car := c as TrafficCar
			var k: Dictionary = _kinds[car.kind]
			var p := car.xf.origin
			var d2 := eye.distance_squared_to(p)
			# Generous margin: the camera turns between ticks too.
			if d2 > 900.0 and not _in_view(planes, p, 12.0):
				continue
			var xf := car.xf
			if blend < 1.0 and car.prev_xf != car.xf:
				xf = car.prev_xf.interpolate_with(car.xf, blend)
			if d2 <= far2:
				var i := near_n[car.kind]
				(k["near_rest"] as MultiMesh).set_instance_transform(i, xf)
				if k.has("near_paint"):
					var pm: MultiMesh = k["near_paint"]
					pm.set_instance_transform(i, xf)
					pm.set_instance_color(i, car.colour)
				near_box[car.kind] = AABB(p, Vector3.ZERO) if i == 0 else near_box[car.kind].expand(p)
				near_n[car.kind] = i + 1
				drawn_near += 1
			else:
				var j := far_n[car.kind]
				var fm: MultiMesh = k["far"]
				fm.set_instance_transform(j, xf)
				fm.set_instance_color(j, car.colour)
				far_box[car.kind] = AABB(p, Vector3.ZERO) if j == 0 else far_box[car.kind].expand(p)
				far_n[car.kind] = j + 1
				drawn_far += 1
	for ki in _kinds.size():
		var k: Dictionary = _kinds[ki]
		for key in ["near_rest", "near_paint", "far"]:
			if not k.has(key):
				continue
			var n: int = far_n[ki] if key == "far" else near_n[ki]
			var mm: MultiMesh = k[key]
			mm.visible_instance_count = n
			var mmi: MultiMeshInstance3D = _mmis[mm]
			mmi.visible = n > 0
			if n > 0:
				var box: AABB = far_box[ki] if key == "far" else near_box[ki]
				mmi.custom_aabb = box.grow(8.0)


## Whether a sphere of radius r at p is at least partly inside the camera's view.
static func _in_view(planes: Array[Plane], p: Vector3, r: float) -> bool:
	for pl in planes:
		if pl.distance_to(p) > r:
			return false
	return true


# --- Crashes -------------------------------------------------------------------------

## Sets a car free as a physics wreck, flying off at `vel`.
func _knock(c: TrafficCar, vel: Vector3) -> void:
	if c.knocked:
		c.body.linear_velocity += vel * 0.5
		return
	_release(c)
	c.knocked = true
	c.age = 0.0
	c.body.freeze = false
	var hit := vel.length()
	c.body.linear_velocity = vel + Vector3.UP * clampf(hit * 0.12, 0.8, 5.0)
	c.body.angular_velocity = Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) \
			* clampf(hit * 0.09, 0.5, 4.0)


## A wreck hitting another traffic car knocks that one too.
func _on_wreck_contact(other: Node, c: TrafficCar) -> void:
	if not c.knocked or not other.has_meta("traffic_car"):
		return
	var o: TrafficCar = other.get_meta("traffic_car")
	var v := c.body.linear_velocity
	if not o.knocked and v.length() > 4.0:
		_knock(o, o.fwd * o.speed + v * 0.6)


func _follow_body(c: TrafficCar, delta: float) -> void:
	var xf := c.body.global_transform
	c.pos = xf.origin
	c.fwd = -xf.basis.z
	_draw(c, xf)
	if c.body.linear_velocity.length() < 0.6:
		c.still += delta
	else:
		c.still = 0.0


## Removes cars that are far away, stuck or long wrecked; respects what's on screen.
func _housekeeping() -> void:
	var ppos: Vector3 = player.ball.global_position
	for c in cars.duplicate():
		var car := c as TrafficCar
		var d := car.pos.distance_to(ppos)
		var seen := camera != null and d < 250.0 and camera.is_position_in_frustum(car.pos)
		if d > despawn_distance:
			_remove(car)
		elif car.knocked and ((car.age > 25.0 and not seen) or car.age > 60.0 or car.pos.y < -20.0):
			_remove(car)
		elif not car.knocked and car.wait > 20.0 and not seen:
			_remove(car)  # stuck for good (a wreck in the way, a dead end)


# --- Horns ---------------------------------------------------------------------------

func _honk(c: TrafficCar) -> void:
	for h in _horns:
		if not h.playing:
			h.stream = _horn_wav
			h.pitch_scale = 0.7 if KINDS[c.kind][3] else _rng.randf_range(0.92, 1.12)
			h.global_position = c.pos + Vector3.UP
			h.play()
			honks += 1
			return


func _make_horn() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.45)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / rate
		var env := minf(1.0, t * 40.0) * minf(1.0, (0.45 - t) * 20.0)
		var v := (signf(sin(TAU * 415.0 * t)) + signf(sin(TAU * 494.0 * t))) * 0.22 * env
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	return wav


func _junction_axis(node: int) -> float:
	if _axis.has(node):
		return _axis[node]
	var best := -1.0
	var ang := 0.0
	for e in net.touching[node]:
		var w: float = net.e_width[e]
		if w > best:
			best = w
			var at_start: bool = net.e_from[e] == node
			var t := net.tangent_at(e, 2.0 if at_start else net.e_len[e] - 2.0, 1)
			ang = atan2(t.x, t.z)
	_axis[node] = ang
	return ang
