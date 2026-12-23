class_name Weather
extends Node3D
## Sunny, cloudy, rain or snow, as in Midtown Madness. Pick it on the Races screen, or
## press Y in Cruise.
##
## What it changes: the sky, light and fog (time_of_day.gd mixes these into the time of
## day), wet or snowy ground (vancouver.gd), how well every car grips (car.gd, racer.gd and
## traffic.gd read the static numbers here), rain or snowflakes round the camera, spray
## behind the wheels, and the sound of rain.
##
## Everything falling is one mesh moved entirely by its shader, so it's one draw call and
## no work for the processor.

signal changed(index: int)

## grip, brake, power: how much of a car's own is left. traffic: how fast traffic drives.
## grey: how overcast the sky is. sun, ambient: light. fog: density. lit: windows, lamps
## and headlights at least this much on. shadows: how far they reach (m).
const STATES := [
	{"name": "Sunny", "grip": 1.0, "brake": 1.0, "power": 1.0, "traffic": 1.0, "grey": 0.0, "sun": 1.0,
		"ambient": 1.0, "fog": 0.0011, "lit": 0.0, "wet": 0.0, "snow": 0.0, "shadows": 180.0},
	{"name": "Cloudy", "grip": 1.0, "brake": 1.0, "power": 1.0, "traffic": 1.0, "grey": 0.75, "sun": 0.42,
		"ambient": 1.35, "fog": 0.0016, "lit": 0.1, "wet": 0.0, "snow": 0.0, "shadows": 140.0},
	{"name": "Rain", "grip": 0.7, "brake": 0.78, "power": 0.94, "traffic": 0.88, "grey": 0.92, "sun": 0.28,
		"ambient": 1.3, "fog": 0.0036, "lit": 0.4, "wet": 1.0, "snow": 0.0, "shadows": 80.0},
	{"name": "Snow", "grip": 0.5, "brake": 0.6, "power": 0.85, "traffic": 0.72, "grey": 0.95, "sun": 0.34,
		"ambient": 1.4, "fog": 0.0052, "lit": 0.35, "wet": 0.25, "snow": 1.0, "shadows": 80.0},
]

static var index := 0
static var grip := 1.0
static var brake := 1.0
static var power := 1.0
static var traffic := 1.0

@export var drops := 1500
@export var flakes := 1500

var camera: Camera3D
var car: Node3D
var time_of_day: Node

var _falling: MeshInstance3D
var _rain: ShaderMaterial
var _flakes: ShaderMaterial
var _sound: AudioStreamPlayer
var _cam_was := Vector3.INF
var _cam_vel := Vector3.ZERO
var _roof := 0.0  # > 0: under a bridge
var _look := 0.0


static func now() -> Dictionary:
	return STATES[index]


func _ready() -> void:
	_falling = MeshInstance3D.new()
	_falling.name = "Falling"
	_falling.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_falling.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_falling.custom_aabb = AABB(Vector3(-1e5, -1e4, -1e5), Vector3(2e5, 2e4, 2e5))
	_falling.visible = false
	add_child(_falling)
	_rain = _material(RAIN_SHADER)
	_flakes = _material(SNOW_SHADER)
	_sound = AudioStreamPlayer.new()
	_sound.bus = "Effects"
	_sound.volume_db = -60.0
	_sound.stream = _patter()
	add_child(_sound)


func apply(i: int) -> void:
	index = posmod(i, STATES.size())
	var s: Dictionary = STATES[index]
	grip = s["grip"]
	brake = s["brake"]
	power = s["power"]
	traffic = s["traffic"]
	_falling.visible = index >= 2
	if index == 2:
		_falling.mesh = _drop_mesh(drops)
		_falling.material_override = _rain
	elif index == 3:
		_falling.mesh = _drop_mesh(flakes)
		_falling.material_override = _flakes
	if index == 2:
		if not _sound.playing:
			_sound.play()
	else:
		_sound.stop()
	time_of_day.apply(time_of_day.index)
	changed.emit(index)


func _process(delta: float) -> void:
	if index < 2 or camera == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var at := cam.global_position
	if _cam_was.distance_to(at) < 12.0 and delta > 0.0:
		_cam_vel = _cam_vel.lerp((at - _cam_was) / delta, 1.0 - exp(-delta * 10.0))
	else:
		_cam_vel = Vector3.ZERO
	_cam_was = at
	# Dry under a bridge or a viaduct.
	_look -= delta
	if _look <= 0.0:
		_look = 0.15
		var q := PhysicsRayQueryParameters3D.create(at, at + Vector3.UP * 30.0, 1)
		_roof = 0.0 if get_world_3d().direct_space_state.intersect_ray(q).is_empty() else 1.0
	var mat := _rain if index == 2 else _flakes
	var show: float = mat.get_shader_parameter("amount")
	show = move_toward(show, 1.0 - _roof, delta * 5.0)
	mat.set_shader_parameter("amount", show)
	mat.set_shader_parameter("drift", _cam_vel)
	mat.set_shader_parameter("light", 0.35 if time_of_day.PRESETS[time_of_day.index]["night"] > 0.9 and index == 2 else (0.62 if time_of_day.PRESETS[time_of_day.index]["night"] > 0.9 else 0.85))
	if index == 2:
		_sound.volume_db = lerpf(_sound.volume_db, -19.0 if _roof < 0.5 else -27.0, 1.0 - exp(-delta * 5.0))


