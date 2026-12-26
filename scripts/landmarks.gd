extends Node3D
## Hand-built models for Vancouver landmarks, placed at their real positions
## (from OpenStreetMap, via map/vancouver.json). Everything is simple shapes in
## code - original models, recognisable by silhouette and colour.

const UP := Vector3.UP

var _m := {}  # shared materials from the city
var _own := {}
## Neon signs: [Label3D, base colour] so they can glow brighter at night.
var _neon_signs: Array = []
var _night_lights: Array[StandardMaterial3D] = []
## Window glass whose night maps light up after dark.
var _window_mats: Array[StandardMaterial3D] = []

const NEON := [Color(1.0, 0.15, 0.35), Color(0.2, 0.9, 1.0), Color(1.0, 0.85, 0.2),
		Color(0.4, 1.0, 0.35), Color(0.85, 0.3, 1.0), Color(1.0, 0.5, 0.1)]


## 0 = day, 1 = night.
func set_night(amount: float) -> void:
	for n in _neon_signs:
		var l: Label3D = n[0]
		var c: Color = n[1]
		l.modulate = Color(c.r, c.g, c.b) * (0.75 + amount * 1.6)
		l.modulate.a = 1.0
	for m in _night_lights:
		m.emission_energy_multiplier = 0.4 + amount * 2.5
	for m in _window_mats:
		m.emission_energy_multiplier = amount * 1.1


func build(landmarks: Array, materials: Dictionary) -> void:
	_m = materials
	# Some landmarks have more than one outline in the map; keep the tallest.
	var picked := {}
	var list: Array = []
	for lm in landmarks:
		var k: String = lm["key"]
		if k in ["vancouver_house"]:
			if not picked.has(k) or float(lm.get("height", 0)) > float(picked[k].get("height", 0)):
				picked[k] = lm
		else:
			list.append(lm)
	list.append_array(picked.values())
	for lm in list:
		var key: String = lm["key"]
		var pos := Vector3(lm["pos"][0], 0.0, lm["pos"][1])
		var fn := "_" + key
		if has_method(fn):
			var node := Node3D.new()
			node.name = key.to_pascal_case()
			node.position = pos
			add_child(node)
			call(fn, node, lm)


# --- Gastown ------------------------------------------------------------------------

## The Gastown Steam Clock: granite base, glass clock faces, copper cap, and steam.
func _steam_clock(n: Node3D, _lm: Dictionary) -> void:
	var granite := _mat("granite", Color(0.42, 0.38, 0.36), 0.8)
	var bronze := _mat("bronze", Color(0.3, 0.24, 0.16), 0.4, 0.7)
	var face := _emissive("clockface", Color(0.98, 0.95, 0.85), 0.6)
	_box(n, Vector3(0, 0.6, 0), Vector3(1.5, 1.2, 1.5), granite)
	_box(n, Vector3(0, 2.1, 0), Vector3(1.0, 1.8, 1.0), bronze)
	_box(n, Vector3(0, 3.55, 0), Vector3(1.25, 1.1, 1.25), bronze)
	for i in 4:
		var dir := Vector3.FORWARD.rotated(UP, i * PI * 0.5)
		var f := _box(n, Vector3(0, 3.55, 0) + dir * 0.64, Vector3(0.8, 0.8, 0.04), face)
		f.rotation.y = i * PI * 0.5
	var cap := _cone(n, Vector3(0, 4.55, 0), 0.95, 0.9, 4, _m["copper"])
	cap.rotation.y = PI * 0.25
	for x in [-0.25, 0.25]:
		_cyl(n, Vector3(x, 5.15, 0), 0.06, 0.4, bronze)
	_solid(n, Vector3(0, 2.5, 0), Vector3(1.5, 5.0, 1.5))
	var steam := CPUParticles3D.new()
	steam.position = Vector3(0, 5.3, 0)
	steam.amount = 24
	steam.lifetime = 2.5
	steam.direction = Vector3.UP
	steam.spread = 12.0
	steam.initial_velocity_min = 0.6
	steam.initial_velocity_max = 1.2
	steam.gravity = Vector3(0.15, 0.25, 0)
	steam.scale_amount_min = 0.4
	steam.scale_amount_max = 1.1
	var puff := SphereMesh.new()
	puff.radius = 0.35
	puff.height = 0.7
	puff.radial_segments = 6
	puff.rings = 3
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(1, 1, 1, 0.35)
	pm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff.material = pm
	steam.mesh = puff
	steam.visibility_range_end = 250.0
	n.add_child(steam)


## "Gassy Jack" Deighton standing on his whisky barrel in Maple Tree Square.
func _gassy_jack(n: Node3D, _lm: Dictionary) -> void:
	var bronze := _mat("bronze", Color(0.3, 0.24, 0.16), 0.4, 0.7)
	_box(n, Vector3(0, 0.5, 0), Vector3(1.6, 1.0, 1.6), _mat("granite", Color(0.42, 0.38, 0.36), 0.8))
	_cyl(n, Vector3(0, 1.5, 0), 0.5, 1.0, bronze)
	_cyl(n, Vector3(0, 2.8, 0), 0.32, 1.6, bronze)
	var head := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.24
	s.height = 0.48
	head.mesh = s
	head.material_override = bronze
	head.position = Vector3(0, 3.8, 0)
	n.add_child(head)
	_solid(n, Vector3(0, 1.0, 0), Vector3(1.6, 2.0, 1.6))


## Chinatown Millennium Gate across Pender Street: red pillars, green tiled roofs.
func _millennium_gate(n: Node3D, lm: Dictionary) -> void:
	var red := _mat("red_lacquer", Color(0.7, 0.08, 0.06), 0.5)
	var tile := _mat("green_tile", Color(0.12, 0.42, 0.3), 0.6)
	var gold := _mat("gold", Color(0.85, 0.65, 0.2), 0.3, 0.8)
	# The gate spans the street: its long side runs across the road.
	var rd: Array = lm.get("road_dir", [1, 0])
	var axis := Vector2(-rd[1], rd[0])
	n.rotation.y = -atan2(axis.y, axis.x)
	var half := 9.0
	for x in [-half, -half * 0.45, half * 0.45, half]:
		var tall := absf(x) < half
		var h := 9.0 if tall else 6.5
		_box(n, Vector3(x, h * 0.5, 0), Vector3(0.9, h, 0.9), red)
		_solid(n, Vector3(x, h * 0.5, 0), Vector3(0.9, h, 0.9))
	_box(n, Vector3(0, 8.4, 0), Vector3(half * 1.05, 0.8, 1.2), red)
	_box(n, Vector3(0, 7.2, 0), Vector3(half * 0.9, 0.4, 1.0), gold)
	_box(n, Vector3(0, 9.3, 0), Vector3(half * 1.2, 0.6, 3.2), tile)
	_box(n, Vector3(0, 9.9, 0), Vector3(half * 0.9, 0.6, 2.2), tile)
	for side in [-1.0, 1.0]:
		_box(n, Vector3(side * half * 0.75, 6.4, 0), Vector3(half * 0.5, 0.5, 2.4), tile)


# --- Waterfront and Coal Harbour ----------------------------------------------------

## Canada Place: the building comes from the map; add its five white sails.
func _canada_place(n: Node3D, lm: Dictionary) -> void:
	var fp: Array = lm.get("footprint", [])
	if fp.is_empty():
		return
	var axis := _long_axis(fp, Vector2(0, -1))
	var pts := _local_points(fp, n.position)
	# Find how far the pier reaches along its axis; sails sit on the outer half.
	var lo := INF
	var hi := -INF
	for p in pts:
		var d := p.dot(axis)
		lo = minf(lo, d)
		hi = maxf(hi, d)
	var sail := _mat("sail", Color(0.97, 0.97, 0.95), 0.6)
	var roof_h := 24.0
	for i in 5:
		var t := lerpf(0.42, 0.9, i / 4.0)
		var d := lerpf(lo, hi, t)
		var side := -1.0 if i % 2 == 0 else 1.0
		var p2 := axis * d + Vector2(-axis.y, axis.x) * side * 9.0
		var c := _cone(n, Vector3(p2.x, roof_h + 9.0, p2.y), 11.0, 18.0, 6, sail)
		c.scale = Vector3(1.0, 1.0, 0.75)
		c.rotation.y = -atan2(axis.y, axis.x)


