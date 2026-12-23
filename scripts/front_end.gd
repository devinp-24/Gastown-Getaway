extends CanvasLayer
class_name FrontEnd
## The game's menus, a modern take on Midtown Madness': title screen, main menu, race
## setup (mode, race or start spot, time of day), the vehicle showroom (a rotating 3D
## car, paint colours, stats), controls, options and records. Each screen has its own
## colour and a Vancouver street sign. Mouse, keyboard and gamepad all work.
## Main (scripts/main.gd) shows it at startup and from the pause menu.

## Start driving: {mode: "cruise"|"blitz"|"checkpoint"|"circuit", race, start, time, car, paint,
## traffic, pedestrians, police, opponents, level, laps}
signal go(setup: Dictionary)
signal quit_game
## Time of day picked on the Races screen: previewed live behind the menus.
signal time_preview(index: int)
signal weather_preview(index: int)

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
	["cruise", "Cruise", "Free roam. No timer, no rules: just you and the city. Press M any time for the city map."],
	["blitz", "Blitz Race", "Swing through the checkpoints, in order, and make the finish before the clock runs out. Any route you like."],
	["checkpoint", "Checkpoint Race", "Race other drivers through the checkpoints, in order. First to the finish wins. Any route you like."],
	["circuit", "Circuit Race", "Laps of a closed course against other drivers. Barriers up, traffic out: nothing but racing."],
]

var cars: Array = []  # CarStats
var races: Array = []
var versus_races: Array = []  # Checkpoint races
var circuit_races: Array = []
var places: Array = []  # city.map_points(): [name, pos, view]
var sfx: Node

var mode := "cruise"
var race := 0
var versus_race := 0
var circuit_race := 0
var laps := 3
var opponents := 1  # index into OPPONENTS
var level := 0  # index into Versus.SKILLS
var start := 0
var time := 0
var weather := 0
var traffic := 2  # index into DENSITIES
var peds := 2
var police := 2
var _time_sel: MenuSelector
var car := 0
var screen := ""

var _root: Control
var _fade: ColorRect
var _layer: Control
var _back: Callable
var _showroom: Showroom
var _paint := {}  # car name -> paint index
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
	_root.add_child(_fade)
	var vignette := TextureRect.new()
	var grad := GradientTexture2D.new()
	grad.fill = GradientTexture2D.FILL_RADIAL
	grad.fill_from = Vector2(0.5, 0.45)
	grad.fill_to = Vector2(1.1, 1.1)
	grad.gradient = Gradient.new()
	grad.gradient.set_color(0, Color(0, 0, 0, 0.0))
	grad.gradient.set_color(1, Color(0, 0, 0, 0.75))
	vignette.texture = grad
	vignette.stretch_mode = TextureRect.STRETCH_SCALE
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(vignette)
	_layer = Control.new()
	_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_layer)
	get_viewport().gui_focus_changed.connect(func(_c: Control):
		if is_open() and sfx:
			sfx.ui_move())
	_root.visible = false


## The black ColorRect the menu camera fades through between shots.
func fade_rect() -> ColorRect:
	return _fade


func is_open() -> bool:
	return _root.visible


## Opens the menus at a screen: title, main, races, vehicles, controls, options, records.
func open(at := "title") -> void:
	_load_choices()
	_root.visible = true
	if at == "title":
		weather_preview.emit(weather)
		time_preview.emit(time)  # the fly-by starts in your last time of day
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
		"vehicles": _vehicles()
		"controls": _controls()
		"options": _options()
		"records": _records()


func _unhandled_input(event: InputEvent) -> void:
	if not is_open():
		return
	if screen == "title":
		var any: bool = (event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton) \
				and event.is_pressed() and not event.is_echo()
		if any:
			get_viewport().set_input_as_handled()
			if sfx:
				sfx.ui_select()
			_main()
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		if _back.is_valid():
			_back.call()


# --- Screens -------------------------------------------------------------------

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


