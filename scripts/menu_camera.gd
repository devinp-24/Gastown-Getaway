extends Camera3D
## Behind the title screen, the camera glides slowly around Vancouver's landmarks, cutting
## from one to the next with a fade. Each shot's whole arc is checked against buildings first.

## Landmark key, orbit radius, height above ground, height to look at.
const SHOTS := [
	["science_world", 190.0, 55.0, 25.0],
	["senakw_tower", 330.0, 70.0, 55.0],
	["canada_place", 300.0, 60.0, 15.0],
	["bc_place", 300.0, 85.0, 30.0],
	["burrard_tower", 210.0, 45.0, 22.0],
	["vancouver_house", 260.0, 70.0, 60.0],
	["lighthouse", 160.0, 35.0, 8.0],
	["steam_clock", 70.0, 22.0, 6.0],
]
const SHOT_SECONDS := 13.0
const ARC_SPEED := 0.055  # radians a second

var city: Node3D
var fade: ColorRect  # full-screen black, faded in and out around each cut
var _shots: Array = []  # [centre, radius, height, look_y, start angle, direction]
var _shot := -1
var _t := 0.0
var _running := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	fov = 58.0
	far = 16000.0
	near = 1.0


func start() -> void:
	if _shots.is_empty():
		_plan()
	_running = true
	make_current()
	_next(true)


## Holds the shot where it is: whoever stops it does the fading from here.
func stop() -> void:
	_running = false


func is_running() -> bool:
	return _running


## Works out each shot: where it orbits, and a starting angle whose whole arc is clear.
func _plan() -> void:
	var space := get_world_3d().direct_space_state
	for s in SHOTS:
		var centre := Vector3.ZERO
		var found := false
		for lm in city._data["landmarks"]:
			if lm["key"] == s[0]:
				centre += Vector3(lm["pos"][0], 0.0, lm["pos"][1])
				found = true
				if s[0] != "senakw_tower" and s[0] != "burrard_tower":
					break
		if not found:
			continue
		if s[0] in ["senakw_tower", "burrard_tower"]:
			var n := 0
			for lm in city._data["landmarks"]:
				if lm["key"] == s[0]:
					n += 1
			centre /= float(n)
		var arc := ARC_SPEED * SHOT_SECONDS
		var best := -1.0
		for k in 24:
			var a0 := k * TAU / 24.0
			var clear := true
			for j in 7:
				var a := a0 + arc * j / 6.0
				var eye: Vector3 = centre + Vector3(cos(a) * s[1], s[2], sin(a) * s[1])
				var look: Vector3 = centre + Vector3.UP * s[3]
				var q := PhysicsRayQueryParameters3D.create(look, eye, 1)
				var below := PhysicsRayQueryParameters3D.create(eye + Vector3.UP * 200.0, eye - Vector3.UP * 2.0, 1)
				if not space.intersect_ray(q).is_empty() or not space.intersect_ray(below).is_empty():
					clear = false
					break
			if clear:
				best = a0
				break
		if best >= 0.0:
			_shots.append([centre, s[1], s[2], s[3], best, 1.0 if randf() < 0.5 else -1.0])


func _next(first := false) -> void:
	if _shots.is_empty():
		return
	_shot = (_shot + 1) % _shots.size() if not first else randi() % _shots.size()
	_t = 0.0
	_place()


func _place() -> void:
	var s: Array = _shots[_shot]
	var a: float = s[4] + _t * ARC_SPEED * s[5]
	if s[5] < 0.0:
		a += ARC_SPEED * SHOT_SECONDS  # run the same clear arc backwards
	var centre: Vector3 = s[0]
	global_position = centre + Vector3(cos(a) * s[1], s[2] + _t * 0.6, sin(a) * s[1])
	look_at(centre + Vector3.UP * s[3], Vector3.UP)


func _process(delta: float) -> void:
	if not _running or _shots.is_empty():
		return
	_t += delta
	if _t >= SHOT_SECONDS:
		_next()
	_place()
	if fade:
		# Fade in at the start of a shot and out at its end.
		var edge := minf(_t, SHOT_SECONDS - _t)
		fade.modulate.a = clampf(1.0 - edge / 0.8, 0.0, 1.0)
