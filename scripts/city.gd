extends Node3D
## Milestone 1 placeholder city: a street grid with taller towers in the middle,
## a few parks with jump ramps, and water along the east side.
##
## All geometry is merged into a handful of meshes (one per material) so it
## stays fast on integrated graphics. Milestone 2 swaps this for real streets
## imported from OpenStreetMap.

@export var blocks_x := 8
@export var blocks_z := 8
## Size of one city block (x = east-west, y = north-south), in metres.
@export var block_size := Vector2(72.0, 52.0)
@export var road_width := 16.0
@export var sidewalk_width := 4.0
@export var city_seed := 1999
## Which blocks are parks (grid coordinates).
@export var park_blocks: Array[Vector2i] = [Vector2i(2, 5), Vector2i(5, 2), Vector2i(6, 6)]

const FLOOR_HEIGHT := 3.5
const BAY_WIDTH := 4.0
const CURB := 0.2
## Limestone, sandstone, brick, brown brick, steel-blue glass, dark glass, concrete.
const WALL_COLORS := [
	Color(0.72, 0.68, 0.60), Color(0.66, 0.56, 0.42), Color(0.55, 0.30, 0.24),
	Color(0.42, 0.32, 0.26), Color(0.42, 0.50, 0.58), Color(0.24, 0.27, 0.32),
	Color(0.58, 0.58, 0.56),
]

## Where the player starts: on a road near the centre, facing north.
var spawn_point := Transform3D.IDENTITY
## Total size of the street grid in metres.
var extent := Vector2.ZERO
var origin := Vector2.ZERO

var _rng := RandomNumberGenerator.new()
var _surfaces := {}
var _materials := {}
var _body: StaticBody3D
var _trees: Array[Vector3] = []


func _ready() -> void:
	build()


func build() -> void:
	_rng.seed = city_seed
	_make_materials()
	_body = StaticBody3D.new()
	_body.name = "Collision"
	add_child(_body)

	extent = Vector2(blocks_x * (block_size.x + road_width) + road_width,
			blocks_z * (block_size.y + road_width) + road_width)
	origin = -extent * 0.5

	_build_ground()
	for i in blocks_x:
		for j in blocks_z:
			var rect := block_rect(i, j)
			if Vector2i(i, j) in park_blocks:
				_build_park(rect)
			else:
				_build_block(rect)
	_build_markings()
	_build_lake_and_bounds()
	_commit_meshes()
	_build_trees()

	# Start in the right-hand lane of the middle north-south street, just south
	# of the central intersection.
	var road_x := road_center(blocks_x / 2, true)
	var road_z := road_center(blocks_z / 2, false)
	spawn_point = Transform3D(Basis.IDENTITY, Vector3(road_x + 4.0, 0.0, road_z + road_width * 0.5 + 20.0))


func block_rect(i: int, j: int) -> Rect2:
	return Rect2(origin.x + road_width + i * (block_size.x + road_width),
			origin.y + road_width + j * (block_size.y + road_width),
			block_size.x, block_size.y)


## Centre line of road number `k` (0 = west/north edge).
func road_center(k: int, north_south: bool) -> float:
	if north_south:
		return origin.x + road_width * 0.5 + k * (block_size.x + road_width)
	return origin.y + road_width * 0.5 + k * (block_size.y + road_width)


# --- City pieces -------------------------------------------------------------

func _build_ground() -> void:
	# Asphalt everywhere the grid is, stopping at the lakefront on the east.
	var margin := 120.0
	var x0 := origin.x - margin
	var x1 := -origin.x
	var z0 := origin.y - margin
	var z1 := -origin.y + margin
	var center := Vector3((x0 + x1) * 0.5, -0.5, (z0 + z1) * 0.5)
	_add_box("asphalt", "asphalt", center, Vector3(x1 - x0, 1.0, z1 - z0), true)


func _build_block(rect: Rect2) -> void:
	var c := rect.get_center()
	_add_box("sidewalk", "sidewalk", Vector3(c.x, CURB * 0.5, c.y), Vector3(rect.size.x, CURB, rect.size.y), true)

	# Taller towers toward the middle of the map.
	var d := c.length() / (extent.length() * 0.5)
	var downtown := clampf(1.0 - d * 1.7, 0.0, 1.0)

	var inner := rect.grow(-sidewalk_width)
	var nx := _rng.randi_range(1, 3)
	var nz := _rng.randi_range(1, 2)
	var lot_w := inner.size.x / nx
	var lot_d := inner.size.y / nz
	for a in nx:
		for b in nz:
			var gap := _rng.randf_range(0.0, 3.0)
			var lot := Rect2(inner.position.x + a * lot_w + gap * 0.5, inner.position.y + b * lot_d + gap * 0.5,
					lot_w - gap, lot_d - gap)
			var floors := _rng.randi_range(3, 8) + int(downtown * _rng.randf_range(6.0, 34.0))
			_add_building(lot, floors * FLOOR_HEIGHT)


