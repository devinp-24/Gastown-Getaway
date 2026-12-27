extends CanvasLayer
class_name FrontEnd
## What's drawn over the rooftop menu (scripts/rooftop.gd): the shortcut bar along the
## bottom while you drive about, and the panel for whichever bay you've parked in: races,
## free roam, garage, records, options. Mouse, keyboard and gamepad all work, with or
## without driving. Main (scripts/main.gd) shows it at startup and from the pause menu.

## Start driving: {mode: "cruise"|"blitz"|"checkpoint"|"circuit", race, start, time, car, paint,
## traffic, pedestrians, police, opponents, level, laps}
signal go(setup: Dictionary)
## A key was pressed on the title screen.
signal title_done
signal quit_game
## Time of day picked for a race: previewed live around you.
signal time_preview(index: int)
signal weather_preview(index: int)
## A shortcut: open this bay without driving to it.
signal bay_wanted(which: String)
## A panel was closed: back to driving about.
signal panel_closed
## Changed your mind on the exit ramp.
signal stay
## The shortcut bar has the keys (so the car shouldn't).
signal bar_used(on: bool)
signal take_car
## The garage: show this car, or this colour, in the bay.
signal try_car(index: int)
signal try_paint(colour: Color)
signal try_rims(style: String)

const TIMES := ["Afternoon", "Sunset", "Night", "Sunrise"]
const OPPONENTS := [3, 5, 7]
const MAX_LAPS := 6
## Traffic, pedestrian and police settings: [label, density].
const DENSITIES := [["None", 0.0], ["Light", 0.45], ["Normal", 1.0], ["Heavy", 1.4]]
## Paint colours, named after Vancouver. The first is each car's own colour.
const PAINTS := [
	["Factory", Color(0, 0, 0, 0)],
	["Pearl White", Color(0.92, 0.92, 0.9)],
	["Midnight Black", Color(0.05, 0.05, 0.06)],
	["Seawall Silver", Color(0.62, 0.64, 0.67)],
	["English Bay Blue", Color(0.08, 0.26, 0.62)],
	["Harbour Teal", Color(0.0, 0.46, 0.5)],
	["Stanley Park Green", Color(0.09, 0.33, 0.18)],
	["Sunset Orange", Color(0.96, 0.42, 0.08)],
	["Gastown Brick", Color(0.56, 0.15, 0.1)],
	["Orca Red", Color(0.74, 0.05, 0.07)],
	["Taxi Yellow", Color(0.98, 0.76, 0.1)],
	["Cherry Blossom", Color(0.96, 0.62, 0.74)],
]
const MODES := [
	["cruise", "Free Roam", "No timer, no rules: just you and the city. Press M any time for the city map."],
	["blitz", "Blitz", "Swing through the checkpoints, in order, and make the finish before the clock runs out. Any route you like."],
	["checkpoint", "Checkpoint", "Race other drivers through the checkpoints, in order. First to the finish wins. Any route you like."],
	["circuit", "Circuit", "Laps of a closed course against other drivers. Barriers up, traffic out: nothing but racing."],
	["taxi", "Taxi", "Pick people up, get them there fast, and mind how you drive: they tip."],
	["bus", "Bus", "Drive a real city bus route. Stop on time, stop neatly, and go easy on the passengers."],
]

var cars: Array = []  # CarStats
var races: Array = []
var versus_races: Array = []  # Checkpoint races
var circuit_races: Array = []
var taxi_shifts: Array = []
var bus_routes: Array = []
var places: Array = []  # city.map_points(): [name, pos, view]
var sfx: Node

var mode := "cruise"
var race := 0
var versus_race := 0
var circuit_race := 0
var taxi_shift := 0
var bus_route := 0
var laps := 3
var opponents := 1  # index into OPPONENTS
var level := 0  # index into Versus.SKILLS
var start := 0
var time := 0
var weather := 0
var traffic := 2  # index into DENSITIES
var peds := 2
var police := 2
## The ghost to race: "mine", "off" or a friend's name (scripts/ghosts.gd).
var ghost := "mine"
var _ghost_sel: MenuSelector
var _time_sel: MenuSelector
var _weather_sel: MenuSelector
var car := 0
var _kept := 0  # the last car looked at that you own
var screen := ""

var _root: Control
var _fade: ColorRect
var _layer: Control
var _back: Callable
var _bar: Control
var _bar_held := false
var _prompt: Control
var _prompt_text: Label
var _going := false
var _record_tab := "blitz"
var _paint := {}  # car name -> paint index: PAINTS, then the hidden ones (Secrets.paints())
var _rims := {}  # car name -> the wheels it wears ("" or missing: its own)
var _first_focus: Control
var _confirm_reset := false
var _mode_button: Button  # the chosen mode on the Races screen


func _ready() -> void:
	layer = 8
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiKit.theme()
	add_child(_root)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.modulate.a = 0.0
	_layer = Control.new()
	var vignette := TextureRect.new()
	var grad := GradientTexture2D.new()
	grad.fill = GradientTexture2D.FILL_RADIAL
	grad.fill_from = Vector2(0.5, 0.45)
	grad.fill_to = Vector2(1.1, 1.1)
	grad.gradient = Gradient.new()
	grad.gradient.set_color(0, Color(0, 0, 0, 0.0))
	grad.gradient.set_color(1, Color(0, 0, 0, 0.32))
	vignette.texture = grad
	vignette.stretch_mode = TextureRect.STRETCH_SCALE
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(vignette)
	_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_layer)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_fade)  # over everything
	get_viewport().gui_focus_changed.connect(func(_c: Control):
		if is_open() and sfx:
			sfx.ui_move())
	_root.visible = false
	# A friend's ghosts dropped on the window, in the menus.
	get_window().files_dropped.connect(func(files: PackedStringArray):
		if is_open() and screen != "title":
			for f in files:
				if f.get_extension() == Ghosts.EXTENSION:
					say_added(Ghosts.add_friend(f)))


## The black ColorRect that quick cuts fade through.
func fade_rect() -> ColorRect:
	return _fade


func is_open() -> bool:
	return _root.visible


## Opens the menus: "title", "main" (driving about) or straight to a panel.
func open(at := "main") -> void:
	_load_choices()
	_going = false
	_fade.modulate.a = 0.0
	_root.visible = true
	show_screen(at)


func close() -> void:
	_root.visible = false
	_clear()
	screen = ""


func show_screen(which: String) -> void:
	match which:
		"title": _title()
		"main": _main()
		"races": _races()
		"cruise": _cruise()
		"garage": _garage()
		"controls": _controls()
		"options": _options()
		"records": _records()
		"leaving": _leaving()


func _unhandled_input(event: InputEvent) -> void:
	if not is_open() or _going:
		return
	if screen == "title":
		var any: bool = (event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton) \
				and event.is_pressed() and not event.is_echo()
		if any:
			get_viewport().set_input_as_handled()
			if sfx:
				sfx.ui_select()
			screen = "leaving title"  # once is enough
			title_done.emit()
		return
	if screen == "main":
		if event.is_action_pressed("pause") or (_bar_held and event.is_action_pressed("ui_cancel")):
			get_viewport().set_input_as_handled()
			_hold_bar(not _bar_held)
		elif event.is_action_pressed("take_car") and not _bar_held:
			take_car.emit()
		elif event is InputEventKey and event.pressed and not event.echo:
			var n: int = event.physical_keycode - KEY_1
			if n >= 0 and n < Rooftop.BAYS.size():
				get_viewport().set_input_as_handled()
				_pick(Rooftop.BAYS[n][0])
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		if _back.is_valid():
			_back.call()


