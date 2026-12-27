class_name Blitz
extends Node3D
## Blitz mode, as in Midtown Madness: drive through every checkpoint, in order,
## before the clock runs out. You pick the route. Races live in races/blitz.json
## (made by tools/make_races.py).

signal finished(race: Dictionary, success: bool, seconds: float)
signal checkpoint_passed(index: int, total: int)

## How close (horizontally) you must pass to a checkpoint, in metres.
const GATE_RADIUS := 14.0
## Races longer than this (metres) are easier on your car.
const TOUGH_AFTER := 3500.0
const GATE_HALF_SPAN := 9.0
const GATE_HEIGHT := 7.0
## Seconds each number of the countdown lasts when you restart.
const RESTART_BEAT := 0.55

var car: Node3D
var hud: CanvasLayer
var sfx: Node
var time_of_day: Node
var races: Array = []
## The race being run, or empty in free roam.
var race: Dictionary = {}
var running := false
var time_left := 0.0
var elapsed := 0.0
var next_index := 0
## Time of day picked in the menus (-1 = the race's own).
var time_choice := -1
var _gates: Array[Node3D] = []
## The police (scripts/police.gd), if there are any.
var police: Police
var props: StreetProps
## Records you, and races you against a ghost (scripts/ghost_race.gd).
var ghost: GhostRace
var _over := false
## The race ended because your car did.
var wrecked_out := false
var _quick := false  # a restart: a shorter countdown
var _run := 0  # bumps on every start/stop so stale countdowns give up
var _mat_next: StandardMaterial3D
var _mat_later: StandardMaterial3D
var _mat_beam: StandardMaterial3D
var _mat_finish: StandardMaterial3D


func _ready() -> void:
	races = _load_races()
	_mat_next = _glow(Color(1.0, 0.85, 0.15), 2.0)
	_mat_later = _glow(Color(0.3, 0.8, 1.0), 0.6)
	_mat_finish = _glow(Color(1.0, 1.0, 1.0), 1.5)
	_mat_beam = StandardMaterial3D.new()
	_mat_beam.albedo_color = Color(1.0, 0.85, 0.2, 0.28)
	_mat_beam.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_beam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_beam.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_beam.disable_fog = true


func races_file() -> String:
	return "res://races/blitz.json"


func _load_races() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string(races_file()))


func mode_id() -> String:
	return "blitz"


func in_race() -> bool:
	return not race.is_empty()


## Finished (or out of time), waiting for the results.
func at_finish() -> bool:
	return in_race() and _over


## Start race number i: put the car on the line, build the gates, count down.
func start(i: int) -> void:
	stop()
	_run += 1
	_over = false
	wrecked_out = false
	var run := _run
	var beat := RESTART_BEAT if _quick else 1.0
	_quick = false
	race = races[i].duplicate(true)
	race["index"] = i
	race["mode"] = mode_id()
	if time_of_day:
		time_of_day.apply(time_choice if time_choice >= 0 else int(race.get("time_of_day", 0)))
	_build_gates()
	next_index = 0
	time_left = float(race.get("time_limit", 0.0))
	elapsed = 0.0
	_line_up()
	if props:
		props.reset()
	if police:
		police.clear()
	car.repair()
	car.restore_after = restore_time()
	# A bump or two a minute shouldn't end a ten-minute race, so your car lasts longer in
	# the longer ones.
	car.armour = long_race()
	car.controls_enabled = false
	hud.set_race(race)
	if ghost:
		ghost.line_up(self)
	_update_gates()
	_push_hud()
	# 3, 2, 1, GO! (pauses with the game; gives up if the race was restarted)
	await get_tree().create_timer(0.6 * beat, false).timeout
	for n in [3, 2, 1]:
		if run != _run:
			return
		hud.toast(str(n), 0.9 * beat)
		sfx.beep()
		await get_tree().create_timer(beat, false).timeout
	if run != _run:
		return
	hud.toast("GO!", 1.0)
	sfx.beep(true)
	car.controls_enabled = true
	running = true
	if ghost:
		ghost.go()
	_go()


## Puts the car on the start line.
func _line_up() -> void:
	var s: Dictionary = race["start"]
	var p := Vector3(s["pos"][0], 0.0, s["pos"][1])
	var d := Vector2(s["dir"][0], s["dir"][1])
	car._teleport(car._surface_below(p + Vector3.UP * 3.0), atan2(-d.x, -d.y))


## GO! (for modes with more than one car)
func _go() -> void:
	pass


## Leave the race (back to free roam).
func stop() -> void:
	_run += 1
	running = false
	race = {}
	if ghost and ghost.mode == self:
		ghost.clear()
	if police:
		police.clear()
	for g in _gates:
		g.queue_free()
	_gates.clear()
	if car:
		if car.wrecked:
			car.repair()
		car.restore_after = 4.0
		car.armour = 1.0
		car.controls_enabled = true
	if hud:
		hud.set_race({})


func restart() -> void:
	if in_race():
		_quick = true
		start(int(race["index"]))


## Seconds until a wrecked car runs again (0: never, wrecking it loses the race).
func restore_time() -> float:
	return 0.0


