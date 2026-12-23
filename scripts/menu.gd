class_name Menu
extends CanvasLayer
## In-game menus: pause and race results. Keyboard, mouse and gamepad.

signal resume_pressed
signal race_chosen(index: int)
signal restart_pressed
signal leave_race_pressed
signal main_menu_pressed
signal quit_pressed

var races: Array = []
var _root: Control
var _panel: VBoxContainer
var _title: Label


func _ready() -> void:
	layer = 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiKit.theme()
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(centre)
	# A dark tilted panel, like the front end's.
	var card := MarginContainer.new()
	for side in ["left", "right"]:
		card.add_theme_constant_override("margin_" + side, 70)
	card.add_theme_constant_override("margin_top", 26)
	card.add_theme_constant_override("margin_bottom", 54)
	centre.add_child(card)
	var bg := SkewPanel.new()
	bg.colour = UiKit.NIGHT.lightened(0.08)
	card.add_child(bg)
	var inner := MarginContainer.new()
	inner.add_theme_constant_override("margin_top", 30)
	card.add_child(inner)
	_panel = VBoxContainer.new()
	_panel.add_theme_constant_override("separation", 12)
	_panel.custom_minimum_size = Vector2(520, 0)
	inner.add_child(_panel)
	var credit := Label.new()
	credit.text = "Map data © OpenStreetMap contributors (ODbL)"
	credit.add_theme_font_size_override("font_size", 13)
	credit.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	credit.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	credit.grow_horizontal = Control.GROW_DIRECTION_BOTH
	credit.grow_vertical = Control.GROW_DIRECTION_BEGIN
	credit.position.y -= 12
	_root.add_child(credit)
	close()


func is_open() -> bool:
	return _root.visible


func close() -> void:
	_root.visible = false


## Pause menu. Different options during a race.
func open_pause(in_race: bool) -> void:
	_clear("PAUSED")
	_button("Resume", func(): resume_pressed.emit())
	if in_race:
		_button("Restart race", func(): restart_pressed.emit())
		_button("Leave race (free roam)", func(): leave_race_pressed.emit())
	_button("Main menu", func(): main_menu_pressed.emit())
	_button("Quit game", func(): quit_pressed.emit())
	_show()


## After a race. info: {race, success, seconds, best, record, unlocked_next}
func open_results(info: Dictionary) -> void:
	var won: Array = info.get("new_cars", [])
	if not won.is_empty():
		info["new_cars"] = won.slice(1)
		_new_car(won[0], open_results.bind(info))
		return
	var r: Dictionary = info["race"]
	if info.has("standings"):
		_versus_results(info)
		return
	_clear("FINISHED!" if info["success"] else ("WRECKED!" if info.get("wrecked", false) else "TIME'S UP"))
	_note(r["name"])
	if info["success"]:
		_note("Time  %s" % clock(info["seconds"]), 30)
		if info["record"]:
			_note("NEW RECORD!", 24, Color(1.0, 0.85, 0.2))
		else:
			_note("Best  %s" % clock(info["best"]))
		if info.get("unlocked_next", false):
			_note("New race unlocked: %s" % races[int(r["index"]) + 1]["name"], 18, Color(0.5, 1.0, 0.6))
	else:
		if info.get("wrecked", false):
			_note("Your car couldn't take any more. Watch the damage bar.")
		else:
			_note("So close. Try a different route!")
	var next := int(r["index"]) + 1
	if info["success"] and next < races.size():
		_button("Next race: %s" % races[next]["name"], func(): race_chosen.emit(next))
	_button("Retry", func(): restart_pressed.emit())
	_button("Free roam", func(): leave_race_pressed.emit())
	_button("Main menu", func(): main_menu_pressed.emit())
	_show()


