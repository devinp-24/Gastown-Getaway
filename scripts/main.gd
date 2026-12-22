extends Node3D
## Wires the game together: loads Vancouver, drops the car in, hooks up the
## camera, HUD and engine sound, and handles car switching and pausing.
##
## Test hooks (pass after `--` on the command line):
##   --autotest           drive scripted checks, print results, quit
##   --screenshot=PATH    drive for a moment, save a PNG, quit
##     --at=LANDMARK      ...starting near a landmark (e.g. steam_clock, bc_place)
##     --view=N --car=N   ...with this camera view and car
##     --aerial           ...seen from high up instead of the chase camera
##     --time=N           ...at a time of day (0 afternoon, 1 sunset, 2 night, 3 sunrise)
##     --goto=X,Z[,YAW]   ...on the road nearest this spot
##     --cam=X,Y,Z,LX,LY,LZ  free camera at X,Y,Z looking at LX,LY,LZ
##     --map              ...with the city map open
##     --race=N           ...a few seconds into Blitz race N
##     --siren            ...with the police car's lights on
##     --traffic[=N]      ...with traffic and pedestrians (density N, default 1)
##     --perf             ...and print average render stats (draw calls, triangles) over 30 frames
##     --menu=NAME        ...with a menu open: title, main, races, vehicles, controls,
##                        options, records (the front end), or pause

## The roster, slowest to fastest after the default; the bus last. Keys 1-6 in Cruise.
const CARS: Array[CarStats] = [
	preload("res://cars/cascade.tres"),
	preload("res://cars/cruiser.tres"),
	preload("res://cars/cypress.tres"),
	preload("res://cars/fiamma.tres"),
	preload("res://cars/velox.tres"),
	preload("res://cars/metro_bus.tres"),
]
const MPH := 2.23694

var car_index := 0
var time_of_day: Node
var city_map: CanvasLayer
var blitz: Node3D
var menu: CanvasLayer
var sfx: Node
var front_end: CanvasLayer
var menu_cam: Camera3D
var traffic: Traffic
var people: Pedestrians

@onready var city: Node3D = $City
@onready var car: Node3D = $Car
@onready var cam: Camera3D = $ChaseCamera
@onready var hud: CanvasLayer = $HUD
@onready var engine: AudioStreamPlayer = $EngineAudio
@onready var sun: DirectionalLight3D = $Sun


func _ready() -> void:
	# Main keeps running while paused so it can unpause; the world does not.
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.apply_all()
	engine.bus = "Engine"
	for n in [city, car, cam, engine]:
		n.process_mode = Node.PROCESS_MODE_PAUSABLE
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)

	car.road_finder = city.road_point_near
	car.spawn(city.spawn_point, CARS[car_index])
	cam.car = car
	hud.car = car
	hud.city = city
	engine.car = car
	cam.snap()
	car.teleported.connect(cam.snap)
	hud.set_mode_text("CRUISE")

	time_of_day = preload("res://scripts/time_of_day.gd").new()
	time_of_day.sun = sun
	time_of_day.env = $WorldEnvironment.environment
	time_of_day.city = city
	add_child(time_of_day)
	time_of_day.apply(0)
	time_of_day.changed.connect(_on_time_changed)

	city_map = preload("res://scripts/city_map.gd").new()
	city_map.city = city
	city_map.car = car
	add_child(city_map)
	city_map.travel.connect(_travel_to)

	traffic = Traffic.new()
	traffic.name = "Traffic"
	traffic.player = car
	traffic.camera = cam
	traffic.density = FrontEnd.DENSITIES[clampi(int(SaveData.setting("traffic_level", 2)), 0, 3)][1]
	traffic.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(traffic)
	car.on_traffic_hit = traffic.on_player_hit
	people = Pedestrians.new()
	people.name = "Pedestrians"
	people.traffic = traffic
	people.density = FrontEnd.DENSITIES[clampi(int(SaveData.setting("pedestrian_level", 2)), 0, 3)][1]
	people.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(people)
	car.teleported.connect(func():
		if people.density > 0.0 and traffic.player.ball.global_position.distance_to(_people_centre()) > 120.0:
			people.reset_around())
	var lights := preload("res://scripts/traffic/traffic_lights.gd").new()
	lights.name = "TrafficLights"
	lights.traffic = traffic
	lights.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(lights)
	car.teleported.connect(traffic.on_player_teleported)

	sfx = preload("res://scripts/sfx.gd").new()
	add_child(sfx)
	blitz = preload("res://scripts/blitz.gd").new()
	blitz.name = "Blitz"
	blitz.car = car
	blitz.hud = hud
	blitz.sfx = sfx
	blitz.time_of_day = time_of_day
	blitz.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(blitz)
	blitz.finished.connect(_on_race_finished)
	menu = preload("res://scripts/menu.gd").new()
	menu.races = blitz.races
	add_child(menu)
	menu.resume_pressed.connect(_resume)
	menu.race_chosen.connect(_start_race)
	menu.restart_pressed.connect(func(): _resume(); blitz.restart())
	menu.leave_race_pressed.connect(func(): _resume(); blitz.stop())
	menu.main_menu_pressed.connect(open_front_end.bind("main"))
	menu.quit_pressed.connect(func(): get_tree().quit())

	front_end = preload("res://scripts/front_end.gd").new()
	front_end.cars = Array(CARS)
	front_end.races = blitz.races
	front_end.places = city.map_points()
	front_end.sfx = sfx
	add_child(front_end)
	front_end.go.connect(_on_go)
	front_end.time_preview.connect(func(i: int): time_of_day.apply(i))
	front_end.quit_game.connect(func(): get_tree().quit())
	menu_cam = preload("res://scripts/menu_camera.gd").new()
	menu_cam.city = city
	menu_cam.fade = front_end.fade_rect()
	add_child(menu_cam)

	var args := OS.get_cmdline_user_args()
	var testing := false
	for a in args:
		if a == "--autotest":
			testing = true
			_autotest()
		elif a.begins_with("--screenshot="):
			testing = true
			_screenshot(a.get_slice("=", 1))
	if not testing:
		# Your last car and colour, then the title screen.
		var last := clampi(int(SaveData.setting("car", 0)), 0, CARS.size() - 1)
		car.paint_override = front_end.paint_for(CARS[last])
		car_index = last
		car.set_stats(CARS[last])
		open_front_end.call_deferred("title")


func _unhandled_input(event: InputEvent) -> void:
	if (city_map and city_map.is_open()) or (front_end and front_end.is_open()):
		return
	if event.is_action_pressed("pause"):
		if menu.is_open():
			_resume()
		else:
			get_tree().paused = true
			menu.open_pause(blitz.in_race())
	elif get_tree().paused:
		return
	elif event.is_action_pressed("next_car"):
		select_car((car_index + 1) % CARS.size())
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode
		if k >= KEY_1 and k < KEY_1 + CARS.size():
			select_car(k - KEY_1)


func _resume() -> void:
	menu.close()
	get_tree().paused = false


func _start_race(i: int) -> void:
	_resume()
	blitz.start(i)


func _on_race_finished(race: Dictionary, success: bool, seconds: float) -> void:
	var info := {"race": race, "success": success, "seconds": seconds, "record": false,
			"best": SaveData.best_time(race["id"]), "unlocked_next": false}
	if success:
		info["record"] = SaveData.record_time(race["id"], seconds)
		info["best"] = SaveData.best_time(race["id"])
		var before := SaveData.unlocked()
		SaveData.unlock(int(race["index"]) + 2)
		info["unlocked_next"] = SaveData.unlocked() > before and int(race["index"]) + 1 < blitz.races.size()
	# Let the finish sink in, then show the results.
	await get_tree().create_timer(2.2, false).timeout
	if blitz.race.get("id", "") != race["id"] or blitz.running:
		return  # the player already restarted
	get_tree().paused = true
	menu.open_results(info)


func _on_time_changed(preset: String, night: float) -> void:
	hud.toast(preset)
	if traffic:
		traffic.night = night > 0.6
	car.set_headlights(night > 0.3)


