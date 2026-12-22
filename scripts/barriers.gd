class_name Barriers
extends Node3D
## Closes a circuit off from the rest of the city: concrete barriers down both sides of
## the course and across every side street (red and white at the corners), arrow boards at
## sharp turns, and the course drawn on the minimap. Built when the race starts, from
## `walls`, `turns` (races/circuit.json) and the lap's centreline; freed when it ends.

## Render layer only the minimap camera sees (main.gd takes it off the others).
const MAP_LAYER := 1 << 10
## Side view of a barrier: [out from the middle, height], up one side and down the other.
const PROFILE := [[-0.3, -0.15], [-0.15, 0.4], [-0.1, 0.92], [0.1, 0.92], [0.15, 0.4], [0.3, -0.15]]

@export var block := 5.0  # metres between the colour changes
@export var corner_paint := 42.0  # red and white this close to an arrow board
## The part you can't see keeps cars that hit a barrier hard from flying over it.
@export var solid_height := 9.0
@export var solid_width := 0.5
@export var chunk := 700.0  # metres of barrier in one mesh, so far ones can be skipped

const CONCRETE := [Color(0.56, 0.55, 0.53), Color(0.48, 0.47, 0.455)]
const CORNER := [Color(0.78, 0.07, 0.07), Color(0.74, 0.74, 0.72)]

var _verts := PackedVector3Array()
var _norms := PackedVector3Array()
var _cols := PackedColorArray()
var _index := PackedInt32Array()
var _paint: StandardMaterial3D


func build(walls: Array, turns: Array, ring: PackedVector3Array) -> void:
	_paint = StandardMaterial3D.new()
	_paint.vertex_color_use_as_albedo = true
	_paint.vertex_color_is_srgb = true
	_paint.roughness = 0.9
	var body := StaticBody3D.new()
	body.name = "Solid"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	var marks := PackedVector3Array()
	for t in turns:
		marks.append(Vector3(t[0], t[1], t[2]))
	for w in walls:
		_wall(w, marks, body)
	_finish_mesh("Wall", _paint)
	for t in turns:
		_board(Vector3(t[0], t[1], t[2]), t[3], int(t[4]))
	var bright := StandardMaterial3D.new()
	bright.vertex_color_use_as_albedo = true
	bright.vertex_color_is_srgb = true
	bright.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_finish_mesh("Boards", bright)
	_course(ring)


## One closed ring of barrier.
func _wall(points: Array, marks: PackedVector3Array, body: StaticBody3D) -> void:
	var n := points.size()
	var p := PackedVector3Array()
	for q in points:
		p.append(Vector3(q[0], q[1], q[2]))
	# At each point, the way "out" is: halfway between its two sides (a mitred joint).
	var joint := PackedVector3Array()
	for i in n:
		var a := _side(p[posmod(i - 1, n)], p[i])
		var b := _side(p[i], p[(i + 1) % n])
		var m := (a + b).normalized() if (a + b).length_squared() > 0.01 else a
		joint.append(m / maxf(m.dot(a), 0.5))
	var run := 0.0
	var stripe := 0
	for i in n:
		var a := p[i]
		var b := p[(i + 1) % n]
		var length := a.distance_to(b)
		if length < 0.02:
			continue
		var flat := Vector3(b.x - a.x, 0.0, b.z - a.z)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(solid_width, solid_height, length + 0.2)
		shape.shape = box
		shape.transform = Transform3D(Basis.looking_at(b - a, Vector3.UP), (a + b) * 0.5 + Vector3.UP * (solid_height * 0.5 - 1.0))
		body.add_child(shape)
		var parts := maxi(roundi(length / block), 1)
		for k in parts:
			var f0 := float(k) / parts
			var f1 := float(k + 1) / parts
			var mid := a.lerp(b, (f0 + f1) * 0.5)
			var near := false
			for m in marks:
				if m.distance_squared_to(mid) < corner_paint * corner_paint:
					near = true
					break
			run += length / parts
			if run > block * 0.6:
				stripe += 1
				run = 0.0
			_block(a.lerp(b, f0), a.lerp(b, f1), joint[i].lerp(_side(a, b), minf(f0 * 1e3, 1.0)),
					joint[(i + 1) % n].lerp(_side(a, b), minf((1.0 - f1) * 1e3, 1.0)), flat.normalized(),
					(CORNER if near else CONCRETE)[stripe % 2])
		if _verts.size() > int(chunk / block) * 20:
			_finish_mesh("Wall", _paint)