# --- The title ------------------------------------------------------------------------

## What the game opens on: its name over the fly-by of Vancouver (menu_camera.gd). Any key
## goes up to the roof.
func _title() -> void:
	_clear()
	screen = "title"
	_back = Callable()
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", -26)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_layer.add_child(box)
	for part in [["Gastown", UiKit.YELLOW, -7.0, 0], ["Getaway", UiKit.WHITE, -4.0, 70]]:
		var l := UiKit.label(part[0], 150, part[1], UiKit.MARKER)
		l.add_theme_color_override("font_outline_color", UiKit.INK)
		l.add_theme_constant_override("outline_size", 16)
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		l.add_theme_constant_override("shadow_offset_x", 8)
		l.add_theme_constant_override("shadow_offset_y", 10)
		l.rotation_degrees = part[2]
		var holder := MarginContainer.new()
		holder.add_theme_constant_override("margin_left", part[3])
		holder.add_child(l)
		box.add_child(holder)
	var sub := UiKit.label("AN ARCADE CITY RACER   ·   VANCOUVER, BC", 26, UiKit.WHITE, UiKit.BOLD)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var sub_box := MarginContainer.new()
	sub_box.add_theme_constant_override("margin_top", 46)
	sub_box.add_child(sub)
	box.add_child(sub_box)

	var sign := StreetSign.new("Water St.", 9.0, 46)
	_anchor(sign, Vector2(1, 0), Vector2(-360, 120))
	_layer.add_child(sign)

	var press := UiKit.label("PRESS ANY KEY", 34, UiKit.YELLOW, UiKit.BOLD)
	press.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	press.anchor_left = 0.0
	press.anchor_right = 1.0
	press.anchor_top = 1.0
	press.anchor_bottom = 1.0
	press.offset_top = -100
	press.offset_bottom = -60
	_layer.add_child(press)
	var tw := press.create_tween().set_loops()
	tw.tween_property(press, "modulate:a", 0.25, 0.8)
	tw.tween_property(press, "modulate:a", 1.0, 0.8)
	_credit()
	_animate_in(box, 0.0, false)


# --- Driving about the roof -----------------------------------------------------------

## No panel open: only the shortcut bar, and a word about the car you've pulled up to.
func _main() -> void:
	_clear()
	screen = "main"
	_back = Callable()
	_bar_held = false
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_END
	col.add_theme_constant_override("separation", 10)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.anchor_left = 0.0
	col.anchor_right = 1.0
	col.anchor_top = 1.0
	col.anchor_bottom = 1.0
	col.offset_top = -200
	col.offset_bottom = -34
	_layer.add_child(col)
	_prompt = PanelContainer.new()
	var ps := UiKit.pill(Color(0.02, 0.03, 0.05, 0.86), UiKit.YELLOW, 2)
	ps.content_margin_left = 28
	ps.content_margin_right = 28
	_prompt.add_theme_stylebox_override("panel", ps)
	_prompt.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_prompt_text = UiKit.label("", 28, UiKit.WHITE, UiKit.SEMI)
	_prompt.add_child(_prompt_text)
	_prompt.modulate.a = 0.0
	col.add_child(_prompt)
	var pads := Input.get_connected_joypads().size() > 0
	var hint := UiKit.label("Drive into a bay to open it" + ("" if pads else "   ·   arrow keys or W A S D   ·   Esc for shortcuts"), 21,
			Color(1, 1, 1, 0.8), UiKit.SEMI)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(hint)
	_bar = HBoxContainer.new()
	_bar.add_theme_constant_override("separation", 10)
	_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_bar)
	var last := String(SaveData.setting("last_race_name", ""))
	if last != "" and String(SaveData.setting("race_kind", "")) != "":
		_chip("Race again: " + last, UiKit.YELLOW, again)
	for i in Rooftop.BAYS.size():
		var b: Array = Rooftop.BAYS[i]
		_chip("%d  %s" % [i + 1, String(b[1]).capitalize()], b[3], _pick.bind(b[0]))
	_chip("Quit", Rooftop.EXIT_RED, func(): quit_game.emit())
	_credit()


func _chip(text: String, c: Color, action: Callable) -> void:
	var b := UiKit.button(text, action)
	b.custom_minimum_size.y = 40
	b.focus_mode = Control.FOCUS_NONE  # the arrow keys drive, until Esc
	b.add_theme_font_size_override("font_size", 21)
	var s := UiKit.pill(Color(0.02, 0.03, 0.05, 0.72), Color(c, 0.9), 2)
	s.content_margin_left = 16
	s.content_margin_right = 16
	b.add_theme_stylebox_override("normal", s)
	var h := UiKit.pill(c, c, 2)
	h.content_margin_left = 16
	h.content_margin_right = 16
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("focus", h)
	b.add_theme_color_override("font_focus_color", UiKit.INK)
	_bar.add_child(b)


## The bar takes the keys (Esc or Start), or gives them back to the car.
func _hold_bar(on: bool) -> void:
	_bar_held = on
	for b: Button in _bar.get_children():
		b.focus_mode = Control.FOCUS_ALL if on else Control.FOCUS_NONE
	if on:
		(_bar.get_child(0) as Button).grab_focus()
	else:
		get_viewport().gui_release_focus()
	bar_used.emit(on)


func _pick(which: String) -> void:
	if _going:
		return
	if sfx:
		sfx.ui_select()
	if _bar_held:
		_hold_bar(false)
	bay_wanted.emit(which)


## You've pulled up to a parked car (or left it: -1).
func show_beside(i: int) -> void:
	if screen != "main" or not is_instance_valid(_prompt):
		return
	if i >= 0:
		var s: CarStats = cars[i]
		var key := "Y" if Input.get_connected_joypads().size() > 0 else "E"
		_prompt_text.text = "Press %s to take the %s" % [key, s.display_name] if Garage.is_open(s) else \
				"%s:  %s" % [s.display_name, Garage.needs(s)]
	var tw := _prompt.create_tween()
	tw.tween_property(_prompt, "modulate:a", 1.0 if i >= 0 else 0.0, 0.15)


## The same race (or cruise) as last time, straight away.
func again() -> void:
	mode = String(SaveData.setting("race_kind", "blitz"))
	_go()


## On the exit ramp.
func _leaving() -> void:
	var c := _frame(Rooftop.EXIT_RED, "Leaving?", 460, 330)
	screen = "leaving"
	_back = func(): stay.emit()
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	c.add_child(col)
	col.add_child(UiKit.label("Vancouver will still be here.", 28, UiKit.WHITE, UiKit.SEMI))
	col.add_child(_gap(6))
	var stay_b := UiKit.button("Stay a bit longer", func(): stay.emit(), 340)
	col.add_child(stay_b)
	col.add_child(UiKit.button("Quit the game", func(): quit_game.emit(), 340))
	stay_b.grab_focus.call_deferred()