## Jump to a place picked on the city map: its viewpoint (a spot on a proper street, in
## the open, facing it with a clear view; see compute_views in tools/build_city.py), or
## failing that the nearest road.
func _travel_to(pos: Vector3, view := {}) -> void:
	if not view.is_empty():
		var spot := Vector3(view["pos"][0], float(view.get("deck", 0.0)), view["pos"][1])
		var heading := float(view["heading"])
		# Arrive in the right-hand lane (not on the centre line), facing the same way.
		# Only if the place is still in view from the lane (a few metres to the side).
		if traffic and traffic.net:
			var lane := traffic.net.nearest_lane(spot, Vector3(-sin(heading), 0.0, -cos(heading)), 10.0)
			if not lane.is_empty() and view.has("aim"):
				var aim := Vector3(view["aim"][0], view["aim"][1], view["aim"][2])
				var eye: Vector3 = lane["point"] + Vector3.UP * 3.0
				var q := PhysicsRayQueryParameters3D.create(eye, aim)
				q.collision_mask = 1
				var hit := get_world_3d().direct_space_state.intersect_ray(q)
				if hit.is_empty() or Vector2(hit.position.x, hit.position.z).distance_to(Vector2(aim.x, aim.z)) \
						< float(view.get("radius", 0.0)) + 12.0:
					spot = lane["point"]
		var from := spot + Vector3.UP * 5.0
		car._teleport(car._surface_below(from), heading)
		cam.snap()
		return
	var road: Dictionary = city.road_point_near(pos + Vector3(25, 0, 25), car.heading)
	var to: Vector3 = pos - road["pos"]
	car._teleport(car._surface_below(road["pos"] + Vector3.UP * 30.0), atan2(-to.x, -to.z))
	cam.snap()


func select_car(i: int) -> void:
	if i == car_index or (blitz and blitz.running):
		return
	car_index = i
	car.paint_override = front_end.paint_for(CARS[i]) if front_end else Color(0, 0, 0, 0)
	car.swap_stats(CARS[i])
	car.set_headlights(time_of_day.PRESETS[time_of_day.index]["night"] > 0.3)
	hud.toast(CARS[i].display_name)


## Roughly where the pedestrians are (for refilling them after a teleport).
func _people_centre() -> Vector3:
	if people.people.is_empty():
		return Vector3(1e9, 0, 1e9)
	var c := Vector3.ZERO
	for p in people.people:
		c += (p as Pedestrians.Person).pos
	return c / people.people.size()


## The menus, with the city fly-by behind them. The game waits underneath.
func open_front_end(at := "main") -> void:
	if blitz.running or blitz.in_race():
		blitz.stop()
	menu.close()
	if city_map.is_open():
		city_map.toggle()
	get_tree().paused = true
	hud.visible = false
	car.model.visible = false
	menu_cam.start()
	front_end.open(at)


## "Go Drive!": set up the car, paint, time of day and mode from the menus, and go.
func _on_go(setup: Dictionary) -> void:
	front_end.close()
	menu_cam.stop()
	cam.make_current()
	hud.visible = true
	car.model.visible = true
	blitz.stop()
	car_index = int(setup["car"])
	car.paint_override = setup["paint"]
	car.swap_stats(CARS[car_index])
	time_of_day.apply(int(setup["time"]))
	traffic.density = float(setup.get("traffic", 1.0))
	people.density = float(setup.get("pedestrians", 1.0))
	get_tree().paused = false
	if setup["mode"] == "blitz":
		var r: Dictionary = blitz.races[int(setup["race"])]
		SaveData.set_setting("last_race_name", r["name"])
		blitz.start(int(setup["race"]))
	else:
		hud.set_mode_text("CRUISE")
		var at := int(setup["start"])
		if at <= 0:
			car.respawn()
		else:
			var pt: Array = city.map_points()[at - 1]
			_travel_to(pt[1], pt[2])
		hud.toast(CARS[car_index].display_name)
	cam.snap()
	traffic.reset_around()
	people.reset_around()
	hud.show_help(12.0)


# --- Automated checks ---------------------------------------------------------

var _ok := true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		push_error(msg)
		_ok = false


