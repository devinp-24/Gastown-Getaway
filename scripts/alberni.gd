class_name Alberni
extends RefCounted
## Two buildings on Alberni Street, done properly: the sandstone shops at 1028, with the long
## glass canopy, and the two-storey granite front at 1132, with the big stair up to the
## dumpling restaurant and its lanterns in the windows. Worked out from photos.
##
## The city map keeps its plain buildings: these are fronts that stand a little way out from
## their walls, so nothing in map/ changes and neither do the races. The names on the signs are
## the game's own, like every other business in it: SIGNS is the place to change them.
##
## Coordinates: x along the wall, left to right as you look at it, z out towards the street.

const SIGNS := {
	"streetwear": "SIDE STREET", "boutique": "BUTE & THURLOW", "lobby": "1028",
	"dumplings": "BAMBOO BASKET", "dumplings_small": "DUMPLINGS  +  NOODLES", "hotel": "THE LANTERN HOUSE",
	"bakery": "LA BAGUETTERIE", "tea": "OOLONG ROOM", "eggs": "SUNNY SIDE",
}
## The two walls in the map: left end, right end.
const SHOPS := [Vector2(302.0, 522.8), Vector2(273.2, 493.6)]
const TABLE := [Vector2(141.3, 365.2), Vector2(104.7, 330.6)]
const REACH := 420.0
const NEAR := 150.0

const SAND := Color(0.76, 0.65, 0.5)
const CREAM := Color(0.86, 0.79, 0.64)
const BLACK := Color(0.055, 0.055, 0.065)
const STEEL := Color(0.62, 0.64, 0.66)
const SILVER := Color(0.55, 0.55, 0.59)
const NAVY := Color(0.09, 0.08, 0.27)
const OAK := Color(0.72, 0.53, 0.34)
const JADE := Color(0.02, 0.3, 0.16)

const AL := Vector2(1, 0)
const OUT := Vector2(0, 1)
const O := Vector2.ZERO


## What the map needs to know about them (see `landmarks` in map/vancouver.json).
static func places() -> Array:
	var out: Array = []
	# [key, wall, where you stand and what you look at when you travel here: metres along, out, up]
	for p: Array in [["alberni_shops", SHOPS, Vector2(-9.0, 6.2), Vector3(10.0, 0.0, 4.0)], ["alberni_table", TABLE, Vector2(-7.0, 7.6), Vector3(14.0, 0.0, 4.0)]]:
		var a: Vector2 = p[1][0]
		var b: Vector2 = p[1][1]
		var al := (b - a).normalized()
		var fwd := Vector2(-al.y, al.x)
		var stand: Vector2 = a + al * p[2].x + fwd * p[2].y
		var aim: Vector2 = a + al * p[3].x + fwd * p[3].y
		out.append({"key": p[0], "name": p[0], "pos": [a.x, a.y], "footprint": [[a.x, a.y], [b.x, b.y], [b.x - fwd.x, b.y - fwd.y]], "height": 9.0,
				"view": {"pos": [stand.x, stand.y], "heading": atan2(stand.x - aim.x, stand.y - aim.y), "aim": [aim.x, p[3].z, aim.y], "radius": 12.0, "deck": 0.0}})
	return out


static func _frame(n: Node3D, wall: Array) -> float:
	var al: Vector2 = (wall[1] - wall[0]).normalized()
	n.position = Vector3(wall[0].x, 0.0, wall[0].y)
	n.rotation.y = -al.angle()
	return (wall[0] as Vector2).distance_to(wall[1])


static func _materials(land: Node) -> void:
	Campus.make_materials(land)
	if Campus._mats.has("show"):
		return
	# What's in a shop window is lit from inside, day and night.
	var show := StandardMaterial3D.new()
	show.vertex_color_use_as_albedo = true
	show.vertex_color_is_srgb = true
	show.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	Campus._mats["show"] = show
	var clear := StandardMaterial3D.new()
	clear.albedo_color = Color(0.75, 0.9, 0.92, 0.16)
	clear.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	clear.metallic_specular = 0.8
	clear.roughness = 0.08
	clear.cull_mode = BaseMaterial3D.CULL_DISABLED
	Campus._mats["clear"] = clear
	var stone := StandardMaterial3D.new()  # polished granite
	stone.vertex_color_use_as_albedo = true
	stone.vertex_color_is_srgb = true
	stone.roughness = 0.12
	stone.metallic_specular = 0.75
	stone.albedo_texture = Campus._panel_texture(Vector2i(48, 48), 0.6)
	stone.uv1_scale = Vector3(1.0 / 0.9, 1.0 / 0.9, 1.0)
	stone.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	Campus._mats["granite"] = stone


static func _b(k: Campus.Kit, mat: String, x0: float, x1: float, z0: float, z1: float, y0: float, y1: float, colour: Color) -> void:
	Campus._block(k, mat, O, AL, OUT, Vector2(x0, x1), Vector2(z0, z1), Vector2(y0, y1), colour)


## A shop window: a lit room as deep as the front stands out, glass across it, and its frame.
## `posts`: where the uprights are, in metres from the left.
static func _room(k: Campus.Kit, near: Campus.Kit, x0: float, x1: float, y0: float, y1: float, deep: float, wall: Color, posts: Array, frame: Color, floor_colour := Color(0.42, 0.41, 0.4)) -> void:
	var back := 0.06
	var front := deep - 0.1
	k.wall("show", Vector2(x0, back), Vector2(x1, back), y0, y1, OUT, wall)
	k.wall("show", Vector2(x0, back), Vector2(x0, front), y0, y1, AL, wall.darkened(0.25))
	k.wall("show", Vector2(x1, back), Vector2(x1, front), y0, y1, -AL, wall.darkened(0.25))
	k.quad("show", Vector3(x0, y0, back), Vector3(x1, y0, back), Vector3(x1, y0, front), Vector3(x0, y0, front), Vector3.UP, floor_colour)
	k.quad("show", Vector3(x0, y1, back), Vector3(x1, y1, back), Vector3(x1, y1, front), Vector3(x0, y1, front), Vector3.DOWN, Color(0.86, 0.84, 0.8))
	near.quad("clear", Vector3(x0, y0, front), Vector3(x1, y0, front), Vector3(x1, y1, front), Vector3(x0, y1, front), Vector3.BACK, Color.WHITE)
	for p: float in posts:
		k.box("plain", Vector3(x0 + p, (y0 + y1) * 0.5, front), Vector3(0.08, y1 - y0, 0.1), frame)
	for y: float in [y0 + 0.05, y1 - 0.05]:
		k.box("plain", Vector3((x0 + x1) * 0.5, y, front), Vector3(x1 - x0, 0.1, 0.1), frame)
	# Spotlights along the ceiling.
	var n := int((x1 - x0) / 0.8)
	for i in n:
		near.box("show", Vector3(lerpf(x0, x1, (i + 0.5) / n), y1 - 0.04, front - 0.18), Vector3(0.1, 0.06, 0.1), Color(1, 0.98, 0.9))