func _main() -> void:
	var c := _frame(UiKit.ORANGE, "Let's Drive", "Water St.")
	screen = "main"
	_back = _title
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 70)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(row)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	col.custom_minimum_size = Vector2(330, 0)
	row.add_child(col)
	var drive := UiKit.button("Drive", _races, 330)
	drive.custom_minimum_size.y = 64
	drive.add_theme_font_size_override("font_size", 34)
	col.add_child(drive)
	col.add_child(UiKit.button("Records", _records, 330))
	col.add_child(UiKit.button("Controls", _controls, 330))
	col.add_child(UiKit.button("Options", _options, 330))
	col.add_child(UiKit.button("Quit", func(): quit_game.emit(), 330))
	_first_focus = drive

	# Like the original's driver card: a summary of where you're at.
	var card := UiKit.card(0.3)
	card.custom_minimum_size = Vector2(420, 0)
	card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(card)
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 2)
	card.add_child(info)
	var ids: Array = races.map(func(r): return r["id"])
	var pads := Input.get_connected_joypads()
	var last_race := String(SaveData.setting("last_race_name", "None yet"))
	for pair in [
			["Races won", "Blitz %d/%d  ·  Checkpoint %d/%d  ·  Circuit %d/%d" % [SaveData.wins(ids), races.size(),
					SaveData.firsts(versus_races.map(func(r): return r["id"])), versus_races.size(),
					SaveData.firsts(circuit_races.map(func(r): return r["id"])), circuit_races.size()]],
			["Last race", last_race],
			["Last vehicle", cars[car].display_name if car < cars.size() else ""],
			["Controller", Input.get_joy_name(pads[0]) if pads.size() > 0 else "Keyboard"],
			["City", "Vancouver, BC"]]:
		info.add_child(UiKit.label(String(pair[0]).to_upper(), 19, UiKit.YELLOW, UiKit.BOLD))
		var v := UiKit.label(pair[1], 26, UiKit.WHITE, UiKit.SEMI)
		var pad := MarginContainer.new()
		pad.add_theme_constant_override("margin_left", 40)
		pad.add_theme_constant_override("margin_bottom", 8)
		pad.add_child(v)
		info.add_child(pad)
	_nav(_title, "Select Race", _races)


func _races() -> void:
	var c := _frame(UiKit.BLUE, "Races", "Granville St.")
	screen = "races"
	_back = _main
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 60)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(row)

	# Modes, like radio buttons.
	var modes := VBoxContainer.new()
	modes.add_theme_constant_override("separation", 12)
	modes.custom_minimum_size = Vector2(330, 0)
	row.add_child(modes)
	var group := ButtonGroup.new()
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for m in MODES:
		var b := Button.new()
		b.text = m[1]
		b.toggle_mode = true
		b.button_group = group
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(330, 54)
		b.add_theme_font_size_override("font_size", 30)
		b.button_pressed = m[0] == mode
		b.icon = _dot(m[0] == mode)
		b.toggled.connect(func(on: bool):
			b.icon = _dot(on)
			if on and mode != m[0]:
				mode = m[0]
				_fill_race_side(right))
		modes.add_child(b)
		if m[0] == mode:
			_first_focus = b
			_mode_button = b
		b.toggled.connect(func(on: bool):
			if on:
				_mode_button = b)
	# The conditions go with every mode, so they sit under the modes.
	modes.add_child(_gap(4))
	modes.add_child(UiKit.heading("Time of Day"))
	_time_sel = MenuSelector.new(TIMES.map(func(t): return {"text": t}), time)
	_time_sel.changed.connect(func(i: int):
		time = i
		time_preview.emit(i))
	modes.add_child(_time_sel)
	modes.add_child(UiKit.heading("Weather"))
	var wsel := MenuSelector.new(Weather.STATES.map(func(w): return {"text": w["name"]}), weather)
	wsel.changed.connect(func(i: int):
		weather = i
		weather_preview.emit(i))
	modes.add_child(wsel)
	for sel in [_time_sel, wsel]:
		sel.custom_minimum_size = Vector2(330, 48)
	row.add_child(right)
	_nav(_main, "Select Vehicle", _vehicles)
	_fill_race_side(right)


