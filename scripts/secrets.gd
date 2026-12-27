class_name Secrets
extends RefCounted
## The hidden collection: three cars, eight paints and six sets of wheels, out in the city for
## whoever goes looking. Found, not won: nothing on the map marks them, but each has a clue
## (Records > Hidden) and you can hear them chime when you're close.
## What's in the world is in scripts/treasure.gd; the wheels are built in scripts/rims.gd.

const SECTION := "found"
const CAR := "car"
const PAINT := "paint"
const RIMS := "rims"

## The cars' models are Dev's own and aren't in the public repository (see .gitignore): without
## them the game just has no secret cars.
const CAR_FILES := ["res://cars/secret/showstopper.tres", "res://cars/secret/sovrana.tres", "res://cars/secret/turbina.tres"]

## [id, what, name, where (x, y, z; y is only a guess at the ground), heading, clue]
const ITEMS := [
	["showstopper", CAR, "Showstopper", Vector3(-8791.8, 0.0, 2271.6), 0.48, "Under a garden at UBC, where the buses sleep."],
	["sovrana", CAR, "Sovrana", Vector3(-1226.1, 0.0, 1708.0), 2.29, "Home is where the tall new towers are. Look behind them."],
	["turbina", CAR, "Turbina", Vector3(296.0, 0.0, 461.0), -0.80, "Shopping on Alberni? Turn your back on the shop windows."],
	["northern_lights", PAINT, "Northern Lights", Vector3(690.0, 0.0, -1300.0), 0.00, "The best seat for the aurora: under the red and white lighthouse."],
	["pacific_sunset", PAINT, "Pacific Sunset", Vector3(-2187.0, 0.0, -1623.0), 0.00, "Third Beach. Bring someone. Face west."],
	["blossom_pearl", PAINT, "Blossom Pearl", Vector3(-724.0, 0.0, -1057.0), 0.00, "Among the roses, but not the ones at UBC."],
	["liquid_chrome", PAINT, "Liquid Chrome", Vector3(1735.0, 0.0, 1300.5), 0.00, "Where the skateboards go when it rains: under the viaducts."],
	["gold_leaf", PAINT, "Gold Leaf", Vector3(655.0, 0.0, -1012.0), 0.00, "It goes off every night at nine."],
	["blood_alley", PAINT, "Blood Alley Black", Vector3(1488.7, 0.0, 704.1), 0.00, "Gastown's back lane with the grisly name."],
	["deep_cove", PAINT, "Deep Cove", Vector3(-6752.0, 0.0, 1262.0), 0.00, "Miles of sand on the way to campus. The tide's out."],
	["candy_apple", PAINT, "Candy Apple", Vector3(-8620.9, 0.0, 3121.2), 0.00, "Centre court at Thunderbird. Nothing but net."],
	["halo", RIMS, "Halo", Vector3(-8802.5, 5.6, 2294.1), 0.00, "There's a lawn on the roof of a bus station. The stairs are wide enough."],
	["turbine", RIMS, "Turbine", Vector3(-1081.0, 0.0, 1639.6), 0.00, "Under the Burrard Bridge, not over it."],
	["cross_lace", RIMS, "Cross-Lace", Vector3(1519.0, 0.0, 1128.0), 0.00, "Past the Chinatown gate there's a playing field."],
	["deep_dish", RIMS, "Deep Dish", Vector3(-562.0, 0.0, 1933.0), 0.00, "An island that isn't one. Mind the market crowds."],
	["five_star", RIMS, "Five Star", Vector3(-1385.0, 0.0, -535.0), 0.00, "Eighteen little holes by the edge of Stanley Park. Fore!"],
	["steelies", RIMS, "Steelies", Vector3(1800.0, 0.0, 405.0), 0.00, "Down by the container cranes, on the grass with the crabs."],
]

