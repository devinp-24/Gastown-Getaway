extends Node3D
## Downtown Vancouver, built from OpenStreetMap data by tools/build_city.py.
##
## Loads map/vancouver.glb (streets, buildings, bridges, with collision baked in
## by Godot's importer) and map/vancouver.json (trees, landmarks, street and
## neighbourhood names, spawn point). Skins the city with procedural materials,
## adds the water, the North Shore mountains, trees and landmarks, and answers
## "which street / neighbourhood is this?" for the HUD.

const CITY_SCENE := "res://map/vancouver.glb"
const CITY_DATA := "res://map/vancouver.json"
const FLOOR := 3.2
const BAY := 3.6
const WATER_LEVEL := -1.4
const STOREFRONT_HEIGHT := 4.5
## Facade tints, by the last word of a material name like "condo_teal".
const TINTS := {
	"teal": Color(0.62, 0.88, 0.88), "blue": Color(0.66, 0.76, 0.98), "white": Color(1, 1, 1),
	"green": Color(0.66, 0.92, 0.76), "sand": Color(0.86, 0.76, 0.62), "grey": Color(0.78, 0.78, 0.78),
	"concrete": Color(0.8, 0.79, 0.76), "cream": Color(0.96, 0.9, 0.78), "pink": Color(0.96, 0.8, 0.8),
	"mint": Color(0.78, 0.93, 0.84), "red": Color(1, 1, 1), "heritage": Color(0.86, 0.72, 0.62),
	"dark": Color(0.72, 0.64, 0.62), "yellow": Color(1.0, 0.9, 0.62), "deco": Color(0.84, 0.76, 0.64),
	"senakw": Color(0.97, 0.97, 1.0),
}
const STREET_CELL := 40.0
const TREE_CHUNK := 400.0
## Collision layer for trees: the car hits them, the camera ignores them.
const TREE_LAYER := 4

## Where the player starts: Water Street in Gastown, facing the Steam Clock.
var spawn_point := Transform3D.IDENTITY
## Map limits in game coordinates: x0, z0, x1, z1.
var bounds := Rect2()

var _materials := {}
## Materials whose windows light up at night.
var _night_materials: Array[StandardMaterial3D] = []
var _lamp_heads: StandardMaterial3D
var _night := 0.0
var _street_names: PackedStringArray = []
var _segments: Array = []        # [Vector2 a, Vector2 b, name index]
var _street_grid := {}           # Vector2i -> Array[int] of segment indices
var _places: Array = []          # {name, pos: Vector2, radius}
var _data := {}


func _ready() -> void:
	_data = JSON.parse_string(FileAccess.get_file_as_string(CITY_DATA))
	var b: Array = _data["bounds"]
	bounds = Rect2(b[0], b[1], b[2] - b[0], b[3] - b[1])
	var sp: Array = _data["spawn"]["pos"]
	var sd: Array = _data["spawn"]["dir"]
	var fwd := Vector3(sd[0], 0.0, sd[1]).normalized()
	spawn_point = Transform3D(Basis.looking_at(fwd, Vector3.UP), Vector3(sp[0], 0.0, sp[1]))

	_make_materials()
	_load_city()
	_build_water_and_edges()
	_build_mountains()
	_build_trees()
	_build_lamps()
	_index_streets()
	_index_places()
	var lm := preload("res://scripts/landmarks.gd").new()
	lm.name = "Landmarks"
	add_child(lm)
	lm.build(_data["landmarks"], _materials)


# --- Lookups for the HUD and car resets -----------------------------------------

## Name of the street at this spot, or "" if not on one.
func street_at(pos: Vector3, max_dist := 14.0) -> String:
	var i := _nearest_segment(Vector2(pos.x, pos.z), max_dist)
	return "" if i < 0 else _street_names[_segments[i][2]]


