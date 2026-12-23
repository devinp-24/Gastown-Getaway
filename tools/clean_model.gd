extends SceneTree
## Cleans a vehicle .glb exported from Blender before it goes in cars/models/:
## - keeps only what's in the scene (Blender files often carry unused meshes from other
##   models along with them),
## - strips the suffixes Blender adds to names ("wheel_fl.Urus" -> "wheel_fl",
##   "paint.Urus" -> "paint"), so no real model names end up in the repo,
## - removes lettering and badges (the game has no real brand names or logos):
##   clusters of tiny paper-thin pieces (text converted to a mesh, like a model name on
##   a number plate), anything small inside such a cluster's area, emblems made of stacked
##   flat decals (a crest on a door), and small parts on the centreline of the nose and
##   tail, where badges sit. Plates stay, blank.
## - writes a fresh .glb.
##
##   godot --headless --script tools/clean_model.gd -- in.glb out.glb [--gentle]
##
## --gentle is for ordinary cars, with nothing written on their sides: it takes only the
## round badges in the middle of the nose and tail, the model name on the boot lid and the
## emblems on the wheel hubs. (Without it, detailed wheels lose their spokes, and doors
## their handles.)
##
## --clear=x0,y0,z0,x1,y1,z1,size (repeatable, x as distance from the centreline) also takes
## every piece smaller than `size` centred in that box: a plate's text, a company's name.

const NODE_KEYS := ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr", "body"]
const MATERIAL_KEYS := ["lights_front", "lights_rear", "paint", "glass", "trim"]


var _clear: Array = []  # [box, size limit] from --clear


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: godot --headless --script tools/clean_model.gd -- in.glb out.glb")
		quit(1)
		return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(args[0], state) != OK:
		printerr("could not read ", args[0])
		quit(1)
		return
	var root := doc.generate_scene(state)
	root.name = "vehicle"
	var renamed := 0
	for n in root.find_children("*", "", true, false):
		for key in NODE_KEYS:
			if String(n.name).begins_with(key) and String(n.name) != key:
				n.name = key
				renamed += 1
		if n is MeshInstance3D:
			var m := n as MeshInstance3D
			m.mesh.resource_name = String(n.name)
			for i in m.mesh.get_surface_count():
				var mat := m.mesh.surface_get_material(i)
				if mat == null:
					continue
				for key in MATERIAL_KEYS:
					if mat.resource_name.to_lower().begins_with(key):
						mat.resource_name = key
	var removed := 0
	var gentle := "--gentle" in args
	for a in args:
		if a.begins_with("--clear="):
			var n := Array(a.get_slice("=", 1).split_floats(","))
			_clear.append([AABB(Vector3(n[0], n[1], n[2]), Vector3(n[3] - n[0], n[4] - n[1], n[5] - n[2])), float(n[6])])
	for n in root.find_children("*", "MeshInstance3D", true, false):
		removed += _remove_badges(n as MeshInstance3D, String(n.name) == "body", gentle)
	print("removed %d lettering and badge triangles" % removed)
	var out_doc := GLTFDocument.new()
	var out_state := GLTFState.new()
	out_doc.append_from_scene(root, out_state)
	var err := out_doc.write_to_filesystem(out_state, args[1])
	print("cleaned %s -> %s (%d names fixed)%s" % [args[0], args[1], renamed, "" if err == OK else " FAILED"])
	root.free()
	quit(0 if err == OK else 1)