## The Digital Orca by the convention centre: a pixelated orca leaping out of the ground.
func _digital_orca(n: Node3D, _lm: Dictionary) -> void:
	var black := _mat("orca_black", Color(0.05, 0.05, 0.06), 0.5)
	var white := _mat("orca_white", Color(0.92, 0.93, 0.95), 0.5)
	# Side profile, nose up; B = black, W = white, . = empty. Each cell is a 1.1 m cube.
	var rows := [
		"....BB...",
		"...BBBB..",
		"...BWBB..",
		"..BBBBBB.",
		"..BWWBBB.",
		"..BWWBBBB",
		"..BBWBBBB",
		"...BWBBB.",
		"...BBBB..",
		"....BBB..",
		"...BBBBB.",
		"..BB...BB",
	]
	var cube := BoxMesh.new()
	cube.size = Vector3.ONE * 1.1
	var holder := Node3D.new()
	holder.rotation = Vector3(0, 0.6, -0.35)
	n.add_child(holder)
	for r in rows.size():
		var row: String = rows[r]
		for c in row.length():
			var ch := row[c]
			if ch == ".":
				continue
			for z in [-1, 0, 1]:
				if absi(z) == 1 and (c <= 2 or c >= 8):
					continue
				var mi := MeshInstance3D.new()
				mi.mesh = cube
				mi.material_override = white if ch == "W" and z != 0 else black
				mi.position = Vector3((c - 4) * 1.1, (rows.size() - r) * 1.1 - 1.0, z * 1.1)
				holder.add_child(mi)
	_solid(n, Vector3(0, 5, 0), Vector3(4, 10, 4))


## The 2010 Olympic Cauldron at Jack Poole Plaza: four leaning legs and a flame.
func _olympic_cauldron(n: Node3D, _lm: Dictionary) -> void:
	var steel := _mat("steel", Color(0.7, 0.72, 0.74), 0.3, 0.8)
	var glass := _mat("cauldron_glass", Color(0.75, 0.85, 0.9), 0.1, 0.3)
	for i in 4:
		var a := i * PI * 0.5 + PI * 0.25
		var leg := Node3D.new()
		leg.position = Vector3(cos(a), 0, sin(a)) * 5.0
		leg.rotation.y = -a
		leg.rotation.z = deg_to_rad(16)
		n.add_child(leg)
		_box(leg, Vector3(0, 6.5, 0), Vector3(1.0, 13.0, 2.2), steel)
		_box(leg, Vector3(-0.55, 6.5, 0), Vector3(0.12, 11.0, 1.8), glass)
		_solid(n, leg.position + Vector3(0, 2, 0), Vector3(1.4, 4, 1.4))
	var flame := _cone(n, Vector3(0, 13.5, 0), 1.6, 4.0, 7, _emissive("flame", Color(1.0, 0.55, 0.15), 3.0))
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# --- Stanley Park and English Bay ---------------------------------------------------

## The Inukshuk on English Bay beach.
func _inukshuk(n: Node3D, _lm: Dictionary) -> void:
	var g := _mat("granite_light", Color(0.62, 0.6, 0.58), 0.9)
	for x in [-0.9, 0.9]:
		_box(n, Vector3(x, 1.1, 0), Vector3(0.9, 2.2, 1.0), g)
	_box(n, Vector3(0, 2.6, 0), Vector3(3.0, 0.8, 1.1), g)
	_box(n, Vector3(0, 3.6, 0), Vector3(1.4, 1.3, 1.0), g)
	_box(n, Vector3(0, 4.55, 0), Vector3(4.8, 0.65, 0.9), g)
	_box(n, Vector3(0, 5.45, 0), Vector3(1.0, 1.0, 0.9), g)
	_solid(n, Vector3(0, 1.5, 0), Vector3(3.0, 3.0, 1.1))


## Brockton Point lighthouse: small white tower with a red lantern.
func _lighthouse(n: Node3D, _lm: Dictionary) -> void:
	var white := _mat("paint_white", Color(0.95, 0.95, 0.93), 0.7)
	var red := _mat("paint_red", Color(0.75, 0.1, 0.08), 0.6)
	_box(n, Vector3(0, 3.5, 0), Vector3(3.2, 7.0, 3.2), white)
	_box(n, Vector3(0, 7.2, 0), Vector3(3.6, 0.4, 3.6), red)
	_cyl(n, Vector3(0, 8.0, 0), 1.1, 1.2, _emissive("lamp", Color(1.0, 0.9, 0.6), 1.5))
	_cone(n, Vector3(0, 9.0, 0), 1.3, 0.9, 8, red)
	_solid(n, Vector3(0, 3.5, 0), Vector3(3.2, 7.0, 3.2))


## The Nine O'Clock Gun in its little pavilion.
func _nine_oclock_gun(n: Node3D, _lm: Dictionary) -> void:
	var dark := _mat("cannon", Color(0.12, 0.12, 0.12), 0.4, 0.6)
	var white := _mat("paint_white", Color(0.95, 0.95, 0.93), 0.7)
	_box(n, Vector3(0, 0.4, 0), Vector3(3.0, 0.8, 3.0), _mat("granite", Color(0.42, 0.38, 0.36), 0.8))
	var barrel := _cyl(n, Vector3(0, 1.3, 0), 0.25, 2.4, dark)
	barrel.rotation.x = PI * 0.5 - 0.15
	for x in [-1.3, 1.3]:
		for z in [-1.3, 1.3]:
			_box(n, Vector3(x, 1.9, z), Vector3(0.15, 2.4, 0.15), white)
	_cone(n, Vector3(0, 3.6, 0), 2.4, 1.2, 4, _m["copper"]).rotation.y = PI * 0.25
	_solid(n, Vector3(0, 1.5, 0), Vector3(3.0, 3.0, 3.0))


## The Brockton Point totem poles: a row of tall carved, painted poles.
func _totems(n: Node3D, lm: Dictionary) -> void:
	var colours := [Color(0.65, 0.12, 0.08), Color(0.08, 0.08, 0.08), Color(0.1, 0.45, 0.45),
			Color(0.85, 0.7, 0.3), Color(0.45, 0.32, 0.2), Color(0.95, 0.95, 0.9)]
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for i in 9:
		var off := axis * (i - 4) * 6.5
		var pole := Node3D.new()
		pole.position = Vector3(off.x, 0, off.y)
		n.add_child(pole)
		var h := rng.randf_range(8.0, 13.0)
		var y := 0.0
		while y < h:
			var seg := rng.randf_range(1.2, 2.2)
			var c: Color = colours[rng.randi() % colours.size()]
			var mi := _cyl(pole, Vector3(0, y + seg * 0.5, 0), rng.randf_range(0.45, 0.62), seg,
					_mat("totem_%d" % colours.find(c), c, 0.8))
			mi.scale = Vector3(1, 1, 0.85)
			y += seg
		if rng.randf() < 0.6:
			_box(pole, Vector3(0, h - 1.0, 0), Vector3(3.2, 0.5, 0.5), _mat("totem_0", colours[0], 0.8))
		_solid(pole, Vector3(0, h * 0.5, 0), Vector3(1.2, h, 1.2))


# --- False Creek ----------------------------------------------------------------------

## Science World: the geodesic dome on its ring of columns.
func _science_world(n: Node3D, lm: Dictionary) -> void:
	var r := 22.0
	var centre_y := 25.0
	var dome := MeshInstance3D.new()
	dome.mesh = _geodesic(r, 2)
	var silver := _mat("geodesic", Color(0.82, 0.84, 0.88), 0.18, 0.9)
	dome.material_override = silver
	dome.position = Vector3(0, centre_y, 0)
	n.add_child(dome)
	var dark := _mat("dark_glass", Color(0.15, 0.18, 0.22), 0.2, 0.3)
	_cyl(n, Vector3(0, 3.5, 0), 17.0, 7.0, dark)
	for i in 10:
		var a := i * TAU / 10.0
		_box(n, Vector3(cos(a) * 14.0, 5.5, sin(a) * 14.0), Vector3(1.4, 11.0, 1.4), silver)
	# Low wing buildings on two sides, from the footprint's direction.
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	for side in [-1.0, 1.0]:
		var p: Vector2 = axis * float(side) * 30.0
		var wing := _box(n, Vector3(p.x, 5.0, p.y), Vector3(22, 10, 26), _m["white"])
		wing.rotation.y = -atan2(axis.y, axis.x)
	var body := StaticBody3D.new()
	n.add_child(body)
	var cs := CollisionShape3D.new()
	var s := SphereShape3D.new()
	s.radius = r
	cs.shape = s
	cs.position = Vector3(0, centre_y, 0)
	body.add_child(cs)
	_solid(n, Vector3(0, 4, 0), Vector3(30, 8, 30))