## The right side of the Races screen: depends on the mode.
func _fill_race_side(right: VBoxContainer) -> void:
	for ch in right.get_children():
		ch.queue_free()
	var desc := UiKit.label("", 22)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.custom_minimum_size = Vector2(500, 0)
	var info := UiKit.label("", 22, UiKit.WHITE, UiKit.SEMI)
	var tsel := _time_sel
	var lap_sel: MenuSelector = null
	if mode == "circuit":
		lap_sel = MenuSelector.new(range(1, MAX_LAPS + 1).map(func(n): return {"text": str(n)}), laps - 1)
		lap_sel.changed.connect(func(i: int): laps = i + 1)
	if mode != "cruise":
		var versus := mode != "blitz"
		var circuit := mode == "circuit"
		var list := _race_list(mode)
		right.add_child(UiKit.heading("Race Name"))
		var open := SaveData.unlocked(mode)
		var items: Array = []
		for i in list.size():
			items.append({"text": ("%d.  %s" % [i + 1, list[i]["name"]]) + ("   LOCKED" if i >= open else ""),
					"locked": i >= open})
		var sel := MenuSelector.new(items, _race_index())
		right.add_child(sel)
		right.add_child(_gap(6))
		if mode != "checkpoint":  # it has the most settings to fit in
			right.add_child(UiKit.label({"blitz": "Blitz Race", "circuit": "Circuit Race"}[mode], 26, UiKit.YELLOW, UiKit.BOLD))
		right.add_child(desc)
		right.add_child(info)
		var update := func(i: int) -> void:
			match mode:
				"checkpoint": versus_race = i
				"circuit": circuit_race = i
				_: race = i
			var r: Dictionary = list[i]
			var best := SaveData.best_time(r["id"])
			desc.text = String(r.get("blurb", MODES[1][2]))
			if i >= open:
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
		right.add_child(_gap(6))
		right.add_child(UiKit.label("Cruise", 26, UiKit.YELLOW, UiKit.BOLD))
		desc.text = MODES[0][2]
		right.add_child(desc)
		_set_next_enabled(true)
	# How busy the streets are, and the rest below that.
	right.add_child(_gap(4))
	var levels: Array = DENSITIES.map(func(d): return {"text": d[0]})
	# A circuit is closed to traffic, pedestrians and police, so it has laps to pick instead.
	# The last place in the bottom row stays empty: the arrow button is there.
	var rows: Array = {
		"circuit": [["Laps", "Opponents", "Skill"]],
		"checkpoint": [["Traffic", "Pedestrians", "Police"], ["Opponents", "Skill", ""]],
	}.get(mode, [["Traffic", "Pedestrians", "Police"]])
	for names: Array in rows:
		var opts := HBoxContainer.new()
		opts.add_theme_constant_override("separation", 8)
		right.add_child(opts)
		for which: String in names:
			var col := VBoxContainer.new()
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			opts.add_child(col)
			if which == "":
				continue
			col.add_child(UiKit.heading(which))
			var dsel: MenuSelector
			match which:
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
			dsel.custom_minimum_size = Vector2(150, 52)
			dsel.compact = true
			col.add_child(dsel)
	# Selectors use left/right for their values, so "up" from the first one goes back
	# to the mode list (for keyboard and gamepad).
	var first_sel := right.get_child(1) as Control
	if _mode_button and is_instance_valid(_mode_button):
		(func():
			if is_instance_valid(first_sel) and is_instance_valid(_mode_button):
				first_sel.focus_neighbor_top = first_sel.get_path_to(_mode_button)
				_mode_button.focus_neighbor_right = _mode_button.get_path_to(first_sel)).call_deferred()


func _race_list(which: String) -> Array:
	return {"checkpoint": versus_races, "circuit": circuit_races}.get(which, races)


## The race picked in the current mode.
func _race_index() -> int:
	return {"checkpoint": versus_race, "circuit": circuit_race}.get(mode, race)


