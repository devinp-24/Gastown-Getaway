class_name Campus
extends RefCounted
## UBC's buildings that are modelled properly rather than extruded from the map: Chaucer Hall,
## the Marine Drive residences, ICICS (Computer Science) with Dempster next door, Rec North,
## the outdoor basketball court, the Rose Garden and the Exchange residence. Worked out from photos and from their
## real outlines in OpenStreetMap; scripts/landmarks.gd calls them.
##
## Each one is written in campus coordinates: metres from the middle of its outline, x across
## the malls (towards Wesbrook Mall), z down them (towards 16th Avenue). frame() puts it there.
## Kit collects walls, windows and boxes into one mesh with a surface per material, so a
## building is a handful of draw calls however many windows it has. Windows are holes with
## glass set back in them, never panes laid on a wall: those would flicker in the distance.

const ACROSS := Vector2(0.885, -0.4656)
const DOWN := Vector2(0.4656, 0.885)
const FAR := 1500.0  # like the rest of the buildings out here (vancouver.gd)
const NEAR := 220.0  # railings, mullions and other small things

const TERRACOTTA := Color(0.64, 0.36, 0.23)
const BUFF := Color(0.6, 0.42, 0.29)
const CONCRETE := Color(0.7, 0.69, 0.66)
const WHITE := Color(0.9, 0.9, 0.88)
const DARK := Color(0.13, 0.13, 0.14)
const TEAL := Color(0.2, 0.37, 0.38)
const GLASS := Color(0.2, 0.28, 0.34)
const STONE := Color(0.57, 0.54, 0.47)
const WOOD := Color(0.58, 0.44, 0.3)
const HEDGE := Color(0.16, 0.32, 0.12)

static var _mats := {}


## Gathers geometry: a surface for each material.
class Kit:
	var parts := {}  # material -> [points, normals, colours, uvs, indices]
	var solid := PackedVector3Array()
	var rng := RandomNumberGenerator.new()

	## A flat four-sided piece seen from the side `out` points to. a to b is its bottom edge,
	## c above b and d above a. `u`: metres along the wall where a is, so patterns run on.
	func quad(mat: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3, colour: Color, u := 0.0) -> void:
		if not parts.has(mat):
			parts[mat] = [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedVector2Array(), PackedInt32Array()]
		var p: Array = parts[mat]
		var i: int = p[0].size()
		var n := (b - a).cross(d - a).normalized()
		var flip := n.dot(out) > 0.0
		if not flip:
			n = -n
		p[0].append_array(PackedVector3Array([a, b, c, d]))
		p[1].append_array(PackedVector3Array([n, n, n, n]))
		p[2].append_array(PackedColorArray([colour, colour, colour, colour]))
		var w := a.distance_to(b)
		if absf(n.y) > 0.7:  # flat: the pattern goes by where it is
			p[3].append_array(PackedVector2Array([Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z), Vector2(d.x, d.z)]))
		else:
			p[3].append_array(PackedVector2Array([Vector2(u, -a.y), Vector2(u + w, -b.y), Vector2(u + w, -c.y), Vector2(u, -d.y)]))
		p[4].append_array(PackedInt32Array([i, i + 2, i + 1, i, i + 3, i + 2]) if flip else PackedInt32Array([i, i + 1, i + 2, i, i + 2, i + 3]))

	func wall(mat: String, a: Vector2, b: Vector2, y0: float, y1: float, out: Vector2, colour: Color, u := 0.0) -> void:
		if y1 - y0 > 0.001 and a.distance_squared_to(b) > 0.0001:
			quad(mat, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y), Vector3(a.x, y1, a.y), Vector3(out.x, 0, out.y), colour, u)

	func box(mat: String, at: Vector3, size: Vector3, colour: Color, turn := Basis()) -> void:
		var h := size * 0.5
		for f: Array in [[Vector3.RIGHT, Vector3.BACK], [Vector3.LEFT, Vector3.BACK], [Vector3.BACK, Vector3.RIGHT],
				[Vector3.FORWARD, Vector3.RIGHT], [Vector3.UP, Vector3.RIGHT], [Vector3.DOWN, Vector3.RIGHT]]:
			var n: Vector3 = f[0]
			var s: Vector3 = f[1]
			var t := n.cross(s).abs()
			var m := n * h
			var x := s * h
			var y := t * h
			quad(mat, at + turn * (m - x - y), at + turn * (m + x - y), at + turn * (m + x + y), at + turn * (m - x + y), turn * n, colour)

	## Metres of wall from a to b between y0 and y1 with one window in it, set back by `deep`.
	## `win`: the window's left edge, sill, width and height within that.
	func window(mat: String, a: Vector2, b: Vector2, y0: float, y1: float, out: Vector2, colour: Color, win: Rect2, glass: Color,
			deep := 0.14, u := 0.0, lit := 0.4) -> void:
		var way := (b - a).normalized()
		var l := a.distance_to(b)
		var x0 := win.position.x
		var x1 := win.end.x
		var g0 := y0 + win.position.y
		var g1 := y0 + win.end.y
		wall(mat, a, b, y0, g0, out, colour, u)
		wall(mat, a, b, g1, y1, out, colour, u)
		wall(mat, a, a + way * x0, g0, g1, out, colour, u)
		wall(mat, a + way * x1, b, g0, g1, out, colour, u + x1)
		var p := a + way * x0
		var q := a + way * x1
		var back := out * -deep
		var edge := colour.darkened(0.25)
		quad("plain", _v(p, g0), _v(q, g0), _v(q + back, g0), _v(p + back, g0), Vector3.UP, edge)
		quad("plain", _v(p, g1), _v(q, g1), _v(q + back, g1), _v(p + back, g1), Vector3.DOWN, edge)
		quad("plain", _v(p, g0), _v(p + back, g0), _v(p + back, g1), _v(p, g1), Vector3(way.x, 0, way.y), edge)
		quad("plain", _v(q, g0), _v(q + back, g0), _v(q + back, g1), _v(q, g1), Vector3(-way.x, 0, -way.y), edge)
		wall("lit" if rng.randf() < lit else "glass", p + back, q + back, g0, g1, out, glass * rng.randf_range(0.85, 1.15))

	static func _v(p: Vector2, y: float) -> Vector3:
		return Vector3(p.x, y, p.y)

	## A flat polygon, seen from above (or from below).
	func slab(mat: String, poly: PackedVector2Array, y: float, colour: Color, up := true) -> void:
		var idx := Geometry2D.triangulate_polygon(poly)
		if idx.is_empty():
			push_error("campus: a roof that can't be cut into triangles")
			return
		if not parts.has(mat):
			parts[mat] = [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedVector2Array(), PackedInt32Array()]
		var p: Array = parts[mat]
		var base: int = p[0].size()
		for q in poly:
			p[0].append(Vector3(q.x, y, q.y))
			p[1].append(Vector3.UP if up else Vector3.DOWN)
			p[2].append(colour)
			p[3].append(q)
		for k in range(0, idx.size(), 3):
			var a := poly[idx[k]]
			var b := poly[idx[k + 1]]
			var c := poly[idx[k + 2]]
			var turned := (b - a).cross(c - a) > 0.0  # clockwise from above is the front
			var order := [0, 1, 2] if turned == up else [0, 2, 1]
			for o: int in order:
				p[4].append(base + idx[k + o])

	## A round thing: a post, a rim, a planter. `r1`: radius at the top.
	func tube(mat: String, at: Vector3, r: float, h: float, colour: Color, sides := 8, r1 := -1.0, cap := true) -> void:
		var top := r if r1 < 0.0 else r1
		var ring := PackedVector2Array()
		for i in sides:
			var a := Vector2.from_angle(TAU * i / sides)
			var b := Vector2.from_angle(TAU * (i + 1) / sides)
			var m := (a + b) * 0.5
			quad(mat, at + Vector3(a.x * r, 0, a.y * r), at + Vector3(b.x * r, 0, b.y * r), at + Vector3(b.x * top, h, b.y * top),
					at + Vector3(a.x * top, h, a.y * top), Vector3(m.x, 0, m.y), colour)
			ring.append(Vector2(at.x, at.z) + a * top)
		if cap and top > 0.01:
			slab(mat, ring, at.y + h, colour)

	## A bar from one point to another.
	func bar(mat: String, a: Vector3, b: Vector3, thick: float, colour: Color) -> void:
		var d := b - a
		var z := d.normalized()
		var x := (Vector3.UP if absf(z.y) < 0.9 else Vector3.RIGHT).cross(z).normalized()
		box(mat, (a + b) * 0.5, Vector3(thick, thick, d.length()), colour, Basis(x, z.cross(x), z))

	## Cars stop here: the outline of a building up to `h`, and its roof.
	func stop(poly: PackedVector2Array, h: float, y0 := 0.0) -> void:
		var turn := _way_round(poly)
		for i in poly.size():
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			var tri := [Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, h, b.y), Vector3(a.x, y0, a.y), Vector3(b.x, h, b.y), Vector3(a.x, h, a.y)]
			if turn < 0.0:
				tri.reverse()
			solid.append_array(PackedVector3Array(tri))
		for i in Geometry2D.triangulate_polygon(poly):
			solid.append(Vector3(poly[i].x, h, poly[i].y))

	static func _way_round(poly: PackedVector2Array) -> float:
		var s := 0.0
		for i in poly.size():
			s += poly[i].cross(poly[(i + 1) % poly.size()])
		return s

	## The same shape with no materials, only for shadows: one draw each time the sun's shadow
	## maps are filled, not one for every material.
	func _shadow(reach: float) -> MeshInstance3D:
		var pts := PackedVector3Array()
		var idx := PackedInt32Array()
		for m: String in parts:
			if m == "fence":
				continue
			var base := pts.size()
			pts.append_array(parts[m][0])
			for i: int in parts[m][4]:
				idx.append(base + i)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pts
		arr[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		mi.visibility_range_end = reach
		return mi

	func finish(parent: Node3D, reach: float, shadows := true) -> void:
		var mesh := ArrayMesh.new()
		for m: String in parts:
			var p: Array = parts[m]
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = p[0]
			arr[Mesh.ARRAY_NORMAL] = p[1]
			arr[Mesh.ARRAY_COLOR] = p[2]
			arr[Mesh.ARRAY_TEX_UV] = p[3]
			arr[Mesh.ARRAY_INDEX] = p[4]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(mesh.get_surface_count() - 1, Campus._mats[m])
		if mesh.get_surface_count() > 0:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.visibility_range_end = reach
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(mi)
			if shadows:
				parent.add_child(_shadow(reach))
		if not solid.is_empty():
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(solid)
			shape.backface_collision = true
			var cs := CollisionShape3D.new()
			cs.shape = shape
			var body := StaticBody3D.new()
			body.add_child(cs)
			parent.add_child(body)


# --- Setting out ----------------------------------------------------------------------------

## Turns `n` to the campus grid and moves it to the middle of the landmark's outline.
static func frame(n: Node3D, lm: Dictionary) -> void:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for q: Array in lm["footprint"]:
		var p := Vector2(q[0], q[1])
		var c := Vector2(p.dot(ACROSS), p.dot(DOWN))
		lo = lo.min(c)
		hi = hi.max(c)
	var mid := (lo + hi) * 0.5
	var at := ACROSS * mid.x + DOWN * mid.y
	n.position = Vector3(at.x, 0.0, at.y)
	n.rotation.y = -ACROSS.angle()


## The landmark's own outline, in its frame.
static func outline(n: Node3D, lm: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	var o := Vector2(n.position.x, n.position.z)
	for q: Array in lm["footprint"]:
		var p := Vector2(q[0], q[1]) - o
		var c := Vector2(p.dot(ACROSS), p.dot(DOWN))
		if out.is_empty() or (c.distance_to(out[-1]) > 0.08 and c.distance_to(out[0]) > 0.08):
			out.append(c)
	return out


static func rect(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)])


## Every side of a polygon: [from, to, the way it faces, length, metres round so far].
static func sides(poly: PackedVector2Array) -> Array:
	var turn := signf(Kit._way_round(poly))
	var out: Array = []
	var u := 0.0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var d := (b - a).normalized()
		out.append([a, b, Vector2(d.y, -d.x) * turn, a.distance_to(b), u])
		u += a.distance_to(b)
	return out


static func make_materials(land: Node) -> void:
	if not _mats.is_empty():
		return
	for k: Array in [["plain", 0.85, Vector2.ONE, null], ["brick", 0.92, Vector2(2.0, 1.04), _brick_texture()],
			["ribs", 0.55, Vector2(3.2, 3.2), _rib_texture()], ["lap", 0.85, Vector2(1.6, 1.6), _lap_texture()],
			["panel", 0.42, Vector2(2.4, 1.3), _panel_texture()], ["pavers", 0.95, Vector2(1.2, 1.2), _panel_texture(Vector2i(32, 32), 0.8)]]:
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.roughness = k[1]
		m.uv1_scale = Vector3(1.0 / (k[2] as Vector2).x, 1.0 / (k[2] as Vector2).y, 1.0)
		if k[3]:
			m.albedo_texture = k[3]
			m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		_mats[k[0]] = m
	# Charcoal brick has paler joints than bricks; painted doors shine a little.
	var dark := (_mats["brick"] as StandardMaterial3D).duplicate() as StandardMaterial3D
	dark.albedo_texture = _brick_texture(1.3, 0.6)
	_mats["cbrick"] = dark
	var door := (_mats["plain"] as StandardMaterial3D).duplicate() as StandardMaterial3D
	door.roughness = 0.35
	_mats["door"] = door
	# glass: dark at night. lit: a room with the lights on. glow: stairs and common rooms, brighter.
	# red: the painted stairwells of the Exchange residence. bulb: lamps.
	for k in ["glass", "lit", "glow", "red", "bulb"]:
		var g := StandardMaterial3D.new()
		g.vertex_color_use_as_albedo = true
		g.vertex_color_is_srgb = true
		g.metallic = 0.35
		g.metallic_specular = 0.7
		g.roughness = 0.16
		if k != "glass":
			g.emission_enabled = true
			g.emission = {"lit": Color(1.0, 0.78, 0.48), "glow": Color(1.0, 0.84, 0.58), "red": Color(1.0, 0.24, 0.12), "bulb": Color(2.2, 1.9, 1.4)}[k]
			g.emission_energy_multiplier = 0.0
			land._window_mats.append(g)
		_mats[k] = g
	var tube_light := StandardMaterial3D.new()  # on day and night: it's dark under the deck
	tube_light.albedo_color = Color(1.0, 0.96, 0.88)
	tube_light.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats["on"] = tube_light
	var f := StandardMaterial3D.new()
	f.albedo_texture = _fence_texture()
	f.albedo_color = Color(0.05, 0.05, 0.055)
	f.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA  # thins to a haze in the distance, as wire does
	f.cull_mode = BaseMaterial3D.CULL_DISABLED
	f.uv1_scale = Vector3(1.0 / 0.6, 1.0 / 0.6, 1.0)
	f.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mats["fence"] = f


## Greys that the vertex colours are multiplied by.
static func _texture(size: Vector2i, shade: Callable) -> ImageTexture:
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in size.y:
		for x in size.x:
			var s: float = shade.call(x, y)
			img.set_pixel(x, y, Color(s, s, s))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _brick_texture(joint := 0.8, face := 0.88) -> ImageTexture:
	return _texture(Vector2i(160, 128), func(x: int, y: int) -> float:
		var row := y / 16
		var along := (x + (16 if row % 2 else 0)) % 160
		if y % 16 < 2 or along % 32 < 2:
			return minf(joint, 1.0)
		return face + 0.12 * fposmod(sin(row * 12.9 + (along / 32) * 78.2) * 437.5, 1.0))


## Folded metal: ribs of different widths, as on Rec North.
static func _rib_texture() -> ImageTexture:
	var ribs := PackedInt32Array([0, 9, 14, 19, 32, 45, 50, 55, 60, 73, 86, 91, 104, 109, 114, 128])
	return _texture(Vector2i(128, 4), func(x: int, _y: int) -> float:
		for i in ribs.size() - 1:
			if x < ribs[i + 1]:
				var t := float(x - ribs[i]) / (ribs[i + 1] - ribs[i])
				return 0.5 if t < 0.16 else (1.0 if t < 0.4 else 0.8)
		return 0.8)


static func _lap_texture() -> ImageTexture:
	return _texture(Vector2i(4, 64), func(_x: int, y: int) -> float: return 0.68 if y % 8 == 7 else 0.93 + 0.07 * (1.0 - (y % 8) / 7.0))


static func _panel_texture(size := Vector2i(96, 52), joint := 0.72) -> ImageTexture:
	return _texture(size, func(x: int, y: int) -> float: return joint if x == 0 or y == 0 else 1.0)