## Removes text and badge pieces from a mesh. Returns how many triangles went.
func _remove_badges(mi: MeshInstance3D, is_body: bool, gentle: bool) -> int:
	var mesh := mi.mesh as ArrayMesh
	if mesh == null:
		return 0
	var aabb := mesh.get_aabb()  # nose and tail, for badge positions
	# Pass 1: every connected piece of every surface: [surface, triangles, centre, size].
	var surfaces: Array = []
	var pieces: Array = []
	for si in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(si)
		surfaces.append(arrays)
		var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			continue
		for tris in _islands(pos, idx):
			var lo := Vector3(INF, INF, INF)
			var hi := -lo
			for t in tris:
				for k in 3:
					var v := pos[idx[t * 3 + k]]
					lo = lo.min(v)
					hi = hi.max(v)
			pieces.append([si, tris, (lo + hi) * 0.5, hi - lo])
	var mat_names: Array[String] = []
	for si in mesh.get_surface_count():
		var m := mesh.surface_get_material(si)
		mat_names.append(m.resource_name if m else "")

	var thin := func(p: Array, max_size: float, max_tris: int) -> bool:
		var sz: Vector3 = p[3]
		return (p[1] as Array).size() <= max_tris and minf(sz.x, minf(sz.y, sz.z)) < 0.004 \
				and maxf(sz.x, maxf(sz.y, sz.z)) < max_size
	var drop := {}
	if gentle:
		_find_badges(pieces, mat_names, aabb, is_body, drop)
	else:
		_find_lettering(pieces, mat_names, aabb, is_body, thin, drop)
	if is_body:
		for i in pieces.size():
			var c: Vector3 = pieces[i][2]
			var sz: Vector3 = pieces[i][3]
			for spot: Array in _clear:
				if maxf(sz.x, maxf(sz.y, sz.z)) < spot[1] and (spot[0] as AABB).has_point(Vector3(absf(c.x), c.y, c.z)):
					drop[i] = true
	return _without(mi, mesh, surfaces, pieces, drop)


## Badges and boot-lid names only.
func _find_badges(pieces: Array, mat_names: Array[String], aabb: AABB, is_body: bool, drop: Dictionary) -> void:
	var strokes: Array[int] = []
	for i in pieces.size():
		var c: Vector3 = pieces[i][2]
		var sz: Vector3 = pieces[i][3]
		var size := maxf(sz.x, maxf(sz.y, sz.z))
		if not is_body and mat_names[pieces[i][0]].begins_with("paint") and size < 0.04 and Vector2(c.y, c.z).length() < 0.02:
			drop[i] = true
		if not mat_names[pieces[i][0]].begins_with("trim"):
			continue
		if not is_body:
			if size < 0.055 and Vector2(c.y, c.z).length() < 0.02:
				drop[i] = true
			continue
		if c.z > aabb.position.z + 0.35 and c.z < aabb.end.z - 0.35:
			continue
		if absf(c.x) < 0.05 and size < 0.228:
			drop[i] = true
		elif size < 0.033 and (pieces[i][1] as Array).size() == 2:
			strokes.append(i)
	for i in strokes:
		var near := 0
		for j in strokes:
			if j != i and (pieces[i][2] as Vector3).distance_to(pieces[j][2]) < 0.07:
				near += 1
		if near >= 2:
			drop[i] = true


