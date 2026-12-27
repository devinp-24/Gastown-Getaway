extends CanvasLayer
## On-screen display: speedometer, car name, mode, north-up minimap,
## controls help (F1) and the pause screen.

const MPH := 2.23694
const HELP := """Accelerate:  W / Up
Brake, reverse:  S / Down
Steer:  A, D / Left, Right
Handbrake slide:  Space
Horn (siren in the Cruiser):  H
Reset car:  R
Restart race:  hold Backspace
Camera:  C
Change car:  Tab or 1-9, 0
City map:  M
Time of day:  T
Weather (Cruise):  Y
Next song:  N
Show/hide help:  F1
Pause:  Esc

Map data © OpenStreetMap contributors"""

var car: Node3D
## The city, for street and neighbourhood names (optional).
var city: Node3D
var _speed: Label
var _street: Label
var _place := ""
var _name_timer := 0.0
var _car_name: Label
var _mode: Label
var _help: Label
var _fps: Label
var _fps_time := 0.0
var _fps_frames := 0
var _fps_worst := 0.0
var _race_box: VBoxContainer
var _race_timer: Label
var _race_info: Label
var _race_arrow: Polygon2D
var _race_dist: Label
var _cp_marker: Polygon2D
var _race_target := Vector3.ZERO
var _in_race := false
var _versus := false  # a race against opponents: positions, and them on the minimap
var _place_label: Label
var _place_of: Label
var _place_box: Control
var _rivals: Array = []
var _rival_dots: Array[Polygon2D] = []
var _gap_box: VBoxContainer
var _gap: Label
var _gap_who: Label
var _gap_time := 0.0
var _ghost: GhostCar
var _ghost_dot: Polygon2D
var _map_overlay: Control
var _map_viewport: SubViewport
var _map_cam: Camera3D
var _arrow: Polygon2D
var _map_timer := 0.0
var _job := false  # Taxi or Bus: a score and a bar where the place goes
var _job_bar: Control
var _job_fill: ColorRect
var _job_name: Label
var _job_dots: Array[Polygon2D] = []
var _job_marks: Array = []
var _route: Line2D
var _route_points := PackedVector3Array()
var _metres := -1.0  # to go, if it isn't as the crow flies
var _toast: Label
var _toast_time := 0.0
var _area: Label
var _area_time := 0.0
var police: Police
var _damage_bar: Control
var _damage_fill: ColorRect
var _damage_label: Label
var _shown_damage := -1.0
var _chase_box: Control
var _chase_label: Label
var _chase_note: Label
var _chase_lamps: Array[ColorRect] = []
var _cop_dots: Array[Polygon2D] = []
var _flash := 0.0
var _help_time := 15.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func set_mode_text(t: String) -> void:
	_mode.text = t


## Brief message in the middle of the screen.
func toast(t: String, seconds := 1.6) -> void:
	_toast.text = t
	_toast_time = seconds


## The neighbourhood you've just driven into: big in Cruise, but in a race it's down by the
## street name, so it never hides the corner you're about to take.
func show_area(place: String) -> void:
	if _in_race:
		_area.text = place.to_upper()
		_area_time = 3.5
	elif _place != "" or _toast_time <= 0.0:
		toast(place.to_upper(), 2.8)


## The song that's just started, in the same out-of-the-way place.
func show_track(song: String) -> void:
	_area.text = "Now playing:  %s" % song
	_area_time = 3.5


## Shows the controls overlay for a while (it fades out by itself).
func show_help(seconds: float) -> void:
	_help.visible = true
	_help_time = seconds


func hide_help() -> void:
	_help.visible = false
	_help_time = -1.0


