extends Node
## Midtown Madness let you pick the time of day. Press T (D-pad up) to cycle.
## Each preset sets the sun, sky, fog and how lit-up the city is.

signal changed(preset_name: String, night: float)

## name, sun elevation, sun direction (yaw), sun colour, sun energy, sky top, sky horizon,
## ambient energy, night amount (0 = day, 1 = full night)
const PRESETS := [
	{"name": "AFTERNOON", "elev": 48.0, "yaw": -35.0, "sun": Color(1.0, 0.97, 0.92), "energy": 0.95,
		"top": Color(0.3, 0.5, 0.8), "horizon": Color(0.74, 0.8, 0.88), "ambient": 0.45, "night": 0.0,
		"rock": Color(0.24, 0.32, 0.36), "snow": Color(0.82, 0.86, 0.9), "water": Color(0.07, 0.2, 0.27)},
	{"name": "SUNSET", "elev": 7.0, "yaw": -110.0, "sun": Color(1.0, 0.58, 0.32), "energy": 0.85,
		"top": Color(0.26, 0.3, 0.55), "horizon": Color(1.0, 0.56, 0.36), "ambient": 0.35, "night": 0.45,
		"rock": Color(0.3, 0.24, 0.32), "snow": Color(1.0, 0.72, 0.62), "water": Color(0.12, 0.14, 0.24)},
	{"name": "NIGHT", "elev": 38.0, "yaw": 60.0, "sun": Color(0.55, 0.65, 0.95), "energy": 0.28,
		"top": Color(0.01, 0.015, 0.05), "horizon": Color(0.08, 0.1, 0.18), "ambient": 0.6, "night": 1.0,
		"rock": Color(0.03, 0.04, 0.07), "snow": Color(0.18, 0.2, 0.26), "water": Color(0.02, 0.04, 0.07)},
	{"name": "SUNRISE", "elev": 9.0, "yaw": 95.0, "sun": Color(1.0, 0.78, 0.6), "energy": 0.8,
		"top": Color(0.42, 0.55, 0.82), "horizon": Color(0.98, 0.76, 0.66), "ambient": 0.38, "night": 0.25,
		"rock": Color(0.3, 0.32, 0.42), "snow": Color(0.98, 0.84, 0.8), "water": Color(0.1, 0.18, 0.28)},
]

var index := 0
var sun: DirectionalLight3D
var env: Environment
var city: Node


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("time_of_day") and not get_tree().paused:
		apply((index + 1) % PRESETS.size())


func apply(i: int) -> void:
	index = i
	var p: Dictionary = PRESETS[i]
	sun.rotation_degrees = Vector3(-p["elev"], p["yaw"], 0.0)
	sun.light_color = p["sun"]
	sun.light_energy = p["energy"]
	var sky := env.sky.sky_material as ProceduralSkyMaterial
	sky.sky_top_color = p["top"]
	sky.sky_horizon_color = p["horizon"]
	sky.ground_horizon_color = p["horizon"]
	sky.ground_bottom_color = (p["top"] as Color).darkened(0.4)
	env.ambient_light_energy = p["ambient"]
	env.fog_light_color = p["horizon"]
	var night: float = p["night"]
	# Neon and windows bloom a little after dark.
	env.glow_enabled = night > 0.3
	env.glow_intensity = 0.6 + night * 0.6
	env.glow_hdr_threshold = 1.0
	city.set_night(night)
	city.set_scenery_colours(p["rock"], p["snow"], p["water"])
	changed.emit(p["name"], night)