## BC Place: oval stadium with the white roof and its ring of masts.
func _bc_place(n: Node3D, lm: Dictionary) -> void:
	var fp := _local_points(lm.get("footprint", []), n.position)
	if fp.size() < 3:
		return
	var walls := _mat("stadium_wall", Color(0.78, 0.78, 0.8), 0.7)
	var white := _mat("membrane", Color(0.97, 0.97, 0.96), 0.5)
	var rad := _radii(fp)
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	var holder := Node3D.new()
	holder.rotation.y = -atan2(axis.y, axis.x)
	n.add_child(holder)
	var rx: float = rad.x * 0.95
	var rz: float = rad.y * 0.95
	var drum := _cyl(holder, Vector3(0, 13.0, 0), 1.0, 26.0, walls)
	drum.scale = Vector3(rx, 1.0, rz)
	var roof := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.is_hemisphere = true
	sph.radial_segments = 24
	sph.rings = 6
	roof.mesh = sph
	roof.material_override = white
	roof.scale = Vector3(rx * 0.92, 16.0, rz * 0.92)
	roof.position = Vector3(0, 26.0, 0)
	holder.add_child(roof)
	for i in 36:
		var a := i * TAU / 36.0
		var p := Vector3(cos(a) * rx, 0, sin(a) * rz)
		var mast := _cyl(holder, p + Vector3(0, 40.0, 0), 0.6, 28.0, white)
		mast.rotation = Vector3(sin(a) * 0.12, 0, -cos(a) * 0.12)
	_solid_cylinder(holder, Vector3(0, 13.0, 0), maxf(rx, rz) * 0.92, 26.0, Vector3(rx, 1, rz) / maxf(rx, rz))


## Rogers Arena: dark oval with a light top band.
func _arena(n: Node3D, lm: Dictionary) -> void:
	var fp := _local_points(lm.get("footprint", []), n.position)
	if fp.size() < 3:
		return
	# "fit" and "shift": sized and nudged so the oval clears the viaducts either side
	# (tools/build_city.py fit_arena).
	var fit: Array = lm.get("fit", [1.0, 1.0])
	var shift: Array = lm.get("shift", [0.0, 0.0])
	var rad := _radii(fp) * Vector2(fit[0], fit[1])
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	var holder := Node3D.new()
	holder.rotation.y = -atan2(axis.y, axis.x)
	holder.position = Vector3(shift[0], 0.0, shift[1])
	n.add_child(holder)
	var dark := _mat("arena_glass", Color(0.14, 0.18, 0.24), 0.25, 0.4)
	var band := _mat("arena_band", Color(0.85, 0.86, 0.88), 0.6)
	var body := _cyl(holder, Vector3(0, 15.0, 0), 1.0, 30.0, dark)
	body.scale = Vector3(rad.x * 0.95, 1, rad.y * 0.95)
	var top := _cyl(holder, Vector3(0, 32.0, 0), 1.0, 4.0, band)
	top.scale = Vector3(rad.x * 0.97, 1, rad.y * 0.97)
	_solid_cylinder(holder, Vector3(0, 15.0, 0), maxf(rad.x, rad.y) * 0.95, 30.0,
			Vector3(rad.x, 1, rad.y) / maxf(rad.x, rad.y))


## Vancouver House: the tower that's narrow at the bottom and twists out at the top.
func _vancouver_house(n: Node3D, lm: Dictionary) -> void:
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	var holder := Node3D.new()
	holder.rotation.y = -atan2(axis.y, axis.x)
	n.add_child(holder)
	var glass: Material = _m["glass_teal"]
	var floors := 49
	for f in floors:
		var t := float(f) / float(floors - 1)
		var w := lerpf(9.0, 38.0, pow(t, 1.3))
		var slab := _box(holder, Vector3(w * 0.5 - 6.0, 4.0 + f * 3.1, 0), Vector3(w, 3.1, 22.0), glass)
		slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if f % 4 == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box(holder, Vector3(-1.5, 2.0, 0), Vector3(12.0, 4.0, 26.0), _m["concrete"])
	_solid(holder, Vector3(-1.5, 10.0, 0), Vector3(12.0, 20.0, 24.0))


# --- Bridges and streets ---------------------------------------------------------------

## Burrard Bridge's art-deco towers, one pair each side of the central span.
func _burrard_tower(n: Node3D, lm: Dictionary) -> void:
	var d: Array = lm.get("dir", [1, 0])
	var deck: float = lm.get("deck", 16.0)
	var w: float = lm.get("width", 14.0)
	n.rotation.y = -atan2(d[1], d[0])
	var stone := _mat("deco_stone", Color(0.78, 0.74, 0.66), 0.85)
	for side in [-1.0, 1.0]:
		var z: float = side * (w * 0.5 + 1.6)
		_box(n, Vector3(0, deck * 0.5 - 1.0, z), Vector3(5.0, deck + 2.0, 3.0), stone)
		_box(n, Vector3(0, deck + 7.0, z), Vector3(4.0, 14.0, 2.6), stone)
		_box(n, Vector3(0, deck + 15.0, z), Vector3(2.6, 3.0, 1.8), stone)
		_solid(n, Vector3(0, deck + 3.0, z), Vector3(4.0, 10.0, 2.6))
	_box(n, Vector3(0, deck + 12.5, 0), Vector3(3.4, 2.4, w + 6.0), stone)


## Davie Village's rainbow crosswalks at Davie and Bute.
func _rainbow_crosswalk(n: Node3D, lm: Dictionary) -> void:
	var colours := [Color(0.85, 0.1, 0.1), Color(0.95, 0.5, 0.1), Color(0.95, 0.85, 0.1),
			Color(0.15, 0.6, 0.2), Color(0.15, 0.35, 0.8), Color(0.5, 0.2, 0.6)]
	for arm in lm.get("arms", []):
		var dir := Vector2(arm[0], arm[1]).normalized()
		var width: float = arm[2]
		var holder := Node3D.new()
		holder.rotation.y = -atan2(dir.y, dir.x)
		n.add_child(holder)
		for k in colours.size():
			var stripe := _box(holder, Vector3(8.0 + k * 0.6, 0.08, 0), Vector3(0.6, 0.02, width),
					_mat("rainbow_%d" % k, colours[k], 0.6))
			stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# --- Granville strip -------------------------------------------------------------------

## A famous venue's sign: a tall vertical "blade" or a marquee over the sidewalk.
func _venue(n: Node3D, lm: Dictionary) -> void:
	var out := Vector3(lm["out"][0], 0, lm["out"][1])
	var along := Vector3(lm["along"][0], 0, lm["along"][1])
	n.basis = Basis(along, Vector3.UP, along.cross(Vector3.UP))
	# Local axes: x = along the street, z = out over the sidewalk (towards the road).
	if (n.basis.z).dot(out) < 0:
		n.basis = Basis(-along, Vector3.UP, -along.cross(Vector3.UP))
	var text: String = lm.get("text", "CLUB")
	var style: String = lm.get("style", "blade")
	var colour: Color = NEON[absi(hash(text)) % NEON.size()]
	var dark := _mat("sign_dark", Color(0.08, 0.08, 0.1), 0.5)
	match style:
		"marquee":
			_box(n, Vector3(0, 4.4, 1.6), Vector3(11.0, 2.2, 2.8), dark)
			_neon_label(n, text, Vector3(0, 4.4, 3.02), 0.0, colour, 120)
			_bulbs(n, Vector3(0, 4.4, 3.01), 11.0, 2.2)
			_neon_label(n, text, Vector3(5.52, 4.4, 1.6), PI * 0.5, colour, 70)
			_neon_label(n, text, Vector3(-5.52, 4.4, 1.6), -PI * 0.5, colour, 70)
		"blade", "blade_tall":
			var h := 11.0 if style == "blade_tall" else 7.0
			var y0 := 5.0
			_box(n, Vector3(0, y0 + h * 0.5, 1.4), Vector3(0.35, h, 1.6), dark)
			var vertical := "\n".join(text.split(""))
			for side in [-1.0, 1.0]:
				_neon_label(n, vertical, Vector3(side * 0.19, y0 + h * 0.5, 1.4), side * PI * 0.5,
						colour, 200 if style == "blade_tall" else 150)
			_bulbs(n, Vector3(0.19, y0 + h * 0.5, 1.4), 1.6, h, true)
			_bulbs(n, Vector3(-0.19, y0 + h * 0.5, 1.4), 1.6, h, true)
			# Marquee under the blade.
			_box(n, Vector3(0, 4.0, 1.6), Vector3(9.0, 1.2, 2.6), dark)
			_neon_label(n, "TONIGHT", Vector3(0, 4.0, 2.92), 0.0, NEON[(absi(hash(text)) + 2) % NEON.size()], 70)


## Smaller generic neon blade signs that line the strip.
func _neon(n: Node3D, lm: Dictionary) -> void:
	var out := Vector3(lm["out"][0], 0, lm["out"][1])
	var along := Vector3(lm["along"][0], 0, lm["along"][1])
	n.basis = Basis(along, Vector3.UP, along.cross(Vector3.UP))
	if (n.basis.z).dot(out) < 0:
		n.basis = Basis(-along, Vector3.UP, -along.cross(Vector3.UP))
	var text: String = lm.get("text", "BAR")
	var colour: Color = NEON[int(lm.get("colour", 0)) % NEON.size()]
	var h := text.length() * 0.62 + 0.4
	var y: float = lm.get("height", 6.0)
	_box(n, Vector3(0, y, 0.9), Vector3(0.22, h, 0.9), _mat("sign_dark", Color(0.08, 0.08, 0.1), 0.5))
	var vertical := "\n".join(text.split(""))
	for side in [-1.0, 1.0]:
		_neon_label(n, vertical, Vector3(side * 0.12, y, 0.9), side * PI * 0.5, colour, 64)