## Show the race HUD for a race (or hide it with an empty dictionary).
func set_race(race: Dictionary) -> void:
	_in_race = not race.is_empty()
	_race_box.visible = _in_race
	_gap_box.visible = false
	_race_arrow.visible = _in_race
	_cp_marker.visible = _in_race
	var kind := String(race.get("mode", "blitz"))
	_job = _in_race and kind in ["taxi", "bus"]
	_versus = _in_race and kind != "blitz" and not _job
	_place_box.visible = _versus or _job
	_job_bar.visible = false
	_job_name.visible = false
	_metres = -1.0
	_place_label.add_theme_font_size_override("font_size", 56 if _job else 72)
	_place_of.add_theme_font_size_override("font_size", 18 if _job else 24)
	(_place_box as VBoxContainer).add_theme_constant_override("separation", 5 if _job else -10)
	_race_arrow.color = Color(1.0, 0.85, 0.15)
	_cp_marker.color = Color(1.0, 0.85, 0.15)
	if not _job:
		set_job_marks([])
		set_job_route(PackedVector3Array())
	_mode.text = ("%s  ·  %s" % [kind.to_upper(), String(race["name"]).to_upper()]) if _in_race else "CRUISE"


## The HUD in Taxi and Bus: {timer, hurry, line, target, big, small, bar (0 to 1, or -1: none),
## bar_name, marks: [[place, colour]], colour; metres: how far to go, if not in a straight line}.
func update_job(s: Dictionary) -> void:
	_race_timer.text = s["timer"]
	_race_timer.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3) if s["hurry"] else Color(1, 1, 1))
	_race_info.text = s["line"]
	_race_target = s["target"]
	_metres = float(s.get("metres", -1.0))
	_race_arrow.color = s["colour"]
	_cp_marker.color = s["colour"]
	_place_label.text = s["big"]
	_place_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_place_of.text = s["small"]
	var bar := float(s["bar"])
	_job_bar.visible = bar >= 0.0
	_job_name.visible = bar >= 0.0
	if bar >= 0.0:
		_job_name.text = s["bar_name"]
		_job_fill.size = Vector2((BAR.x - 4.0) * clampf(bar, 0.0, 1.0), BAR.y - 4.0)
		_job_fill.color = Color(1.0, 0.3, 0.2).lerp(Color(1.0, 0.8, 0.15), clampf(bar / 0.45, 0.0, 1.0)) if bar < 0.45 \
				else Color(1.0, 0.8, 0.15).lerp(Color(0.45, 0.85, 0.4), clampf((bar - 0.45) / 0.35, 0.0, 1.0))
	set_job_marks(s["marks"])


## People after a cab, on the minimap: [[place, colour]].
func set_job_marks(list: Array) -> void:
	_job_marks = list
	while _job_dots.size() < list.size():
		var dot := Polygon2D.new()
		dot.polygon = PackedVector2Array([Vector2(0, -6), Vector2(4.2, -4.2), Vector2(6, 0), Vector2(4.2, 4.2), Vector2(0, 6), Vector2(-4.2, 4.2), Vector2(-6, 0), Vector2(-4.2, -4.2)])
		var edge := Line2D.new()
		edge.points = dot.polygon
		edge.closed = true
		edge.width = 1.5
		edge.default_color = Color(0, 0, 0, 0.85)
		dot.add_child(edge)
		_map_overlay.add_child(dot)
		_job_dots.append(dot)
	for i in _job_dots.size():
		_job_dots[i].visible = i < list.size()
		if i < list.size():
			_job_dots[i].color = list[i][1]


## A bus route to draw on the minimap (none: empty).
func set_job_route(points: PackedVector3Array) -> void:
	_route_points = points
	if points.is_empty():
		_route.visible = false


func _show_job(p: Vector3) -> void:
	var half := MINIMAP_SIZE * 0.5
	var scale := MINIMAP_SIZE / _map_cam.size
	for i in _job_marks.size():
		var off := Vector2(_job_marks[i][0].x - p.x, _job_marks[i][0].z - p.z) * scale
		if maxf(absf(off.x), absf(off.y)) > half - 7.0:
			off *= (half - 7.0) / maxf(absf(off.x), absf(off.y))  # round the edge
		_job_dots[i].position = Vector2(half, half) + off
	if _route_points.is_empty():
		return
	# Only the part of it that's on the map just now: the longest run of points nearby.
	var pts := PackedVector2Array()
	var reach := _map_cam.size * 0.5 + 12.0
	for q in _route_points:
		if absf(q.x - p.x) < reach and absf(q.z - p.z) < reach:
			pts.append(Vector2(half, half) + Vector2(q.x - p.x, q.z - p.z) * scale)
	_route.points = pts
	_route.visible = pts.size() > 1


