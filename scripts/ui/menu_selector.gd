class_name MenuSelector
extends Control
## "‹ [ value ▾ ] ›": pick one of a list. The arrows (or left/right, or the wheel) step
## through it; clicking the value (or Enter / A) opens the whole list (drop_list.gd).
## Items can be locked (shown, but marked and greyed).

signal changed(index: int)

var items: Array = []  # [{text, locked (bool), swatch (Color, optional)}]
var index := 0
var _field: PanelContainer
var _label: Label
var _swatch: ColorRect
var _style: StyleBoxFlat
var _style_focus: StyleBoxFlat
var _list: DropList


## Narrow selectors (several in a row) have a smaller drop-down mark.
var compact := false


func _init(list: Array = [], start := 0) -> void:
	items = list
	index = clampi(start, 0, maxi(list.size() - 1, 0))
	focus_mode = Control.FOCUS_ALL
	custom_minimum_size = Vector2(440, 52)


func _ready() -> void:
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	row.add_child(_arrow(-1))
	_field = PanelContainer.new()
	_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style = StyleBoxFlat.new()
	_style.bg_color = Color(1, 1, 1, 0.08)
	_style.border_color = Color(1, 1, 1, 0.38)
	_style.set_border_width_all(2)
	_style.set_corner_radius_all(6)
	_style.content_margin_left = 14
	_style.content_margin_right = 12
	_style_focus = _style.duplicate()
	_style_focus.border_color = UiKit.accent
	_style_focus.bg_color = Color(UiKit.accent, 0.2)
	_style_focus.set_border_width_all(3)
	_field.add_theme_stylebox_override("panel", _style)
	row.add_child(_field)
	var inner := HBoxContainer.new()
	inner.add_theme_constant_override("separation", 10)
	_field.add_child(inner)
	_swatch = ColorRect.new()
	_swatch.custom_minimum_size = Vector2(28, 28)
	_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(_swatch)
	_label = UiKit.label("", 25, UiKit.WHITE, UiKit.SEMI)
	_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	inner.add_child(_label)
	var drop := _Chevron.new()
	drop.direction = 0
	drop.colour = UiKit.WHITE
	drop.custom_minimum_size = Vector2(14, 14) if compact else Vector2(22, 22)
	drop.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(drop)
	if compact:
		inner.add_theme_constant_override("separation", 4)
		for st in [_style, _style_focus]:
			st.content_margin_left = 10
			st.content_margin_right = 6
	row.add_child(_arrow(1))
	focus_entered.connect(func(): _field.add_theme_stylebox_override("panel", _style_focus))
	focus_exited.connect(func(): _field.add_theme_stylebox_override("panel", _style))
	_refresh()


func set_items(list: Array, start := 0) -> void:
	items = list
	index = clampi(start, 0, maxi(list.size() - 1, 0))
	_refresh()


func current() -> Dictionary:
	return items[index] if index < items.size() else {}


func step(d: int) -> void:
	if items.is_empty():
		return
	index = wrapi(index + d, 0, items.size())
	_refresh()
	changed.emit(index)


func choose(i: int) -> void:
	if i == index or i < 0 or i >= items.size():
		return
	index = i
	_refresh()
	changed.emit(index)


## Opens the whole list, over everything else on the screen.
func open_list() -> DropList:
	if items.size() < 2 or is_instance_valid(_list):
		return _list
	var top: Control = self
	while top.get_parent_control():
		top = top.get_parent_control()
	_list = DropList.new(items, index, _field.get_global_rect())
	_list.picked.connect(choose)
	_list.closed.connect(func():
		_list = null
		if is_inside_tree():
			grab_focus())
	top.add_child(_list)
	return _list


func _exit_tree() -> void:
	if is_instance_valid(_list):
		_list.queue_free()


func _gui_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_left"):
		step(-1)
		accept_event()
	elif event.is_action_pressed("ui_right"):
		step(1)
		accept_event()
	elif event.is_action_pressed("ui_accept"):
		open_list()
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			open_list()
			accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			step(-1)
			accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			step(1)
			accept_event()


func _refresh() -> void:
	if _label == null:
		return
	var it := current()
	_label.text = String(it.get("text", ""))
	var locked: bool = it.get("locked", false)
	_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.45) if locked else UiKit.WHITE)
	_swatch.visible = it.has("swatch")
	if it.has("swatch"):
		_swatch.color = it["swatch"]


func _arrow(d: int) -> Control:
	var c := _Chevron.new()
	c.direction = d
	c.colour = UiKit.accent.lerp(UiKit.WHITE, 0.25)
	c.custom_minimum_size = Vector2(34, 40)
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			step(d))
	return c


## A drawn chevron: -1 left, 1 right, 0 down.
class _Chevron extends Control:
	var direction := 1
	var colour := UiKit.YELLOW

	func _draw() -> void:
		var c := size * 0.5
		var s := minf(size.x, size.y) * 0.32
		var pts: PackedVector2Array
		if direction == 0:
			pts = PackedVector2Array([c + Vector2(-s, -s * 0.5), c + Vector2(s, -s * 0.5), c + Vector2(0, s * 0.6)])
		else:
			var d := float(direction)
			pts = PackedVector2Array([c + Vector2(-s * 0.6 * d, -s * 1.3), c + Vector2(s * 0.8 * d, 0),
					c + Vector2(-s * 0.6 * d, s * 1.3)])
		draw_colored_polygon(pts, colour)
		pts.append(pts[0])
		draw_polyline(pts, Color(UiKit.INK, 0.6), 1.5, true)