func _add_building(lot: Rect2, height: float) -> void:
	var wall := "wall_%d" % _rng.randi_range(0, WALL_COLORS.size() - 1)
	var c := lot.get_center()
	var base := CURB
	if height > 60.0 and _rng.randf() < 0.65:
		# Setback tower: wide base, narrower top.
		var lower := snappedf(height * _rng.randf_range(0.35, 0.6), FLOOR_HEIGHT)
		_add_box(wall, "roof", Vector3(c.x, base + lower * 0.5, c.y), Vector3(lot.size.x, lower, lot.size.y), true)
		var shrink := _rng.randf_range(0.55, 0.8)
		var upper := height - lower
		_add_box(wall, "roof", Vector3(c.x, base + lower + upper * 0.5, c.y),
				Vector3(lot.size.x * shrink, upper, lot.size.y * shrink), false)
		if _rng.randf() < 0.4:
			# Antenna on the tallest ones.
			_add_box("trim", "trim", Vector3(c.x, base + height + 8.0, c.y), Vector3(0.6, 16.0, 0.6), false)
	else:
		_add_box(wall, "roof", Vector3(c.x, base + height * 0.5, c.y), Vector3(lot.size.x, height, lot.size.y), true)


func _build_park(rect: Rect2) -> void:
	var c := rect.get_center()
	_add_box("grass", "grass", Vector3(c.x, CURB * 0.5, c.y), Vector3(rect.size.x, CURB, rect.size.y), true)
	# Two jump ramps facing north and south across the park.
	_add_ramp(Vector3(c.x - 12.0, CURB, c.y + 6.0), 7.0, 14.0, 2.6, -1.0)
	_add_ramp(Vector3(c.x + 12.0, CURB, c.y - 6.0), 7.0, 14.0, 2.6, 1.0)
	# Trees around the edge.
	var inner := rect.grow(-6.0)
	for k in 14:
		var p := Vector3(_rng.randf_range(inner.position.x, inner.end.x), CURB,
				_rng.randf_range(inner.position.y, inner.end.y))
		if absf(p.x - c.x) < 20.0 and absf(p.z - c.y) < 14.0:
			continue  # keep the ramp area clear
		_trees.append(p)


## A wedge ramp. `dir` -1 rises toward the north (-Z), +1 toward the south.
func _add_ramp(base_center: Vector3, width: float, length: float, height: float, dir: float) -> void:
	var hw := width * 0.5
	var hl := length * 0.5
	var y := base_center.y
	var low_z := base_center.z - dir * hl
	var high_z := base_center.z + dir * hl
	var x0 := base_center.x - hw
	var x1 := base_center.x + hw
	var a := Vector3(x0, y, low_z)
	var b := Vector3(x1, y, low_z)
	var c := Vector3(x1, y, high_z)
	var d := Vector3(x0, y, high_z)
	var e := Vector3(x1, y + height, high_z)
	var f := Vector3(x0, y + height, high_z)
	var st := _st("ramp")
	if dir > 0.0:
		_quad(st, a, f, e, b)  # slope
		_quad(st, d, c, e, f)  # back wall
		_tri(st, a, d, f)      # west side
		_tri(st, b, e, c)      # east side
	else:
		_quad(st, a, b, e, f)
		_quad(st, d, f, e, c)
		_tri(st, a, f, d)
		_tri(st, b, c, e)
	var shape := ConvexPolygonShape3D.new()
	shape.points = PackedVector3Array([a, b, c, d, e, f])
	var cs := CollisionShape3D.new()
	cs.shape = shape
	_body.add_child(cs)


func _build_markings() -> void:
	var dash := 3.0
	var gap := 6.0
	var lane := road_width * 0.25
	# North-south roads (vary x), drawn between intersections.
	for k in blocks_x + 1:
		var x := road_center(k, true)
		for j in blocks_z:
			var r := block_rect(0, j)
			_center_lines(Vector3(x, 0, r.get_center().y), r.size.y, true)
			_dashes(x - lane, r.position.y, r.end.y, dash, gap, true)
			_dashes(x + lane, r.position.y, r.end.y, dash, gap, true)
	# East-west roads (vary z).
	for k in blocks_z + 1:
		var z := road_center(k, false)
		for i in blocks_x:
			var r := block_rect(i, 0)
			_center_lines(Vector3(r.get_center().x, 0, z), r.size.x, false)
			_dashes(z - lane, r.position.x, r.end.x, dash, gap, false)
			_dashes(z + lane, r.position.x, r.end.x, dash, gap, false)