## Opponents (scripts/racer.gd) to show on the minimap.
func set_rivals(list: Array) -> void:
	_rivals = list.duplicate()
	while _rival_dots.size() < _rivals.size():
		var dot := Polygon2D.new()
		dot.polygon = PackedVector2Array([Vector2(0, -8), Vector2(6, 6), Vector2(0, 3), Vector2(-6, 6)])
		var edge := Line2D.new()
		edge.points = dot.polygon
		edge.closed = true
		edge.width = 1.5
		edge.default_color = Color(0, 0, 0, 0.85)
		dot.add_child(edge)
		_map_overlay.add_child(dot)
		_rival_dots.append(dot)
	for i in _rival_dots.size():
		_rival_dots[i].visible = i < _rivals.size()
		if i < _rivals.size():
			_rival_dots[i].color = (_rivals[i] as Racer).colour.lightened(0.15)


## The ghost you're racing (null: none), for the minimap.
func set_ghost(g: GhostCar) -> void:
	_ghost = g
	if g == null:
		_ghost_dot.visible = false


## How far ahead of a ghost you were at the checkpoint you've just passed (+ is behind).
func show_gap(seconds: float, who: String) -> void:
	var s := snappedf(seconds, 0.1)
	_gap.text = "%s%.1f" % ["+" if s > 0.0 else ("−" if s < 0.0 else "±"), absf(s)]
	_gap.add_theme_color_override("font_color", Color(1.0, 0.42, 0.36) if s > 0.0 else Color(0.45, 0.95, 0.5))
	_gap_who.text = who.to_upper()
	_gap_box.visible = true
	_gap_time = 4.0


## The HUD in a Checkpoint race: time so far, your place, and the next checkpoint.
func update_versus(seconds: float, place: int, total: int, done: int, count: int, label: String, target: Vector3) -> void:
	update_race(seconds, done, count, label, target)
	_race_timer.add_theme_color_override("font_color", Color(1, 1, 1))
	_place_label.text = Versus.ordinal(place)
	_place_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.15) if place == 1 else Color(1, 1, 1))
	_place_of.text = "of %d" % total


## The HUD in a Circuit race: place, lap, this lap's time and your best.
func update_circuit(seconds: float, place: int, total: int, lap: int, laps: int, lap_time: float, best: float, target: Vector3) -> void:
	update_versus(seconds, place, total, 0, 1, "", target)
	_race_info.text = "LAP %d / %d   ·   %s%s" % [lap, laps, Menu.clock(lap_time),
			"   ·   BEST %s" % Menu.clock(best) if best > 0.0 else ""]


func update_race(time_left: float, done: int, total: int, label: String, target: Vector3) -> void:
	_race_timer.text = "%d:%04.1f" % [int(time_left) / 60, fmod(maxf(time_left, 0.0), 60.0)]
	_race_timer.add_theme_color_override("font_color",
			Color(1.0, 0.35, 0.3) if time_left < 15.0 else Color(1, 1, 1))
	if done >= total:
		_race_info.text = "FINISH"
	else:
		_race_info.text = ("FINISH  ·  " if done == total - 1 else "CHECKPOINT %d / %d  ·  " % [done + 1, total]) + label
	_race_target = target


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("show_fps") and not event.is_echo():
		_fps.visible = not _fps.visible
		SaveData.set_setting("show_fps", _fps.visible)