## Out of a bay.
func _leave_bay() -> void:
	_main()
	panel_closed.emit()


# --- Panels ----------------------------------------------------------------------------

func _races() -> void:
	if mode == "cruise":
		mode = String(SaveData.setting("race_kind", "blitz"))
	var c := _frame(_bay_colour("races"), "Races", 800)
	screen = "races"
	_back = _leave_bay
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(col)
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 8)
	_mode_button = _tabs(col, MODES.slice(1), mode, func(which: String):
		mode = which
		_fill_race_side(side))
	_first_focus = _mode_button
	_conditions()
	col.add_child(side)
	_nav(_leave_bay, "Go Drive!", _go)
	_fill_race_side(side)
	time_preview.emit(time)
	weather_preview.emit(weather)


func _cruise() -> void:
	mode = "cruise"
	var c := _frame(_bay_colour("cruise"), "Free Roam", 720)
	screen = "cruise"
	_back = _leave_bay
	_mode_button = null
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 10)
	side.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(side)
	_conditions()
	_nav(_leave_bay, "Go Drive!", _go)
	_fill_race_side(side)
	_first_focus = side.find_children("*", "MenuSelector", true, false)[0]
	_first_focus.grab_focus.call_deferred()
	time_preview.emit(time)
	weather_preview.emit(weather)


## A row of choices of which one is lit. Returns the button of the one that is.
func _tabs(into: Control, list: Array, now: String, picked: Callable) -> Button:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	into.add_child(row)
	var group := ButtonGroup.new()
	var lit: Button
	for m in list:
		var b := Button.new()
		b.text = m[1]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 48)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 27)
		b.button_pressed = m[0] == now
		if m[0] == now:
			lit = b
		b.toggled.connect(func(on: bool):
			if on:
				if row.is_inside_tree():
					_mode_button = b
				picked.call(m[0]))
		row.add_child(b)
	return lit


## Time of day and weather, for whichever panel is being made.
func _conditions() -> void:
	_time_sel = MenuSelector.new(TIMES.map(func(t): return {"text": t}), time)
	_time_sel.changed.connect(func(i: int):
		time = i
		time_preview.emit(i))
	_weather_sel = MenuSelector.new(Weather.STATES.map(func(w): return {"text": w["name"]}), weather)
	_weather_sel.changed.connect(func(i: int):
		weather = i
		weather_preview.emit(i))


## The settings on the Races and Free Roam panels: depends on the mode.
func _fill_race_side(right: VBoxContainer) -> void:
	# The time and weather selectors move to the new page; the rest goes.
	_ghost_sel = null
	for sel in [_time_sel, _weather_sel]:
		if sel.get_parent():
			sel.get_parent().remove_child(sel)
	for ch in right.get_children():
		right.remove_child(ch)
		ch.queue_free()
	var desc := UiKit.label("", 22)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.custom_minimum_size = Vector2(500, 30)
	var info := UiKit.label("", 22, UiKit.WHITE, UiKit.SEMI)
	var tsel := _time_sel
	var lap_sel: MenuSelector = null
	if mode == "circuit":
		lap_sel = MenuSelector.new(range(1, MAX_LAPS + 1).map(func(n): return {"text": str(n)}), laps - 1)
		lap_sel.changed.connect(func(i: int): laps = i + 1)
	if mode != "cruise":
		var job := mode in ["taxi", "bus"]
		var versus := mode in ["checkpoint", "circuit"]
		var circuit := mode == "circuit"
		var list := _race_list(mode)
		right.add_child(UiKit.heading({"taxi": "Shift", "bus": "Route"}.get(mode, "Race Name")))
		var open := SaveData.unlocked(mode)
		var items: Array = []
		for i in list.size():
			items.append({"text": (String(list[i]["name"]) if mode == "bus" else "%d.  %s" % [i + 1, list[i]["name"]]) + ("   LOCKED" if i >= open else ""),
					"locked": i >= open})
		var sel := MenuSelector.new(items, _race_index())
		right.add_child(sel)
		right.add_child(desc)
		var line := HBoxContainer.new()
		right.add_child(line)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(info)
		var medals := HBoxContainer.new()
		medals.add_theme_constant_override("separation", 6)
		line.add_child(medals)
		if not job:
			_ghost_sel = MenuSelector.new([], 0)
			_ghost_sel.changed.connect(func(i: int): ghost = _ghost_sel.items[i]["who"])
		var update := func(i: int) -> void:
			match mode:
				"checkpoint": versus_race = i
				"circuit": circuit_race = i
				"taxi": taxi_shift = i
				"bus": bus_route = i
				_: race = i
			var r: Dictionary = list[i]
			var best := SaveData.best_time(r["id"])
			desc.text = String(r.get("blurb", MODES[1][2]))
			if i >= open and job:
				info.text = "Locked: win a medal in \"%s\" to open it." % list[i - 1]["name"]
			elif job:
				var top := SaveData.best_score(r["id"])
				var said := "   ·   best %s" % (Medals.say(r["id"], top) if top > 0.0 else "—")
				info.text = ("%d stops   ·   %.1f km   ·   about %d min" % [r["stops"].size(), r["route_m"] / 1000.0, ceili(float(r["stops"][-1]["due"]) / 60.0)]
						if mode == "bus" else "You drive the cab   ·   %d s on the clock" % int(r["clock"])) + said
			elif i >= open:
				info.text = ("Locked: finish top three in \"%s\" to open it." if versus else "Locked: win \"%s\" to open it.") % list[i - 1]["name"]
			elif circuit:
				var place := SaveData.best_place(r["id"])
				info.text = "%.1f km lap   ·   best %s%s" % [r["lap_m"] / 1000.0, Versus.ordinal(place) if place > 0 else "—",
					"   ·   best lap  " + Menu.clock(best) if best > 0.0 else ""]
			elif versus:
				var place := SaveData.best_place(r["id"])
				info.text = "%d checkpoints   ·   %.1f km   ·   best %s%s" % [
					r["checkpoints"].size(), r["route_m"] / 1000.0, Versus.ordinal(place) if place > 0 else "—",
					"  in  " + Menu.clock(best) if best > 0.0 else ""]
			else:
				info.text = "%d checkpoints   ·   %.1f km   ·   limit %s   ·   best %s" % [
					r["checkpoints"].size(), r["route_m"] / 1000.0, Menu.clock(float(r["time_limit"])),
					Menu.clock(best) if best > 0.0 else "—"]
			_show_medals(medals, r["id"])
			if not job:
				_fill_ghosts(r)
			_set_next_enabled(i < open)
		sel.changed.connect(func(i: int):
			update.call(i)
			# Each race has its own time of day; change it below if you like.
			time = int(list[i].get("time_of_day", 0))
			tsel.set_items(tsel.items, time)
			time_preview.emit(time)
			if circuit:
				laps = int(list[i]["laps"])
				lap_sel.set_items(lap_sel.items, laps - 1))
		update.call(_race_index())
	else:
		right.add_child(UiKit.heading("Start At"))
		var items: Array = [{"text": "Gastown (Water St.)"}]
		for p in places:
			items.append({"text": p[0]})
		var sel := MenuSelector.new(items, start)
		sel.changed.connect(func(i: int): start = i)
		right.add_child(sel)
		right.add_child(_gap(2))
		desc.text = MODES[0][2]
		right.add_child(desc)
		_set_next_enabled(true)
	# How busy the streets are, and the rest below that.
	right.add_child(_gap(2))
	var levels: Array = DENSITIES.map(func(d): return {"text": d[0]})
	# A circuit is closed to traffic, pedestrians and police, so it has laps to pick instead.
	var rows: Array = {
		"circuit": [["Time of Day", "Weather", "Ghost"], ["Laps", "Opponents", "Skill"]],
		"checkpoint": [["Time of Day", "Weather", "Ghost"], ["Opponents", "Skill"], ["Traffic", "Pedestrians", "Police"]],
		"blitz": [["Time of Day", "Weather", "Ghost"], ["Traffic", "Pedestrians", "Police"]],
	}.get(mode, [["Time of Day", "Weather"], ["Traffic", "Pedestrians", "Police"]])
	for names: Array in rows:
		var opts := HBoxContainer.new()
		opts.add_theme_constant_override("separation", 14)
		right.add_child(opts)
		for which: String in names:
			var col := VBoxContainer.new()
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			opts.add_child(col)
			col.add_child(UiKit.heading(which))
			var dsel: MenuSelector
			match which:
				"Time of Day":
					dsel = _time_sel
				"Weather":
					dsel = _weather_sel
				"Ghost":
					dsel = _ghost_sel
				"Laps":
					dsel = lap_sel
				"Traffic":
					dsel = MenuSelector.new(levels, traffic)
					dsel.changed.connect(func(i: int): traffic = i)
				"Pedestrians":
					dsel = MenuSelector.new(levels, peds)
					dsel.changed.connect(func(i: int): peds = i)
				"Police":
					dsel = MenuSelector.new(levels, police)
					dsel.changed.connect(func(i: int): police = i)
				"Opponents":
					dsel = MenuSelector.new(OPPONENTS.map(func(n): return {"text": str(n)}), opponents)
					dsel.changed.connect(func(i: int): opponents = i)
				"Skill":
					dsel = MenuSelector.new(Versus.SKILLS.map(func(sk): return {"text": sk["name"]}), level)
					dsel.changed.connect(func(i: int): level = i)
			dsel.custom_minimum_size = Vector2(150, 44)
			dsel.compact = names.size() > 2
			col.add_child(dsel)


