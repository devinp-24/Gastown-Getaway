class_name SkewPanel
extends Control
## A menu panel: dark glass with two corners cut off, edged in neon.

@export var colour := UiKit.YELLOW:
	set(v):
		colour = v
		queue_redraw()
@export var cut := 34.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func corners() -> PackedVector2Array:
	var w := size.x
	var h := size.y
	return PackedVector2Array([Vector2(cut, 0), Vector2(w, 0), Vector2(w, h - cut), Vector2(w - cut, h),
		Vector2(0, h), Vector2(0, cut)])


func _draw() -> void:
	var pts := corners()
	var tint := Color(0.025, 0.03, 0.05).lerp(colour, 0.13)
	var dark := Color(0.02, 0.025, 0.045)
	draw_polygon(pts, PackedColorArray([Color(tint, 0.9), Color(dark, 0.9), Color(dark, 0.94), Color(dark, 0.94),
		Color(dark, 0.94), Color(tint, 0.9)]))
	var ring := pts.duplicate()
	ring.append(pts[0])
	ring.append(pts[1])  # past the start, so the join is closed
	# The tube and its glow.
	for g in [[26.0, 0.035], [17.0, 0.06], [10.0, 0.11], [5.5, 0.4]]:
		draw_polyline(ring, Color(colour, g[1]), g[0], true)
	draw_polyline(ring, colour.lerp(Color.WHITE, 0.65), 2.0, true)
	# A short bright rule under the title's corner.
	draw_line(Vector2(38, 92), Vector2(150, 92), Color(colour, 0.9), 3.0, true)