func _update_fps(delta: float) -> void:
	_fps_time += delta
	_fps_frames += 1
	_fps_worst = maxf(_fps_worst, delta)
	if _fps_time >= 0.5:
		var fps := _fps_frames / _fps_time
		_fps.text = "%d FPS   ·   %.1f ms (slowest %.1f)   ·   %d draws" % [roundi(fps), 1000.0 / fps,
				_fps_worst * 1000.0, Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)]
		_fps.add_theme_color_override("font_color", Color(0.5, 1, 0.5) if fps >= 55.0 else (Color(1, 0.85, 0.3) if fps >= 30.0 else Color(1, 0.4, 0.35)))
		_fps_time = 0.0
		_fps_frames = 0
		_fps_worst = 0.0


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("toggle_help"):
		_help.visible = not _help.visible
		_help_time = -1.0
	if _fps.visible:
		_update_fps(delta)
	if _help_time > 0.0:
		# The help hides itself after a while; F1 brings it back.
		_help_time -= delta
		if _help_time <= 0.0:
			_help.visible = false
	_toast_time -= delta
	_toast.modulate.a = clampf(_toast_time, 0.0, 1.0)
	if _gap_box.visible:
		# Bright for a moment, then still there if you want it.
		_gap_time -= delta
		_gap_box.modulate.a = lerpf(0.5, 1.0, clampf(_gap_time, 0.0, 1.0))
	_area_time -= delta
	_area.modulate.a = clampf(_area_time, 0.0, 1.0)
	if car == null or car.stats == null:
		return
	_speed.text = "%d" % roundi(absf(car.speed) * MPH)
	_name_timer -= delta
	if city and _name_timer <= 0.0:
		_name_timer = 0.25
		var p: Vector3 = car.model.global_position
		var street: String = city.street_at(p)
		if street != "":
			_street.text = street
		var place: String = city.place_at(p)
		if place != "" and place != _place:
			show_area(place)
			_place = place
	_car_name.text = car.stats.display_name
	_show_damage(delta)
	_show_chase(delta)
	# Minimap: north-up, centred on the car, redrawn 20 times a second to save GPU.
	var p: Vector3 = car.model.global_position
	if _in_race:
		# Arrow points to the next checkpoint, relative to where the car is facing.
		var to := _race_target - p
		var bearing := atan2(-to.x, -to.z)
		_race_arrow.rotation = -angle_difference(car.heading, bearing)
		_race_dist.text = "%d m" % roundi(_metres if _metres >= 0.0 else Vector2(to.x, to.z).length())
		if _job:
			_show_job(p)
		# Checkpoint on the minimap (north-up), pinned to the edge when off the map.
		var half := MINIMAP_SIZE * 0.5
		var off := Vector2(to.x, to.z) / _map_cam.size * MINIMAP_SIZE
		if off.length() > half - 8.0:
			off = off.normalized() * (half - 8.0)
		_cp_marker.position = Vector2(half, half) + off
		for i in _rivals.size():
			var c: Node3D = (_rivals[i] as Racer).car
			var away: Vector3 = c.model.global_position - p
			var spot := Vector2(away.x, away.z) / _map_cam.size * MINIMAP_SIZE
			_rival_dots[i].visible = maxf(absf(spot.x), absf(spot.y)) < half - 4.0
			_rival_dots[i].position = Vector2(half, half) + spot
			_rival_dots[i].rotation = -c.heading
	if _ghost:
		var off: Vector3 = _ghost.car.model.global_position - p
		var at := Vector2(off.x, off.z) / _map_cam.size * MINIMAP_SIZE
		_ghost_dot.visible = _ghost.fade > 0.02 and maxf(absf(at.x), absf(at.y)) < MINIMAP_SIZE * 0.5 - 4.0
		_ghost_dot.position = Vector2(MINIMAP_SIZE, MINIMAP_SIZE) * 0.5 + at
		_ghost_dot.rotation = -_ghost.car.model.global_rotation.y
	_map_cam.global_position = Vector3(p.x, p.y + 400.0, p.z)
	_arrow.rotation = -car.heading
	_map_timer -= delta
	if _map_timer <= 0.0:
		_map_timer = 0.05
		_map_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE



func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Speedometer, bottom right.
	var speed_box := VBoxContainer.new()
	speed_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	speed_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	speed_box.position = Vector2(-40, -40)
	speed_box.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(speed_box)
	_speed = _label("0", 64, HORIZONTAL_ALIGNMENT_RIGHT)
	speed_box.add_child(_speed)
	speed_box.add_child(_label("MPH", 18, HORIZONTAL_ALIGNMENT_RIGHT))
	_car_name = _label("", 20, HORIZONTAL_ALIGNMENT_RIGHT)
	speed_box.add_child(_car_name)
	_build_damage_bar(speed_box)
	_build_chase_banner(root)

	# Mode, top centre.
	_mode = _label("CRUISE", 26, HORIZONTAL_ALIGNMENT_CENTER)
	_mode.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_mode.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_mode.position.y = 16
	root.add_child(_mode)
	# Frame rate (F3): frames a second, the slowest frame, and draw calls, every half second.
	_fps = _label("", 18, HORIZONTAL_ALIGNMENT_LEFT)
	_fps.position = Vector2(24, 16)
	_fps.visible = bool(SaveData.setting("show_fps", false))
	root.add_child(_fps)

	# Controls help, top left.
	_help = _label(HELP, 15, HORIZONTAL_ALIGNMENT_LEFT)
	_help.position = Vector2(20, 18)
	root.add_child(_help)

	# Centre-screen messages.
	_toast = _label("", 40, HORIZONTAL_ALIGNMENT_CENTER)
	_toast.set_anchors_preset(Control.PRESET_CENTER)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.grow_vertical = Control.GROW_DIRECTION_BOTH
	_toast.position.y -= 40
	root.add_child(_toast)

	# Current street, bottom centre.
	_street = _label("", 24, HORIZONTAL_ALIGNMENT_CENTER)
	_street.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_street.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_street.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_street.position.y -= 30
	root.add_child(_street)
	# The neighbourhood, just above it (in races).
	_area = _label("", 28, HORIZONTAL_ALIGNMENT_CENTER)
	_area.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_area.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_area.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_area.position.y -= 62
	_area.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	root.add_child(_area)

	_build_minimap(root)
	_build_race_hud(root)


# --- Damage and police ------------------------------------------------------------------

const BAR := Vector2(190, 12)


func _build_damage_bar(box: VBoxContainer) -> void:
	_damage_label = _label("DAMAGE", 14, HORIZONTAL_ALIGNMENT_RIGHT)
	box.add_child(_damage_label)
	_damage_bar = ColorRect.new()
	(_damage_bar as ColorRect).color = Color(0, 0, 0, 0.55)
	_damage_bar.custom_minimum_size = BAR
	_damage_bar.size_flags_horizontal = Control.SIZE_SHRINK_END
	_damage_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_damage_bar)
	_damage_fill = ColorRect.new()
	_damage_fill.position = Vector2(2, 2)
	_damage_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_damage_bar.add_child(_damage_fill)


func _show_damage(delta: float) -> void:
	_flash = fmod(_flash + delta, 0.6)
	var d: float = car.damage
	if _shown_damage < 0.0 or d < _shown_damage:
		_shown_damage = d
	_shown_damage = move_toward(_shown_damage, d, delta * 0.9)
	_damage_fill.size = Vector2((BAR.x - 4.0) * _shown_damage, BAR.y - 4.0)
	var c := Color(0.45, 0.85, 0.4).lerp(Color(1.0, 0.8, 0.15), clampf(_shown_damage / 0.5, 0.0, 1.0))
	if _shown_damage > 0.5:
		c = Color(1.0, 0.8, 0.15).lerp(Color(1.0, 0.2, 0.12), clampf((_shown_damage - 0.5) / 0.3, 0.0, 1.0))
	if d > 0.8 and _flash < 0.3:
		c = c.lightened(0.45)  # one more and that's it
	_damage_fill.color = c
	_damage_label.text = "WRECKED" if car.wrecked else "DAMAGE"


## Top right (under your place, in a race): flashing while the police are after you.
func _build_chase_banner(root: Control) -> void:
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	box.position = Vector2(-40, 150)
	box.add_theme_constant_override("separation", 0)
	box.visible = false
	root.add_child(box)
	_chase_box = box
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	for i in 2:
		var lamp := ColorRect.new()
		lamp.custom_minimum_size = Vector2(26, 14)
		lamp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lamp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_chase_lamps.append(lamp)
	row.add_child(_chase_lamps[0])
	_chase_label = _label("POLICE", 28, HORIZONTAL_ALIGNMENT_CENTER)
	row.add_child(_chase_label)
	row.add_child(_chase_lamps[1])
	_chase_note = _label("", 16, HORIZONTAL_ALIGNMENT_RIGHT)
	box.add_child(_chase_note)


