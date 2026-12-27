class_name Rims
extends RefCounted
## Wheels you can find: built here to the size of whatever they go on, so any set fits any car.
## The x axis is the axle; +x is the side you see.

const STYLES := ["halo", "turbine", "cross_lace", "deep_dish", "five_star", "steelies"]

static var _meshes := {}
static var _mats := {}


static func _mat(key: String) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	match key:
		"tyre":
			m.albedo_color = Color(0.045, 0.045, 0.05)
			m.roughness = 0.9
		"dark":
			m.albedo_color = Color(0.07, 0.07, 0.08)
			m.roughness = 0.6
		"disc":
			m.albedo_color = Color(0.45, 0.45, 0.47)
			m.roughness = 0.4
		"silver":
			m.albedo_color = Color(0.8, 0.81, 0.83)
			m.metallic = 0.35
			m.roughness = 0.25
		"chrome":
			m.albedo_color = Color(0.9, 0.91, 0.93)
			m.metallic = 0.85
			m.roughness = 0.1
		"gold":
			m.albedo_color = Color(0.85, 0.6, 0.2)
			m.metallic = 0.35
			m.roughness = 0.3
		"white":
			m.albedo_color = Color(0.93, 0.93, 0.92)
			m.roughness = 0.35
		"black":
			m.albedo_color = Color(0.09, 0.09, 0.1)
			m.roughness = 0.45
		"blue":
			m.albedo_color = Color(0.12, 0.3, 0.75)
			m.metallic = 0.3
			m.roughness = 0.25
		"glow":
			m.albedo_color = Color(0.3, 0.95, 1.0)
			m.emission_enabled = true
			m.emission = Color(0.15, 0.85, 1.0)
			m.emission_energy_multiplier = 1.6
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats[key] = m
	return m


## Puts this style on a wheel: `w` is the model's own, which is hidden but keeps its place.
static func fit(w: Node3D, style: String, left: bool) -> void:
	if style not in STYLES:
		return
	var box := AABB()
	var first := true
	var inv := w.get_parent_node_3d().global_transform.affine_inverse()
	var parts: Array = w.find_children("*", "MeshInstance3D", true, false)
	if w is MeshInstance3D:
		parts.append(w)
	for mi: MeshInstance3D in parts:
		var b := inv * mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	if first:
		return
	w.visible = false
	var r := (box.size.y + box.size.z) * 0.25
	var mi := MeshInstance3D.new()
	mi.name = "Rim"
	mi.mesh = wheel(style, r, minf(box.size.x, r * 0.95))
	w.get_parent().add_child(mi)
	mi.position = box.get_center()
	mi.rotation.y = PI if left else 0.0