## Paint id -> [colour, how it's finished]. Finishes: edge = the colour it turns towards when you
## look along it, how soon, how metallic, how rough, and how much it glitters.
const PAINTS := {
	"northern_lights": [Color(0.02, 0.45, 0.3), {"edge": Color(0.5, 0.12, 0.85), "power": 0.85, "metal": 0.25, "rough": 0.22, "glitter": 0.7}],
	"pacific_sunset": [Color(0.98, 0.3, 0.06), {"edge": Color(0.7, 0.05, 0.5), "power": 2.0, "metal": 0.2, "rough": 0.24, "glitter": 0.4}],
	"blossom_pearl": [Color(0.97, 0.72, 0.8), {"edge": Color(0.95, 0.95, 1.0), "power": 1.6, "metal": 0.1, "rough": 0.2, "glitter": 0.9}],
	"liquid_chrome": [Color(0.86, 0.87, 0.89), {"edge": Color(1, 1, 1), "power": 2.0, "metal": 1.0, "rough": 0.06, "glitter": 0.0}],
	"gold_leaf": [Color(0.93, 0.66, 0.2), {"edge": Color(1.0, 0.9, 0.55), "power": 2.0, "metal": 0.75, "rough": 0.2, "glitter": 0.3}],
	"blood_alley": [Color(0.035, 0.033, 0.038), {"edge": Color(0.3, 0.01, 0.02), "power": 2.4, "metal": 0.0, "rough": 0.75, "glitter": 0.0}],
	"deep_cove": [Color(0.01, 0.08, 0.3), {"edge": Color(0.0, 0.55, 0.6), "power": 1.5, "metal": 0.3, "rough": 0.2, "glitter": 1.0}],
	"candy_apple": [Color(0.72, 0.01, 0.05), {"edge": Color(0.28, 0.0, 0.03), "power": 1.8, "metal": 0.45, "rough": 0.1, "glitter": 0.5}],
}

static var _finishes := {}


static func item(id: String) -> Array:
	for it: Array in ITEMS:
		if it[0] == id:
			return it
	return []


## Everything of one kind that's really in this copy of the game.
static func of(what: String) -> Array:
	return ITEMS.filter(func(it: Array) -> bool: return it[1] == what and (what != CAR or not car_stats(it[0]) == null))


static func all() -> Array:
	return of(CAR) + of(PAINT) + of(RIMS)


static func has(id: String) -> bool:
	return bool(SaveData.section(SECTION).get(id, false))


static func find(id: String) -> void:
	SaveData.put(SECTION, id, true)


## The secret cars whose models are here.
static func cars() -> Array[CarStats]:
	var out: Array[CarStats] = []
	for path: String in CAR_FILES:
		if not ResourceLoader.exists(path):
			continue
		var s := load(path) as CarStats
		if s.model == null and ResourceLoader.exists(s.model_path):
			s.model = load(s.model_path)
		if s.model:
			out.append(s)
	return out


static func car_stats(id: String) -> CarStats:
	for s in cars():
		if s.secret == id:
			return s
	return null


# --- Paint ---------------------------------------------------------------------------------------

## [name, colour, id] for each hidden paint, in the same form as FrontEnd.PAINTS.
static func paints() -> Array:
	return of(PAINT).map(func(it: Array) -> Array: return [it[2], PAINTS[it[0]][0], it[0]])


## The special material for a hidden paint, or null for an ordinary colour. (Known by its
## colour, which nothing else has: that's all a car, a ghost or a saved race has to carry.)
static func finish(colour: Color) -> ShaderMaterial:
	for id: String in PAINTS:
		var c: Color = PAINTS[id][0]
		if colour.a > 0.0 and absf(c.r - colour.r) + absf(c.g - colour.g) + absf(c.b - colour.b) < 0.004:
			if not _finishes.has(id):
				_finishes[id] = _make_finish(c, PAINTS[id][1])
			return _finishes[id]
	return null


static func _make_finish(base: Color, how: Dictionary) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
uniform vec3 base;
uniform vec3 edge;
uniform float power;
uniform float metal;
uniform float rough;
uniform float glitter;
varying vec3 at;
float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
void vertex() {
	at = VERTEX;
}
void fragment() {
	// The model's own light and dark panels, as a shade of the paint.
	float shade = dot(COLOR.rgb, vec3(0.3333)) / max(dot(base, vec3(0.3333)), 0.001);
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float along = pow(1.0 - facing, power);
	vec3 c = mix(COLOR.rgb, edge * min(shade, 1.2), along);
	vec3 cell = floor(at * 70.0);
	float spark = step(0.965, hash(cell)) * pow(facing, 3.0) * glitter * clamp(1.6 - length(VERTEX) * 0.12, 0.0, 1.0);
	ALBEDO = c + spark * 0.35;
	METALLIC = metal;
	ROUGHNESS = rough;
	SPECULAR = 0.6;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("base", Vector3(base.r, base.g, base.b))
	var e: Color = how["edge"]
	m.set_shader_parameter("edge", Vector3(e.r, e.g, e.b))
	for k in ["power", "metal", "rough", "glitter"]:
		m.set_shader_parameter(k, how[k])
	return m