## True if a box (centre, full size) touches no buildings or world geometry.
func _clear_box(centre: Vector3, size: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var b := BoxShape3D.new()
	b.size = size
	q.shape = b
	q.transform = Transform3D(Basis(), centre)
	q.collision_mask = 1
	q.exclude = [car.ball.get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


func _hold(action: String, seconds: float, strength := 1.0) -> void:
	Input.action_press(action, strength)
	await get_tree().create_timer(seconds).timeout
	Input.action_release(action)


func _log(label: String) -> void:
	var p: Vector3 = car.ball.global_position
	print("%-24s pos=(%.0f, %.1f, %.0f) %5.1f mph  heading=%4.0f  grounded=%s  street='%s'  area='%s'" % [
		label, p.x, p.y, p.z, absf(car.speed) * MPH, rad_to_deg(car.heading), car.grounded,
		city.street_at(p), city.place_at(p)])


func _autotest() -> void:
	traffic.density = 0.0  # tests that need traffic turn it on themselves
	traffic.reset_around()
	people.density = 0.0
	people.reset_around()
	await get_tree().create_timer(0.6).timeout
	# --only=bridges (etc.) runs one check, for quick iteration.
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			var fn := "_%s_test" % a.get_slice("=", 1).trim_suffix("s")
			await call(fn)
			print("AUTOTEST ", "PASSED" if _ok else "FAILED")
			get_tree().quit(0 if _ok else 1)
			return
	_log("start")
	var start: Vector3 = car.ball.global_position
	_check(car.grounded, "car not on the ground at spawn")
	_check(city.street_at(start) == "Water Street", "spawn is not on Water Street")
	_check(city.place_at(start) == "Gastown", "spawn is not in Gastown")

	await _hold("accelerate", 3.0)
	_log("after 3s throttle")
	_check(absf(car.speed) * MPH > 25.0, "too slow after 3s")
	_check(car.ball.global_position.distance_to(start) > 25.0, "car did not move")

	await _hold("brake", 1.2)
	_log("after braking")
	_check(car.speed < 1.5, "brakes too weak")

	await _hold("brake", 2.5)
	_log("reversing")
	_check(car.speed < -1.0, "reverse did not work")

	# Each car from the start line.
	for i in CARS.size():
		select_car(i)
		car.respawn()
		await get_tree().create_timer(0.3).timeout
		# Peak speed: the quickest cars reach the Steam Clock inside 2.5 s.
		var peak := 0.0
		Input.action_press("accelerate")
		for f in 150:
			await get_tree().physics_frame
			peak = maxf(peak, absf(car.speed) * MPH)
		Input.action_release("accelerate")
		_log("car %s (peak %.0f mph)" % [CARS[i].display_name, peak])
		_check(peak > CARS[i].top_speed_mph * 0.25, "%s too slow" % CARS[i].display_name)
	select_car(1)

	# Drive up the Burrard Bridge from one end.
	var bridge := _street_start("Burrard Street Bridge")
	_check(not bridge.is_empty(), "Burrard Street Bridge not found in street data")
	if not bridge.is_empty():
		car._teleport(bridge["pos"], bridge["heading"])
		await get_tree().create_timer(0.3).timeout
		var peak := 0.0
		Input.action_press("accelerate")
		for k in 420:
			await get_tree().physics_frame
			peak = maxf(peak, car.ball.global_position.y)
		Input.action_release("accelerate")
		_log("on Burrard Bridge (peak %.1f m)" % peak)
		_check(peak > 8.0, "did not climb the bridge deck (peak %.1f m)" % peak)

	# Drop into False Creek: should come back onto a road.
	var b: Rect2 = city.bounds
	car._teleport(Vector3(200.0, 20.0, 1950.0), 0.0)
	await get_tree().create_timer(3.0).timeout
	_log("after swim")
	var p: Vector3 = car.ball.global_position
	_check(p.y > -1.0 and car.grounded, "not back on dry land after falling in the water")
	_check(city.street_at(p, 20.0) != "", "reset did not land on a street")
	_check(b.has_point(Vector2(p.x, p.z)), "car outside the map")

	# Crash reset puts you on the nearest road.
	car._teleport(Vector3(car.ball.global_position.x + 3.0, 6.0, car.ball.global_position.z), car.heading)
	car.reset_upright()
	await get_tree().create_timer(1.0).timeout
	_log("after reset")
	_check(car.grounded, "not grounded after reset")

	# Time of day cycles and the city lights come on at night.
	time_of_day.apply(2)
	_check(city._night == 1.0, "night mode did not light the city")
	time_of_day.apply(0)
	_check(city._night == 0.0, "day mode did not switch the lights off")
	# City map: opening pauses the game, travelling moves the car to a landmark.
	city_map.toggle()
	_check(get_tree().paused, "map did not pause the game")
	city_map.toggle()
	_check(not get_tree().paused, "closing the map did not unpause")
	await _travel_test()

	await _race_test()

	await _bounce_test()
	await _bridge_test()
	await _performance_test()
	await _traffic_test()
	await _pedestrian_test()
	await _fps_counter_test()
	await _visual_integrity_test()
	await _road_furniture_test()
	await _menu_test()

	print("AUTOTEST ", "PASSED" if _ok else "FAILED")
	get_tree().quit(0 if _ok else 1)


## Blitz: countdown freezes the car, gates count in order, finishing unlocks the
## next race and saves the time; running out of time fails.
func _race_test() -> void:
	SaveData.path = "user://autotest_progress.cfg"
	SaveData.reset()
	_check(SaveData.unlocked() == 1, "fresh save should have one race open")
	_check(blitz.races.size() >= 6, "expected at least 6 Blitz races")
	var finished := []
	var on_finish := func(r, ok, t): finished.append([r["id"], ok, t])
	blitz.finished.connect(on_finish)

	blitz.start(0)
	Input.action_press("accelerate")
	await get_tree().create_timer(2.0).timeout
	_check(absf(car.speed) < 1.0, "car moved during the countdown")
	await get_tree().create_timer(2.0).timeout
	Input.action_release("accelerate")
	_check(blitz.running, "race did not start after the countdown")
	var cps: Array = blitz.race["checkpoints"]
	for i in cps.size():
		var g: Node3D = blitz._gates[i]
		var d := Vector2(cps[i]["dir"][0], cps[i]["dir"][1])
		car._teleport(g.position + Vector3.UP * 0.2, atan2(-d.x, -d.y))
		await get_tree().physics_frame
		await get_tree().physics_frame
		_check(blitz.next_index == i + 1 or not blitz.running, "checkpoint %d did not register" % (i + 1))
	_log("Blitz race 1 done")
	_check(finished.size() == 1 and finished[0][1], "race 1 did not finish successfully")
	await get_tree().create_timer(2.6).timeout
	_check(menu.is_open() and get_tree().paused, "results screen did not open")
	_check(SaveData.unlocked() == 2, "finishing race 1 did not unlock race 2")
	_check(SaveData.best_time(blitz.races[0]["id"]) > 0.0, "best time not saved")
	_resume()

	# Out of time.
	blitz.start(1)
	await get_tree().create_timer(4.0).timeout
	blitz.time_left = 0.5
	await get_tree().create_timer(1.0).timeout
	_check(finished.size() == 2 and not finished[1][1], "running out of time did not fail the race")
	await get_tree().create_timer(2.6).timeout
	_resume()
	blitz.stop()
	_check(car.controls_enabled and not blitz.in_race(), "leaving the race did not return to free roam")

	# Every race's start and gates are on an open road: solid underneath, open sky above
	# (not under or inside a building), and room to drive through.
	for r in blitz.races.size():
		blitz.start(r)
		var spots: Array = [[car.ball.global_position - Vector3.UP * car.stats.ball_radius, "start"]]
		for i in blitz._gates.size():
			spots.append([blitz._gates[i].position, "checkpoint %d (%s)" % [i + 1, blitz.race["checkpoints"][i]["label"]]])
		for spot in spots:
			var p: Vector3 = spot[0]
			var what := "%s: %s" % [blitz.races[r]["name"], spot[1]]
			var below: Vector3 = car._surface_below(p + Vector3.UP * 2.0)
			_check(absf(below.y - p.y) < 1.5, what + " floats or is buried")
			var sky: Vector3 = car._surface_below(p + Vector3.UP * 190.0)
			_check(absf(sky.y - p.y) < 1.5, what + " is under or inside something (hit %.1f m up)" % (sky.y - p.y))
			_check(_clear_box(p + Vector3.UP * 2.6, Vector3(7.0, 3.0, 7.0)),
					what + " has walls or objects within 3.5 m")
		blitz.stop()
	blitz.finished.disconnect(on_finish)
	SaveData.reset()
	SaveData.path = "user://progress.cfg"
	time_of_day.apply(0)


## Drive flat out down the longest straight street segments and count bumps:
## frames where the car is thrown upward on level ground. There should be none.
func _bounce_test() -> void:
	var segs: Array = []
	for s in city._data["streets"]:
		var pts: Array = s["pts"]
		for k in pts.size() - 1:
			var a := Vector2(pts[k][0], pts[k][1])
			var b := Vector2(pts[k + 1][0], pts[k + 1][1])
			if a.distance_to(b) > 160.0 and city.bounds.grow(-30.0).has_point(a) and city.bounds.grow(-30.0).has_point(b):
				segs.append([a.distance_to(b), a, b, s["name"]])
	segs.sort_custom(func(x, y): return x[0] > y[0])
	select_car(1)
	var total_bumps := 0
	var worst := 0.0
	var tested := 0
	for seg in segs:
		if tested >= 16:
			break
		var a: Vector2 = seg[1]
		var b: Vector2 = seg[2]
		var d := (b - a).normalized()
		var start := Vector3(a.x, 0.0, a.y) + Vector3(d.x, 0, d.y) * 5.0
		car._teleport(car._surface_below(start + Vector3.UP * 3.0), atan2(-d.x, -d.y))
		if car.ball.global_position.y > 1.5:
			continue  # a bridge or viaduct: not level ground
		tested += 1
		await get_tree().create_timer(0.3).timeout
		Input.action_press("accelerate")
		var bumps := 0
		var max_vy := 0.0
		var frames := int(minf(seg[0] / 40.0, 5.0) * 60.0)
		for f in frames:
			await get_tree().physics_frame
			var vy: float = car.ball.linear_velocity.y
			var level: bool = car.ground_normal.y > 0.995 and car.ball.global_position.y < 1.2
			if level and vy > 0.6:
				bumps += 1
				if bumps <= 3:
					var bp: Vector3 = car.ball.global_position
					print("    bump at (%.1f, %.2f, %.1f) vy %.2f  chunk-local (%.1f, %.1f)" % [
						bp.x, bp.y, bp.z, vy, fposmod(bp.x, 400.0), fposmod(bp.z, 400.0)])
			if level:
				max_vy = maxf(max_vy, vy)
		Input.action_release("accelerate")
		total_bumps += bumps
		worst = maxf(worst, max_vy)
		print("  bounce check %-28s %4.0f m  top %5.1f mph  bump frames %d  max up %.2f m/s" % [
			seg[3], seg[0], absf(car.speed) * MPH, bumps, max_vy])
	print("bounce test: %d streets, %d bump frames, worst upward kick %.2f m/s" % [tested, total_bumps, worst])
	_check(total_bumps == 0, "car bounced on level roads (%d frames)" % total_bumps)


## The point `ahead` metres further along a polyline than the point nearest to p.
func _ahead_on(line: Array, p: Vector2, ahead: float) -> Vector2:
	var best := INF
	var best_s := 0.0
	var run := 0.0
	for k in line.size() - 1:
		var a := Vector2(line[k][0], line[k][1])
		var b := Vector2(line[k + 1][0], line[k + 1][1])
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		if p.distance_to(q) < best:
			best = p.distance_to(q)
			best_s = run + a.distance_to(q)
		run += a.distance_to(b)
	var want := minf(best_s + ahead, run)
	run = 0.0
	for k in line.size() - 1:
		var a := Vector2(line[k][0], line[k][1])
		var b := Vector2(line[k + 1][0], line[k + 1][1])
		var L := a.distance_to(b)
		if run + L >= want:
			return a.lerp(b, (want - run) / maxf(L, 0.01))
		run += L
	return Vector2(line[-1][0], line[-1][1])


## Debug: deck height profile along a line (--only=profile --line=x0,z0,x1,z1).
func _profile_test() -> void:
	var v := PackedFloat64Array()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--line="):
			v = a.get_slice("=", 1).split_floats(",")
	var a := Vector2(v[0], v[1])
	var b := Vector2(v[2], v[3])
	var n := int(a.distance_to(b) / 0.5)
	var side := (b - a).normalized().orthogonal()
	for k in n + 1:
		var p := a.lerp(b, float(k) / n)
		var line := "%6.1f %7.1f:" % [p.x, p.y]
		for off in [-3.0, 0.0, 3.0]:
			var q: Vector2 = p + side * off
			var hit: Vector3 = car._surface_below(Vector3(q.x, 60.0, q.y))
			line += "  %6.2f" % hit.y
		print(line)


## Developer tool (`-- --autotest --only=render_report`, not part of the autotest): the
## triangles in the scene by part, counting MultiMesh instances that are drawn, and which
## of them cast shadows. Use it to find what is heavy to draw.
func _render_report_test() -> void:
	var spot: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "hotel_vancouver":
			spot = lm["view"]
	_travel_to(Vector3.ZERO, spot)
	traffic.density = 1.0
	traffic.reset_around()
	people.density = 1.0
	people.reset_around()
	await get_tree().create_timer(4.0).timeout
	var groups := {}
	var stack: Array = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if n is GeometryInstance3D and (n as Node3D).is_visible_in_tree():
			var tris := 0
			var mult := 1
			var mesh: Mesh = null
			if n is MeshInstance3D:
				mesh = (n as MeshInstance3D).mesh
			elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
				var mm := (n as MultiMeshInstance3D).multimesh
				mesh = mm.mesh
				mult = mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
			if mesh == null:
				continue
			for si in mesh.get_surface_count():
				var a := mesh.surface_get_arrays(si)
				var idx = a[Mesh.ARRAY_INDEX]
				tris += (idx.size() if idx else a[Mesh.ARRAY_VERTEX].size()) / 3
			var path := str(get_path_to(n)).split("/")
			var key := "/".join(path.slice(0, mini(3, path.size() - 1))) + (" [MM]" if n is MultiMeshInstance3D else "")
			var shadow := (n as GeometryInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if not groups.has(key):
				groups[key] = [0, 0, 0, 0]
			groups[key][0] += tris * mult
			groups[key][1] += 1
			groups[key][2] += tris * mult if shadow else 0
			groups[key][3] += mesh.get_surface_count()
	var keys := groups.keys()
	keys.sort_custom(func(x, y): return groups[x][0] > groups[y][0])
	var total := 0
	for k in keys:
		total += groups[k][0]
	print("TOTAL tris in scene: ", total)
	var by_top := {}
	for k in keys:
		var top: String = String(k).split("/")[0] + ("/" + String(k).split("/")[1] if String(k).split("/").size() > 1 else "")
		by_top[top] = by_top.get(top, 0) + groups[k][3]
	print("  surfaces by group: ", by_top)
	for k in keys.slice(0, 25):
		print("  %10d tris  %10d shadow  %5d nodes %5d surf  %s" % [groups[k][0], groups[k][2], groups[k][1], groups[k][3], k])


## Drag race: every car from a standstill down the longest straight street for 4 s.
## The roster must finish in order (bus, then each faster car), as their stats say.
func _performance_test() -> void:
	var best: Array = []
	for st in city._data["streets"]:
		var pts: Array = st["pts"]
		for k in pts.size() - 1:
			var a := Vector2(pts[k][0], pts[k][1])
			var b := Vector2(pts[k + 1][0], pts[k + 1][1])
			if city.bounds.grow(-30.0).has_point(a) and city.bounds.grow(-30.0).has_point(b) \
					and (best.is_empty() or a.distance_to(b) > best[0]):
				best = [a.distance_to(b), a, b, st["name"]]
	var a: Vector2 = best[1]
	var b: Vector2 = best[2]
	var d := (b - a).normalized()
	var order := [5, 0, 1, 2, 3, 4]  # slowest to fastest: bus, Cascade, Cruiser, Cypress, Fiamma, Velox
	var results := {}
	for i in CARS.size():
		select_car(i)
		car._teleport(car._surface_below(Vector3(a.x, 40.0, a.y) + Vector3(d.x, 0, d.y) * 5.0), atan2(-d.x, -d.y))
		await get_tree().create_timer(0.3).timeout
		var start: Vector3 = car.ball.global_position
		await _hold("accelerate", 4.0)
		results[i] = [absf(car.speed) * MPH, Vector2(car.ball.global_position.x - start.x, car.ball.global_position.z - start.z).length()]
		print("  drag race %-10s %5.1f mph after 4 s, %5.1f m  (top %3.0f mph)" % [
			CARS[i].display_name, results[i][0], results[i][1], CARS[i].top_speed_mph])
		Input.action_release("accelerate")
	for k in order.size() - 1:
		var slow: int = order[k]
		var fast: int = order[k + 1]
		_check(results[fast][1] > results[slow][1], "%s should out-drag %s" % [CARS[fast].display_name, CARS[slow].display_name])
		_check(CARS[fast].top_speed_mph > CARS[slow].top_speed_mph, "%s should have a higher top speed than %s" % [
			CARS[fast].display_name, CARS[slow].display_name])
	select_car(0)
	# The police car's siren and flashers.
	select_car(1)
	await get_tree().physics_frame
	_check(not car._flashers.is_empty(), "the Cruiser has no flashers")
	car.toggle_siren()
	await get_tree().create_timer(0.7).timeout
	_check(car.siren_on, "the siren did not switch on")
	car.toggle_siren()
	select_car(0)
	_log("drag race on %s" % best[3])


## Traffic: fills the area, drives, keeps apart, obeys lights, stops for the player and
## honks, gets knocked flying in a crash, refills after a teleport, and stays cheap.
func _traffic_test() -> void:
	var t := traffic
	select_car(0)
	var spot: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "hotel_vancouver":
			spot = lm["view"]
	# Park the player out of the way, beside the road.
	_travel_to(Vector3.ZERO, spot)
	car.controls_enabled = false
	t.density = 1.0
	t.reset_around()
	await get_tree().physics_frame
	var n := t.active_count()
	print("  traffic: %d cars around Hotel Vancouver" % n)
	_check(n >= 15, "too little traffic downtown (%d cars)" % n)
	var start := {}
	for c in t.cars:
		start[c] = (c as Traffic.TrafficCar).pos
	t.red_runs = 0
	t.busy_usec = 0
	t.busy_frames = 0
	var overlaps := 0
	for f in 60 * 15:
		await get_tree().physics_frame
		if f % 30 == 0:
			for i in t.cars.size():
				for j in range(i + 1, t.cars.size()):
					var a: Traffic.TrafficCar = t.cars[i]
					var b: Traffic.TrafficCar = t.cars[j]
					if not a.knocked and not b.knocked and a.pos.distance_to(b.pos) < 2.5:
						overlaps += 1
	# Drawing: every car in view is drawn, and cars behind the camera aren't.
	await get_tree().process_frame
	var in_view := 0
	var behind := 0
	for c in t.cars:
		var tc := c as Traffic.TrafficCar
		if cam.is_position_in_frustum(tc.xf.origin):
			in_view += 1
		elif cam.global_position.distance_to(tc.xf.origin) > 40.0 and not Traffic._in_view(cam.get_frustum(), tc.xf.origin, 14.0):
			behind += 1  # clearly out of view (a car just off the edge can still show)
	var drawn := t.drawn_near + t.drawn_far
	print("  traffic: %d cars drawn (%d full, %d far boxes); %d in view, %d out of view" % [
		drawn, t.drawn_near, t.drawn_far, in_view, behind])
	_check(drawn >= in_view, "a traffic car in view was not drawn (%d drawn, %d in view)" % [drawn, in_view])
	_check(drawn <= t.cars.size() - behind, "traffic cars out of view are still drawn")
	var moved := 0
	var counted := 0
	for c in t.cars:
		if start.has(c):
			counted += 1
			if (c as Traffic.TrafficCar).pos.distance_to(start[c]) > 15.0:
				moved += 1
	var ms := float(t.busy_usec) / maxf(t.busy_frames, 1) / 1000.0
	print("  traffic: %d of %d cars drove more than 15 m in 15 s, %d overlaps, %d red lights run, %.2f ms a frame" % [
		moved, counted, overlaps, t.red_runs, ms])
	_check(moved >= counted * 0.5, "traffic is not moving (%d of %d)" % [moved, counted])
	_check(overlaps <= 2, "traffic cars drive through each other (%d)" % overlaps)
	_check(t.red_runs == 0, "traffic ran %d red lights" % t.red_runs)
	_check(ms < 2.5, "traffic costs %.2f ms a frame" % ms)

	# Block a car: it stops behind the player and honks.
	var victim: Traffic.TrafficCar = null
	for attempt in 30:
		for c in t.cars:
			var tc := c as Traffic.TrafficCar
			var span := t.net.lane_span(tc.edge, tc.dir)
			if not tc.turning and not tc.knocked and span.y - tc.s > 42.0 and tc.speed > 3.0 \
					and tc.pos.distance_to(car.ball.global_position) < 150.0:
				victim = tc
				break
		if victim:
			break
		await get_tree().create_timer(0.5).timeout
	_check(victim != null, "no traffic car on a long enough street to test with")
	if victim:
		var ahead := t.net.lane_point(victim.edge, victim.dir, victim.lane, victim.s + 32.0)
		car._teleport(ahead, atan2(-victim.fwd.x, -victim.fwd.z))
		t.honks = 0
		await get_tree().create_timer(7.0).timeout
		var gap := victim.pos.distance_to(car.ball.global_position)
		print("  traffic: stopped %.1f m behind the player, honked %d times" % [gap, t.honks])
		_check(not victim.knocked and gap > 5.0 and victim.speed < 0.5, "traffic did not stop for the player (gap %.1f m)" % gap)
		_check(t.honks > 0, "traffic did not honk at the player")
		# Now ram it from behind at 90 km/h.
		var back := maxf(victim.s - 28.0, 0.0)
		car._teleport(t.net.lane_point(victim.edge, victim.dir, victim.lane, back), atan2(-victim.fwd.x, -victim.fwd.z))
		await get_tree().physics_frame
		car.controls_enabled = true
		car.ball.linear_velocity = victim.fwd * 25.0
		Input.action_press("accelerate")
		var flew := 0.0
		for f in 120:
			await get_tree().physics_frame
			for c in t.cars:  # the target, or whoever was queued behind it
				var tc := c as Traffic.TrafficCar
				if tc.knocked:
					flew = maxf(flew, tc.body.linear_velocity.length())
		Input.action_release("accelerate")
		print("  traffic: crash sent a car off at %.1f m/s; player at %.1f mph" % [flew, absf(car.speed) * MPH])
		_check(flew > 6.0, "hitting a car did not knock it")
	car.controls_enabled = false

	# Teleport somewhere else: traffic refills there.
	var sp: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "science_world":
			sp = lm["view"]
	_travel_to(Vector3.ZERO, sp)
	await get_tree().physics_frame
	var far := 0
	for c in t.cars:
		if (c as Traffic.TrafficCar).pos.distance_to(car.ball.global_position) > t.spawn_max + 10.0:
			far += 1
	print("  traffic: %d cars around Science World after travelling" % t.active_count())
	_check(t.active_count() >= 6 and far == 0, "traffic did not move with the player")
	t.density = 0.0
	t.reset_around()
	car.controls_enabled = true
	_log("traffic checked")


## Pedestrians: drive down a sidewalk straight at someone. They must leap clear; the
## car never gets closer than 1.2 m to anyone.
func _pedestrian_test() -> void:
	var spot: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "steam_clock":
			spot = lm["view"]
	_travel_to(Vector3.ZERO, spot)
	people.density = 1.0
	people.reset_around()
	await get_tree().physics_frame
	print("  pedestrians: %d around the Steam Clock" % people.people.size())
	_check(people.people.size() >= 10, "too few pedestrians in Gastown (%d)" % people.people.size())
	people.busy_usec = 0
	people.busy_frames = 0
	await get_tree().create_timer(2.0).timeout
	var ms := people.busy_usec / 1000.0 / maxi(people.busy_frames, 1)
	print("  pedestrians: %.2f ms a frame for %d people" % [ms, people.people.size()])
	_check(ms < 1.0, "pedestrians take %.2f ms a frame" % ms)
	var target: Pedestrians.Person = null
	for pp in people.people:
		var pe := pp as Pedestrians.Person
		# Someone near the car, so moving the car to them doesn't refill the crowd elsewhere.
		if traffic.net.e_len[pe.edge] > 70.0 and pe.s > 40.0 and pe.state == 0 \
				and pe.pos.distance_to(car.ball.global_position) < 80.0:
			target = pe
			break
	_check(target != null, "no pedestrian on a long enough sidewalk")
	if target:
		var net := traffic.net
		var t := net.tangent_at(target.edge, target.s, 1)
		# Steer the car straight down the sidewalk through them at 70 km/h (trees and
		# lamp posts would stop a real car; this checks the leap itself).
		var start: Vector3 = target.pos - t * 32.0 + Vector3.UP * 0.6
		car._teleport(car._surface_below(start + Vector3.UP * 5.0), atan2(-t.x, -t.z))
		await get_tree().physics_frame
		people.dives = 0
		people.closest = INF
		car.controls_enabled = false
		for f in 150:
			car.ball.global_position = start + t * 20.0 * (f / 60.0)
			car.ball.linear_velocity = t * 20.0
			await get_tree().physics_frame
		car.controls_enabled = true
		print("  pedestrians: %d leaps, closest a car got to anyone: %.1f m" % [people.dives, people.closest])
		_check(people.dives > 0, "nobody leapt out of the way")
		_check(people.closest > 1.2, "a car got within %.1f m of a pedestrian" % people.closest)
	people.density = 0.0
	people.reset_around()
	_log("pedestrians checked")


## What's drawn must match what's there, every rendered frame, while driving fast through
## downtown traffic: no ghost cars or trees, no flicker, nothing popping up in front of you.
## (Catches the slot-blending bug: the engine's interpolation blends MultiMesh slots, and
## slots get reused, so it drew cars and trees halfway between unrelated places.)
func _visual_integrity_test() -> void:
	var problems: Array[String] = []
	# What's drawn can only be read back with a real renderer (headless is a dummy):
	# run `godot --path . -- --autotest --only=visual_integrity` with a window for all of it.
	var real := DisplayServer.get_name() != "headless"
	# 1. No MultiMesh is blended between ticks by the engine.
	for n in find_children("*", "MultiMeshInstance3D", true, false):
		if (n as Node).is_physics_interpolated_and_enabled():
			problems.append("MultiMesh %s is blended between ticks" % get_path_to(n))
	# 2. Drive down West Georgia at 30 m/s through full traffic and pedestrians.
	var spot: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "hotel_vancouver":
			spot = lm["view"]
	_travel_to(Vector3.ZERO, spot)
	traffic.density = 1.0
	traffic.reset_around()
	people.density = 1.0
	people.reset_around()
	await get_tree().create_timer(1.0).timeout
	var tree_spots := {}
	for t in city._data["trees"]:
		tree_spots[Vector2i(roundi(t[0] * 10.0), roundi(t[1] * 10.0))] = true
	var dir: Vector3 = -car.model.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var start: Vector3 = car.ball.global_position
	car.controls_enabled = false
	var frames := 0
	var ghosts := 0
	var flickers := 0
	var popped := 0
	var bad_people := 0
	var bad_trees := 0
	var missing_trees := 0
	var body_off := 0
	for f in 240:
		car.ball.global_position = start + dir * 30.0 * (f / 60.0)
		car.ball.linear_velocity = dir * 30.0
		if real:
			await RenderingServer.frame_pre_draw  # after every _process: exactly what gets drawn
		else:
			await get_tree().process_frame  # (the dummy renderer never draws)
		frames += 1
		var eye := cam.global_position
		var planes := cam.get_frustum()
		# Traffic: every drawn instance is a real car; a car in view is drawn every frame.
		var cars: Array = traffic.cars
		if not real:
			for c in cars:
				var tc := c as Traffic.TrafficCar
				if tc.body and not tc.knocked and tc.body.global_position.distance_to(tc.xf.origin) > 1.5:
					body_off += 1
			continue
		var drawn_at: Array[Vector3] = []
		for k in traffic._kinds:
			for key in ["near_rest", "far"]:
				var mm: MultiMesh = (k as Dictionary)[key]
				for i in mm.visible_instance_count:
					drawn_at.append(mm.get_instance_transform(i).origin)
		for at in drawn_at:
			var near_car := false
			for c in cars:
				var tc := c as Traffic.TrafficCar
				if tc.xf.origin.distance_to(at) < 2.5 or tc.prev_xf.origin.distance_to(at) < 2.5:
					near_car = true
					break
			if not near_car:
				ghosts += 1
				if ghosts <= 4:
					print("    ghost at %s, %.0f m away" % [at, eye.distance_to(at)])
		var drawn_now := {}
		for c in cars:
			var tc := c as Traffic.TrafficCar
			var in_view := Traffic._in_view(planes, tc.xf.origin, 0.0)
			var drawn := false
			for at in drawn_at:
				if at.distance_to(tc.xf.origin) < 2.5:
					drawn = true
					break
			if in_view and not drawn:
				flickers += 1  # in plain view but not drawn this frame
				if flickers <= 4:
					print("    not drawn: %.0f m away, age %.2f, knocked %s, kind %d" % [eye.distance_to(tc.xf.origin), tc.age, tc.knocked, tc.kind])
			if in_view and drawn and tc.age < 0.4 and eye.distance_to(tc.xf.origin) < 100.0:
				popped += 1  # spawned right in front of you
			# Its body (what you crash into) is where it's drawn.
			if tc.body and not tc.knocked and tc.body.global_position.distance_to(tc.xf.origin) > 1.5:
				body_off += 1
		# Pedestrians: one instance per person, where the person is.
		var pmm: MultiMesh = people._mm
		if pmm.visible_instance_count != people.people.size():
			bad_people += 1
		for i in pmm.visible_instance_count:
			var pp := people.people[i] as Pedestrians.Person
			if pmm.get_instance_transform(i).origin.distance_to(pp.pos) > 1.0:
				bad_people += 1
		# Trees: nearby trees are real trees, and none within 120 m is missing.
		if f % 30 == 0:
			var near := {}
			for mm in city._near_trees:
				for i in (mm as MultiMesh).instance_count:
					var o := (mm as MultiMesh).get_instance_transform(i).origin
					var key := Vector2i(roundi(o.x * 10.0), roundi(o.z * 10.0))
					near[key] = true
					if not tree_spots.has(key):
						bad_trees += 1
			for key in tree_spots:
				var tp := Vector2((key as Vector2i).x / 10.0, (key as Vector2i).y / 10.0)
				if tp.distance_to(Vector2(eye.x, eye.z)) < 120.0 and not near.has(key):
					missing_trees += 1
	car.controls_enabled = true
	if not real:
		print("  visuals: headless, so only blending and crash bodies checked (run with a window for the rest)")
	print("  visuals: %d frames at 30 m/s: %d ghost instances, %d flickers, %d cars popped up close, %d body mismatches" % [
		frames, ghosts, flickers, popped, body_off])
	print("  visuals: pedestrians %d wrong, trees %d not real / %d missing near the camera" % [bad_people, bad_trees, missing_trees])
	for msg in problems:
		print("  visuals: " + msg)
	_check(problems.is_empty(), "MultiMeshes blended between ticks (ghosts): %d" % problems.size())
	_check(ghosts == 0, "%d traffic instances drawn where no car is" % ghosts)
	_check(flickers == 0, "traffic cars in view flickered %d times" % flickers)
	_check(popped == 0, "%d cars appeared within 100 m in view" % popped)
	_check(body_off == 0, "%d traffic cars' bodies are away from where they're drawn" % body_off)
	_check(bad_people == 0, "pedestrians drawn in the wrong place (%d)" % bad_people)
	_check(bad_trees == 0 and missing_trees == 0, "trees: %d not real, %d missing" % [bad_trees, missing_trees])
	traffic.density = 0.0
	traffic.reset_around()
	people.density = 0.0
	people.reset_around()
	_log("visuals checked")


## Things beside the road stay beside it, everywhere on the map: traffic light poles and
## street lamps clear of every road and with no bridge deck through them; every lane
## inside its road; traffic cars driving in their lanes.
func _road_furniture_test() -> void:
	var net := traffic.net
	var space := car.get_world_3d().direct_space_state
	var placed := 0
	var skipped := 0
	var bad_lights := 0
	for e in net.e_len.size():
		for dir in [1, -1]:
			if net.lanes(e, dir) == 0:
				continue
			var node := net.end_node(e, dir)
			if not (net.node_flags[node] & RoadNet.FLAG_LIGHTS) or not net.is_junction(node):
				continue
			var pole := TrafficLights.pole_for(net, e, dir)
			if pole.is_empty():
				skipped += 1
				continue
			placed += 1
			var base: Vector3 = pole["base"]
			# A real ray up the pole: a bridge deck above would be hit.
			var q := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 0.4, base + Vector3.UP * (TrafficLights.POLE_HEIGHT + 1.0))
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			if not hit.is_empty() or not TrafficLights.clear_of_roads(net, base):
				bad_lights += 1
				if bad_lights <= 3:
					print("    light pole at %s: %s" % [base, "something overhead" if not hit.is_empty() else "on a road"])
	var bad_lamps := 0
	for l in city._data.get("lamps", []):
		var lp := Vector3(l[0], l[3] if (l as Array).size() > 3 else 0.0, l[1])
		for e in net.edges_near(lp, 30.0):
			var cq := TrafficLights._closest(net.e_pts[e], lp)
			if absf(cq.y - lp.y) < 2.0 and Vector2(cq.x - lp.x, cq.z - lp.z).length() < net.e_width[e] * 0.5 - 0.2:
				bad_lamps += 1
				if bad_lamps <= 3:
					print("    lamp in the road at %s" % lp)
				break
	var bad_lanes := 0
	for e in net.e_len.size():
		for dir in [1, -1]:
			var n := net.lanes(e, dir)
			var lw := net.e_width[e] / float(maxi(n + net.lanes(e, -dir), 1))
			for lane in n:
				if absf(net.lane_offset(e, dir, lane)) > net.e_width[e] * 0.5 - lw * 0.5 + 0.01:
					bad_lanes += 1
	print("  furniture: %d light poles placed, %d left out (no clear corner), %d bad; %d lamps in roads; %d lanes outside roads" % [
		placed, skipped, bad_lights, bad_lamps, bad_lanes])
	# Traffic drives in its lanes.
	var spot: Dictionary = {}
	for lm in city._data["landmarks"]:
		if lm["key"] == "hotel_vancouver":
			spot = lm["view"]
	_travel_to(Vector3.ZERO, spot)
	traffic.density = 1.0
	traffic.reset_around()
	await get_tree().create_timer(4.0).timeout
	var checked := 0
	var off_lane := 0
	for c in traffic.cars:
		var tc := c as Traffic.TrafficCar
		if tc.turning or tc.knocked or tc.s < tc.span.x + 4.0 or tc.s > tc.span.y - 4.0:
			continue
		checked += 1
		var want := net.lane_point(tc.edge, tc.dir, tc.lane, tc.s)
		if Vector2(want.x - tc.pos.x, want.z - tc.pos.z).length() > 0.6:
			off_lane += 1
	print("  furniture: %d traffic cars checked, %d out of their lane" % [checked, off_lane])
	traffic.density = 0.0
	traffic.reset_around()
	_check(bad_lights == 0, "%d traffic light poles on roads or under decks" % bad_lights)
	_check(placed > skipped * 3, "too many traffic lights left out (%d of %d)" % [skipped, placed + skipped])
	_check(bad_lamps == 0, "%d street lamps stand in roads" % bad_lamps)
	_check(bad_lanes == 0, "%d lanes lie outside their road" % bad_lanes)
	_check(checked > 10 and off_lane == 0, "%d of %d traffic cars out of their lane" % [off_lane, checked])
	_log("road furniture checked")


## F3 shows the frame rate counter and hides it again.
func _fps_counter_test() -> void:
	var was: bool = hud._fps.visible
	for step in 2:
		var ev := InputEventAction.new()
		ev.action = "show_fps"
		ev.pressed = true
		Input.parse_input_event(ev)
		await get_tree().process_frame
		ev = ev.duplicate()
		ev.pressed = false
		Input.parse_input_event(ev)
		await get_tree().create_timer(0.7).timeout
		if step == 0:
			_check(hud._fps.visible != was, "F3 did not toggle the frame rate counter")
			if hud._fps.visible:
				_check(hud._fps.text.contains("FPS"), "the frame rate counter shows nothing")
				print("  frame rate counter: " + hud._fps.text)
	_check(hud._fps.visible == was, "F3 twice did not put the counter back")
	_log("frame rate counter checked")


## The front end: title, main menu, races, the vehicle showroom, Go Drive!, pause back
## to the menus, and a night cruise from a chosen start.
func _menu_test() -> void:
	SaveData.path = "user://autotest_menus.cfg"
	SaveData.reset()
	open_front_end("title")
	await get_tree().create_timer(0.5).timeout
	_check(get_tree().paused and front_end.is_open(), "menus did not open paused")
	_check(menu_cam.current and menu_cam.is_running(), "menu fly-by camera is not on")
	_check(not hud.visible, "HUD showing behind the menus")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_ENTER
	key.keycode = KEY_ENTER
	key.pressed = true
	Input.parse_input_event(key)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(front_end.screen == "main", "a key on the title did not go to the main menu (at %s)" % front_end.screen)
	front_end.mode = "blitz"
	front_end.race = 0
	front_end.show_screen("races")
	await get_tree().create_timer(0.3).timeout
	var next := front_end._layer.find_child("Next", true, false) as ArrowButton
	_check(next != null and not next.button().disabled, "Select Vehicle is not available for race 1")
	for which in ["controls", "options", "records"]:
		front_end.show_screen(which)
		await get_tree().process_frame
		_check(front_end.screen == which, "could not open the %s screen" % which)
	front_end.show_screen("vehicles")
	await get_tree().create_timer(0.6).timeout
	var room: Showroom = front_end._showroom
	_check(room != null and room.car() != null, "showroom has no car")
	if room and room.car():
		var a0: float = room.angle
		await get_tree().create_timer(2.5).timeout
		_check(room.angle > a0 + 0.2, "showroom car is not turning")
		var sel: Array[Node] = front_end._layer.find_children("*", "MenuSelector", true, false)
		(sel[0] as MenuSelector).step(1)  # vehicle: the second car
		(sel[1] as MenuSelector).step(4)  # colour: English Bay Blue
		await get_tree().process_frame
		_check(room.car().stats == CARS[1], "showroom did not switch cars")
		_check(room.car().paint_override == front_end.PAINTS[4][1], "showroom did not repaint the car")
	front_end.traffic = 0
	front_end.peds = 0
	front_end._go()
	await get_tree().create_timer(0.5).timeout
	_check(not get_tree().paused and not front_end.is_open(), "Go Drive! did not start the game")
	_check(traffic.density == 0.0 and traffic.active_count() == 0 and people.people.is_empty(), "traffic set to None but there are cars or people")
	_check(cam.current and hud.visible and car.model.visible, "game view not back after Go Drive!")
	_check(blitz.in_race() and int(blitz.race["index"]) == 0, "Go Drive! did not start Blitz race 1")
	_check(car.stats == CARS[1] and car.paint_override == front_end.PAINTS[4][1], "the chosen car or colour was not used")
	_log("menus: started Blitz race 1 in a blue %s" % CARS[1].display_name)
	menu.main_menu_pressed.emit()
	await get_tree().create_timer(0.3).timeout
	_check(front_end.is_open() and front_end.screen == "main" and get_tree().paused, "Main menu from pause did not open the menus")
	_check(not blitz.in_race(), "race still running behind the menus")
	var sw := -1
	for i in front_end.places.size():
		if front_end.places[i][0] == "Science World":
			sw = i + 1
	front_end.mode = "cruise"
	front_end.start = sw
	front_end.time = 2
	front_end.car = 0
	front_end.traffic = 1
	front_end.peds = 3
	front_end._go()
	await get_tree().create_timer(0.6).timeout
	_check(is_equal_approx(traffic.density, 0.45) and is_equal_approx(people.density, 1.4), "the Traffic and Pedestrians settings were not used")
	_check(traffic.active_count() > 0 and people.people.size() > 0, "no traffic or pedestrians at Science World")
	_log("menus: light traffic (%d cars), heavy pedestrians (%d)" % [traffic.active_count(), people.people.size()])
	var view: Dictionary = front_end.places[sw - 1][2]
	var p: Vector3 = car.ball.global_position
	_check(Vector2(p.x, p.z).distance_to(Vector2(view["pos"][0], view["pos"][1])) < 4.0, "cruise did not start at Science World")
	_check(time_of_day.index == 2 and car._headlights_on, "cruise did not start at night with headlights on")
	_check(SaveData.setting("time", 0) == 2, "menu choices were not saved")
	_log("menus: night cruise from Science World")
	time_of_day.apply(0)
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## City map travel: every place on the map has a viewpoint, and travelling there puts
## the car on the road in the open, facing the place, with nothing in the way.
func _travel_test() -> void:
	select_car(0)
	for pt in city.map_points():
		var what: String = pt[0]
		var view: Dictionary = pt[2]
		_check(not view.is_empty(), what + ": no viewpoint for map travel")
		if view.is_empty():
			continue
		_travel_to(pt[1], view)
		await get_tree().create_timer(0.4).timeout
		var p: Vector3 = car.ball.global_position - Vector3.UP * car.stats.ball_radius
		var aim := Vector3(view["aim"][0], view["aim"][1], view["aim"][2])
		var to := Vector3(aim.x - p.x, 0, aim.z - p.z)
		_check(car.grounded, what + ": not on the ground after travelling")
		# Travel puts the car in the right-hand lane, a few metres from the viewpoint.
		_check(Vector2(p.x, p.z).distance_to(Vector2(view["pos"][0], view["pos"][1])) < 10.0,
				what + ": car did not stay at the viewpoint")
		var sky: Vector3 = car._surface_below(p + Vector3.UP * 190.0)
		_check(absf(sky.y - p.y) < 1.5, what + ": viewpoint is under something")
		_check(_clear_box(p + Vector3.UP * 2.6, Vector3(5.0, 3.0, 5.0)), what + ": walls right next to the car")
		var facing := rad_to_deg(car.forward().angle_to(to.normalized()))
		_check(facing < 70.0, what + ": car faces %.0f degrees away from it" % facing)
		var eye := p + Vector3.UP * 3.0
		var q := PhysicsRayQueryParameters3D.create(eye, aim)
		q.collision_mask = 1
		q.exclude = [car.ball.get_rid()]
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		var ok := hit.is_empty() or Vector2(hit.position.x, hit.position.z).distance_to(Vector2(aim.x, aim.z)) < float(view["radius"]) + 12.0
		_check(ok, what + ": view is blocked%s" % ("" if hit.is_empty() else " at (%.0f, %.0f, %.0f)" % [hit.position.x, hit.position.y, hit.position.z]))
		print("  travel %-20s %4.0f m away, facing %3.0f deg off%s" % [what, to.length(), facing, "" if ok else "  BLOCKED"])
	_log("map travel checked")


## Drives the False Creek bridges end to end, both ways. The deck should be smooth:
## no sudden upward jolts and no leaving the ground.
func _bridge_test() -> void:
	select_car(1)
	var jolts_total := 0
	for street in ["Burrard Street Bridge", "Granville Bridge", "Cambie Street Bridge"]:
		var pts: Array = []
		for s in city._data["streets"]:
			if s["name"] == street:
				pts = s["pts"]
				break
		if pts.size() < 2:
			_check(false, "no street called " + street)
			continue
		for dir in [1, -1]:
			var ordered := pts.duplicate()
			if dir < 0:
				ordered.reverse()
			var a := Vector2(ordered[0][0], ordered[0][1])
			var b := Vector2(ordered[1][0], ordered[1][1])
			var end := Vector2(ordered[-1][0], ordered[-1][1])
			var d := (b - a).normalized()
			car._teleport(car._surface_below(Vector3(a.x, 60.0, a.y)), atan2(-d.x, -d.y))
			await get_tree().create_timer(0.3).timeout
			var jolts := 0
			var worst := 0.0
			var last_vy: float = car.ball.linear_velocity.y
			Input.action_press("accelerate")
			var frames := 0
			while frames < 60 * 40:
				await get_tree().physics_frame
				frames += 1
				var p := Vector2(car.ball.global_position.x, car.ball.global_position.z)
				if p.distance_to(end) < 20.0:
					break
				# Steer at a point 30 m further along the street (pure pursuit).
				var target := _ahead_on(ordered, p, 30.0)
				var want := atan2(-(target - p).x, -(target - p).y)
				var diff := wrapf(want - car.heading, -PI, PI)
				Input.action_release("steer_left")
				Input.action_release("steer_right")
				if absf(diff) > 0.03:
					Input.action_press("steer_left" if diff > 0.0 else "steer_right", clampf(absf(diff) * 3.0, 0.0, 1.0))
				var vy: float = car.ball.linear_velocity.y
				var kick := vy - last_vy
				last_vy = vy
				# 0.9 m/s in one frame: real deck bumps were 1.5-30; steering on a cambered deck at
				# 120 mph gives up to ~0.8.
				if frames > 20 and car.ball.global_position.y > 2.0 and (kick > 0.9 or not car.grounded):
					jolts += 1
					if jolts <= 3:
						var bp: Vector3 = car.ball.global_position
						print("    jolt at (%.1f, %.2f, %.1f) kick %.2f m/s grounded %s" % [bp.x, bp.y, bp.z, kick, car.grounded])
				worst = maxf(worst, kick)
			Input.action_release("accelerate")
			Input.action_release("steer_left")
			Input.action_release("steer_right")
			var fin: Vector3 = car.ball.global_position
			var reached := Vector2(fin.x, fin.z).distance_to(end) < 25.0
			print("  bridge check %-22s %s  %4.0f mph  jolt frames %d  worst kick %.2f m/s%s" % [
				street, "->" if dir > 0 else "<-", absf(car.speed) * MPH, jolts, worst,
				"" if reached else "  STOPPED at (%.0f, %.1f, %.0f)" % [fin.x, fin.y, fin.z]])
			_check(reached, "%s: did not make it across" % street)
			jolts_total += jolts
	_check(jolts_total == 0, "bridges are bumpy (%d jolt frames)" % jolts_total)


## First point of a named street and the heading along it.
func _street_start(street: String) -> Dictionary:
	for s in city._data["streets"]:
		if s["name"] == street:
			var a := Vector2(s["pts"][0][0], s["pts"][0][1])
			var b := Vector2(s["pts"][1][0], s["pts"][1][1])
			var d := (b - a).normalized()
			return {"pos": Vector3(a.x, 0.0, a.y), "heading": atan2(-d.x, -d.y)}
	return {}


func _screenshot(path: String) -> void:
	hud.toast("")
	hud.hide_help()
	var drive := 2.0
	# Traffic only with --traffic (=DENSITY), so other screenshots stay comparable.
	traffic.density = 0.0
	people.density = 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--traffic"):
			traffic.density = float(a.get_slice("=", 1)) if a.contains("=") else 1.0
			people.density = traffic.density
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			cam.view = int(a.get_slice("=", 1))
		elif a.begins_with("--car="):
			select_car(int(a.get_slice("=", 1)))
		elif a.begins_with("--race="):
			blitz.start(int(a.get_slice("=", 1)))
			await get_tree().create_timer(4.2).timeout
			drive = 2.0
		elif a.begins_with("--time="):
			time_of_day.apply(int(a.get_slice("=", 1)))
			hud.toast("")
		elif a.begins_with("--goto="):
			var xz := a.get_slice("=", 1).split(",")
			var target := Vector3(float(xz[0]), 0, float(xz[1]))
			var road: Dictionary = city.road_point_near(target, float(xz[2]) if xz.size() > 2 else 0.0)
			car._teleport(car._surface_below(road["pos"] + Vector3.UP * 30.0), road["heading"])
			drive = 0.5
		elif a.begins_with("--at="):
			var key := a.get_slice("=", 1)
			for lm in city._data["landmarks"]:
				if lm["key"] == key and lm.has("view"):
					_travel_to(Vector3.ZERO, lm["view"])
					drive = 0.0
					break
				if lm["key"] == key:
					var target := Vector3(lm["pos"][0], 0.0, lm["pos"][1])
					var dist := 40.0
					for q in lm.get("footprint", []):
						dist = maxf(dist, target.distance_to(Vector3(q[0], 0, q[1])) * 2.6)
					var road: Dictionary = city.road_point_near(target + Vector3(dist, 0, dist * 0.5), 0.0)
					var to: Vector3 = target - road["pos"]
					car._teleport(road["pos"], atan2(-to.x, -to.z))
					cam.snap()
					drive = 0.6
					break
	await get_tree().create_timer(0.8).timeout
	await _hold("accelerate", drive)
	await get_tree().create_timer(0.4).timeout
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cam="):
			# --cam=X,Y,Z,LX,LY,LZ: put the camera here, looking at that point.
			var v := a.get_slice("=", 1).split_floats(",")
			cam.set_physics_process(false)
			cam.global_position = Vector3(v[0], v[1], v[2])
			cam.look_at(Vector3(v[3], v[4], v[5]), Vector3.UP)
			cam.fov = 60.0
			await get_tree().create_timer(0.3).timeout
	if "--aerial" in OS.get_cmdline_user_args():
		cam.set_physics_process(false)
		var c: Vector3 = car.model.global_position
		var back: Vector3 = -car.forward()
		cam.global_position = c + back * 260.0 + Vector3.UP * 170.0
		cam.look_at(c + car.forward() * 120.0, Vector3.UP)
		cam.fov = 60.0
		await get_tree().create_timer(0.3).timeout
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--menu="):
			SaveData.path = "user://screenshot_progress.cfg"
			SaveData.unlock(3)
			var which := a.get_slice("=", 1)
			if which == "pause":
				get_tree().paused = true
				menu.open_pause(blitz.in_race())
				await get_tree().create_timer(0.4).timeout
			else:
				open_front_end(which)
				await get_tree().create_timer(2.2).timeout
				for b in OS.get_cmdline_user_args():
					if b.begins_with("--spin=") and front_end._showroom:
						# Showroom from a set angle (degrees; 0 = from the front).
						front_end._showroom.spin = false
						front_end._showroom.angle = deg_to_rad(float(b.get_slice("=", 1))) + atan2(-0.62, -0.78)
						await get_tree().create_timer(0.3).timeout
	if traffic.density > 0.0:
		traffic.reset_around()
		people.reset_around()
		await get_tree().create_timer(3.0).timeout
		if "--perf" in OS.get_cmdline_user_args():
			await get_tree().create_timer(2.0).timeout
			var keys := {"proc": Performance.TIME_PROCESS, "phys": Performance.TIME_PHYSICS_PROCESS,
				"draws": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME, "objs": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME,
				"prims": Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME, "bodies": Performance.PHYSICS_3D_ACTIVE_OBJECTS,
				"nodes": Performance.OBJECT_NODE_COUNT}
			var sums := {}
			for k in keys: sums[k] = 0.0
			for f in 30:
				await get_tree().process_frame
				for k in keys: sums[k] += Performance.get_monitor(keys[k])
			var line := "PERF traffic=%.1f cars=%d people=%d |" % [traffic.density, traffic.active_count(), people.people.size()]
			for k in keys:
				var v: float = sums[k] / 30.0
				line += "  %s %s" % [k, ("%.2f ms" % (v * 1000.0)) if k in ["proc", "phys"] else str(roundi(v))]
			print(line)
		if "--debug-traffic" in OS.get_cmdline_user_args():
			print("people: ", people.people.size(), " edges ", people._edges.size(), " target ", people._target(), " | traffic ", traffic.active_count(), " target ", traffic._target_count(), " near_len ", traffic._near_len)
			for pp in people.people.slice(0, 8):
				print("  person at ", (pp as Pedestrians.Person).pos, " dist ", (pp as Pedestrians.Person).pos.distance_to(car.ball.global_position))
			if "--look-person" in OS.get_cmdline_user_args() and not people.people.is_empty():
				var who: Pedestrians.Person = people.people[0]
				cam.set_physics_process(false)
				cam.global_position = who.pos + Vector3(3.5, 1.8, 3.5)
				cam.look_at(who.pos + Vector3.UP, Vector3.UP)
				await get_tree().create_timer(0.3).timeout
			for c in traffic.cars:
				var tc: Traffic.TrafficCar = c
				print("car kind %d at %s dist %.0f in view %s edge %s" % [tc.kind, tc.pos, tc.pos.distance_to(car.ball.global_position), cam.is_position_in_frustum(tc.pos), traffic.net.e_type[tc.edge]])
	if "--siren" in OS.get_cmdline_user_args():
		car.toggle_siren()
		await get_tree().create_timer(0.25).timeout
	if "--map" in OS.get_cmdline_user_args():
		city_map.toggle()
		await get_tree().create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("saved ", path)
	get_tree().quit()
