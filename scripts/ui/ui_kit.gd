class_name UiKit
extends RefCounted
## The look of the menus, to go with the rooftop at night: dark glass panels edged in neon,
## marker-pen titles like lit signs, pill buttons and big arrow buttons.

const MARKER := preload("res://fonts/PermanentMarker-Regular.ttf")
const BODY := preload("res://fonts/BarlowCondensed-Medium.ttf")
const SEMI := preload("res://fonts/BarlowCondensed-SemiBold.ttf")
const BOLD := preload("res://fonts/BarlowCondensed-Bold.ttf")

const YELLOW := Color(1.0, 0.85, 0.2)
const INK := Color(0.07, 0.06, 0.05)
const WHITE := Color(1, 1, 1)
const DIM := Color(1, 1, 1, 0.55)

const GREEN := Color(0.09, 0.5, 0.25)
const NIGHT := Color(0.06, 0.08, 0.14)

static var _theme: Theme
## The colour of the panel that's open.
static var accent := YELLOW


static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = BODY
	t.default_font_size = 22

	# Pill buttons: dark glass, yellow when hovered, yellow ring when focused (keyboard
	# and gamepad), pressed darker.
	t.set_stylebox("normal", "Button", pill(Color(0, 0, 0, 0.32), Color(1, 1, 1, 0.35), 2))
	t.set_stylebox("hover", "Button", pill(YELLOW, YELLOW, 2))
	t.set_stylebox("pressed", "Button", pill(YELLOW.darkened(0.2), YELLOW.darkened(0.2), 2))
	t.set_stylebox("disabled", "Button", pill(Color(0, 0, 0, 0.18), Color(1, 1, 1, 0.12), 2))
	var ring := pill(Color(0, 0, 0, 0), YELLOW, 3)
	ring.expand_margin_left = 3
	ring.expand_margin_right = 3
	ring.expand_margin_top = 3
	ring.expand_margin_bottom = 3
	t.set_stylebox("focus", "Button", ring)
	t.set_font("font", "Button", SEMI)
	t.set_font_size("font_size", "Button", 24)
	t.set_color("font_color", "Button", WHITE)
	t.set_color("font_hover_color", "Button", INK)
	t.set_color("font_pressed_color", "Button", INK)
	t.set_color("font_focus_color", "Button", YELLOW)
	t.set_color("font_hover_pressed_color", "Button", INK)
	t.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.3))

	t.set_color("font_color", "Label", WHITE)
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.45))
	t.set_constant("shadow_offset_x", "Label", 1)
	t.set_constant("shadow_offset_y", "Label", 2)

	# Sliders: a thin line with a yellow fill and a round knob, like the stat bars.
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.25)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	track.set_corner_radius_all(3)
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = YELLOW
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	var knob := knob_texture(Color(1, 1, 1))
	t.set_icon("grabber", "HSlider", knob)
	t.set_icon("grabber_highlight", "HSlider", knob_texture(YELLOW))
	var slider_focus := pill(Color(0, 0, 0, 0), YELLOW, 2)
	slider_focus.expand_margin_left = 8
	slider_focus.expand_margin_right = 8
	slider_focus.expand_margin_top = 8
	slider_focus.expand_margin_bottom = 8
	t.set_stylebox("focus", "HSlider", slider_focus)

	# Text boxes (your name, for ghosts).
	var box := pill(Color(1, 1, 1, 0.08), Color(1, 1, 1, 0.38), 2)
	box.set_corner_radius_all(6)
	box.content_margin_left = 14
	box.content_margin_right = 14
	var box_focus := box.duplicate() as StyleBoxFlat
	box_focus.border_color = YELLOW
	box_focus.set_border_width_all(3)
	t.set_stylebox("normal", "LineEdit", box)
	t.set_stylebox("focus", "LineEdit", box_focus)
	t.set_font("font", "LineEdit", SEMI)
	t.set_font_size("font_size", "LineEdit", 24)
	t.set_color("font_color", "LineEdit", WHITE)
	t.set_color("caret_color", "LineEdit", YELLOW)

	# Check boxes (Options).
	t.set_font("font", "CheckButton", SEMI)
	t.set_font_size("font_size", "CheckButton", 24)
	t.set_color("font_color", "CheckButton", WHITE)
	t.set_color("font_hover_color", "CheckButton", YELLOW)
	t.set_color("font_focus_color", "CheckButton", YELLOW)
	t.set_color("font_pressed_color", "CheckButton", WHITE)
	t.set_color("font_hover_pressed_color", "CheckButton", YELLOW)
	var empty := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "hover_pressed"]:
		t.set_stylebox(st, "CheckButton", empty)
	t.set_stylebox("focus", "CheckButton", slider_focus)
	_theme = t
	return t


static func pill(bg: Color, border: Color, width: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(40)
	s.content_margin_left = 22
	s.content_margin_right = 22
	s.content_margin_top = 6
	s.content_margin_bottom = 8
	s.anti_aliasing = true
	return s


static func knob_texture(c: Color) -> ImageTexture:
	var img := Image.create(22, 22, false, Image.FORMAT_RGBA8)
	for y in 22:
		for x in 22:
			var d := Vector2(x + 0.5 - 11, y + 0.5 - 11).length()
			var a := clampf(10.5 - d, 0.0, 1.0)
			var col := c if d < 8.0 else INK
			img.set_pixel(x, y, Color(col, a))
	return ImageTexture.create_from_image(img)


## A label in one of the menu fonts.
static func label(text: String, size := 22, colour := WHITE, font: Font = BODY) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	return l


## A title like a neon sign: white, in a glow of this colour.
static func title(text: String, size := 92, colour := YELLOW) -> Label:
	var l := label(text, size, WHITE, MARKER)
	l.add_theme_color_override("font_outline_color", Color(colour, 0.95))
	l.add_theme_constant_override("outline_size", 9)
	l.add_theme_color_override("font_shadow_color", Color(colour, 0.22))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 0)
	l.add_theme_constant_override("shadow_outline_size", 30)
	return l


## Small caps heading above a control ("Race Name", "Vehicle"...).
static func heading(text: String) -> Label:
	var l := label(text.to_upper(), 20, YELLOW, BOLD)
	l.add_theme_constant_override("line_spacing", 0)
	return l


static func button(text: String, action: Callable, min_width := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_width, 46)
	b.pressed.connect(action)
	return b


## A filled dark box for text and stats.
static func card(alpha := 0.28) -> PanelContainer:
	var p := PanelContainer.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, alpha)
	s.set_corner_radius_all(14)
	s.content_margin_left = 22
	s.content_margin_right = 22
	s.content_margin_top = 16
	s.content_margin_bottom = 18
	p.add_theme_stylebox_override("panel", s)
	return p