## The times for each medal, the ones you've won lit up.
func _show_medals(row: HBoxContainer, id: String) -> void:
	for ch in row.get_children():
		row.remove_child(ch)
		ch.queue_free()
	var times := Medals.times(id)
	var won := Medals.won(id)
	for m in [Medals.GOLD, Medals.SILVER, Medals.BRONZE]:
		row.add_child(MedalIcon.new(m, 30.0, won < m))
		var l := UiKit.label(Medals.say(id, times[m - 1]), 22, Medals.COLOURS[m] if won >= m else UiKit.DIM, UiKit.SEMI)
		l.custom_minimum_size.x = 48
		row.add_child(l)


## Who there is to race on this course.
func _fill_ghosts(r: Dictionary) -> void:
	var t := Ghosts.best(Ghosts.mine(r))
	var list: Array = [{"text": "Off", "who": "off"}, {"text": "My best" if t > 0.0 else "None yet", "who": "mine"}]
	for name in Ghosts.friends():
		var theirs := Ghosts.best(Ghosts.friend(name, r))
		if theirs > 0.0:
			list.append({"text": "%s  %s" % [name, Menu.clock(theirs)], "who": name})
	var pick := 1
	for i in list.size():
		if list[i]["who"] == ghost:
			pick = i
	_ghost_sel.set_items(list, pick)


func _race_list(which: String) -> Array:
	return {"checkpoint": versus_races, "circuit": circuit_races, "taxi": taxi_shifts, "bus": bus_routes}.get(which, races)


## The race picked in the current mode.
func _race_index() -> int:
	return {"checkpoint": versus_race, "circuit": circuit_race, "taxi": taxi_shift, "bus": bus_route}.get(mode, race)


## Your cars and their colours. The car itself is out there in the bay.
func _garage() -> void:
	var c := _frame(_bay_colour("garage"), "Garage", 580)
	screen = "garage"
	_back = _leave_garage
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 9)
	right.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(right)
	right.add_child(UiKit.heading("Car"))
	if not Garage.is_open(cars[car]):
		car = 0
	_kept = car
	# (Secret cars stay a secret until you've found them.)
	var shown: Array = range(cars.size()).filter(func(i: int) -> bool: return cars[i].secret == "" or Garage.is_open(cars[i]))
	var car_sel := MenuSelector.new(shown.map(func(i): return {"locked": not Garage.is_open(cars[i]),
			"text": cars[i].display_name + ("" if Garage.is_open(cars[i]) else "   LOCKED")}), shown.find(car))
	right.add_child(car_sel)
	right.add_child(UiKit.heading("Colour"))
	var paint_sel := MenuSelector.new([], 0)
	right.add_child(paint_sel)
	# Wheels only come up once you've found some.
	var rim_ids: Array = [""] + Secrets.of(Secrets.RIMS).map(func(it: Array) -> String: return it[0]).filter(func(id: String) -> bool: return Secrets.has(id))
	var rim_sel := MenuSelector.new(rim_ids.map(func(id: String) -> Dictionary: return {"text": "Its own" if id == "" else Secrets.item(id)[2]}), 0)
	if rim_ids.size() > 1:
		right.add_child(UiKit.heading("Wheels"))
		right.add_child(rim_sel)
		right.add_theme_constant_override("separation", 6)
	else:
		rim_sel.queue_free()
	var desc_l := UiKit.label("", 23)
	desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_l.custom_minimum_size = Vector2(400, 92)
	desc_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	right.add_child(desc_l)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 28)
	grid.add_theme_constant_override("v_separation", 6)
	right.add_child(grid)
	var bars := {}
	for k in ["Power", "Top Speed", "Handling", "Weight", "Toughness"]:
		var b := StatBar.new(k)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(b)
		bars[k] = b
	_first_focus = car_sel

	var max_acc := 0.0
	var max_top := 0.0
	var max_grip := 0.0
	var max_steer := 0.0
	var max_mass := 0.0
	var max_tough := 0.0
	for s in cars:
		max_acc = maxf(max_acc, s.acceleration)
		max_top = maxf(max_top, s.top_speed_mph)
		max_grip = maxf(max_grip, s.grip)
		max_steer = maxf(max_steer, s.steer_rate)
		max_mass = maxf(max_mass, s.mass)
		max_tough = maxf(max_tough, s.toughness)

	var every_paint := all_paints()
	var paint_ids: Array = []  # what's on offer for this car, as places in all_paints()
	var paints_for := func(s: CarStats) -> Array:
		var out: Array = []
		paint_ids.clear()
		for pi in every_paint.size():
			var p: Array = every_paint[pi]
			if p.size() > 2 and not Secrets.has(p[2]) or s.fixed_paint and pi > 0:
				continue
			paint_ids.append(pi)
			var col: Color = p[1] if p[1].a > 0.0 else s.body_color
			out.append({"text": p[0] if p[1].a > 0.0 else ("One of a kind" if s.fixed_paint else "Factory (%s)" % _colour_name(s)), "swatch": col})
		return out
	var show_car := func(at: int, first: bool) -> void:
		var i: int = shown[at]
		car = i
		var s: CarStats = cars[i]
		var open := Garage.is_open(s)
		if open:
			_kept = i
		desc_l.text = s.description if open else Garage.needs(s)
		desc_l.add_theme_color_override("font_color", UiKit.WHITE if open else UiKit.YELLOW)
		var choices: Array = paints_for.call(s)
		paint_sel.set_items(choices, maxi(paint_ids.find(int(_paint.get(s.display_name, 0))), 0))
		if is_instance_valid(rim_sel) and rim_sel.is_inside_tree():
			rim_sel.set_items(rim_sel.items, maxi(rim_ids.find(_rims.get(s.display_name, "")), 0))
			rim_sel.modulate.a = 1.0 if open else 0.45
		paint_sel.modulate.a = 1.0 if open else 0.45
		if not first:
			try_car.emit(i)
		bars["Power"].set_value(s.acceleration / max_acc)
		bars["Top Speed"].set_value(s.top_speed_mph / max_top)
		bars["Handling"].set_value(0.5 * s.grip / max_grip + 0.5 * s.steer_rate / max_steer)
		bars["Weight"].set_value(sqrt(s.mass / max_mass))
		bars["Toughness"].set_value(sqrt(s.toughness / max_tough))
	car_sel.changed.connect(show_car.bind(false))
	paint_sel.changed.connect(func(pi: int):
		if Garage.is_open(cars[car]):
			_paint[cars[car].display_name] = paint_ids[pi]
			try_paint.emit(every_paint[paint_ids[pi]][1]))
	rim_sel.changed.connect(func(ri: int):
		if Garage.is_open(cars[car]):
			_rims[cars[car].display_name] = rim_ids[ri]
			try_rims.emit(rim_ids[ri]))
	(func(): show_car.call(shown.find(car), true)).call_deferred()
	var hint := UiKit.label("Drag to look around it", 19, UiKit.DIM)
	_anchor(hint, Vector2(0, 1), Vector2(28, -30))
	hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(hint)
	_nav(_leave_garage)


