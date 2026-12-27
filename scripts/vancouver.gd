class_name Vancouver
extends Node3D
## Vancouver, built from OpenStreetMap data by tools/build_city.py.
##
## Loads map/vancouver.glb (streets, buildings, bridges, with collision baked in
## by Godot's importer) and map/vancouver.json (trees, landmarks, street and
## neighbourhood names, spawn point). Skins the city with procedural materials,
## adds the water, the North Shore mountains, trees and landmarks, and answers
## "which street / neighbourhood is this?" for the HUD.

const CITY_SCENE := "res://map/vancouver.glb"
const CITY_DATA := "res://map/vancouver.json"
## The second piece of the map: UBC and the roads out to it (tools/build_west.py). It joins
## on along the city's western edge.
const WEST_SCENE := "res://map/west.glb"
const WEST_DATA := "res://map/west.json"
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
## For meshes gathered round the camera wherever it is: never culled.
const EVERYWHERE := AABB(Vector3(-16000, -100, -16000), Vector3(32000, 400, 32000))

## Where the player starts: Water Street in Gastown, facing the Steam Clock.
var spawn_point := Transform3D.IDENTITY
## Map limits in game coordinates (x, z): the city, the west side, and a box round both.
var core := Rect2()
var west := Rect2()
var bounds := Rect2()

var _materials := {}
## Materials whose windows light up at night.
var _night_materials: Array[StandardMaterial3D] = []
var _lamp_heads: StandardMaterial3D
var _night := 0.0
var _street_names: PackedStringArray = []
var _segments: Array = []        # [Vector2 a, Vector2 b, name index]
var _street_grid := {}           # Vector2i -> Array[int] of segment indices
var _ranged: Array = []          # [node, how far away it's drawn]
var _places: Array = []          # {name, pos: Vector2, radius}
var _data := {}


func _ready() -> void:
	_data = JSON.parse_string(FileAccess.get_file_as_string(CITY_DATA))
	var b: Array = _data["bounds"]
	core = Rect2(b[0], b[1], b[2] - b[0], b[3] - b[1])
	var more: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WEST_DATA))
	b = more["bounds"]
	west = Rect2(b[0], b[1], b[2] - b[0], b[3] - b[1])
	bounds = core.merge(west)
	for k in ["landmarks", "streets", "places", "trees", "lamps"]:
		(_data[k] as Array).append_array(more[k])
	(_data["landmarks"] as Array).append_array(Alberni.places())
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
	var lm_merger := SurfaceMerger.new(512)
	lm_merger.lit_materials = _night_materials + lm._window_mats
	_mergers.append(lm_merger)
	for part in lm.get_children():
		if part is Node3D:
			_merge_parts(part, lm_merger)
	lm_merger.finish(_night * 1.1)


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
	var pieces: Array[Node] = []
	for path in [CITY_SCENE, WEST_SCENE]:
		var piece := (load(path) as PackedScene).instantiate()
		piece.name = "Streets" if path == CITY_SCENE else "StreetsWest"
		add_child(piece)
		pieces.append_array(piece.find_children("*", "MeshInstance3D", true, false))
	var bld_merger := SurfaceMerger.new(512)
	bld_merger.lit_materials = _night_materials
	var ground_merger := SurfaceMerger.new(128)
	_mergers.append_array([bld_merger, ground_merger])
	for node in pieces:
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
				_see_to(mi, 5000.0, 300.0)
				ground_merger.merge(mi)
			"marks":
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.visibility_range_end = 240.0
				mi.visibility_range_end_margin = 30.0
			"bld":
				# The campus is flat and open: without a nearer limit you'd draw all of it.
				var out_west := mi.get_aabb().get_center().x < core.position.x
				_see_to(mi, 1500.0 if out_west else 3200.0, 150.0 if out_west else 300.0)
				bld_merger.merge(mi)
			"bridge":
				pass
	bld_merger.finish(_night * 1.1)
	ground_merger.finish(0.0)


## How far away a piece of the city is drawn.
func _see_to(mi: GeometryInstance3D, far: float, margin: float) -> void:
	mi.visibility_range_end = far
	mi.visibility_range_end_margin = margin
	_ranged.append([mi, far])


## Everything at any distance, for the picture on the city map; false puts the limits back.
func show_all(on: bool) -> void:
	for r in _ranged:
		(r[0] as GeometryInstance3D).visibility_range_end = 0.0 if on else r[1]


# --- Fewer draw calls: merged surfaces --------------------------------------------------