## Something to wear, laid flat against the wall: a T-shirt, or a hoodie with its hood.
static func _top(near: Campus.Kit, at: Vector3, colour: Color, hood := false) -> void:
	near.box("show", at, Vector3(0.36, 0.52, 0.05), colour)
	for s: float in [-1.0, 1.0]:
		var long := 0.44 if hood else 0.2
		near.box("show", at + Vector3(s * 0.24, 0.24 - long * 0.42, 0), Vector3(0.15, long, 0.05), colour.darkened(0.1), Basis(Vector3.BACK, s * 0.35))
	if hood:
		near.box("show", at + Vector3(0, 0.31, 0.0), Vector3(0.22, 0.16, 0.07), colour.darkened(0.16))
		near.box("show", at + Vector3(0, -0.12, 0.03), Vector3(0.24, 0.14, 0.03), colour.darkened(0.12))
	else:
		near.box("show", at + Vector3(0, 0.05, 0.03), Vector3(0.14, 0.14, 0.02), colour.lightened(0.45) if colour.v < 0.6 else colour.darkened(0.5))


static func _shoe(near: Campus.Kit, at: Vector3, colour: Color, sole := Color(0.95, 0.95, 0.93)) -> void:
	near.box("show", at + Vector3(0, 0.025, 0), Vector3(0.3, 0.05, 0.11), sole)
	near.box("show", at + Vector3(0.04, 0.08, 0), Vector3(0.2, 0.07, 0.1), colour)
	near.box("show", at + Vector3(0.09, 0.14, 0), Vector3(0.11, 0.09, 0.09), colour.darkened(0.12))
	near.box("show", at + Vector3(0.0, 0.09, 0.055), Vector3(0.12, 0.03, 0.01), sole)


## A mannequin in a jacket.
static func _figure(near: Campus.Kit, at: Vector3, coat: Color, legs: Color) -> void:
	var skin := Color(0.84, 0.82, 0.79)
	near.box("show", at + Vector3(-0.09, 0.42, 0), Vector3(0.14, 0.84, 0.16), legs)
	near.box("show", at + Vector3(0.09, 0.42, 0), Vector3(0.14, 0.84, 0.16), legs)
	near.tube("show", at + Vector3(0, 0.78, 0), 0.2, 0.62, coat, 8, 0.24)
	for s: float in [-1.0, 1.0]:
		near.box("show", at + Vector3(s * 0.28, 1.08, 0.02), Vector3(0.12, 0.6, 0.14), coat.darkened(0.1), Basis(Vector3.BACK, s * 0.12))
	near.tube("show", at + Vector3(0, 1.4, 0), 0.06, 0.1, skin, 6)
	near.tube("show", at + Vector3(0, 1.48, 0), 0.08, 0.12, skin, 8, 0.11, false)
	near.tube("show", at + Vector3(0, 1.6, 0), 0.11, 0.12, skin, 8, 0.05)


## The glass canopy: tinted panes on steel arms, sloping up and out from the wall.
static func _canopy(k: Campus.Kit, near: Campus.Kit, x0: float, x1: float, z0: float, deep: float, y: float, rise: float, step: float) -> void:
	var n := maxi(roundi((x1 - x0) / step), 1)
	near.quad("clear", Vector3(x0, y + 0.1, z0), Vector3(x1, y + 0.1, z0), Vector3(x1, y + 0.1 + rise, z0 + deep), Vector3(x0, y + 0.1 + rise, z0 + deep), Vector3.UP, Color.WHITE)
	for i in n + 1:
		var x := lerpf(x0 + 0.06, x1 - 0.06, float(i) / n)
		k.bar("plain", Vector3(x, y, z0), Vector3(x, y + rise, z0 + deep), 0.11, STEEL)
	for t: float in [0.35, 0.7]:
		near.bar("plain", Vector3(x0, y + rise * t + 0.06, z0 + deep * t), Vector3(x1, y + rise * t + 0.06, z0 + deep * t), 0.05, STEEL)
	k.bar("plain", Vector3(x0, y + rise, z0 + deep), Vector3(x1, y + rise, z0 + deep), 0.14, STEEL.lightened(0.1))


# --- 1028: the shops ------------------------------------------------------------------------------