## How much of each knock counts, by the length of the race.
func long_race() -> float:
	return clampf(TOUGH_AFTER / maxf(float(race.get("route_m", 0.0)), 1.0), 0.4, 1.0) if restore_time() <= 0.0 else 1.0


## Your car has had it.
func wreck() -> void:
	if running and restore_time() <= 0.0:
		wrecked_out = true
		_end(false)


func _physics_process(delta: float) -> void:
	if not running:
		return
	time_left -= delta
	elapsed += delta
	var cp: Dictionary = race["checkpoints"][next_index]
	var gate := _gates[next_index]
	var p: Vector3 = car.ball.global_position
	var flat := Vector2(p.x - gate.position.x, p.z - gate.position.z)
	if flat.length() < GATE_RADIUS and absf(p.y - gate.position.y) < 8.0:
		_pass_checkpoint()
	elif time_left <= 0.0:
		time_left = 0.0
		_end(false)
		return
	_push_hud()


func _pass_checkpoint() -> void:
	_gates[next_index].visible = false
	next_index += 1
	var total: int = race["checkpoints"].size()
	checkpoint_passed.emit(next_index, total)
	if next_index >= total:
		_end(true)
		return
	sfx.checkpoint()
	hud.toast("CHECKPOINT %d / %d" % [next_index, total], 1.2)
	_update_gates()


func _end(success: bool) -> void:
	running = false
	_over = true
	car.controls_enabled = false
	if success:
		sfx.finish()
		hud.toast("FINISHED!", 2.0)
	else:
		sfx.fail()
		hud.toast("WRECKED!" if wrecked_out else "TIME'S UP", 2.0)
	_push_hud()
	finished.emit(race, success, elapsed)


func _push_hud() -> void:
	if not in_race():
		return
	var cps: Array = race["checkpoints"]
	var i := mini(next_index, cps.size() - 1)
	hud.update_race(time_left, next_index, cps.size(), cps[i]["label"], _gates[i].position)


# --- Gates --------------------------------------------------------------------------

func _build_gates() -> void:
	var cps: Array = race["checkpoints"]
	for i in cps.size():
		var cp: Dictionary = cps[i]
		var pos := Vector3(cp["pos"][0], 0.0, cp["pos"][1])
		if cp.get("on_bridge", false):
			pos = car._surface_below(pos + Vector3.UP * 60.0)
		if cp.has("y"):
			pos.y = cp["y"]
		var half: float = cp.get("span", GATE_HALF_SPAN)
		var dir := Vector3(cp["dir"][0], 0.0, cp["dir"][1]).normalized()
		var gate := Node3D.new()
		gate.name = "Gate%d" % (i + 1)
		gate.position = pos
		# Local x spans the road; local z runs along it.
		gate.basis = Basis(Vector3.UP.cross(dir), Vector3.UP, dir)
		add_child(gate)
		_gates.append(gate)
		var last := i == cps.size() - 1
		for side in [-1.0, 1.0]:
			var pillar := _mesh_box(Vector3(0.6, GATE_HEIGHT, 0.6))
			pillar.position = Vector3(side * half, GATE_HEIGHT * 0.5, 0)
			pillar.name = "Pillar"
			gate.add_child(pillar)
		var banner := _mesh_box(Vector3(half * 2.0 + 0.6, 1.4, 0.4))
		banner.position = Vector3(0, GATE_HEIGHT, 0)
		banner.name = "Banner"
		gate.add_child(banner)
		for face in [1.0, -1.0]:
			var label := Label3D.new()
			label.text = _finish_text() if last else "%d  %s" % [i + 1, String(cp["label"]).to_upper()]
			label.font_size = 90
			label.pixel_size = 0.01
			label.outline_size = 12
			label.modulate = Color(0.05, 0.05, 0.08)
			label.outline_modulate = Color(1, 1, 1, 0.6)
			label.shaded = false
			label.position = Vector3(0, GATE_HEIGHT, face * 0.22)
			label.rotation.y = 0.0 if face > 0 else PI
			gate.add_child(label)
		# A tall light beam, so you can spot the next checkpoint over the buildings.
		var beam := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 2.5
		cyl.bottom_radius = 2.5
		cyl.height = 160.0
		cyl.radial_segments = 10
		cyl.rings = 1
		beam.mesh = cyl
		beam.material_override = _mat_beam
		beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		beam.position = Vector3(0, 80.0, 0)
		beam.name = "Beam"
		gate.add_child(beam)


func _finish_text() -> String:
	return "FINISH"


func _update_gates() -> void:
	for i in _gates.size():
		var g := _gates[i]
		var is_next := i == next_index
		var last := i == _gates.size() - 1
		# Show the next gate brightly and the one after faintly; hide the rest.
		g.visible = i >= next_index and i <= next_index + 1
		var mat := (_mat_finish if last else _mat_next) if is_next else _mat_later
		for c in g.get_children():
			if c is MeshInstance3D and c.name != "Beam":
				(c as MeshInstance3D).material_override = mat
		g.get_node("Beam").visible = is_next


func _mesh_box(size: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	mi.mesh = b
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _glow(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m