## Many materials drawn as one: a merged surface carries, per vertex (in UV2.x), which
## material it had, and this shader looks up that material's colour, texture (from a
## texture array), UV scale, roughness, metallic and night windows. It looks the same as
## the separate materials but is one draw call per mesh instead of one per material, and
## shadow passes draw everything that casts shadows again.
const MERGED_SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2DArray albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray night_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint[MAXM] : source_color;
uniform vec4 look[MAXM];  // texture layer (-1 = plain colour), uv scale x, uv scale y, lit windows
uniform vec3 pbr[MAXM];   // roughness, metallic, how much snow settles on it
uniform float night = 0.0;
uniform sampler2D patches : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
uniform float snow = 0.0;
varying flat int m;
varying vec3 at;
varying float up;
void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
	m = int(UV2.x + 0.5);
	UV = UV * look[m].yz;
}
void fragment() {
	vec4 l = look[m];
	vec3 c = tint[m].rgb;
	if (l.x >= 0.0) {
		vec3 uvw = vec3(UV, l.x);
		c *= texture(albedo_tex, uvw).rgb;
		if (l.w > 0.0) {
			EMISSION = texture(night_tex, uvw).rgb * night * l.w;
		}
	}
	float rough = pbr[m].x;
	if (wet + snow > 0.0 && up > 0.3) {
		// Uneven patches across the city: where puddles lie and snow drifts. -1 to 1.
		float lie = texture(patches, at.xz * 0.013).r * 2.0 - 1.0;
		float fine = texture(patches, at.zx * 0.071).r * 2.0 - 1.0;
		float flat_up = smoothstep(0.5, 0.95, up);
		c *= 1.0 - 0.42 * wet * flat_up;
		float puddle = smoothstep(0.12, 0.3, lie + fine * 0.35);
		float shine = wet * flat_up * step(0.6, pbr[m].x);
		rough = mix(rough, mix(0.3, 0.05, puddle), shine);
		SPECULAR = mix(0.5, 0.95, shine);
		float settle = snow * smoothstep(0.35, 0.8, up) * clamp(pbr[m].z + (lie * 0.9 + fine * 0.9) * (1.0 - pbr[m].z), 0.0, 1.0);
		c = mix(c, vec3(0.74, 0.78, 0.84), settle);
		rough = mix(rough, 0.95, settle);
	}
	ALBEDO = c;
	ROUGHNESS = rough;
	METALLIC = pbr[m].y;
}
"""
const MERGED_MATERIALS := 48


class SurfaceMerger:
	var material: ShaderMaterial
	var texture_size := 512
	var _index := {}  # Material -> slot, or -1 if it can't be merged
	var _layers := {}  # Texture2D -> array layer
	var _images: Array[Image] = []
	var _night_images: Array[Image] = []
	var _tint := PackedColorArray()
	var _look: Array[Vector4] = []
	var _pbr: Array[Vector3] = []
	## Materials with night windows whose brightness follows `night` (others that glow
	## are left as they are).
	var lit_materials: Array = []

	func _init(size: int) -> void:
		texture_size = size
		var sh := Shader.new()
		sh.code = MERGED_SHADER.replace("MAXM", str(MERGED_MATERIALS))
		material = ShaderMaterial.new()
		material.shader = sh

	## The material's slot in the shader's tables, or -1 if it has to stay separate
	## (transparency, glowing without a night map, special textures, or the table is full).
	func slot(mat: Material) -> int:
		if mat == null:
			return -1
		if _index.has(mat):
			return _index[mat]
		var sm := mat as StandardMaterial3D
		var result := -1
		if sm and _plain_enough(sm) and _tint.size() < MERGED_MATERIALS:
			var ok := true
			var lit := sm.emission_enabled and sm.emission_texture != null and sm in lit_materials \
					and sm.emission_operator == BaseMaterial3D.EMISSION_OP_MULTIPLY and sm.emission == Color(1, 1, 1)
			if sm.emission_enabled and not lit:
				ok = false
			var layer := -1.0
			if ok and sm.albedo_texture:
				if not _layers.has(sm.albedo_texture):
					_layers[sm.albedo_texture] = _images.size()
					_images.append(_layer_image(sm.albedo_texture))
					_night_images.append(_layer_image(sm.emission_texture if lit else null))
				layer = float(_layers[sm.albedo_texture])
			elif lit:
				ok = false
			if ok:
				result = _tint.size()
				_tint.append(sm.albedo_color)
				_look.append(Vector4(layer, sm.uv1_scale.x, sm.uv1_scale.y, 1.0 if lit else 0.0))
				_pbr.append(Vector3(sm.roughness, sm.metallic, float(sm.get_meta("snow", 0.95))))
		_index[mat] = result
		return result

	## Whether a material uses nothing the merged shader doesn't do.
	static func _plain_enough(sm: StandardMaterial3D) -> bool:
		for f in BaseMaterial3D.FEATURE_MAX:
			if f != BaseMaterial3D.FEATURE_EMISSION and sm.get_feature(f):
				return false
		if sm.albedo_texture and (sm.texture_filter != BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC \
				or not sm.texture_repeat or sm.albedo_texture_msdf):
			return false
		return sm.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
				and sm.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL \
				and sm.diffuse_mode == BaseMaterial3D.DIFFUSE_BURLEY and sm.specular_mode == BaseMaterial3D.SPECULAR_SCHLICK_GGX \
				and sm.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and sm.cull_mode == BaseMaterial3D.CULL_BACK \
				and sm.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY and not sm.no_depth_test \
				and not sm.vertex_color_use_as_albedo and not sm.uv1_triplanar and sm.uv1_offset == Vector3.ZERO \
				and not sm.disable_receive_shadows and not sm.disable_ambient_light and not sm.shadow_to_opacity \
				and sm.billboard_mode == BaseMaterial3D.BILLBOARD_DISABLED and sm.grow == false \
				and not sm.use_point_size and not sm.fixed_size and is_equal_approx(sm.metallic_specular, 0.5) \
				and sm.albedo_color.a >= 1.0 and sm.next_pass == null

	## A texture as an RGB8 image of the array's size, with mipmaps (all layers match).
	func _layer_image(tex: Texture2D) -> Image:
		var img: Image
		if tex == null:
			img = Image.create(texture_size, texture_size, false, Image.FORMAT_RGB8)
		else:
			img = tex.get_image().duplicate() as Image  # an ImageTexture hands out its own image
			if img.is_compressed():
				img.decompress()
			img.clear_mipmaps()
			img.convert(Image.FORMAT_RGB8)
			if img.get_size() != Vector2i(texture_size, texture_size):
				# Smaller pixel patterns are blown up whole; facades are just stretched.
				var whole := texture_size % img.get_width() == 0 and texture_size % img.get_height() == 0
				img.resize(texture_size, texture_size, Image.INTERPOLATE_NEAREST if whole else Image.INTERPOLATE_BILINEAR)
		img.generate_mipmaps()
		return img

	## Replaces the mesh of `mi` with one where every mergeable surface is one surface.
	func merge(mi: MeshInstance3D) -> void:
		var src := mi.mesh as ArrayMesh
		if src == null:
			return
		var keep: Array = []
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var uvs := PackedVector2Array()
		var uv2s := PackedVector2Array()
		var indices := PackedInt32Array()
		var merged_count := 0
		for si in src.get_surface_count():
			var mat := mi.get_active_material(si)
			var arrays := src.surface_get_arrays(si)
			var sl := slot(mat)
			var sv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if sl < 0 or arrays[Mesh.ARRAY_TEX_UV] == null or arrays[Mesh.ARRAY_NORMAL] == null \
					or src.surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
				keep.append([arrays, mat, src.surface_get_primitive_type(si)])
				continue
			merged_count += 1
			var base := verts.size()
			verts.append_array(sv)
			normals.append_array(arrays[Mesh.ARRAY_NORMAL])
			uvs.append_array(arrays[Mesh.ARRAY_TEX_UV])
			var tag := PackedVector2Array()
			tag.resize(sv.size())
			tag.fill(Vector2(sl, 0))
			uv2s.append_array(tag)
			var idx = arrays[Mesh.ARRAY_INDEX]
			if idx == null:
				idx = PackedInt32Array(range(sv.size()))
			var start := indices.size()
			indices.append_array(idx)
			if base > 0:
				for k in range(start, indices.size()):
					indices[k] += base
		if merged_count < 2:
			return  # nothing gained
		var mesh := ArrayMesh.new()
		var merged := []
		merged.resize(Mesh.ARRAY_MAX)
		merged[Mesh.ARRAY_VERTEX] = verts
		merged[Mesh.ARRAY_NORMAL] = normals
		merged[Mesh.ARRAY_TEX_UV] = uvs
		merged[Mesh.ARRAY_TEX_UV2] = uv2s
		merged[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, merged)
		mesh.surface_set_material(0, material)
		for k in keep:
			mesh.add_surface_from_arrays(k[2], k[0])
			mesh.surface_set_material(mesh.get_surface_count() - 1, k[1])
		mi.material_override = null
		mi.mesh = mesh
		for si in mi.get_surface_override_material_count():
			mi.set_surface_override_material(si, null)

	## Uploads the texture arrays and tables once everything is merged.
	func finish(night: float) -> void:
		if not _images.is_empty():
			for i in _images.size():
				if _images[i].get_size() != _images[0].get_size() or _night_images[i].get_size() != _images[0].get_size():
					push_error("merged texture layer %d is %s / %s, expected %s" % [i, _images[i].get_size(), _night_images[i].get_size(), _images[0].get_size()])
			var albedo := Texture2DArray.new()
			albedo.create_from_images(_images)
			var night_tex := Texture2DArray.new()
			night_tex.create_from_images(_night_images)
			material.set_shader_parameter("albedo_tex", albedo)
			material.set_shader_parameter("night_tex", night_tex)
		var tints := PackedColorArray(_tint)
		var looks: Array[Vector4] = _look.duplicate()
		var pbrs: Array[Vector3] = _pbr.duplicate()
		while tints.size() < MERGED_MATERIALS:
			tints.append(Color.WHITE)
			looks.append(Vector4(-1, 1, 1, 0))
			pbrs.append(Vector3(1, 0, 1))
		material.set_shader_parameter("tint", tints)
		material.set_shader_parameter("look", looks)
		material.set_shader_parameter("pbr", pbrs)
		material.set_shader_parameter("night", night)
		_images.clear()
		_night_images.clear()


var _mergers: Array[SurfaceMerger] = []


## Merges every MeshInstance3D under `root` that has no transform-dependent settings into
## one mesh per shadow setting, so a landmark made of many parts is a few draw calls.
## Materials stay shared, so night lighting still works.
func _merge_parts(root: Node3D, merger: SurfaceMerger) -> void:
	var groups := {}  # cast_shadow -> [MeshInstance3D]
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		# Only plain shapes (boxes, cylinders...): custom meshes may lack UVs or normals.
		if not (mi.mesh is PrimitiveMesh) or mi.visibility_range_end > 0.0 or mi.visibility_range_begin > 0.0 or not mi.visible \
				or mi.skeleton != NodePath("") and mi.get_node_or_null(mi.skeleton) is Skeleton3D:
			continue
		# Squashed or stretched parts would get bent lighting normals when merged.
		var sc := (root.global_transform.affine_inverse() * mi.global_transform).basis.get_scale()
		if not (is_equal_approx(sc.x, sc.y) and is_equal_approx(sc.y, sc.z)):
			continue
		if not groups.has(mi.cast_shadow):
			groups[mi.cast_shadow] = []
		groups[mi.cast_shadow].append(mi)
	for shadow in groups:
		var parts: Array = groups[shadow]
		if parts.size() < 2:
			continue
		var by_mat := {}  # Material -> SurfaceTool
		var inv := root.global_transform.affine_inverse() if root.is_inside_tree() else Transform3D.IDENTITY
		for mi in parts:
			var part := mi as MeshInstance3D
			var xf := inv * part.global_transform if root.is_inside_tree() else _relative_xf(root, part)
			for si in part.mesh.get_surface_count():
				if part.mesh is ArrayMesh and (part.mesh as ArrayMesh).surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				var mat := part.get_active_material(si)
				if not by_mat.has(mat):
					var st := SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					by_mat[mat] = st
				(by_mat[mat] as SurfaceTool).append_from(part.mesh, si, xf)
		var mesh := ArrayMesh.new()
		for mat in by_mat:
			(by_mat[mat] as SurfaceTool).commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		var one := MeshInstance3D.new()
		one.name = "Merged"
		one.mesh = mesh
		one.cast_shadow = shadow
		root.add_child(one)
		merger.merge(one)
		for mi in parts:
			var part := mi as MeshInstance3D
			if part.get_child_count() == 0:
				part.queue_free()
			else:
				part.mesh = null  # keeps children (collision etc.) where they are


func _relative_xf(root: Node, n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p and p != root:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


func _build_water_and_edges() -> void:
	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(44000, 44000)
	water.mesh = plane
	water.material_override = _materials["water"]
	water.position = Vector3(core.get_center().x, WATER_LEVEL, core.get_center().y)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.name = "Water"
	add_child(water)

	# Invisible walls at the edge of the map: round both pieces, open where they join.
	var body := StaticBody3D.new()
	body.name = "MapEdge"
	add_child(body)
	var t := 4.0
	var sides := []  # [from, to] corners (x, z), the outside on the left
	var seam := core.position.x
	for e in [[core.position, Vector2(core.end.x, core.position.y)], [Vector2(core.end.x, core.position.y), core.end],
			[core.end, Vector2(seam, core.end.y)], [Vector2(seam, core.end.y), west.end],
			[west.end, Vector2(west.position.x, west.end.y)], [Vector2(west.position.x, west.end.y), west.position],
			[west.position, Vector2(seam, west.position.y)], [Vector2(seam, west.position.y), core.position]]:
		sides.append(e)
	for e in sides:
		var from: Vector2 = e[0]
		var to: Vector2 = e[1]
		var out := (to - from).normalized().rotated(-PI * 0.5) * t
		var mid := (from + to) * 0.5 + out
		var along := absf(to.x - from.x) > absf(to.y - from.y)
		var long := from.distance_to(to) + t * 2.0
		var w := [Vector3(mid.x, 0, mid.y), Vector3(long, 200, t * 2) if along else Vector3(t * 2, 200, long)]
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
		"clock_tower": "Clock Tower", "ubc_nest": "The Nest", "koerner_library": "Koerner Library",
		"barber_centre": "IKB", "moa": "Museum of Anthropology", "chan_centre": "Chan Centre",
		"ubc_cs": "ICICS (Computer Science)", "memorial_gym": "War Memorial Gym", "thunderbird_arena": "Thunderbird Arena",
		"engineering_cairn": "Engineering Cairn", "reconciliation_pole": "Reconciliation Pole",
		"piper_fountain": "Martha Piper Plaza", "rose_garden": "Rose Garden", "nitobe_garden": "Nitobe Garden",
		"ubc_gate": "UBC Gates", "chaucer_hall": "Chaucer Hall", "rec_north": "Rec North",
		"marine_drive": "Marine Drive Residence", "exchange": "Exchange Residence", "tbird_court": "Basketball Court", "alberni_shops": "Alberni Shops", "alberni_table": "Alberni Dumplings",
		"spanish_banks": "Spanish Banks", "locarno_beach": "Locarno Beach",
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
	var north := core.position.y
	# x offset from map centre, distance north of the map edge, height, base radius.
	var peaks := [
		[-9500.0, 7000.0, 1100.0, 3200.0], [-6000.0, 6000.0, 1350.0, 3000.0],
		[-3000.0, 6500.0, 1250.0, 2800.0], [-700.0, 7600.0, 1650.0, 3200.0],
		[600.0, 6800.0, 1200.0, 2600.0], [2600.0, 6200.0, 1450.0, 3000.0],
		[5200.0, 6800.0, 1500.0, 3300.0], [8200.0, 6400.0, 1250.0, 3000.0],
		[11000.0, 7200.0, 1400.0, 3400.0], [-1800.0, 9800.0, 1900.0, 2600.0],
	]
	var cx := core.get_center().x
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

## Trees within this distance of the camera are drawn in full; past it, a lighter model
## of the same shape. Both sets are cut by a shader at exactly this distance, so nothing
## is drawn twice and nothing goes missing.
@export var tree_detail_distance := 140.0
const TREE_CELL := 50.0  # grid for gathering the full-detail trees around the camera
const TREE_REBUILD_MOVE := 15.0
const TREE_SHADER := """
shader_type spatial;
render_mode cull_back;
uniform float cut = 140.0;
uniform bool far_set = false;
uniform vec4 wood : source_color;
uniform vec4 leaves : source_color;
uniform float snow = 0.0;
varying float up;
void vertex() {
	up = NORMAL.y;
	vec3 at = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float d = distance(at.xz, CAMERA_POSITION_WORLD.xz);
	if ((d < cut) == far_set) {
		VERTEX = vec3(0.0);  // not this set's tree: collapse it, nothing is drawn
	}
}
void fragment() {
	ALBEDO = mix(mix(wood.rgb, leaves.rgb, COLOR.r), vec3(0.82, 0.86, 0.92), snow * COLOR.r * smoothstep(-0.15, 0.6, up));
	ROUGHNESS = 1.0;
}
"""

var _tree_cells := [{}, {}]  # street / forest: Vector2i -> PackedFloat32Array (MultiMesh buffer)
var _near_trees: Array[MultiMesh] = []
var _tree_centre := Vector3(1e9, 0, 1e9)
var _tree_mats: Array = []


func _build_trees() -> void:
	var shader := Shader.new()
	shader.code = TREE_SHADER
	var mats := {}
	for forest in [false, true]:
		for far in [false, true]:
			var m := ShaderMaterial.new()
			m.shader = shader
			m.set_shader_parameter("cut", tree_detail_distance)
			m.set_shader_parameter("far_set", far)
			m.set_shader_parameter("wood", (_materials["trunk"] as StandardMaterial3D).albedo_color)
			m.set_shader_parameter("leaves", (_materials["conifer" if forest else "leaves"] as StandardMaterial3D).albedo_color)
			mats[[forest, far]] = m
	_tree_mats = mats.values()
	var meshes := [_tree_mesh(false, false, mats[[false, false]]), _tree_mesh(true, false, mats[[true, false]])]
	var far_meshes := [_tree_mesh(false, true, mats[[false, true]]), _tree_mesh(true, true, mats[[true, true]])]
	var trunk := CylinderShape3D.new()
	trunk.radius = 0.35
	trunk.height = 4.0
	var buckets := {}
	var root := Node3D.new()
	root.name = "Trees"
	add_child(root)
	var bodies := {}
	for t in _data["trees"]:
		var key := Vector3i(floori(t[0] / TREE_CHUNK), floori(t[1] / TREE_CHUNK), int(t[3]))
		if not buckets.has(key):
			buckets[key] = []
			var b := StaticBody3D.new()
			b.collision_layer = TREE_LAYER
			b.collision_mask = 0
			root.add_child(b)
			bodies[key] = b
		buckets[key].append(t)
		var body: StaticBody3D = bodies[key]
		var sc: float = t[2]
		var pos := Vector3(t[0], 0.0, t[1])
		var basis := Basis(Vector3.UP, fmod(t[0] * 13.7 + t[1] * 7.1, TAU)).scaled(Vector3.ONE * sc)
		var cell := Vector2i(floori(t[0] / TREE_CELL), floori(t[1] / TREE_CELL))
		var cells: Dictionary = _tree_cells[int(t[3])]
		if not cells.has(cell):
			cells[cell] = PackedFloat32Array()
		var buf: PackedFloat32Array = cells[cell]
		buf.append_array([basis.x.x, basis.y.x, basis.z.x, pos.x, basis.x.y, basis.y.y, basis.z.y, pos.y,
				basis.x.z, basis.y.z, basis.z.z, pos.z])
		cells[cell] = buf
		PhysicsServer3D.body_add_shape(body.get_rid(), trunk.get_rid(),
				Transform3D(Basis.IDENTITY, pos + Vector3(0, 2.0, 0)))
	# Far: the light models, in big static chunks.
	for key in buckets:
		var list: Array = buckets[key]
		var forest: bool = key.z == 1
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = far_meshes[1 if forest else 0]
		mm.instance_count = list.size()
		for i in list.size():
			var t: Array = list[i]
			var sc: float = t[2]
			var basis := Basis(Vector3.UP, fmod(t[0] * 13.7 + t[1] * 7.1, TAU)).scaled(Vector3.ONE * sc)
			mm.set_instance_transform(i, Transform3D(basis, Vector3(t[0], 0.0, t[1])))
		var mmi := MultiMeshInstance3D.new()
		# The engine's interpolation blends each instance slot between ticks; slots here get
		# reused for other things, so blending would draw ghosts. Smoothing is done per object.
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if (key.x + 1) * TREE_CHUNK < core.position.x:
			mmi.visibility_range_end = 620.0 if forest else 380.0
		else:
			mmi.visibility_range_end = 900.0 if forest else 450.0
		mmi.visibility_range_end_margin = 60.0
		root.add_child(mmi)
	# Near: full models, gathered around the camera as it moves.
	for i in 2:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = meshes[i]
		var mmi := MultiMeshInstance3D.new()
		# The engine's interpolation blends each instance slot between ticks; slots here get
		# reused for other things, so blending would draw ghosts. Smoothing is done per object.
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.name = "NearForest" if i == 1 else "NearStreet"
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = EVERYWHERE
		root.add_child(mmi)
		_near_trees.append(mm)
	set_meta("trunk_shape", trunk)  # keep the shape alive


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _near_trees.is_empty():
		return
	var at := cam.global_position
	at.y = 0.0
	if at.distance_to(_tree_centre) > TREE_REBUILD_MOVE:
		_gather_near_trees(at)


## Puts every tree that could come within the detail distance (before the next gather)
## into the full-detail MultiMeshes.
func _gather_near_trees(at: Vector3) -> void:
	_tree_centre = at
	var reach := tree_detail_distance + TREE_CELL * 0.71 + TREE_REBUILD_MOVE
	var c0 := Vector2i(floori((at.x - reach) / TREE_CELL), floori((at.z - reach) / TREE_CELL))
	var c1 := Vector2i(floori((at.x + reach) / TREE_CELL), floori((at.z + reach) / TREE_CELL))
	for i in 2:
		var cells: Dictionary = _tree_cells[i]
		var buf := PackedFloat32Array()
		for x in range(c0.x, c1.x + 1):
			for z in range(c0.y, c1.y + 1):
				var cell := Vector2i(x, z)
				if cells.has(cell):
					var centre := Vector2((x + 0.5) * TREE_CELL, (z + 0.5) * TREE_CELL)
					if centre.distance_to(Vector2(at.x, at.z)) <= reach:
						buf.append_array(cells[cell])
		var mm := _near_trees[i]
		mm.instance_count = buf.size() / 12
		if buf.size() > 0:
			mm.buffer = buf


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
	var arm := BoxMesh.new()
	arm.size = Vector3(0.08, 0.08, 1.8)
	var st := SurfaceTool.new()  # post and arm share a material: one surface
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(post, 0, Transform3D(Basis.IDENTITY, Vector3(0, 3.5, 0)))
	st.append_from(arm, 0, Transform3D(Basis.IDENTITY, Vector3(0, 6.95, -0.85)))
	st.commit(mesh)
	mesh.surface_set_material(0, pole)
	var head := BoxMesh.new()
	head.size = Vector3(0.35, 0.14, 0.7)
	_append(mesh, head, Transform3D(Basis.IDENTITY, Vector3(0, 6.85, -1.6)), _lamp_heads)
	lamp_mesh = mesh
	_wet_lamp_mesh = mesh.duplicate() as ArrayMesh
	_add_reflection(_wet_lamp_mesh)
	_lamp_slot.resize(lamps.size())
	_lamp_mm.resize(lamps.size())
	var buckets := {}
	for li in lamps.size():
		var l: Array = lamps[li]
		var key := Vector2i(floori(l[0] / TREE_CHUNK), floori(l[1] / TREE_CHUNK))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(li)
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
			var l: Array = lamps[list[i]]
			_lamp_mm[list[i]] = mm
			_lamp_slot[list[i]] = i
			var lh: float = l[3] if l.size() > 3 else 0.0  # bridge lamps stand on the deck
			mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, l[2]), Vector3(l[0], lh, l[1])))
		var mmi := MultiMeshInstance3D.new()
		# The engine's interpolation blends each instance slot between ticks; slots here get
		# reused for other things, so blending would draw ghosts. Smoothing is done per object.
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# A 20 cm post is under a pixel wide past ~400 m: no need to draw it further away.
		mmi.visibility_range_end = 450.0
		mmi.visibility_range_end_margin = 50.0
		root.add_child(mmi)
		mm.visible_instance_count = list.size()
		mm.set_meta("who", PackedInt32Array(list))
		_lamp_nodes.append(mmi)


var lamp_mesh: ArrayMesh
var _wet_lamp_mesh: ArrayMesh
var _lamp_nodes: Array[MultiMeshInstance3D] = []
var _lamp_mm: Array = []  # each lamp's MultiMesh
var _lamp_slot := PackedInt32Array()  # and its place in it
var _shine: ShaderMaterial


## Takes one lamp away (someone drove into it) or puts it back. The ones being drawn are
## kept packed at the front of the list.
func show_lamp(i: int, on: bool) -> void:
	var mm: MultiMesh = _lamp_mm[i]
	var who: PackedInt32Array = mm.get_meta("who")
	var mine := _lamp_slot[i]
	var shown := mm.visible_instance_count
	if on == (mine < shown):
		return
	var other := shown if on else shown - 1
	var a := mm.get_instance_transform(mine)
	mm.set_instance_transform(mine, mm.get_instance_transform(other))
	mm.set_instance_transform(other, a)
	var j := who[other]
	who[other] = i
	who[mine] = j
	_lamp_slot[i] = other
	_lamp_slot[j] = mine
	mm.set_meta("who", who)
	mm.visible_instance_count = shown + (1 if on else -1)


## On a wet night each lamp has a streak of its light on the road, exactly where a mirror
## would show it: on the line from your eye to a lamp hanging as far below the street.
const SHINE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float strength = 0.0;
varying float fade;
void vertex() {
	vec3 head = (MODEL_MATRIX * vec4(0.0, 6.8, -1.6, 1.0)).xyz;
	float road = MODEL_MATRIX[3].y;
	vec3 cam = CAMERA_POSITION_WORLD;
	float above = max(cam.y - road, 0.3);
	float up = head.y - road;
	vec2 to = head.xz - cam.xz;
	float k = above / (above + up);
	vec2 spot = cam.xz + to * k;
	float d = length(to);
	vec2 dir = to / max(d, 0.01);
	vec2 across = vec2(-dir.y, dir.x);
	float off = d * k;
	vec2 at = spot + dir * VERTEX.z * (0.6 + off * 0.6) + across * VERTEX.x * (0.35 + off * 0.02);
	fade = strength * smoothstep(2.0, 5.0, off) * (1.0 - smoothstep(90.0, 150.0, d));
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at.x, road + 0.05, at.y, 1.0);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a = (1.0 - p.x * p.x) * pow(1.0 - abs(p.y), 1.5);
	ALBEDO = vec3(1.0, 0.8, 0.5) * a * fade;
	ALPHA = a * fade;
}
"""