## Neighbourhood (or park) name for this spot.
func place_at(pos: Vector3) -> String:
	var p := Vector2(pos.x, pos.z)
	var best := ""
	var best_score := INF
	for pl in _places:
		var d: float = p.distance_to(pl["pos"])
		if d > pl["radius"]:
			continue
		var score: float = d / pl["radius"]
		if score < best_score:
			best_score = score
			best = pl["name"]
	return best


## Closest point on any street, with the street's direction nearest `heading`.
## Used to put the car back on the road after a crash or a swim.
func road_point_near(pos: Vector3, heading: float) -> Dictionary:
	var p := Vector2(pos.x, pos.z)
	var i := _nearest_segment(p, 400.0)
	if i < 0:
		return {"pos": spawn_point.origin, "heading": atan2(spawn_point.basis.z.x, spawn_point.basis.z.z)}
	var a: Vector2 = _segments[i][0]
	var b: Vector2 = _segments[i][1]
	var q := Geometry2D.get_closest_point_to_segment(p, a, b)
	var d := (b - a).normalized()
	# Game heading 0 faces -Z; forward = (-sin h, -cos h).
	var h1 := atan2(-d.x, -d.y)
	var h2 := atan2(d.x, d.y)
	var h := h1 if absf(angle_difference(h1, heading)) < absf(angle_difference(h2, heading)) else h2
	return {"pos": Vector3(q.x, 0.0, q.y), "heading": h}


func _nearest_segment(p: Vector2, max_dist: float) -> int:
	# Search grid rings outward from the point; stop once no closer segment can exist.
	var best := -1
	var best_d := max_dist
	var c := Vector2i(floori(p.x / STREET_CELL), floori(p.y / STREET_CELL))
	var max_r := int(ceil(max_dist / STREET_CELL))
	for r in range(0, max_r + 1):
		if best >= 0 and best_d < (r - 1) * STREET_CELL:
			break
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue  # only the ring at distance r
				for i in _street_grid.get(c + Vector2i(dx, dy), []):
					var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, _segments[i][0], _segments[i][1]))
					if d < best_d:
						best_d = d
						best = i
	return best


func _index_streets() -> void:
	var name_ids := {}
	for s in _data["streets"]:
		var nm: String = s["name"]
		if not name_ids.has(nm):
			name_ids[nm] = _street_names.size()
			_street_names.append(nm)
		var pts: Array = s["pts"]
		for k in pts.size() - 1:
			var a := Vector2(pts[k][0], pts[k][1])
			var b := Vector2(pts[k + 1][0], pts[k + 1][1])
			var idx := _segments.size()
			_segments.append([a, b, name_ids[nm]])
			# Register the segment in every grid cell its bounding box touches.
			var lo := Vector2i(floori(minf(a.x, b.x) / STREET_CELL), floori(minf(a.y, b.y) / STREET_CELL))
			var hi := Vector2i(floori(maxf(a.x, b.x) / STREET_CELL), floori(maxf(a.y, b.y) / STREET_CELL))
			for gx in range(lo.x, hi.x + 1):
				for gy in range(lo.y, hi.y + 1):
					var key := Vector2i(gx, gy)
					if not _street_grid.has(key):
						_street_grid[key] = []
					_street_grid[key].append(idx)


func _index_places() -> void:
	for p in _data["places"]:
		var kind: String = p["kind"]
		var radius: float = p.get("radius", 650.0 if kind == "neighbourhood" else 1600.0)
		if kind == "park":
			radius *= 1.1
		_places.append({"name": p["name"], "pos": Vector2(p["pos"][0], p["pos"][1]), "radius": radius})


# --- City mesh --------------------------------------------------------------------

func _load_city() -> void:
	var scene: PackedScene = load(CITY_SCENE)
	var city := scene.instantiate()
	city.name = "Streets"
	add_child(city)
	for node in city.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var layer := String(mi.name).get_slice("_", 0)
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			var key := m.resource_name if m else ""
			if not _materials.has(key):
				_facade(key)
			if _materials.has(key):
				mi.set_surface_override_material(s, _materials[key])
		match layer:
			"ground":
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			"marks":
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.visibility_range_end = 240.0
				mi.visibility_range_end_margin = 30.0
			"bld":
				mi.visibility_range_end = 3200.0
				mi.visibility_range_end_margin = 300.0
			"bridge":
				pass