func _show_chase(_delta: float) -> void:
	var on := police != null and police.chasing
	_chase_box.visible = on
	var n := 0
	if on:
		var first := _flash < 0.3
		_chase_lamps[0].color = Color(1.0, 0.12, 0.1) if first else Color(0.3, 0.02, 0.02)
		_chase_lamps[1].color = Color(0.02, 0.05, 0.35) if first else Color(0.2, 0.4, 1.0)
		if police.stopping > 0.05:
			_chase_note.text = "Stay put..."
		elif police.losing > 0.05:
			_chase_note.text = "Losing them... %d" % ceili(police.lose_after * (1.0 - police.losing))
		else:
			_chase_note.text = "Lose them, or pull over"
		for c in police.active:
			if c.state != Cop.CHASE or c.car.wrecked:
				continue
			if n >= _cop_dots.size():
				_cop_dots.append(_make_cop_dot())
			var dot := _cop_dots[n]
			var half := MINIMAP_SIZE * 0.5
			var away: Vector3 = c.car.model.global_position - car.model.global_position
			var spot := (Vector2(away.x, away.z) / _map_cam.size * MINIMAP_SIZE).clamp(
					Vector2(6.0 - half, 6.0 - half), Vector2(half - 6.0, half - 6.0))
			dot.position = Vector2(half, half) + spot
			dot.color = Color(1.0, 0.2, 0.15) if first == (n % 2 == 0) else Color(0.3, 0.5, 1.0)
			dot.visible = true
			n += 1
	for i in range(n, _cop_dots.size()):
		_cop_dots[i].visible = false


func _make_cop_dot() -> Polygon2D:
	var dot := Polygon2D.new()
	dot.polygon = PackedVector2Array([Vector2(-5, -5), Vector2(5, -5), Vector2(5, 5), Vector2(-5, 5)])
	var edge := Line2D.new()
	edge.points = dot.polygon
	edge.closed = true
	edge.width = 1.5
	edge.default_color = Color(1, 1, 1, 0.9)
	dot.add_child(edge)
	_map_overlay.add_child(dot)
	return dot


const MINIMAP_SIZE := 200.0


func _build_race_hud(root: Control) -> void:
	_race_box = VBoxContainer.new()
	_race_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_race_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_race_box.position.y = 52
	_race_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	_race_box.visible = false
	root.add_child(_race_box)
	_race_timer = _label("0:00.0", 46, HORIZONTAL_ALIGNMENT_CENTER)
	_race_box.add_child(_race_timer)
	_race_info = _label("", 20, HORIZONTAL_ALIGNMENT_CENTER)
	_race_box.add_child(_race_info)
	# Ahead of the ghost, or behind it: beside the clock.
	_gap_box = VBoxContainer.new()
	_gap_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_gap_box.position = Vector2(92, 60)
	_gap_box.add_theme_constant_override("separation", -6)
	_gap_box.visible = false
	root.add_child(_gap_box)
	_gap = _label("", 34, HORIZONTAL_ALIGNMENT_LEFT)
	_gap_box.add_child(_gap)
	_gap_who = _label("", 14, HORIZONTAL_ALIGNMENT_LEFT)
	_gap_box.add_child(_gap_who)
	# Your place, top right, big.
	var pb := VBoxContainer.new()
	pb.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	pb.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	pb.position = Vector2(-40, 14)
	pb.add_theme_constant_override("separation", -10)
	pb.visible = false
	root.add_child(pb)
	_place_box = pb
	_place_label = _label("", 72, HORIZONTAL_ALIGNMENT_RIGHT)
	pb.add_child(_place_label)
	_place_of = _label("", 24, HORIZONTAL_ALIGNMENT_RIGHT)
	pb.add_child(_place_of)
	_job_name = _label("", 14, HORIZONTAL_ALIGNMENT_RIGHT)
	pb.add_child(_job_name)
	_job_bar = ColorRect.new()
	(_job_bar as ColorRect).color = Color(0, 0, 0, 0.55)
	_job_bar.custom_minimum_size = BAR
	_job_bar.size_flags_horizontal = Control.SIZE_SHRINK_END
	_job_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pb.add_child(_job_bar)
	_job_fill = ColorRect.new()
	_job_fill.position = Vector2(2, 2)
	_job_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_job_bar.add_child(_job_fill)
	# Direction arrow under the timer.
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, 70)
	_race_box.add_child(holder)
	_race_arrow = Polygon2D.new()
	_race_arrow.polygon = PackedVector2Array([Vector2(0, -26), Vector2(20, 10), Vector2(7, 4),
			Vector2(7, 24), Vector2(-7, 24), Vector2(-7, 4), Vector2(-20, 10)])
	_race_arrow.color = Color(1.0, 0.85, 0.15)
	_race_arrow.position = Vector2(0, 34)
	_race_arrow.visible = false
	holder.add_child(_race_arrow)
	_race_dist = _label("", 16, HORIZONTAL_ALIGNMENT_CENTER)
	_race_box.add_child(_race_dist)
	# Keep the arrow centred as the box resizes.
	holder.resized.connect(func(): _race_arrow.position = Vector2(holder.size.x * 0.5, 34))


