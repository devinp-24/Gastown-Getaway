class_name ArrowButton
extends Control
## The big round "next" button with a tilted caption ("Select Vehicle", "Go Drive!"), or
## the smaller "back" one. Mouse, Enter or the gamepad's A button.

signal pressed

var caption := ""
var forward := true
var _button: Button


func _init(text := "", is_forward := true) -> void:
	caption = text
	forward = is_forward


func _ready() -> void:
	# Only the oval itself takes clicks: this box also spans the caption, and would
	# swallow clicks meant for whatever is behind it (the Skill arrows, for one).
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var w := 190.0 if forward else 120.0
	var h := 74.0 if forward else 58.0
	custom_minimum_size = Vector2(w + 20, h + (46 if caption != "" else 0))
	if caption != "":
		var l := UiKit.label(caption, 34, UiKit.YELLOW, UiKit.MARKER)
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		l.add_theme_constant_override("shadow_offset_x", 2)
		l.add_theme_constant_override("shadow_offset_y", 3)
		l.rotation_degrees = 4.0
		l.position = Vector2(4, -6)
		add_child(l)
	_button = Button.new()
	_button.position = Vector2(10, custom_minimum_size.y - h)
	_button.size = Vector2(w, h)
	var bg := forward
	_button.add_theme_stylebox_override("normal", _oval(UiKit.YELLOW if bg else Color(0.75, 0.82, 1.0), UiKit.INK))
	_button.add_theme_stylebox_override("hover", _oval(Color(1, 0.95, 0.6), UiKit.INK))
	_button.add_theme_stylebox_override("pressed", _oval(UiKit.YELLOW.darkened(0.25), UiKit.INK))
	_button.add_theme_stylebox_override("disabled", _oval(Color(0.5, 0.5, 0.5, 0.6), Color(0, 0, 0, 0.6)))
	var ring := _oval(Color(0, 0, 0, 0), Color(1, 1, 1), 4)
	ring.expand_margin_left = 6
	ring.expand_margin_right = 6
	ring.expand_margin_top = 6
	ring.expand_margin_bottom = 6
	_button.add_theme_stylebox_override("focus", ring)
	_button.pressed.connect(func(): pressed.emit())
	add_child(_button)
	var arrows := _Arrows.new()
	arrows.forward = forward
	arrows.set_anchors_preset(Control.PRESET_FULL_RECT)
	arrows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_button.add_child(arrows)


func grab_button_focus() -> void:
	_button.grab_focus()


func set_disabled(off: bool) -> void:
	_button.disabled = off
	modulate.a = 0.5 if off else 1.0


func button() -> Button:
	return _button


func _oval(bg: Color, border: Color, width := 3) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(60)
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	s.shadow_offset = Vector2(4, 6)
	s.anti_aliasing = true
	return s


class _Arrows extends Control:
	var forward := true

	func _draw() -> void:
		var c := size * 0.5
		var h := size.y * 0.22
		var d := 1.0 if forward else -1.0
		var count := 2 if forward else 1
		for i in count:
			var off := (i - (count - 1) * 0.5) * h * 1.5 * d
			var tip := c + Vector2(off + h * 0.9 * d, 0)
			var pts := PackedVector2Array([tip, tip + Vector2(-h * 1.6 * d, -h), tip + Vector2(-h * 1.1 * d, 0),
					tip + Vector2(-h * 1.6 * d, h)])
			draw_colored_polygon(pts, UiKit.INK if forward else Color(0.15, 0.2, 0.45))