func _build_water_and_edges() -> void:
	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(30000, 30000)
	water.mesh = plane
	water.material_override = _materials["water"]
	water.position = Vector3(bounds.get_center().x, WATER_LEVEL, bounds.get_center().y)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.name = "Water"
	add_child(water)

	# Invisible walls at the edge of the map.
	var body := StaticBody3D.new()
	body.name = "MapEdge"
	add_child(body)
	var b := bounds
	var t := 4.0
	for w in [
		[Vector3(b.position.x - t, 0, b.get_center().y), Vector3(t * 2, 200, b.size.y + 40)],
		[Vector3(b.end.x + t, 0, b.get_center().y), Vector3(t * 2, 200, b.size.y + 40)],
		[Vector3(b.get_center().x, 0, b.position.y - t), Vector3(b.size.x + 40, 200, t * 2)],
		[Vector3(b.get_center().x, 0, b.end.y + t), Vector3(b.size.x + 40, 200, t * 2)],
	]:
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = w[1]
		cs.shape = shape
		cs.position = w[0]
		body.add_child(cs)


## The North Shore mountains across Burrard Inlet. Far away, low-poly, hazy.
## Tints the far mountains and the water for the time of day.
func set_scenery_colours(rock: Color, snow: Color, water: Color) -> void:
	_materials["mountain_rock"].albedo_color = rock
	_materials["mountain_snow"].albedo_color = snow
	_materials["water"].albedo_color = water


## Landmarks the city map should label: [display name, position].
func map_points() -> Array:
	var names := {
		"steam_clock": "Steam Clock", "gassy_jack": "Gassy Jack", "canada_place": "Canada Place",
		"harbour_centre": "Harbour Centre", "waterfront_station": "Waterfront Station",
		"digital_orca": "Digital Orca", "olympic_cauldron": "Olympic Cauldron",
		"science_world": "Science World", "bc_place": "BC Place", "arena": "Hockey Arena",
		"library": "Central Library", "vancouver_house": "Vancouver House",
		"hotel_vancouver": "Hotel Vancouver", "marine_building": "Marine Building",
		"art_gallery": "Art Gallery", "millennium_gate": "Chinatown Gate", "totems": "Totem Poles",
		"lighthouse": "Brockton Lighthouse", "nine_oclock_gun": "Nine O'Clock Gun",
		"inukshuk": "Inukshuk", "rainbow_crosswalk": "Davie Village", "strip_banner": "Granville Strip",
		"senakw_tower": "Senakw", "burrard_tower": "Burrard Bridge",
	}
	var out: Array = []
	var seen := {}
	for lm in _data["landmarks"]:
		var k: String = lm["key"]
		if names.has(k) and not seen.has(k):
			seen[k] = true
			# [name, position, viewpoint for map travel (from tools/build_city.py)]
			out.append([names[k], Vector3(lm["pos"][0], 0, lm["pos"][1]), lm.get("view", {})])
	return out


