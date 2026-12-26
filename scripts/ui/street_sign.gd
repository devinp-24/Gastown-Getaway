class_name StreetSign
extends Control
## A yellow street-name sign on a pole, tilted, with marker lettering: "Water St."

var text := "Water St."
var tilt := -12.0
var font_size := 54


func _init(sign_text := "Water St.", angle := -12.0, size_px := 54) -> void:
	text = sign_text
	tilt = angle
	font_size = size_px
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	var w := UiKit.MARKER.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 60
	custom_minimum_size = Vector2(w, font_size * 1.6)
	pivot_offset = custom_minimum_size * 0.5
	rotation_degrees = tilt


func _draw() -> void:
	var w := size.x
	var h := font_size * 1.6
	# Pole, running down out of view, with a cap on top.
	var mid := Vector2(w * 0.42, 0)
	draw_line(mid + Vector2(0, -26), mid + Vector2(0, h + 150), Color(UiKit.YELLOW, 0.9), 5.0)
	draw_line(mid + Vector2(10, -26), mid + Vector2(10, h + 150), Color(UiKit.YELLOW, 0.55), 2.0)
	draw_circle(mid + Vector2(5, -30), 9.0, UiKit.YELLOW)
	# Plate with a dark edge.
	draw_rect(Rect2(Vector2(-4, -4), Vector2(w + 8, h + 8)), UiKit.INK)
	draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), UiKit.YELLOW.darkened(0.05))
	draw_rect(Rect2(Vector2(5, 5), Vector2(w - 10, h - 10)), Color(UiKit.INK, 0.6), false, 2.0)
	draw_string(UiKit.MARKER, Vector2(30, h * 0.5 + font_size * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, UiKit.INK)