static func wheel(style: String, r: float, w: float) -> ArrayMesh:
	var key := "%s %.3f %.3f" % [style, r, w]
	if _meshes.has(key):
		return _meshes[key]
	var b := _Build.new()
	var h := w * 0.5
	var rr := r * (0.62 if style == "steelies" else 0.72)  # where the tyre meets the rim
	b.lathe("tyre", [Vector2(h * 0.94, rr), Vector2(h, r * 0.92), Vector2(h * 0.84, r), Vector2(-h * 0.84, r), Vector2(-h, r * 0.92), Vector2(-h * 0.94, rr)], 30)
	var dish := {"deep_dish": 0.62, "five_star": 0.22, "steelies": 0.35}.get(style, 0.12) as float  # how far in the middle sits
	var face := h * (0.9 - dish)
	var main: String = {"halo": "black", "turbine": "blue", "cross_lace": "gold", "deep_dish": "silver", "five_star": "white", "steelies": "black"}[style]
	var lip: String = {"halo": "black", "turbine": "silver", "cross_lace": "chrome", "deep_dish": "chrome", "five_star": "white", "steelies": "black"}[style]
	b.lathe(lip, [Vector2(h * 0.94, rr), Vector2(h * 0.97, rr * 0.97), Vector2(h * 0.86, rr * 0.93), Vector2(face - h * 0.12, rr * 0.9)], 30)
	b.lathe("dark", [Vector2(face - h * 0.12, rr * 0.9), Vector2(-h * 0.7, rr * 0.9), Vector2(-h * 0.7, 0.0)], 24)
	b.lathe("disc", [Vector2(-h * 0.2, rr * 0.68), Vector2(-h * 0.1, rr * 0.68), Vector2(-h * 0.1, 0.0)], 22)
	match style:
		"halo":
			for i in 3:
				b.spoke(main, TAU * i / 3.0, 0.24 * rr, 0.2 * rr, 0.08 * rr, 0.92 * rr, face, face + h * 0.05, h * 0.3)
				b.spoke(main, TAU * (i + 0.5) / 3.0, 0.08 * rr, 0.08 * rr, 0.08 * rr, 0.92 * rr, face - h * 0.04, face, h * 0.2)
			b.lathe("glow", [Vector2(face + h * 0.1, rr * 0.86), Vector2(face + h * 0.13, rr * 0.8), Vector2(face + h * 0.04, rr * 0.77)], 30)
			b.hub("black", rr * 0.2, face + h * 0.12)
			b.lathe("glow", [Vector2(face + h * 0.13, rr * 0.13), Vector2(face + h * 0.13, rr * 0.08)], 16)
		"turbine":
			for i in 14:
				b.blade(main if i % 2 else "silver", TAU * i / 14.0, 0.55, 0.16 * rr, 0.92 * rr, 0.17 * rr, face + h * 0.04, h * 0.28)
			b.hub("silver", rr * 0.24, face + h * 0.14)
		"cross_lace":
			for i in 10:
				for s: float in [-1.0, 1.0]:
					b.lean(main, TAU * i / 10.0, s * 0.42, rr * 0.075, 0.14 * rr, 0.92 * rr, face + h * 0.05 * (1.0 if s > 0.0 else 0.6), h * 0.14)
			b.hub(main, rr * 0.23, face + h * 0.12)
			b.hub("chrome", rr * 0.09, face + h * 0.16)
			for i in 20:  # little bolts round the lip
				var a := TAU * i / 20.0
				b.stud("chrome", Vector3(h * 0.93, cos(a) * rr * 0.95, sin(a) * rr * 0.95), rr * 0.022)
		"deep_dish":
			for i in 5:
				for s: float in [-0.13, 0.13]:
					b.spoke(main, TAU * i / 5.0 + s, rr * 0.13, rr * 0.11, 0.1 * rr, 0.9 * rr, face + h * 0.06, face, h * 0.2)
			b.hub(main, rr * 0.25, face + h * 0.12)
			b.hub("black", rr * 0.1, face + h * 0.15)
		"five_star":
			for i in 5:
				b.spoke(main, TAU * i / 5.0, rr * 0.3, rr * 0.2, 0.06 * rr, 0.93 * rr, face + h * 0.02, h * 0.82, h * 0.3)
			b.hub(main, rr * 0.24, face + h * 0.08)
			b.hub("black", rr * 0.1, face + h * 0.12)
		"steelies":
			for i in 8:
				b.spoke(main, TAU * i / 8.0, rr * 0.46, rr * 0.42, 0.2 * rr, 0.93 * rr, face + h * 0.1, face - h * 0.05, h * 0.1)
			b.lathe(main, [Vector2(face - h * 0.05, rr * 0.93), Vector2(face, rr * 0.8), Vector2(face + h * 0.02, rr * 0.78)], 26)
			b.hub(main, rr * 0.5, face + h * 0.12)
			b.hub("chrome", rr * 0.3, face + h * 0.3)
			for i in 5:
				var a := TAU * i / 5.0
				b.stud("chrome", Vector3(face + h * 0.13, cos(a) * rr * 0.4, sin(a) * rr * 0.4), rr * 0.035)
	_meshes[key] = b.done()
	return _meshes[key]