static func _fence_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var wire := (x + y) % 16 < 2 or posmod(x - y, 16) < 2
			img.set_pixel(x, y, Color(1, 1, 1, 1.0 if wire else 0.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## White letters standing on a wall: `yaw` is the way they face.
static func letters(n: Node3D, text: String, at: Vector3, yaw: float, tall: float, colour: Color, reach := 300.0) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = UiKit.BOLD
	l.font_size = 72
	l.pixel_size = tall / 52.0
	l.modulate = colour
	l.outline_size = 0
	l.shaded = true
	l.double_sided = false
	l.position = at
	l.rotation.y = yaw
	l.visibility_range_end = reach
	n.add_child(l)
	return l


# --- Marine Drive ------------------------------------------------------------------------------

## The towers: two storeys-high slabs of terracotta on opposite sides, each under a roof that
## flies out past it, with grey concrete between and glass wrapped round the stepped corners.
const TOWER := [
	[Vector2(-8.5, 10.7), "clay"], [Vector2(4.5, 10.7), "clay"], [Vector2(4.5, 9.5), "grey"], [Vector2(9.3, 9.5), "glass"],
	[Vector2(9.3, 8.5), "glass"], [Vector2(11.2, 8.5), "glass"], [Vector2(11.2, 7.3), "glass"], [Vector2(12.4, 7.3), "glass"],
	[Vector2(12.4, 4.1), "grey"], [Vector2(12.4, -3.6), "clay"], [Vector2(12.4, -9.5), "grey"], [Vector2(8.5, -9.5), "clay"],
]


static func _tower(k: Kit, near: Kit, c: Vector2, floors: int) -> void:
	var fh := 2.85
	var h := floors * fh
	var pts := PackedVector2Array()
	var kinds: Array[String] = []
	for half in 2:
		for p: Array in TOWER:
			pts.append(c + (p[0] if half == 0 else -p[0]))
			kinds.append(p[1])
	var up := 2.3  # how far the terracotta goes on above the roof
	var i := 0
	for s: Array in sides(pts):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var kind := kinds[i]
		i += 1
		var way := (b - a).normalized()
		for f in floors:
			var y0 := f * fh
			var y1 := y0 + fh
			if f == 0:
				k.window("plain", a, b, y0, y1, out, CONCRETE.darkened(0.25), Rect2(l * 0.06, 0.3, l * 0.88, 2.2), GLASS, 0.3, 0.0, 0.7)
				continue
			match kind:
				"glass":
					k.wall("lit" if k.rng.randf() < 0.35 else "glass", a, b, y0 + 0.32, y1, out, Color(0.36, 0.47, 0.52) * k.rng.randf_range(0.85, 1.1))
					# The white edge of every floor, standing out all the way round.
					var p := a + out * 0.45 - way * 0.4
					var q := b + out * 0.45 + way * 0.4
					k.wall("plain", p, q, y0, y0 + 0.32, out, WHITE)
					k.quad("plain", Kit._v(p, y0 + 0.32), Kit._v(q, y0 + 0.32), Kit._v(b, y0 + 0.32), Kit._v(a, y0 + 0.32), Vector3.UP, WHITE)
					k.quad("plain", Kit._v(p, y0), Kit._v(q, y0), Kit._v(b, y0), Kit._v(a, y0), Vector3.DOWN, WHITE.darkened(0.3))
				"clay" when l > 10.0:
					# Windows, a strip of glass from top to bottom, windows.
					var x := 0.0
					for w: Array in [[4.0, 0.7, 2.6, false], [4.6, 0.6, 3.4, true], [l - 8.6, 0.8, 2.6, false]]:
						var from := a + way * x
						var to := from + way * float(w[0])
						if w[3]:
							k.window("plain", from, to, y0, y1, out, TERRACOTTA, Rect2(w[1], 0.0, w[2], fh - 0.4), Color(0.42, 0.52, 0.56), 0.2, x)
							k.wall("plain", from + way * float(w[1]) - out * 0.2, from + way * (float(w[1]) + float(w[2])) - out * 0.2, y1 - 0.4, y1, out, WHITE)
						else:
							k.window("plain", from, to, y0, y1, out, TERRACOTTA, Rect2(w[1], 0.55, w[2], 1.8), Color(0.42, 0.52, 0.56), 0.16, x)
						x += float(w[0])
				_:
					var colour := TERRACOTTA if kind == "clay" else CONCRETE
					if l < 2.2:
						k.wall("plain", a, b, y0, y1, out, colour)
					else:
						var n := maxi(roundi(l / 3.8), 1)
						for w in n:
							var from := a.lerp(b, float(w) / n)
							k.window("plain", from, a.lerp(b, (w + 1.0) / n), y0, y1, out, colour, Rect2(l / n * 0.18, 0.55, l / n * 0.64, 1.8),
									Color(0.42, 0.52, 0.56), 0.16)
		k.wall("plain", a, b, h, h + (up if kind == "clay" and l > 5.0 else 0.9), out, TERRACOTTA if kind == "clay" else CONCRETE)
	k.slab("plain", pts, h + 0.3, Color(0.4, 0.4, 0.4))
	for side: float in [1.0, -1.0]:
		# Behind the terracotta, and the flying roof over it.
		var x0 := c.x - 8.5 * side
		var x1 := c.x + 4.5 * side
		var z := c.y + 10.7 * side
		k.wall("plain", Vector2(x0, z - 0.3 * side), Vector2(x1, z - 0.3 * side), h + 0.3, h + up, Vector2(0, -side), TERRACOTTA)
		k.box("plain", Vector3((x0 + x1) * 0.5, h + up + 0.2, z - 3.6 * side), Vector3(15.4, 0.4, 10.6), Color(0.62, 0.56, 0.5))
		k.box("plain", Vector3((x0 + x1) * 0.5, h + up * 0.5 + 0.15, z - 4.2 * side), Vector3(9.0, up, 6.0), CONCRETE.darkened(0.15))
	k.box("plain", Vector3(c.x, h + 1.9, c.y), Vector3(9.0, 3.2, 7.0), CONCRETE.darkened(0.05))
	k.stop(pts, h)
	near.box("plain", Vector3(c.x - 14.6, 3.2, c.y - 2.5), Vector3(5.2, 0.35, 6.6), Color(0.62, 0.56, 0.5))  # the way in
	for z: float in [-5.2, 0.2]:
		near.tube("plain", Vector3(c.x - 16.6, 0, c.y + z), 0.16, 3.1, DARK)


## The low blocks: brick bays four storeys up with a black-framed window box in the middle of
## each, a top floor all in glass under a tipped-up roof, and dark glass where bays meet.
static func _low_block(k: Kit, near: Kit, poly: PackedVector2Array) -> void:
	var fh := 3.0
	var h := 5 * fh
	for s: Array in sides(poly):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var u: float = s[4]
		var way := (b - a).normalized()
		if l < 2.45:
			k.wall("brick", a, b, 0.0, 4 * fh, out, BUFF, u)
			k.wall("plain", a, b, 4 * fh, h + 0.3, out, DARK.lightened(0.12))
			continue
		var n := maxi(roundi(l / 3.4), 1) if l > 5.0 else 1
		for f in 5:
			var y0 := f * fh
			for w in n:
				var from := a.lerp(b, float(w) / n)
				var to := a.lerp(b, (w + 1.0) / n)
				var wide := l / n
				if f == 4:
					k.window("plain", from, to, y0, h + 0.3, out, DARK.lightened(0.12), Rect2(0.12, 0.3, wide - 0.24, 2.5), Color(0.4, 0.48, 0.5), 0.12, 0.0, 0.5)
				elif l < 5.0:
					k.window("plain", from, to, y0, y0 + fh, out, Color(0.34, 0.34, 0.35), Rect2(0.2, 0.5, wide - 0.4, 2.2), GLASS, 0.12)
				elif n % 2 == 1 and w == n / 2 and f > 0:
					# The window box.
					var mid := (from + to) * 0.5
					var p := mid - way * 1.25 + out * 0.55
					var q := mid + way * 1.25 + out * 0.55
					k.wall("brick", from, to, y0, y0 + fh, out, BUFF, u + wide * w)
					k.window("plain", p, q, y0, y0 + fh, out, DARK, Rect2(0.16, 0.45, 2.18, 2.1), Color(0.38, 0.46, 0.5), 0.1, 0.0, 0.5)
					k.wall("plain", mid - way * 1.25, p, y0, y0 + fh, -way, DARK)
					k.wall("plain", mid + way * 1.25, q, y0, y0 + fh, way, DARK)
				else:
					k.window("brick", from, to, y0, y0 + fh, out, BUFF, Rect2(wide * 0.5 - 0.75, 0.7, 1.5, 1.75), GLASS, 0.18, u + wide * w)
		if l > 8.0:
			# The roof over each bay, tipped up at the front.
			var p := a + out * 1.2 - way * 0.3
			var q := b + out * 1.2 + way * 0.3
			var p2 := a - out * 5.0 - way * 0.3
			var q2 := b - out * 5.0 + way * 0.3
			k.quad("plain", Kit._v(p, h + 1.15), Kit._v(q, h + 1.15), Kit._v(q2, h + 0.45), Kit._v(p2, h + 0.45), Vector3.UP, Color(0.42, 0.42, 0.43))
			k.quad("plain", Kit._v(p, h + 0.9), Kit._v(q, h + 0.9), Kit._v(q2, h + 0.2), Kit._v(p2, h + 0.2), Vector3.DOWN, WOOD)
			k.wall("plain", p, q, h + 0.9, h + 1.15, out, Color(0.6, 0.55, 0.48))
			k.quad("plain", Kit._v(p, h + 0.9), Kit._v(p2, h + 0.2), Kit._v(p2, h + 0.45), Kit._v(p, h + 1.15), Vector3(-way.x, 0, -way.y), Color(0.6, 0.55, 0.48))
			k.quad("plain", Kit._v(q, h + 0.9), Kit._v(q2, h + 0.2), Kit._v(q2, h + 0.45), Kit._v(q, h + 1.15), Vector3(way.x, 0, way.y), Color(0.6, 0.55, 0.48))
			k.wall("glass", a, b, h + 0.3, h + 0.95, out, GLASS)
			near.wall("plain", a + out * 0.03, b + out * 0.03, 0.0, 0.5, out, STONE)
	k.slab("plain", poly, h + 0.3, Color(0.45, 0.45, 0.45))
	k.stop(poly, h)


static func marine(n: Node3D, lm: Dictionary, land: Node, which: String) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = hash(which)
	var near := Kit.new()
	match which:
		"1":
			_tower(k, near, Vector2(1.2, -7.9), 18)
			_low_block(k, near, _zigzag(-11.6, 2.8, 2.1, 22.3))
		"4":
			_tower(k, near, Vector2(0.5, 0.0), 18)
			_low_block(k, near, _zigzag(-13.4, -29.9, 3.0, -10.7))
			_low_block(k, near, _zigzag(-2.0, 10.7, 16.8, 29.9))
		"5":
			_tower(k, near, Vector2(0.7, 7.8), 17)
			_low_block(k, near, _zigzag(-2.3, -22.2, 16.6, -2.8))
		_:
			_low_block(k, near, outline(n, lm))
	k.finish(n, FAR)
	near.finish(n, NEAR, false)


## A block's outline with a bay standing forward on each long side.
static func _zigzag(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	var m := (z0 + z1) * 0.5
	var half := minf((z1 - z0) * 0.5 - 1.0, 5.0)
	return PackedVector2Array([Vector2(x0 + 2.5, z0), Vector2(x1 - 2.5, z0), Vector2(x1 - 2.5, m - half), Vector2(x1, m - half), Vector2(x1, m + half),
			Vector2(x1 - 2.5, m + half), Vector2(x1 - 2.5, z1), Vector2(x0 + 2.5, z1), Vector2(x0 + 2.5, m + half), Vector2(x0, m + half),
			Vector2(x0, m - half), Vector2(x0 + 2.5, m - half)])


## The Commonsblock: one storey of glass and brick under wide timber roofs, one above another.
static func marine_commons(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 6
	for part: Array in [[rect(-10.0, -10.7, 23.6, 14.3), 4.2], [rect(-29.2, -14.2, -10.0, 7.5), 3.8]]:
		var poly: PackedVector2Array = part[0]
		var h: float = part[1]
		for s: Array in sides(poly):
			var c := maxi(roundi(float(s[3]) / 4.2), 1)
			for w in c:
				var a: Vector2 = (s[0] as Vector2).lerp(s[1], float(w) / c)
				var b: Vector2 = (s[0] as Vector2).lerp(s[1], (w + 1.0) / c)
				var wide: float = float(s[3]) / c
				if w % 4 == 3:
					k.wall("brick", a, b, 0.0, h, s[2], BUFF, w * wide)
				else:
					k.window("plain", a, b, 0.0, h, s[2], DARK, Rect2(0.15, 0.25, wide - 0.3, h - 0.6), Color(0.42, 0.46, 0.42), 0.15, 0.0, 0.8)
		k.stop(poly, h)
		var mid := (poly[0] + poly[2]) * 0.5
		var size := poly[2] - poly[0]
		k.box("plain", Vector3(mid.x, h + 0.25, mid.y), Vector3(size.x + 5.0, 0.5, size.y + 5.0), Color(0.38, 0.29, 0.24))
		k.box("plain", Vector3(mid.x, h + 1.4, mid.y), Vector3(size.x * 0.55, 1.9, size.y * 0.45), Color(0.45, 0.5, 0.48))
		k.box("plain", Vector3(mid.x, h + 2.5, mid.y), Vector3(size.x * 0.55 + 4.0, 0.35, size.y * 0.45 + 4.0), WOOD)
	k.finish(n, FAR)


# --- Chaucer Hall --------------------------------------------------------------------------------

## Four storeys round a lawn: golden brick below, cream boards above, balconies between brick
## piers under trellis roofs, and the way in off Wesbrook Mall up six steps, through a white
## arch with a fan of steel over it.
static func chaucer(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 2250
	var near := Kit.new()
	var fh := 3.05
	var h := 4 * fh
	var brick := Color(0.68, 0.42, 0.24)
	var cream := Color(0.74, 0.7, 0.6)
	var brown := Color(0.27, 0.2, 0.16)
	var poly := PackedVector2Array([Vector2(-24.2, -40.0), Vector2(24.2, -40.0), Vector2(24.2, 40.0), Vector2(13.5, 40.0), Vector2(13.5, 37.0),
			Vector2(2.8, 37.0), Vector2(2.8, -20.2), Vector2(-0.9, -20.2), Vector2(-0.9, -15.1), Vector2(-24.2, -15.1)])
	var front := -27.55  # the middle of the end that faces Wesbrook Mall
	for s: Array in sides(poly):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var way := (b - a).normalized()
		var c := maxi(roundi(l / 3.6), 1)
		var wide := l / c
		var street := out.x < -0.9 and a.x < -20.0
		for w in c:
			var from := a.lerp(b, float(w) / c)
			var to := a.lerp(b, (w + 1.0) / c)
			var mid := (from + to) * 0.5
			# Pairs of bays with balconies, between the plain ones.
			var balcony := l > 12.0 and not street and w % 5 in [1, 2] and w < c - 1
			for f in 4:
				var y0 := f * fh
				var low := f < 2 or (balcony and f < 3) or (street and absf(mid.y - front) < 7.5 and f < 2)
				var win := Rect2(wide * 0.5 - 1.15, 0.25, 2.3, 2.3) if balcony else Rect2(wide * 0.5 - 0.95, 0.75, 1.9, 1.75)
				if l < 5.5:
					win = Rect2(wide * 0.5 - 0.6, 0.75, 1.2, 1.75)
				var u: float = float(s[4]) + wide * w
				if street and f == 0 and absf(mid.y - front) < 1.9:
					k.wall("brick", from, to, y0, y0 + fh, out, brick, u)  # the front door is here
				else:
					k.window("brick" if low else "lap", from, to, y0, y0 + fh, out, brick if low else cream, win, Color(0.45, 0.52, 0.55), 0.12, u)
					# White frames, and the bars across them.
					var g := out * -0.07
					near.wall("plain", mid - way * 0.05 + g, mid + way * 0.05 + g, y0 + win.position.y, y0 + win.end.y, out, WHITE)
					near.wall("plain", mid - way * win.size.x * 0.5 + g, mid + way * win.size.x * 0.5 + g, y0 + win.end.y - 0.55, y0 + win.end.y - 0.47, out, WHITE)
				if balcony and f > 0:
					var edge := mid + out * 1.35
					k.box("plain", Vector3(mid.x + out.x * 0.7, y0 - 0.02, mid.y + out.y * 0.7), Vector3(absf(way.x) * wide + absf(out.x) * 1.4, 0.24, absf(way.y) * wide + absf(out.y) * 1.4), WHITE)
					near.bar("plain", Vector3(edge.x - way.x * wide * 0.5, y0 + 1.1, edge.y - way.y * wide * 0.5), Vector3(edge.x + way.x * wide * 0.5, y0 + 1.1, edge.y + way.y * wide * 0.5), 0.07, WHITE)
					for r in 13:
						var p := edge + way * wide * (r / 12.0 - 0.5)
						near.bar("plain", Vector3(p.x, y0 + 0.1, p.y), Vector3(p.x, y0 + 1.1, p.y), 0.035, WHITE)
			if balcony:
				# Brick piers either side, and a trellis roof on brackets.
				for e: Vector2 in ([from, to] if w % 5 == 2 else [from]):
					var at := e + out * 0.7
					k.box("brick", Vector3(at.x, fh * 1.5 + 0.2, at.y), Vector3(0.55 if absf(way.x) > 0.5 else 1.4, fh * 3.0 + 0.4, 0.55 if absf(way.y) > 0.5 else 1.4), brick)
				var top := mid + out * 0.9
				k.box("plain", Vector3(top.x, h + 0.55, top.y), Vector3(absf(way.x) * wide + absf(out.x) * 2.6, 0.22, absf(way.y) * wide + absf(out.y) * 2.6), brown)
				for r in 4:
					var p := from + way * wide * (r + 0.5) / 4.0
					near.bar("plain", Vector3(p.x, h - 1.0, p.y), Vector3(p.x + out.x * 1.9, h + 0.45, p.y + out.y * 1.9), 0.14, brown)
		# A white course between brick and boards, and the eaves.
		k.wall("plain", a + out * 0.08, b + out * 0.08, 2 * fh - 0.12, 2 * fh + 0.16, out, WHITE)
		k.quad("plain", Kit._v(a, 2 * fh + 0.16), Kit._v(b, 2 * fh + 0.16), Kit._v(b + out * 0.08, 2 * fh + 0.16), Kit._v(a + out * 0.08, 2 * fh + 0.16), Vector3.UP, WHITE)
	var eaves := Geometry2D.offset_polygon(poly, 0.75, Geometry2D.JOIN_MITER)[0]
	for s: Array in sides(eaves):
		k.wall("plain", s[0], s[1], h, h + 0.42, s[2], brown)
	k.slab("plain", eaves, h, brown.lightened(0.1), false)
	k.slab("plain", eaves, h + 0.42, Color(0.25, 0.27, 0.31))
	k.stop(poly, h)

	# The way in. West is out to the street.
	var wall := -24.2
	var deck := 0.96
	var pale := Color(0.86, 0.83, 0.75)
	for side: float in [-1.0, 1.0]:
		# The front garden, held up by a low brick wall with a hedge along it.
		var z0 := front + side * 2.9
		var z1 := front + side * 12.3
		k.box("brick", Vector3(wall - 1.35, deck * 0.5, (z0 + z1) * 0.5), Vector3(2.7, deck, absf(z1 - z0)), brick.darkened(0.12))
		k.box("plain", Vector3(wall - 2.1, deck + 0.35, (z0 + side * 4.6 + z1) * 0.5), Vector3(0.9, 0.7, absf(z1 - z0) - 4.6), HEDGE)
		k.box("plain", Vector3(wall - 0.6, deck + 0.3, (z0 + z1) * 0.5), Vector3(0.9, 0.6, absf(z1 - z0)), HEDGE.lightened(0.05))
		# The sign on each side: burgundy, in a stone surround.
		var z := front + side * 5.1
		k.box("plain", Vector3(wall - 2.45, deck + 0.42, z), Vector3(0.5, 0.84, 4.3), pale)
		k.box("plain", Vector3(wall - 2.45, deck + 0.92, z), Vector3(0.75, 0.16, 4.7), pale.darkened(0.12))
		k.box("plain", Vector3(wall - 2.68, deck + 0.42, z), Vector3(0.1, 0.5, 3.5), Color(0.33, 0.09, 0.09))
		letters(n, "CHAUCER HALL" if side > 0.0 else "2250 WESBROOK MALL", Vector3(wall - 2.76, deck + 0.42, z), -PI * 0.5, 0.26 if side > 0.0 else 0.22, Color(0.96, 0.93, 0.86), 120.0)
		# Brick cheeks down the steps, a pier with an urn at the top of each.
		k.quad("brick", Vector3(wall - 2.7, 0, z0), Vector3(wall - 5.0, 0, z0), Vector3(wall - 5.0, 0.75, z0), Vector3(wall - 2.7, deck + 0.75, z0), Vector3(0, 0, -side), brick)
		var outer := z0 + side * 0.6
		k.quad("brick", Vector3(wall - 2.7, 0, outer), Vector3(wall - 5.0, 0, outer), Vector3(wall - 5.0, 0.75, outer), Vector3(wall - 2.7, deck + 0.75, outer), Vector3(0, 0, side), brick)
		k.quad("plain", Vector3(wall - 2.7, deck + 0.75, z0), Vector3(wall - 5.0, 0.75, z0), Vector3(wall - 5.0, 0.75, outer), Vector3(wall - 2.7, deck + 0.75, outer), Vector3.UP, pale)
		k.wall("brick", Vector2(wall - 5.0, z0), Vector2(wall - 5.0, outer), 0.0, 0.75, Vector2(-1, 0), brick)
		k.box("brick", Vector3(wall - 2.3, deck + 0.55, z0 + side * 0.3), Vector3(0.8, 1.1, 0.8), brick)
		k.box("plain", Vector3(wall - 2.3, deck + 1.18, z0 + side * 0.3), Vector3(1.05, 0.16, 1.05), pale)
		near.tube("plain", Vector3(wall - 2.3, deck + 1.26, z0 + side * 0.3), 0.22, 0.34, pale.darkened(0.25), 10, 0.62)
		# The arch's posts, and the ladders of steel beside them.
		var post := front + side * 1.75
		k.box("plain", Vector3(wall - 1.9, deck + 1.55, post), Vector3(0.38, 3.1, 0.38), pale)
		for r in 6:
			near.bar("plain", Vector3(wall - 1.9, deck + 0.4 + r * 0.45, post + side * 0.2), Vector3(wall - 1.9, deck + 0.55 + r * 0.45, post + side * 0.75), 0.05, Color(0.32, 0.33, 0.35))
		near.bar("plain", Vector3(wall - 1.9, deck, post + side * 0.75), Vector3(wall - 1.9, deck + 2.9, post + side * 0.75), 0.06, Color(0.32, 0.33, 0.35))
	for r in 6:
		var x := wall - 2.7 - r * 0.38
		k.box("plain", Vector3(x - 0.19, (deck - r * 0.16) * 0.5, front), Vector3(0.38, deck - r * 0.16, 5.8), Color(0.62, 0.6, 0.55))
	k.box("plain", Vector3(wall - 1.35, deck * 0.5, front), Vector3(2.7, deck, 5.8), Color(0.62, 0.6, 0.55))
	# The curved canopy.
	var steps := 8
	for i in steps:
		var t0 := float(i) / steps * 2.0 - 1.0
		var t1 := (i + 1.0) / steps * 2.0 - 1.0
		var p := Vector2(front + t0 * 2.75, deck + 3.05 + 0.5 * (1.0 - t0 * t0))
		var q := Vector2(front + t1 * 2.75, deck + 3.05 + 0.5 * (1.0 - t1 * t1))
		for y: float in [0.0, 0.34]:
			k.quad("plain", Vector3(wall, p.y + y, p.x), Vector3(wall, q.y + y, q.x), Vector3(wall - 2.6, q.y + y, q.x), Vector3(wall - 2.6, p.y + y, p.x), Vector3.UP if y > 0.0 else Vector3.DOWN, pale)
		k.quad("plain", Vector3(wall - 2.6, p.y, p.x), Vector3(wall - 2.6, q.y, q.x), Vector3(wall - 2.6, q.y + 0.34, q.x), Vector3(wall - 2.6, p.y + 0.34, p.x), Vector3.LEFT, pale)
	# The fan of steel over it: uprights that rise to the middle, crossed by slanting bars.
	var steel := Color(0.36, 0.38, 0.4)
	for i in range(-5, 6):
		var z := front + i * 0.3
		var y0 := deck + 3.7 - 0.02 * i * i
		var tall := 2.2 - absf(i) * 0.33
		near.bar("plain", Vector3(wall - 1.9, y0, z), Vector3(wall - 1.9, y0 + tall, z), 0.08, steel)
		if i != 0:
			near.bar("plain", Vector3(wall - 1.9, y0 + tall * 0.75, z), Vector3(wall - 1.9, y0 + tall * 0.75 - 0.35, z - signf(i) * 0.6), 0.06, steel)
			near.bar("plain", Vector3(wall - 1.9, y0 + tall * 0.35, z), Vector3(wall - 1.9, y0 + tall * 0.35 - 0.3, z - signf(i) * 0.6), 0.06, steel)
	# The door.
	k.box("plain", Vector3(wall - 0.05, deck + 1.3, front), Vector3(0.12, 2.6, 2.6), DARK)
	k.box("lit", Vector3(wall - 0.13, deck + 1.15, front - 0.58), Vector3(0.06, 1.9, 0.95), Color(0.35, 0.36, 0.34))
	k.box("lit", Vector3(wall - 0.13, deck + 1.15, front + 0.58), Vector3(0.06, 1.9, 0.95), Color(0.35, 0.36, 0.34))
	# The lawn in the courtyard, hedged along the walls, with white gates onto it.
	k.slab("plain", rect(-22.0, -11.5, -0.2, 36.0), 0.06, Color(0.25, 0.38, 0.14))
	k.box("plain", Vector3(1.4, 0.45, 9.0), Vector3(1.0, 0.9, 53.0), HEDGE)
	k.box("plain", Vector3(-12.5, 0.45, -13.6), Vector3(20.0, 0.9, 1.0), HEDGE)
	for z: float in [-6.0, 8.0, 22.0]:
		for side: float in [-1.4, 1.4]:
			near.box("plain", Vector3(0.4, 1.2, z + side), Vector3(0.4, 2.4, 0.4), WHITE)
		for r in 7:
			near.box("plain", Vector3(0.4, 2.5, z - 1.8 + r * 0.6), Vector3(1.8, 0.12, 0.12), WHITE)
		near.box("plain", Vector3(0.4, 2.62, z), Vector3(1.2, 0.35, 3.4), Color(0.44, 0.34, 0.52))  # wisteria
	k.stop(rect(wall - 2.75, front - 12.3, wall, front - 2.9), 1.7)
	k.stop(rect(wall - 2.75, front + 2.9, wall, front + 12.3), 1.7)
	k.stop(rect(wall - 5.0, front - 3.5, wall, front + 3.5), 1.2)
	k.finish(n, FAR)
	near.finish(n, NEAR, false)


# --- Computer Science ------------------------------------------------------------------------------

## ICICS: the concrete building on Main Mall, with its bands of teal glass and the glass
## stairwell over the front door, and the silver X-Wing behind it, seven storeys, with a glass
## stair tower on Agronomy Road.
static func icics(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 2366
	var near := Kit.new()
	var fh := 3.9
	var stone := Color(0.6, 0.575, 0.53)
	# Main Mall side. Ground floor behind columns, two floors of teal bays standing out over
	# it, then deep-set windows under a heavy top.
	var old := PackedVector2Array([Vector2(-34.2, -33.5), Vector2(12.4, -33.5), Vector2(12.4, 10.5), Vector2(2.3, 10.5), Vector2(2.3, 35.4), Vector2(-34.0, 35.4)])
	var door := -9.4
	for s: Array in sides(old):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var c := maxi(roundi(float(s[3]) / 4.6), 1)
		var wide := float(s[3]) / c
		for w in c:
			var from := a.lerp(b, float(w) / c)
			var to := a.lerp(b, (w + 1.0) / c)
			k.window("plain", from, to, 0.0, fh, out, stone, Rect2(0.45, 0.9, wide - 0.9, 2.2), GLASS, 0.5, 0.0, 0.5)
			for f in [1, 2]:
				k.window("plain", from, to, f * fh, (f + 1) * fh, out, stone, Rect2(0.4, 0.8, wide - 0.8, 2.5), TEAL, 0.45)
			k.window("plain", from, to, 3 * fh, 4 * fh + 1.0, out, stone, Rect2(0.35, 0.5, wide - 0.7, 2.0), GLASS, 0.9)
	k.slab("plain", old, 4 * fh + 0.4, Color(0.5, 0.49, 0.47))
	k.stop(old, 4 * fh)
	for bay: Array in [[-31.0, door - 5.2], [door + 5.2, 30.0]]:
		var x := -34.1 - 1.7
		var z0: float = bay[0]
		var z1: float = bay[1]
		var c := roundi((z1 - z0) / 2.3)
		k.wall("plain", Vector2(x, z0), Vector2(x, z1), fh - 0.2, fh + 0.9, Vector2.LEFT, WHITE)
		k.wall("plain", Vector2(x, z0), Vector2(x, z1), 3 * fh - 0.2, 3 * fh + 0.5, Vector2.LEFT, WHITE)
		for i in c:
			var p := lerpf(z0, z1, float(i) / c)
			var q := lerpf(z0, z1, (i + 1.0) / c)
			for f in 2:
				var y := fh + 0.9 + f * 3.4
				var top := y + (3.4 if f == 0 else 2.4)
				k.wall("plain", Vector2(x, p), Vector2(x, p + 0.12), y, top, Vector2.LEFT, WHITE)
				k.wall("lit" if k.rng.randf() < 0.4 else "glass", Vector2(x + 0.05, p + 0.12), Vector2(x + 0.05, q), y, y + 1.1, Vector2.LEFT, Color(0.3, 0.52, 0.51))
				k.wall("lit" if k.rng.randf() < 0.4 else "glass", Vector2(x + 0.05, p + 0.12), Vector2(x + 0.05, q), y + 1.1, top, Vector2.LEFT, Color(0.17, 0.31, 0.33))
		for e: Array in [[z0, -1.0], [z1, 1.0]]:
			k.wall("glass", Vector2(x, e[0]), Vector2(-34.0, e[0]), fh + 0.9, 3 * fh - 0.2, Vector2(0, e[1]), Color(0.3, 0.52, 0.51))
			k.wall("plain", Vector2(x, e[0]), Vector2(-34.0, e[0]), fh - 0.2, fh + 0.9, Vector2(0, e[1]), WHITE)
			k.wall("plain", Vector2(x, e[0]), Vector2(-34.0, e[0]), 3 * fh - 0.2, 3 * fh + 0.5, Vector2(0, e[1]), WHITE)
		k.quad("plain", Vector3(x, fh - 0.2, z0), Vector3(x, fh - 0.2, z1), Vector3(-34.0, fh - 0.2, z1), Vector3(-34.0, fh - 0.2, z0), Vector3.DOWN, stone.darkened(0.2))
		k.quad("plain", Vector3(x, 3 * fh + 0.5, z0), Vector3(x, 3 * fh + 0.5, z1), Vector3(-34.0, 3 * fh + 0.5, z1), Vector3(-34.0, 3 * fh + 0.5, z0), Vector3.UP, WHITE)
	# The glass over the front door, with its rounded top.
	var gx := -36.2
	var g := 4 * fh + 1.2
	for i in 8:
		var t0 := i / 8.0 * 2.0 - 1.0
		var t1 := (i + 1.0) / 8.0 * 2.0 - 1.0
		var y0 := g + 1.5 * (1.0 - t0 * t0)
		var y1 := g + 1.5 * (1.0 - t1 * t1)
		var z0 := door + t0 * 3.9
		var z1 := door + t1 * 3.9
		k.quad("lit", Vector3(gx, 5.0, z0), Vector3(gx, 5.0, z1), Vector3(gx, y1, z1), Vector3(gx, y0, z0), Vector3.LEFT, Color(0.33, 0.47, 0.48))
		k.quad("plain", Vector3(gx, y0, z0), Vector3(gx, y1, z1), Vector3(-30.0, y1, z1), Vector3(-30.0, y0, z0), Vector3.UP, WHITE)
		near.bar("plain", Vector3(gx - 0.05, 5.0, z0), Vector3(gx - 0.05, y0, z0), 0.09, WHITE)
	for y: float in [7.2, 9.4, 11.6, 13.8, 16.0]:
		near.bar("plain", Vector3(gx - 0.05, y, door - 3.9), Vector3(gx - 0.05, y, door + 3.9), 0.09, WHITE)
	for side: float in [-1.0, 1.0]:
		k.quad("glass", Vector3(gx, 0.9, door + side * 3.9), Vector3(-33.0, 0.9, door + side * 3.9), Vector3(-33.0, g, door + side * 3.9), Vector3(gx, g, door + side * 3.9), Vector3(0, 0, side), Color(0.33, 0.47, 0.48))
	# The porch: a white frame of thin steel, six doors under it, up a flight of steps.
	var px := -40.0
	k.box("plain", Vector3((px + gx) * 0.5, 0.45, door), Vector3(gx - px + 1.0, 0.9, 11.0), STONE)
	for r in 5:
		k.box("plain", Vector3(px - 0.5 - (r + 0.5) * 0.36, (0.9 - (r + 1) * 0.15) * 0.5, door), Vector3(0.36, 0.9 - (r + 1) * 0.15, 8.4), Color(0.62, 0.57, 0.52))
	for side: float in [-1.0, 1.0]:
		k.box("plain", Vector3(px - 1.2, 0.65, door + side * 5.0), Vector3(2.4, 1.3, 1.2), Color(0.62, 0.55, 0.5))
		k.box("plain", Vector3(px, 2.9, door + side * 3.9), Vector3(0.24, 4.0, 0.24), WHITE)
		k.box("glass", Vector3((px + gx) * 0.5, 2.7, door + side * 3.9), Vector3(gx - px, 3.4, 0.08), Color(0.45, 0.58, 0.6))
	k.box("glass", Vector3(px + 0.05, 2.7, door), Vector3(0.08, 3.4, 7.8), Color(0.4, 0.52, 0.54))
	for i in 7:
		near.box("plain", Vector3(px - 0.03, 2.1, door - 3.3 + i * 1.1), Vector3(0.12, 2.4, 0.12), WHITE)
	near.box("plain", Vector3(px - 0.03, 3.3, door), Vector3(0.12, 0.14, 7.6), WHITE)
	k.box("plain", Vector3((px + gx) * 0.5 - 0.6, 6.0, door), Vector3(gx - px + 1.6, 0.18, 9.4), WHITE)
	k.box("plain", Vector3((px + gx) * 0.5 - 0.6, 4.6, door), Vector3(gx - px + 1.6, 0.14, 9.4), WHITE)
	for i in 8:
		var z := door - 4.6 + i * 1.15
		near.bar("plain", Vector3(px - 1.4, 4.6, z), Vector3(px - 1.4, 6.0, z + 1.15), 0.08, WHITE)
		near.bar("plain", Vector3(px - 1.4, 6.0, z), Vector3(px - 1.4, 4.6, z + 1.15), 0.08, WHITE)
	letters(n, "ICICS/CS BUILDING", Vector3(px - 0.12, 4.0, door), -PI * 0.5, 0.42, WHITE, 160.0)
	# The blue board beside the steps.
	k.box("plain", Vector3(px - 1.4, 1.35, door + 9.0), Vector3(0.16, 1.7, 2.6), Color(0.05, 0.15, 0.36))
	letters(n, "ICICS/CS", Vector3(px - 1.5, 1.7, door + 9.0), -PI * 0.5, 0.42, Color(1, 1, 1), 160.0)
	letters(n, "2366 Main Mall", Vector3(px - 1.5, 1.1, door + 9.0), -PI * 0.5, 0.24, Color(0.85, 0.9, 1.0), 120.0)
	k.stop(rect(px - 2.4, door - 5.6, -34.0, door + 5.6), 5.0)
	k.stop(rect(px - 1.55, door + 7.7, px - 1.25, door + 10.3), 2.2)

	# The X-Wing.
	var silver := Color(0.8, 0.81, 0.83)
	var tall := 7 * fh + 1.4
	var xw := rect(12.4, -33.4, 35.3, 37.0)
	for s: Array in sides(xw):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var long := l > 40.0
		var c := roundi(l / 4.4)
		var wide := l / c
		for f in 7:
			var y0 := f * fh
			var y1 := y0 + fh if f < 6 else tall
			for w in c:
				var from := a.lerp(b, float(w) / c)
				var to := a.lerp(b, (w + 1.0) / c)
				var mid := (from + to) * 0.5
				var u := float(s[4]) + w * wide
				# The end by the corner on Agronomy Road is blank, between the stairs and the street.
				var blank := out.y > 0.9 and mid.x > 22.5
				if blank:
					k.wall("panel", from, to, y0, y1, out, silver, u)
				elif f == 0:
					k.window("plain", from, to, y0, y1, out, Color(0.35, 0.36, 0.37), Rect2(0.15, 0.2, wide - 0.3, 3.1), GLASS, 0.6, 0.0, 0.8)
				elif f < 3:  # the two floors of long windows
					k.window("panel", from, to, y0, y1, out, silver, Rect2(0.0, 1.2, wide, 1.7), GLASS, 0.18, u, 0.55)
				elif long:
					k.window("panel", from, to, y0, y1, out, silver, Rect2(0.5, 1.1, 3.0, 1.75), Color(0.3, 0.42, 0.46), 0.14, u, 0.5)
				else:
					k.window("panel", from, to, y0, y1, out, silver, Rect2(0.4, 1.0, wide - 0.8, 1.9), Color(0.3, 0.42, 0.46), 0.14, u, 0.5)
					# Dark shades over the windows at the end.
					k.box("plain", Vector3(mid.x + out.x * 0.45, y0 + 3.05, mid.y + out.y * 0.45), Vector3(wide - 0.5, 0.16, 0.9), DARK)
	k.slab("plain", xw, tall - 0.6, Color(0.55, 0.56, 0.57))
	k.box("panel", Vector3(23.0, tall + 0.8, 0.0), Vector3(11.0, 3.0, 34.0), silver.darkened(0.12))
	k.stop(xw, tall)
	# The stair tower.
	var st := PackedVector2Array([Vector2(23.9, 37.0), Vector2(23.9, 40.6), Vector2(30.4, 40.6), Vector2(30.4, 37.0)])
	var high := tall - 0.9
	for s: Array in sides(st):
		if (s[2] as Vector2).y < -0.5:
			continue
		var c := roundi(float(s[3]) / 1.62)
		for f in 14:
			var y0 := f * high / 14.0
			for w in c:
				k.wall("lit" if (f + w) % 3 else "glass", (s[0] as Vector2).lerp(s[1], float(w) / c), (s[0] as Vector2).lerp(s[1], (w + 1.0) / c),
						y0, y0 + high / 14.0, s[2], Color(0.34, 0.47, 0.47) * k.rng.randf_range(0.88, 1.1))
		for f in 15:
			var y := f * high / 14.0
			near.bar("plain", Kit._v(s[0] + s[2] * 0.03, y), Kit._v(s[1] + s[2] * 0.03, y), 0.09, WHITE)
		for w in c + 1:
			var p: Vector2 = (s[0] as Vector2).lerp(s[1], float(w) / c) + s[2] * 0.03
			near.bar("plain", Kit._v(p, 0.0), Kit._v(p, high), 0.08, WHITE)
	k.slab("plain", st, high, WHITE)
	# The flights inside, zigzagging up behind the glass.
	for f in 7:
		for side in 2:
			var y := f * fh + side * fh * 0.5
			var from := Vector3(24.6 if side == 0 else 29.7, y + 0.2, 40.68)
			var to := Vector3(29.7 if side == 0 else 24.6, y + fh * 0.5 + 0.2, 40.68)
			if to.y < high:
				near.bar("plain", from, to, 0.22, Color(0.55, 0.57, 0.58))
	k.stop(st, high)
	# Its door, a canopy down the lane, and the round room at the other end.
	k.box("plain", Vector3(33.2, 3.3, 38.6), Vector3(5.4, 0.25, 3.4), WHITE)
	k.box("plain", Vector3(36.6, 3.6, 16.0), Vector3(2.6, 0.2, 38.0), WHITE)
	k.box("lit", Vector3(33.0, 1.4, 37.06), Vector3(3.4, 2.5, 0.1), Color(0.4, 0.5, 0.5))
	var drum := PackedVector2Array([Vector2(31.0, -33.4), Vector2(31.0, -35.5), Vector2(30.5, -36.8), Vector2(25.8, -39.4), Vector2(18.6, -39.5), Vector2(17.4, -38.9), Vector2(16.8, -37.9), Vector2(16.8, -33.4)])
	for s: Array in sides(drum):
		if (s[2] as Vector2).y > 0.9:
			continue
		for f in 2:
			k.window("panel", s[0], s[1], f * fh, (f + 1) * fh, s[2], silver, Rect2(float(s[3]) * 0.08, 0.7, float(s[3]) * 0.84, 2.5), GLASS, 0.15, 0.0, 0.6)
	k.slab("plain", drum, 2 * fh, Color(0.55, 0.56, 0.57))
	k.stop(drum, 2 * fh)
	k.finish(n, FAR)
	near.finish(n, NEAR, false)


## Hugh Dempster Pavilion, beside it: a zinc-wrapped box with rounded edges, held out over a
## wall of glass.
static func dempster(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 6245
	var grey := Color(0.62, 0.61, 0.59)
	var zinc := Color(0.6, 0.62, 0.65)
	var body := rect(-9.4, -18.3, 9.5, 14.2)
	for s: Array in sides(body):
		var c := maxi(roundi(float(s[3]) / 2.7), 1)
		var wide := float(s[3]) / c
		var front: bool = (s[2] as Vector2).y > 0.9
		for w in c:
			var a: Vector2 = (s[0] as Vector2).lerp(s[1], float(w) / c)
			var b: Vector2 = (s[0] as Vector2).lerp(s[1], (w + 1.0) / c)
			for f in 3:
				if front and f < 2:
					k.window("plain", a, b, f * 3.7, (f + 1) * 3.7, s[2], WHITE, Rect2(0.06, 0.1, wide - 0.12, 3.5), Color(0.4, 0.55, 0.52), 0.08, 0.0, 0.7)
				elif w % 3 == 1:
					k.window("plain", a, b, f * 3.7, (f + 1) * 3.7, s[2], grey, Rect2(0.3, 0.8, wide - 0.6, 2.2), GLASS, 0.2)
				else:
					k.wall("plain", a, b, f * 3.7, (f + 1) * 3.7, s[2], grey)
	k.slab("plain", body, 11.1, Color(0.5, 0.5, 0.5))
	k.stop(body, 11.1)
	# The box: straight sides, a quarter-round edge, and a white rim at the ends.
	var x0 := -9.6
	var x1 := 6.0
	var z := 17.6
	var line := [Vector2(z, 7.2), Vector2(z, 11.2), Vector2(z - 0.25, 11.9), Vector2(z - 0.8, 12.4), Vector2(z - 1.5, 12.6), Vector2(4.0, 12.6)]
	for i in line.size() - 1:
		var p: Vector2 = line[i]
		var q: Vector2 = line[i + 1]
		k.quad("ribs", Vector3(x0, p.y, p.x), Vector3(x1, p.y, p.x), Vector3(x1, q.y, q.x), Vector3(x0, q.y, q.x), Vector3(0, q.x - p.x + 0.01 if i > 0 else 0.0, 1.0).normalized() if i < 4 else Vector3.UP, zinc)
	k.quad("plain", Vector3(x0, 7.2, z), Vector3(x1, 7.2, z), Vector3(x1, 7.2, 14.0), Vector3(x0, 7.2, 14.0), Vector3.DOWN, WHITE)
	k.wall("plain", Vector2(x0, z + 0.06), Vector2(x1, z + 0.06), 7.0, 7.7, Vector2(0, 1), WHITE)
	for x: float in [x0, x1]:
		k.box("plain", Vector3(x, 9.8, 10.9), Vector3(0.7, 5.8, 13.6), Color(0.8, 0.81, 0.82))
	# The glass stairs on the corner, under their own flat roof.
	k.box("glass", Vector3(8.0, 5.0, 14.9), Vector3(2.6, 10.0, 1.6), Color(0.42, 0.56, 0.54))
	k.box("plain", Vector3(8.2, 10.4, 14.4), Vector3(4.6, 0.6, 5.0), WHITE)
	k.finish(n, FAR)


# --- Rec North ---------------------------------------------------------------------------------------

## Recreation Centre North: a long black box of ribbed metal lifted over a white-walled gym, a
## covered walk right through the middle, and a wall of glass onto the trees at the west end.
static func rec_north(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 6140
	var near := Kit.new()
	var black := Color(0.27, 0.27, 0.29)
	var pale := Color(0.87, 0.87, 0.86)
	var y := 5.4  # the underside of the box
	var h := 16.6
	var all := PackedVector2Array([Vector2(-52.2, -11.7), Vector2(-27.3, -21.1), Vector2(51.6, -21.4), Vector2(52.3, -2.7), Vector2(47.6, 3.4),
			Vector2(41.9, 5.6), Vector2(17.2, 5.9), Vector2(17.1, 21.2), Vector2(-51.9, 21.5)])
	# Up in the box: ribs, with a long band of windows on the north side.
	for s: Array in sides(all):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var way := (b - a).normalized()
		var west := out.x < -0.95
		var street := out.y < -0.95
		if west:
			# Thirteen tall bays of glass, three storeys of them, between black fins.
			var from := 4.2
			var each := (l - 9.2) / 13.0
			k.wall("ribs", a, a + way * from, 0.0, h, out, black, 0.0)
			k.wall("ribs", b - way * 5.0, b, 0.0, h, out, black, l - 5.0)
			k.wall("ribs", a + way * from, b - way * 5.0, 13.4, h, out, black, from)
			k.wall("plain", a + way * from, b - way * 5.0, 0.0, 0.4, out, DARK)
			for i in 13:
				var p := a + way * (from + i * each)
				var q := p + way * each
				for f in 3:
					var y0 := 0.4 + f * 4.33
					k.wall("lit" if k.rng.randf() < 0.75 else "glass", p - out * 0.35, q - out * 0.35, y0 + 0.9, y0 + 4.33, out, Color(0.17, 0.25, 0.24))
					k.wall("glass", p - out * 0.35, q - out * 0.35, y0, y0 + 0.9, out, Color(0.16, 0.3, 0.26))
				k.box("plain", Vector3(p.x, 6.9, p.y), Vector3(0.75, 13.0, 0.16), DARK)
			continue
		if street:
			var band0 := 1.6
			var band1 := l - 1.6
			k.wall("ribs", a, b, 10.6, h, out, black)
			k.wall("ribs", a, a + way * band0, y, 10.6, out, black)
			k.wall("ribs", a + way * band1, b, y, 10.6, out, black, band1)
			var c := 36
			for i in c:
				var p := a + way * lerpf(band0, band1, float(i) / c)
				var q := a + way * lerpf(band0, band1, (i + 1.0) / c)
				k.wall("lit" if k.rng.randf() < 0.6 else "glass", p - out * 0.1, q - out * 0.1, 7.5, 10.6, out, Color(0.24, 0.33, 0.44) * k.rng.randf_range(0.9, 1.1))
				k.wall("glass", p - out * 0.1, q - out * 0.1, y, 7.5, out, Color(0.36, 0.42, 0.46))
				near.bar("plain", Kit._v(p - out * 0.05, y), Kit._v(p - out * 0.05, 10.6), 0.08, DARK)
			continue
		# The corner where the walk comes in is open underneath.
		k.wall("ribs", a, b, y, h, out, black, s[4])
	k.slab("plain", all, h - 0.5, Color(0.33, 0.33, 0.34))
	k.slab("panel", all, y, Color(0.3, 0.3, 0.32), false)
	k.box("plain", Vector3(10.0, h + 0.6, -6.0), Vector3(30.0, 2.2, 10.0), Color(0.36, 0.36, 0.38))
	# The fitness centre: black down to the ground, glass beside the walk.
	var gymside := -24.5
	var fit := PackedVector2Array([Vector2(-52.2, -11.7), Vector2(-38.0, -17.05), Vector2(gymside - 2.5, -9.0), Vector2(gymside, 21.4), Vector2(-51.9, 21.5)])
	for s: Array in sides(fit):
		var out: Vector2 = s[2]
		if out.x < -0.95:
			continue
		var l: float = s[3]
		if out.x > 0.4:
			var c := roundi(l / 2.4)
			for i in c:
				var p: Vector2 = (s[0] as Vector2).lerp(s[1], float(i) / c)
				var q: Vector2 = (s[0] as Vector2).lerp(s[1], (i + 1.0) / c)
				k.window("plain", p, q, 0.0, y, out, DARK, Rect2(0.07, 0.1, l / c - 0.14, y - 0.2), Color(0.3, 0.35, 0.38), 0.06, 0.0, 0.8)
		else:
			k.wall("ribs", s[0], s[1], 0.0, y, out, black, s[4])
	k.stop(fit, y)
	# The yellow stairs, showing through the glass in the lobby.
	var glow := Color(0.95, 0.68, 0.1)
	for i in 2:
		var z := -6.0 + i * 9.0
		near.quad("plain", Vector3(-26.6 + z * 0.083 + 0.75, 0.6, z), Vector3(-26.6 + (z + 6.0) * 0.083 + 0.75, 3.8, z + 6.0), Vector3(-26.6 + (z + 6.0) * 0.083 + 0.75, 4.9, z + 6.0),
				Vector3(-26.6 + z * 0.083 + 0.75, 1.9, z), Vector3.RIGHT, glow)
	# The gym: white walls, and tall windows with black fins where you can watch the games.
	var gym := PackedVector2Array([Vector2(-17.5, -18.4), Vector2(49.0, -18.4), Vector2(49.0, -3.0), Vector2(41.0, 3.6), Vector2(15.0, 3.8), Vector2(15.0, 19.0), Vector2(-17.5, 19.0)])
	for s: Array in sides(gym):
		var a: Vector2 = s[0]
		var b: Vector2 = s[1]
		var out: Vector2 = s[2]
		var l: float = s[3]
		var way := (b - a).normalized()
		k.wall("plain", a + out * 0.05, b + out * 0.05, 0.0, 0.9, out, Color(0.55, 0.55, 0.54))
		if out.y < -0.95 or (out.y > 0.95 and l > 30.0):
			var from := 12.0 if out.y < 0.0 else 6.0
			var c := 13
			var each := 1.75
			k.wall("panel", a, a + way * from, 0.9, y, out, pale)
			k.wall("panel", a + way * (from + c * each), b, 0.9, y, out, pale, from + c * each)
			for i in c:
				var p := a + way * (from + i * each)
				# The court's floor and far wall, through the glass.
				k.wall("lit", p - out * 0.3, p + way * each - out * 0.3, 0.9, 2.3, out, Color(0.6, 0.45, 0.28))
				k.wall("lit", p - out * 0.3, p + way * each - out * 0.3, 2.3, y, out, Color(0.5, 0.51, 0.5))
				k.box("plain", Vector3(p.x, 3.15, p.y), Vector3(0.14, 4.5, 0.6), DARK)
		else:
			k.wall("panel", a, b, 0.9, y, out, pale, s[4])
	k.stop(gym, y)
	# The walk between them: pale paving, a line of light overhead, rails.
	k.slab("pavers", PackedVector2Array([Vector2(-37.0, -19.0), Vector2(-17.6, -22.5), Vector2(-17.6, 23.0), Vector2(-24.4, 23.0), Vector2(-26.9, -9.0)]), 0.06, Color(0.72, 0.71, 0.69))
	k.box("lit", Vector3(-19.4, y - 0.03, 0.0), Vector3(0.22, 0.05, 38.0), WHITE)
	for i in 16:
		near.bar("plain", Vector3(-18.3, 0, -17.0 + i * 2.3), Vector3(-18.3, 1.0, -17.0 + i * 2.3), 0.05, DARK)
	near.bar("plain", Vector3(-18.3, 1.0, -17.0), Vector3(-18.3, 1.0, 17.5), 0.06, DARK)
	letters(n, "6140", Vector3(-32.0, 4.6, -13.6), PI - 0.61, 0.7, WHITE, 140.0)
	k.finish(n, FAR)
	near.finish(n, NEAR, false)
	# The box itself is solid from its underside up (it's over your head, not in your way).
	var up := Kit.new()
	up.stop(all, h, y)
	up.finish(n, FAR)


# --- The outdoor court ---------------------------------------------------------------------------------

## The court at Thunderbird and Health Sciences Mall: dark asphalt, yellow and white lines, two
## hoops on bent poles, and a black chain-link fence with a gap at the Thunderbird end.
static func court(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	var ground := Kit.new()
	var yellow := Color(0.93, 0.7, 0.12)
	var white := Color(0.9, 0.9, 0.88)
	ground.slab("plain", rect(-8.6, -15.2, 8.6, 19.0), 0.05, Color(0.2, 0.205, 0.215))
	var line := func(a: Vector2, b: Vector2, colour: Color) -> void:
		var side := (b - a).normalized().orthogonal() * 0.045
		ground.quad("plain", Kit._v(a - side, 0.085), Kit._v(b - side, 0.085), Kit._v(b + side, 0.085), Kit._v(a + side, 0.085), Vector3.UP, colour)
	var arc := func(c: Vector2, r: float, from: float, to: float, colour: Color) -> void:
		var steps := maxi(int(absf(to - from) / 0.16), 4)
		for i in steps:
			line.call(c + Vector2.from_angle(lerpf(from, to, float(i) / steps)) * r, c + Vector2.from_angle(lerpf(from, to, (i + 1.0) / steps)) * r, colour)
	var w := 7.1
	var l := 12.7
	for p: Array in [[Vector2(-w, -l), Vector2(w, -l)], [Vector2(-w, l), Vector2(w, l)], [Vector2(-w, -l), Vector2(-w, l)], [Vector2(w, -l), Vector2(w, l)], [Vector2(-w, 0), Vector2(w, 0)]]:
		line.call(p[0], p[1], yellow)
	arc.call(Vector2.ZERO, 1.8, 0.0, TAU, white)
	var steel := Color(0.2, 0.2, 0.21)
	for e: float in [-1.0, 1.0]:
		var hoop := Vector2(0, e * (l - 1.55))
		for x: float in [-2.45, 2.45]:
			line.call(Vector2(x, e * l), Vector2(x, e * (l - 5.8)), yellow)
		line.call(Vector2(-2.45, e * (l - 5.8)), Vector2(2.45, e * (l - 5.8)), yellow)
		arc.call(Vector2(0, e * (l - 5.8)), 1.8, 0.0, TAU, yellow)
		var turn := acos(6.4 / 6.6)
		arc.call(hoop, 6.6, turn if e < 0.0 else -turn, PI - turn if e < 0.0 else -PI + turn, white)
		for x: float in [-6.4, 6.4]:
			line.call(Vector2(x, e * l), Vector2(x, hoop.y - e * 1.6), white)
		# The hoop: a pole that bends over, a white board, an orange rim and its net.
		var pole := e * (l + 0.75)
		k.tube("plain", Vector3(0, 0, pole), 0.13, 2.6, steel)
		var last := Vector3(0, 2.6, pole)
		for i in range(1, 6):
			var t := i / 5.0 * PI * 0.5
			var next := Vector3(0, 2.6 + sin(t) * 0.9, pole - e * (1.0 - cos(t)) * 0.9)
			k.bar("plain", last, next, 0.22, steel)
			last = next
		k.bar("plain", last, Vector3(0, 3.5, e * (l - 1.0)), 0.2, steel)
		k.box("plain", Vector3(0, 3.42, e * (l - 1.12)), Vector3(1.8, 1.05, 0.06), Color(0.93, 0.93, 0.93))
		for b: Array in [[Vector3(0, 3.17, 0), Vector3(0.62, 0.05, 0.08)], [Vector3(0, 3.6, 0), Vector3(0.62, 0.05, 0.08)], [Vector3(-0.3, 3.38, 0), Vector3(0.05, 0.46, 0.08)], [Vector3(0.3, 3.38, 0), Vector3(0.05, 0.46, 0.08)]]:
			k.box("plain", (b[0] as Vector3) + Vector3(0, 0, e * (l - 1.13)), b[1], Color(0.75, 0.12, 0.1))
		for i in 12:
			var a := Vector2.from_angle(TAU * i / 12.0) * 0.23
			var b := Vector2.from_angle(TAU * (i + 1) / 12.0) * 0.23
			var o := Vector3(0, 3.05, hoop.y + e * 0.1)
			k.bar("plain", o + Vector3(a.x, 0, a.y), o + Vector3(b.x, 0, b.y), 0.035, Color(0.95, 0.35, 0.08))
			k.bar("plain", o + Vector3(a.x, 0, a.y), o + Vector3(b.x * 0.55, -0.42, b.y * 0.55), 0.014, white)
		land._solid(n, Vector3(0, 1.4, pole), Vector3(0.4, 2.8, 0.4))
	# The fence. Tall along the parking lot, lower on the side with the trees, and open for
	# four metres at the end by Thunderbird Boulevard.
	var runs := [[Vector2(-8.5, -15.1), Vector2(-8.5, 15.0), 4.5], [Vector2(8.5, -15.1), Vector2(8.5, 15.0), 2.4], [Vector2(-8.5, -15.1), Vector2(8.5, -15.1), 4.5],
			[Vector2(-8.5, 15.0), Vector2(3.6, 15.0), 4.5]]
	for r: Array in runs:
		var a: Vector2 = r[0]
		var b: Vector2 = r[1]
		var tall: float = r[2]
		var c := maxi(roundi(a.distance_to(b) / 3.0), 1)
		for i in c + 1:
			var p := a.lerp(b, float(i) / c)
			k.tube("plain", Vector3(p.x, 0, p.y), 0.05, tall + 0.05, DARK, 6)
		for y: float in [0.1, tall]:
			k.bar("plain", Kit._v(a, y), Kit._v(b, y), 0.05, DARK)
		var side := (b - a).normalized().orthogonal()
		k.wall("fence", a, b, 0.05, tall, side, Color.WHITE)
		var mid := (a + b) * 0.5
		var along := (b - a).abs()
		land._solid(n, Vector3(mid.x, tall * 0.5, mid.y), Vector3(maxf(along.x, 0.12), tall, maxf(along.y, 0.12)))
	# Where you wait for next: benches, a bin, bikes and the yellow posts.
	for x: float in [-6.0, -2.6]:
		k.box("plain", Vector3(x, 0.45, 17.4), Vector3(2.0, 0.08, 0.5), WOOD)
		for s: float in [-0.8, 0.8]:
			k.box("plain", Vector3(x + s, 0.22, 17.4), Vector3(0.1, 0.44, 0.45), DARK)
	for x: float in [4.4, 6.2, 8.0]:
		k.tube("plain", Vector3(x, 0, 18.6), 0.11, 1.05, yellow)
	k.tube("plain", Vector3(1.0, 0, 17.6), 0.32, 1.0, Color(0.15, 0.27, 0.2), 10)
	# The parking lot's tall lights, which let you play after dark.
	k.tube("plain", Vector3(-9.6, 0, -4.0), 0.14, 10.0, Color(0.55, 0.56, 0.56))
	k.box("plain", Vector3(-9.6, 10.1, -4.0), Vector3(2.2, 0.16, 0.2), Color(0.55, 0.56, 0.56))
	for x: float in [-1.0, 1.0]:
		k.box("plain", Vector3(-9.6 + x, 10.0, -4.0), Vector3(0.6, 0.24, 0.8), DARK)
		k.box("lit", Vector3(-9.6 + x, 9.86, -4.0), Vector3(0.5, 0.05, 0.7), WHITE)
	k.finish(n, 420.0)
	ground.finish(n, 420.0, false)


# --- The Rose Garden --------------------------------------------------------------------------------------

## Laid out as it is from the air: four beds like petals round a circle with an arch in it,
## stone kerbs and box hedges, lawns with a round planter each, trellises over the paths at
## both ends, and long beds against the wall on the ocean side.
static func rose_garden(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	var ground := Kit.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1994
	var lawn := Color(0.25, 0.41, 0.13)
	var paving := Color(0.5, 0.45, 0.44)
	ground.slab("plain", rect(-23.8, -22.2, 23.8, 22.2), 0.05, lawn)
	var pave := func(poly: PackedVector2Array, y := 0.085) -> void: ground.slab("pavers", poly, y, paving)
	pave.call(rect(-1.45, -14.0, 1.45, 15.4))
	pave.call(rect(-23.8, -1.5, -1.45, 1.5))
	pave.call(rect(1.45, -1.5, 23.8, 1.5))
	var circle := PackedVector2Array()
	for i in 40:
		circle.append(Vector2.from_angle(TAU * i / 40.0) * 8.4)
	pave.call(circle, 0.1)
	# The wide walk on the ocean side opens out like a trumpet; a terrace on the other.
	pave.call(PackedVector2Array([Vector2(-23.8, -17.0), Vector2(-23.8, -14.6), Vector2(-14.5, -14.6), Vector2(-11.6, -13.4), Vector2(-9.6, -12.0), Vector2(-8.7, -10.8), Vector2(-8.7, -8.4),
			Vector2(8.7, -8.4), Vector2(8.7, -10.8), Vector2(9.6, -12.0), Vector2(11.6, -13.4), Vector2(14.5, -14.6), Vector2(23.8, -14.6), Vector2(23.8, -17.0)]), 0.075)
	pave.call(rect(-23.8, 15.4, 23.8, 22.2), 0.08)

	var bushes: Array = []  # [place, size, colour of its roses]
	var red := Color(0.86, 0.07, 0.14)
	var peach := Color(1.0, 0.62, 0.5)
	var orange := Color(1.0, 0.5, 0.12)
	var pink := Color(0.95, 0.36, 0.52)
	var snow := Color(0.98, 0.95, 0.9)
	var gold := Color(1.0, 0.8, 0.2)
	var bed := func(poly: PackedVector2Array, colours: Array, each: float) -> void:
		# Kerb, hedge, earth, roses.
		var hedge := Geometry2D.offset_polygon(poly, -0.38, Geometry2D.JOIN_MITER)
		if hedge.is_empty():
			return
		for s: Array in sides(poly):
			k.wall("plain", s[0], s[1], 0.0, 0.42, s[2], STONE)
		k.slab("plain", poly, 0.42, STONE.lightened(0.06))
		for s: Array in sides(hedge[0]):
			k.wall("plain", s[0], s[1], 0.42, 0.95, s[2], HEDGE.lightened(0.06))
		k.slab("plain", hedge[0], 0.95, Color(0.3, 0.46, 0.14))
		k.stop(poly, 0.9)
		var inner := Geometry2D.offset_polygon(hedge[0], -0.5, Geometry2D.JOIN_MITER)
		if inner.is_empty():
			return
		k.slab("plain", inner[0], 0.97, Color(0.17, 0.11, 0.08))
		var box := Rect2(inner[0][0], Vector2.ZERO)
		for p in inner[0]:
			box = box.expand(p)
		var spare := (box.size - (box.size / each).floor() * each) * 0.5
		var z := box.position.y + spare.y
		while z < box.end.y:
			var x := box.position.x + spare.x
			while x < box.end.x:
				var p := Vector2(x + rng.randf_range(-0.2, 0.2), z + rng.randf_range(-0.2, 0.2))
				if Geometry2D.is_point_in_polygon(p, inner[0]):
					bushes.append([p, rng.randf_range(0.8, 1.15), colours[rng.randi() % colours.size()]])
				x += each
			z += each
	# One petal, by its corners as measured from the air, and the other three mirrored from it.
	var petal := PackedVector2Array()
	for part: Array in [[Vector2(-1.4, -12.5), Vector2(-6.9, -8.7), true], [Vector2(-8.8, -8.7), Vector2(-8.8, -6.8), false], [Vector2(-8.8, -6.8), Vector2(-12.3, -1.4), true],
			[Vector2(-7.2, -1.4), Vector2(-5.0, -3.6), true], [Vector2(-5.0, -4.9), Vector2(-3.3, -4.9), false], [Vector2(-3.3, -4.9), Vector2(-1.4, -7.2), true]]:
		var a: Vector2 = part[0]
		var b: Vector2 = part[1]
		for i in (7 if part[2] else 2):
			var t := i / (6.0 if part[2] else 1.0)
			var p := Vector2.from_angle(lerp_angle(a.angle(), b.angle(), t)) * lerpf(a.length(), b.length(), t) if part[2] else a.lerp(b, t)
			if petal.is_empty() or p.distance_to(petal[-1]) > 0.05:
				petal.append(p)
	for q: Array in [[1, 1, [red, red, pink]], [-1, 1, [peach, pink, peach]], [1, -1, [orange, gold, peach]], [-1, -1, [red, pink, red]]]:
		var poly := PackedVector2Array()
		for p in petal:
			poly.append(p * Vector2(q[0], q[1]))
		bed.call(poly, q[2], 0.85)
	# The middle, with its crossed arches.
	var ring := PackedVector2Array()
	for i in 28:
		ring.append(Vector2.from_angle(TAU * i / 28.0) * 3.3)
	bed.call(ring, [gold, peach, orange], 0.8)
	var iron := Color(0.75, 0.76, 0.76)
	for d: Vector2 in [Vector2(1, 1), Vector2(1, -1)]:
		var last := Vector3.INF
		for i in 13:
			var t := i / 12.0 * 2.0 - 1.0
			var y := 3.0 + 1.3 * sqrt(maxf(1.0 - t * t, 0.0))
			var p := Vector3(d.x * 1.6 * t, y, d.y * 1.6 * t)
			if last != Vector3.INF:
				k.bar("plain", last, p, 0.09, iron)
			last = p
		for e: float in [-1.6, 1.6]:
			k.tube("plain", Vector3(d.x * e, 0.9, d.y * e), 0.06, 2.1, iron, 6)
			bushes.append([Vector2(d.x * e, d.y * e), 1.7, snow])
	# A round planter on each lawn.
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var at := Vector2(sx * 16.4, sz * 10.4)
			k.tube("plain", Vector3(at.x, 0, at.y), 2.1, 0.75, STONE, 20)
			var soil := PackedVector2Array()
			for i in 18:
				soil.append(at + Vector2.from_angle(TAU * i / 18.0) * 1.5)
			k.slab("plain", soil, 0.77, Color(0.17, 0.11, 0.08))
			for i in 9:
				bushes.append([at + Vector2.from_angle(TAU * i / 8.0) * (0.95 if i < 8 else 0.0), 0.95, snow])
			land._solid(n, Vector3(at.x, 0.4, at.y), Vector3(3.6, 0.8, 3.6))
		# A bed each side of the path at the ends, and a trellis over it.
		for sz: float in [-1.0, 1.0]:
			bed.call(PackedVector2Array([Vector2(sx * 18.0, sz * 1.6), Vector2(sx * 23.7, sz * 1.6), Vector2(sx * 23.7, sz * 9.0), Vector2(sx * 21.6, sz * 6.8), Vector2(sx * 20.2, sz * 4.4), Vector2(sx * 18.0, sz * 4.4)]),
					[snow, pink, snow], 0.85)
			for x: float in [20.6, 23.2]:
				k.box("plain", Vector3(sx * x, 1.3, sz * 1.95), Vector3(0.36, 2.6, 0.36), STONE)
			k.box("plain", Vector3(sx * 21.9, 2.68, sz * 1.95), Vector3(4.2, 0.2, 0.18), WOOD.lightened(0.1))
		for i in 8:
			k.box("plain", Vector3(sx * (20.2 + i * 0.49), 2.86, 0.0), Vector3(0.13, 0.16, 5.0), WOOD.lightened(0.15))
		# The long beds by the ocean, in front of their stone wall.
		bed.call(rect(minf(sx * 3.0, sx * 23.6), -20.6, maxf(sx * 3.0, sx * 23.6), -17.2), [red, pink, orange, peach], 0.95)
		k.box("plain", Vector3(sx * 13.3, 0.6, -21.3), Vector3(20.6, 1.2, 0.5), STONE.darkened(0.12))
		k.box("plain", Vector3(sx * 13.3, 1.28, -21.3), Vector3(20.8, 0.16, 0.7), STONE)
		k.stop(rect(minf(sx * 3.0, sx * 23.6), -21.6, maxf(sx * 3.0, sx * 23.6), -21.0), 1.3)
		# The terrace: a railing over the garden and beds along it.
		bed.call(rect(minf(sx * 4.0, sx * 15.0), 16.8, maxf(sx * 4.0, sx * 15.0), 19.0), [gold, orange], 0.95)
		var rail := Color(0.18, 0.2, 0.2)
		k.bar("plain", Vector3(sx * 2.2, 1.05, 15.5), Vector3(sx * 16.0, 1.05, 15.5), 0.07, rail)
		k.bar("plain", Vector3(sx * 2.2, 0.2, 15.5), Vector3(sx * 16.0, 0.2, 15.5), 0.05, rail)
		for i in 24:
			k.bar("plain", Vector3(sx * (2.2 + i * 0.6), 0.1, 15.5), Vector3(sx * (2.2 + i * 0.6), 1.05, 15.5), 0.035, rail)
	k.finish(n, 420.0)
	ground.finish(n, 420.0, false)
	_plant(n, bushes, rng)

	# The big flagpole at the end of Main Mall, just behind.
	var pole: Material = land._mat("flagpole", Color(0.92, 0.92, 0.92), 0.4)
	land._cyl(n, Vector3(0, 13.0, 21.0), 0.18, 26.0, pole)
	var cloth: Material = land._mat("flag_red", Color(0.85, 0.08, 0.1), 0.7)
	for p: Array in [[1.0, 1.3, cloth], [3.0, 2.7, land._m["white"]], [5.0, 1.3, cloth]]:
		land._box(n, Vector3(p[0], 24.0, 21.0), Vector3(p[1], 3.0, 0.06), p[2])
	var leaf := Kit.new()
	var half := PackedVector2Array([Vector2(0, 1.1), Vector2(0.21, 0.71), Vector2(0.46, 0.82), Vector2(0.35, 0.2), Vector2(0.62, 0.47), Vector2(0.7, 0.32), Vector2(1.0, 0.37), Vector2(0.88, 0.05),
			Vector2(1.0, -0.05), Vector2(0.48, -0.47), Vector2(0.54, -0.66), Vector2(0.05, -0.57), Vector2(0.05, -1.1)])
	var shape := half.duplicate()
	for i in range(half.size() - 1, 0, -1):
		shape.append(half[i] * Vector2(-1, 1))
	leaf.slab("plain", shape, 0.05, Color(0.8, 0.06, 0.08))
	leaf.slab("plain", shape, -0.05, Color(0.8, 0.06, 0.08), false)
	var hung := Node3D.new()
	hung.position = Vector3(3.0, 24.0, 21.0)
	hung.rotation.x = -PI * 0.5
	n.add_child(hung)
	leaf.finish(hung, 420.0, false)
	land._solid(n, Vector3(0, 3.0, 21.0), Vector3(0.5, 6.0, 0.5))


## The roses: a clump of leaves each, with blooms on it.
static func _plant(n: Node3D, bushes: Array, rng: RandomNumberGenerator) -> void:
	var leaves := SphereMesh.new()
	leaves.radius = 0.42
	leaves.height = 0.8
	leaves.radial_segments = 6
	leaves.rings = 3
	var bloom := SphereMesh.new()
	bloom.radius = 0.1
	bloom.height = 0.17
	bloom.radial_segments = 4
	bloom.rings = 1
	var green := StandardMaterial3D.new()
	green.vertex_color_use_as_albedo = true
	green.vertex_color_is_srgb = true
	green.roughness = 0.9
	for kind in 2:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = leaves if kind == 0 else bloom
		var each := 1 if kind == 0 else 6
		mm.instance_count = bushes.size() * each
		for i in bushes.size():
			var b: Array = bushes[i]
			var p := Vector3(b[0].x, 1.2, b[0].y)
			for j in each:
				if kind == 0:
					mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * float(b[1])), p))
					mm.set_instance_color(i, Color(0.14, 0.3, 0.1) * rng.randf_range(0.8, 1.3))
				else:
					var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(0.35, 1.0), rng.randf_range(-1, 1)).normalized()
					mm.set_instance_transform(i * each + j, Transform3D(Basis().scaled(Vector3.ONE * rng.randf_range(0.8, 1.35)), p + dir * 0.42 * float(b[1])))
					mm.set_instance_color(i * each + j, (b[2] as Color) * rng.randf_range(0.88, 1.05))
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = green
		mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mi.visibility_range_end = 260.0 if kind == 0 else 150.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.add_child(mi)


# --- The Exchange residence ------------------------------------------------------------------------

## Exchange residence, over the bus loop at Wesbrook Mall and Student Union Boulevard: white
## glazed brick wings of twelve, eight, eight and six storeys, a charcoal brick tower on the
## corner, townhouses along the pavement behind a tall concrete frame, and a garden on the roof
## of the bus loop. You can drive in under it with the buses, and up the big staircases.
const EX_POD := 6.9    # top of the concrete frame the townhouses stand behind
const EX_FH := 2.9     # a floor of the residence
const EX_DECK := 5.6   # the garden over the buses
const EX_SOFFIT := 4.9
const EX_WHITE := Color(0.93, 0.93, 0.91)
const EX_BROWN := Color(0.31, 0.245, 0.215)
const EX_BRICK := Color(0.5, 0.5, 0.54)
const EX_FRAME := Color(0.69, 0.69, 0.655)
const EX_DOORS: Array[Color] = [Color(0.68, 0.05, 0.1), Color(0.33, 0.62, 0.76)]
const EX_ROW := ["W", "W", "G", "W", "N", "N", "W"]
const EX_CELL := {"W": 3.05, "G": 3.6, "N": 1.8}


## A block lined up with a wall: `u` along it, `v` out from it.
static func _block(k: Kit, mat: String, o: Vector2, al: Vector2, out: Vector2, u: Vector2, v: Vector2, y: Vector2, colour: Color, bottom := true) -> void:
	var p := [o + al * u.x + out * v.x, o + al * u.y + out * v.x, o + al * u.y + out * v.y, o + al * u.x + out * v.y]
	k.wall(mat, p[3], p[2], y.x, y.y, out, colour)
	k.wall(mat, p[0], p[1], y.x, y.y, -out, colour)
	k.wall(mat, p[0], p[3], y.x, y.y, -al, colour)
	k.wall(mat, p[1], p[2], y.x, y.y, al, colour)
	k.quad(mat, Kit._v(p[0], y.y), Kit._v(p[1], y.y), Kit._v(p[2], y.y), Kit._v(p[3], y.y), Vector3.UP, colour)
	if bottom and y.x > 0.01:
		k.quad(mat, Kit._v(p[0], y.x), Kit._v(p[1], y.x), Kit._v(p[2], y.x), Kit._v(p[3], y.x), Vector3.DOWN, colour.darkened(0.2))


static func _stop_block(k: Kit, o: Vector2, al: Vector2, out: Vector2, u: Vector2, v: Vector2, y: Vector2) -> void:
	k.stop(PackedVector2Array([o + al * u.x + out * v.x, o + al * u.y + out * v.x, o + al * u.y + out * v.y, o + al * u.x + out * v.y]), y.y, y.x)


## A column of windows in a brick wall, y0 to y1: `spans` are the rows of glass and panel in the
## hole from the bottom up, [height, material, colour]. Nothing overlaps, so nothing flickers.
static func _slot(k: Kit, near: Kit, mat: String, a: Vector2, b: Vector2, y0: float, y1: float, out: Vector2, colour: Color, wide: float, sill: float, spans: Array, u: float) -> void:
	var way := (b - a).normalized()
	var l := a.distance_to(b)
	var x0 := (l - wide) * 0.5
	var g0 := y0 + sill
	var tall := 0.0
	for s: Array in spans:
		tall += s[0]
	var g1 := g0 + tall
	k.wall(mat, a, b, y0, g0, out, colour, u)
	k.wall(mat, a, b, g1, y1, out, colour, u)
	k.wall(mat, a, a + way * x0, g0, g1, out, colour, u)
	k.wall(mat, a + way * (x0 + wide), b, g0, g1, out, colour, u + x0 + wide)
	var p := a + way * x0
	var q := p + way * wide
	var back := out * -0.16
	var edge := EX_BROWN
	k.quad("plain", Kit._v(p, g0), Kit._v(q, g0), Kit._v(q + back, g0), Kit._v(p + back, g0), Vector3.UP, edge)
	k.quad("plain", Kit._v(p, g1), Kit._v(q, g1), Kit._v(q + back, g1), Kit._v(p + back, g1), Vector3.DOWN, edge)
	k.quad("plain", Kit._v(p, g0), Kit._v(p + back, g0), Kit._v(p + back, g1), Kit._v(p, g1), Vector3(way.x, 0, way.y), edge)
	k.quad("plain", Kit._v(q, g0), Kit._v(q + back, g0), Kit._v(q + back, g1), Kit._v(q, g1), Vector3(-way.x, 0, -way.y), edge)
	var y := g0
	for s: Array in spans:
		var h: float = s[0]
		var pp := p + back
		var qq := q + back
		if s[1] == "glass":
			# One side has its blind down more often than not.
			var cut := pp.lerp(qq, 0.45 if k.rng.randf() < 0.5 else 0.55)
			var blind := Color(0.63, 0.71, 0.68)
			var clear := Color(0.3, 0.39, 0.43)
			for side: Array in [[pp, cut], [cut, qq]]:
				k.wall("lit" if k.rng.randf() < 0.42 else "glass", side[0], side[1], y, y + h, out, (blind if k.rng.randf() < 0.55 else clear) * k.rng.randf_range(0.88, 1.1))
			var f := back * 0.6
			for line: Vector2 in [pp + way * 0.05 - back, cut - back, qq - way * 0.05 - back]:
				near.wall("plain", line + f - way * 0.045, line + f + way * 0.045, y, y + h, out, edge)
			if wide > 1.0:
				near.wall("plain", pp - back + f, qq - back + f, y + h * 0.27, y + h * 0.27 + 0.07, out, edge)
			for e: float in [y, y + h - 0.07]:
				near.wall("plain", pp - back + f, qq - back + f, e, e + 0.07, out, edge)
		else:
			k.wall(s[1], pp, qq, y, y + h, out, s[2])
		y += h


## One side of a wing above the frame: windows in twos with a brown panel between them, one tall
## bay of glass in every seven, and a top floor of glass set back under the roof. `groups`:
## storeys in each row of openings, from the bottom.
static func _ex_side(k: Kit, near: Kit, a: Vector2, b: Vector2, out: Vector2, groups: Array, mat := "brick", colour := EX_WHITE, row: Array = EX_ROW, start := 0, top := true) -> void:
	var l := a.distance_to(b)
	var way := (b - a).normalized()
	var cells: Array[String] = []
	var sum := 0.0
	var i := start
	while true:
		var c: String = row[i % row.size()]
		if sum + EX_CELL[c] > l + 1.2 and not cells.is_empty():
			break
		cells.append(c)
		sum += EX_CELL[c]
		i += 1
	var scale := l / sum
	var floors := 0
	for g: int in groups:
		floors += g
	var y1 := EX_POD + floors * EX_FH
	var x := 0.0
	for c in cells:
		var wide: float = EX_CELL[c] * scale
		var from := a + way * x
		var to := a + way * (x + wide)
		if c == "G":
			var spans: Array = []
			for f in floors:
				spans.append([EX_FH - 0.8, "glass"])
				if f < floors - 1:
					spans.append([0.8, "plain", Color(0.87, 0.89, 0.87)])
			_slot(k, near, mat, from, to, EX_POD, y1, out, colour, 2.4, 0.3, spans, x)
		else:
			var y := EX_POD
			for g: int in groups:
				var spans: Array = [[1.9, "glass"]]
				for more in g - 1:
					spans.append_array([[1.0, "plain", EX_BROWN], [1.9, "glass"]])
				_slot(k, near, mat, from, to, y, y + g * EX_FH, out, colour, 1.45 if c == "W" else 0.68, 0.5, spans, x)
				y += g * EX_FH
		x += wide
	if top:
		# The top floor: a run of glass between brown posts, some of it white panels.
		var back := out * -0.3
		k.quad("plain", Kit._v(a, y1), Kit._v(b, y1), Kit._v(b + back, y1), Kit._v(a + back, y1), Vector3.UP, colour.darkened(0.1))
		var n := maxi(roundi(l / 1.3), 1)
		var p := a + back
		var d := (b - a) / n
		var y2 := y1 + EX_FH
		k.wall("plain", p, b + back, y1, y1 + 0.35, out, EX_BROWN)
		k.wall("plain", p, b + back, y2 - 0.2, y2, out, EX_BROWN)
		for c in n:
			var from := p + d * c
			var post := from + way * 0.12
			k.wall("plain", from, post, y1 + 0.35, y2 - 0.2, out, EX_BROWN)
			if c % 5 == 3:
				k.wall("plain", post, from + d, y1 + 0.35, y2 - 0.2, out, Color(0.84, 0.85, 0.83))
			else:
				k.wall("lit" if k.rng.randf() < 0.45 else "glass", post, from + d, y1 + 0.35, y2 - 0.2, out, Color(0.36, 0.45, 0.48) * k.rng.randf_range(0.85, 1.15))


## The flat roof that flies out past the walls, its railing and the machinery on it.
## `o`: a corner on the street side, `al` along the street, `out` towards it.
static func _ex_roof(k: Kit, near: Kit, o: Vector2, al: Vector2, out: Vector2, l: float, deep: float, y: float) -> void:
	var pale := Color(0.77, 0.77, 0.74)
	_block(k, "plain", o, al, out, Vector2(-0.4, l + 0.4), Vector2(-deep - 1.0, 1.7), Vector2(y, y + 0.38), pale)
	for v: float in [1.0, -deep - 0.4]:
		var p := o + out * v
		for r: float in [0.55, 1.05]:
			near.bar("plain", Kit._v(p, y + 0.38 + r), Kit._v(p + al * l, y + 0.38 + r), 0.05, Color(0.35, 0.37, 0.4))
		for i in int(l / 2.4) + 1:
			near.bar("plain", Kit._v(p + al * i * 2.4, y + 0.38), Kit._v(p + al * i * 2.4, y + 1.45), 0.05, Color(0.35, 0.37, 0.4))
	for box: Array in [[0.12, 0.3, 1.7], [0.42, 0.62, 1.2], [0.72, 0.8, 2.1]]:
		_block(k, "ribs", o, al, out, Vector2(l * float(box[0]), l * float(box[1])), Vector2(-deep * 0.68, -deep * 0.34), Vector2(y + 0.38, y + 0.38 + float(box[2])), Color(0.68, 0.7, 0.71))


## A concrete stair tower on the end of a wing, higher than its roof, with a ladder of glass up it.
static func _ex_core(k: Kit, near: Kit, o: Vector2, al: Vector2, out: Vector2, u: Vector2, v: Vector2, y1: float, glass_at: float) -> void:
	var grey := Color(0.7, 0.695, 0.665)
	_block(k, "plain", o, al, out, u, v, Vector2(0.0, y1), grey)
	_stop_block(k, o, al, out, u, v, Vector2(0.0, 9.0))
	# The joints in the concrete.
	for j in int(y1 / 5.8):
		near.wall("plain", o + al * (u.y + 0.02) + out * v.x, o + al * (u.y + 0.02) + out * v.y, 5.8 * (j + 1), 5.8 * (j + 1) + 0.05, al, grey.darkened(0.35))
	# Glass, in a box of its own standing out from the corner.
	var g := Vector2(glass_at - 0.95, glass_at + 0.95)
	var end := u.y + 0.35
	var top := y1 - 2.6
	var c := o + al * end
	var n := int((top - EX_POD) / 1.45)
	for i in n:
		var y := EX_POD + (top - EX_POD) * i / n
		var y2 := EX_POD + (top - EX_POD) * (i + 1.0) / n
		k.wall("glow", c + out * g.x, c + out * g.y, y + 0.1, y2, al, Color(0.32, 0.45, 0.52))
		k.wall("plain", c + out * g.x, c + out * g.y, y, y + 0.1, al, DARK)
		for s: Array in [[g.x, -1.0], [g.y, 1.0]]:
			k.wall("glow", o + al * u.y + out * s[0], c + out * s[0], y + 0.1, y2, out * s[1], Color(0.32, 0.45, 0.52))
			k.wall("plain", o + al * u.y + out * s[0], c + out * s[0], y, y + 0.1, out * s[1], DARK)
	_block(k, "plain", o, al, out, Vector2(u.y, end + 0.9), g + Vector2(-0.4, 0.4), Vector2(top, top + 0.35), grey)


## Glass stairs between two wings, white at every landing, red inside after dark.
static func _ex_stairs(k: Kit, a: Vector2, b: Vector2, out: Vector2, y0: float, y1: float) -> void:
	var n := roundi((y1 - y0) / (EX_FH * 0.5))
	var mid := a.lerp(b, 0.5)
	var way := (b - a).normalized()
	for i in n:
		var y := lerpf(y0, y1, float(i) / n)
		var y2 := lerpf(y0, y1, (i + 1.0) / n)
		k.wall("plain", a, b, y, y + 0.16, out, Color(0.88, 0.89, 0.88))
		k.wall("red" if i % 2 else "glow", a, mid - way * 0.04, y + 0.16, y2, out, Color(0.34, 0.42, 0.49))
		k.wall("plain", mid - way * 0.04, mid + way * 0.04, y + 0.16, y2, out, DARK)
		k.wall("red" if i % 2 == 0 else "glow", mid + way * 0.04, b, y + 0.16, y2, out, Color(0.28, 0.36, 0.43))


## One townhouse, `u` metres along the frame: seven metres from column to column. The front door
## is set back under a thin concrete canopy, beside a two-storey bay of brown panels and windows
## between piers of charcoal brick, with a planter along the pavement.
static func _townhouse(k: Kit, near: Kit, o: Vector2, al: Vector2, out: Vector2, u: float, door: Color) -> void:
	var at := func(x: float, v: float) -> Vector2: return o + al * (u + x) + out * v
	var top := EX_POD - 1.15
	var face := -0.9   # the brick
	var inner := -1.9  # the wall the door is in
	# The porch: the wall with the door, the little window over it, and its sides.
	k.wall("cbrick", at.call(0.5, inner), at.call(1.12, inner), 0.0, 2.45, out, EX_BRICK, 0.0)
	k.wall("cbrick", at.call(2.02, inner), at.call(2.45, inner), 0.0, 2.45, out, EX_BRICK, 1.52)
	k.window("cbrick", at.call(0.5, inner), at.call(2.45, inner), 2.45, top, out, EX_BRICK, Rect2(0.62, 1.35, 0.68, 1.85), Color(0.36, 0.44, 0.46), 0.12, 0.0, 0.5)
	k.wall("cbrick", at.call(0.5, inner), at.call(0.5, face), 0.0, top, al, EX_BRICK)
	k.wall("cbrick", at.call(2.45, inner), at.call(2.45, face), 0.0, top, -al, EX_BRICK)
	# The door itself: a painted slab with a frame, a handle, a spyhole and a number plate.
	k.wall("plain", at.call(1.12, inner), at.call(1.18, inner), 0.3, 2.45, out, DARK)
	k.wall("plain", at.call(1.96, inner), at.call(2.02, inner), 0.3, 2.45, out, DARK)
	k.wall("plain", at.call(1.12, inner), at.call(2.02, inner), 0.0, 0.3, out, EX_FRAME.darkened(0.2))
	k.wall("door", at.call(1.18, inner), at.call(1.96, inner), 0.3, 2.45, out, door)
	near.box("plain", _at3(at.call(1.86, inner + 0.05), 1.3), Vector3(0.09, 0.2, 0.09), Color(0.75, 0.76, 0.78))
	near.box("plain", _at3(at.call(1.57, inner + 0.02), 1.98), Vector3(0.2, 0.12, 0.2) * 0.8, Color(0.85, 0.86, 0.86))
	near.box("plain", _at3(at.call(1.57, inner + 0.02), 1.75), Vector3(0.05, 0.05, 0.05), DARK)
	# Two steps up to it, and a mat.
	_block(k, "plain", o, al, out, Vector2(u + 0.5, u + 2.45), Vector2(inner, -0.35), Vector2(0.0, 0.3), EX_FRAME.lightened(0.05))
	_block(k, "plain", o, al, out, Vector2(u + 0.5, u + 2.45), Vector2(-0.35, 0.0), Vector2(0.0, 0.15), EX_FRAME.lightened(0.05))
	near.box("plain", _at3(at.call(1.57, inner + 0.5), 0.31), Vector3(0.75, 0.03, 0.6), Color(0.2, 0.17, 0.15), Basis(Vector3.UP, -al.angle()))
	# The canopy, which carries on through the column.
	_block(k, "plain", o, al, out, Vector2(u - 0.15, u + 2.5), Vector2(inner, 1.05), Vector2(2.95, 3.17), EX_FRAME.lightened(0.12))
	near.box("bulb", _at3(at.call(1.5, inner + 0.7), 2.93), Vector3(0.22, 0.05, 0.22), Color(1, 0.93, 0.8))
	# The bay: brown panels, a wide window below and a square one above.
	k.wall("cbrick", at.call(2.45, face), at.call(3.2, face), 0.0, top, out, EX_BRICK, 2.45)
	k.wall("cbrick", at.call(5.5, face), at.call(6.5, face), 0.0, top, out, EX_BRICK, 5.5)
	var p0: Vector2 = at.call(3.2, face)
	var p1: Vector2 = at.call(5.5, face)
	k.window("plain", p0, p1, 0.0, 2.95, out, EX_BROWN, Rect2(0.08, 1.0, 2.14, 1.6), Color(0.6, 0.68, 0.64), 0.1, 0.0, 0.7)
	k.window("plain", p0, p1, 2.95, top, out, EX_BROWN, Rect2(0.8, 0.8, 1.42, 1.85), Color(0.6, 0.68, 0.64), 0.1, 0.0, 0.6)
	for bar: Array in [[0.08, 1.0, 1.6], [0.62, 1.0, 1.6], [1.35, 1.0, 1.6], [2.16, 1.0, 1.6], [0.8, 3.75, 1.85], [1.5, 3.75, 1.85], [2.16, 3.75, 1.85]]:
		near.wall("plain", at.call(3.2 + float(bar[0]), face - 0.05), at.call(3.26 + float(bar[0]), face - 0.05), bar[1], float(bar[1]) + float(bar[2]), out, EX_BROWN.darkened(0.25))
	near.wall("plain", at.call(4.7, face - 0.05), at.call(5.42, face - 0.05), 4.25, 4.31, out, EX_BROWN.darkened(0.25))
	for y: float in [0.95, 2.72, 2.95, 3.65]:  # the joints between the panels
		near.wall("plain", at.call(3.2, face + 0.012), at.call(5.5, face + 0.012), y, y + 0.03, out, EX_BROWN.darkened(0.45))
	# A lamp on the brick, and the red bell of the fire alarm.
	near.box("plain", _at3(at.call(5.95, face + 0.09), 2.75), Vector3(0.26, 0.3, 0.26), Color(0.72, 0.72, 0.7))
	near.box("bulb", _at3(at.call(5.95, face + 0.09), 2.57), Vector3(0.18, 0.06, 0.18), Color(1, 0.93, 0.8))
	near.box("plain", _at3(at.call(2.85, face + 0.05), 2.7), Vector3(0.16, 0.12, 0.16), Color(0.75, 0.1, 0.1))
	# The planter, with a shrub under each window and grasses between.
	_block(k, "plain", o, al, out, Vector2(u + 2.6, u + 6.5), Vector2(-0.12, 0.1), Vector2(0.0, 0.42), EX_FRAME.lightened(0.08))
	_block(k, "plain", o, al, out, Vector2(u + 2.6, u + 6.5), Vector2(face, -0.12), Vector2(0.0, 0.34), Color(0.23, 0.18, 0.14))
	for i in 7:
		var w: Vector2 = at.call(2.95 + i * 0.53, -0.5 + 0.1 * sin(i * 2.3 + u))
		var tall := 0.34 + 0.16 * absf(sin(i * 1.7 + u))
		near.tube("plain", _at3(w, 0.34), 0.13, tall * 0.55, HEDGE.lightened(0.05 + 0.05 * (i % 3)), 6, 0.24, false)
		near.tube("plain", _at3(w, 0.34 + tall * 0.55), 0.24, tall * 0.45, HEDGE.lightened(0.09 + 0.05 * (i % 3)), 6, 0.05)


static func _at3(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


## A row of townhouses behind the concrete frame. `o` is the left end of the wall above, seen from
## the street, `al` runs to the right. `lead` metres before the first column.
static func _ex_row(k: Kit, near: Kit, o: Vector2, al: Vector2, out: Vector2, l: float, count: int, depth: float, first := 0) -> void:
	var lead := (l - count * 7.0) * 0.5
	var top := EX_POD - 1.15
	var frame := 0.7
	for i in count:
		_townhouse(k, near, o, al, out, lead + i * 7.0, EX_DOORS[(i + first) % EX_DOORS.size()])
	for i in count + 1:
		var u := lead + i * 7.0
		var w := Vector2(u - 0.5, u + 0.5)
		if i == 0:
			w.x = 0.0
		if i == count:
			w.y = l
		_block(k, "plain", o, al, out, w, Vector2(-2.0, frame), Vector2(0.0, top), EX_FRAME)
		_stop_block(k, o, al, out, w, Vector2(-1.0, frame), Vector2(0.0, EX_POD))
	_ex_beam(k, o, al, out, Vector2(0.0, l), 0.0)
	_stop_block(k, o, al, out, Vector2(0.0, l), Vector2(-depth, 0.1), Vector2(0.0, EX_POD))
	# The back of the row, inside the bus loop.
	k.wall("plain", o - out * depth, o + al * l - out * depth, 0.0, EX_SOFFIT, -out, Color(0.6, 0.6, 0.58))
	for e: Array in [[0.0, -1.0], [l, 1.0]]:
		k.wall("plain", o + al * e[0] - out * depth, o + al * e[0] - out * 2.0, 0.0, EX_POD, al * e[1], EX_FRAME)


## The beam along the top of the frame, and what's under and over it.
static func _ex_beam(k: Kit, o: Vector2, al: Vector2, out: Vector2, u: Vector2, inside: float) -> void:
	var top := EX_POD - 1.15
	var f0 := o + al * u.x + out * 0.7
	var f1 := o + al * u.y + out * 0.7
	var b0 := o + al * u.x - out * (2.0 + inside)
	var b1 := o + al * u.y - out * (2.0 + inside)
	k.wall("plain", f0, f1, top, EX_POD - 0.12, out, EX_FRAME)
	k.wall("plain", f0 + out * 0.08, f1 + out * 0.08, EX_POD - 0.12, EX_POD, out, EX_BROWN)
	k.quad("plain", Kit._v(f0 + out * 0.08, EX_POD), Kit._v(f1 + out * 0.08, EX_POD), Kit._v(o + al * u.y, EX_POD), Kit._v(o + al * u.x, EX_POD), Vector3.UP, EX_FRAME)
	k.quad("plain", Kit._v(f0, top), Kit._v(f1, top), Kit._v(b1, top), Kit._v(b0, top), Vector3.DOWN, EX_FRAME.darkened(0.12))
	for e: Array in [[f0, b0, -1.0], [f1, b1, 1.0]]:
		k.wall("plain", e[0], e[1], top, EX_POD, al * e[2], EX_FRAME)


## A young tree, slim and upright: aspens in the garden, saplings along the pavement.
static func _aspen(k: Kit, at: Vector3, tall: float, leaf: Color) -> void:
	var r := tall * 0.135
	k.tube("plain", at, 0.07, tall * 0.42, Color(0.58, 0.54, 0.47), 6, 0.05, false)
	var y := 0.3
	for ring: Array in [[0.35, 0.85, 0.14, 0.86], [0.85, 1.0, 0.2, 0.96], [1.0, 0.72, 0.2, 1.06], [0.72, 0.1, 0.16, 1.16]]:
		k.tube("plain", at + Vector3(0, tall * y, 0), r * ring[0], tall * ring[2], leaf * Color(ring[3], ring[3], ring[3]), 9, r * ring[1], false)
		y += ring[2]


## A staircase you can (just about) drive up: from `a` at the bottom to `b` at the top.
static func _ex_steps(k: Kit, near: Kit, a: Vector2, b: Vector2, wide: float, y1: float) -> void:
	var way := (b - a).normalized()
	var side := Vector2(-way.y, way.x)
	var l := a.distance_to(b)
	var n := 30
	var pale := Color(0.6, 0.595, 0.575)
	for i in n:
		var p := a + way * l * i / n
		var q := a + way * l * (i + 1.0) / n
		var y := y1 * i / n
		var y2 := y1 * (i + 1.0) / n
		k.wall("plain", p - side * wide * 0.5, p + side * wide * 0.5, y, y2, -way, pale.darkened(0.16))
		k.quad("plain", Kit._v(p - side * wide * 0.5, y2), Kit._v(p + side * wide * 0.5, y2), Kit._v(q + side * wide * 0.5, y2), Kit._v(q - side * wide * 0.5, y2), Vector3.UP, pale)
	# The ramp the wheels feel.
	var r := [Kit._v(a - side * wide * 0.5, 0.0), Kit._v(a + side * wide * 0.5, 0.0), Kit._v(b + side * wide * 0.5, y1 + 0.02), Kit._v(b - side * wide * 0.5, y1 + 0.02)]
	k.solid.append_array(PackedVector3Array([r[0], r[1], r[2], r[0], r[2], r[3]]))
	# Its cheeks: solid concrete with a top that slopes, lamps along the inside, and a handrail.
	for s: float in [-1.0, 1.0]:
		var c := side * s
		for face: Array in [[wide * 0.5, -1.0], [wide * 0.5 + 0.45, 1.0]]:
			var p: Vector2 = a + c * face[0]
			var q: Vector2 = b + c * face[0]
			k.quad("plain", Kit._v(p, 0.0), Kit._v(q, 0.0), Kit._v(q, y1 + 1.0), Kit._v(p, 1.0), _at3(c * float(face[1]), 0.0), EX_FRAME)
			k.solid.append_array(PackedVector3Array([Kit._v(p, 0.0), Kit._v(q, 0.0), Kit._v(q, y1 + 1.0), Kit._v(p, 0.0), Kit._v(q, y1 + 1.0), Kit._v(p, 1.0)]))
		var i0 := a + c * wide * 0.5
		var o0 := a + c * (wide * 0.5 + 0.45)
		k.quad("plain", Kit._v(i0, 1.0), Kit._v(o0, 1.0), Kit._v(o0 + way * l, y1 + 1.0), Kit._v(i0 + way * l, y1 + 1.0), Vector3.UP, EX_FRAME.lightened(0.1))
		k.wall("plain", i0, o0, 0.0, 1.0, -way, EX_FRAME)
		k.wall("plain", i0 + way * l, o0 + way * l, 0.0, y1 + 1.0, way, EX_FRAME)
		k.solid.append_array(PackedVector3Array([Kit._v(i0, 0.0), Kit._v(o0, 0.0), Kit._v(o0, 1.0), Kit._v(i0, 0.0), Kit._v(o0, 1.0), Kit._v(i0, 1.0)]))
		near.bar("plain", Kit._v(i0 - c * 0.08, 1.35), Kit._v(i0 - c * 0.08 + way * l, y1 + 1.35), 0.05, Color(0.55, 0.57, 0.6))
		for j in 8:
			var p := i0 - c * 0.03 + way * l * (j + 0.5) / 8.0
			near.box("bulb", Kit._v(p, y1 * (j + 0.5) / 8.0 + 0.55), Vector3(0.1, 0.1, 0.1) * 1.6, Color(1, 0.9, 0.72))


static func exchange(n: Node3D, lm: Dictionary, land: Node) -> void:
	make_materials(land)
	frame(n, lm)
	var k := Kit.new()
	k.rng.seed = 5955
	var near := Kit.new()
	near.rng.seed = 3
	var above := func(floors: int) -> float: return EX_POD + floors * EX_FH

	# The corner of the street, and which way each wing runs: `al` to the right as you face it.
	var ne := Vector2(36.4, -68.2)
	var east_t := (ne - Vector2(28.0, -22.7)).normalized()
	var out_t := Vector2(-east_t.y, east_t.x)
	var east_m := (Vector2(25.4, -17.3) - Vector2(21.8, 21.3)).normalized()
	var out_m := Vector2(-east_m.y, east_m.x)
	var east_s := (Vector2(18.4, 29.0) - Vector2(18.9, 71.0)).normalized()
	var out_s := Vector2(-east_s.y, east_s.x)
	var west := Vector2(-1.0, 0.0)
	var north := Vector2(0.0, -1.0)

	# -- The tall wing, twelve storeys, over the way in for the buses.
	var t0 := Vector2(28.0, -22.7)
	var t_len := t0.distance_to(ne) - 13.0
	var t_deep := 15.6
	var t_top: float = above.call(9)
	_ex_side(k, near, t0, t0 + east_t * t_len, out_t, [1, 2, 2, 2, 2])
	_ex_side(k, near, t0 - out_t * t_deep, t0 + east_t * t_len - out_t * t_deep, -out_t, [1, 2, 2, 2, 2], "brick", EX_WHITE, EX_ROW, 3)
	_ex_side(k, near, t0 - out_t * 6.4, t0 - out_t * t_deep, -east_t, [1, 2, 2, 2, 2], "brick", EX_WHITE, ["N", "W"])
	_ex_roof(k, near, t0, east_t, out_t, t_len, t_deep, t_top + EX_FH)
	_ex_core(k, near, t0, -east_t, out_t, Vector2(0.0, 2.6), Vector2(-6.4, -0.35), t_top + EX_FH + 3.0, -1.6)

	# -- The tower on the corner: charcoal brick, with every floor's window wrapped round the edge.
	var b0 := ne - east_t * 13.0
	var c_top: float = above.call(11)
	var wood := Color(0.36, 0.29, 0.25)
	for side: Array in [[ne, -east_t, out_t, 13.0], [ne, -out_t, east_t, 15.6]]:
		var o: Vector2 = side[0]
		var way: Vector2 = side[1]
		var out: Vector2 = side[2]
		var l: float = side[3]
		var bay := 4.6
		for f in 11:
			var y: float = above.call(f)
			k.wall("plain", o, o + way * bay, y, y + 0.95, out, wood)
			k.wall("lit" if k.rng.randf() < 0.5 else "glass", o, o + way * bay * 0.5, y + 0.95, y + EX_FH, out, Color(0.46, 0.56, 0.55))
			k.wall("lit" if k.rng.randf() < 0.5 else "glass", o + way * bay * 0.5, o + way * bay, y + 0.95, y + EX_FH, out, Color(0.38, 0.48, 0.5))
			for m: float in [0.04, bay * 0.25, bay * 0.5, bay * 0.75, bay - 0.05]:
				near.wall("plain", o + way * (m - 0.04) + out * 0.03, o + way * (m + 0.04) + out * 0.03, y + 0.95, y + EX_FH, out, EX_BROWN.darkened(0.3))
			near.wall("plain", o + out * 0.03, o + way * bay + out * 0.03, y + 1.45, y + 1.52, out, EX_BROWN.darkened(0.3))
		var rest := l - bay
		# Slim windows in two groups, in rows of two storeys with one at the top.
		var cells := 5 if rest > 10.0 else 3
		for c in cells:
			var from := o + way * (bay + rest * c / cells)
			var to := o + way * (bay + rest * (c + 1.0) / cells)
			var y := EX_POD
			for g: int in [1, 2, 2, 2, 2, 2]:
				var spans: Array = [[1.9, "glass"]]
				for more in g - 1:
					spans.append_array([[1.0, "plain", EX_BROWN], [1.9, "glass"]])
				_slot(k, near, "cbrick", from, to, y, y + g * EX_FH, out, EX_BRICK, 0.7, 0.5, spans, bay + rest * c / cells)
				y += g * EX_FH
		k.wall("cbrick", o + way * bay, o + way * l, c_top, c_top + 2.6, out, EX_BRICK, bay)
		k.wall("cbrick", o, o + way * bay, c_top + 0.4, c_top + 2.6, out, EX_BRICK)
	# The slab over the corner glass, and the tower's back, plain brick.
	for side: Array in [[ne, -east_t, out_t], [ne, -out_t, east_t]]:
		_block(k, "plain", side[0], side[1], side[2], Vector2(-1.2 if side[1] == -east_t else 0.0, 5.0), Vector2(-0.2, 1.2), Vector2(c_top, c_top + 0.4), Color(0.6, 0.59, 0.57))
	var back := ne - out_t * 15.6
	k.wall("cbrick", b0, b0 - out_t * 15.6, EX_POD, c_top + 2.6, -east_t, EX_BRICK)
	for c in 3:
		var from := back - east_t * 13.0 * c / 3.0
		var y := EX_POD
		for g: int in [1, 2, 2, 2, 2, 2]:
			var spans: Array = [[1.9, "glass"]]
			for more in g - 1:
				spans.append_array([[1.0, "plain", EX_BROWN], [1.9, "glass"]])
			_slot(k, near, "cbrick", from, back - east_t * 13.0 * (c + 1.0) / 3.0, y, y + g * EX_FH, -out_t, EX_BRICK, 0.7, 0.5, spans, 0.0)
			y += g * EX_FH
	k.wall("cbrick", back, back - east_t * 13.0, c_top, c_top + 2.6, -out_t, EX_BRICK)
	k.slab("plain", PackedVector2Array([ne, b0, b0 - out_t * 15.6, back]), c_top + 2.6, Color(0.42, 0.42, 0.42))

	# -- Along Student Union Boulevard: eight storeys.
	var n0 := Vector2(12.4, -69.0)
	var n_len := 45.4
	var n_deep := 18.0
	_ex_side(k, near, n0, n0 + west * n_len, north, [1, 2, 2], "brick", EX_WHITE, EX_ROW, 1)
	_ex_side(k, near, n0 - north * n_deep, n0 + west * n_len - north * n_deep, -north, [1, 2, 2])
	_ex_side(k, near, n0 + west * n_len - north * 6.4, n0 + west * n_len - north * n_deep, west, [1, 2, 2], "brick", EX_WHITE, ["N", "N", "W"])
	_ex_roof(k, near, n0, west, north, n_len, n_deep, above.call(5) + EX_FH)
	_ex_core(k, near, n0 + west * n_len, west, north, Vector2(0.0, 3.4), Vector2(-6.4, -0.35), float(above.call(6)) + 3.0, -1.6)
	# Brown boards where it meets the tower.
	var link := PackedVector2Array([Vector2(12.4, -66.6), Vector2(21.0, -66.6), Vector2(18.6, -54.0), Vector2(13.6, -51.6), Vector2(12.4, -52.0)])
	for s: Array in sides(link):
		if absf((s[2] as Vector2).x) > 0.9:
			continue
		var c := maxi(roundi(float(s[3]) / 2.6), 1)
		for f in 6:
			for w in c:
				var from: Vector2 = (s[0] as Vector2).lerp(s[1], float(w) / c)
				var to: Vector2 = (s[0] as Vector2).lerp(s[1], (w + 1.0) / c)
				k.window("lap", from, to, above.call(f), above.call(f + 1), s[2], EX_BROWN, Rect2(from.distance_to(to) * 0.5 - 0.45, 0.8, 0.9, 1.5), Color(0.4, 0.48, 0.5), 0.1)
	k.slab("plain", link, above.call(6), Color(0.42, 0.42, 0.42))

	# -- The middle wing, eight storeys, and the last one, six.
	var m0 := Vector2(21.8, 21.3)
	var m_len := m0.distance_to(Vector2(25.4, -17.3))
	_ex_side(k, near, m0, m0 + east_m * m_len, out_m, [1, 2, 2], "brick", EX_WHITE, EX_ROW, 2)
	_ex_side(k, near, m0 - out_m * 18.8, m0 + east_m * m_len - out_m * 18.8, -out_m, [1, 2, 2])
	_ex_side(k, near, m0 + east_m * m_len, m0 + east_m * m_len - out_m * 18.8, east_m, [1, 2, 2], "brick", EX_WHITE, ["N", "W"])
	_ex_side(k, near, m0 - out_m * 6.4, m0 - out_m * 18.8, -east_m, [1, 2, 2], "brick", EX_WHITE, ["N", "W"])
	_ex_roof(k, near, m0, east_m, out_m, m_len, 18.8, above.call(5) + EX_FH)
	_ex_core(k, near, m0, -east_m, out_m, Vector2(0.0, 3.4), Vector2(-6.4, -0.35), float(above.call(6)) + 3.0, -1.6)
	var s0 := Vector2(18.9, 71.0)
	var s_len := 42.0
	_ex_side(k, near, s0, s0 + east_s * s_len, out_s, [1, 2], "brick", EX_WHITE, EX_ROW, 4)
	_ex_side(k, near, s0 - out_s * 15.8, s0 + east_s * s_len - out_s * 15.8, -out_s, [1, 2])
	_ex_side(k, near, s0 + east_s * s_len, s0 + east_s * s_len - out_s * 15.8, east_s, [1, 2], "brick", EX_WHITE, ["N", "W"])
	k.wall("brick", s0 - out_s * 6.4, s0 - out_s * 15.8, EX_DECK, above.call(3), -east_s, EX_WHITE)  # a blank end
	_ex_side(k, near, s0 - out_s * 6.4, s0 - out_s * 15.8, -east_s, [], "brick", EX_WHITE, ["N"])
	_ex_roof(k, near, s0, east_s, out_s, s_len, 15.8, above.call(3) + EX_FH)
	_ex_core(k, near, s0, -east_s, out_s, Vector2(0.0, 2.4), Vector2(-6.4, -0.35), float(above.call(4)) + 3.0, -1.6)

	# The stairs in the gaps between the wings.
	_ex_stairs(k, Vector2(23.0, -16.0), Vector2(24.6, -26.0), Vector2(0.987, 0.158), EX_POD, above.call(6))
	_ex_stairs(k, Vector2(8.6, -19.0), Vector2(12.6, -27.0), Vector2(-0.894, -0.447), EX_DECK, above.call(6))
	_ex_stairs(k, Vector2(17.4, 30.0), Vector2(17.8, 20.5), Vector2(0.999, 0.042), EX_POD, above.call(4))
	_ex_stairs(k, Vector2(6.6, 30.0), Vector2(6.9, 18.5), Vector2(-1.0, -0.02), EX_DECK, above.call(4))
	k.slab("plain", PackedVector2Array([Vector2(23.0, -16.0), Vector2(24.6, -26.0), Vector2(12.6, -27.0), Vector2(8.6, -19.0), Vector2(8.6, -16.0)]), above.call(6), Color(0.45, 0.45, 0.45))
	k.slab("plain", PackedVector2Array([Vector2(17.4, 30.0), Vector2(17.8, 20.5), Vector2(6.9, 18.5), Vector2(6.6, 30.0)]), above.call(4), Color(0.45, 0.45, 0.45))
	# Their doors at the pavement: glass, dark frames, a white panel over.
	for d: Array in [[Vector2(23.0, -16.0), Vector2(24.6, -26.0), Vector2(0.987, 0.158)], [Vector2(17.4, 30.0), Vector2(17.8, 20.5), Vector2(0.999, 0.042)]]:
		var a: Vector2 = d[0]
		var b: Vector2 = d[1]
		k.wall("glass", a, b, 0.0, 5.4, d[2], Color(0.3, 0.36, 0.38))
		k.wall("plain", a, b, 5.4, EX_POD, d[2], Color(0.86, 0.87, 0.86))
		var way := (b - a).normalized()
		for i in 9:
			var p := a + way * (0.4 + i * 1.12) + (d[2] as Vector2) * 0.04
			near.wall("plain", p, p + way * 0.08, 0.0, 5.4, d[2], DARK)
		for y: float in [2.5, 3.9]:
			near.wall("plain", a + (d[2] as Vector2) * 0.04, b + (d[2] as Vector2) * 0.04, y, y + 0.09, d[2], DARK)
		k.stop(PackedVector2Array([a, b, b - (d[2] as Vector2) * 8.0, a - (d[2] as Vector2) * 8.0]), EX_POD)

	# -- At the pavement. Two townhouses, then the way in for the buses, then the corner.
	_ex_row(k, near, t0, east_t, out_t, 14.8, 2, 11.0)
	_ex_row(k, near, m0, east_m, out_m, m_len, 5, 11.0, 1)
	_ex_row(k, near, s0, east_s, out_s, s_len, 5, 10.0)
	_ex_row(k, near, n0, west, north, 37.2, 5, 11.0)
	var gate := Vector2(14.8, 27.4)  # the buses' way in, along the tall wing
	_ex_beam(k, t0, east_t, out_t, gate, 0.0)
	k.wall("plain", t0 + east_t * gate.x - out_t * 2.0, t0 + east_t * gate.y - out_t * 2.0, EX_SOFFIT, EX_POD - 1.15, out_t, EX_FRAME.darkened(0.25))
	letters(n, "BUS EXCHANGE", _at3(t0 + east_t * 21.1 + out_t * 0.74, EX_POD - 0.64), atan2(out_t.x, out_t.y), 0.55, Color(0.2, 0.2, 0.21), 220.0)
	_block(k, "plain", t0, east_t, out_t, Vector2(gate.y, gate.y + 1.2), Vector2(-15.6, 0.7), Vector2(0.0, EX_POD), EX_FRAME)
	_stop_block(k, t0, east_t, out_t, Vector2(gate.y, gate.y + 1.2), Vector2(-15.6, 0.7), Vector2(0.0, EX_POD))
	# The corner: a double-height common room, all glass between brick, lit up in the evening.
	var g0 := gate.y + 1.2
	var full := t0.distance_to(ne)
	for side: Array in [[t0 + east_t * g0, east_t, out_t, full - g0 + 1.4, 2.6], [ne + out_t * 1.4, -out_t, east_t, 17.0, 0.0]]:
		var o: Vector2 = side[0]
		var way: Vector2 = side[1]
		var out: Vector2 = side[2]
		var l: float = side[3]
		var from: float = side[4]
		var v := out * 1.4
		k.wall("cbrick", o + v, o + way * l + v, 5.3, EX_POD + 0.5, out, EX_BRICK)
		if from > 0.0:
			k.wall("cbrick", o + v, o + way * from + v, 0.0, 5.3, out, EX_BRICK)
		var end := l - (0.0 if from > 0.0 else 3.0)
		if from == 0.0:
			k.wall("cbrick", o + way * end + v, o + way * l + v, 0.0, 5.3, out, EX_BRICK)
		var c := roundi((end - from) / 1.35)
		var set_in := out * 1.0
		k.quad("plain", Kit._v(o + way * from + v, 5.3), Kit._v(o + way * end + v, 5.3), Kit._v(o + way * end + set_in, 5.3), Kit._v(o + way * from + set_in, 5.3), Vector3.DOWN, EX_FRAME)
		k.wall("cbrick", o + way * from + set_in, o + way * end + set_in, 0.0, 0.35, out, EX_BRICK)
		for i in c:
			var p := o + way * lerpf(from, end, float(i) / c) + set_in
			var q := o + way * lerpf(from, end, (i + 1.0) / c) + set_in
			for r in 4:
				k.wall("glow", p, q, 0.35 + r * 1.2375, 0.35 + (r + 1) * 1.2375, out, Color(0.44, 0.5, 0.48) * k.rng.randf_range(0.9, 1.1))
			near.wall("plain", p + out * 0.04, p + out * 0.04 + way * 0.09, 0.35, 5.3, out, DARK)
		for r in 5:
			near.wall("plain", o + way * from + set_in + out * 0.05, o + way * end + set_in + out * 0.05, 0.35 + r * 1.2, 0.42 + r * 1.2, out, DARK)
		for r in 4:  # cedar louvres near one end
			near.wall("plain", o + way * (from + 0.2) + set_in + out * 0.1, o + way * (from + 3.6) + set_in + out * 0.1, 1.3 + r * 1.0, 1.72 + r * 1.0, out, WOOD.lightened(0.1))
	var pad := PackedVector2Array([t0 + east_t * g0 + out_t * 1.4, ne + (out_t + east_t) * 1.4, ne + east_t * 1.4 - out_t * 15.6, t0 + east_t * g0 - out_t * 15.6])
	k.slab("plain", pad, EX_POD + 0.5, Color(0.5, 0.5, 0.5))
	k.wall("plain", pad[3], pad[2], 0.0, EX_POD + 0.5, -out_t, Color(0.6, 0.6, 0.58))
	k.wall("cbrick", pad[2], pad[2] - Vector2(8.2, -1.6), 0.0, EX_POD, Vector2(-0.19, -0.98), EX_BRICK)
	k.stop(pad, EX_POD)
	letters(n, "EXCHANGE RESIDENCE", _at3(ne - out_t * 9.4 + east_t * 1.46, 6.35), atan2(east_t.x, east_t.y), 0.62, WHITE, 260.0)
	# The west end of the boulevard side: a brick box with a glass corner, by the stairs.
	var w0 := n0 + west * 37.2
	_block(k, "cbrick", w0, west, north, Vector2(0.0, 8.0), Vector2(-9.0, 1.4), Vector2(5.0, EX_POD + 0.5), EX_BRICK)
	_block(k, "glow", w0, west, north, Vector2(2.2, 7.7), Vector2(-8.6, 1.0), Vector2(0.3, 5.0), Color(0.42, 0.48, 0.47))
	_block(k, "cbrick", w0, west, north, Vector2(0.0, 2.2), Vector2(-9.0, 1.4), Vector2(0.0, 5.0), EX_BRICK)
	_block(k, "plain", w0, west, north, Vector2(2.2, 7.7), Vector2(-8.6, 1.0), Vector2(0.0, 0.3), EX_FRAME)
	for i in 5:
		near.bar("plain", _at3(w0 + west * (2.3 + i * 1.33) + north * 1.03, 0.3), _at3(w0 + west * (2.3 + i * 1.33) + north * 1.03, 5.0), 0.08, DARK)
	for y: float in [2.5, 3.7]:
		near.bar("plain", _at3(w0 + west * 2.2 + north * 1.03, y), _at3(w0 + west * 7.7 + north * 1.03, y), 0.08, DARK)
	near.box("plain", _at3(w0 + west * 5.0 + north * 1.6, 2.9), Vector3(4.6, 0.12, 1.4), WHITE)
	_stop_block(k, w0, west, north, Vector2(0.0, 8.0), Vector2(-9.0, 1.4), Vector2(0.0, EX_POD))

	# -- The bus loop under the garden.
	var deck := PackedVector2Array([Vector2(-36.3, -50.8), Vector2(-36.3, -42.0), Vector2(-23.6, -39.1), Vector2(-22.6, 60.8), Vector2(-4.9, 77.9), Vector2(14.6, 78.4),
			Vector2(14.6, 70.5), Vector2(13.5, 30.0), Vector2(16.0, 18.0), Vector2(18.5, -17.0), Vector2(18.0, -40.0), Vector2(20.0, -57.0), Vector2(12.0, -58.5), Vector2(-36.3, -58.5)])
	k.slab("plain", deck, EX_SOFFIT, Color(0.5, 0.5, 0.49), false)
	var over := PackedVector2Array([Vector2(18.0, -40.0), t0 + east_t * 14.8 - out_t * 2.0, t0 + east_t * 28.6 - out_t * 2.0, Vector2(20.0, -57.0)])
	k.slab("plain", over, EX_SOFFIT, Color(0.5, 0.5, 0.49), false)
	k.stop(deck, EX_DECK, EX_SOFFIT)
	k.stop(over, EX_DECK, EX_SOFFIT)
	# Its edge: a deep band of concrete.
	for i in 5:
		var a := deck[i]
		var b := deck[i + 1]
		var d := (b - a).normalized()
		var out := Vector2(-d.y, d.x)
		if i == 4:
			b.x = 6.4  # the big stairs come up here
		var u := Vector2(0.0, a.distance_to(b))
		if i == 0:
			continue  # and the others here
		_block(k, "plain", a, d, out, u, Vector2(-0.4, 0.5), Vector2(EX_SOFFIT - 0.5, EX_DECK + 0.95), EX_FRAME)
		_stop_block(k, a, d, out, u, Vector2(-0.4, 0.5), Vector2(EX_SOFFIT - 0.5, EX_DECK + 0.95))
	# Columns with blue heads, and long lamps between them.
	var blues: Array[Color] = [Color(0.1, 0.3, 0.66), Color(0.05, 0.5, 0.78), Color(0.3, 0.2, 0.55), Color(0.08, 0.22, 0.5)]
	for i in 10:
		var z := -36.0 + i * 10.6
		for x: float in [-20.6, 6.8]:
			if x > 0.0 and (z < -30.0 or z > 66.0):
				continue
			k.box("plain", Vector3(x, 1.6, z), Vector3(0.8, 3.2, 1.3), EX_FRAME)
			k.box("plain", Vector3(x, 4.05, z), Vector3(0.84, 1.7, 1.34), blues[i % 4])
			k.stop(rect(x - 0.42, z - 0.67, x + 0.42, z + 0.67), EX_SOFFIT)
			near.box("plain", Vector3(x, 3.5, z), Vector3(0.88, 0.34, 0.9), WHITE)
		k.box("on", Vector3(-9.0, EX_SOFFIT - 0.06, z + 5.0), Vector3(0.3, 0.12, 5.0), Color(1, 0.95, 0.85))
		k.box("on", Vector3(2.0, EX_SOFFIT - 0.06, z + 5.0), Vector3(0.3, 0.12, 5.0), Color(1, 0.95, 0.85))
	for i in 6:
		k.box("on", Vector3(-8.0 + i * 6.0, EX_SOFFIT - 0.06, -42.0), Vector3(3.6, 0.12, 0.3), Color(1, 0.95, 0.85))
	# Bays painted on the ground for the buses to wait in.
	for i in 5:
		var z := -30.0 + i * 21.2
		k.box("plain", Vector3(-14.0, 0.02, z), Vector3(9.0, 0.04, 0.16), Color(0.85, 0.72, 0.2), Basis(Vector3.UP, 0.45))
	# Three of the city's buses waiting in them.
	var bus: PackedScene = load("res://cars/models/bus.glb")
	for spot: Array in [[Vector3(-13.6, 0.0, -9.0), 0.45], [Vector3(-13.6, 0.0, 12.2), 0.45], [Vector3(-13.6, 0.0, 54.6), 0.45]]:
		var b: Node3D = bus.instantiate()
		b.position = spot[0]
		b.rotation.y = PI * 0.5 + float(spot[1])
		n.add_child(b)
		for mi: MeshInstance3D in b.find_children("*", "MeshInstance3D", true, false):
			mi.visibility_range_end = 260.0
			for i in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
				if m and mi.mesh.surface_get_format(i) & Mesh.ARRAY_FORMAT_COLOR and not m.vertex_color_use_as_albedo:
					m = m.duplicate()
					m.vertex_color_use_as_albedo = true
					mi.set_surface_override_material(i, m)
		var way := Vector2.from_angle(-b.rotation.y - PI * 0.5)
		var across := Vector2(-way.y, way.x)
		_stop_block(k, Vector2(b.position.x, b.position.z), way, across, Vector2(-6.05, 6.05), Vector2(-1.28, 1.28), Vector2(0.0, 3.1))
	# The platform and its long glass shelter, where you get off.
	k.box("plain", Vector3(-35.6, 4.05, 37.0), Vector3(4.6, 0.16, 80.0), Color(0.3, 0.55, 0.62))
	for i in 11:
		var z := -1.0 + i * 7.6
		k.box("plain", Vector3(-36.9, 2.0, z), Vector3(0.22, 4.0, 0.22), Color(0.85, 0.86, 0.86))
		k.box("plain", Vector3(-35.6, 3.88, z), Vector3(4.4, 0.18, 0.16), Color(0.85, 0.86, 0.86))
		k.stop(rect(-37.1, z - 0.2, -36.7, z + 0.2), 4.0)
		if i % 2 == 0 and i < 10:
			k.box("glass", Vector3(-36.9, 1.6, z + 3.8), Vector3(0.06, 1.9, 5.6), Color(0.45, 0.62, 0.68))
			near.box("plain", Vector3(-36.3, 0.48, z + 3.8), Vector3(0.5, 0.1, 3.4), WOOD)
			for e: float in [-1.4, 1.4]:
				near.box("plain", Vector3(-36.3, 0.22, z + 3.8 + e), Vector3(0.4, 0.44, 0.1), DARK)
	# The drivers' room: a wedge of glass and cedar under a tilted white roof.
	var room := PackedVector2Array([Vector2(-22.6, 66.0), Vector2(-22.8, 83.2), Vector2(-9.8, 80.6), Vector2(-6.5, 79.0)])
	for s: Array in sides(room):
		k.wall("glow" if float(s[3]) > 12.0 else "lap", s[0], s[1], 0.0, 3.7, s[2], Color(0.4, 0.5, 0.5) if float(s[3]) > 12.0 else WOOD)
	k.stop(room, 4.0)
	var lid := Geometry2D.offset_polygon(room, 1.1, Geometry2D.JOIN_MITER)[0]
	for s: Array in sides(lid):
		k.wall("plain", s[0], s[1], 3.7, 4.1, s[2], WHITE)
	k.slab("plain", lid, 4.1, WHITE)
	k.slab("plain", lid, 3.7, WHITE.darkened(0.1), false)

	# -- The garden on top.
	var tile := Color(0.5, 0.5, 0.49)
	var grass := Color(0.24, 0.38, 0.12)
	k.slab("plain", rect(-17.5, -8.0, -2.6, 40.0), EX_DECK, grass)
	k.slab("pavers", rect(-2.6, -8.0, 9.0, 40.0), EX_DECK, tile)
	k.slab("pavers", rect(-23.0, -8.0, -17.5, 40.0), EX_DECK, tile)
	k.slab("pavers", PackedVector2Array([Vector2(-36.3, -51.5), Vector2(-36.3, -42.0), Vector2(-23.6, -39.1), Vector2(-23.3, -8.0), Vector2(9.0, -8.0), Vector2(16.0, -52.0)]), EX_DECK, tile)
	k.slab("pavers", PackedVector2Array([Vector2(-22.8, 40.0), Vector2(-22.6, 60.8), Vector2(-4.9, 77.9), Vector2(14.6, 78.4), Vector2(14.6, 70.0), Vector2(9.0, 40.0)]), EX_DECK, tile)
	# Dark brick at the foot of the wings on this side, with the common room's windows in it.
	for foot: Array in [[n0 - north * n_deep, n0 + west * n_len - north * n_deep, -north], [t0 - out_t * t_deep, b0 - out_t * t_deep, -out_t],
			[m0 - out_m * 18.8, m0 + east_m * m_len - out_m * 18.8, -out_m], [s0 - out_s * 15.8, s0 + east_s * s_len - out_s * 15.8, -out_s],
			[n0 + west * n_len - north * 6.4, n0 + west * n_len - north * n_deep, west]]:
		k.wall("cbrick", foot[0], foot[1], EX_DECK, EX_POD, foot[2], EX_BRICK)
	# Red and copper planting all down the edge over the buses, behind a low wall.
	for i in 24:
		var z := -36.0 + i * 4.0
		k.box("plain", Vector3(-21.3, EX_DECK + 0.3, z), Vector3(2.2, 0.6, 4.0), [Color(0.33, 0.16, 0.11), Color(0.28, 0.24, 0.11), Color(0.38, 0.13, 0.1)][i % 3])
	k.box("plain", Vector3(-20.0, EX_DECK + 0.25, 10.0), Vector3(0.35, 0.5, 96.0), WHITE.darkened(0.12))
	k.stop(rect(-22.6, -38.0, -19.8, 58.0), EX_DECK + 0.6, EX_DECK)
	# The cedar deck with its nine trees, yellow chairs, and benches along the path.
	var plank := Color(0.66, 0.5, 0.35)
	k.box("lap", Vector3(-10.5, EX_DECK + 0.12, -19.0), Vector3(14.0, 0.24, 14.0), plank)
	for i in 9:
		var p := Vector3(-15.0 + (i % 3) * 4.5, EX_DECK + 0.24, -23.5 + (i / 3) * 4.5)
		near.tube("plain", p, 0.8, 0.3, Color(0.42, 0.24, 0.17), 10)
		near.tube("plain", p, 0.06, 1.7, Color(0.4, 0.33, 0.27), 5, 0.05, false)
		near.tube("plain", p + Vector3(0, 1.5, 0), 0.4, 0.9, Color(0.58, 0.6, 0.18), 7, 1.25, false)
		near.tube("plain", p + Vector3(0, 2.4, 0), 1.25, 1.3, Color(0.66, 0.65, 0.2), 7, 0.25)
	for i in 6:
		var p := Vector3(-13.0 + i * 1.7, EX_DECK, -10.4 + 0.4 * (i % 2))
		var yellow := Color(0.95, 0.74, 0.1)
		near.box("plain", p + Vector3(0, 0.34, 0), Vector3(0.62, 0.07, 0.62), yellow)
		near.box("plain", p + Vector3(0, 0.68, -0.34), Vector3(0.62, 0.8, 0.07), yellow, Basis(Vector3.RIGHT, -0.3))
		for e: float in [-0.36, 0.36]:
			near.box("plain", p + Vector3(e, 0.36, 0), Vector3(0.09, 0.5, 0.7), yellow)
	for i in 7:
		var z := -6.0 + i * 7.6
		near.box("plain", Vector3(-1.6, EX_DECK + 0.45, z), Vector3(0.55, 0.12, 3.6), WOOD.lightened(0.1))
		near.box("plain", Vector3(-1.6, EX_DECK + 0.2, z), Vector3(0.4, 0.4, 2.8), EX_FRAME)
		near.tube("plain", Vector3(-3.4, EX_DECK, z + 3.0), 0.06, 4.2, Color(0.2, 0.23, 0.22), 6, 0.05)
		near.tube("plain", Vector3(-3.4, EX_DECK + 4.2, z + 3.0), 0.46, 0.3, Color(0.2, 0.23, 0.22), 10, 0.1)
		near.box("bulb", Vector3(-3.4, EX_DECK + 4.16, z + 3.0), Vector3(0.34, 0.06, 0.34), Color(1, 0.93, 0.8))
	for i in 16:
		var z := -6.0 + i * 4.4
		var x := 2.4 if z < 18.0 else (3.4 if z < 29.0 else 1.6)
		k.box("plain", Vector3(x, EX_DECK + 0.25, z), Vector3(1.5, 0.5, 4.0), Color(0.35, 0.42, 0.2))
		_aspen(k, Vector3(x, EX_DECK + 0.4, z), 6.5 + 1.1 * sin(i * 2.1), Color(0.34, 0.45, 0.17).lerp(Color(0.52, 0.5, 0.18), 0.5 + 0.5 * sin(i * 1.3)))

	# -- The staircases, south and west.
	_ex_steps(k, near, Vector2(10.4, 95.0), Vector2(10.4, 78.4), 7.0, EX_DECK)
	_ex_steps(k, near, Vector2(-40.6, -66.5), Vector2(-40.6, -51.0), 6.0, EX_DECK)
	k.slab("pavers", rect(-44.1, -51.0, -36.3, -42.0), EX_DECK, tile)
	k.slab("plain", rect(-44.1, -51.0, -36.3, -42.0), EX_SOFFIT, Color(0.5, 0.5, 0.49), false)
	k.stop(rect(-44.1, -51.0, -36.3, -42.0), EX_DECK, 0.0)
	for e: Array in [[Vector2(-44.1, -51.0), Vector2(-44.1, -42.0)], [Vector2(-44.1, -42.0), Vector2(-36.3, -42.0)]]:
		var d: Vector2 = (e[1] - e[0]).normalized()
		_block(k, "plain", e[0], d, Vector2(-d.y, d.x), Vector2(0.0, (e[0] as Vector2).distance_to(e[1])), Vector2(-0.3, 0.1), Vector2(0.0, EX_DECK + 1.0), EX_FRAME)
		_stop_block(k, e[0], d, Vector2(-d.y, d.x), Vector2(0.0, (e[0] as Vector2).distance_to(e[1])), Vector2(-0.3, 0.1), Vector2(0.0, EX_DECK + 1.0))

	# Young trees along the pavement.
	for i in 5:
		_aspen(k, _at3(m0 + east_m * (3.6 + i * 7.6) + out_m * 3.4, 0.0), 4.6 + 0.4 * sin(i * 2.0), Color(0.3, 0.42, 0.15))
		_aspen(k, _at3(s0 + east_s * (3.6 + i * 8.2) + out_s * 3.4, 0.0), 4.5 + 0.4 * sin(i * 1.4), Color(0.3, 0.42, 0.15))
	for i in 6:
		_aspen(k, _at3(n0 + west * (1.5 + i * 7.4) + north * 4.6, 0.0), 4.6 + 0.4 * sin(i * 1.1), Color(0.33, 0.42, 0.15))
	k.finish(n, FAR)
	near.finish(n, NEAR, false)