func _build_mountains() -> void:
	var root := Node3D.new()
	root.name = "NorthShoreMountains"
	add_child(root)
	var rock := StandardMaterial3D.new()
	_materials["mountain_rock"] = rock
	rock.albedo_color = Color(0.24, 0.32, 0.36)
	rock.roughness = 1.0
	rock.disable_fog = true
	var snow := StandardMaterial3D.new()
	_materials["mountain_snow"] = snow
	snow.albedo_color = Color(0.82, 0.86, 0.9)
	snow.roughness = 1.0
	snow.disable_fog = true
	var north := bounds.position.y
	# x offset from map centre, distance north of the map edge, height, base radius.
	var peaks := [
		[-9500.0, 7000.0, 1100.0, 3200.0], [-6000.0, 6000.0, 1350.0, 3000.0],
		[-3000.0, 6500.0, 1250.0, 2800.0], [-700.0, 7600.0, 1650.0, 3200.0],
		[600.0, 6800.0, 1200.0, 2600.0], [2600.0, 6200.0, 1450.0, 3000.0],
		[5200.0, 6800.0, 1500.0, 3300.0], [8200.0, 6400.0, 1250.0, 3000.0],
		[11000.0, 7200.0, 1400.0, 3400.0], [-1800.0, 9800.0, 1900.0, 2600.0],
	]
	var cx := bounds.get_center().x
	for p in peaks:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = p[3]
		cone.height = p[2]
		cone.radial_segments = 9
		cone.rings = 1
		var mi := MeshInstance3D.new()
		mi.mesh = cone
		mi.material_override = rock
		mi.position = Vector3(cx + p[0], p[2] * 0.5 - 40.0, north - p[1])
		mi.rotation.y = p[0] * 0.001
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		var cap := CylinderMesh.new()
		cap.top_radius = 0.0
		cap.bottom_radius = p[3] * 0.26
		cap.height = p[2] * 0.26
		cap.radial_segments = 9
		cap.rings = 1
		var ci := MeshInstance3D.new()
		ci.mesh = cap
		ci.material_override = snow
		ci.position = mi.position + Vector3(0, p[2] * 0.37 + 2.0, 0)
		ci.rotation.y = mi.rotation.y
		ci.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(ci)


# --- Trees --------------------------------------------------------------------------

func _build_trees() -> void:
	var street_tree := _tree_mesh(false)
	var conifer := _tree_mesh(true)
	var trunk := CylinderShape3D.new()
	trunk.radius = 0.35
	trunk.height = 4.0
	var buckets := {}
	for t in _data["trees"]:
		var key := Vector3i(floori(t[0] / TREE_CHUNK), floori(t[1] / TREE_CHUNK), int(t[3]))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(t)
	var root := Node3D.new()
	root.name = "Trees"
	add_child(root)
	for key in buckets:
		var list: Array = buckets[key]
		var forest: bool = key.z == 1
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = conifer if forest else street_tree
		mm.instance_count = list.size()
		var body := StaticBody3D.new()
		body.collision_layer = TREE_LAYER
		body.collision_mask = 0
		root.add_child(body)
		for i in list.size():
			var t: Array = list[i]
			var sc: float = t[2]
			var pos := Vector3(t[0], 0.0, t[1])
			var basis := Basis(Vector3.UP, fmod(t[0] * 13.7 + t[1] * 7.1, TAU)).scaled(Vector3.ONE * sc)
			mm.set_instance_transform(i, Transform3D(basis, pos))
			PhysicsServer3D.body_add_shape(body.get_rid(), trunk.get_rid(),
					Transform3D(Basis.IDENTITY, pos + Vector3(0, 2.0, 0)))
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 900.0 if forest else 450.0
		mmi.visibility_range_end_margin = 60.0
		root.add_child(mmi)
	set_meta("trunk_shape", trunk)  # keep the shape alive


