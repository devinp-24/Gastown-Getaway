extends CanvasLayer
## On-screen display: speedometer, car name, mode, north-up minimap,
## controls help (F1) and the pause screen.

const MPH := 2.23694
const HELP := """Accelerate:  W / Up
Brake, reverse:  S / Down
Steer:  A, D / Left, Right
Handbrake slide:  Space
Horn:  H
Reset car:  R
Camera:  C
Change car:  Tab or 1-3
City map:  M
Time of day:  T
Show/hide help:  F1
Pause:  Esc

Map data © OpenStreetMap contributors"""

var car: Node3D
## The city, for street and neighbourhood names (optional).
var city: Node3D
var _speed: Label
var _street: Label
var _place := ""
var _name_timer := 0.0
var _car_name: Label
var _mode: Label
var _help: Label
var _pause: Control
var _map_viewport: SubViewport
var _map_cam: Camera3D
var _arrow: Polygon2D
var _map_timer := 0.0
var _toast: Label
var _toast_time := 0.0
var _help_time := 15.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func set_mode_text(t: String) -> void:
	_mode.text = t


## Brief message in the middle of the screen.
func toast(t: String, seconds := 1.6) -> void:
	_toast.text = t
	_toast_time = seconds


func hide_help() -> void:
	_help.visible = false
	_help_time = -1.0


func show_pause(on: bool) -> void:
	_pause.visible = on


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("toggle_help"):
		_help.visible = not _help.visible
		_help_time = -1.0
	if _help_time > 0.0:
		# The help hides itself after a while; F1 brings it back.
		_help_time -= delta
		if _help_time <= 0.0:
			_help.visible = false
	_toast_time -= delta
	_toast.modulate.a = clampf(_toast_time, 0.0, 1.0)
	if car == null or car.stats == null:
		return
	_speed.text = "%d" % roundi(absf(car.speed) * MPH)
	_name_timer -= delta
	if city and _name_timer <= 0.0:
		_name_timer = 0.25
		var p: Vector3 = car.model.global_position
		var street: String = city.street_at(p)
		if street != "":
			_street.text = street
		var place: String = city.place_at(p)
		if place != "" and place != _place:
			if _place != "" or _toast_time <= 0.0:
				toast(place.to_upper(), 2.8)
			_place = place
	_car_name.text = car.stats.display_name
	# Minimap: north-up, centred on the car, redrawn 20 times a second to save GPU.
	var p: Vector3 = car.model.global_position
	_map_cam.global_position = Vector3(p.x, p.y + 400.0, p.z)
	_arrow.rotation = -car.heading
	_map_timer -= delta
	if _map_timer <= 0.0:
		_map_timer = 0.05
		_map_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE



func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Speedometer, bottom right.
	var speed_box := VBoxContainer.new()
	speed_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	speed_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	speed_box.position = Vector2(-40, -40)
	speed_box.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(speed_box)
	_speed = _label("0", 64, HORIZONTAL_ALIGNMENT_RIGHT)
	speed_box.add_child(_speed)
	speed_box.add_child(_label("MPH", 18, HORIZONTAL_ALIGNMENT_RIGHT))
	_car_name = _label("", 20, HORIZONTAL_ALIGNMENT_RIGHT)
	speed_box.add_child(_car_name)

	# Mode, top centre.
	_mode = _label("CRUISE", 26, HORIZONTAL_ALIGNMENT_CENTER)
	_mode.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_mode.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_mode.position.y = 16
	root.add_child(_mode)

	# Controls help, top left.
	_help = _label(HELP, 15, HORIZONTAL_ALIGNMENT_LEFT)
	_help.position = Vector2(20, 18)
	root.add_child(_help)

	# Centre-screen messages.
	_toast = _label("", 40, HORIZONTAL_ALIGNMENT_CENTER)
	_toast.set_anchors_preset(Control.PRESET_CENTER)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.grow_vertical = Control.GROW_DIRECTION_BOTH
	_toast.position.y -= 120
	root.add_child(_toast)

	# Current street, bottom centre.
	_street = _label("", 24, HORIZONTAL_ALIGNMENT_CENTER)
	_street.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_street.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_street.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_street.position.y -= 30
	root.add_child(_street)

	_build_minimap(root)

	# Pause overlay.
	_pause = ColorRect.new()
	(_pause as ColorRect).color = Color(0, 0, 0, 0.55)
	_pause.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause.visible = false
	root.add_child(_pause)
	var pl := _label("PAUSED\n\nEsc  Resume\nQ  Quit", 36, HORIZONTAL_ALIGNMENT_CENTER)
	var credit := _label("Map data © OpenStreetMap contributors (ODbL)", 14, HORIZONTAL_ALIGNMENT_CENTER)
	credit.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	credit.grow_horizontal = Control.GROW_DIRECTION_BOTH
	credit.grow_vertical = Control.GROW_DIRECTION_BEGIN
	credit.position.y -= 16
	_pause.add_child(credit)
	pl.set_anchors_preset(Control.PRESET_FULL_RECT)
	pl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pause.add_child(pl)


func _build_minimap(root: Control) -> void:
	var size := 200
	var frame := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.6)
	style.set_border_width_all(3)
	style.border_color = Color(1, 1, 1, 0.8)
	style.set_content_margin_all(3)
	frame.add_theme_stylebox_override("panel", style)
	frame.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	frame.position = Vector2(24, -24)
	root.add_child(frame)

	var container := SubViewportContainer.new()
	container.custom_minimum_size = Vector2(size, size)
	container.stretch = true
	frame.add_child(container)
	_map_viewport = SubViewport.new()
	_map_viewport.size = Vector2i(size, size)
	_map_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_map_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_map_viewport.positional_shadow_atlas_size = 0
	container.add_child(_map_viewport)

	_map_cam = Camera3D.new()
	_map_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_map_cam.size = 260.0
	_map_cam.far = 900.0
	_map_cam.rotation_degrees = Vector3(-90, 0, 0)
	_map_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.12, 0.3, 0.42)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.6
	_map_cam.environment = env
	_map_viewport.add_child(_map_cam)
	_map_cam.current = true

	# Player arrow in the centre (the map moves, the arrow rotates).
	var overlay := Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.add_child(overlay)
	_arrow = Polygon2D.new()
	_arrow.polygon = PackedVector2Array([Vector2(0, -10), Vector2(7, 8), Vector2(0, 4), Vector2(-7, 8)])
	_arrow.color = Color(1.0, 0.2, 0.15)
	_arrow.position = Vector2(size, size) * 0.5
	overlay.add_child(_arrow)
	var north := _label("N", 14, HORIZONTAL_ALIGNMENT_CENTER)
	north.position = Vector2(size * 0.5 - 6, 2)
	overlay.add_child(north)


func _label(t: String, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.text = t
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", Color(1, 1, 1))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	l.add_theme_constant_override("outline_size", maxi(4, font_size / 6))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