static func shops(n: Node3D, land: Node) -> void:
	_materials(land)
	var l := _frame(n, SHOPS)
	var k := Campus.Kit.new()
	k.rng.seed = 1028
	var near := Campus.Kit.new()
	var d := 0.75
	var tall := 10.6

	# The wall over the shops: sandstone in big blocks, a string course, tall windows upstairs.
	for part: Array in [[0.0, 13.4], [29.0, l]]:
		var x0: float = part[0]
		var x1: float = part[1]
		k.wall("panel", Vector2(x0, d), Vector2(x1, d), 4.6, 5.9, OUT, SAND)
		var c := 3
		for i in c:
			var a := Vector2(lerpf(x0, x1, float(i) / c), d)
			var b := Vector2(lerpf(x0, x1, (i + 1.0) / c), d)
			var w := a.distance_to(b)
			k.window("panel", a, b, 5.9, tall - 0.9, OUT, SAND, Rect2(w * 0.5 - 1.25, 0.4, 2.5, 2.7), Color(0.3, 0.44, 0.5), 0.25, x0 + w * i, 0.55)
			for m: float in [-0.42, 0.42]:
				near.box("plain", Vector3((a.x + b.x) * 0.5 + m, 7.65, d - 0.2), Vector3(0.06, 2.7, 0.06), DARK_FRAME)
			near.box("plain", Vector3((a.x + b.x) * 0.5, 8.3, d - 0.2), Vector3(2.5, 0.06, 0.06), DARK_FRAME)
		_b(k, "plain", x0, x1, 0.0, d + 0.25, tall - 0.9, tall - 0.55, SAND.lightened(0.12))
		_b(k, "plain", x0, x1, 0.0, d + 0.1, tall - 0.55, tall, SAND)
		_b(k, "plain", x0, x1, d, d + 0.08, 5.75, 5.95, SAND.lightened(0.12))
		near.bar("plain", Vector3(x0, tall + 1.0, d - 0.1), Vector3(x1, tall + 1.0, d - 0.1), 0.06, STEEL)
		for i in int((x1 - x0) / 1.6) + 1:
			near.bar("plain", Vector3(x0 + i * 1.6, tall, d - 0.1), Vector3(x0 + i * 1.6, tall + 1.0, d - 0.1), 0.05, STEEL)
	k.wall("plain", Vector2(0, 0), Vector2(0, d), 0.0, tall, -AL, SAND.darkened(0.1))
	k.wall("plain", Vector2(l, 0), Vector2(l, d), 0.0, tall, AL, SAND.darkened(0.1))
	Campus._stop_block(k, O, AL, OUT, Vector2(0.0, l), Vector2(0.0, d), Vector2(0.0, 5.0))

	_streetwear(k, near, d)
	letters_on(n, SIGNS["streetwear"], Vector3(6.55, 5.25, d + 0.06), 0.72, Color(0.98, 0.98, 0.96))

	# The bay in the middle: a slow curve of dark grey metal over a black shopfront, blue awnings.
	var x0 := 13.4
	var x1 := 29.0
	var out := func(x: float) -> float: return d + 0.95 * (1.0 - pow((x - x0) / (x1 - x0) * 2.0 - 1.0, 2.0))
	var steps := 12
	for i in steps:
		var xa := lerpf(x0, x1, float(i) / steps)
		var xb := lerpf(x0, x1, (i + 1.0) / steps)
		var a := Vector2(xa, out.call(xa))
		var b := Vector2(xb, out.call(xb))
		var way := (b - a).normalized()
		var face := Vector2(-way.y, way.x)
		k.wall("panel", a, b, 4.5, 5.6, face, Color(0.09, 0.09, 0.1), xa)  # the sign band
		if i % 3 == 1:
			k.window("panel", a, b, 5.6, 9.6, face, Color(0.27, 0.275, 0.3), Rect2(0.02, 0.9, a.distance_to(b) - 0.02, 2.5), Color(0.32, 0.46, 0.52), 0.1, xa, 0.7)
		elif i % 3 == 2:
			k.window("panel", a, b, 5.6, 9.6, face, Color(0.27, 0.275, 0.3), Rect2(0.0, 0.9, a.distance_to(b) - 0.02, 2.5), Color(0.32, 0.46, 0.52), 0.1, xa, 0.7)
		else:
			k.wall("panel", a, b, 5.6, 9.6, face, Color(0.27, 0.275, 0.3), xa)
		k.quad("plain", Vector3(a.x, 9.6, a.y), Vector3(b.x, 9.6, b.y), Vector3(b.x, 9.6, 0), Vector3(a.x, 9.6, 0), Vector3.UP, Color(0.3, 0.3, 0.32))
		k.quad("plain", Vector3(a.x, 4.5, a.y), Vector3(b.x, 4.5, b.y), Vector3(b.x, 4.5, 0), Vector3(a.x, 4.5, 0), Vector3.DOWN, Color(0.12, 0.12, 0.13))
		_b(k, "plain", xa, xb, minf(a.y, b.y) - 0.1, maxf(a.y, b.y) + 0.14, 4.42, 4.56, Color(0.08, 0.08, 0.09))
	letters_on(n, SIGNS["boutique"], Vector3(21.2, 5.05, float(out.call(21.2)) + 0.05), 0.6, Color(0.95, 0.93, 0.88))
	# Under it, cream stone, three black-framed windows and a door, each with its awning.
	var at := x0
	for w: Array in [[0.7, 3.4, "window"], [1.0, 3.0, "door"], [1.0, 3.4, "window"]]:
		_b(k, "panel", at, at + float(w[0]), 0.0, d, 0.0, 4.5, CREAM)
		_b(k, "plain", at, at + float(w[0]), 0.0, d + 0.08, 0.0, 0.35, BLACK)
		at += w[0]
		var wide: float = w[1]
		if w[2] == "window":
			_room(k, near, at, at + wide, 0.55, 4.0, d, Color(0.48, 0.38, 0.27), [0.04, wide * 0.5, wide - 0.04], BLACK, OAK)
			_b(k, "plain", at, at + wide, 0.0, d, 0.0, 0.55, BLACK)
			for i in 3:
				_figure(near, Vector3(at + wide * (0.2 + 0.3 * i), 0.56, 0.32), [Color(0.78, 0.45, 0.16), Color(0.16, 0.17, 0.27), Color(0.75, 0.68, 0.55)][(i + int(at)) % 3], [Color(0.86, 0.83, 0.74), Color(0.2, 0.2, 0.22)][i % 2])
		else:
			_room(k, near, at, at + wide, 0.05, 4.0, d, Color(0.55, 0.45, 0.33), [0.04, 0.75, wide - 0.75, wide - 0.04], BLACK, OAK)
			near.box("plain", Vector3(at + wide * 0.5, 1.5, d - 0.08), Vector3(0.06, 2.8, 0.08), BLACK)
			for s: float in [-0.1, 0.1]:
				near.box("plain", Vector3(at + wide * 0.5 + s, 1.25, d), Vector3(0.04, 0.9, 0.05), Color(0.8, 0.65, 0.35))
		_b(k, "plain", at, at + wide, 0.0, d, 4.0, 4.5, BLACK)
		var y := 4.35
		k.quad("door", Vector3(at - 0.1, y, d), Vector3(at + wide + 0.1, y, d), Vector3(at + wide + 0.1, 3.5, d + 1.5), Vector3(at - 0.1, 3.5, d + 1.5), Vector3.UP, NAVY)
		k.quad("door", Vector3(at - 0.1, y - 0.02, d), Vector3(at + wide + 0.1, y - 0.02, d), Vector3(at + wide + 0.1, 3.48, d + 1.5), Vector3(at - 0.1, 3.48, d + 1.5), Vector3.DOWN, NAVY.darkened(0.4))
		k.wall("door", Vector2(at - 0.1, d + 1.5), Vector2(at + wide + 0.1, d + 1.5), 3.2, 3.5, OUT, NAVY)
		at += wide
	_b(k, "panel", at, x1, 0.0, d, 0.0, 4.5, CREAM)
	_b(k, "plain", at, x1, 0.0, d + 0.08, 0.0, 0.35, BLACK)
	for x: float in [x0 + 0.35, x0 + 4.6, x0 + 8.6, x1 - 1.4]:  # tall lanterns on the stone
		near.box("plain", Vector3(x, 2.5, d + 0.07), Vector3(0.24, 0.9, 0.14), BLACK)
		near.box("bulb", Vector3(x, 2.5, d + 0.1), Vector3(0.18, 0.78, 0.14), Color(1.0, 0.9, 0.7))

	# The way in to the flats above: sandstone, a black sign, a glass door, another canopy.
	_b(k, "panel", 29.0, 31.2, 0.0, d, 0.0, 4.6, SAND)
	_room(k, near, 31.2, 34.4, 0.05, 4.2, d, Color(0.62, 0.55, 0.45), [0.04, 1.0, 2.2, 3.16], STEEL)
	_b(k, "panel", 31.2, 34.4, 0.0, d, 4.2, 4.6, SAND)
	_b(k, "panel", 34.4, 35.7, 0.0, d, 0.0, 4.6, SAND)
	_room(k, near, 35.7, 39.6, 0.5, 4.2, d, Color(0.8, 0.8, 0.78), [0.04, 1.3, 2.6, 3.86], STEEL)
	_b(k, "plain", 35.7, 39.6, 0.0, d, 0.0, 0.5, BLACK)
	_b(k, "panel", 35.7, 39.6, 0.0, d, 4.2, 4.6, SAND)
	_b(k, "panel", 39.6, l, 0.0, d, 0.0, 4.6, SAND)
	for i in 3:  # paintings in the window
		near.box("show", Vector3(36.5 + i * 1.15, 2.4, 0.12), Vector3(0.8, 1.1, 0.06), [Color(0.85, 0.35, 0.2), Color(0.15, 0.35, 0.6), Color(0.9, 0.75, 0.3)][i])
		near.box("show", Vector3(36.4 + i * 1.15, 2.6, 0.16), Vector3(0.35, 0.4, 0.02), [Color(0.95, 0.8, 0.5), Color(0.7, 0.85, 0.9), Color(0.3, 0.2, 0.35)][i])
	letters_on(n, SIGNS["lobby"], Vector3(32.8, 4.4, d + 0.04), 0.3, Color(0.2, 0.19, 0.18), 120.0)
	_canopy(k, near, 29.6, l - 0.4, d, 2.2, 4.75, 0.35, 1.9)
	k.finish(n, REACH, false)
	near.finish(n, NEAR, false)


