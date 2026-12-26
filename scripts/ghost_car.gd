class_name GhostCar
extends Node3D
## A see-through car that plays back a ghost (ghosts.gd). Nothing can touch it.
##
## Drawn twice: first only its depth, then its surface where nothing of the car is in front.
## Drawn once, you'd see the seats, the engine and the far wheels through the doors.

const CAR_SCENE := preload("res://scenes/car.tscn")
const ICE := Color(0.62, 0.9, 1.0)
const DEPTH_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_always, shadows_disabled, fog_disabled;
void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
"""
const BODY_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_never, shadows_disabled, fog_disabled;
uniform vec3 ice : source_color = vec3(0.62, 0.9, 1.0);
uniform float fade = 1.0;
void fragment() {
	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 1.6);
	float light = 0.7 + 0.3 * (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	vec3 own = pow(COLOR.rgb, vec3(2.2));
	ALBEDO = mix(mix(own, ice, 0.3) * light, ice, rim * 0.75);
	ALPHA = mix(0.55, 0.92, rim) * fade;
}
"""

static var _depth: ShaderMaterial
static var _body_shader: Shader

var car: Node3D
var fade := 0.0
var _mat: ShaderMaterial
var _was := Vector3.INF


func setup(stats: CarStats, paint: Color) -> void:
	if _depth == null:
		_depth = ShaderMaterial.new()
		_depth.shader = Shader.new()
		_depth.shader.code = DEPTH_SHADER
		_depth.render_priority = 20
		_body_shader = Shader.new()
		_body_shader.code = BODY_SHADER
	car = CAR_SCENE.instantiate()
	car.display_only = true
	car.paint_override = paint
	add_child(car)
	car.set_stats(stats)
	car.set_process(false)
	# Its depth first, for the whole car (render_priority), then the surface.
	_mat = ShaderMaterial.new()
	_mat.shader = _body_shader
	_mat.render_priority = 21
	_mat.set_shader_parameter("ice", ICE)
	var first := _depth.duplicate() as ShaderMaterial
	first.next_pass = _mat
	var parts: Array = [car._body_pivot]
	for w in car._wheels:
		parts.append(w[1])
	for part: Node3D in parts:
		var m := MeshInstance3D.new()
		m.mesh = _bake(part)
		m.material_override = first
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.add_child(m)
	show_at(0.0)


## Everything under `root` as one mesh, its colours in the vertices, so the whole ghost is a
## handful of draw calls instead of eighty.
static func _bake(root: Node3D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var inv := root.global_transform.affine_inverse()
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.mesh == null or m.is_queued_for_deletion():
			continue
		for i in m.mesh.get_surface_count():
			var from := m.mesh.surface_get_arrays(i)
			var points: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
			if points.is_empty() or from[Mesh.ARRAY_NORMAL] == null:
				continue
			var own := m.get_active_material(i) as BaseMaterial3D
			var tint := Color.WHITE
			if own:
				tint = own.emission if own.emission_enabled else own.albedo_color
			var colours := PackedColorArray()
			if own and own.vertex_color_use_as_albedo and from[Mesh.ARRAY_COLOR] != null:
				colours = from[Mesh.ARRAY_COLOR]
			else:
				colours.resize(points.size())
				colours.fill(Color(tint, 1.0))
			var plain := []
			plain.resize(Mesh.ARRAY_MAX)
			plain[Mesh.ARRAY_VERTEX] = points
			plain[Mesh.ARRAY_NORMAL] = from[Mesh.ARRAY_NORMAL]
			plain[Mesh.ARRAY_COLOR] = colours
			plain[Mesh.ARRAY_INDEX] = from[Mesh.ARRAY_INDEX]
			var one := ArrayMesh.new()
			one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, plain)
			st.append_from(one, 0, inv * m.global_transform)
		m.queue_free()
	return st.commit()


func show_at(amount: float) -> void:
	fade = amount
	car.model.visible = amount > 0.02
	_mat.set_shader_parameter("fade", amount)


## The car as it was at sample `f` (with a fraction) of a path. `jump`: it wasn't here a
## moment ago, so don't slide it across.
func pose(path: PackedFloat32Array, f: float, jump := false) -> void:
	var n := Ghosts.FIELDS
	var last := path.size() / n - 1
	var i := clampi(int(f), 0, last)
	var j := mini(i + 1, last)
	var t := clampf(f - i, 0.0, 1.0)
	i *= n
	j *= n
	var a := Vector3(path[i], path[i + 1], path[i + 2])
	var b := Vector3(path[j], path[j + 1], path[j + 2])
	if a.distance_squared_to(b) > 400.0:
		t = 0.0  # it was put back on the road here
	var at := a.lerp(b, t)
	var turn := Vector3(lerp_angle(path[i + 4], path[j + 4], t), lerp_angle(path[i + 3], path[j + 3], t), lerp_angle(path[i + 5], path[j + 5], t))
	car.model.global_transform = Transform3D(Basis.from_euler(turn), at)
	car._body_pivot.rotation = Vector3(lerpf(path[i + 8], path[j + 8], t), 0.0, lerpf(path[i + 7], path[j + 7], t))
	var steer := lerpf(path[i + 6], path[j + 6], t)
	var rolled := 0.0
	if _was != Vector3.INF:
		rolled = (at - _was).dot(-car.model.global_basis.z) / maxf(car.stats.wheel_radius, 0.1)
	if jump or _was == Vector3.INF or _was.distance_squared_to(at) > 400.0:
		rolled = 0.0
		car.model.reset_physics_interpolation()
	for w in car._wheels:
		(w[1] as Node3D).rotation.x -= rolled
		if w[2]:
			(w[0] as Node3D).rotation.y = steer
	_was = at