func _add_reflection(mesh: ArrayMesh) -> void:
	var sh := Shader.new()
	sh.code = SHINE_SHADER
	_shine = ShaderMaterial.new()
	_shine.shader = sh
	var q := PlaneMesh.new()
	q.size = Vector2(2, 2)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, q.surface_get_arrays(0))
	mesh.surface_set_material(mesh.get_surface_count() - 1, _shine)


func _set_reflections(strength: float) -> void:
	if _shine == null:
		return
	_shine.set_shader_parameter("strength", strength)
	var on := strength > 0.0
	for n in _lamp_nodes:
		n.multimesh.mesh = _wet_lamp_mesh if on else lamp_mesh
		# A streak can lie a long way from its lamp.
		n.custom_aabb = n.multimesh.get_aabb().grow(80.0) if on else AABB()


## A tree as one surface coloured per vertex (trunk and leaves), drawn with `mat`. The
## light version (for far away) has the same shape with fewer sides.
func _tree_mesh(conifer: bool, light: bool, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk_c := Color(0, 0, 0)  # the shader colours wood (0) and leaves (1)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.16
	trunk.bottom_radius = 0.24
	trunk.height = 3.2 if not conifer else 3.0
	trunk.radial_segments = 3 if light else 5
	trunk.rings = 1
	trunk.cap_bottom = false
	if light:
		trunk.cap_top = false
	_append_coloured(st, trunk, Transform3D(Basis.IDENTITY, Vector3(0, trunk.height * 0.5, 0)), trunk_c)
	if conifer:
		var green := Color(1, 0, 0)
		for k in 3:
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 2.6 - k * 0.6
			cone.height = 5.0 - k * 0.8
			cone.radial_segments = 5 if light else 7
			cone.rings = 1
			cone.cap_bottom = not light  # you never see under a cone 140 m away
			_append_coloured(st, cone, Transform3D(Basis.IDENTITY, Vector3(0, 4.5 + k * 2.6, 0)), green)
	else:
		var green := Color(1, 0, 0)
		var crown := SphereMesh.new()
		crown.radius = 2.4
		crown.height = 4.2
		crown.radial_segments = 6 if light else 7
		crown.rings = 2 if light else 4
		_append_coloured(st, crown, Transform3D(Basis.IDENTITY, Vector3(0, 4.6, 0)), green)
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	return mesh


func _append_coloured(st: SurfaceTool, prim: PrimitiveMesh, xf: Transform3D, c: Color) -> void:
	var arrays := prim.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in idx:
		st.set_color(c)
		st.set_normal(xf.basis * normals[i])
		st.add_vertex(xf * verts[i])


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
	# How much snow settles: traffic keeps the roads half clear.
	for k in {"asphalt": 0.3, "cobble": 0.4, "pavement": 0.8, "line_yellow": 0.3, "line_white": 0.3}:
		(_materials[k] as StandardMaterial3D).set_meta("snow", {"asphalt": 0.3, "cobble": 0.4, "pavement": 0.8, "line_yellow": 0.3, "line_white": 0.3}[k])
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
	for mg in _mergers:
		mg.material.set_shader_parameter("night", amount * 1.1)
	if _lamp_heads:
		_lamp_heads.emission_energy_multiplier = 0.2 + amount * 3.0
	var lm := get_node_or_null("Landmarks")
	if lm:
		lm.set_night(amount)


## Rain on the streets, or snow on everything. `wet` and `snow` run from 0 to 1.
func set_weather(wet: float, snow: float) -> void:
	for mg in _mergers:
		mg.material.set_shader_parameter("patches", _patch_texture())
		mg.material.set_shader_parameter("wet", wet)
		mg.material.set_shader_parameter("snow", snow)
	for m in _tree_mats:
		(m as ShaderMaterial).set_shader_parameter("snow", snow)
	_set_reflections(0.6 * wet * smoothstep(0.3, 0.9, _night) if wet > 0.6 else 0.0)
	# Bridge decks and road markings aren't in the merged meshes: tint their materials.
	for k: String in ["asphalt", "cobble", "pavement", "line_yellow", "line_white"]:
		var m: StandardMaterial3D = _materials[k]
		if not m.has_meta("dry"):
			m.set_meta("dry", [m.albedo_color, m.roughness])
		var dry: Array = m.get_meta("dry")
		var c := (dry[0] as Color) * (1.0 - 0.42 * wet)
		c.a = 1.0
		m.albedo_color = c.lerp(Color(0.74, 0.78, 0.84), snow * float(m.get_meta("snow")))
		m.roughness = lerpf(dry[1], 0.4, wet)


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


var _patch_tex: ImageTexture


## Where puddles and snow collect: soft blobs, tiling.
func _patch_texture() -> ImageTexture:
	if _patch_tex == null:
		var noise := FastNoiseLite.new()
		noise.seed = 31
		noise.frequency = 0.028
		noise.fractal_octaves = 3
		var img := noise.get_seamless_image(256, 256, false, false, 0.2, true)
		img.convert(Image.FORMAT_RGB8)
		img.generate_mipmaps()
		_patch_tex = ImageTexture.create_from_image(img)
	return _patch_tex


var _noise_tex: ImageTexture


## Light grey noise for ground surfaces (one texture, made right away so it can go in the
## merged ground's texture array).
func _noise_texture() -> ImageTexture:
	if _noise_tex:
		return _noise_tex
	var noise := FastNoiseLite.new()
	noise.frequency = 0.06
	var img := noise.get_seamless_image(128, 128, false, false, 0.1, true)
	img.convert(Image.FORMAT_RGBA8)
	for y in 128:
		for x in 128:
			var v := lerpf(0.84, 1.0, img.get_pixel(x, y).r)
			img.set_pixel(x, y, Color(v, v, v))
	img.generate_mipmaps()
	_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex
