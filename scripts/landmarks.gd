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
	var rad := _radii(fp)
	var axis := _long_axis(lm.get("footprint", []), Vector2(1, 0))
	var holder := Node3D.new()
	holder.rotation.y = -atan2(axis.y, axis.x)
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

## Senakw's towers come from the map; add a glowing crown and the name sign at the base.
func _senakw_tower(n: Node3D, lm: Dictionary) -> void:
	var h: float = lm.get("height", 80.0)
	var glow := _mat("senakw_crown", Color(0.85, 0.92, 1.0), 0.4)
	if not _night_lights.has(glow):
		glow.emission_enabled = true
		glow.emission = Color(0.75, 0.88, 1.0)
		glow.emission_energy_multiplier = 0.4
		_night_lights.append(glow)
	_cyl(n, Vector3(0, h + 1.5, 0), 6.0, 3.0, glow)
	if _own.has("senakw_sign"):
		return
	_own["senakw_sign"] = true
	var l := _neon_label(n, "SENAKW", Vector3(0, h + 8.0, 0), 0.0, Color(0.85, 0.95, 1.0), 900)
	l.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y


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