const DARK_FRAME := Color(0.16, 0.17, 0.19)


## The streetwear shop: three openings between sandstone piers under the long canopy, a wall of
## deep green, one of pale wood, shelves of trainers and rails of colour.
static func _streetwear(k: Campus.Kit, near: Campus.Kit, d: float) -> void:
	var piers := [[0.0, 0.9], [3.7, 5.0], [8.9, 10.1], [12.5, 13.4]]
	for p: Array in piers:
		_b(k, "plain", p[0], p[1], 0.0, d, 0.32, 4.6, SAND)
		_b(k, "door", p[0], p[1], 0.0, d + 0.07, 0.0, 0.32, Color(0.12, 0.12, 0.13))
		_b(k, "plain", p[0], p[1], d, d + 0.06, 1.95, 2.1, SAND.lightened(0.12))
		for y: float in [1.1, 3.0, 3.9]:  # the joints between the blocks
			near.wall("plain", Vector2(p[0], d + 0.012), Vector2(p[1], d + 0.012), y, y + 0.025, OUT, SAND.darkened(0.35))
	for x: float in [4.35, 9.5]:  # square steel lamps, a warm light at the middle
		near.box("door", Vector3(x, 2.75, d + 0.09), Vector3(0.52, 0.52, 0.14), Color(0.7, 0.71, 0.73))
		near.box("plain", Vector3(x, 2.75, d + 0.165), Vector3(0.52, 0.03, 0.01), Color(0.4, 0.41, 0.43))
		near.box("plain", Vector3(x, 2.75, d + 0.165), Vector3(0.03, 0.52, 0.01), Color(0.4, 0.41, 0.43))
		near.box("bulb", Vector3(x, 2.75, d + 0.17), Vector3(0.16, 0.16, 0.03), Color(1.0, 0.8, 0.7))
	var steel := Color(0.8, 0.81, 0.82)
	for r: Array in [[0.9, 3.7, JADE, [0.04, 2.76]], [5.0, 8.9, OAK, [0.04, 0.85, 3.05, 3.86]], [10.1, 12.5, JADE, [0.04, 1.2, 2.36]]]:
		var x0: float = r[0]
		var x1: float = r[1]
		_room(k, near, x0, x1, 0.1, 4.35, d, r[2], r[3], steel)
		_b(k, "plain", x0, x1, 0.0, d, 0.0, 0.1, steel)
		_b(k, "plain", x0, x1, 0.0, d, 4.35, 4.6, SAND)
		k.box("plain", Vector3((x0 + x1) * 0.5, 3.1, d - 0.1), Vector3(x1 - x0, 0.09, 0.1), steel)
	# The doors: a pair, with long handles.
	near.box("plain", Vector3(6.95, 1.6, d - 0.1), Vector3(0.1, 3.0, 0.1), steel)
	for s: float in [-0.14, 0.14]:
		near.box("door", Vector3(6.95 + s, 1.35, d), Vector3(0.05, 1.0, 0.06), Color(0.86, 0.87, 0.88))
	# Left: three figures in front of the green, on a block of terrazzo.
	k.box("show", Vector3(2.3, 0.24, 0.36), Vector3(2.5, 0.28, 0.5), Color(0.62, 0.62, 0.63))
	_figure(near, Vector3(1.5, 0.38, 0.36), Color(0.93, 0.5, 0.66), Color(0.18, 0.2, 0.26))
	_figure(near, Vector3(2.3, 0.38, 0.36), Color(0.94, 0.93, 0.88), Color(0.35, 0.4, 0.26))
	_figure(near, Vector3(3.1, 0.38, 0.36), Color(0.16, 0.36, 0.72), Color(0.76, 0.7, 0.58))
	near.box("show", Vector3(2.3, 3.7, 0.1), Vector3(2.0, 0.06, 0.05), Color(1.0, 0.95, 0.6))
	# Middle: rails either side of the door and wooden shelves behind it.
	for side: float in [5.45, 8.45]:
		near.box("show", Vector3(side, 2.15, 0.25), Vector3(0.75, 0.04, 0.04), Color(0.3, 0.31, 0.33))
		for i in 2:
			_top(near, Vector3(side - 0.02 + (i - 0.5) * 0.02, 1.75 - i * 0.85, 0.2), [Color(0.95, 0.95, 0.94), Color(0.13, 0.13, 0.15), Color(0.98, 0.8, 0.2), Color(0.5, 0.33, 0.7)][i + (2 if side > 6.0 else 0)], i == 1)
	for y: float in [0.75, 1.35, 1.95, 2.55]:
		near.box("show", Vector3(6.95, y, 0.2), Vector3(2.0, 0.05, 0.28), Color(0.86, 0.72, 0.54))
		for i in 4:
			_shoe(near, Vector3(6.2 + i * 0.5, y + 0.03, 0.22), [Color(0.9, 0.2, 0.2), Color(0.15, 0.45, 0.8), Color(0.95, 0.95, 0.93), Color(0.12, 0.12, 0.13), Color(0.98, 0.65, 0.15), Color(0.3, 0.6, 0.35), Color(0.93, 0.55, 0.68)][(i * 3 + int(y * 5.0)) % 7])
	# Right: tops on the wall in rows.
	for row in 3:
		for i in 3:
			_top(near, Vector3(10.65 + i * 0.66, 3.55 - row * 1.0, 0.14), [Color(0.96, 0.96, 0.94), Color(0.95, 0.55, 0.7), Color(0.12, 0.13, 0.15), Color(0.25, 0.62, 0.72), Color(0.98, 0.78, 0.25), Color(0.55, 0.4, 0.75), Color(0.85, 0.25, 0.2)][(row * 3 + i * 2) % 7], row == 2)
	k.box("show", Vector3(11.3, 0.42, 0.36), Vector3(1.9, 0.62, 0.4), Color(0.6, 0.6, 0.62))
	for i in 4:
		_shoe(near, Vector3(10.7 + i * 0.42, 0.73, 0.38), [Color(0.95, 0.95, 0.93), Color(0.9, 0.3, 0.25), Color(0.2, 0.5, 0.4), Color(0.13, 0.13, 0.15)][i])
	# The long canopy over all of it.
	_canopy(k, near, 0.2, 13.2, d, 2.5, 4.62, 0.45, 2.6)