func _center_lines(center: Vector3, length: float, north_south: bool) -> void:
	for off in [-0.22, 0.22]:
		var size := Vector3(0.14, 0.02, length) if north_south else Vector3(length, 0.02, 0.14)
		var p := center + (Vector3(off, 0.01, 0) if north_south else Vector3(0, 0.01, off))
		_add_box("yellow", "yellow", p, size, false)


func _dashes(line: float, from: float, to: float, dash: float, gap: float, north_south: bool) -> void:
	var t := from + gap * 0.5
	while t + dash < to:
		var mid := t + dash * 0.5
		if north_south:
			_add_box("white", "white", Vector3(line, 0.01, mid), Vector3(0.14, 0.02, dash), false)
		else:
			_add_box("white", "white", Vector3(mid, 0.01, line), Vector3(dash, 0.02, 0.14), false)
		t += dash + gap


func _build_lake_and_bounds() -> void:
	var east := -origin.x
	# Lake: lower than the street, so driving off the lakefront drops you in.
	var lake := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1200.0, extent.y + 400.0)
	lake.mesh = plane
	lake.material_override = _materials["water"]
	lake.position = Vector3(east + 600.0, -2.0, 0.0)
	lake.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lake)
	# Seawall face so the edge of the road isn't paper-thin.
	_add_box("sidewalk", "sidewalk", Vector3(east + 0.5, -1.0, 0.0), Vector3(1.0, 2.0, extent.y + 240.0), false)

	# Concrete barriers on the other three sides, with tall invisible walls above.
	var west := origin.x - 2.0
	var north := origin.y - 2.0
	var south := -origin.y + 2.0
	var long_x := extent.x + 4.0
	var long_z := extent.y + 4.0
	for w in [
		[Vector3(west, 0, 0), Vector3(1.0, 1.0, long_z)],
		[Vector3((west + east) * 0.5, 0, north), Vector3(long_x, 1.0, 1.0)],
		[Vector3((west + east) * 0.5, 0, south), Vector3(long_x, 1.0, 1.0)],
	]:
		var p: Vector3 = w[0]
		var s: Vector3 = w[1]
		_add_box("barrier", "barrier", p + Vector3(0, 0.5, 0), s, false)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(s.x, 40.0, s.z)
		cs.shape = box
		cs.position = p + Vector3(0, 20.0, 0)
		_body.add_child(cs)


func _build_trees() -> void:
	if _trees.is_empty():
		return
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.3
	trunk_mesh.height = 2.6
	trunk_mesh.radial_segments = 6
	trunk_mesh.material = _materials["trunk"]
	var leaf_mesh := SphereMesh.new()
	leaf_mesh.radius = 2.2
	leaf_mesh.height = 4.0
	leaf_mesh.radial_segments = 8
	leaf_mesh.rings = 4
	leaf_mesh.material = _materials["leaves"]
	var trunks := _multimesh(trunk_mesh)
	var leaves := _multimesh(leaf_mesh)
	trunks.multimesh.instance_count = _trees.size()
	leaves.multimesh.instance_count = _trees.size()
	for i in _trees.size():
		var p := _trees[i]
		var sc := _rng.randf_range(0.8, 1.3)
		trunks.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * sc), p + Vector3(0, 1.3 * sc, 0)))
		leaves.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * sc), p + Vector3(0, 4.2 * sc, 0)))
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.3 * sc
		cyl.height = 3.0 * sc
		cs.shape = cyl
		cs.position = p + Vector3(0, 1.5 * sc, 0)
		_body.add_child(cs)


func _multimesh(mesh: Mesh) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


# --- Mesh building helpers ---------------------------------------------------

func _st(key: String) -> SurfaceTool:
	if not _surfaces.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_surfaces[key] = st
	return _surfaces[key]


## Axis-aligned box. Side faces use `side_key`'s material, the top `top_key`'s.
## UVs are in world metres so textures line up across buildings.
func _add_box(side_key: String, top_key: String, center: Vector3, size: Vector3, collide: bool) -> void:
	var h := size * 0.5
	var sides := _st(side_key)
	var top := _st(top_key)
	_face(top, center + Vector3(0, h.y, 0), Vector3(h.x, 0, 0), Vector3(0, 0, -h.z))
	# The bottom face is never visible from the street, so it's skipped.
	_face(sides, center + Vector3(h.x, 0, 0), Vector3(0, 0, -h.z), Vector3(0, h.y, 0))
	_face(sides, center - Vector3(h.x, 0, 0), Vector3(0, 0, h.z), Vector3(0, h.y, 0))
	_face(sides, center + Vector3(0, 0, h.z), Vector3(h.x, 0, 0), Vector3(0, h.y, 0))
	_face(sides, center - Vector3(0, 0, h.z), Vector3(-h.x, 0, 0), Vector3(0, h.y, 0))
	if collide:
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		cs.shape = box
		cs.position = center
		_body.add_child(cs)


