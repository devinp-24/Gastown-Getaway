extends CanvasLayer
## Menus: pause, Blitz race select, and race results. Keyboard, mouse and gamepad.

signal resume_pressed
signal race_chosen(index: int)
signal restart_pressed
signal leave_race_pressed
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
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(centre)
	_panel = VBoxContainer.new()
	_panel.add_theme_constant_override("separation", 10)
	_panel.custom_minimum_size = Vector2(560, 0)
	centre.add_child(_panel)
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
	_button("Blitz races", open_race_select.bind(in_race))
	_button("Quit game", func(): quit_pressed.emit())
	_show()


func open_race_select(from_race := false) -> void:
	_clear("BLITZ")
	_note("Hit every checkpoint in order before time runs out. Any route you like.")
	var open := SaveData.unlocked()
	for i in races.size():
		var r: Dictionary = races[i]
		var best := SaveData.best_time(r["id"])
		var text := "%d.  %s    %.1f km  ·  limit %s" % [i + 1, r["name"], r["route_m"] / 1000.0,
				clock(float(r["time_limit"]))]
		if best > 0.0:
			text += "  ·  best %s" % clock(best)
		if i >= open:
			text = "%d.  %s    (win the previous race to unlock)" % [i + 1, r["name"]]
		var b := _button(text, func(): race_chosen.emit(i))
		b.disabled = i >= open
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.tooltip_text = r["blurb"]
	_button("Back", open_pause.bind(from_race))
	_show()


## After a race. info: {race, success, seconds, best, record, unlocked_next}
func open_results(info: Dictionary) -> void:
	var r: Dictionary = info["race"]
	_clear("FINISHED!" if info["success"] else "TIME'S UP")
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
		_note("So close. Try a different route!")
	var next := int(r["index"]) + 1
	if info["success"] and next < races.size():
		_button("Next race: %s" % races[next]["name"], func(): race_chosen.emit(next))
	_button("Retry", func(): restart_pressed.emit())
	_button("Blitz races", open_race_select.bind(true))
	_button("Free roam", func(): leave_race_pressed.emit())
	_show()


## 83.4 -> "1:23.4"
static func clock(seconds: float) -> String:
	var s := maxf(seconds, 0.0)
	return "%d:%04.1f" % [int(s) / 60, fmod(s, 60.0)]


func _show() -> void:
	_root.visible = true
	# Focus the first button so keyboard and gamepad work straight away.
	for c in _panel.get_children():
		if c is Button and not (c as Button).disabled:
			(c as Button).grab_focus.call_deferred()
			break


func _clear(title: String) -> void:
	for c in _panel.get_children():
		c.queue_free()
	_title = Label.new()
	_title.text = title
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 44)
	_title.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_title.add_theme_constant_override("outline_size", 8)
	_panel.add_child(_title)


func _note(text: String, size := 18, colour := Color(1, 1, 1)) -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	_panel.add_child(l)


func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 19)
	b.custom_minimum_size = Vector2(0, 40)
	b.pressed.connect(action)
	_panel.add_child(b)
	return b
