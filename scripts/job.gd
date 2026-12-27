class_name Job
extends Blitz
## Working for a living: what Taxi (taxi.gd) and Bus (bus_run.gd) have in common. You're given
## the vehicle for the job, people get in and out of it, they mind how you drive, and what
## counts is a score and not a time (its medals come with each job: see medals.gd).

const DOOR_GAP := 0.3  # how far from the bodywork people get in
## A knock harder than this (m/s, all at once) is one your passengers notice.
@export var bump := 3.5

var people: Pedestrians
var traffic: Traffic
## For the results: what menu.gd shows. Always has "score".
var result := {}

var _own: CarStats  # the car you came in
var _own_paint := Color(0, 0, 0, 0)
var _changing := false  # starting again: keep the job's car
var _moaned := 0.0
var _glow_mats := {}
var _said := {}


## What you drive.
func vehicle() -> CarStats:
	return null


func start(i: int) -> void:
	if not car.crashed.is_connected(_on_knock):
		car.crashed.connect(_on_knock)
	if car.stats != vehicle():
		if _own == null:
			_own = car.stats
			_own_paint = car.paint_override
		car.paint_override = Color(0, 0, 0, 0)
		car.swap_stats(vehicle())
	result = {"score": 0.0}
	_changing = true
	super.start(i)
	_changing = false


func stop() -> void:
	super.stop()
	_clear_up()
	if not _changing and _own:
		car.paint_override = _own_paint
		car.swap_stats(_own)
		_own = null


## Everything the job put in the street.
func _clear_up() -> void:
	pass


## A wreck costs you time, not the job.
func restore_time() -> float:
	return 5.0


func _update_gates() -> void:
	pass


func score() -> float:
	return float(result.get("score", 0.0))


func _finish_up(text: String) -> void:
	running = false
	_over = true
	car.controls_enabled = false
	result["score"] = score()
	var ok := Medals.worth(race["id"], score()) >= Medals.BRONZE
	if ok:
		sfx.finish()
	else:
		sfx.fail()
	hud.toast(text, 2.2)
	_push_hud()
	finished.emit(race, ok, elapsed)


func _on_knock(hit: float) -> void:
	if running and hit > bump:
		_jolt(hit)


## You hit something hard enough for them to notice.
func _jolt(_hit: float) -> void:
	pass


## A passenger speaks up (not too often, and not the same thing twice running).
func _moan(lines: Array, seconds := 1.4) -> void:
	if _moaned > 0.0:
		return
	_moaned = 2.6
	var key := String(lines[0])
	var i := randi() % lines.size()
	if i == int(_said.get(key, -1)):
		i = (i + 1) % lines.size()
	_said[key] = i
	hud.toast(lines[i], seconds)


## Where someone standing at `from` gets in or out: `ahead` metres in front of the middle.
func door(ahead: float, side: float) -> Vector3:
	return car.ball.global_position + car.forward() * ahead + car.right() * side * (car.stats.body_size.x * 0.5 + DOOR_GAP)


# --- Marking the spot ------------------------------------------------------------------------

## A low wall of light round a spot on the road, clear of the ground so nothing flickers.
func _halo(shape: PackedVector2Array, tall: float, colour: Color) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in shape.size():
		var a := shape[i]
		var b := shape[(i + 1) % shape.size()]
		var low := Color(1, 1, 1, 0.85)
		var high := Color(1, 1, 1, 0.0)
		for v: Array in [[a, 0.04, low], [b, 0.04, low], [b, tall, high], [a, 0.04, low], [b, tall, high], [a, tall, high]]:
			st.set_color(v[2])
			st.add_vertex(Vector3(v[0].x, v[1], v[0].y))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _light(colour)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _circle(r: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 24:
		out.append(Vector2.from_angle(TAU * i / 24.0) * r)
	return out


func _light(colour: Color) -> StandardMaterial3D:
	if not _glow_mats.has(colour):
		var m := StandardMaterial3D.new()
		m.albedo_color = colour
		m.vertex_color_use_as_albedo = true
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.disable_fog = true
		_glow_mats[colour] = m
	return _glow_mats[colour]


## A beam up over the roofs, to find it by.
func _beam(colour: Color, wide := 2.5, tall := 160.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = wide
	c.bottom_radius = wide
	c.height = tall
	c.radial_segments = 10
	c.rings = 1
	c.cap_top = false
	c.cap_bottom = false
	mi.mesh = c
	mi.material_override = _light(Color(colour, 0.28))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position.y = tall * 0.5
	return mi


## Words in the air that always face you. The nearer you are, the smaller they need to be.
func _words(text: String, colour: Color, y: float, size := 0.011) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = UiKit.BOLD
	l.font_size = 72
	l.pixel_size = size
	l.outline_size = 18
	l.modulate = colour
	l.outline_modulate = Color(0, 0, 0, 0.85)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.shaded = false
	l.no_depth_test = false
	l.position.y = y
	return l