## One rectangle centred at `c`, spanning ±u and ±v. u x v points outward.
func _face(st: SurfaceTool, c: Vector3, u: Vector3, v: Vector3) -> void:
	_quad(st, c - u - v, c + u - v, c + u + v, c - u + v)


## Quad with corners counter-clockwise when seen from the front.
func _quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3) -> void:
	_tri(st, p0, p1, p2)
	_tri(st, p0, p2, p3)


## Triangle with corners counter-clockwise when seen from the front.
## Godot treats clockwise as front-facing, so the order is flipped on output.
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n := (b - a).cross(c - a).normalized()
	for p in [a, c, b]:
		st.set_normal(n)
		st.set_uv(_uv(p, n))
		st.add_vertex(p)


func _uv(p: Vector3, n: Vector3) -> Vector2:
	if absf(n.y) > 0.7:
		return Vector2(p.x, p.z)
	if absf(n.x) > absf(n.z):
		return Vector2(p.z * -signf(n.x), -p.y)
	return Vector2(p.x * signf(n.z), -p.y)


func _commit_meshes() -> void:
	for key in _surfaces:
		var st: SurfaceTool = _surfaces[key]
		var mesh := st.commit()
		var mi := MeshInstance3D.new()
		mi.name = "Mesh_" + key
		mi.mesh = mesh
		mi.material_override = _materials[key]
		if key in ["yellow", "white", "asphalt", "sidewalk", "grass"]:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	_surfaces.clear()


# --- Materials ---------------------------------------------------------------

func _make_materials() -> void:
	var windows := _window_texture()
	for i in WALL_COLORS.size():
		var m := StandardMaterial3D.new()
		m.albedo_texture = windows
		m.albedo_color = WALL_COLORS[i]
		m.roughness = 0.85
		m.uv1_scale = Vector3(1.0 / BAY_WIDTH, 1.0 / FLOOR_HEIGHT, 1.0)
		_materials["wall_%d" % i] = m
	var asphalt := _plain(Color(0.2, 0.2, 0.21), 0.95)
	asphalt.albedo_texture = _noise_texture()
	asphalt.uv1_scale = Vector3(0.05, 0.05, 1.0)
	_materials["asphalt"] = asphalt
	_materials["sidewalk"] = _plain(Color(0.4, 0.39, 0.37), 0.9)
	_materials["roof"] = _plain(Color(0.3, 0.3, 0.32), 0.9)
	_materials["trim"] = _plain(Color(0.25, 0.25, 0.27), 0.5)
	_materials["grass"] = _plain(Color(0.28, 0.48, 0.2), 1.0)
	_materials["ramp"] = _plain(Color(0.85, 0.55, 0.15), 0.7)
	_materials["yellow"] = _plain(Color(0.95, 0.75, 0.1), 0.6)
	_materials["white"] = _plain(Color(0.8, 0.8, 0.78), 0.6)
	_materials["barrier"] = _plain(Color(0.55, 0.54, 0.5), 0.8)
	_materials["trunk"] = _plain(Color(0.35, 0.24, 0.15), 1.0)
	_materials["leaves"] = _plain(Color(0.2, 0.42, 0.16), 1.0)
	var water := _plain(Color(0.12, 0.3, 0.42), 0.08)
	water.metallic = 0.4
	_materials["water"] = water


func _plain(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


## One window bay (BAY_WIDTH x FLOOR_HEIGHT): wall with a dark window.
func _window_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1))
	# Window glass, with a lighter frame line around it.
	img.fill_rect(Rect2i(8, 14, 48, 38), Color(0.78, 0.78, 0.78))
	img.fill_rect(Rect2i(10, 16, 44, 34), Color(0.16, 0.2, 0.26))
	img.fill_rect(Rect2i(31, 16, 2, 34), Color(0.5, 0.5, 0.5))
	# Slight reflection near the top of the glass.
	img.fill_rect(Rect2i(10, 16, 44, 6), Color(0.3, 0.36, 0.44))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _noise_texture() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.frequency = 0.05
	var tex := NoiseTexture2D.new()
	tex.noise = noise
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.82, 0.82, 0.82))
	ramp.set_color(1, Color(1.0, 1.0, 1.0))
	tex.color_ramp = ramp
	return tex