## An arch over the street announcing the strip.
func _strip_banner(n: Node3D, lm: Dictionary) -> void:
	var rd: Array = lm.get("road_dir", [0, 1])
	var along := Vector3(rd[0], 0, rd[1]).normalized()
	n.basis = Basis(Vector3.UP.cross(along), Vector3.UP, along)
	# Local x now runs across the road.
	var steel := _mat("steel_dark", Color(0.15, 0.15, 0.17), 0.4, 0.6)
	for x in [-10.0, 10.0]:
		_box(n, Vector3(x, 4.0, 0), Vector3(0.5, 8.0, 0.5), steel)
		_solid(n, Vector3(x, 4.0, 0), Vector3(0.6, 8.0, 0.6))
	_box(n, Vector3(0, 8.4, 0), Vector3(21.0, 1.8, 0.5), steel)
	for side in [-1.0, 1.0]:
		var l := _neon_label(n, "GRANVILLE", Vector3(0, 8.4, side * 0.27), 0.0 if side > 0 else PI,
				Color(1.0, 0.25, 0.6), 130)
		l.position.z = side * 0.27
	_bulbs(n, Vector3(0, 8.4, 0.27), 21.0, 1.8)
	_bulbs(n, Vector3(0, 8.4, -0.27), 21.0, 1.8)


# --- Senakw ----------------------------------------------------------------------------

## Senakw (Phase 1): three faceted glass towers with sloped sides, orange slab edges,
## clusters of rounded orange (and some grey) balconies, and Y-shaped "trigon" branches.
## Built from each tower's real footprint, height and floor count.
func _senakw_tower(n: Node3D, lm: Dictionary) -> void:
	var fp: Array = lm.get("footprint", [])
	if fp.size() < 3:
		return
	var h: float = lm.get("height", 80.0)
	var levels := maxi(int(lm.get("levels", roundi(h / 3.0))), 4)
	var floor_h := h / float(levels)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(lm.get("name", "senakw")))
	var centre := Vector2(lm["pos"][0], lm["pos"][1])
	var base := PackedVector2Array()
	for q in fp:
		base.append(Vector2(q[0], q[1]) - centre)
	var oct := _chamfer(base, 3.5)
	var m := oct.size()

	# Three rings (ground, a kink part-way up, roof). Some corners are pulled in at the
	# bottom and others at the top, so the faces slope and fold like the real towers.
	var ring_y := [0.0, h * rng.randf_range(0.35, 0.6), h]
	var rings: Array[PackedVector2Array] = []
	var start_bottom := rng.randi_range(0, m - 1)
	var start_top := (start_bottom + m / 2 + rng.randi_range(-1, 1)) % m
	for r in 3:
		var ring := PackedVector2Array()
		for i in m:
			var pull := 0.0
			if r == 0 and (i - start_bottom + m) % m < 3:
				pull = rng.randf_range(0.12, 0.2)
			elif r == 2 and (i - start_top + m) % m < 4:
				pull = rng.randf_range(0.14, 0.24)
			ring.append(oct[i] * (1.0 - pull))
		rings.append(ring)

	# Glass skin. One long face has the wide orange bands.
	var plain := SurfaceTool.new()
	var band := SurfaceTool.new()
	for st in [plain, band]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var band_edge := _longest_edge(oct)
	var faces := PackedVector3Array()
	var perim := 0.0
	for i in m:
		var j := (i + 1) % m
		var st: SurfaceTool = band if i == band_edge else plain
		for r in 2:
			var y0: float = ring_y[r]
			var y1: float = ring_y[r + 1]
			var a0 := Vector3(rings[r][i].x, y0, rings[r][i].y)
			var b0 := Vector3(rings[r][j].x, y0, rings[r][j].y)
			var a1 := Vector3(rings[r + 1][i].x, y1, rings[r + 1][i].y)
			var b1 := Vector3(rings[r + 1][j].x, y1, rings[r + 1][j].y)
			var out := Vector3(a0.x + b0.x, 0, a0.z + b0.z)
			var uv := func(p: Vector3, along: float) -> Vector2:
				return Vector2((perim + along) / (3.6 * 8.0), -p.y / (floor_h * 8.0))
			var la0 := 0.0
			var lb0 := Vector2(b0.x - a0.x, b0.z - a0.z).length()
			var lb1 := Vector2(b1.x - a1.x, b1.z - a1.z).length()
			_face(st, [a0, b0, b1], [uv.call(a0, la0), uv.call(b0, lb0), uv.call(b1, lb1)], out, faces)
			_face(st, [a0, b1, a1], [uv.call(a0, la0), uv.call(b1, lb1), uv.call(a1, 0.0)], out, faces)
		perim += oct[i].distance_to(oct[j])
	var body := ArrayMesh.new()
	plain.commit(body)
	band.commit(body)
	var mi := MeshInstance3D.new()
	mi.mesh = body
	mi.set_surface_override_material(0, _senakw_glass("senakw"))
	mi.set_surface_override_material(1, _senakw_glass("senakw_band"))
	n.add_child(mi)

	# Roof, with planting like the real rooftops.
	var top: PackedVector2Array = rings[2]
	var roof := SurfaceTool.new()
	roof.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in m:
		var a := Vector3(top[i].x, h, top[i].y)
		var b := Vector3(top[(i + 1) % m].x, h, top[(i + 1) % m].y)
		_face(roof, [Vector3(0, h, 0), a, b], [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], UP, faces)
	var roof_mi := MeshInstance3D.new()
	roof_mi.mesh = roof.commit()
	roof_mi.material_override = _mat("senakw_roof", Color(0.32, 0.33, 0.34), 0.9)
	n.add_child(roof_mi)
	var green := _mat("senakw_green", Color(0.25, 0.42, 0.2), 0.9)
	for k in 5:
		var p := top[rng.randi_range(0, m - 1)] * rng.randf_range(0.2, 0.6)
		_cyl(n, Vector3(p.x, h + 1.2, p.y), rng.randf_range(1.0, 2.0), 2.4, green).cast_shadow = \
				GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box(n, Vector3(0, h + 0.6, 0), Vector3(6.0, 1.2, 6.0), _mat("senakw_roof", Color(0.32, 0.33, 0.34), 0.9))

	# The car crashes into the glass.
	var solid := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	cs.shape = shape
	solid.add_child(cs)
	n.add_child(solid)

	# Balconies: meandering clusters up each face, denser round the corners.
	var xforms: Array[Transform3D] = []
	var colours: Array[Color] = []
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 0.055
	noise.fractal_octaves = 2
	for f in range(3, levels - 1):
		var y := f * floor_h
		var ring := _ring_at(rings, ring_y, y)
		var u := 0.0
		for i in m:
			var a: Vector2 = ring[i]
			var b: Vector2 = ring[(i + 1) % m]
			var length := a.distance_to(b)
			var corner := length < 7.0
			var slots := maxi(int(floor((length - 0.6) / 5.0)), 1 if length > 4.4 else 0)
			for k in slots:
				var t := (k + 0.5) / float(slots)
				# Squashed vertically, so clusters run up the face in streams.
				var v := noise.get_noise_2d(u + t * length, y * 0.45)
				if v > (-0.2 if corner else 0.08):
					var p := a.lerp(b, t)
					xforms.append(_wall_xform(a, b, p, y))
					colours.append(_balcony_colour(rng))
			u += length

	# Trigons: Y-shaped branches holding balconies at their tips.
	var trunk_white := _mat("trigon_white", Color(0.9, 0.9, 0.88), 0.5)
	var trunk_orange := _mat("trigon_orange", Color(0.82, 0.4, 0.2), 0.55)
	for k in 8:
		var f := rng.randi_range(6, levels - 8)
		var y := f * floor_h
		var ring := _ring_at(rings, ring_y, y)
		var i := rng.randi_range(0, m - 1)
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % m]
		if a.distance_to(b) < 14.0:
			continue
		var t := rng.randf_range(0.15, 0.45)
		var flip := 1.0 if rng.randf() < 0.5 else -1.0
		var holder := Node3D.new()
		holder.transform = _wall_xform(a, b, a.lerp(b, t), y)
		n.add_child(holder)
		var mat: StandardMaterial3D = trunk_white if rng.randf() < 0.55 else trunk_orange
		_box(holder, Vector3(flip * 2.5, 0, 0.8), Vector3(5.0, 1.2, 1.6), mat)
		for side in [-1.0, 1.0]:
			var arm := _box(holder, Vector3(flip * 8.0, side * 2.25, 0.8), Vector3(7.8, 1.1, 1.6), mat)
			arm.rotation.z = flip * side * 0.644
			xforms.append(holder.transform * Transform3D(Basis(), Vector3(flip * 11.2, side * 4.5 - 0.35, 0)))
			colours.append(_balcony_colour(rng))

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _balcony_mesh()
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k])
		mm.set_instance_color(k, colours[k])
	var mmi := MultiMeshInstance3D.new()
	# The engine's interpolation blends each instance slot between ticks; slots here get
	# reused for other things, so blending would draw ghosts. Smoothing is done per object.
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(mmi)


func _senakw_glass(tex: String) -> StandardMaterial3D:
	if _own.has(tex):
		return _own[tex]
	var g := StandardMaterial3D.new()
	g.albedo_texture = load("res://textures/%s.png" % tex)
	g.metallic = 0.35
	g.metallic_specular = 0.7
	g.roughness = 0.22
	g.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	g.emission_enabled = true
	g.emission = Color(1, 1, 1)
	# Multiply, not add: only the lit windows in the night map glow.
	g.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	g.emission_texture = load("res://textures/%s_night.png" % tex)
	g.emission_energy_multiplier = 0.0
	_own[tex] = g
	_window_mats.append(g)
	return g


## A rounded "tub" balcony: slab plus solid railing, 4.2 m wide and 1.8 m deep, its back
## at z = 0 against the wall. White, so each instance's colour tints it.
func _balcony_mesh() -> ArrayMesh:
	if _own.has("balcony_mesh"):
		return _own["balcony_mesh"]
	var outline := PackedVector2Array([Vector2(-2.1, 0.0), Vector2(2.1, 0.0)])
	for c in [[Vector2(1.4, 1.1), 0.0], [Vector2(-1.4, 1.1), PI * 0.5]]:
		for k in 4:
			var ang: float = c[1] + k * PI / 6.0
			outline.append(c[0] + Vector2(cos(ang), sin(ang)) * 0.7)
	outline.append(Vector2(-2.1, 1.1))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sink := PackedVector3Array()
	var mid := Vector3(0, 0, 0.9)
	var cnt := outline.size()
	for i in cnt:
		var a := outline[i]
		var b := outline[(i + 1) % cnt]
		for y in [0.0, 0.25]:
			var nrm := UP if y > 0.0 else -UP
			_face(st, [mid + Vector3(0, y, 0), Vector3(a.x, y, a.y), Vector3(b.x, y, b.y)],
					[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], nrm, sink, Color(1, 1, 1))
		if i == 0:
			continue  # the back edge is against the wall
		var out := Vector3((a.x + b.x) * 0.5, 0, (a.y + b.y) * 0.5 - 0.9)
		var shade := Color(0.86, 0.86, 0.86)
		for side in [1.0, -1.0]:
			var inset := 0.0 if side > 0.0 else 0.08
			var ai := Vector3(a.x, 0, a.y) - out.normalized() * inset
			var bi := Vector3(b.x, 0, b.y) - out.normalized() * inset
			var lo := 0.0 if side > 0.0 else 0.25
			_face(st, [ai + UP * lo, bi + UP * lo, bi + UP * 1.2], [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO],
					out * side, sink, shade)
			_face(st, [ai + UP * lo, bi + UP * 1.2, ai + UP * 1.2], [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO],
					out * side, sink, shade)
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.6
	mesh.surface_set_material(0, mat)
	_own["balcony_mesh"] = mesh
	return mesh


func _balcony_colour(rng: RandomNumberGenerator) -> Color:
	if rng.randf() < 0.16:
		var g := rng.randf_range(0.66, 0.76)
		return Color(g, g, g * 0.98)
	return Color(0.84, 0.4, 0.2) * rng.randf_range(0.9, 1.08)


## A transform on a facade: x along the wall (a to b), z out from the building.
func _wall_xform(a: Vector2, b: Vector2, p: Vector2, y: float) -> Transform3D:
	var along := Vector3(b.x - a.x, 0, b.y - a.y).normalized()
	var out := Vector3(-along.z, 0, along.x)
	if out.dot(Vector3(p.x, 0, p.y)) < 0.0:
		out = -out
	var x := UP.cross(out)
	return Transform3D(Basis(x, UP, out), Vector3(p.x, y, p.y) + out * 0.05)


## The tower's outline at height y (between the stored rings).
func _ring_at(rings: Array[PackedVector2Array], ys: Array, y: float) -> PackedVector2Array:
	var r := 0 if y < ys[1] else 1
	var t: float = clampf((y - ys[r]) / (ys[r + 1] - ys[r]), 0.0, 1.0)
	var out := PackedVector2Array()
	for i in rings[r].size():
		out.append(rings[r][i].lerp(rings[r + 1][i], t))
	return out