func _build_minimap(root: Control) -> void:
	var size := int(MINIMAP_SIZE)
	var frame := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.6)
	style.set_border_width_all(3)
	style.border_color = Color(1, 1, 1, 0.8)
	style.set_content_margin_all(3)
	frame.add_theme_stylebox_override("panel", style)
	frame.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	frame.position = Vector2(24, -24)
	root.add_child(frame)

	var container := SubViewportContainer.new()
	container.custom_minimum_size = Vector2(size, size)
	container.stretch = true
	frame.add_child(container)
	_map_viewport = SubViewport.new()
	_map_viewport.size = Vector2i(size, size)
	_map_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_map_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_map_viewport.positional_shadow_atlas_size = 0
	container.add_child(_map_viewport)

	_map_cam = Camera3D.new()
	_map_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_map_cam.size = 260.0
	_map_cam.far = 900.0
	_map_cam.rotation_degrees = Vector3(-90, 0, 0)
	_map_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.12, 0.3, 0.42)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.6
	_map_cam.environment = env
	_map_viewport.add_child(_map_cam)
	_map_cam.current = true

	# Player arrow in the centre (the map moves, the arrow rotates).
	var overlay := Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.add_child(overlay)
	_map_overlay = overlay
	overlay.clip_contents = true
	_route = Line2D.new()
	_route.width = 5.0
	_route.default_color = Color(0.35, 0.72, 1.0, 0.75)
	_route.joint_mode = Line2D.LINE_JOINT_ROUND
	_route.visible = false
	overlay.add_child(_route)
	_arrow = Polygon2D.new()
	_arrow.polygon = PackedVector2Array([Vector2(0, -10), Vector2(7, 8), Vector2(0, 4), Vector2(-7, 8)])
	_arrow.color = Color(1.0, 0.2, 0.15)
	_arrow.position = Vector2(size, size) * 0.5
	overlay.add_child(_arrow)
	_ghost_dot = Polygon2D.new()
	_ghost_dot.polygon = PackedVector2Array([Vector2(0, -9), Vector2(6, 7), Vector2(0, 3), Vector2(-6, 7)])
	_ghost_dot.color = Color(GhostCar.ICE, 0.45)
	var outline := Line2D.new()
	outline.points = _ghost_dot.polygon
	outline.closed = true
	outline.width = 1.5
	outline.default_color = Color(0.9, 0.98, 1.0)
	_ghost_dot.add_child(outline)
	_ghost_dot.visible = false
	overlay.add_child(_ghost_dot)
	_cp_marker = Polygon2D.new()
	_cp_marker.polygon = PackedVector2Array([Vector2(0, -7), Vector2(7, 0), Vector2(0, 7), Vector2(-7, 0)])
	_cp_marker.color = Color(1.0, 0.85, 0.15)
	_cp_marker.visible = false
	overlay.add_child(_cp_marker)
	var north := _label("N", 14, HORIZONTAL_ALIGNMENT_CENTER)
	north.position = Vector2(size * 0.5 - 6, 2)
	overlay.add_child(north)


func _label(t: String, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.text = t
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", Color(1, 1, 1))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	l.add_theme_constant_override("outline_size", maxi(4, font_size / 6))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