## Out with the car you've picked (or your last one, if it's still locked).
func _leave_garage() -> void:
	if car != _kept:
		car = _kept
		try_car.emit(car)
	_save_choices()
	_leave_bay()


func _controls() -> void:
	var back := _options
	var c := _frame(_bay_colour("options"), "Controls", 800)
	screen = "controls"
	_back = back
	var card := UiKit.card(0.3)
	card.set_anchors_preset(Control.PRESET_TOP_WIDE)
	c.add_child(card)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 60)
	grid.add_theme_constant_override("v_separation", 3)
	card.add_child(grid)
	for h in ["", "KEYBOARD", "GAMEPAD"]:
		grid.add_child(UiKit.label(h, 19, UiKit.YELLOW, UiKit.BOLD))
	for a in [["accelerate", "Accelerate"], ["brake", "Brake / reverse"], ["steer_left", "Steer left"],
			["steer_right", "Steer right"], ["handbrake", "Handbrake"], ["horn", "Horn / siren"], ["restart_race", "Restart race (hold)"],
			["reset_car", "Reset car"], ["take_car", "Take a parked car"], ["camera", "Change camera"], ["next_car", "Next car (Free roam)"],
			["time_of_day", "Time of day"], ["weather", "Weather (Free roam)"], ["map", "City map"], ["pause", "Pause"], ["next_track", "Next song"], ["toggle_help", "Help"],
			["show_fps", "Frame rate"]]:
		var keys: Array[String] = []
		var pads: Array[String] = []
		for e in InputMap.action_get_events(a[0]):
			if e is InputEventKey:
				keys.append(OS.get_keycode_string(e.physical_keycode))
			elif e is InputEventJoypadButton:
				pads.append(_pad_button(e.button_index))
			elif e is InputEventJoypadMotion:
				pads.append(_pad_axis(e.axis, e.axis_value))
		grid.add_child(UiKit.label(a[1], 20, UiKit.WHITE, UiKit.SEMI))
		grid.add_child(UiKit.label(" / ".join(keys), 20))
		grid.add_child(UiKit.label(" / ".join(pads), 20))
	_nav(back)


func _options() -> void:
	var c := _frame(_bay_colour("options"), "Options", 660)
	screen = "options"
	_back = _leave_bay
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(box)
	box.add_child(UiKit.heading("Sound"))
	var first: Control = null
	for b in [["Master", "Master volume"], ["Music", "Music"], ["Engine", "Engine"], ["Effects", "Effects"]]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 24)
		var l := UiKit.label(b[1], 24, UiKit.WHITE, UiKit.SEMI)
		l.custom_minimum_size = Vector2(180, 0)
		row.add_child(l)
		var s := HSlider.new()
		s.min_value = 0.0
		s.max_value = 1.0
		s.step = 0.05
		s.value = Settings.volume(b[0])
		s.custom_minimum_size = Vector2(300, 30)
		s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var pct := UiKit.label("%d%%" % roundi(s.value * 100), 22)
		s.value_changed.connect(func(v: float):
			Settings.set_volume(b[0], v)
			pct.text = "%d%%" % roundi(v * 100)
			if sfx:
				sfx.ui_move())
		row.add_child(s)
		row.add_child(pct)
		box.add_child(row)
		if first == null:
			first = s
	box.add_child(_gap(6))
	box.add_child(UiKit.heading("Display"))
	var full := CheckButton.new()
	full.text = "Fullscreen"
	full.button_pressed = Settings.fullscreen()
	full.toggled.connect(func(on: bool): Settings.set_fullscreen(on))
	var display := HBoxContainer.new()
	display.add_theme_constant_override("separation", 40)
	box.add_child(display)
	display.add_child(full)
	var vs := CheckButton.new()
	vs.text = "VSync (no tearing)"
	vs.button_pressed = Settings.vsync()
	vs.toggled.connect(func(on: bool): Settings.set_vsync(on))
	display.add_child(vs)
	box.add_child(_gap(6))
	box.add_child(UiKit.heading("Cars"))
	var every := CheckButton.new()
	every.text = "Unlock all cars"
	every.button_pressed = Garage.unlock_all()
	every.toggled.connect(func(on: bool): SaveData.set_setting("unlock_all_cars", on))
	every.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(every)
	box.add_child(_gap(2))
	var keys := UiKit.button("Controls", _controls, 220)
	keys.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(keys)
	_first_focus = first
	_nav(_leave_bay)


