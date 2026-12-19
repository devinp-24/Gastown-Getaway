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

const CARS: Array[CarStats] = [
	preload("res://cars/bubble.tres"),
	preload("res://cars/stallion_gt.tres"),
	preload("res://cars/metro_bus.tres"),
]
const MPH := 2.23694

var car_index := 0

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
	hud.set_mode_text("CRUISE")

	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--autotest":
			_autotest()
		elif a.begins_with("--screenshot="):
			_screenshot(a.get_slice("=", 1))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		get_tree().paused = not get_tree().paused
		hud.show_pause(get_tree().paused)
	elif get_tree().paused:
		if event is InputEventKey and event.pressed and event.physical_keycode == KEY_Q:
			get_tree().quit()
	elif event.is_action_pressed("next_car"):
		select_car((car_index + 1) % CARS.size())
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode
		if k >= KEY_1 and k < KEY_1 + CARS.size():
			select_car(k - KEY_1)


func select_car(i: int) -> void:
	if i == car_index:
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

	print("AUTOTEST ", "PASSED" if _ok else "FAILED")
	get_tree().quit(0 if _ok else 1)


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
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("saved ", path)
	get_tree().quit()