func _material(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("amount", 1.0)
	m.set_shader_parameter("light", 0.85)
	m.set_shader_parameter("drift", Vector3.ZERO)
	return m


## `n` quads. Each carries its own random place in the box (as its normal) and which corner
## is which (as its UV); the shader does the rest.
static func _drop_mesh(n: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in n:
		var seed_at := Vector3(rng.randf(), rng.randf(), rng.randf())
		for c: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
			v.append(seed_at)
			uv.append(c)
		var b := i * 4
		idx.append_array([b, b + 1, b + 2, b, b + 2, b + 3])
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## Drops stay put in the world as you drive through them: each repeats every BOX metres,
## and the copy nearest the camera is the one drawn. Streaks lean and stretch with speed.
const RAIN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float amount = 1.0;
uniform float light = 0.85;
uniform vec3 drift;
const vec3 BOX = vec3(20.0, 11.0, 20.0);
varying float fade;
void vertex() {
	vec3 fall = vec3(1.2, -13.0 - VERTEX.x * 3.0, 0.5);
	vec3 p = VERTEX * BOX + fall * TIME;
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 mid = cam + clamp(drift * 0.12, vec3(-8.0), vec3(8.0));
	vec3 rel = mod(p - mid + BOX * 0.5, BOX) - BOX * 0.5;
	vec3 at = mid + rel;
	vec3 streak = (fall - drift) * 0.022;
	streak *= min(1.0, 1.3 / max(length(streak), 0.001));
	vec3 to_cam = cam - at;
	vec3 wide = normalize(cross(streak, to_cam) + vec3(0.0001)) * 0.009 * (0.6 + 0.12 * length(to_cam));
	at += streak * (UV.y - 0.5) + wide * (UV.x - 0.5) * 2.0;
	fade = smoothstep(0.8, 2.5, length(to_cam)) * (1.0 - smoothstep(7.5, 10.0, length(rel.xz)));
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
}
void fragment() {
	ALBEDO = vec3(0.8, 0.86, 0.95) * light;
	ALPHA = 0.42 * amount * fade * smoothstep(0.0, 0.5, UV.y);
}
"""
const SNOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float amount = 1.0;
uniform float light = 0.85;
uniform vec3 drift;
const vec3 BOX = vec3(26.0, 13.0, 26.0);
varying float fade;
void vertex() {
	vec3 fall = vec3(0.7, -1.5 - VERTEX.x * 0.9, 0.3);
	vec3 p = VERTEX * BOX + fall * TIME;
	p.x += sin(TIME * (0.7 + VERTEX.y) + VERTEX.z * 40.0) * 0.45;
	p.z += cos(TIME * (0.6 + VERTEX.z) + VERTEX.x * 40.0) * 0.45;
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 mid = cam + clamp(drift * 0.15, vec3(-10.0), vec3(10.0));
	vec3 rel = mod(p - mid + BOX * 0.5, BOX) - BOX * 0.5;
	vec3 at = mid + rel;
	float size = 0.022 + 0.022 * VERTEX.y;
	// At speed flakes smear into short streaks.
	vec3 smear = (fall - drift) * 0.012;
	smear *= min(1.0, 0.6 / max(length(smear), 0.001));
	vec3 to_cam = cam - at;
	vec3 along = length(smear) > size ? smear : normalize(cross(to_cam, vec3(1.0, 0.0, 0.01))) * size;
	vec3 wide = normalize(cross(along, to_cam) + vec3(0.0001)) * size;
	at += along * (UV.y - 0.5) * 2.0 + wide * (UV.x - 0.5) * 2.0;
	fade = smoothstep(0.8, 2.5, length(to_cam)) * (1.0 - smoothstep(9.5, 13.0, length(rel.xz)));
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
}
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	ALBEDO = vec3(1.0) * light;
	ALPHA = 0.85 * amount * fade * (1.0 - smoothstep(0.45, 1.0, d));
}
"""


## Two seconds of steady rain that loops.
static func _patter() -> AudioStreamWAV:
	var rate := 22050
	var n := rate * 2
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	var raw := PackedFloat32Array()
	raw.resize(n)
	var low := 0.0
	var lower := 0.0
	for i in n:
		var x := rng.randf_range(-1.0, 1.0)
		low = lerpf(low, x, 0.45)
		lower = lerpf(lower, x, 0.03)
		raw[i] = low * 0.35 + lower * 1.1
	for k in 260:  # drops close by
		var at := rng.randi() % (n - 400)
		var loud := rng.randf_range(0.05, 0.28)
		var pitch := rng.randf_range(900.0, 3200.0)
		for j in 220:
			raw[at + j] += sin(TAU * pitch * j / rate) * exp(-j * 0.03) * loud
	# Blend the end into the start so the loop has no click.
	var data := PackedByteArray()
	var m := n - 2000
	data.resize(m * 2)
	for i in m:
		var v := raw[i]
		if i < 2000:
			v = lerpf(raw[m + i], raw[i], i / 2000.0)
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 26000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = m
	return w