## Cuts each corner of a polygon, turning a box footprint into an eight-sided one.
func _chamfer(poly: PackedVector2Array, cut: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var cnt := poly.size()
	for i in cnt:
		var v := poly[i]
		var prev := poly[(i - 1 + cnt) % cnt]
		var next := poly[(i + 1) % cnt]
		var c := minf(cut, minf(v.distance_to(prev), v.distance_to(next)) * 0.25)
		out.append(v + (prev - v).normalized() * c)
		out.append(v + (next - v).normalized() * c)
	return out


func _longest_edge(poly: PackedVector2Array) -> int:
	var best := 0
	for i in poly.size():
		if poly[i].distance_to(poly[(i + 1) % poly.size()]) > poly[best].distance_to(poly[(best + 1) % poly.size()]):
			best = i
	return best


## One triangle facing `out` (Godot's front faces wind clockwise), with a flat normal.
## Also appends it to `sink` (for collision).
func _face(st: SurfaceTool, pts: Array, uvs: Array, out: Vector3, sink: PackedVector3Array,
		colour := Color(1, 1, 1)) -> void:
	var a: Vector3 = pts[0]
	var b: Vector3 = pts[1]
	var c: Vector3 = pts[2]
	var ua: Vector2 = uvs[0]
	var ub: Vector2 = uvs[1]
	var uc: Vector2 = uvs[2]
	var nrm := (b - a).cross(c - a)
	if nrm.length_squared() < 1e-8:
		return
	if nrm.dot(out) > 0.0:
		var tmp := b
		b = c
		c = tmp
		var tu := ub
		ub = uc
		uc = tu
		nrm = -nrm
	nrm = -nrm.normalized()
	for k in 3:
		st.set_normal(nrm)
		st.set_color(colour)
		st.set_uv([ua, ub, uc][k])
		st.add_vertex([a, b, c][k])
	sink.append_array(PackedVector3Array([a, b, c]))


# --- UBC --------------------------------------------------------------------------------

const UBC_BLUE := Color(0.0, 0.13, 0.32)
const UBC_GOLD := Color(0.95, 0.68, 0.12)


## Which way a footprint lies: turns a node so its x runs along the longest side.
func _lie_along(n: Node3D, lm: Dictionary) -> void:
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	n.rotation.y = -atan2(axis.y, axis.x)


## Letters on the wall you see from where the city map drops you, `y` metres up.
func _wall_sign(n: Node3D, lm: Dictionary, text: String, y: float, tall: float, colour: Color) -> void:
	var fp := _local_points(lm["footprint"], n.position)
	var view: Array = lm.get("view", {}).get("pos", [n.position.x, n.position.z + 100.0])
	var eye := Vector2(view[0] - n.position.x, view[1] - n.position.z)
	var best := 0.0
	var at := Vector3.ZERO
	var yaw := 0.0
	var wide := UiKit.BOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x * tall / 72.0
	for i in fp.size() - 1:
		var a := fp[i]
		var b := fp[i + 1]
		var mid := (a + b) * 0.5
		var out := (b - a).normalized().rotated(-PI * 0.5)
		if Geometry2D.is_point_in_polygon(mid + out * 0.5, fp):
			out = -out
		var facing := out.dot((eye - mid).normalized())
		var score := minf(a.distance_to(b), wide * 1.3) * facing
		if facing > 0.25 and a.distance_to(b) > wide * 0.8 and score > best:
			best = score
			at = Vector3(mid.x + out.x * 0.15, y, mid.y + out.y * 0.15)
			yaw = atan2(out.x, out.y)
	if best == 0.0:
		return
	var board := _box(n, at + Vector3(sin(yaw), 0, cos(yaw)) * 0.1, Vector3(wide + tall, tall * 1.45, 0.3), _mat("ubc_blue", UBC_BLUE, 0.6))
	board.rotation.y = yaw
	at += Vector3(sin(yaw), 0, cos(yaw)) * 0.3
	var l := _neon_label(n, text, at, yaw, colour, 100)
	l.font = UiKit.BOLD
	l.pixel_size = tall / 72.0
	l.outline_size = 0


## A pond or fountain pool: shallow, so cars drive through it.
func _pond(n: Node3D, lm: Dictionary) -> void:
	var pts := _local_points(lm["footprint"], n.position)
	var idx := Geometry2D.triangulate_polygon(pts)
	if idx.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(0, idx.size(), 3):
		var t := [pts[idx[k]], pts[idx[k + 1]], pts[idx[k + 2]]]
		if (t[1] - t[0]).cross(t[2] - t[0]) < 0.0:
			t.reverse()
		for q: Vector2 in t:
			st.set_normal(Vector3.UP)
			st.add_vertex(Vector3(q.x, 0.035, q.y))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _mat("fountain_water", Color(0.25, 0.5, 0.6), 0.08, 0.2)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 300.0
	n.add_child(mi)


## Ladner Clock Tower: four tall concrete fins round a dark core, a clock on every side.
func _clock_tower(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var h: float = lm.get("height", 37.0)
	var stone := _mat("tower_concrete", Color(0.78, 0.76, 0.72), 0.85)
	var core := _mat("tower_bronze", Color(0.2, 0.17, 0.14), 0.5, 0.4)
	_box(n, Vector3(0, 0.4, 0), Vector3(9.0, 0.8, 9.0), _mat("granite", Color(0.42, 0.38, 0.36), 0.8))
	_box(n, Vector3(0, h * 0.47, 0), Vector3(2.7, h * 0.94, 2.7), core)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(n, Vector3(sx * 1.75, h * 0.5, sz * 1.75), Vector3(1.05, h, 1.05), stone)
	for y in [0.3, 0.55, 0.8]:
		_box(n, Vector3(0, h * y, 0), Vector3(3.2, 0.5, 3.2), stone)
	_box(n, Vector3(0, h * 0.965, 0), Vector3(3.3, 0.6, 3.3), stone)
	var face := _emissive("clockface", Color(0.98, 0.95, 0.85), 0.6)
	var hands := _mat("clock_hands", Color(0.05, 0.05, 0.06), 0.5)
	for i in 4:
		var side := Node3D.new()
		side.rotation.y = i * PI * 0.5
		n.add_child(side)
		var dial := _cyl(side, Vector3(0, h * 0.88, 1.5), 1.2, 0.15, face)
		dial.rotation.x = PI * 0.5
		var hour := _box(side, Vector3(0.2, h * 0.88 + 0.22, 1.6), Vector3(0.13, 0.75, 0.05), hands)
		hour.rotation.z = -0.75
		_box(side, Vector3(0, h * 0.88 + 0.42, 1.6), Vector3(0.09, 0.95, 0.05), hands)
	_solid(n, Vector3(0, h * 0.5, 0), Vector3(5.0, h, 5.0))


## The AMS Nest: a big white roof sailing over timber fins, and its name.
func _ubc_nest(n: Node3D, lm: Dictionary) -> void:
	var holder := Node3D.new()
	n.add_child(holder)
	_lie_along(holder, lm)
	var h: float = lm["height"]
	var r := _radii(_local_points(lm["footprint"], n.position))
	var wood := _mat("nest_wood", Color(0.62, 0.42, 0.24), 0.8)
	_box(holder, Vector3(0, h + 1.5, 0), Vector3(r.x * 0.95, 3.0, r.y * 0.8), wood)
	_box(holder, Vector3(0, h + 3.3, 0), Vector3(r.x * 1.1, 0.6, r.y * 0.95), _m["white"])
	_wall_sign(n, lm, "THE NEST", h - 4.0, 4.0, Color(1.0, 0.95, 0.85))


## Koerner Library: stepped green glass with white fins up the front.
func _koerner_library(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var h: float = lm["height"]
	var r := _radii(_local_points(lm["footprint"], n.position))
	var white: Material = _m["white"]
	_box(n, Vector3(0, h + 0.4, 0), Vector3(r.x * 2.0 + 3.0, 0.7, r.y * 2.0 + 3.0), white)
	_box(n, Vector3(-r.x * 0.25, h + 3.2, 0), Vector3(r.x * 1.1, 5.0, r.y * 1.4), _mat("koerner_glass", Color(0.3, 0.52, 0.5), 0.15, 0.4))
	_box(n, Vector3(-r.x * 0.25, h + 5.9, 0), Vector3(r.x * 1.1 + 2.0, 0.5, r.y * 1.4 + 2.0), white)
	for side in [-1.0, 1.0]:
		for i in 9:
			_box(n, Vector3(lerpf(-r.x, r.x, i / 8.0), h * 0.5, side * (r.y + 0.35)), Vector3(0.35, h, 0.7), white)


## The Barber Learning Centre: the old granite library, with its steep roof, in the middle.
func _barber_centre(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var h: float = lm["height"]
	var stone := _mat("ubc_granite", Color(0.62, 0.59, 0.54), 0.9)
	var glass := _emissive("ubc_window", Color(0.95, 0.85, 0.6), 0.25)
	if not _night_lights.has(glass):
		_night_lights.append(glass)
	var deep: float = _radii(_local_points(lm["footprint"], n.position)).y * 2.0 + 3.0
	_box(n, Vector3(0, h * 0.5 + 3.0, 0), Vector3(26.0, h + 6.0, deep), stone)
	_solid(n, Vector3(0, h * 0.5 + 3.0, 0), Vector3(26.0, h + 6.0, deep))
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(28.0, 10.0, deep + 1.0)
	roof.mesh = prism
	roof.material_override = _m["copper"]
	roof.position = Vector3(0, h + 11.0, 0)
	n.add_child(roof)
	for side in [-1.0, 1.0]:
		for x in [-8.0, 0.0, 8.0]:
			_box(n, Vector3(x, h * 0.62, side * (deep * 0.5 + 0.1)), Vector3(3.6, h * 0.75, 0.3), glass)
		for x in [-12.4, -4.2, 4.2, 12.4]:
			_box(n, Vector3(x, h * 0.5 + 3.5, side * (deep * 0.5 + 0.3)), Vector3(1.3, h + 7.0, 1.0), stone)


## Museum of Anthropology: concrete posts and beams like great cedar houses, each frame
## taller than the last, with glass between; poles outside.
func _moa(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var view: Array = lm.get("view", {}).get("pos", [n.position.x - 100.0, n.position.z])
	if Vector2(view[0] - n.position.x, view[1] - n.position.z).dot(Vector2(-cos(n.rotation.y), sin(n.rotation.y))) < 0.0:
		n.rotation.y += PI  # the tall frames face whoever's arriving
	var concrete := _mat("moa_concrete", Color(0.7, 0.68, 0.64), 0.9)
	var glass := _mat("moa_glass", Color(0.35, 0.5, 0.55), 0.12, 0.4)
	_box(n, Vector3(2.0, 3.2, 0), Vector3(84.0, 6.4, 46.0), concrete)
	_box(n, Vector3(2.0, 6.7, 0), Vector3(87.0, 0.6, 49.0), _m["roof_box"])
	_solid(n, Vector3(2.0, 3.2, 0), Vector3(84.0, 6.4, 46.0))
	var x := -39.0
	for i in 6:
		var h := 7.0 + i * 1.75
		var w := 22.0 + i * 4.0
		for z in [-w * 0.5, w * 0.5]:
			_box(n, Vector3(x, h * 0.5, z), Vector3(1.3, h, 2.6), concrete)
		_box(n, Vector3(x, h + 1.0, 0), Vector3(2.4, 2.2, w + 5.0), concrete)
		_box(n, Vector3(x - 2.6, h * 0.5, 0), Vector3(3.8, h * 0.96, w - 3.0), glass)
		_solid(n, Vector3(x - 1.0, h * 0.5, 0), Vector3(5.5, h, w))
		x -= 5.6
	var rng := RandomNumberGenerator.new()
	rng.seed = 1949
	for i in 5:
		_pole(n, Vector3(x - 10.0 - (i % 2) * 7.0, 0, (i - 2) * 9.0), rng.randf_range(8.0, 13.0), rng)


## One carved pole.
func _pole(n: Node3D, at: Vector3, h: float, rng: RandomNumberGenerator) -> void:
	var colours := [Color(0.65, 0.12, 0.08), Color(0.08, 0.08, 0.08), Color(0.1, 0.45, 0.45), Color(0.85, 0.7, 0.3),
			Color(0.45, 0.32, 0.2), Color(0.95, 0.95, 0.9)]
	var y := 0.0
	while y < h:
		var seg := rng.randf_range(1.2, 2.2)
		var k := rng.randi() % colours.size()
		_cyl(n, at + Vector3(0, y + seg * 0.5, 0), rng.randf_range(0.42, 0.6), seg, _mat("totem_%d" % k, colours[k], 0.8))
		y += seg
	_solid(n, at + Vector3(0, h * 0.5, 0), Vector3(1.2, h, 1.2))


## The Chan Centre: a great drum wrapped in grey zinc, among trees.
func _chan_centre(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var h: float = lm["height"]
	var zinc := _mat("chan_zinc", Color(0.42, 0.45, 0.48), 0.45, 0.5)
	var seam := _mat("chan_seam", Color(0.33, 0.36, 0.39), 0.5, 0.5)
	var glass := _mat("moa_glass", Color(0.35, 0.5, 0.55), 0.12, 0.4)
	_cyl(n, Vector3(0, h * 0.5, 0), 20.0, h, zinc)
	for y in [0.33, 0.66]:
		_cyl(n, Vector3(0, h * y, 0), 20.1, 0.35, seam)
	_cyl(n, Vector3(0, h + 0.3, 0), 20.5, 0.6, seam)
	_cyl(n, Vector3(0, h + 2.4, 0), 8.0, 4.2, zinc)
	_box(n, Vector3(24.0, 4.0, 0), Vector3(24.0, 8.0, 26.0), glass)
	_box(n, Vector3(24.0, 8.3, 0), Vector3(27.0, 0.6, 29.0), zinc)
	_box(n, Vector3(-24.0, 5.0, 0), Vector3(18.0, 10.0, 24.0), _m["roof_box"])
	_solid_cylinder(n, Vector3(0, h * 0.5, 0), 20.0, h, Vector3.ONE)
	_solid(n, Vector3(24.0, 4.0, 0), Vector3(24.0, 8.0, 26.0))
	_solid(n, Vector3(-24.0, 5.0, 0), Vector3(18.0, 10.0, 24.0))


func _ubc_cs(n: Node3D, lm: Dictionary) -> void:
	_wall_sign(n, lm, "COMPUTER SCIENCE", float(lm["height"]) - 2.4, 2.6, Color(1.0, 0.97, 0.88))


func _memorial_gym(n: Node3D, lm: Dictionary) -> void:
	_wall_sign(n, lm, "WAR MEMORIAL GYM", float(lm["height"]) - 2.6, 2.4, UBC_GOLD)


## The Thunderbirds' arena: a blue and gold band, and a curved roof.
func _thunderbird_arena(n: Node3D, lm: Dictionary) -> void:
	_wall_sign(n, lm, "THUNDERBIRD ARENA", float(lm["height"]) - 2.8, 2.4, UBC_GOLD)
	var holder := Node3D.new()
	n.add_child(holder)
	_lie_along(holder, lm)
	var h: float = lm["height"]
	var blue := _mat("ubc_blue", UBC_BLUE, 0.6)
	_box(holder, Vector3(0, h + 1.0, 0), Vector3(82.0, 2.0, 52.0), blue)
	_box(holder, Vector3(0, h + 2.6, 0), Vector3(82.0, 1.4, 34.0), _m["white"])
	_box(holder, Vector3(0, h + 3.7, 0), Vector3(82.0, 0.9, 16.0), _m["white"])


## The Engineers' cairn: a white wedge of concrete with a red E on every side.
func _engineering_cairn(n: Node3D, _lm: Dictionary) -> void:
	var white := _mat("cairn_white", Color(0.93, 0.93, 0.9), 0.85)
	var body := _cone(n, Vector3(0, 1.5, 0), 1.75, 3.0, 4, white)
	(body.mesh as CylinderMesh).top_radius = 1.05
	body.rotation.y = PI * 0.25
	for i in 4:
		var side := Node3D.new()
		side.rotation.y = i * PI * 0.5
		n.add_child(side)
		var l := Label3D.new()
		l.text = "E"
		l.font = UiKit.BOLD
		l.font_size = 200
		l.pixel_size = 0.0105
		l.modulate = Color(0.85, 0.05, 0.05)
		l.outline_size = 0
		l.double_sided = false
		l.position = Vector3(0, 1.45, 1.06)
		l.rotation.x = -0.165
		l.visibility_range_end = 300.0
		side.add_child(l)
	_solid(n, Vector3(0, 1.5, 0), Vector3(2.2, 3.0, 2.2))


func _reconciliation_pole(n: Node3D, _lm: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2017
	_box(n, Vector3(0, 0.25, 0), Vector3(3.4, 0.5, 3.4), _mat("granite", Color(0.42, 0.38, 0.36), 0.8))
	_pole(n, Vector3.ZERO, 17.0, rng)


## Martha Piper Plaza: a round pool with jets, in the middle of the crossing.
func _piper_fountain(n: Node3D, _lm: Dictionary) -> void:
	var stone := _mat("ubc_granite", Color(0.62, 0.59, 0.54), 0.9)
	var water := _mat("fountain_water", Color(0.25, 0.5, 0.6), 0.08, 0.2)
	_cyl(n, Vector3(0, 0.3, 0), 8.6, 0.6, stone)
	_cyl(n, Vector3(0, 0.34, 0), 7.9, 0.6, water)
	_solid_cylinder(n, Vector3(0, 0.3, 0), 8.6, 0.6, Vector3.ONE)
	var drop := SphereMesh.new()
	drop.radius = 0.12
	drop.height = 0.24
	drop.radial_segments = 4
	drop.rings = 2
	var wm := StandardMaterial3D.new()
	wm.albedo_color = Color(0.85, 0.95, 1.0, 0.7)
	wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop.material = wm
	for i in 5:
		var jet := CPUParticles3D.new()
		var a := i * TAU / 4.0
		jet.position = Vector3(0, 0.6, 0) if i == 4 else Vector3(cos(a) * 4.6, 0.6, sin(a) * 4.6)
		jet.amount = 22
		jet.lifetime = 1.4 if i == 4 else 1.0
		jet.direction = Vector3.UP
		jet.spread = 5.0
		jet.initial_velocity_min = 6.6 if i == 4 else 4.6
		jet.initial_velocity_max = 7.4 if i == 4 else 5.2
		jet.gravity = Vector3(0, -9.8, 0)
		jet.mesh = drop
		jet.visibility_range_end = 220.0
		n.add_child(jet)


## The Rose Garden: beds of roses in rows, and the tall flagpole looking out to sea.
func _rose_garden(n: Node3D, lm: Dictionary) -> void:
	_lie_along(n, lm)
	var hedge := _mat("rose_leaves", Color(0.12, 0.3, 0.12), 0.95)
	var colours := [Color(0.85, 0.1, 0.18), Color(0.98, 0.6, 0.7), Color(0.98, 0.9, 0.85), Color(0.98, 0.78, 0.2)]
	for x in [-13.0, -4.5, 4.5, 13.0]:
		for z in [-7.0, 0.0, 7.0]:
			_box(n, Vector3(x, 0.35, z), Vector3(6.0, 0.7, 3.6), hedge)
			var k := posmod(int(x) + int(z), colours.size())
			var bloom := _mat("rose_%d" % k, colours[k], 0.8)
			for i in 5:
				_box(n, Vector3(x - 2.4 + i * 1.2, 0.8, z + (-0.9 if i % 2 else 0.9)), Vector3(0.5, 0.35, 0.5), bloom)
	var pole := _mat("flagpole", Color(0.92, 0.92, 0.92), 0.4)
	_cyl(n, Vector3(0, 11.0, -13.0), 0.16, 22.0, pole)
	var red := _mat("flag_red", Color(0.85, 0.08, 0.1), 0.7)
	for part in [[1.0, red], [3.0, _m["white"]], [5.0, red]]:
		_box(n, Vector3(float(part[0]) - 0.0, 20.2, -13.0), Vector3(1.0 if part[1] == red else 2.6, 3.0, 0.06), part[1])
	var leaf := _box(n, Vector3(3.0, 20.2, -13.0), Vector3(1.1, 1.1, 0.1), red)
	leaf.rotation.z = PI * 0.25
	_solid(n, Vector3(0, 3.0, -13.0), Vector3(0.5, 6.0, 0.5))


## Nitobe Memorial Garden: a pond, an arched bridge, a stone lantern and cherry blossom.
func _nitobe_garden(n: Node3D, _lm: Dictionary) -> void:
	var water := _mat("fountain_water", Color(0.25, 0.5, 0.6), 0.08, 0.2)
	_cyl(n, Vector3(0, 0.03, 0), 13.0, 0.08, water)
	_cyl(n, Vector3(12.0, 0.03, 9.0), 9.0, 0.07, water)
	var wood := _mat("garden_bridge", Color(0.55, 0.2, 0.12), 0.8)
	for i in 9:
		var a := (i - 4) / 4.0
		var plank := _box(n, Vector3(a * 7.0, 0.5 + (1.0 - a * a) * 1.5, -2.0), Vector3(1.9, 0.18, 2.6), wood)
		plank.rotation.z = -a * 0.42
		for z in [-3.2, -0.8]:
			_box(n, Vector3(a * 7.0, 1.2 + (1.0 - a * a) * 1.5, z), Vector3(0.14, 1.2, 0.14), wood)
	var stone := _mat("ubc_granite", Color(0.62, 0.59, 0.54), 0.9)
	var at := Vector3(-15.0, 0, 6.0)
	_box(n, at + Vector3(0, 0.25, 0), Vector3(1.3, 0.5, 1.3), stone)
	_cyl(n, at + Vector3(0, 1.1, 0), 0.25, 1.3, stone)
	_box(n, at + Vector3(0, 2.0, 0), Vector3(0.9, 0.7, 0.9), _emissive("ubc_window", Color(0.95, 0.85, 0.6), 0.25))
	_cone(n, at + Vector3(0, 2.7, 0), 1.0, 0.7, 4, stone)
	_solid(n, at + Vector3(0, 1.4, 0), Vector3(1.2, 2.8, 1.2))
	var bark := _mat("cherry_bark", Color(0.25, 0.17, 0.14), 0.9)
	for p in [Vector2(-9, -15), Vector2(6, -17), Vector2(20, -6), Vector2(-20, -5), Vector2(-7, 17), Vector2(24, 18)]:
		_cyl(n, Vector3(p.x, 1.5, p.y), 0.2, 3.0, bark)
		for k in 3:
			var ball := MeshInstance3D.new()
			var s := SphereMesh.new()
			s.radius = 1.9 - k * 0.3
			s.height = s.radius * 1.7
			s.radial_segments = 9
			s.rings = 5
			ball.mesh = s
			ball.material_override = _mat("cherry_%d" % k, Color(0.98, 0.72 + k * 0.05, 0.82), 0.95)
			ball.position = Vector3(p.x + (k - 1) * 1.2, 3.8 + k * 0.6, p.y + (k % 2) * 1.0)
			n.add_child(ball)
		_solid(n, Vector3(p.x, 1.5, p.y), Vector3(0.5, 3.0, 0.5))


## The way in, on University Boulevard: the name on a low stone wall, and blue and gold banners.
func _ubc_gate(n: Node3D, lm: Dictionary) -> void:
	var d := Vector2(lm["road_dir"][0], lm["road_dir"][1])
	n.rotation.y = -atan2(d.y, d.x) + deg_to_rad(62.0)  # turned to face whoever's driving in
	var stone := _mat("ubc_granite", Color(0.62, 0.59, 0.54), 0.9)
	_box(n, Vector3(0, 1.1, 0), Vector3(13.0, 2.2, 1.0), stone)
	_box(n, Vector3(0, 2.3, 0), Vector3(13.6, 0.25, 1.4), _m["white"])
	var blue := _mat("ubc_blue", UBC_BLUE, 0.6)
	var gold := _mat("ubc_gold", UBC_GOLD, 0.6)
	for side in [-1.0, 1.0]:
		var l := _neon_label(n, "THE UNIVERSITY OF BRITISH COLUMBIA", Vector3(0, 1.15, side * 0.56), 0.0 if side > 0.0 else PI,
				Color(1.0, 0.97, 0.88), 64)
		l.font = UiKit.BOLD
		l.pixel_size = 0.0135
		l.outline_size = 0
		_cyl(n, Vector3(side * 7.8, 3.6, 0), 0.12, 7.2, _mat("flagpole", Color(0.92, 0.92, 0.92), 0.4))
		_box(n, Vector3(side * 7.8 + 0.85, 5.3, 0), Vector3(1.4, 3.2, 0.06), blue)
		_box(n, Vector3(side * 7.8 + 0.85, 3.5, 0), Vector3(1.4, 0.45, 0.07), gold)
	_solid(n, Vector3(0, 1.2, 0), Vector3(13.0, 2.4, 1.0))


# --- Helpers -----------------------------------------------------------------------------

func _neon_label(parent: Node3D, text: String, pos: Vector3, yaw: float, colour: Color,
		size: int) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.01
	l.outline_size = maxi(6, size / 10)
	l.outline_modulate = Color(colour.r * 0.3, colour.g * 0.3, colour.b * 0.3, 1.0)
	l.modulate = colour
	l.shaded = false
	l.double_sided = false
	l.line_spacing = -size * 0.25
	l.position = pos
	l.rotation.y = yaw
	l.visibility_range_end = 600.0
	parent.add_child(l)
	_neon_signs.append([l, colour])
	return l


## A frame of bright bulbs around a sign.
func _bulbs(parent: Node3D, centre: Vector3, w: float, h: float, side_on := false) -> void:
	var bulb := _mat("bulbs", Color(1.0, 0.95, 0.75), 0.4)
	if not _night_lights.has(bulb):
		bulb.emission_enabled = true
		bulb.emission = Color(1.0, 0.9, 0.6)
		_night_lights.append(bulb)
	var t := 0.12
	if side_on:
		for y in [-h * 0.5, h * 0.5]:
			_box(parent, centre + Vector3(0, y, 0), Vector3(t, t, w), bulb)
		for z in [-w * 0.5, w * 0.5]:
			_box(parent, centre + Vector3(0, 0, z), Vector3(t, h, t), bulb)
	else:
		for y in [-h * 0.5, h * 0.5]:
			_box(parent, centre + Vector3(0, y, 0), Vector3(w, t, t), bulb)
		for x in [-w * 0.5, w * 0.5]:
			_box(parent, centre + Vector3(x, 0, 0), Vector3(t, h, t), bulb)

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	mi.mesh = b
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _cyl(parent: Node3D, pos: Vector3, r: float, h: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	c.radial_segments = 20
	c.rings = 1
	mi.mesh = c
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _cone(parent: Node3D, pos: Vector3, r: float, h: float, sides: int, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.0
	c.bottom_radius = r
	c.height = h
	c.radial_segments = sides
	c.rings = 1
	mi.mesh = c
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


## Invisible box collider so the car crashes into the landmark.
func _solid(parent: Node3D, pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	body.position = pos
	body.add_child(cs)
	parent.add_child(body)


## Collider for an oval building: a convex prism (Jolt can't squash cylinders).
func _solid_cylinder(parent: Node3D, pos: Vector3, r: float, h: float, squash: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	var pts := PackedVector3Array()
	for i in 24:
		var a := i * TAU / 24.0
		var x := cos(a) * r * squash.x
		var z := sin(a) * r * squash.z
		pts.append(Vector3(x, -h * 0.5, z))
		pts.append(Vector3(x, h * 0.5, z))
	shape.points = pts
	cs.shape = shape
	body.position = pos
	body.add_child(cs)
	parent.add_child(body)


func _mat(key: String, c: Color, rough: float, metal := 0.0) -> StandardMaterial3D:
	if _own.has(key):
		return _own[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	_own[key] = m
	return m


func _emissive(key: String, c: Color, energy: float) -> StandardMaterial3D:
	var m := _mat(key, c, 0.5)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


## Footprint points relative to the landmark's position, as Vector2 (x, z).
func _local_points(fp: Array, origin: Vector3) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in fp:
		out.append(Vector2(p[0] - origin.x, p[1] - origin.z))
	return out


## Direction of the footprint's longest side, as a unit Vector2 in (x, z).
func _long_axis(fp: Array, fallback: Vector2) -> Vector2:
	var best := fallback
	var best_len := 0.0
	for i in fp.size() - 1:
		var a := Vector2(fp[i][0], fp[i][1])
		var b := Vector2(fp[i + 1][0], fp[i + 1][1])
		if a.distance_to(b) > best_len:
			best_len = a.distance_to(b)
			best = (b - a).normalized()
	return best


## Half-sizes of the footprint along its long axis (x) and across it (y).
func _radii(fp: PackedVector2Array) -> Vector2:
	var pts: Array = []
	for p in fp:
		pts.append([p.x, p.y])
	var axis := _long_axis(pts, Vector2(1, 0))
	var across := Vector2(-axis.y, axis.x)
	var r := Vector2.ZERO
	for p in fp:
		r.x = maxf(r.x, absf(p.dot(axis)))
		r.y = maxf(r.y, absf(p.dot(across)))
	return r


## Faceted sphere (icosahedron subdivided), for Science World's geodesic look.
func _geodesic(radius: float, subdiv: int) -> ArrayMesh:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var verts := [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	var faces := [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4],
		[11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8],
		[3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]
	var tris: Array = []
	for f in faces:
		tris.append([verts[f[0]].normalized(), verts[f[1]].normalized(), verts[f[2]].normalized()])
	for _s in subdiv:
		var next: Array = []
		for tr in tris:
			var a: Vector3 = tr[0]
			var b: Vector3 = tr[1]
			var c: Vector3 = tr[2]
			var ab := ((a + b) * 0.5).normalized()
			var bc := ((b + c) * 0.5).normalized()
			var ca := ((c + a) * 0.5).normalized()
			next.append_array([[a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]])
		tris = next
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for tr in tris:
		var a: Vector3 = tr[0] * radius
		var b: Vector3 = tr[1] * radius
		var c: Vector3 = tr[2] * radius
		var nrm := (b - a).cross(c - a).normalized()
		if nrm.dot(a) < 0:
			nrm = -nrm
		# Godot's front faces are clockwise.
		for v in [a, c, b]:
			st.set_normal(nrm)
			st.add_vertex(v)
	return st.commit()