class _Build:
	var parts := {}  # material -> [points, normals]

	func tri(m: String, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
		if not parts.has(m):
			parts[m] = [PackedVector3Array(), PackedVector3Array()]
		if (b - a).cross(c - a).dot(na + nb + nc) > 0.0:  # clockwise is the front
			parts[m][0].append_array(PackedVector3Array([a, c, b]))
			parts[m][1].append_array(PackedVector3Array([na, nc, nb]))
		else:
			parts[m][0].append_array(PackedVector3Array([a, b, c]))
			parts[m][1].append_array(PackedVector3Array([na, nb, nc]))

	func quad(m: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3) -> void:
		var n := (b - a).cross(d - a).normalized()
		if n.dot(out) < 0.0:
			n = -n
		tri(m, a, b, c, n, n, n)
		tri(m, a, c, d, n, n, n)

	## Spins a line of [x, radius] points round the axle.
	func lathe(m: String, line: Array, sides: int) -> void:
		for i in line.size() - 1:
			var p: Vector2 = line[i]
			var q: Vector2 = line[i + 1]
			var d := (q - p).normalized()
			var flat := Vector2(-d.y, d.x)  # across the line: out along the axle and away from it
			if m in ["tyre"] and flat.y < 0.0 or m not in ["tyre"] and flat.x < 0.0 and absf(flat.x) > 0.2:
				flat = -flat
			for s in sides:
				var a := TAU * s / sides
				var b := TAU * (s + 1) / sides
				var ca := Vector2(cos(a), sin(a))
				var cb := Vector2(cos(b), sin(b))
				var na := Vector3(flat.x, ca.x * flat.y, ca.y * flat.y)
				var nb := Vector3(flat.x, cb.x * flat.y, cb.y * flat.y)
				var v := [Vector3(p.x, ca.x * p.y, ca.y * p.y), Vector3(p.x, cb.x * p.y, cb.y * p.y), Vector3(q.x, cb.x * q.y, cb.y * q.y), Vector3(q.x, ca.x * q.y, ca.y * q.y)]
				if p.y > 0.0001:
					tri(m, v[0], v[1], v[2], na, nb, nb)
				if q.y > 0.0001:
					tri(m, v[0], v[2], v[3], na, nb, na)

	func hub(m: String, r: float, x: float) -> void:
		lathe(m, [Vector2(x - r * 0.5, r), Vector2(x - r * 0.12, r), Vector2(x, r * 0.86), Vector2(x, 0.0)], 20)

	func stud(m: String, at: Vector3, r: float) -> void:
		var x := Vector3(r, 0, 0)
		var y := Vector3(0, r, 0)
		var z := Vector3(0, 0, r)
		quad(m, at + x - y - z, at + x + y - z, at + x + y + z, at + x - y + z, Vector3.RIGHT)

	## A straight arm from the hub to the rim: `w0`, `w1` wide at each end, `x0`, `x1` how far out.
	func spoke(m: String, angle: float, w0: float, w1: float, r0: float, r1: float, x0: float, x1: float, thick: float) -> void:
		var up := Vector3(0, cos(angle), sin(angle))
		var side := Vector3(0, -sin(angle), cos(angle))
		_arm(m, up * r0, up * r1, side * w0 * 0.5, side * w1 * 0.5, x0, x1, thick)

	## One that leans round as it goes out.
	func lean(m: String, angle: float, by: float, w: float, r0: float, r1: float, x: float, thick: float) -> void:
		var a := Vector3(0, cos(angle), sin(angle)) * r0
		var b := Vector3(0, cos(angle + by), sin(angle + by)) * r1
		var way := (b - a).normalized()
		var side := Vector3(0, -way.z, way.y)
		_arm(m, a, b, side * w * 0.5, side * w * 0.5, x, x, thick)

	## A curved, tilted blade.
	func blade(m: String, angle: float, by: float, r0: float, r1: float, w: float, x: float, thick: float) -> void:
		var last := []
		for i in 5:
			var t := i / 4.0
			var a := angle + by * t * t
			var r := lerpf(r0, r1, t)
			var up := Vector3(0, cos(a), sin(a))
			var side := Vector3(0, -sin(a), cos(a)) * w * lerpf(0.4, 1.0, t) * 0.5
			var now := [up * r - side + Vector3(x, 0, 0), up * r + side + Vector3(x - thick * 0.6, 0, 0)]
			if i > 0:
				quad(m, last[0], last[1], now[1], now[0], Vector3.RIGHT)
				quad(m, last[0], now[0], (now[0] as Vector3) - Vector3(thick, 0, 0), (last[0] as Vector3) - Vector3(thick, 0, 0), -side)
			last = now

	func _arm(m: String, a: Vector3, b: Vector3, sa: Vector3, sb: Vector3, x0: float, x1: float, thick: float) -> void:
		var fa := Vector3(x0, 0, 0)
		var fb := Vector3(x1, 0, 0)
		var back := Vector3(thick, 0, 0)
		quad(m, a - sa + fa, a + sa + fa, b + sb + fb, b - sb + fb, Vector3.RIGHT)
		quad(m, a + sa + fa, b + sb + fb, b + sb + fb - back, a + sa + fa - back, sa)
		quad(m, a - sa + fa, b - sb + fb, b - sb + fb - back, a - sa + fa - back, -sa)

	func done() -> ArrayMesh:
		var mesh := ArrayMesh.new()
		for m: String in parts:
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = parts[m][0]
			arr[Mesh.ARRAY_NORMAL] = parts[m][1]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(mesh.get_surface_count() - 1, Rims._mat(m))
		return mesh