func _find_lettering(pieces: Array, mat_names: Array[String], aabb: AABB, is_body: bool, thin: Callable, drop: Dictionary) -> void:
	# Text: a cluster of tiny paper-thin strokes (letters converted to a mesh).
	var strokes: Array[int] = []
	for i in pieces.size():
		if thin.call(pieces[i], 0.12, 12):
			strokes.append(i)
	var text_boxes: Array[AABB] = []
	for i in strokes:
		var near := 0
		for j in strokes:
			if j != i and (pieces[i][2] as Vector3).distance_to(pieces[j][2]) < 0.25:
				near += 1
		if near >= 3:
			drop[i] = true
			text_boxes.append(AABB(pieces[i][2] - pieces[i][3] * 0.5, pieces[i][3]).grow(0.06))
	# Big lettering: flat letters up to 50 cm in a row ("POLICE" or a company name down
	# the side). Not lights or glass (sign text and lenses stay).
	var letters: Array[int] = []
	for i in pieces.size():
		var mn: String = mat_names[pieces[i][0]]
		if not (mn.begins_with("lights") or mn.begins_with("glass")) and thin.call(pieces[i], 0.5, 80):
			letters.append(i)
	for i in letters:
		var near := 0
		for j in letters:
			if j != i and (pieces[i][2] as Vector3).distance_to(pieces[j][2]) < 0.6 \
					and absf((pieces[i][2] as Vector3).y - (pieces[j][2] as Vector3).y) < 0.15:
				near += 1
		if near >= 3:
			drop[i] = true
	# Emblems: flat decals (up to 35 cm) stacked on each other, like a crest on a door.
	# Not lights or glass, whose lenses are often flat layers too.
	var decals: Array[int] = []
	for i in pieces.size():
		var mn: String = mat_names[pieces[i][0]]
		if not (mn.begins_with("lights") or mn.begins_with("glass")) and thin.call(pieces[i], 0.35, 40):
			decals.append(i)
	for i in decals:
		var near := 0
		for j in decals:
			if j != i and (pieces[i][2] as Vector3).distance_to(pieces[j][2]) < 0.15:
				near += 1
		if near >= 2:
			drop[i] = true
	# Anything small inside a text area, and small parts on the nose or tail centreline.
	for i in pieces.size():
		var c: Vector3 = pieces[i][2]
		var sz: Vector3 = pieces[i][3]
		if maxf(sz.x, maxf(sz.y, sz.z)) >= 0.2 or (pieces[i][1] as Array).size() > 200:
			continue
		for b in text_boxes:
			if b.has_point(c):
				drop[i] = true
		if is_body and absf(c.x) < 0.25 and (c.z < aabb.position.z + 0.35 or c.z > aabb.end.z - 0.35):
			drop[i] = true


func _without(mi: MeshInstance3D, mesh: ArrayMesh, surfaces: Array, pieces: Array, drop: Dictionary) -> int:
	if drop.is_empty():
		return 0
	# Pass 2: rebuild each surface without the dropped triangles.
	var gone := []
	for si in surfaces.size():
		gone.append({})
	for i in drop:
		for t in pieces[i][1]:
			(gone[pieces[i][0]] as Dictionary)[t] = true
	var total := 0
	var out := ArrayMesh.new()
	out.resource_name = mesh.resource_name
	for si in surfaces.size():
		var arrays: Array = surfaces[si]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var g: Dictionary = gone[si]
		if not g.is_empty():
			var kept := PackedInt32Array()
			for t in idx.size() / 3:
				if not g.has(t):
					kept.append_array([idx[t * 3], idx[t * 3 + 1], idx[t * 3 + 2]])
			arrays[Mesh.ARRAY_INDEX] = kept
			total += g.size()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(si, mesh.surface_get_material(si))
		out.surface_set_name(si, mesh.surface_get_name(si))
	mi.mesh = out
	return total


## Groups triangles into connected pieces (sharing a vertex position).
func _islands(pos: PackedVector3Array, idx: PackedInt32Array) -> Array:
	var weld := {}
	var vid := PackedInt32Array()
	vid.resize(pos.size())
	for i in pos.size():
		var key := pos[i].snapped(Vector3(0.0001, 0.0001, 0.0001))
		if not weld.has(key):
			weld[key] = weld.size()
		vid[i] = weld[key]
	var parent := PackedInt32Array()
	parent.resize(weld.size())
	for i in parent.size():
		parent[i] = i
	var find := func(x: int) -> int:
		while parent[x] != x:
			parent[x] = parent[parent[x]]
			x = parent[x]
		return x
	for t in idx.size() / 3:
		var a: int = find.call(vid[idx[t * 3]])
		for k in [1, 2]:
			var b: int = find.call(vid[idx[t * 3 + k]])
			if a != b:
				parent[b] = a
	var groups := {}
	for t in idx.size() / 3:
		var r: int = find.call(vid[idx[t * 3]])
		if not groups.has(r):
			groups[r] = []
		(groups[r] as Array).append(t)
	return groups.values()