## Letters standing off a wall, facing the street.
static func letters_on(n: Node3D, text: String, at: Vector3, tall: float, colour: Color, reach := 260.0) -> void:
	var l := Campus.letters(n, text, at, 0.0, tall, colour, reach)
	l.shaded = false


# --- 1132: the restaurant ---------------------------------------------------------------------------

static func table(n: Node3D, land: Node) -> void:
	_materials(land)
	var l := _frame(n, TABLE)
	var k := Campus.Kit.new()
	k.rng.seed = 1132
	var near := Campus.Kit.new()
	var d := 1.5
	var top := 8.6
	var band := 7.0  # the silver band along the top starts here
	Campus._stop_block(k, O, AL, OUT, Vector2(0.0, l), Vector2(0.0, d), Vector2(0.0, 5.0))
	k.wall("granite", Vector2(0, 0), Vector2(0, d), 0.0, top, -AL, BLACK)
	k.wall("granite", Vector2(l, 0), Vector2(l, d), 0.0, top - 0.8, AL, Color(0.5, 0.5, 0.53))

	# The frame: black granite at both ends and between the shops, silver panels over everything.
	var atrium := Vector2(1.6, 10.6)
	var bays: Array = []  # the shops: [from, to]
	var x := atrium.y + 1.1
	for i in 4:
		bays.append(Vector2(x, x + 5.3))
		x += 6.4
	var end := x - 1.1 + 1.0  # where the granite stops
	k.wall("granite", Vector2(0, d), Vector2(atrium.x, d), 0.0, top, OUT, BLACK)
	k.wall("granite", Vector2(atrium.y, d), Vector2(bays[0].x, d), 0.0, band, OUT, BLACK)
	for i in 4:
		var to: float = bays[i + 1].x if i < 3 else end
		k.wall("granite", Vector2(bays[i].y, d), Vector2(to, d), 0.0, band if i < 3 else top, OUT, BLACK)
	k.wall("panel", Vector2(atrium.x, d), Vector2(end - 1.0, d), band, top, OUT, SILVER)
	k.quad("plain", Vector3(0, top, d), Vector3(end, top, d), Vector3(end, top, 0), Vector3(0, top, 0), Vector3.UP, SILVER.darkened(0.2))
	for i in 9:  # planting along the terrace above
		near.tube("plain", Vector3(12.5 + i * 2.9, top, 0.75), 0.5, 0.7, Color(0.16, 0.32, 0.14), 7, 0.75, false)
		near.tube("plain", Vector3(12.5 + i * 2.9, top + 0.7, 0.75), 0.75, 0.6, Color(0.2, 0.38, 0.17), 7, 0.2)

	_way_up(n, k, near, atrium, d, band)

	# Upstairs: the dining room, behind three big windows. Oak, lanterns, and people at the tables.
	for i in 4:
		var b: Vector2 = bays[i]
		var w := b.y - b.x
		if i < 3:
			_room(k, near, b.x, b.y, 4.55, band, d, Color(0.55, 0.36, 0.2), [0.04, w * 0.25, w * 0.5, w * 0.75, w - 0.04], Color(0.75, 0.76, 0.78), Color(0.3, 0.2, 0.13))
			_dining(near, b, 4.55, band, i)
		else:
			k.window("plain", Vector2(b.x, d), Vector2(b.y, d), 4.4, band, OUT, Color(0.75, 0.76, 0.78), Rect2(0.08, 0.2, w - 0.16, 2.3), Color(0.4, 0.52, 0.55), 0.12, 0.0, 1.0)
			for m in 3:
				near.box("plain", Vector3(b.x + w * (m + 1) / 4.0, 5.75, d - 0.05), Vector3(0.08, 2.3, 0.08), Color(0.75, 0.76, 0.78))
		k.box("plain", Vector3((b.x + b.y) * 0.5, 4.45, d - 0.05), Vector3(w, 0.24, 0.14), Color(0.8, 0.8, 0.81))
		# The sign band over the shop, and the canopy that runs along under it.
		k.wall("plain", Vector2(b.x, d - 0.02), Vector2(b.y, d - 0.02), 3.35, 4.35, OUT, [Color(0.17, 0.12, 0.09), Color(0.1, 0.22, 0.33), Color(0.13, 0.26, 0.2), Color(0.95, 0.72, 0.16)][i])
		_canopy(k, near, b.x - 0.5, b.y + 0.5, d, 2.0, 4.3, 0.12, 1.25)
	letters_on(n, SIGNS["dumplings"], Vector3(19.4, band + 0.72, d + 0.06), 0.95, Color(1, 1, 0.98), 320.0)
	# The restaurant's mark: a steamer with three curls of steam.
	var m := Vector3(12.4, band + 0.46, d + 0.05)
	k.box("show", m, Vector3(1.0, 0.36, 0.06), Color(0.93, 0.8, 0.58))
	k.box("show", m + Vector3(0, 0.0, 0.035), Vector3(1.0, 0.05, 0.02), Color(0.5, 0.32, 0.16))
	k.box("show", m + Vector3(0, 0.23, 0), Vector3(1.12, 0.1, 0.07), Color(0.8, 0.6, 0.36))
	for i in 3:
		for s in 2:
			near.box("show", m + Vector3(-0.3 + i * 0.3 + (0.04 if s else -0.04), 0.45 + s * 0.22, 0), Vector3(0.07, 0.24, 0.05), Color(1, 1, 1), Basis(Vector3.BACK, 0.4 if s else -0.4))
	letters_on(n, SIGNS["dumplings_small"], Vector3((bays[0].x + bays[0].y) * 0.5, 3.85, d + 0.02), 0.34, Color(1.0, 0.9, 0.72), 160.0)
	letters_on(n, SIGNS["bakery"], Vector3((bays[1].x + bays[1].y) * 0.5, 3.85, d + 0.02), 0.48, Color(1, 1, 1), 160.0)
	letters_on(n, SIGNS["tea"], Vector3((bays[2].x + bays[2].y) * 0.5, 3.85, d + 0.02), 0.48, Color(0.95, 0.9, 0.75), 160.0)
	letters_on(n, SIGNS["eggs"], Vector3((bays[3].x + bays[3].y) * 0.5, 3.85, d + 0.02), 0.48, Color(0.2, 0.13, 0.05), 160.0)

	# At the pavement: the dumpling kitchen in its window, a bakery, a tea room, an egg place.
	for i in 4:
		var b: Vector2 = bays[i]
		var w := b.y - b.x
		var wall: Color = [Color(0.2, 0.36, 0.4), Color(0.93, 0.88, 0.78), Color(0.3, 0.42, 0.34), Color(0.98, 0.86, 0.5)][i]
		_room(k, near, b.x, b.y, 0.12, 3.35, d, wall, [0.04, w * 0.27, w * 0.52, w * 0.77, w - 0.04], Color(0.72, 0.73, 0.75))
		_b(k, "plain", b.x, b.y, 0.0, d, 0.0, 0.12, Color(0.6, 0.6, 0.6))
		k.box("plain", Vector3((b.x + b.y) * 0.5, 2.55, d - 0.1), Vector3(w, 0.07, 0.1), Color(0.72, 0.73, 0.75))
		if i > 0:  # a door handle
			near.box("door", Vector3(b.x + w * 0.52 - 0.14, 1.25, d), Vector3(0.05, 0.8, 0.06), Color(0.85, 0.86, 0.88))
	_kitchen(near, bays[0])
	_bakery(near, bays[1])
	_tea(near, bays[2])
	_eggs(near, bays[3])

	# Past the granite the front is lower and all glass, on white columns.
	var gx := end
	var c := maxi(roundi((l - gx) / 2.6), 1)
	for i in c:
		var a := Vector2(lerpf(gx, l, float(i) / c), d)
		var b := Vector2(lerpf(gx, l, (i + 1.0) / c), d)
		var w := a.distance_to(b)
		k.window("plain", a, b, 0.0, 4.0, OUT, Color(0.78, 0.79, 0.8), Rect2(0.12, 0.35, w - 0.24, 3.2), Color(0.42, 0.5, 0.5), 0.14, 0.0, 1.0)
		k.window("plain", a, b, 4.0, top - 0.8, OUT, Color(0.78, 0.79, 0.8), Rect2(0.12, 0.4, w - 0.24, 2.7), Color(0.38, 0.52, 0.56), 0.14, 0.0, 0.7)
	k.quad("plain", Vector3(gx, top - 0.8, d), Vector3(l, top - 0.8, d), Vector3(l, top - 0.8, 0), Vector3(gx, top - 0.8, 0), Vector3.UP, SILVER)
	k.wall("granite", Vector2(gx, 0), Vector2(gx, d), top - 0.8, top, AL, BLACK)
	_canopy(k, near, gx + 0.3, l - 0.2, d, 2.0, 4.3, 0.12, 1.3)
	k.finish(n, REACH, false)
	near.finish(n, NEAR, false)


