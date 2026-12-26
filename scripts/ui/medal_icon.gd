class_name MedalIcon
extends Control
## A medal on its ribbon (or just its outline, if you haven't won it).

var medal := Medals.NONE:
	set(v):
		medal = v
		queue_redraw()
## Drawn as an outline: there to be won.
var hollow := false:
	set(v):
		hollow = v
		queue_redraw()


func _init(which := Medals.NONE, tall := 30.0, empty := false) -> void:
	medal = which
	hollow = empty
	custom_minimum_size = Vector2(tall * 0.72, tall)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var k := custom_minimum_size.y
	var mid := Vector2(size.x * 0.5, size.y * 0.5 + k * 0.15)
	var r := k * 0.32
	var c: Color = Medals.COLOURS[medal]
	if medal == Medals.NONE or hollow:
		draw_arc(mid, r - 1.0, 0.0, TAU, 32, Color(c, 0.55 if medal != Medals.NONE else 0.25), 2.0, true)
		return
	for side: float in [-1.0, 1.0]:
		var top := mid + Vector2(side * k * 0.2, -k * 0.62)
		draw_colored_polygon(PackedVector2Array([top + Vector2(-k * 0.09, 0), top + Vector2(k * 0.09, 0),
				mid + Vector2(k * 0.09, -r * 0.5), mid + Vector2(-k * 0.09, -r * 0.5)]),
				Color(0.16, 0.4, 0.75) if side < 0.0 else Color(0.85, 0.2, 0.2))
	draw_circle(mid, r, c.darkened(0.35), true, -1.0, true)
	draw_circle(mid, r * 0.86, c, true, -1.0, true)
	var star := PackedVector2Array()
	for i in 10:
		star.append(mid + Vector2.UP.rotated(i * PI / 5.0) * r * (0.62 if i % 2 == 0 else 0.27))
	draw_colored_polygon(star, c.lightened(0.6))