func _records() -> void:
	var c := _frame(_bay_colour("records"), "Records", 830)
	screen = "records"
	_back = _leave_bay
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	col.set_anchors_preset(Control.PRESET_TOP_WIDE)
	c.add_child(col)
	var table := VBoxContainer.new()
	table.custom_minimum_size.y = 350
	table.add_theme_constant_override("separation", 8)
	var reset := UiKit.button("Reset progress", func(): pass, 220)
	_first_focus = _tabs(col, MODES.slice(1) + [["ghosts", "Ghosts"], ["collection", "Hidden"]], _record_tab, func(which: String):
		_record_tab = which
		_fill_records(table)
		reset.visible = which not in ["ghosts", "collection"])
	col.add_child(table)
	_fill_records(table)
	_confirm_reset = false
	reset.visible = _record_tab not in ["ghosts", "collection"]
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset.pressed.connect(func():
		if not _confirm_reset:
			_confirm_reset = true
			reset.text = "Press again to wipe all records"
		else:
			SaveData.reset()
			_save_choices()
			_records())
	col.add_child(reset)
	_nav(_leave_bay)


## What's hidden in the city: what you've found, and a clue to each of the rest.
func _fill_collection(into: VBoxContainer) -> void:
	var every := Secrets.all()
	var got := every.filter(func(it: Array) -> bool: return Secrets.has(it[0])).size()
	var top := HBoxContainer.new()
	into.add_child(top)
	var n := UiKit.label("%d of %d found" % [got, every.size()], 24, UiKit.YELLOW, UiKit.BOLD)
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(n)
	top.add_child(UiKit.label("Listen for the chime in Free Roam", 20, UiKit.DIM))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 372
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.focus_mode = Control.FOCUS_ALL
	into.add_child(scroll)
	# The arrow keys and the stick scroll it too.
	scroll.gui_input.connect(func(e: InputEvent) -> void:
		for step: Array in [["ui_down", 60], ["ui_up", -60]]:
			if e.is_action_pressed(step[0], true):
				var was := scroll.scroll_vertical
				scroll.scroll_vertical += step[1]
				if scroll.scroll_vertical != was:
					scroll.accept_event())
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 1)
	scroll.add_child(list)
	var kind := ""
	for it: Array in every:
		if it[1] != kind:
			kind = it[1]
			list.add_child(UiKit.label({"car": "CARS", "paint": "PAINTS", "rims": "WHEELS"}[kind], 19, UiKit.YELLOW, UiKit.BOLD))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		list.add_child(row)
		var open := Secrets.has(it[0])
		var chip := ColorRect.new()
		chip.custom_minimum_size = Vector2(16, 16)
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chip.color = (Secrets.PAINTS[it[0]][0] if kind == "paint" else UiKit.GREEN) if open else Color(1, 1, 1, 0.12)
		row.add_child(chip)
		var who := UiKit.label(it[2] if open else "???", 23, UiKit.WHITE if open else UiKit.DIM, UiKit.SEMI)
		who.custom_minimum_size.x = 168
		row.add_child(who)
		var clue := UiKit.label("Found" if open else it[5], 21, UiKit.DIM if open else UiKit.WHITE)
		clue.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		clue.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(clue)


func _fill_records(into: VBoxContainer) -> void:
	for ch in into.get_children():
		into.remove_child(ch)
		ch.queue_free()
	var which := _record_tab
	if which == "ghosts":
		_fill_sharing(into)
		return
	if which == "collection":
		_fill_collection(into)
		return
	var job: bool = which in ["taxi", "bus"]
	var versus: bool = which in ["checkpoint", "circuit"]
	var list := _race_list(which)
	var ids: Array = list.map(func(r): return r["id"])
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	into.add_child(top)
	var won := UiKit.label("%d of %d won" % [SaveData.firsts(ids) if versus else (ids.filter(func(id): return Medals.won(id) > 0).size() if job else SaveData.wins(ids)), list.size()], 24,
			UiKit.YELLOW, UiKit.BOLD)
	won.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(won)
	var tally := Medals.tally(list)
	for m in [Medals.GOLD, Medals.SILVER, Medals.BRONZE]:
		top.add_child(MedalIcon.new(m, 30.0, tally[m] == 0))
		top.add_child(UiKit.label(str(tally[m]), 24, Medals.COLOURS[m] if tally[m] > 0 else UiKit.DIM, UiKit.BOLD))
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 26)
	grid.add_theme_constant_override("v_separation", 3)
	into.add_child(grid)
	for h in [{"taxi": "SHIFT", "bus": "ROUTE"}.get(which, "RACE"), "BEST" if job else ("BEST LAP" if which == "circuit" else "BEST TIME"), "MEDAL", "NEXT MEDAL",
			{"taxi": "CLOCK", "bus": "STOPS"}.get(which, "PLACE" if versus else "LIMIT")]:
		grid.add_child(UiKit.label(h, 19, UiKit.YELLOW, UiKit.BOLD))
	var open := SaveData.unlocked(which)
	for i in list.size():
		var r: Dictionary = list[i]
		var best := SaveData.best_score(r["id"]) if job else SaveData.best_time(r["id"])
		var place := SaveData.best_place(r["id"])
		var n := UiKit.label(("%s" % r["name"]) if which == "bus" else "%d. %s" % [i + 1, r["name"]], 25, UiKit.WHITE if i < open else UiKit.DIM, UiKit.SEMI)
		n.custom_minimum_size.x = 250
		grid.add_child(n)
		grid.add_child(UiKit.label((Medals.say(r["id"], best) if job else Menu.clock(best)) if best > 0.0 else ("—" if i < open else "Locked"), 25,
				UiKit.YELLOW if best > 0.0 else UiKit.DIM))
		var got := Medals.won(r["id"])
		var icon := MedalIcon.new(got, 27.0)
		icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		grid.add_child(icon)
		if got == Medals.GOLD:
			grid.add_child(UiKit.label("—", 25, UiKit.DIM))
		else:
			var next := HBoxContainer.new()
			next.add_theme_constant_override("separation", 6)
			next.add_child(MedalIcon.new(got + 1, 22.0, true))
			next.add_child(UiKit.label(Medals.say(r["id"], Medals.times(r["id"])[got]), 25, UiKit.WHITE if i < open else UiKit.DIM))
			grid.add_child(next)
		if job:
			grid.add_child(UiKit.label(str(r["stops"].size()) if which == "bus" else "%d s" % int(r["clock"]), 25))
		elif versus:
			grid.add_child(UiKit.label(Versus.ordinal(place) if place > 0 else "—", 25, UiKit.YELLOW if place == 1 else UiKit.WHITE))
		else:
			grid.add_child(UiKit.label(Menu.clock(float(r["time_limit"])), 25))