## The way up to the restaurant: a tall opening in the granite with a steel column at its
## middle, a bed of raked gravel with rocks, a pine and floor lanterns, and the stair.
static func _way_up(n: Node3D, k: Campus.Kit, near: Campus.Kit, at: Vector2, d: float, band: float) -> void:
	var back := 0.06
	var oak := Color(0.6, 0.42, 0.26)
	var w := at.y - at.x
	k.wall("show", Vector2(at.x, back), Vector2(at.y, back), 0.0, band, OUT, oak)
	k.wall("show", Vector2(at.x, back), Vector2(at.x, d), 0.0, band, AL, oak.darkened(0.2))
	k.wall("show", Vector2(at.y, back), Vector2(at.y, d), 0.0, band, -AL, Color(0.86, 0.84, 0.8))
	k.quad("show", Vector3(at.x, band, back), Vector3(at.y, band, back), Vector3(at.y, band, d), Vector3(at.x, band, d), Vector3.DOWN, oak.lightened(0.12))
	k.quad("show", Vector3(at.x, 0.03, back), Vector3(at.y, 0.03, back), Vector3(at.y, 0.03, d), Vector3(at.x, 0.03, d), Vector3.UP, Color(0.4, 0.4, 0.4))
	for i in 28:  # slats of oak all across the back
		near.box("show", Vector3(at.x + 0.16 + i * w / 28.0, band * 0.5, back + 0.04), Vector3(0.07, band, 0.06), oak.lightened(0.14 + 0.06 * (i % 3)))
	# The garden.
	var g0 := at.x + 0.15
	var g1 := at.x + 4.6
	k.box("show", Vector3((g0 + g1) * 0.5, 0.2, 0.75), Vector3(g1 - g0, 0.36, 1.3), Color(0.33, 0.33, 0.35))
	k.box("show", Vector3((g0 + g1) * 0.5, 0.4, 0.75), Vector3(g1 - g0 - 0.12, 0.05, 1.18), Color(0.85, 0.83, 0.78))
	for i in 8:  # raked lines
		near.box("show", Vector3((g0 + g1) * 0.5, 0.43, 0.24 + i * 0.15), Vector3(g1 - g0 - 0.3, 0.012, 0.03), Color(0.72, 0.7, 0.65))
	for r: Array in [[0.8, 0.45, 0.34, 0.5], [1.35, 0.8, 0.22, 0.28], [3.6, 0.5, 0.3, 0.42], [3.95, 0.9, 0.2, 0.2]]:
		near.tube("show", Vector3(g0 + float(r[0]), 0.4, r[1]), r[2], float(r[3]) * 0.6, Color(0.4, 0.42, 0.42), 7, float(r[2]) * 0.86, false)
		near.tube("show", Vector3(g0 + float(r[0]), 0.4 + float(r[3]) * 0.6, r[1]), float(r[2]) * 0.86, float(r[3]) * 0.4, Color(0.47, 0.49, 0.48), 7, float(r[2]) * 0.4)
	# The pine: a leaning trunk and clouds of needles.
	var bark := Color(0.32, 0.22, 0.16)
	var p := [Vector3(g0 + 2.4, 0.4, 0.6), Vector3(g0 + 2.1, 1.3, 0.6), Vector3(g0 + 2.6, 2.1, 0.65), Vector3(g0 + 2.3, 3.0, 0.6)]
	for i in 3:
		near.bar("show", p[i], p[i + 1], 0.2 - i * 0.05, bark)
	near.bar("show", p[1], p[1] + Vector3(-0.9, 0.5, 0.1), 0.08, bark)
	near.bar("show", p[2], p[2] + Vector3(1.0, 0.35, 0.1), 0.08, bark)
	for c: Array in [[p[1] + Vector3(-1.0, 0.45, 0.1), 0.62], [p[2] + Vector3(1.1, 0.3, 0.1), 0.66], [p[3], 0.8], [p[3] + Vector3(-0.7, -0.5, 0.1), 0.5], [p[3] + Vector3(0.7, 0.35, 0), 0.5]]:
		var q: Vector3 = c[0]
		var r: float = c[1]
		near.tube("show", q, r * 0.7, 0.16, Color(0.12, 0.28, 0.14), 9, r, false)
		near.tube("show", q + Vector3(0, 0.16, 0), r, 0.26, Color(0.2, 0.42, 0.2), 9, r * 0.35)
	# Paper lanterns: on the floor, and hanging in a row.
	for x: float in [g0 + 0.25, g0 + 4.2, at.x + 5.35]:
		_lantern(near, Vector3(x, 0.44 if x < g1 else 0.05, 1.05), 0.2, 0.62)
	for i in 5:
		var q := Vector3(at.x + 1.0 + i * 1.75, 5.3 + 0.35 * sin(i * 1.9), 0.8)
		near.bar("show", q, Vector3(q.x, band, q.z), 0.02, bark)
		_lantern(near, q, 0.3, 0.75)
	# The stair, up to the right behind a glass rail.
	var s0 := at.x + 5.5
	var steps := 16
	for i in steps:
		var x := s0 + i * (at.y - s0) / steps
		var y := (i + 1) * 4.5 / steps
		k.box("show", Vector3(x + 0.12, y * 0.5 + 0.02, 0.62), Vector3((at.y - s0) / steps + 0.01, y, 1.05), Color(0.7, 0.67, 0.62).darkened(0.05 * (i % 2)))
	near.quad("clear", Vector3(s0, 0.3, 1.18), Vector3(at.y, 4.8, 1.18), Vector3(at.y, 5.7, 1.18), Vector3(s0, 1.2, 1.18), Vector3.BACK, Color.WHITE)
	near.bar("show", Vector3(s0, 1.22, 1.18), Vector3(at.y, 5.72, 1.18), 0.06, Color(0.85, 0.86, 0.87))
	# The steel column, and the green sign hung beside it.
	k.tube("door", Vector3(at.x + w * 0.56, 0.0, d - 0.25), 0.2, band, Color(0.7, 0.71, 0.73), 12)
	k.box("plain", Vector3(at.x + 2.4, 5.9, d - 0.1), Vector3(3.2, 1.5, 0.1), Color(0.07, 0.24, 0.15))
	letters_on(n, SIGNS["hotel"], Vector3(at.x + 2.4, 5.95, d - 0.04), 0.3, Color(0.95, 0.88, 0.7), 160.0)
	letters_on(n, "1132", Vector3(at.y + 0.55, 2.0, d + 0.03), 0.26, Color(0.85, 0.85, 0.86), 80.0)
	_canopy(k, near, at.x - 0.3, at.y + 0.3, d, 2.0, 4.3, 0.12, 1.5)
	# A host at the desk, and people waiting for their table.
	for q: Array in [[at.x + 5.0, 0.7, Color(0.15, 0.17, 0.2)], [at.x + 6.0, 1.25, Color(0.75, 0.3, 0.25)]]:
		_person(near, Vector3(q[0], 0.04, q[1]), q[2], 0.0)


