extends Node3D
## Wires the game together: builds the city, drops the car in, hooks up the
## camera, HUD and engine sound, and handles car switching and pausing.
##
## Test hooks (pass after `--` on the command line):
##   --autotest           drive a scripted route, print results, quit
##   --screenshot=PATH    drive for a moment, save a PNG, quit

const CARS: Array[CarStats] = [
	preload("res://cars/bubble.tres"),
	preload("res://cars/stallion_gt.tres"),
	preload("res://cars/metro_bus.tres"),
]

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
	sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)

	car.spawn(city.spawn_point, CARS[car_index])
	cam.car = car
	hud.car = car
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

func _hold(action: String, seconds: float, strength := 1.0) -> void:
	Input.action_press(action, strength)
	await get_tree().create_timer(seconds).timeout
	Input.action_release(action)


func _log(label: String) -> void:
	var p: Vector3 = car.ball.global_position
	print("%-22s pos=(%.1f, %.2f, %.1f) speed=%.1f mph heading=%.0f deg grounded=%s" % [
		label, p.x, p.y, p.z, absf(car.speed) * 2.23694, rad_to_deg(car.heading), car.grounded])


func _autotest() -> void:
	var ok := true
	await get_tree().create_timer(0.5).timeout
	_log("start")
	var start: Vector3 = car.ball.global_position
	if not car.grounded:
		push_error("car not on the ground at spawn"); ok = false

	await _hold("accelerate", 4.0)
	_log("after 4s throttle")
	var mph: float = absf(car.speed) * 2.23694
	if mph < 40.0:
		push_error("too slow after 4s: %.1f mph" % mph); ok = false
	if car.ball.global_position.z > start.z - 30.0:
		push_error("car did not drive north"); ok = false

	Input.action_press("accelerate")
	await _hold("steer_left", 1.2)
	Input.action_release("accelerate")
	_log("after left turn")
	if car.heading < deg_to_rad(20.0):
		push_error("steering left did not turn left"); ok = false

	await _hold("brake", 1.0)
	_log("after 1s braking")
	if car.speed > 1.5:
		push_error("brakes too weak: %.1f m/s" % car.speed); ok = false

	await _hold("brake", 3.0)
	_log("reversing")
	if car.speed > -1.0:
		push_error("reverse did not work"); ok = false

	# Flat out into whatever is ahead: must stop at walls, not go through them.
	await _hold("accelerate", 8.0)
	_log("long drive")
	var p: Vector3 = car.ball.global_position
	if p.y < -1.0 or p.y > 30.0:
		push_error("car left the world: %s" % p); ok = false

	car.reset_upright()
	await get_tree().create_timer(1.0).timeout
	_log("after reset")
	if not car.grounded:
		push_error("not grounded after reset"); ok = false

	# Each car from the start line: 5 s of throttle.
	for i in CARS.size():
		select_car(i)
		car.respawn()
		await get_tree().create_timer(0.3).timeout
		await _hold("accelerate", 5.0)
		_log("car %s" % CARS[i].display_name)
		if absf(car.speed) * 2.23694 < CARS[i].top_speed_mph * 0.45:
			push_error("%s accelerates too slowly" % CARS[i].display_name); ok = false

	# Jump: launch the muscle car off a park ramp.
	select_car(1)
	var ramp_test := await _ramp_jump()
	if not ramp_test:
		push_error("ramp jump never left the ground"); ok = false

	print("AUTOTEST ", "PASSED" if ok else "FAILED")
	get_tree().quit(0 if ok else 1)


## Places the car south of a park ramp and floors it. True if it gets airborne.
func _ramp_jump() -> bool:
	var park: Vector2i = city.park_blocks[0]
	var r: Rect2 = city.block_rect(park.x, park.y)
	var c := r.get_center()
	# First ramp rises toward the north; line up 30 m south of it.
	car._teleport(Vector3(c.x - 12.0, city.CURB, c.y + 6.0 + 7.0 + 30.0), 0.0)
	await get_tree().create_timer(0.3).timeout
	Input.action_press("accelerate")
	var max_y := 0.0
	var air_time := 0.0
	for i in 240:
		await get_tree().physics_frame
		max_y = maxf(max_y, car.ball.global_position.y)
		if not car.grounded:
			air_time += 1.0 / 60.0
	Input.action_release("accelerate")
	_log("after ramp (peak y %.1f, air %.1fs)" % [max_y, air_time])
	return air_time > 0.3


func _screenshot(path: String) -> void:
	hud.toast("")
	await get_tree().create_timer(0.5).timeout
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			cam.view = int(a.get_slice("=", 1))
		elif a.begins_with("--car="):
			select_car(int(a.get_slice("=", 1)))
	await _hold("accelerate", 2.2)
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("saved ", path)
	get_tree().quit()