static func _side(a: Vector3, b: Vector3) -> Vector3:
	return Vector3(a.z - b.z, 0.0, b.x - a.x).normalized()


func _block(a: Vector3, b: Vector3, out_a: Vector3, out_b: Vector3, along: Vector3, colour: Color) -> void:
	for k in PROFILE.size() - 1:
		var lo: Array = PROFILE[k]
		var hi: Array = PROFILE[k + 1]
		var base := _verts.size()
		_verts.append(a + out_a * lo[0] + Vector3.UP * lo[1])
		_verts.append(b + out_b * lo[0] + Vector3.UP * lo[1])
		_verts.append(b + out_b * hi[0] + Vector3.UP * hi[1])
		_verts.append(a + out_a * hi[0] + Vector3.UP * hi[1])
		var up := out_a * (float(hi[0]) - float(lo[0])) + Vector3.UP * (float(hi[1]) - float(lo[1]))
		var normal := along.cross(up).normalized()
		if normal.dot(out_a * (float(lo[0]) + float(hi[0])) + Vector3.UP * 0.05) < 0.0:
			normal = -normal
		for v in 4:
			_norms.append(normal)
			_cols.append(colour)
		_quad(base, normal)


## Two triangles facing along `normal` (Godot's front faces are clockwise).
func _quad(base: int, normal: Vector3) -> void:
	var facing := (_verts[base + 1] - _verts[base]).cross(_verts[base + 2] - _verts[base]).dot(normal)
	if facing < 0.0:
		_index.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	else:
		_index.append_array([base, base + 2, base + 1, base, base + 3, base + 2])


## A black board on top of the barrier with yellow chevrons pointing round the corner.
func _board(at: Vector3, yaw: float, turn: int) -> void:
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var face := Vector3(sin(yaw), 0.0, cos(yaw))  # towards the drivers
	var middle := at + Vector3.UP * 1.95 + face * 0.25
	_panel(middle, right * 3.6, Vector3.UP * 0.8, face, Color(0.03, 0.03, 0.04))
	_panel(middle - face * 0.02, right * 3.75, Vector3.UP * 0.95, face, Color(0.95, 0.95, 0.92))
	_panel(middle - face * 0.04, right * 3.75, Vector3.UP * 0.95, -face, Color(0.25, 0.25, 0.27))
	var dir := right * turn
	for k in 4:
		var c := middle + dir * (-2.55 + k * 1.7) + face * 0.03
		for half in [1.0, -1.0]:
			var tip: Vector3 = c + dir * 0.55
			var tail: Vector3 = c - dir * 0.35 + Vector3.UP * 0.6 * half
			var base := _verts.size()
			for v in [tip, tip - dir * 0.55, tail - dir * 0.4, tail + dir * 0.15]:
				_verts.append(v)
				_norms.append(face)
				_cols.append(Color(1.0, 0.8, 0.05))
			_quad(base, face)


func _panel(c: Vector3, x: Vector3, y: Vector3, face: Vector3, colour: Color) -> void:
	var base := _verts.size()
	for v in [c - x - y, c + x - y, c + x + y, c - x + y]:
		_verts.append(v)
		_norms.append(face)
		_cols.append(colour)
	_quad(base, face)


## The course as a ribbon only the minimap shows.
func _course(ring: PackedVector3Array) -> void:
	var n := ring.size()
	for i in n:
		var a := ring[i]
		var b := ring[(i + 1) % n]
		var sa := _side(ring[posmod(i - 1, n)], b) * 4.5
		var sb := _side(a, ring[(i + 2) % n]) * 4.5
		var base := _verts.size()
		for v in [a - sa, b - sb, b + sb, a + sa]:
			_verts.append(v + Vector3.UP * 120.0)
			_norms.append(Vector3.UP)
			_cols.append(Color(1.0, 0.82, 0.15))
		_quad(base, Vector3.UP)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.disable_fog = true
	_finish_mesh("Course", m).layers = MAP_LAYER


func _finish_mesh(title: String, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = title
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _verts.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _verts
		arrays[Mesh.ARRAY_NORMAL] = _norms
		arrays[Mesh.ARRAY_COLOR] = _cols
		arrays[Mesh.ARRAY_INDEX] = _index
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, mat)
		mi.mesh = mesh
	add_child(mi, true)
	_verts = PackedVector3Array()
	_norms = PackedVector3Array()
	_cols = PackedColorArray()
	_index = PackedInt32Array()
	return mi