func _vehicles() -> void:
	var c := _frame(UiKit.GREEN, "Vehicles", "Robson St.")
	screen = "vehicles"
	_back = _races
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 44)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(row)

	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 12)
	row.add_child(left)
	var frame := PanelContainer.new()
	var fs := StyleBoxFlat.new()
	fs.bg_color = Color(0, 0, 0, 0.3)
	fs.border_color = Color(UiKit.YELLOW, 0.5)
	fs.set_border_width_all(2)
	fs.set_corner_radius_all(10)
	fs.set_content_margin_all(4)
	frame.add_theme_stylebox_override("panel", fs)
	left.add_child(frame)
	_showroom = Showroom.new()
	_showroom.accent = UiKit.GREEN
	_showroom.custom_minimum_size = Vector2(590, 318)
	frame.add_child(_showroom)
	var hint := UiKit.label("Drag to spin", 17, UiKit.DIM)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	left.add_child(hint)
	var card := UiKit.card(0.3)
	card.custom_minimum_size = Vector2(590, 0)
	left.add_child(card)
	var card_box := VBoxContainer.new()
	card.add_child(card_box)
	var name_l := UiKit.label("", 28, UiKit.WHITE, UiKit.BOLD)
	var desc_l := UiKit.label("", 22)
	desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card_box.add_child(name_l)
	card_box.add_child(desc_l)

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(right)
	right.add_child(UiKit.heading("Vehicle"))
	if not Garage.is_open(cars[car]):
		car = 0
	var car_sel := MenuSelector.new(cars.map(func(s): return {"locked": not Garage.is_open(s),
			"text": s.display_name + ("" if Garage.is_open(s) else "   LOCKED")}), car)
	car_sel.custom_minimum_size.x = 380
	right.add_child(car_sel)
	right.add_child(UiKit.heading("Colour"))
	var paint_sel := MenuSelector.new([], 0)
	paint_sel.custom_minimum_size.x = 380
	right.add_child(paint_sel)
	right.add_child(_gap(8))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 28)
	grid.add_theme_constant_override("v_separation", 8)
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

	var paints_for := func(s: CarStats) -> Array:
		var out: Array = []
		for p in PAINTS:
			var col: Color = p[1] if p[1].a > 0.0 else s.body_color
			out.append({"text": p[0] if p[1].a > 0.0 else "Factory (%s)" % _colour_name(s), "swatch": col})
		return out
	var show_car := func(i: int) -> void:
		car = i
		var s: CarStats = cars[i]
		var open := Garage.is_open(s)
		name_l.text = s.display_name if open else "%s (locked)" % s.display_name
		desc_l.text = s.description if open else Garage.needs(s)
		var pi: int = _paint.get(s.display_name, 0)
		paint_sel.set_items(paints_for.call(s), pi)
		_showroom.show_car(s, PAINTS[pi][1])
		_showroom.set_locked(not open)
		paint_sel.modulate.a = 1.0 if open else 0.45
		_set_next_enabled(open)
		bars["Power"].set_value(s.acceleration / max_acc)
		bars["Top Speed"].set_value(s.top_speed_mph / max_top)
		bars["Handling"].set_value(0.5 * s.grip / max_grip + 0.5 * s.steer_rate / max_steer)
		bars["Weight"].set_value(sqrt(s.mass / max_mass))
		bars["Toughness"].set_value(sqrt(s.toughness / max_tough))
	car_sel.changed.connect(show_car)
	paint_sel.changed.connect(func(pi: int):
		_paint[cars[car].display_name] = pi
		if Garage.is_open(cars[car]):
			_showroom.set_paint(PAINTS[pi][1]))
	# Wait a frame so the showroom's viewport exists.
	(func(): show_car.call(car)).call_deferred()
	_nav(_races, "Go Drive!", _go)


func _controls() -> void:
	var back := _back_to_previous()
	var c := _frame(UiKit.TEAL, "Controls", "Main St.")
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
			["steer_right", "Steer right"], ["handbrake", "Handbrake"], ["horn", "Horn / siren"],
			["reset_car", "Reset car"], ["camera", "Change camera"], ["next_car", "Next car (Cruise)"],
			["time_of_day", "Time of day"], ["weather", "Weather (Cruise)"], ["map", "City map"], ["pause", "Pause"], ["next_track", "Next song"], ["toggle_help", "Help"],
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
	var back := _back_to_previous()
	var c := _frame(UiKit.PURPLE, "Options", "Davie St.")
	screen = "options"
	_back = back
	var card := UiKit.card(0.3)
	card.custom_minimum_size = Vector2(620, 0)
	c.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	card.add_child(box)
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
	box.add_child(every)
	_first_focus = first
	_nav(back)


func _records() -> void:
	var c := _frame(UiKit.RED, "Records", "Hastings St.")
	screen = "records"
	_back = _main
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	col.set_anchors_preset(Control.PRESET_TOP_WIDE)
	c.add_child(col)
	var tables := HBoxContainer.new()
	tables.add_theme_constant_override("separation", 14)
	col.add_child(tables)
	for which in ["blitz", "checkpoint", "circuit"]:
		var versus: bool = which != "blitz"
		var card := UiKit.card(0.3)
		var box := card.get_theme_stylebox("panel") as StyleBoxFlat
		box.content_margin_left = 14
		box.content_margin_right = 12
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		tables.add_child(card)
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 12)
		grid.add_theme_constant_override("v_separation", 3)
		card.add_child(grid)
		for h in [which.to_upper(), "BEST LAP" if which == "circuit" else "BEST", "PLACE" if versus else "LIMIT"]:
			grid.add_child(UiKit.label(h, 19, UiKit.YELLOW, UiKit.BOLD))
		var open := SaveData.unlocked(which)
		var list := _race_list(which)
		for i in list.size():
			var r: Dictionary = list[i]
			var best := SaveData.best_time(r["id"])
			var place := SaveData.best_place(r["id"])
			grid.add_child(UiKit.label("%d. %s" % [i + 1, r["name"]], 21, UiKit.WHITE if i < open else UiKit.DIM, UiKit.SEMI))
			grid.add_child(UiKit.label(Menu.clock(best) if best > 0.0 else ("—" if i < open else "Locked"), 21,
					UiKit.YELLOW if best > 0.0 else UiKit.DIM))
			if versus:
				grid.add_child(UiKit.label(Versus.ordinal(place) if place > 0 else "—", 21, UiKit.YELLOW if place == 1 else UiKit.WHITE))
			else:
				grid.add_child(UiKit.label(Menu.clock(float(r["time_limit"])), 21))
	_confirm_reset = false
	var reset := UiKit.button("Reset progress", func(): pass, 280)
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
	_first_focus = reset
	_nav(_main)


