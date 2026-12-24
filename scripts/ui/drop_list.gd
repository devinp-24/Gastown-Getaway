class_name DropList
extends Control
## The list that opens under a MenuSelector: every choice at once, over the rest of the
## screen. Click one (or Enter / A), or click away (or Esc / B) to keep what you had.
## It lives at the top of the menu tree so nothing covers it.

signal picked(index: int)
signal closed

const ROW := 40.0
const EDGE := 14.0

var _items: Array
var _index := 0
var _near: Rect2  # the selector's field, on screen
var _rows: Array[Button] = []
var _panel: PanelContainer


func _init(items: Array, index: int, near: Rect2) -> void:
	_items = items
	_index = index
	_near = near


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_panel = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.03, 0.04, 0.07, 0.98)
	box.border_color = UiKit.accent
	box.set_border_width_all(2)
	box.set_corner_radius_all(8)
	box.set_content_margin_all(5)
	box.shadow_color = Color(0, 0, 0, 0.5)
	box.shadow_size = 12
	_panel.add_theme_stylebox_override("panel", box)
	add_child(_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_panel.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	scroll.add_child(col)
	for i in _items.size():
		var b := _row(i)
		col.add_child(b)
		_rows.append(b)
	for i in _rows.size():
		var b := _rows[i]
		b.focus_neighbor_top = b.get_path_to(_rows[wrapi(i - 1, 0, _rows.size())])
		b.focus_neighbor_bottom = b.get_path_to(_rows[wrapi(i + 1, 0, _rows.size())])
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_next = b.focus_neighbor_bottom
		b.focus_previous = b.focus_neighbor_top
	_place(col)
	if _index < _rows.size():
		_rows[_index].grab_focus()


func rows() -> Array[Button]:
	return _rows


## Under the field if there's room, otherwise above it; long lists scroll.
func _place(col: Control) -> void:
	var screen := get_viewport_rect().size
	var want := _items.size() * ROW + 10.0
	var under := screen.y - _near.end.y - EDGE
	var over := _near.position.y - EDGE
	var below := want <= under or under >= over
	var h := minf(want, under if below else over)
	var w := maxf(_near.size.x, col.get_combined_minimum_size().x + 26.0)
	_panel.size = Vector2(w, h)
	_panel.position = Vector2(clampf(_near.position.x, EDGE, screen.x - w - EDGE),
			_near.end.y + 3.0 if below else _near.position.y - h - 3.0)


func _row(i: int) -> Button:
	var it: Dictionary = _items[i]
	var b := Button.new()
	b.text = String(it.get("text", ""))
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, ROW)
	b.add_theme_font_size_override("font_size", 23)
	for st in [["normal", Color(1, 1, 1, 0.0)], ["hover", UiKit.YELLOW], ["pressed", UiKit.YELLOW.darkened(0.2)],
			["focus", Color(UiKit.YELLOW, 0.22)]]:
		var s := StyleBoxFlat.new()
		s.bg_color = st[1]
		s.set_corner_radius_all(5)
		s.content_margin_left = 12
		s.content_margin_right = 12
		b.add_theme_stylebox_override(st[0], s)
	if it.get("locked", false):
		b.add_theme_color_override("font_color", UiKit.DIM)
	elif i == _index:
		b.add_theme_color_override("font_color", UiKit.YELLOW)
	if it.has("swatch"):
		var img := Image.create(24, 24, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		img.fill_rect(Rect2i(1, 1, 22, 22), Color(it["swatch"], 1.0))
		b.icon = ImageTexture.create_from_image(img)
	b.pressed.connect(func():
		picked.emit(i)
		close())
	return b


func close() -> void:
	if is_queued_for_deletion():
		return
	closed.emit()
	queue_free()


## Before anything else sees it, so Esc closes the list and not the screen behind.
func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		close()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		accept_event()
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			close()