static func _lantern(near: Campus.Kit, at: Vector3, r: float, tall: float) -> void:
	near.tube("show", at, r * 0.75, tall * 0.18, Color(1.0, 0.86, 0.6), 10, r, false)
	near.tube("show", at + Vector3(0, tall * 0.18, 0), r, tall * 0.2, Color(0.13, 0.42, 0.46), 10, r, false)
	near.tube("show", at + Vector3(0, tall * 0.38, 0), r, tall * 0.42, Color(1.0, 0.92, 0.72), 10, r, false)
	near.tube("show", at + Vector3(0, tall * 0.8, 0), r, tall * 0.2, Color(1.0, 0.84, 0.56), 10, r * 0.7)
	for y: float in [0.0, tall]:
		near.tube("show", at + Vector3(0, y - 0.02, 0), r * 0.78, 0.05, Color(0.28, 0.17, 0.1), 10)


static func _person(near: Campus.Kit, at: Vector3, shirt: Color, sit: float, hat := false) -> void:
	var skin := Color(0.86, 0.68, 0.54)
	var y := 0.0 if sit > 0.0 else 0.78
	if sit <= 0.0:
		for s: float in [-0.09, 0.09]:
			near.box("show", at + Vector3(s, 0.39, 0), Vector3(0.13, 0.78, 0.15), Color(0.2, 0.21, 0.25))
	near.tube("show", at + Vector3(0, y, 0), 0.17, 0.56, shirt, 8, 0.2)
	for s: float in [-1.0, 1.0]:
		near.box("show", at + Vector3(s * 0.23, y + 0.36, 0.1), Vector3(0.09, 0.1, 0.34), shirt.darkened(0.1))
	near.tube("show", at + Vector3(0, y + 0.6, 0), 0.09, 0.13, skin, 8, 0.12, false)
	near.tube("show", at + Vector3(0, y + 0.73, 0), 0.12, 0.13, Color(0.96, 0.96, 0.95) if hat else Color(0.14, 0.1, 0.08), 8, 0.13 if hat else 0.07)
	if hat:
		near.tube("show", at + Vector3(0, y + 0.86, 0), 0.14, 0.12, Color(1, 1, 1), 8, 0.15)


## A stack of bamboo steamers.
static func _steamers(near: Campus.Kit, at: Vector3, count: int, r := 0.2) -> void:
	for i in count:
		near.tube("show", at + Vector3(0, i * 0.13, 0), r, 0.1, Color(0.88, 0.7, 0.44).darkened(0.06 * (i % 2)), 12, r, false)
		near.tube("show", at + Vector3(0, i * 0.13 + 0.1, 0), r * 1.03, 0.03, Color(0.62, 0.42, 0.22), 12)
	near.tube("show", at + Vector3(0, count * 0.13, 0), r, 0.06, Color(0.93, 0.78, 0.54), 12, r * 0.5)


static func _kitchen(near: Campus.Kit, b: Vector2) -> void:
	var w := b.y - b.x
	near.box("show", Vector3((b.x + b.y) * 0.5, 0.55, 0.85), Vector3(w - 0.2, 0.86, 0.6), Color(0.74, 0.76, 0.78))
	near.box("show", Vector3((b.x + b.y) * 0.5, 1.0, 0.85), Vector3(w - 0.1, 0.06, 0.7), Color(0.88, 0.89, 0.9))
	for i in 4:  # the cooks, folding
		_person(near, Vector3(b.x + 0.75 + i * 1.25, 0.12, 0.34), Color(0.97, 0.97, 0.96), 0.0, true)
	for i in 14:  # dumplings on their trays
		if i % 5 == 4:
			continue
		var p := Vector3(b.x + 0.5 + i * 0.32, 1.03, 0.95 + 0.1 * (i % 2))
		near.tube("show", p, 0.07, 0.05, Color(0.98, 0.95, 0.88), 8, 0.06, false)
		near.tube("show", p + Vector3(0, 0.05, 0), 0.06, 0.04, Color(0.95, 0.91, 0.82), 8, 0.015)
	for s: Array in [[0.4, 7], [1.75, 4], [3.0, 6], [4.3, 5], [4.85, 8]]:
		_steamers(near, Vector3(b.x + float(s[0]), 1.03, 0.72), s[1], 0.19)
	for y: float in [2.05, 2.5]:
		near.box("show", Vector3((b.x + b.y) * 0.5, y, 0.2), Vector3(w - 0.4, 0.04, 0.26), Color(0.7, 0.72, 0.74))
		for i in 8:
			_steamers(near, Vector3(b.x + 0.5 + i * 0.62, y + 0.02, 0.2), 1 + (i * 3 + int(y)) % 2, 0.15)