## Sending your ghosts to friends, and racing theirs.
func _fill_sharing(into: VBoxContainer) -> void:
	var all := races + versus_races + circuit_races
	var have := all.filter(func(r): return not Ghosts.mine(r).is_empty()).size()
	var say := UiKit.label("", 22, UiKit.YELLOW, UiKit.SEMI)
	say.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	say.custom_minimum_size = Vector2(560, 58)
	var intro := UiKit.label("Your best run of every race is saved as a ghost to race against. Send yours to a friend, add theirs, then pick who to race under Ghost on the Races screen.", 22)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(560, 86)
	into.add_child(intro)
	var me := HBoxContainer.new()
	me.add_theme_constant_override("separation", 14)
	into.add_child(me)
	me.add_child(UiKit.label("Your name", 24, UiKit.WHITE, UiKit.SEMI))
	var name_box := LineEdit.new()
	name_box.text = Ghosts.my_name()
	name_box.max_length = Ghosts.NAME_LENGTH
	name_box.custom_minimum_size = Vector2(230, 44)
	name_box.text_changed.connect(func(t: String): SaveData.set_setting("player_name", Ghosts.tidy_name(t)))
	me.add_child(name_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	into.add_child(row)
	var send := UiKit.button("Save my ghosts to send (%d)" % have, func():
		_pick_file(true, func(path: String):
			var n := Ghosts.share(path, all)
			if n < 0:
				say.text = "That didn't work. Try another folder."
			else:
				say.text = "Saved %d ghost%s as \"%s\". Send that file to your friend." % [n, "" if n == 1 else "s", path.get_file()]
				OS.shell_show_in_file_manager(path)))
	send.disabled = have == 0
	row.add_child(send)
	row.add_child(UiKit.button("Add a friend's ghosts", func():
		_pick_file(false, func(path: String): say_added(Ghosts.add_friend(path)))))
	into.add_child(say)
	say.text = _said
	_said = ""
	if have == 0 and say.text == "":
		say.text = "Finish a race and your first ghost will be here."
	for name in Ghosts.friends():
		var f := HBoxContainer.new()
		f.add_theme_constant_override("separation", 14)
		var l := UiKit.label("%s   ·   %d race%s" % [name, Ghosts.count(name), "" if Ghosts.count(name) == 1 else "s"], 24, UiKit.WHITE, UiKit.SEMI)
		l.custom_minimum_size.x = 340
		f.add_child(l)
		var b := UiKit.button("Remove", func():
			Ghosts.forget_friend(name)
			_records())
		b.add_theme_font_size_override("font_size", 20)
		b.custom_minimum_size.y = 36
		f.add_child(b)
		into.add_child(f)


var _said := ""


## After adding a friend's file (from the button, or dropped on the window).
func say_added(done: Dictionary) -> void:
	_said = done["error"] if done.has("error") else "Added %s: %d race%s to beat." % [done["name"], done["count"], "" if done["count"] == 1 else "s"]
	_record_tab = "ghosts"
	if screen == "records":
		_records()
	else:
		bay_wanted.emit("records")


## The computer's own window for picking a file.
func _pick_file(save: bool, then: Callable) -> void:
	var file := "%s.%s" % [(Ghosts.my_name() + " ghosts").validate_filename(), Ghosts.EXTENSION]
	var filters := PackedStringArray(["*.%s;Gastown Getaway ghosts" % Ghosts.EXTENSION])
	var folder := OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP if save else OS.SYSTEM_DIR_DOWNLOADS)
	var picked := func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
		if ok and not paths.is_empty():
			var path := paths[0]
			if save and path.get_extension() != Ghosts.EXTENSION:
				path += "." + Ghosts.EXTENSION
			then.call(path)
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		DisplayServer.file_dialog_show("Save your ghosts" if save else "Add a friend's ghosts", folder, file if save else "", false,
				DisplayServer.FILE_DIALOG_MODE_SAVE_FILE if save else DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, picked)
		return
	var d := FileDialog.new()
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.file_mode = FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE
	d.filters = filters
	d.current_dir = folder
	if save:
		d.current_file = file
	d.file_selected.connect(func(path: String): picked.call(true, PackedStringArray([path]), 0))
	d.visibility_changed.connect(func():
		if not d.visible:
			d.queue_free())
	add_child(d)
	d.popup_centered(Vector2i(900, 600))


# --- Building blocks -------------------------------------------------------------

func _bay_colour(which: String) -> Color:
	for b in Rooftop.BAYS:
		if b[0] == which:
			return b[3]
	return UiKit.YELLOW


## A panel down the right-hand side, edged in neon; your car's on the left. Returns the
## content area.
func _frame(colour: Color, title: String, wide: float, tall := 0.0) -> Control:
	_clear()
	UiKit.accent = colour
	var panel := SkewPanel.new()
	panel.colour = colour
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.anchor_left = 1.0
	panel.offset_left = -wide - 30
	panel.offset_top = 26
	panel.offset_right = -30
	panel.offset_bottom = -28
	if tall > 0.0:  # just as deep as it needs to be
		panel.anchor_bottom = 0.0
		panel.offset_bottom = 26 + tall
	_layer.add_child(panel)
	var t := UiKit.title(title, 64, colour)
	t.rotation = 0.0
	t.position = Vector2(34, 8)
	panel.add_child(t)
	var content := Control.new()
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 38
	content.offset_top = 108
	content.offset_right = -38
	content.offset_bottom = -20
	panel.add_child(content)
	_credit()
	_animate_in(panel)
	return content


## Bottom-right arrows: back, and optionally a big "next" with a caption.
func _nav(back: Callable, caption := "", next := Callable()) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE  # see arrow_button.gd
	_anchor(row, Vector2(1, 1), Vector2(-58, -50))
	row.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(row)
	var b := ArrowButton.new("", false)
	b.size_flags_vertical = Control.SIZE_SHRINK_END
	b.pressed.connect(func():
		if sfx:
			sfx.ui_select()
		back.call())
	b.name = "Back"
	row.add_child(b)
	if next.is_valid():
		var n := ArrowButton.new(caption, true)
		n.name = "Next"
		n.pressed.connect(func():
			if sfx:
				sfx.ui_select()
			next.call())
		row.add_child(n)
	if _first_focus == null or not is_instance_valid(_first_focus):
		_first_focus = (row.get_node("Next") as ArrowButton).button() if next.is_valid() else b.button()
	var f := _first_focus
	(func(): if is_instance_valid(f): f.grab_focus()).call_deferred()


func _set_next_enabled(on: bool) -> void:
	var n := _layer.find_child("Next", true, false) as ArrowButton
	if n:
		n.set_disabled(not on)


func _clear() -> void:
	for ch in _layer.get_children():
		ch.queue_free()
		_layer.remove_child(ch)
	_first_focus = null
	_bar = null
	_prompt = null


func _credit() -> void:
	var credit := UiKit.label("Map data © OpenStreetMap contributors", 15, Color(1, 1, 1, 0.6))
	_anchor(credit, Vector2(0, 1), Vector2(16, -8))
	credit.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(credit)


## Fades a node in; panels with a fixed size also slide in from the right.
func _animate_in(node: Control, delay := 0.0, slide := true) -> void:
	node.modulate.a = 0.0
	var tw := node.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "modulate:a", 1.0, 0.28).set_delay(delay)
	if slide:
		var to := node.position
		node.position = to + Vector2(50, 0)
		tw.tween_property(node, "position", to, 0.35).set_delay(delay)


## Pins a control to a point of the screen (0..1 each way), offset in pixels; it keeps
## its place when the window changes shape.
func _anchor(c: Control, at: Vector2, offset: Vector2) -> void:
	c.anchor_left = at.x
	c.anchor_right = at.x
	c.anchor_top = at.y
	c.anchor_bottom = at.y
	c.offset_left = offset.x
	c.offset_right = offset.x
	c.offset_top = offset.y
	c.offset_bottom = offset.y


func _gap(h: float) -> Control:
	var g := Control.new()
	g.custom_minimum_size = Vector2(0, h)
	return g