func _build_lamps() -> void:
	var lamps: Array = _data.get("lamps", [])
	if lamps.is_empty():
		return
	var pole := _plain("lamp_pole", Color(0.3, 0.32, 0.34), 0.5)
	pole.metallic = 0.6
	_lamp_heads = StandardMaterial3D.new()
	_lamp_heads.albedo_color = Color(1.0, 0.92, 0.75)
	_lamp_heads.emission_enabled = true
	_lamp_heads.emission = Color(1.0, 0.85, 0.6)
	_lamp_heads.emission_energy_multiplier = 0.2
	var mesh := ArrayMesh.new()
	var post := CylinderMesh.new()
	post.top_radius = 0.07
	post.bottom_radius = 0.11
	post.height = 7.0
	post.radial_segments = 6
	post.rings = 1
	_append(mesh, post, Transform3D(Basis.IDENTITY, Vector3(0, 3.5, 0)), pole)
	var arm := BoxMesh.new()
	arm.size = Vector3(0.08, 0.08, 1.8)
	_append(mesh, arm, Transform3D(Basis.IDENTITY, Vector3(0, 6.95, -0.85)), pole)
	var head := BoxMesh.new()
	head.size = Vector3(0.35, 0.14, 0.7)
	_append(mesh, head, Transform3D(Basis.IDENTITY, Vector3(0, 6.85, -1.6)), _lamp_heads)
	var buckets := {}
	for l in lamps:
		var key := Vector2i(floori(l[0] / TREE_CHUNK), floori(l[1] / TREE_CHUNK))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(l)
	var root := Node3D.new()
	root.name = "StreetLamps"
	add_child(root)
	for key in buckets:
		var list: Array = buckets[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = list.size()
		for i in list.size():
			var l: Array = list[i]
			mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, l[2]), Vector3(l[0], 0, l[1])))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 700.0
		mmi.visibility_range_end_margin = 60.0
		root.add_child(mmi)


func _tree_mesh(conifer: bool) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.16
	trunk.bottom_radius = 0.24
	trunk.height = 3.2 if not conifer else 3.0
	trunk.radial_segments = 5
	trunk.rings = 1
	_append(mesh, trunk, Transform3D(Basis.IDENTITY, Vector3(0, trunk.height * 0.5, 0)), _materials["trunk"])
	if conifer:
		for k in 3:
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 2.6 - k * 0.6
			cone.height = 5.0 - k * 0.8
			cone.radial_segments = 7
			cone.rings = 1
			_append(mesh, cone, Transform3D(Basis.IDENTITY, Vector3(0, 4.5 + k * 2.6, 0)), _materials["conifer"])
	else:
		var crown := SphereMesh.new()
		crown.radius = 2.4
		crown.height = 4.2
		crown.radial_segments = 7
		crown.rings = 4
		_append(mesh, crown, Transform3D(Basis.IDENTITY, Vector3(0, 4.6, 0)), _materials["leaves"])
	return mesh


func _append(mesh: ArrayMesh, prim: PrimitiveMesh, xf: Transform3D, mat: Material) -> void:
	var arrays := prim.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] = xf * verts[i]
	arrays[Mesh.ARRAY_VERTEX] = verts
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


# --- Materials ------------------------------------------------------------------------

func _make_materials() -> void:
	# Building facades are created from textures/ as the map asks for them (_facade).
	# A few plain ones are shared with the landmark models.
	_plain("white", Color(0.95, 0.95, 0.93), 0.6)
	_plain("concrete", Color(0.72, 0.71, 0.68), 0.9)
	_facade("curtain_teal")
	_materials["glass_teal"] = _materials["curtain_teal"]
	var metal := _plain("metal", Color(0.55, 0.57, 0.58), 0.6)
	metal.metallic = 0.4
	_plain("roof", Color(0.34, 0.34, 0.36), 0.95)
	_plain("roof_box", Color(0.6, 0.6, 0.6), 0.9)
	_plain("copper", Color(0.36, 0.62, 0.52), 0.6)
	_plain("bridge_concrete", Color(0.62, 0.62, 0.6), 0.9)
	_plain("railing", Color(0.42, 0.45, 0.47), 0.5)
	_plain("seawall", Color(0.5, 0.49, 0.46), 1.0)
	_plain("line_yellow", Color(0.92, 0.72, 0.1), 0.6)
	_plain("line_white", Color(0.82, 0.82, 0.8), 0.6)
	_ground("asphalt", Color(0.22, 0.22, 0.23), 0.05)
	_ground("pavement", Color(0.29, 0.29, 0.28), 0.25, _slab_texture())
	_ground("cobble", Color(1.0, 1.0, 1.0), 0.5, _cobble_texture())
	_ground("path", Color(0.55, 0.53, 0.48), 0.1)
	_ground("grass", Color(0.32, 0.5, 0.22), 0.05)
	_ground("forest", Color(0.2, 0.28, 0.14), 0.05)
	_ground("sand", Color(0.86, 0.78, 0.6), 0.08)
	_plain("trunk", Color(0.32, 0.23, 0.15), 1.0)
	_plain("leaves", Color(0.24, 0.42, 0.18), 1.0)
	_plain("conifer", Color(0.12, 0.27, 0.16), 1.0)
	var water := _plain("water", Color(0.07, 0.2, 0.27), 0.18)
	water.metallic = 0.15
	water.metallic_specular = 0.6


