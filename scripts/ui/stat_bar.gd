class_name StatBar
extends VBoxContainer
## A labelled stat: a thin line with an end dot and a yellow fill that slides to the value.

var _bar: _Line


func _init(title := "") -> void:
	add_theme_constant_override("separation", 2)
	add_child(UiKit.label(title, 22, UiKit.YELLOW, UiKit.BOLD))
	_bar = _Line.new()
	_bar.custom_minimum_size = Vector2(0, 16)
	add_child(_bar)


## 0..1, animated.
func set_value(v: float) -> void:
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_bar, "value", clampf(v, 0.03, 1.0), 0.45)


class _Line extends Control:
	var value := 0.0:
		set(v):
			value = v
			queue_redraw()

	func _draw() -> void:
		var y := size.y * 0.5
		var w := size.x - 8
		draw_line(Vector2(2, y - 7), Vector2(2, y + 4), UiKit.YELLOW, 3.0)
		draw_line(Vector2(2, y + 3), Vector2(w, y + 3), Color(UiKit.YELLOW, 0.75), 2.0)
		draw_circle(Vector2(w, y + 3), 5.0, UiKit.YELLOW)
		draw_rect(Rect2(6, y - 6, (w - 10) * value, 9), UiKit.YELLOW)
