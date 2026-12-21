class_name SkewPanel
extends Control
## A screen's big tilted colour panel: slightly skewed corners, a soft gradient, a thin
## frame line offset from the edge, and faint city blocks in the corner.

@export var colour := UiKit.ORANGE:
	set(v):
		colour = v
		queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func corners(inset := 0.0) -> PackedVector2Array:
	var w := size.x
	var h := size.y
	return PackedVector2Array([
		Vector2(14 + inset, 4 + inset), Vector2(w - inset, 22 + inset),
		Vector2(w - 18 - inset, h - inset), Vector2(inset, h - 12 - inset)])


func _draw() -> void:
	var pts := corners()
	# Drop shadow.
	var shadow := PackedVector2Array()
	for p in pts:
		shadow.append(p + Vector2(10, 14))
	draw_colored_polygon(shadow, Color(0, 0, 0, 0.35))
	# Gradient: lighter top left, deeper bottom right.
	var light := colour.lightened(0.12)
	var deep := colour.darkened(0.35)
	draw_polygon(pts, PackedColorArray([light, colour, deep, colour.darkened(0.15)]))
	# Faint city blocks in the lower left, like the original's illustrated buildings.
	var tint := Color(1, 1, 1, 0.07)
	var base := size.y - 14
	var x := 30.0
	for b in [[70, 230], [95, 300], [60, 180], [85, 250]]:
		draw_rect(Rect2(x, base - b[1], b[0], b[1]), tint)
		for wy in range(int(base - b[1]) + 18, int(base) - 20, 34):
			for wx in [x + 12, x + b[0] - 30]:
				draw_rect(Rect2(wx, wy, 16, 18), Color(1, 1, 1, 0.06))
		x += b[0] + 14
	# A sweeping curve across the panel.
	var curve := PackedVector2Array()
	for i in 33:
		var t := i / 32.0
		curve.append(Vector2(lerpf(size.x * 0.35, size.x - 20, t), lerpf(size.y - 20, size.y * 0.45, t * t)))
	draw_polyline(curve, Color(1, 1, 1, 0.06), 90.0)
	# Thin frame line, offset like a misprint.
	var frame := corners(-10.0)
	frame.append(frame[0])
	draw_polyline(frame, Color(UiKit.YELLOW, 0.75), 2.5, true)