## Builds a facade material from a name like "condo_teal" or "curtain_dark".
func _facade(key: String) -> void:
	var tex_name := key
	var tint := Color(1, 1, 1)
	if not ResourceLoader.exists("res://textures/%s.png" % key):
		var cut := key.rfind("_")
		if cut < 0:
			return
		tex_name = key.substr(0, cut)
		tint = TINTS.get(key.substr(cut + 1), Color(1, 1, 1))
	if not ResourceLoader.exists("res://textures/%s.png" % tex_name):
		return
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://textures/%s.png" % tex_name)
	m.albedo_color = tint
	m.roughness = 0.85
	if tex_name.begins_with("curtain") or tex_name.begins_with("condo"):
		m.metallic = 0.3
		m.roughness = 0.3
	var tall := STOREFRONT_HEIGHT if tex_name == "storefront" else FLOOR * 8.0
	m.uv1_scale = Vector3(1.0 / (BAY * 8.0), 1.0 / tall, 1.0)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.emission_enabled = true
	m.emission = Color(1, 1, 1)
	# Multiply, not add: only the lit windows in the night map should glow.
	m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	m.emission_texture = load("res://textures/%s_night.png" % tex_name)
	m.emission_energy_multiplier = 0.0
	_materials[key] = m
	_night_materials.append(m)


## 0 = daytime, 1 = full night: windows, shops and street lamps light up.
func set_night(amount: float) -> void:
	_night = amount
	for m in _night_materials:
		m.emission_energy_multiplier = amount * 1.1
	if _lamp_heads:
		_lamp_heads.emission_energy_multiplier = 0.2 + amount * 3.0
	var lm := get_node_or_null("Landmarks")
	if lm:
		lm.set_night(amount)


func _plain(key: String, c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	_materials[key] = m
	return m


func _ground(key: String, c: Color, uv_scale: float, tex: Texture2D = null) -> StandardMaterial3D:
	var m := _plain(key, c, 0.95)
	m.albedo_texture = tex if tex else _noise_texture()
	m.uv1_scale = Vector3(uv_scale, uv_scale, 1.0)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _slab_texture() -> ImageTexture:
	# Sidewalk slabs, 64 px = 4 m at the pavement's UV scale.
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for y in 64:
		for x in 64:
			var joint := x % 32 == 0 or y % 32 == 0
			var v := rng.randf_range(0.94, 1.0)
			img.set_pixel(x, y, Color(0.78, 0.78, 0.78) if joint else Color(v, v, v))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _cobble_texture() -> ImageTexture:
	# Red-brown paving bricks in a running bond, 64 px = 2 m.
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for y in 64:
		for x in 64:
			var row := y / 8
			var joint := y % 8 == 0 or (x + (row % 2) * 8) % 16 == 0
			var v := rng.randf_range(0.85, 1.05)
			img.set_pixel(x, y, Color(0.3, 0.28, 0.26) if joint else Color(0.48 * v, 0.3 * v, 0.24 * v))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _noise_texture() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.frequency = 0.06
	var tex := NoiseTexture2D.new()
	tex.noise = noise
	tex.width = 128
	tex.height = 128
	tex.seamless = true
	tex.generate_mipmaps = true
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.84, 0.84, 0.84))
	ramp.set_color(1, Color(1.0, 1.0, 1.0))
	tex.color_ramp = ramp
	return tex
