extends CanvasLayer
## Full-screen city map (M / D-pad down). Shows landmarks and neighbourhoods;
## click a landmark to drive straight there.

signal travel(pos: Vector3, view: Dictionary)

const MAP_PIXELS := 1024
## The map is wide and nearly everything is at its two ends, so it has pages.
const PAGES := ["Downtown", "UBC", "Kits to Point Grey"]
const CAMPUS := Rect2(-10000, 1350, 2700, 2700)

## Where the job in hand wants you, if there is one: -> [[name, place, colour]].
var marks: Callable
var city: Node
var car: Node3D
var _root: Control
var _viewport: SubViewport
var _cam: Camera3D
var _image: TextureRect
var _marker: Polygon2D
var _labels: Control
var _was_paused := false
var _page := 0
var _turn := 0
var _taken: Array[Rect2] = []
var _tabs: Array[Button] = []


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_root.visible = false


func is_open() -> bool:
	return _root.visible


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("map"):
		toggle()
		get_viewport().set_input_as_handled()
	elif _root.visible and event.is_action_pressed("pause"):
		toggle()
		get_viewport().set_input_as_handled()
	elif _root.visible and (event.is_action_pressed("next_car") or event is InputEventJoypadButton and event.pressed
			and event.button_index in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]):
		var back: bool = event is InputEventJoypadButton and event.button_index == JOY_BUTTON_LEFT_SHOULDER
		turn_to(posmod(_page + (-1 if back else 1), PAGES.size()))
		get_viewport().set_input_as_handled()


func turn_to(page: int) -> void:
	_page = page
	_refresh()


## The part of the world on this page.
func _area() -> Rect2:
	return [city.core, CAMPUS, city.west][_page]


func toggle() -> void:
	if _root.visible:
		_root.visible = false
		get_tree().paused = _was_paused
		return
	_was_paused = get_tree().paused
	get_tree().paused = true
	_root.visible = true
	var at := Vector2(car.model.global_position.x, car.model.global_position.z)
	_page = 0 if city.core.has_point(at) else 1 if CAMPUS.has_point(at) else 2  # where you are
	_refresh()


func _refresh() -> void:
	_turn += 1
	var mine := _turn
	var b := _area()
	var size := maxf(b.size.x, b.size.y) * 1.02
	_cam.size = size
	for i in PAGES.size():
		_tabs[i].button_pressed = i == _page
	_cam.global_position = Vector3(b.get_center().x, 2500.0, b.get_center().y)
	city.show_all(true)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not RenderingServer.frame_post_draw.is_connected(_painted):
		RenderingServer.frame_post_draw.connect(_painted, CONNECT_ONE_SHOT)
	for c in _labels.get_children():
		c.queue_free()
	# Wait for the layout so the map image has its on-screen size.
	await get_tree().process_frame
	if mine != _turn or not is_open():
		return  # the page has been turned again since
	_taken.clear()
	for m: Array in (marks.call() if marks.is_valid() else []):
		if b.has_point(Vector2(m[1].x, m[1].z)):
			var l := _label("◆ " + String(m[0]), 17, m[2])
			_place(l, m[1])
	for pt in city.map_points():
		var spot := Vector2(pt[1].x, pt[1].z)
		if not b.has_point(spot) or _page == 2 and CAMPUS.has_point(spot):
			continue
		var btn := Button.new()
		btn.text = "● " + pt[0]
		btn.flat = true
		btn.add_theme_font_size_override("font_size", 15)
		btn.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
		btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
		btn.add_theme_color_override("font_outline_color", Color(0, 0, 0))
		btn.add_theme_constant_override("outline_size", 5)
		btn.pressed.connect(_go.bind(pt[1], pt[2]))
		_place(btn, pt[1])
	for p in city._data["places"]:
		if (p["kind"] == "neighbourhood" or p["kind"] == "suburb") and b.has_point(Vector2(p["pos"][0], p["pos"][1])):
			var l := _label(p["name"], 13, Color(1, 1, 1, 0.75))
			_place(l, Vector3(p["pos"][0], 0, p["pos"][1]))
	var p: Vector3 = car.model.global_position
	_marker.visible = b.has_point(Vector2(p.x, p.z))
	_marker.position = _to_map(p)
	_marker.rotation = -car.heading


