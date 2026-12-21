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
##     --map              ...with the city map open
##     --race=N           ...a few seconds into Blitz race N
##     --menu=NAME        ...with a menu open (pause, races)

const CARS: Array[CarStats] = [
	preload("res://cars/cascade.tres"),
	preload("res://cars/stallion_gt.tres"),
	preload("res://cars/metro_bus.tres"),
	preload("res://cars/bubble.tres"),
]
const MPH := 2.23694

var car_index := 0
var time_of_day: Node
var city_map: CanvasLayer
var blitz: Node3D
var menu: CanvasLayer
var sfx: Node

@onready var city: Node3D = $City
@onready var car: Node3D = $Car
@onready var cam: Camera3D = $ChaseCamera
@onready var hud: CanvasLayer = $HUD
@onready var engine: AudioStreamPlayer = $EngineAudio
@onready var sun: DirectionalLight3D = $Sun


func _ready() -> void:
	# Main keeps running while paused so it can unpause; the world does not.
	process_mode = Node.PROCESS_MODE_ALWAYS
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
	menu.quit_pressed.connect(func(): get_tree().quit())

	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--autotest":
			_autotest()
		elif a.begins_with("--screenshot="):
			_screenshot(a.get_slice("=", 1))


func _unhandled_input(event: InputEvent) -> void:
	if city_map and city_map.is_open():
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
	car.set_headlights(night > 0.3)


## Jump to the nearest road near a place picked on the city map.
func _travel_to(pos: Vector3) -> void:
	var road: Dictionary = city.road_point_near(pos + Vector3(25, 0, 25), car.heading)
	var to: Vector3 = pos - road["pos"]
	car._teleport(car._surface_below(road["pos"] + Vector3.UP * 30.0), atan2(-to.x, -to.z))


func select_car(i: int) -> void:
	if i == car_index or (blitz and blitz.running):
		return
	car_index = i
	car.swap_stats(CARS[i])
	hud.toast(CARS[i].display_name)


# --- Automated checks ---------------------------------------------------------

var _ok := true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		push_error(msg)
		_ok = false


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
	await get_tree().create_timer(0.6).timeout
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
		await _hold("accelerate", 2.5)
		_log("car %s" % CARS[i].display_name)
		_check(absf(car.speed) * MPH > CARS[i].top_speed_mph * 0.25, "%s too slow" % CARS[i].display_name)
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
	var sw: Vector3 = city.map_points().filter(func(q): return q[0] == "Science World")[0][1]
	_travel_to(sw)
	await get_tree().create_timer(0.5).timeout
	_log("travelled to Science World")
	_check(car.ball.global_position.distance_to(sw) < 260.0, "map travel did not reach Science World")
	_check(car.grounded, "not on the ground after map travel")

	await _race_test()

	await _bounce_test()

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

	# Every race's gates sit on something solid (road or bridge deck).
	for r in blitz.races.size():
		blitz.start(r)
		for g in blitz._gates:
			var below: Vector3 = car._surface_below(g.position + Vector3.UP * 2.0)
			_check(absf(below.y - g.position.y) < 1.5, "%s: gate %s floats or is buried" % [blitz.races[r]["name"], g.name])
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
	if "--aerial" in OS.get_cmdline_user_args():
		cam.set_physics_process(false)
		var c: Vector3 = car.model.global_position
		var back: Vector3 = -car.forward()
		cam.global_position = c + back * 260.0 + Vector3.UP * 170.0
		cam.look_at(c + car.forward() * 120.0, Vector3.UP)
		cam.fov = 60.0
		await get_tree().create_timer(0.3).timeout
	for a in OS.get_cmdline_user_args():
		if a == "--menu=races":
			SaveData.path = "user://screenshot_progress.cfg"
			SaveData.unlock(3)
			get_tree().paused = true
			menu.open_race_select()
			await get_tree().create_timer(0.3).timeout
	if "--map" in OS.get_cmdline_user_args():
		city_map.toggle()
		await get_tree().create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("saved ", path)
	get_tree().quit()