static func _dining(near: Campus.Kit, b: Vector2, y0: float, y1: float, which: int) -> void:
	var w := b.y - b.x
	for i in 12:  # dark slats, with a round-cornered panel of landscape between them
		near.box("show", Vector3(b.x + 0.2 + i * (w - 0.4) / 11.0, (y0 + y1) * 0.5, 0.1), Vector3(0.06, y1 - y0, 0.05), Color(0.4, 0.25, 0.14))
	near.box("show", Vector3((b.x + b.y) * 0.5, y0 + 1.45, 0.14), Vector3(w * 0.5, 1.1, 0.04), Color(0.7, 0.8, 0.8))
	for i in 5:  # hills in mist
		near.tube("show", Vector3((b.x + b.y) * 0.5 - w * 0.19 + i * w * 0.095, y0 + 0.92, 0.17), 0.24, 0.4 + 0.25 * sin(i * 2.0 + which), Color(0.36, 0.55, 0.56).lightened(0.08 * i), 5, 0.02)
	near.box("show", Vector3((b.x + b.y) * 0.5, y0 + 0.62, 0.2), Vector3(w - 0.3, 0.6, 0.16), Color(0.05, 0.33, 0.4))  # the teal banquette
	for i in 3:
		var x := b.x + w * (0.2 + i * 0.3)
		near.box("show", Vector3(x, y0 + 0.62, 0.72), Vector3(1.05, 0.06, 0.5), Color(0.5, 0.32, 0.18))
		_steamers(near, Vector3(x - 0.2, y0 + 0.65, 0.72), 1 + (i + which) % 3, 0.14)
		near.tube("show", Vector3(x + 0.25, y0 + 0.65, 0.78), 0.06, 0.09, Color(0.95, 0.95, 0.94), 8, 0.08)
		_person(near, Vector3(x - 0.3, y0 + 0.3, 0.38), [Color(0.8, 0.3, 0.3), Color(0.25, 0.4, 0.65), Color(0.9, 0.85, 0.75), Color(0.3, 0.5, 0.35)][(i + which) % 4], 1.0)
		_person(near, Vector3(x + 0.3, y0 + 0.3, 0.38), [Color(0.95, 0.75, 0.3), Color(0.35, 0.3, 0.45), Color(0.6, 0.75, 0.85), Color(0.15, 0.15, 0.17)][(i * 2 + which) % 4], 1.0)
	for i in 3:
		var q := Vector3(b.x + w * (0.1 + i * 0.4), y0 + 1.62, 0.95)
		near.bar("show", q, Vector3(q.x, y1, q.z), 0.02, Color(0.2, 0.13, 0.08))
		_lantern(near, q, 0.21, 0.46)


static func _bakery(near: Campus.Kit, b: Vector2) -> void:
	var w := b.y - b.x
	for row in 4:
		var y := 0.55 + row * 0.6
		near.box("show", Vector3((b.x + b.y) * 0.5, y, 0.35), Vector3(w - 0.3, 0.05, 0.42), Color(0.72, 0.52, 0.32))
		for i in 11:
			var p := Vector3(b.x + 0.4 + i * 0.45, y + 0.03, 0.4)
			var crust: Color = [Color(0.8, 0.52, 0.22), Color(0.68, 0.4, 0.17), Color(0.9, 0.68, 0.36)][(i + row) % 3]
			match row:
				0: near.box("show", p + Vector3(0, 0.08, 0), Vector3(0.36, 0.15, 0.2), crust)  # loaves
				1: near.tube("show", p, 0.13, 0.13, crust, 8, 0.05)  # buns
				2: near.tube("show", p, 0.09, 0.09, Color(0.93, 0.9, 0.85) if i % 2 else Color(0.95, 0.6, 0.66), 8, 0.11)  # little cakes
				3: near.box("show", p + Vector3(0, 0.2, 0), Vector3(0.08, 0.5, 0.08), crust, Basis(Vector3.BACK, 0.12 * ((i % 3) - 1)))  # baguettes


static func _tea(near: Campus.Kit, b: Vector2) -> void:
	var w := b.y - b.x
	near.box("show", Vector3((b.x + b.y) * 0.5, 0.6, 0.8), Vector3(w - 0.6, 0.95, 0.5), Color(0.5, 0.34, 0.2))
	_person(near, Vector3(b.x + 1.6, 0.12, 0.35), Color(0.15, 0.25, 0.2), 0.0)
	_person(near, Vector3(b.x + 3.7, 0.12, 0.35), Color(0.15, 0.25, 0.2), 0.0)
	for row in 3:
		near.box("show", Vector3((b.x + b.y) * 0.5, 1.75 + row * 0.48, 0.18), Vector3(w - 0.4, 0.04, 0.24), Color(0.6, 0.42, 0.26))
		for i in 13:
			near.tube("show", Vector3(b.x + 0.4 + i * 0.375, 1.77 + row * 0.48, 0.18), 0.1, 0.26, [Color(0.75, 0.6, 0.25), Color(0.15, 0.35, 0.3), Color(0.6, 0.2, 0.17)][(i + row) % 3], 8)
	for i in 6:
		var p := Vector3(b.x + 0.9 + i * 0.7, 1.08, 0.85)
		near.tube("show", p, 0.07, 0.2, [Color(0.75, 0.5, 0.3), Color(0.6, 0.75, 0.4), Color(0.9, 0.6, 0.65)][i % 3], 8, 0.09)
		near.bar("show", p + Vector3(0, 0.15, 0), p + Vector3(0.04, 0.36, 0), 0.015, Color(1, 1, 1))


static func _eggs(near: Campus.Kit, b: Vector2) -> void:
	var w := b.y - b.x
	near.box("show", Vector3((b.x + b.y) * 0.5, 0.6, 0.6), Vector3(w - 0.5, 0.95, 0.5), Color(0.96, 0.96, 0.94))
	for i in 3:
		var p := Vector3(b.x + 1.1 + i * 1.6, 2.15, 0.1)
		near.box("show", p, Vector3(1.0, 0.8, 0.04), Color(1.0, 1.0, 0.98))  # a fried egg on every poster
		near.box("show", p + Vector3(0, 0, 0.03), Vector3(0.62, 0.42, 0.02), Color(0.93, 0.93, 0.9))
		near.box("show", p + Vector3(0, 0, 0.05), Vector3(0.24, 0.24, 0.02), Color(1.0, 0.7, 0.1), Basis(Vector3.BACK, 0.78))
	_person(near, Vector3(b.x + 2.0, 0.12, 0.3), Color(0.95, 0.45, 0.15), 0.0)