# --- Building blocks -------------------------------------------------------------

## A screen: tilted colour panel, marker title, street sign. Returns the content area.
func _frame(colour: Color, title: String, sign_text: String) -> Control:
	_clear()
	var panel := SkewPanel.new()
	panel.colour = colour
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 56
	panel.offset_top = 30
	panel.offset_right = -56
	panel.offset_bottom = -34
	_layer.add_child(panel)
	var t := UiKit.title(title)
	t.position = Vector2(110, 30)
	_layer.add_child(t)
	var sign := StreetSign.new(sign_text, -10.0 if colour != UiKit.BLUE else 14.0, 42)
	_anchor(sign, Vector2(1, 0), Vector2(-470, 40))
	_layer.add_child(sign)
	var content := Control.new()
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 120
	content.offset_top = 175
	content.offset_right = -110
	content.offset_bottom = -60
	_layer.add_child(content)
	_credit()
	_animate_in(panel)
	_animate_in(content, 0.06)
	return content


## Bottom-right arrows: back, and optionally a big "next" with a caption.
func _nav(back: Callable, caption := "", next := Callable()) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE  # see arrow_button.gd
	_anchor(row, Vector2(1, 1), Vector2(-110, -62))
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
	_showroom = null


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


## Controls and Options can be opened from different screens: go back to that one.
func _back_to_previous() -> Callable:
	match screen:
		"races": return _races
		"vehicles": return _vehicles
	return _main


## The radio dot on the mode buttons: a grey oval, or a yellow ball when chosen.
func _dot(on: bool) -> ImageTexture:
	var img := Image.create(30, 30, false, Image.FORMAT_RGBA8)
	for y in 30:
		for x in 30:
			var p := Vector2(x + 0.5 - 15, y + 0.5 - 15)
			if on:
				var d := p.length()
				var shade := 1.0 - clampf((p + Vector2(4, 4)).length() / 16.0, 0.0, 0.5)
				img.set_pixel(x, y, Color(UiKit.YELLOW * shade, clampf(12.5 - d, 0.0, 1.0)))
			else:
				var d := Vector2(p.x / 1.0, p.y / 0.42).length()
				img.set_pixel(x, y, Color(0.8, 0.85, 0.95, clampf(12.0 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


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
	if not Garage.is_open(cars[car]):
		return
	_save_choices()
	go.emit({"mode": mode, "race": _race_index(), "laps": laps,
			"opponents": OPPONENTS[opponents], "level": level, "start": start, "time": time, "weather": weather, "car": car,
			"traffic": DENSITIES[traffic][1], "pedestrians": DENSITIES[peds][1],
			"police": DENSITIES[police][1],
			"paint": PAINTS[_paint.get(cars[car].display_name, 0)][1]})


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
		_load_choices()
	return PAINTS[clampi(_paint.get(stats.display_name, 0), 0, PAINTS.size() - 1)][1]


func _load_choices() -> void:
	mode = String(SaveData.setting("mode", "cruise"))
	if mode not in ["cruise", "blitz", "checkpoint", "circuit"]:
		mode = "cruise"
	race = clampi(int(SaveData.setting("race", 0)), 0, maxi(races.size() - 1, 0))
	versus_race = clampi(int(SaveData.setting("versus_race", 0)), 0, maxi(versus_races.size() - 1, 0))
	circuit_race = clampi(int(SaveData.setting("circuit_race", 0)), 0, maxi(circuit_races.size() - 1, 0))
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
	_paint = SaveData.setting("paints", {})


func _save_choices() -> void:
	SaveData.set_setting("mode", mode)
	SaveData.set_setting("race", race)
	SaveData.set_setting("versus_race", versus_race)
	SaveData.set_setting("circuit_race", circuit_race)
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
