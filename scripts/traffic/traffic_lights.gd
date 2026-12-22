extends Node3D
## Traffic lights you can see, Vancouver style: a post on the right at each approach into
## a junction with lights, a mast arm out over the lanes with a big yellow head hanging
## from it, and a second head on the post. Red / amber / green lamps show that approach's phase
## (the same one traffic obeys, Traffic.light_state). Drawn with MultiMeshes and only
## near the player, so a whole city of lights costs a few draw calls.

const RADIUS := 230.0
const CAPACITY := 320
const LAMP_ON := [Color(2.6, 0.18, 0.12), Color(2.6, 1.5, 0.1), Color(0.2, 2.4, 0.9)]
const LAMP_OFF := [Color(0.25, 0.04, 0.03), Color(0.25, 0.17, 0.03), Color(0.03, 0.2, 0.1)]

var traffic: Traffic
var _poles: MultiMesh
var _heads: MultiMesh
var _lamps: Array[MultiMesh] = []
var _shown: Array = []  # [node, group]
var _refresh := 0.0
var _colour := 0.0
var _centre := Vector3(1e9, 0, 1e9)


var _arms: MultiMesh


func _ready() -> void:
	var pole := CylinderMesh.new()
	pole.top_radius = 0.11
	pole.bottom_radius = 0.14
	pole.height = 6.0
	pole.radial_segments = 6
	pole.material = _mat(Color(0.2, 0.21, 0.22))
	_poles = _mm(pole, false)
	var arm := BoxMesh.new()
	arm.size = Vector3(1.0, 0.16, 0.16)  # scaled to length per approach
	arm.material = _mat(Color(0.2, 0.21, 0.22))
	_arms = _mm(arm, false)
	var head := BoxMesh.new()
	head.size = Vector3(0.5, 1.35, 0.34)
	head.material = _mat(Color(0.86, 0.68, 0.12))
	_heads = _mm(head, false, 2)
	for i in 3:
		var lamp := QuadMesh.new()
		lamp.size = Vector2(0.32, 0.32)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		lamp.material = m
		_lamps.append(_mm(lamp, true, 2))


func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.7
	return m


## `per` instances per approach (heads: one on the arm, one on the post).
func _mm(mesh: Mesh, colours: bool, per := 1) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colours
	mm.mesh = mesh
	mm.instance_count = CAPACITY * per
	mm.visible_instance_count = 0
	var mi := MultiMeshInstance3D.new()
	# The engine's interpolation blends each instance slot between ticks; slots here get
	# reused for other things, so blending would draw ghosts. Smoothing is done per object.
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mi.multimesh = mm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-8000, -100, -8000), Vector3(16000, 400, 16000))
	add_child(mi)
	return mm


func _process(delta: float) -> void:
	if traffic == null or traffic.player == null:
		return
	var p: Vector3 = traffic.player.ball.global_position
	_refresh -= delta
	if _refresh <= 0.0 or p.distance_to(_centre) > 60.0:
		_refresh = 1.5
		_centre = p
		_rebuild(p)
	_colour -= delta
	if _colour <= 0.0:
		_colour = 0.2
		for i in _shown.size():
			var state := traffic.light_state(_shown[i][0], _shown[i][1])
			for k in 3:
				# k: 0 red (top), 1 amber, 2 green (bottom); state: 0 red, 1 amber, 2 green
				var lit: Color = LAMP_ON[k] if k == [0, 1, 2][state] else LAMP_OFF[k]
				_lamps[k].set_instance_color(i * 2, lit)
				_lamps[k].set_instance_color(i * 2 + 1, lit)


## Places posts at every approach into a lit junction near `p`.
func _rebuild(p: Vector3) -> void:
	var net := traffic.net
	_shown.clear()
	var i := 0
	for e in net.edges_near(p, RADIUS):
		for dir in [1, -1]:
			if i >= CAPACITY:
				break
			if net.lanes(e, dir) == 0 or (dir > 0 and net.e_oneway[e] == -1) or (dir < 0 and net.e_oneway[e] == 1):
				continue
			var node := net.end_node(e, dir)
			if not (net.node_flags[node] & RoadNet.FLAG_LIGHTS) or not net.is_junction(node):
				continue
			if net.node_pos[node].distance_to(p) > RADIUS:
				continue
			var span := net.lane_span(e, dir)
			var n := net.lanes(e, dir)
			var at := net.lane_pose(e, dir, n - 1, span.y)
			var t := net.pose_tangent
			var right := Vector3(-t.z, 0.0, t.x).normalized()
			var lane_w := net.e_width[e] / float(maxi(n + net.lanes(e, -dir), 1))
			var base := at + right * (lane_w * 0.5 + 1.6) + t * 0.5
			base.y = at.y
			var flat := Vector3(t.x, 0.0, t.z).normalized()
			# Facing the traffic that's coming toward it (quads and boxes face +Z).
			var facing := Basis.looking_at(flat, Vector3.UP)
			var reach := lane_w * (float(n) * 0.5 + 0.5) + 1.6  # out to the middle of the lanes
			_poles.set_instance_transform(i, Transform3D(Basis(), base + Vector3.UP * 3.0))
			var arm_mid := base - right * reach * 0.5 + Vector3.UP * 5.75
			_arms.set_instance_transform(i, Transform3D(Basis(right * reach, Vector3.UP, right.cross(Vector3.UP)), arm_mid))
			var heads := [base - right * reach + Vector3.UP * 5.0, base + Vector3.UP * 3.4 - t * 0.2]
			for h in 2:
				var hp: Vector3 = heads[h]
				_heads.set_instance_transform(i * 2 + h, Transform3D(facing, hp))
				for k in 3:
					var lamp_pos := hp + Vector3.UP * (0.42 - k * 0.42) - flat * 0.18
					_lamps[k].set_instance_transform(i * 2 + h, Transform3D(facing, lamp_pos))
			_shown.append([node, traffic.approach_group(e, dir)])
			i += 1
	_poles.visible_instance_count = i
	_arms.visible_instance_count = i
	if OS.get_cmdline_user_args().has("--debug-traffic"):
		print("lights shown: ", i, " near ", p)
	_heads.visible_instance_count = i * 2
	for m in _lamps:
		m.visible_instance_count = i * 2
	_colour = 0.0