func _colour_name(s: CarStats) -> String:
	var c := s.body_color
	if c.s < 0.15:
		return "White" if c.v > 0.75 else ("Silver" if c.v > 0.4 else "Black")
	var h := c.h * 360.0
	if h < 20 or h > 340:
		return "Red"
	if h < 45:
		return "Orange"
	if h < 70:
		return "Yellow"
	if h < 170:
		return "Green"
	if h < 260:
		return "Blue"
	return "Purple"


static func _pad_button(b: int) -> String:
	match b:
		JOY_BUTTON_A: return "A"
		JOY_BUTTON_B: return "B"
		JOY_BUTTON_X: return "X"
		JOY_BUTTON_Y: return "Y"
		JOY_BUTTON_LEFT_SHOULDER: return "LB"
		JOY_BUTTON_RIGHT_SHOULDER: return "RB"
		JOY_BUTTON_BACK: return "View / Select"
		JOY_BUTTON_START: return "Menu / Start"
		JOY_BUTTON_LEFT_STICK: return "Left stick click"
		JOY_BUTTON_RIGHT_STICK: return "Right stick click"
		JOY_BUTTON_DPAD_UP: return "D-pad up"
		JOY_BUTTON_DPAD_DOWN: return "D-pad down"
		JOY_BUTTON_DPAD_LEFT: return "D-pad left"
		JOY_BUTTON_DPAD_RIGHT: return "D-pad right"
	return "Button %d" % b


static func _pad_axis(axis: int, dir: float) -> String:
	match axis:
		JOY_AXIS_TRIGGER_RIGHT: return "RT"
		JOY_AXIS_TRIGGER_LEFT: return "LT"
		JOY_AXIS_LEFT_X: return "Left stick " + ("left" if dir < 0.0 else "right")
	return "Axis %d" % axis


# --- Choices ---------------------------------------------------------------------

func _go() -> void:
	if _going or not Garage.is_open(cars[car]):
		return
	_going = true
	if mode != "cruise":
		SaveData.set_setting("race_kind", mode)
	_save_choices()
	# A beat of black while the race is set up.
	var tw := create_tween()
	tw.tween_property(_fade, "modulate:a", 1.0, 0.18)
	await tw.finished
	go.emit({"mode": mode, "race": _race_index(), "laps": laps,
			"opponents": OPPONENTS[opponents], "level": level, "start": start, "time": time, "weather": weather, "car": car,
			"traffic": DENSITIES[traffic][1], "pedestrians": DENSITIES[peds][1],
			"police": DENSITIES[police][1],
			"ghost": _ghost_choice(),
			"paint": paint_for(cars[car]), "rims": rims_for(cars[car])})


## A friend's ghost only on the courses they have one for; otherwise your own.
func _ghost_choice() -> String:
	if ghost in ["off", "mine"] or mode in ["cruise", "taxi", "bus"]:
		return ghost
	return ghost if not Ghosts.friend(ghost, _race_list(mode)[_race_index()]).is_empty() else "mine"


## The car you drove last. (Saved by name, so adding cars to the roster doesn't change it;
## older saves had its place in the list of six.)
static func saved_car(list: Array) -> int:
	var last := String(SaveData.setting("car_name", ""))
	if last == "":
		last = ["Cascade", "Cruiser", "Cypress", "Fiamma", "Velox", "Metro Bus"][clampi(int(SaveData.setting("car", 0)), 0, 5)]
	for i in list.size():
		if list[i].display_name == last and Garage.is_open(list[i]):
			return i
	return 0


## The paint chosen for a car (alpha 0 = its own colour).
func paint_for(stats: CarStats) -> Color:
	if _paint.is_empty():
		_paint = SaveData.setting("paints", {})
	var every := all_paints()
	var p: Array = every[clampi(_paint.get(stats.display_name, 0), 0, every.size() - 1)]
	return PAINTS[0][1] if stats.fixed_paint or p.size() > 2 and not Secrets.has(p[2]) else p[1]


## Every colour: the ones everybody has, then the hidden ones, [name, colour, id].
static func all_paints() -> Array:
	return PAINTS + Secrets.paints()


## The wheels chosen for a car ("" = its own).
func rims_for(stats: CarStats) -> String:
	if _rims.is_empty():
		_rims = SaveData.setting("rims", {})
	var style := String(_rims.get(stats.display_name, ""))
	return style if style != "" and Secrets.has(style) else ""


func _load_choices() -> void:
	mode = String(SaveData.setting("mode", "cruise"))
	if mode not in ["cruise", "blitz", "checkpoint", "circuit", "taxi", "bus"]:
		mode = "cruise"
	race = clampi(int(SaveData.setting("race", 0)), 0, maxi(races.size() - 1, 0))
	versus_race = clampi(int(SaveData.setting("versus_race", 0)), 0, maxi(versus_races.size() - 1, 0))
	circuit_race = clampi(int(SaveData.setting("circuit_race", 0)), 0, maxi(circuit_races.size() - 1, 0))
	taxi_shift = clampi(int(SaveData.setting("taxi_shift", 0)), 0, maxi(taxi_shifts.size() - 1, 0))
	bus_route = clampi(int(SaveData.setting("bus_route", 0)), 0, maxi(bus_routes.size() - 1, 0))
	laps = clampi(int(SaveData.setting("laps", 3)), 1, MAX_LAPS)
	opponents = clampi(int(SaveData.setting("opponents", 1)), 0, OPPONENTS.size() - 1)
	level = clampi(int(SaveData.setting("level", 0)), 0, Versus.SKILLS.size() - 1)
	start = clampi(int(SaveData.setting("start", 0)), 0, places.size())
	time = clampi(int(SaveData.setting("time", 0)), 0, TIMES.size() - 1)
	weather = clampi(int(SaveData.setting("weather", 0)), 0, Weather.STATES.size() - 1)
	car = saved_car(cars)
	traffic = clampi(int(SaveData.setting("traffic_level", 2)), 0, DENSITIES.size() - 1)
	peds = clampi(int(SaveData.setting("pedestrian_level", 2)), 0, DENSITIES.size() - 1)
	police = clampi(int(SaveData.setting("police_level", 2)), 0, DENSITIES.size() - 1)
	ghost = String(SaveData.setting("ghost", "mine"))
	_paint = SaveData.setting("paints", {})
	_rims = SaveData.setting("rims", {})


func _save_choices() -> void:
	SaveData.set_setting("mode", mode)
	SaveData.set_setting("ghost", ghost)
	SaveData.set_setting("race", race)
	SaveData.set_setting("versus_race", versus_race)
	SaveData.set_setting("circuit_race", circuit_race)
	SaveData.set_setting("taxi_shift", taxi_shift)
	SaveData.set_setting("bus_route", bus_route)
	SaveData.set_setting("laps", laps)
	SaveData.set_setting("opponents", opponents)
	SaveData.set_setting("level", level)
	SaveData.set_setting("start", start)
	SaveData.set_setting("time", time)
	SaveData.set_setting("weather", weather)
	SaveData.set_setting("car_name", cars[car].display_name)
	SaveData.set_setting("traffic_level", traffic)
	SaveData.set_setting("pedestrian_level", peds)
	SaveData.set_setting("police_level", police)
	SaveData.set_setting("paints", _paint)
	SaveData.set_setting("rims", _rims)