func _painted() -> void:
	city.show_all(false)


func _go(pos: Vector3, view: Dictionary) -> void:
	toggle()
	travel.emit(pos, view)


func _place(c: Control, world: Vector3) -> void:
	_labels.add_child(c)
	c.position = _to_map(world) - Vector2(8, 10)
	# Names that would sit on top of each other shuffle down a little.
	var size := c.get_combined_minimum_size()
	for tries in 7:
		var box := Rect2(c.position + Vector2(0, size.y * 0.2), Vector2(size.x, size.y * 0.6))
		if not _taken.any(func(r: Rect2): return r.intersects(box)):
			break
		c.position.y += 8.0
	_taken.append(Rect2(c.position + Vector2(0, size.y * 0.25), Vector2(size.x, size.y * 0.5)))


## World position -> pixel position on the map image.
func _to_map(world: Vector3) -> Vector2:
	var b := _area()
	var size := maxf(b.size.x, b.size.y) * 1.02
	var rel := (Vector2(world.x, world.z) - b.get_center()) / size + Vector2(0.5, 0.5)
	return rel * _image.size


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.08, 0.12, 0.96)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(bg)

	_viewport = SubViewport.new()
	_viewport.size = Vector2i(MAP_PIXELS, MAP_PIXELS)
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_root.add_child(_viewport)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.rotation_degrees = Vector3(-90, 0, 0)
	_cam.far = 5000.0
	_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.1, 0.26, 0.36)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.7
	_cam.environment = env
	_viewport.add_child(_cam)
	_cam.current = true

	# Square map, as tall as the screen allows, centred.
	var holder := AspectRatioContainer.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.offset_top = 50
	holder.offset_bottom = -20
	_root.add_child(holder)
	_image = TextureRect.new()
	_image.texture = _viewport.get_texture()
	_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_image.stretch_mode = TextureRect.STRETCH_SCALE
	holder.add_child(_image)
	_labels = Control.new()
	_labels.set_anchors_preset(Control.PRESET_FULL_RECT)
	_image.add_child(_labels)
	_marker = Polygon2D.new()
	_marker.polygon = PackedVector2Array([Vector2(0, -14), Vector2(10, 11), Vector2(0, 5), Vector2(-10, 11)])
	_marker.color = Color(1.0, 0.2, 0.15)
	_image.add_child(_marker)

	var title := _label("VANCOUVER   ·   click a place to go there   ·   M or Esc to close", 20, Color(1, 1, 1))
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.grow_horizontal = Control.GROW_DIRECTION_BOTH
	title.position.y = 14
	_root.add_child(title)
	var group := ButtonGroup.new()
	var row := VBoxContainer.new()
	row.theme = UiKit.theme()
	row.add_theme_constant_override("separation", 10)
	row.position = Vector2(24, 60)
	for i in PAGES.size():
		var t := Button.new()
		t.text = PAGES[i]
		t.toggle_mode = true
		t.button_group = group
		t.focus_mode = Control.FOCUS_NONE
		t.custom_minimum_size = Vector2(210, 48)
		t.pressed.connect(turn_to.bind(i))
		row.add_child(t)
		_tabs.append(t)
	var hint := _label("Tab to switch", 15, Color(1, 1, 1, 0.7))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(hint)
	_root.add_child(row)
	var credit := _label("Map data © OpenStreetMap contributors", 12, Color(1, 1, 1, 0.7))
	credit.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	credit.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	credit.grow_vertical = Control.GROW_DIRECTION_BEGIN
	credit.position += Vector2(-12, -4)
	_root.add_child(credit)


func _label(t: String, size: int, c: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", c)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	l.add_theme_constant_override("outline_size", 5)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