## You've earned a car: shown off on the turntable before the results.
func _new_car(stats: CarStats, then: Callable) -> void:
	_clear("NEW CAR!")
	var room := Showroom.new()
	room.accent = UiKit.GREEN
	room.custom_minimum_size = Vector2(490, 270)
	room.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_panel.add_child(room)
	_note(stats.display_name, 34, UiKit.YELLOW)
	_note(stats.description, 17)
	_button("Continue", then)
	_show()
	room.show_car.call_deferred(stats)


## After a Checkpoint or Circuit race. info also has: place, standings (Versus.standings()).
func _versus_results(info: Dictionary) -> void:
	var r: Dictionary = info["race"]
	var place: int = info["place"]
	var out: bool = info.get("wrecked", false)
	_clear("WRECKED!" if out else ("YOU WIN!" if place == 1 else "%s Place" % Versus.ordinal(place)))
	# Up to eight rows: tighter than the other panels.
	_panel.add_theme_constant_override("separation", 5)
	_title.add_theme_font_size_override("font_size", 50)
	_note(r["name"])
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 26)
	grid.add_theme_constant_override("v_separation", 0)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var n := 0
	for s in info["standings"]:
		n += 1
		var col := UiKit.YELLOW if s["you"] else UiKit.WHITE
		var font := UiKit.BOLD if s["you"] else UiKit.SEMI
		for cell in [Versus.ordinal(n), s["name"], s["car"], clock(s["time"]) if s["place"] > 0 else ("wrecked" if s["out"] else "still racing")]:
			grid.add_child(UiKit.label(cell, 23, col, font))
	_panel.add_child(grid)
	var lap := float(info.get("lap", 0.0))
	var what := "lap" if lap > 0.0 else "time"
	if lap > 0.0:
		_note("Your best lap  %s" % clock(lap), 20)
	if info["record"]:
		_note("NEW BEST %s!" % what.to_upper(), 20, Color(1.0, 0.85, 0.2))
	elif info["best"] > 0.0:
		_note("Best %s  %s" % [what, clock(info["best"])], 16)
	var next := int(r["index"]) + 1
	if info.get("unlocked_next", false):
		_note("New race unlocked: %s" % info["races"][next]["name"], 18, Color(0.5, 1.0, 0.6))
	elif out:
		_note("Your car couldn't take any more. Watch the damage bar.", 16)
	elif not info["success"] and next < info["races"].size():
		_note("Finish in the top three to open the next race.", 16)
	if info["success"] and next < info["races"].size():
		_button("Next race: %s" % info["races"][next]["name"], func(): race_chosen.emit(next))
	_button("Retry", func(): restart_pressed.emit())
	_button("Free roam", func(): leave_race_pressed.emit())
	_button("Main menu", func(): main_menu_pressed.emit())
	for c in _panel.get_children():
		if c is Button:
			(c as Button).custom_minimum_size.y = 40
			(c as Button).add_theme_font_size_override("font_size", 21)
	_show()


## 83.4 -> "1:23.4"
static func clock(seconds: float) -> String:
	var s := snappedf(maxf(seconds, 0.0), 0.1)  # first, so 59.96 is 1:00.0 and not 0:60.0
	return "%d:%04.1f" % [int(s) / 60, fmod(s, 60.0)]


func _show() -> void:
	_root.visible = true
	# Focus the first button so keyboard and gamepad work straight away.
	for c in _panel.get_children():
		if c is Button and not (c as Button).disabled:
			(c as Button).grab_focus.call_deferred()
			break


func _clear(title: String) -> void:
	_panel.add_theme_constant_override("separation", 12)
	for c in _panel.get_children():
		c.queue_free()
	_title = UiKit.title(title.capitalize() if title.length() > 3 else title, 64)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_panel.add_child(_title)


func _note(text: String, size := 18, colour := Color(1, 1, 1)) -> void:
	var l := UiKit.label(text, size + 4, colour, UiKit.SEMI)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel.add_child(l)


func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)
	b.pressed.connect(action)
	_panel.add_child(b)
	return b
