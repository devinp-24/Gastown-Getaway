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
##     --weather=N        ...in weather (0 sunny, 1 cloudy, 2 rain, 3 snow)
##     --time=N           ...at a time of day (0 afternoon, 1 sunset, 2 night, 3 sunrise)
##     --goto=X,Z[,YAW]   ...on the road nearest this spot
##     --cam=X,Y,Z,LX,LY,LZ  free camera at X,Y,Z looking at LX,LY,LZ
##     --map              ...with the city map open
##     --race=N           ...a few seconds into Blitz race N
##     --versus=N[,SECS]  ...SECS seconds (4) into Checkpoint race N, an AI driving for you
##     --circuit=N[,SECS] ...the same for Circuit race N
##     --play=JOB,N,WHEN  ...in Taxi or Bus (job N, a robot driving), a picture at each moment: hail, ride, drop;
##                        near, stop, road; end. E.g. --play=taxi,0,hail+ride+drop
##     --results          ...with the results screen of that race
##     --siren            ...with the police car's lights on
##     --traffic[=N]      ...with traffic and pedestrians (density N, default 1)
##     --look-at=K[,back] ...looking at the nearest traffic car of kind K (traffic.gd KINDS)
##     --perf             ...and print average render stats (draw calls, triangles) over 30 frames
##     --damage=X         ...with the car knocked about (1 = wrecked)
##     --chase=N          ...with N police cars after you
##     --menu=NAME        ...with a menu open: main, races, cruise, garage, controls,
##                        options, records (the front end), or pause

## The roster: five to start with, then five to unlock (see garage.gd). Keys 1-9 and 0 in Cruise.
const LINE_UP: Array[CarStats] = [
	preload("res://cars/cascade.tres"),
	preload("res://cars/kits.tres"),
	preload("res://cars/cruiser.tres"),
	preload("res://cars/cypress.tres"),
	preload("res://cars/metro_bus.tres"),
	preload("res://cars/tantalus.tres"),
	preload("res://cars/blackcomb.tres"),
	preload("res://cars/galvani.tres"),
	preload("res://cars/fiamma.tres"),
	preload("res://cars/velox.tres"),
]
## The line-up, then the secret cars (always last, so nothing else changes place).
var CARS: Array[CarStats] = LINE_UP + Secrets.cars()
const MPH := 2.23694
## Seconds to hold the button that restarts a race.
const RESTART_HOLD := 0.45

var _warm := false
var car_index := 0
var time_of_day: Node
var city_map: CanvasLayer
var blitz: Blitz
var versus: Versus  # Checkpoint races
var circuit: Circuit
var taxi: Taxi
var bus_run: BusRun
var menu: CanvasLayer
var sfx: Node
var front_end: CanvasLayer
var roof: Rooftop
var menu_cam: Camera3D  # the fly-by behind the title
var _indoors: Array[Node] = []  # what stops while the menus are open
var traffic: Traffic
var people: Pedestrians
var police: Police
var music: Music
var weather: Weather
var props: StreetProps
var ghosts: GhostRace
var treasure: Treasure
var _restart_held := 0.0

@onready var city: Node3D = $City
@onready var car: Node3D = $Car
@onready var cam: Camera3D = $ChaseCamera
@onready var hud: CanvasLayer = $HUD
@onready var engine: Node = $EngineAudio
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
	weather = Weather.new()
	weather.name = "Weather"
	weather.camera = cam
	weather.car = car
	weather.time_of_day = time_of_day
	weather.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(weather)
	weather.changed.connect(func(i: int): hud.toast(String(Weather.STATES[i]["name"]).to_upper()))

	city_map = preload("res://scripts/city_map.gd").new()
	city_map.city = city
	city_map.car = car
	add_child(city_map)
	city_map.travel.connect(func(pos: Vector3, view: Dictionary):
		if race_mode().in_race():
			hud.toast("NO SHORTCUTS IN A RACE", 1.6)
		else:
			_travel_to(pos, view))

	traffic = Traffic.new()
	traffic.name = "Traffic"
	traffic.player = car
	traffic.camera = cam
	traffic.density = FrontEnd.DENSITIES[clampi(int(SaveData.setting("traffic_level", 2)), 0, 3)][1]
	traffic.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(traffic)
	car.on_traffic_hit = traffic.on_car_hit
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
	police = Police.new()
	police.name = "Police"
	police.player = car
	police.traffic = traffic
	police.hud = hud
	police.camera = cam
	police.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(police)
	traffic.on_patrol_hit = police.on_patrol_hit
	traffic.on_crash = police.on_crash
	police.chase_started.connect(_on_chase_started)
	police.chase_ended.connect(_on_chase_ended)
	hud.police = police

	sfx = preload("res://scripts/sfx.gd").new()
	add_child(sfx)
	sfx.car = car
	props = StreetProps.new()
	props.name = "StreetProps"
	props.city = city
	props.player = car
	props.traffic = traffic
	props.sfx = sfx
	props.camera = cam
	props.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(props)
	music = Music.new()
	music.name = "Music"
	add_child(music)
	music.now_playing.connect(hud.show_track)
	car.crashed.connect(sfx.crash)
	car.crashed.connect(cam.shake)
	car.broke_down.connect(_on_wrecked)
	blitz = preload("res://scripts/blitz.gd").new()
	blitz.name = "Blitz"
	blitz.car = car
	blitz.hud = hud
	blitz.sfx = sfx
	blitz.time_of_day = time_of_day
	blitz.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(blitz)
	versus = Versus.new()
	versus.name = "Versus"
	circuit = Circuit.new()
	circuit.name = "Circuit"
	circuit.people = people
	for v: Versus in [versus, circuit]:
		v.car = car
		v.hud = hud
		v.sfx = sfx
		v.time_of_day = time_of_day
		v.traffic = traffic
		v.roster = LINE_UP
		v.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(v)
	taxi = Taxi.new()
	taxi.name = "Taxi"
	bus_run = BusRun.new()
	bus_run.name = "BusRun"
	for j: Job in [taxi, bus_run]:
		j.car = car
		j.hud = hud
		j.sfx = sfx
		j.time_of_day = time_of_day
		j.traffic = traffic
		j.people = people
		j.police = police
		j.props = props
		j.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(j)
		j.finished.connect(_on_job_finished.bind(j))
		j.finished.connect(func(_r, _ok, _t): police.stand_down())
	city_map.marks = func() -> Array: return race_mode().map_marks() if race_mode() is Job else []
	# In races the traffic's buses keep moving, as when the races were tuned.
	traffic.stops_wanted = func() -> bool: return not race_mode().in_race() or race_mode() is Job
	ghosts = GhostRace.new()
	ghosts.name = "Ghosts"
	ghosts.car = car
	ghosts.hud = hud
	ghosts.roster = Array(CARS)
	ghosts.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(ghosts)
	for m: Blitz in [blitz, versus, circuit]:
		m.police = police
		m.props = props
		ghosts.watch(m)  # before the results are worked out
		m.finished.connect(_on_race_finished)
		m.finished.connect(func(_r, _ok, _t): police.stand_down())
	police.rivals = func() -> Array: return versus.racers
	treasure = Treasure.new()
	treasure.name = "Treasure"
	treasure.car = car
	treasure.hud = hud
	treasure.sfx = sfx
	treasure.camera = cam
	treasure.process_mode = Node.PROCESS_MODE_PAUSABLE
	treasure.active = func() -> bool: return not race_mode().in_race() and not front_end.is_open()
	treasure.take = _drive_secret
	add_child(treasure)
	cam.cull_mask &= ~Barriers.MAP_LAYER
	menu = preload("res://scripts/menu.gd").new()
	menu.races = blitz.races
	add_child(menu)
	menu.resume_pressed.connect(_resume)
	menu.race_chosen.connect(_start_race)
	menu.restart_pressed.connect(_restart_race)
	menu.leave_race_pressed.connect(func(): _resume(); race_mode().stop())
	menu.main_menu_pressed.connect(open_front_end.bind("main"))
	menu.quit_pressed.connect(func(): get_tree().quit())

	front_end = preload("res://scripts/front_end.gd").new()
	front_end.cars = Array(CARS)
	front_end.races = blitz.races
	front_end.versus_races = versus.races
	front_end.circuit_races = circuit.races
	front_end.taxi_shifts = taxi.races
	front_end.bus_routes = bus_run.races
	front_end.places = city.map_points()
	front_end.sfx = sfx
	add_child(front_end)
	front_end.go.connect(_on_go)
	front_end.time_preview.connect(func(i: int): time_of_day.apply(i))
	front_end.weather_preview.connect(func(i: int): weather.apply(i))
	front_end.quit_game.connect(func(): get_tree().quit())
	menu_cam = preload("res://scripts/menu_camera.gd").new()
	menu_cam.city = city
	menu_cam.fade = front_end.fade_rect()
	add_child(menu_cam)
	front_end.title_done.connect(_on_title_done)
	roof = Rooftop.new()
	roof.name = "Rooftop"
	roof.car = car
	roof.cars = Array(LINE_UP)  # its bays are for the line-up: secret cars live in the Garage
	roof.paint_for = front_end.paint_for
	roof.fade = front_end.fade_rect()
	roof.sfx = sfx
	roof.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(roof)
	_indoors = [traffic, people, lights, police, props, blitz, versus, circuit, taxi, bus_run, ghosts]
	roof.bay_entered.connect(front_end.show_screen)
	roof.beside.connect(front_end.show_beside)
	roof.ramp_taken.connect(front_end.show_screen.bind("leaving"))
	roof.swap_wanted.connect(_on_roof_swap)
	front_end.bay_wanted.connect(roof.jump)
	front_end.panel_closed.connect(_on_panel_closed)
	front_end.stay.connect(func():
		await roof.restart()
		front_end.show_screen("main"))
	front_end.bar_used.connect(roof.hold)
	front_end.take_car.connect(roof.take)
	front_end.try_car.connect(_on_try_car)
	front_end.try_paint.connect(func(c: Color): car.set_paint(c))
	front_end.try_rims.connect(func(style: String): car.set_rims(style))

	var args := OS.get_cmdline_user_args()
	var testing := false
	for a in args:
		if a.begins_with("--weather="):  # 0 sunny, 1 cloudy, 2 rain, 3 snow
			weather.apply(int(a.get_slice("=", 1)))
		if a == "--autotest":
			testing = true
			_autotest()
		elif a.begins_with("--screenshot="):
			testing = true
			_screenshot(a.get_slice("=", 1))
	if not testing:
		# Your last car and colour, then the title screen.
		var last := FrontEnd.saved_car(CARS)
		car.paint_override = front_end.paint_for(CARS[last])
		car.rim_style = front_end.rims_for(CARS[last])
		car_index = last
		car.set_stats(CARS[last])
		open_title.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	if (city_map and city_map.is_open()) or (front_end and front_end.is_open()):
		return
	if event.is_action_pressed("pause"):
		if menu.is_open():
			_resume()
		else:
			get_tree().paused = true
			menu.open_pause(race_mode().in_race())
	elif get_tree().paused:
		return
	elif event.is_action_pressed("next_car"):
		for step in range(1, CARS.size() + 1):
			if Garage.is_open(CARS[(car_index + step) % CARS.size()]):
				select_car((car_index + step) % CARS.size())
				break
	elif event.is_action_pressed("next_track"):
		music.skip()
	elif event.is_action_pressed("weather") and not race_mode().in_race():
		weather.apply(Weather.index + 1)  # not in a race: everyone's grip is settled at the start
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode
		var pick := 9 if k == KEY_0 else k - KEY_1
		if pick >= 0 and pick < CARS.size():
			if Garage.is_open(CARS[pick]):
				select_car(pick)
			else:
				hud.toast("%s IS LOCKED" % CARS[pick].display_name.to_upper(), 1.6)


## Restart, from anywhere in a race: hold it for a moment (so you can't lose a good run to
## a slip of the finger). Once the race is over, a tap will do.
func _process(delta: float) -> void:
	if not Input.is_action_pressed("restart_race") or not race_mode().in_race() or front_end.is_open() or city_map.is_open():
		_restart_held = 0.0
		return
	if _restart_held < 0.0:
		return  # done: let go first
	if _restart_held == 0.0 and not race_mode().at_finish():
		hud.toast("HOLD TO RESTART", RESTART_HOLD + 0.2)
	_restart_held += delta
	if _restart_held >= RESTART_HOLD or race_mode().at_finish():
		_restart_held = -1.0
		_restart_race()


func _restart_race() -> void:
	_resume()
	race_mode().restart()


func _car_named(who: String) -> int:
	for i in CARS.size():
		if CARS[i].display_name == who:
			return i
	return 0


func _resume() -> void:
	menu.close()
	get_tree().paused = false


## The race mode in use: Checkpoint while in one of its races, otherwise Blitz.
func race_mode() -> Blitz:
	for m: Blitz in [versus, circuit, taxi, bus_run]:
		if m and m.in_race():
			return m
	return blitz


func _start_race(i: int) -> void:
	_resume()
	race_mode().time_choice = -1  # the next race's own time of day
	race_mode().start(i)


func _on_race_finished(race: Dictionary, success: bool, seconds: float) -> void:
	var mode := race_mode()
	var info := {"race": race, "success": success, "seconds": seconds, "record": false,
			"best": SaveData.best_time(race["id"]), "unlocked_next": false, "races": mode.races,
			"wrecked": mode.wrecked_out, "ghost": ghosts.result.duplicate(), "medal_was": Medals.won(race["id"])}
	if mode is Versus and mode.wrecked_out:
		info["place"] = 0
	elif mode is Versus:
		info["place"] = (mode as Versus).player_place
		SaveData.record_place(race["id"], info["place"])
	if mode == circuit:
		# Circuits keep your best lap, however many laps you race and wherever you finish.
		info["lap"] = circuit.best_lap
		info["record"] = SaveData.record_time(race["id"], circuit.best_lap)
	elif success or (mode is Versus and not mode.wrecked_out):
		# Your time counts wherever you finish; only the top three opens the next race.
		info["record"] = SaveData.record_time(race["id"], seconds)
	info["best"] = SaveData.best_time(race["id"])
	info["medal_time"] = info["lap"] if mode == circuit else (seconds if success or mode is Versus and not mode.wrecked_out else 0.0)
	if success:
		info["new_cars"] = Garage.record(race["id"], info.get("place", 0), Array(CARS))
		var before := SaveData.unlocked(mode.mode_id())
		SaveData.unlock(int(race["index"]) + 2, mode.mode_id())
		info["unlocked_next"] = SaveData.unlocked(mode.mode_id()) > before and int(race["index"]) + 1 < mode.races.size()
	# Let the finish sink in, then show the results.
	await get_tree().create_timer(2.2, false).timeout
	if mode.race.get("id", "") != race["id"] or mode.running or not mode.at_finish():
		return  # the player already restarted
	if mode is Versus:
		info["standings"] = (mode as Versus).standings()
	get_tree().paused = true
	menu.open_results(info)


## The end of a shift or a bus route: a medal opens the next one.
func _on_job_finished(race: Dictionary, success: bool, _seconds: float, job: Job) -> void:
	var id: String = race["id"]
	var info := {"race": race, "success": success, "job": job.result.duplicate(), "score": job.score(), "races": job.races,
			"medal_was": Medals.won(id), "unlocked_next": false}
	info["record"] = SaveData.record_score(id, job.score())
	info["best"] = SaveData.best_score(id)
	if success:
		var before := SaveData.unlocked(job.mode_id())
		SaveData.unlock(int(race["index"]) + 2, job.mode_id())
		info["unlocked_next"] = SaveData.unlocked(job.mode_id()) > before and int(race["index"]) + 1 < job.races.size()
	await get_tree().create_timer(2.4, false).timeout
	if job.race.get("id", "") != id or job.running or not job.at_finish():
		return
	get_tree().paused = true
	menu.open_results(info)


## Your car has had enough: that's the race, or a few seconds' wait for it to be fixed.
func _on_wrecked() -> void:
	sfx.crash(25.0)
	var mode := race_mode()
	if mode.running and mode.restore_time() <= 0.0:
		mode.wreck()
	else:
		hud.toast("WRECKED!", car.restore_after)


func _on_chase_started(why: String) -> void:
	hud.toast(why, 1.8)


func _on_chase_ended(how: String) -> void:
	match how:
		"lost": hud.toast("YOU LOST THEM!", 2.0)
		"stopped": hud.toast("LET OFF WITH A WARNING", 2.2)


func _on_time_changed(preset: String, night: float) -> void:
	hud.toast(preset)
	if roof:
		roof.set_night(night)
		if roof.visible:
			sun.directional_shadow_max_distance = 50.0  # only your car needs one up there
	if traffic:
		traffic.night = night > 0.6
	car.set_headlights(night > 0.3)


## Jump to a place picked on the city map: its viewpoint (a spot on a proper street, in
## the open, facing it with a clear view; see compute_views in tools/build_city.py), or
## failing that the nearest road.
func _travel_to(pos: Vector3, view := {}) -> void:
	police.clear()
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
	if i == car_index or (blitz and (blitz.running or race_mode() is Versus or race_mode() is Job)):
		return
	car_index = i
	car.paint_override = front_end.paint_for(CARS[i]) if front_end else Color(0, 0, 0, 0)
	car.rim_style = front_end.rims_for(CARS[i]) if front_end else ""
	car.swap_stats(CARS[i])
	police.on_car_changed()
	car.set_headlights(maxf(time_of_day.PRESETS[time_of_day.index]["night"], Weather.now()["lit"]) > 0.3)
	hud.toast(CARS[i].display_name)


## Straight into the secret car you've just found, where it stands.
func _drive_secret(id: String) -> void:
	for i in CARS.size():
		if CARS[i].secret == id:
			var it := Secrets.item(id)
			select_car(i)
			car._teleport(car._surface_below((it[3] as Vector3) + Vector3.UP * 1.5), it[4])
			cam.snap()
			SaveData.set_setting("car_name", CARS[i].display_name)


## Roughly where the pedestrians are (for refilling them after a teleport).
func _people_centre() -> Vector3:
	if people.people.is_empty():
		return Vector3(1e9, 0, 1e9)
	var c := Vector3.ZERO
	for p in people.people:
		c += (p as Pedestrians.Person).pos
	return c / people.people.size()


## What the game starts with: the title over a fly-by of the city, everything else waiting.
func open_title() -> void:
	get_tree().paused = true
	hud.visible = false
	car.model.visible = false
	music.menus()
	front_end.open("title")
	menu_cam.start()


## A key was pressed: through black, up to the roof.
func _on_title_done() -> void:
	menu_cam.stop()
	var black: ColorRect = front_end.fade_rect()
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(black, "modulate:a", 1.0, 0.35)
	await tw.finished
	car.model.visible = true
	open_front_end("main", true)
	black.modulate.a = 1.0
	tw = create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.1)
	tw.tween_property(black, "modulate:a", 0.0, 0.6)


## The menus: up on the parkade roof, in the car you were driving. `opening`: with the
## shot the game starts on.
func open_front_end(at := "main", opening := false) -> void:
	if race_mode().in_race():
		race_mode().stop()
	menu.close()
	if city_map.is_open():
		city_map.toggle()
	police.clear()
	get_tree().paused = false
	for n in _indoors:
		n.process_mode = Node.PROCESS_MODE_DISABLED
	city_map.set_process_input(false)
	time_of_day.set_process_unhandled_input(false)
	hud.visible = false
	music.menus()
	front_end.open("main")
	front_end.car = car_index
	roof.current = car_index
	roof.open(opening)
	_roof_light()
	if at in ["races", "cruise", "garage", "records", "options"]:
		roof.jump(at)
	elif at != "main":
		front_end.show_screen(at)


## It's always a clear night up there, except while you're picking a race's weather.
func _roof_light() -> void:
	weather.apply(0)
	time_of_day.apply(2)


func _on_panel_closed() -> void:
	_roof_light()
	if roof.current != front_end.car:
		roof.current = front_end.car
		car_index = front_end.car
	roof.refresh_parked()
	roof.leave()


## Taking the car you pulled up to.
func _on_roof_swap(i: int) -> void:
	car_index = i
	front_end.car = i
	roof.current = i
	car.paint_override = front_end.paint_for(CARS[i])
	car.rim_style = front_end.rims_for(CARS[i])
	car.set_stats(CARS[i])
	car.set_headlights(true)
	SaveData.set_setting("car_name", CARS[i].display_name)
	roof.refresh_parked()


## In the garage: this car, here in the bay (only its shape, if you haven't earned it).
func _on_try_car(i: int) -> void:
	car.paint_override = front_end.paint_for(CARS[i])
	car.rim_style = front_end.rims_for(CARS[i])
	car.swap_stats(CARS[i])
	car.set_headlights(true)
	if not Garage.is_open(CARS[i]):
		Showroom.darken(car)


## "Go Drive!": set up the car, paint, time of day and mode from the menus, and go.
func _on_go(setup: Dictionary) -> void:
	front_end.close()
	roof.close()
	for n in _indoors:
		n.process_mode = Node.PROCESS_MODE_PAUSABLE
	city_map.set_process_input(true)
	time_of_day.set_process_unhandled_input(true)
	music.drive()
	cam.make_current()
	hud.visible = true
	race_mode().stop()
	car_index = int(setup["car"])
	car.paint_override = setup["paint"]
	car.rim_style = setup.get("rims", "")
	car.swap_stats(CARS[car_index])
	time_of_day.index = int(setup["time"])
	weather.apply(int(setup.get("weather", 0)))
	traffic.density = float(setup.get("traffic", 1.0))
	people.density = float(setup.get("pedestrians", 1.0))
	police.set_density(float(setup.get("police", 0.0)))
	props.reset()
	get_tree().paused = false
	ghosts.choice = String(setup.get("ghost", "mine"))
	if setup["mode"] == "blitz":
		var r: Dictionary = blitz.races[int(setup["race"])]
		SaveData.set_setting("last_race_name", r["name"])
		blitz.time_choice = int(setup["time"])
		blitz.start(int(setup["race"]))
	elif setup["mode"] in ["checkpoint", "circuit"]:
		var v: Versus = circuit if setup["mode"] == "circuit" else versus
		SaveData.set_setting("last_race_name", v.races[int(setup["race"])]["name"])
		v.time_choice = int(setup["time"])
		v.opponents = int(setup.get("opponents", 5))
		v.level = int(setup.get("level", 0))
		circuit.lap_choice = int(setup.get("laps", 0))
		v.start(int(setup["race"]))
	elif setup["mode"] in ["taxi", "bus"]:
		var j: Job = bus_run if setup["mode"] == "bus" else taxi
		SaveData.set_setting("last_race_name", j.races[int(setup["race"])]["name"])
		j.time_choice = int(setup["time"])
		j.start(int(setup["race"]))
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
	if not _warm:
		_warm = true
		CarDamage.warm_up(car.model)
		props.warm_up(car.model)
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
	police.set_density(0.0)
	traffic.density = 0.0  # tests that need traffic turn it on themselves
	traffic.reset_around()
	people.density = 0.0
	people.reset_around()
	await get_tree().create_timer(0.6).timeout
	# --only=bridges (etc.) runs one check, for quick iteration.
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			for which in a.get_slice("=", 1).split(","):  # one, or several in a row
				var fn := "_%s_test" % which.trim_suffix("s")
				if not has_method(fn):
					push_error("no check called " + fn)
					get_tree().quit(1)
					return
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
	select_car(_car_named("Cruiser"))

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
	for i in 3:  # every page, and quickly: one set of names each
		city_map.turn_to(i)
	city_map.turn_to(1)
	await get_tree().process_frame
	await get_tree().process_frame
	var on_map: int = city_map._labels.get_children().filter(func(q: Node) -> bool: return q is Button and not q.is_queued_for_deletion()).size()
	_check(on_map >= 12 and on_map <= 20, "%d places on the UBC map page" % on_map)
	city_map.toggle()
	_check(not get_tree().paused, "closing the map did not unpause")
	await _travel_test()
	await _ubc_building_test()
	await _ubc_test()

	await _race_test()
	await _checkpoint_test()
	await _collision_test()
	await _damage_test()
	await _police_test()
	await _prop_test()
	await _weather_test()
	await _garage_test()
	await _sound_test()

	await _bounce_test()
	await _bridge_test()
	await _performance_test()
	await _traffic_test()
	await _pedestrian_test()
	await _fps_counter_test()
	await _visual_integrity_test()
	await _road_furniture_test()
	await _lanes_clear_test()
	await _slope_test()
	await _bridge_edge_test()
	await _circuit_test()
	await _ghost_test()
	await _medal_test()
	await _treasure_test()
	await _taxi_test()
	await _bus_route_test()
	await _bus_stop_test()
	await _selector_test()
	await _menu_test()
	await _rooftop_test()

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
	select_car(_car_named("Cruiser"))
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
	var order: Array = ["Metro Bus", "Cascade", "Kits", "Cruiser", "Cypress", "Tantalus", "Fiamma", "Velox"].map(_car_named)
	var results := {}
	# An empty road, whatever ran before.
	var density := [traffic.density, traffic.patrols, people.density]
	traffic.density = 0.0
	traffic.patrols = 0
	people.density = 0.0
	traffic.reset_around()
	people.reset_around()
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
	traffic.density = density[0]
	traffic.patrols = density[1]
	people.density = density[2]
	for k in order.size() - 1:
		var slow: int = order[k]
		var fast: int = order[k + 1]
		_check(results[fast][1] > results[slow][1], "%s should out-drag %s" % [CARS[fast].display_name, CARS[slow].display_name])
		_check(CARS[fast].top_speed_mph > CARS[slow].top_speed_mph, "%s should have a higher top speed than %s" % [
			CARS[fast].display_name, CARS[slow].display_name])
	# Electric cars launch hardest, but run out of speed sooner.
	var quick := _car_named("Galvani")
	_check(CARS.all(func(c: CarStats) -> bool: return c.acceleration <= CARS[quick].acceleration), "something launches harder than the Galvani")
	_check(results[quick][1] > results[_car_named("Fiamma")][1] and CARS[quick].top_speed_mph < CARS[_car_named("Fiamma")].top_speed_mph,
			"the Galvani should beat the Fiamma off the line and lose to it flat out")
	_check(results[_car_named("Blackcomb")][1] > results[_car_named("Cypress")][1], "the Blackcomb should launch harder than the Cypress")
	select_car(0)
	# The police car's siren and flashers.
	select_car(_car_named("Cruiser"))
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
	# Racers stand out: nothing in traffic is a car you'd race (buses and patrols aside).
	for i in Traffic.KINDS.size():
		var stats := load(Traffic.KINDS[i][0]) as CarStats
		_check(not CARS.any(func(c: CarStats) -> bool: return c.model == stats.model and not c.emergency_lights and not Traffic.KINDS[i][3]),
				"%s is in traffic and in the line-up" % stats.display_name)
	# Who you race against decides how hard the races are: adding cars mustn't change it.
	for want: Array in [["Cascade", ["Cascade", "Cypress"]], ["Cypress", ["Cascade", "Cypress", "Fiamma"]],
			["Fiamma", ["Cypress", "Fiamma", "Velox"]], ["Velox", ["Fiamma", "Velox"]],
			["Tantalus", ["Cascade", "Cypress", "Fiamma"]], ["Kits", ["Cascade", "Cypress"]],
			["Blackcomb", ["Cascade", "Cypress"]], ["Galvani", ["Cypress", "Fiamma", "Velox"]]]:
		for c in CARS:
			if c.display_name == want[0]:
				var got := versus._pool(c).map(func(o: CarStats) -> String: return o.display_name)
				got.sort()
				_check(got == want[1], "driving a %s you race %s, not %s" % [want[0], got, want[1]])
	t._rng.seed = 2026  # the same traffic whatever ran before
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):  # other traffic
			t._rng.seed = int(a.get_slice("=", 1))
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
						if overlaps < 4:
							print("    overlap at %s: %s and %s" % [a.pos, [a.kind, a.speed, a.turning, a.wait, a.claim, a.edge, a.lane, a.s, a.pos], [b.kind, b.speed, b.turning, b.wait, b.claim, b.edge, b.lane, b.s, b.pos]])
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
	_check(overlaps <= 1, "traffic cars drive through each other (%d)" % overlaps)
	_check(t.red_runs == 0, "traffic ran %d red lights" % t.red_runs)
	_check(ms < 2.5, "traffic costs %.2f ms a frame" % ms)

	# Block a car: it stops behind the player and honks.
	var victim: Traffic.TrafficCar = null
	for attempt in 30:
		for c in t.cars:
			var tc := c as Traffic.TrafficCar
			var span := t.net.lane_span(tc.edge, tc.dir)
			if not tc.turning and not tc.knocked and span.y - tc.s > 42.0 and tc.speed > 3.0 \
					and tc.pos.distance_to(car.ball.global_position) < 150.0 and t._gap_ahead(tc, tc.pos) > 45.0:  # not in a queue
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
	people._rng.seed = 2026  # the same crowd whatever ran before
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
		_check(people.closest > 0.2, "a car got within %.1f m of a pedestrian" % people.closest)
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


## Every lane of every street, all over the map, can be driven: nothing solid in the way
## (buildings, piers, kerbs, trees) and road underneath.
func _lanes_clear_test() -> void:
	var net := traffic.net
	var space := car.get_world_3d().direct_space_state
	var bad := {}  # edge -> [where, what]
	for e in net.e_len.size():
		for dir in [1, -1]:
			for lane in net.lanes(e, dir):
				var span := net.lane_span(e, dir)
				var prev := net.lane_pose(e, dir, lane, span.x) + Vector3.UP * 0.9
				var s := span.x
				while s < span.y and not bad.has(e):
					s = minf(s + 4.0, span.y)
					var p := net.lane_pose(e, dir, lane, s) + Vector3.UP * 0.9
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(prev, p, 1 | 4))
					if not hit.is_empty():
						bad[e] = [hit.position, (hit.collider as Node).get_parent().name + "/" + (hit.collider as Node).name]
					elif space.intersect_ray(PhysicsRayQueryParameters3D.create(p, p - Vector3.UP * 2.4, 1)).is_empty():
						bad[e] = [p, "no road underneath"]
					prev = p
	for e in bad:
		print("    lane blocked: %s (%s, street %d, %s)" % [bad[e][0], bad[e][1], e, net.e_type[e]])
	print("  lanes: %d of %d streets blocked somewhere" % [bad.size(), net.e_len.size()])
	_check(bad.is_empty(), "%d streets have something solid in a lane" % bad.size())
	_log("lanes checked")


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


## The front end: the rooftop, its bays, the garage, Go Drive!, pause back to the menus,
## and a night cruise from a chosen start.
func _click(at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		get_viewport().push_input(e, true)
		await get_tree().process_frame


## Sends an action as if a key was pressed, through the menus first.
func _press_action(action: String) -> void:
	for down in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = down
		get_viewport().push_input(e, true)
		await get_tree().process_frame


## Clicks every selector in the menus with real mouse events: both arrows step (nothing
## may cover them), and the value opens a list to pick from.
func _selector_test() -> void:
	SaveData.path = "user://autotest_selectors.cfg"
	SaveData.reset()
	open_front_end("main")
	var tried := 0
	var window := get_window().size
	# Wide, tall and very wide windows: the arrow buttons sit in different places.
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1440, 900), Vector2i(1600, 700)]:
		get_window().size = size
		for screen in ["cruise", "blitz", "checkpoint", "circuit", "garage"]:
			if screen not in ["garage", "cruise"]:
				front_end.mode = screen
			front_end.show_screen(screen if screen in ["garage", "cruise"] else "races")
			await get_tree().create_timer(0.7).timeout
			for n in front_end._layer.find_children("*", "MenuSelector", true, false):
				var sel := n as MenuSelector
				var what := "%s at %s: selector \"%s\"" % [screen, size, sel.current().get("text", "")]
				var box := sel.get_global_rect()
				var count := sel.items.size()
				_check(get_viewport().get_visible_rect().encloses(box), what + " is off the screen")
				for key in ["Back", "Next"]:
					var arrow := front_end._layer.find_child(key, true, false) as ArrowButton
					_check(arrow == null or not arrow.button().get_global_rect().grow(-2.0).intersects(box), "%s is under the %s button" % [what, key])
				var was := sel.index
				await _click(Vector2(box.end.x - 17.0, box.get_center().y))
				_check(sel.index == (was + 1) % count, what + ": the forward arrow does nothing")
				await _click(Vector2(box.position.x + 17.0, box.get_center().y))
				_check(sel.index == was, what + ": the back arrow does nothing")
				await _click(box.get_center())
				_check(sel.index == was, what + ": clicking the value changed it")
				var list := sel._list
				_check(is_instance_valid(list) and list.rows().size() == count, what + ": clicking the value did not open its list")
				if not is_instance_valid(list):
					continue
				_check(get_viewport().get_visible_rect().encloses(list._panel.get_global_rect()), what + ": its list runs off the screen")
				var pick := (was + 1) % count
				await get_tree().process_frame
				await _click(list.rows()[pick].get_global_rect().get_center())
				await get_tree().process_frame
				_check(sel.index == pick and not is_instance_valid(sel._list), what + ": picking from the list did not work")
				# Keyboard or gamepad: accept opens it, down moves, accept picks; cancel keeps.
				sel.grab_focus()
				await _press_action("ui_accept")
				_check(is_instance_valid(sel._list), what + ": Enter did not open the list")
				await _press_action("ui_down")
				await _press_action("ui_accept")
				await get_tree().process_frame
				_check(sel.index == (pick + 1) % count and not is_instance_valid(sel._list), what + ": picking with the keyboard did not work")
				await _press_action("ui_accept")
				await _press_action("ui_cancel")
				await get_tree().process_frame
				_check(not is_instance_valid(sel._list) and front_end.screen != "main" and sel.index == (pick + 1) % count,
						what + ": Esc should only close the list")
				tried += 1
	get_window().size = window
	_log("menus: %d selectors clicked, listed and picked from" % tried)
	_check(tried >= 48, "expected at least 48 selectors to try, found %d" % tried)
	front_end.close()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


func _menu_test() -> void:
	SaveData.path = "user://autotest_menus.cfg"
	SaveData.reset()
	open_front_end("main", true)
	_on_roof_swap(0)
	await get_tree().create_timer(0.5).timeout
	_check(front_end.is_open() and front_end.screen == "main" and roof.state == Rooftop.ROAM, "the menus did not open on the roof")
	# As the game starts: the title over the city, and any key goes up to the roof.
	roof.close()
	open_title()
	await get_tree().create_timer(1.0).timeout
	_check(front_end.screen == "title" and menu_cam.current and menu_cam.is_running() and get_tree().paused, "the title did not open over the city")
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.physical_keycode = KEY_SPACE
	key.pressed = true
	get_viewport().push_input(key, true)
	await get_tree().create_timer(1.4).timeout
	_check(front_end.screen == "main" and roof.view.current and not menu_cam.is_running() and not get_tree().paused, "a key on the title did not go up to the roof")
	_check(car.model.visible and front_end.fade_rect().modulate.a < 0.05, "the roof is still dark after the title")
	_check(roof.view.current and roof.visible, "the rooftop camera is not on")
	_check(not hud.visible, "HUD showing on the roof")
	_check(car.grounded and roof.here().distance_to(Rooftop.START) < 1.0, "the car is not standing on the roof (at %s)" % roof.here())
	# Every shortcut opens its bay's panel, with the car in the bay, and closing it lets go.
	for b in Rooftop.BAYS:
		front_end._pick(b[0])
		await get_tree().create_timer(0.8).timeout
		_check(front_end.screen == b[0] and roof.state == Rooftop.PARKED, "the shortcut to %s opened %s" % [b[0], front_end.screen])
		_check(absf(roof.here().x - float(b[2])) < 1.0 and absf(roof.here().z - Rooftop.BAY_Z) < 1.0, "the car is not in the %s bay" % b[0])
		if b[0] == "options":
			front_end.show_screen("controls")
			_check(front_end.screen == "controls", "could not open the controls")
			front_end._back.call()
			_check(front_end.screen == "options", "Back from the controls did not go to the options")
		front_end._back.call()
		await get_tree().create_timer(1.0).timeout
		_check(front_end.screen == "main" and roof.state == Rooftop.ROAM and car.controls_enabled, "%s did not close" % b[0])
	# The garage: another car, another colour, on the car itself.
	front_end._pick("garage")
	await get_tree().create_timer(0.8).timeout
	var sel: Array[Node] = front_end._layer.find_children("*", "MenuSelector", true, false)
	(sel[0] as MenuSelector).step(1)  # the second car
	(sel[1] as MenuSelector).step(4)  # English Bay Blue
	await get_tree().process_frame
	_check(car.stats == CARS[1], "the garage did not switch cars")
	_check(car.paint_override == front_end.PAINTS[4][1], "the garage did not repaint the car")
	# A locked one is only looked at.
	(sel[0] as MenuSelector).choose(_car_named("Velox"))
	await get_tree().process_frame
	_check(car.stats == CARS[_car_named("Velox")], "the garage did not show the locked car")
	front_end._back.call()
	await get_tree().create_timer(1.0).timeout
	_check(car.stats == CARS[1] and car_index == 1, "left the garage in a locked car")
	front_end.mode = "blitz"
	front_end.race = 0
	front_end._pick("races")
	await get_tree().create_timer(0.8).timeout
	var next := front_end._layer.find_child("Next", true, false) as ArrowButton
	_check(next != null and not next.button().disabled, "Go Drive! is not available for race 1")
	front_end.traffic = 0
	front_end.peds = 0
	front_end._go()
	await get_tree().create_timer(0.5).timeout
	_check(not get_tree().paused and not front_end.is_open(), "Go Drive! did not start the game")
	_check(traffic.density == 0.0 and traffic.active_count() == 0 and people.people.is_empty(), "traffic set to None but there are cars or people")
	_check(cam.current and hud.visible and car.model.visible, "game view not back after Go Drive!")
	_check(blitz.in_race() and int(blitz.race["index"]) == 0, "Go Drive! did not start Blitz race 1")
	_check(car.stats == CARS[1] and car.paint_override == front_end.PAINTS[4][1], "the chosen car or colour was not used (%s, %s)" % [car.stats.display_name, car.paint_override])
	_log("menus: started Blitz race 1 in a blue %s" % CARS[1].display_name)
	menu.main_menu_pressed.emit()
	await get_tree().create_timer(0.3).timeout
	_check(front_end.is_open() and front_end.screen == "main" and roof.state == Rooftop.ROAM, "Main menu from pause did not open the menus")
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
	# A Checkpoint race from the menus, in the bus, against seven professionals.
	open_front_end("main")
	front_end.show_screen("races")
	front_end.mode = "checkpoint"
	front_end.show_screen("races")
	await get_tree().create_timer(0.3).timeout
	next = front_end._layer.find_child("Next", true, false) as ArrowButton
	_check(next != null and not next.button().disabled, "Go Drive! is not available for Checkpoint race 1")
	front_end.versus_race = 0
	front_end.opponents = 2
	front_end.level = 1
	front_end.car = _car_named("Metro Bus")
	front_end.time = 1
	front_end.traffic = 2
	front_end._go()
	await get_tree().create_timer(0.6).timeout
	_check(versus.in_race() and versus.racers.size() == 7 and versus.level == 1, "Checkpoint race did not start with 7 professionals")
	_check(time_of_day.index == 1, "the time of day picked for the race was not used")
	_check(versus.racers.all(func(r): return r.car.stats.display_name == "Metro Bus"), "a bus driver should be racing buses")
	var near_grid := 0
	for c in traffic.cars:
		for r in versus.racers:
			if (c as Traffic.TrafficCar).pos.distance_to(r.position_now()) < 20.0:
				near_grid += 1
	_check(near_grid == 0, "traffic on the starting grid")
	race_mode().restart()
	await get_tree().create_timer(4.2).timeout
	_check(versus.running and versus.racers.size() == 7, "restarting the race did not work")
	_log("menus: Checkpoint race with %d buses" % versus.racers.size())
	menu.leave_race_pressed.emit()
	await get_tree().create_timer(0.3).timeout
	_check(not versus.in_race() and versus.racers.is_empty() and car.controls_enabled and hud._place_box.visible == false,
			"leaving a Checkpoint race did not go back to free roam")
	time_of_day.apply(0)
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## In the garage the camera goes all the way round, and nothing may come between it and the
## car, whichever car it is.
func _garage_view_test() -> void:
	roof.jump("garage")
	await get_tree().create_timer(0.8).timeout
	var walls: RID = (roof.get_node("Solid") as StaticBody3D).get_rid()  # taller than they look
	for i in CARS.size():
		_on_try_car(i)
		await get_tree().create_timer(0.5).timeout
		var half: Vector3 = CARS[i].body_size * 0.5
		var turned := 0.0
		for step in 72:
			roof._orbit = step * TAU / 72.0
			roof._aim_camera(1.0, true)
			roof._fold_signs()
			var eye := roof.to_local(roof.view.global_position)
			_check(roof._row_up < 0.02 or eye.z > Rooftop.SIGNS_Z, "%s: a sign stands between you and the car (view %d)" % [CARS[i].display_name, step])
			_check(roof._row_up < 0.98 or eye.z > Rooftop.SIGNS_Z + 0.5, "the signs fold too late")
			turned += 1.0
			for corner in [Vector3.ZERO, Vector3(0, 0, half.z * 0.9), Vector3(0, 0, -half.z * 0.9)]:
				var at: Vector3 = car.model.global_transform * (corner + Vector3.UP * 0.8)
				var q := PhysicsRayQueryParameters3D.create(roof.view.global_position, at, 1, [walls])
				var hit := get_world_3d().direct_space_state.intersect_ray(q)
				_check(hit.is_empty(), "%s: something at %s hides the car (view %d)" % [CARS[i].display_name,
						roof.to_local(hit.get("position", Vector3.ZERO)), step])
				var seen := roof.view.unproject_position(at) / get_viewport().get_visible_rect().size
				_check(not roof.view.is_position_behind(at) and seen.x > 0.0 and seen.x < 0.56 and seen.y > 0.0 and seen.y < 1.0,
						"%s: part of the car is out of view or behind the panel at %s (view %d)" % [CARS[i].display_name, seen, step])
	front_end._back.call()
	await get_tree().create_timer(1.0).timeout
	_check(roof._row_up > 0.98, "the signs did not come back up")
	_log("garage: every car in sight from all round")


## The roof itself: every bay by driving in, taking a parked car, a locked one, the ramp
## (and changing your mind), and nothing gets over the walls.
func _rooftop_test() -> void:
	SaveData.path = "user://autotest_roof.cfg"
	SaveData.reset()
	open_front_end("main", true)
	var tallest := 0.0
	await get_tree().create_timer(0.3).timeout
	await _garage_view_test()
	for x in range(-42, 80, 3):  # no building sticks up through it, or into the camera's way
		for z in range(-30, 60, 3):
			var at := roof.to_global(Vector3(x, 160.0, z))
			var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at, at - Vector3.UP * 159.0, 1))
			if not hit.is_empty():
				var body: Node = hit.collider
				if not roof.is_ancestor_of(body):
					tallest = maxf(tallest, 160.0 - (at.y - hit.position.y))
	_check(tallest < 0.5, "a building sticks up %.1f m through the roof" % tallest)
	for who in ["Cascade", "Metro Bus", "Velox"]:
		car_index = _car_named(who)
		_on_roof_swap(car_index)
		for b in Rooftop.BAYS:
			# Straight at it from the middle, at whatever speed that gives.
			var from := Vector3(float(b[2]) * 0.35, 0, 14.0)
			roof._put(from, atan2(from.x - float(b[2]), from.z - Rooftop.BAY_Z))
			await get_tree().create_timer(0.2).timeout
			Input.action_press("accelerate")
			for f in 400:
				await get_tree().physics_frame
				if roof.state == Rooftop.PARKED:
					break
			Input.action_release("accelerate")
			_check(roof.state == Rooftop.PARKED and front_end.screen == b[0], "%s: driving into %s did not open it (at %s)" % [who, b[0], roof.here()])
			if roof.state != Rooftop.PARKED:
				continue
			var worst := 0.0
			for f in 90:
				await get_tree().physics_frame
				worst = maxf(worst, Rooftop.BAY_Z - roof.here().z)
			_check(worst < 6.0 and absf(roof.here().z - Rooftop.BAY_Z) < 0.6, "%s slid %.1f m past the %s bay" % [who, worst, b[0]])
			front_end._back.call()
			await get_tree().create_timer(1.0).timeout
			_check(roof.state == Rooftop.ROAM and front_end.screen == "main", "%s: %s did not let go" % [who, b[0]])
			_check(roof.global_basis.z.dot(car.forward()) > 0.95, "%s was not turned round to leave %s" % [who, b[0]])
			await _hold("accelerate", 1.0)
			_check(roof.state == Rooftop.ROAM, "%s: %s opened again on the way out" % [who, b[0]])
	_log("roof: 3 cars into 5 bays")
	# Flat out in every direction: the walls hold.
	for i in 16:
		roof._put(Rooftop.START, i * TAU / 16.0)
		roof._armed = false
		Input.action_press("accelerate")
		for f in 200:
			roof._armed = false
			await get_tree().physics_frame
			var p := roof.here()
			if roof.state != Rooftop.ROAM:
				break
			_check(p.y > -Rooftop.RAMP_DROP - 1.0 and p.y < 2.5 and p.x > -42.5 and absf(p.z) < 30.5, "left the roof at %s" % p)
			if not _ok:
				break
		Input.action_release("accelerate")
		if roof.state == Rooftop.GONE:
			front_end.stay.emit()
			await get_tree().create_timer(0.6).timeout
	_log("roof: walls hold")
	# Pull up to a car and take it; a locked one stays where it is.
	for pick in [["Kits", true], ["Metro Bus", true], ["Fiamma", false]]:
		var i := _car_named(pick[0])
		var slot: Transform3D = roof._slots[i]
		var was := car_index
		roof._put(slot.origin - slot.basis.z * (roof.cars[i].body_size.z * 0.5 + 4.0), slot.basis.get_euler().y + PI * 0.5)
		await get_tree().create_timer(0.4).timeout
		_check(roof._near == i, "pulled up to the %s but nothing says so (near %d)" % [pick[0], roof._near])
		_check((front_end._prompt_text as Label).text.contains(pick[0]), "no word about the %s" % pick[0])
		await _press_action("take_car")
		await get_tree().create_timer(0.7).timeout
		_check(car_index == (i if pick[1] else was), "%s: %s" % [pick[0], "could not take it" if pick[1] else "drove off in a locked car"])
		_check(car.stats == CARS[car_index] and car.grounded, "%s: not sitting in it properly" % pick[0])
		if pick[1]:
			await _hold("accelerate", 0.8)
			_check(car.speed > 2.0 and roof.here().distance_to(slot.origin) > 1.0, "%s: could not drive out of its place" % pick[0])
	_log("roof: took parked cars")
	# Out by the ramp, and back.
	roof._put(Vector3(28.0, 0, (Rooftop.GAP.x + Rooftop.GAP.y) * 0.5), -PI * 0.5)
	await get_tree().create_timer(0.2).timeout
	Input.action_press("accelerate")
	for f in 500:
		await get_tree().physics_frame
		if roof.state == Rooftop.GONE:
			break
	Input.action_release("accelerate")
	_check(front_end.screen == "leaving", "the ramp did not ask about leaving (at %s)" % roof.here())
	front_end.stay.emit()
	await get_tree().create_timer(0.8).timeout
	_check(front_end.screen == "main" and roof.here().distance_to(Rooftop.START) < 1.5 and car.controls_enabled, "could not change your mind on the ramp")
	# Esc hands the keys to the shortcuts, and back.
	await _press_action("pause")
	_check(front_end._bar_held and not car.controls_enabled, "Esc did not go to the shortcuts")
	await _press_action("pause")
	_check(not front_end._bar_held and car.controls_enabled, "Esc did not go back to driving")
	# In the game proper there's no roof hanging over Gastown.
	front_end.mode = "cruise"
	front_end.start = 0
	front_end._go()
	await get_tree().create_timer(0.5).timeout
	_check(not roof.visible and city.street_at(car.ball.global_position) == "Water Street", "free roam did not start on Water Street")
	var over: Vector3 = car._surface_below(roof.site + Vector3.UP * 100.0)
	_check(over.y < roof.site.y - 1.0, "the roof is still solid during the game")
	_check(car.can_reset and is_equal_approx(car.armour, 1.0), "the car still has its rooftop settings")
	_log("roof checked")
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## Tool, not a check: photographs the menus, in a window (with a real renderer):
## `--autotest --only=tour [--shots=open,main,races...] [--out=folder]`. `X;Z;DEGREES` is the car there.
func _tour_test() -> void:
	SaveData.path = "user://tour.cfg"
	SaveData.reset()
	SaveData.unlock(3)
	SaveData.unlock(3, "checkpoint")
	SaveData.unlock(3, "circuit")
	if "--records" in OS.get_cmdline_user_args():
		# Some results to look at, and a friend.
		for mode: Blitz in [blitz, versus, circuit]:
			for i in 3:
				var r: Dictionary = mode.races[i]
				var t: float = float(Medals.times(r["id"])[[2, 1, 0][i]]) - 0.7
				SaveData.record_time(r["id"], t)
				if mode is Versus:
					SaveData.record_place(r["id"], i + 1)
				var splits := PackedFloat32Array()
				for k in r["checkpoints"].size():
					splits.append(t * (k + 1.0) / r["checkpoints"].size())
				var path := PackedFloat32Array()
				path.resize(Ghosts.FIELDS * 40)
				Ghosts.keep(r, {"lap" if mode == circuit else "run": {"race": r["id"], "course": Ghosts.course(r), "slot": "run", "time": t,
						"splits": splits, "car": "Cascade", "paint": Color(0, 0, 0, 0), "path": path}})
		SaveData.set_setting("player_name", "Priya")
		Ghosts.share("user://tour_friend.ghosts", blitz.races + versus.races + circuit.races)
		Ghosts.add_friend("user://tour_friend.ghosts")
		SaveData.set_setting("player_name", "Dev")
	var out := "/tmp/shots"
	var shots := "title,open,main,beside,locked,races,checkpoint,circuit,cruise,garage,records,options,controls,leaving,bar"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
		elif a.begins_with("--shots="):
			shots = a.get_slice("=", 1)
		elif a == "--unlocked":
			SaveData.set_setting("unlock_all_cars", true)
	open_front_end("main", true)
	get_viewport().disable_3d = true
	for which in shots.split(","):
		if which == "title":
			open_title()
			await get_tree().create_timer(2.6).timeout
			get_viewport().disable_3d = false
			for i in 6:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/tour_title.png" % out)
			_on_title_done()
			await get_tree().create_timer(1.5).timeout
			get_viewport().disable_3d = true
			continue
		if which.begins_with("results"):  # results: a full Circuit grid. results2: Blitz
			var circ := which == "results"
			var r: Dictionary = (circuit.races[2] if circ else blitz.races[1]).duplicate()
			r["index"] = 2 if circ else 1
			var t: float = Medals.times(r["id"])[1] - 2.3
			var info := {"race": r, "success": true, "seconds": t * (3.0 if circ else 1.0), "record": true, "best": t, "unlocked_next": true, "races": circuit.races if circ else blitz.races,
					"wrecked": false, "medal_time": t, "medal_was": 1, "ghost": {"who": "Priya", "gap": -0.8}, "place": 2, "lap": t}
			if circ:
				info["standings"] = range(8).map(func(i: int) -> Dictionary: return {"name": "You" if i == 1 else Versus.NAMES[i], "car": CARS[i].display_name,
						"you": i == 1, "time": 180.0 + i * 2.3, "place": i + 1 if i < 6 else 0, "out": i == 7})
			menu.open_results(info)
			for i in 6:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/tour_%s.png" % [out, which])
			menu.close()
			continue
		if which.begins_with("orbit"):  # orbit135: the garage, from that many degrees round
			if roof.bay != "garage":
				roof.jump("garage")
				await get_tree().create_timer(1.0).timeout
			roof._dragging = true
			roof._orbit = deg_to_rad(float(which.trim_prefix("orbit")))
			roof._aim_camera(1.0, true)
			get_viewport().disable_3d = false
			for i in 6:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/tour_%s.png" % [out, which])
			get_viewport().disable_3d = true
			continue
		while roof.state != Rooftop.ROAM:
			front_end._back.call()
			await get_tree().create_timer(1.2).timeout
		roof._driven = which != "open"
		if ";" in which or which in ["main", "beside", "locked", "bar"]:
			var v: PackedFloat64Array = {"main": "0;7;0", "beside": "-27;1.5;60", "locked": "27;11;-60", "bar": "0;7;0"}.get(which, which).split_floats(";")
			roof._put(Vector3(v[0], 0, v[1]), deg_to_rad(v[2]))
		elif which == "leaving":
			roof._put(Vector3(Rooftop.WIDTH * 0.5 + 14.0, -3.0, (Rooftop.GAP.x + Rooftop.GAP.y) * 0.5), -PI * 0.5)
		elif which in ["checkpoint", "circuit"]:
			roof.jump("races")
			await get_tree().create_timer(0.6).timeout
			front_end.mode = which
			front_end._races()
		elif which == "ghosts":
			if front_end.screen != "records":
				roof.jump("records")
				await get_tree().create_timer(0.6).timeout
			front_end._record_tab = "ghosts"
			front_end._records()
		elif which == "bus":  # the longest car, in the garage
			roof.jump("garage")
			await get_tree().create_timer(0.6).timeout
			(front_end._layer.find_children("*", "MenuSelector", true, false)[0] as MenuSelector).choose(_car_named("Metro Bus"))
		elif which == "rain":
			roof.jump("races")
			await get_tree().create_timer(0.6).timeout
			front_end._time_sel.choose(2)
			front_end._weather_sel.choose(2)
		elif which == "controls":
			roof.jump("options")
			await get_tree().create_timer(0.6).timeout
			front_end._controls()
		elif which != "open":
			roof.jump(which)
		await get_tree().create_timer(2.6).timeout
		if which == "bar":
			front_end._hold_bar(true)
		roof._moved = 0.0 if which == "open" else 1.0
		roof._aim_camera(1.0, true)
		get_viewport().disable_3d = false
		for i in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s/tour_%s.png" % [out, which.replace(";", "_")])
		print("  saved tour_%s: %d draw calls, %d thousand triangles" % [which.replace(";", "_"),
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0])
		get_viewport().disable_3d = true
		if which == "bar":
			front_end._hold_bar(false)
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## The campus buildings in scripts/campus.gd: solid where they should be, and open where you
## can go in (between the two halves of Rec North, and onto the basketball court).
func _ubc_building_test() -> void:
	var tall := {"chaucer_hall": 12.0, "ubc_cs": 15.0, "dempster": 11.0, "rec_north": 16.0, "marine_drive": 50.0, "marine_1": 0.0,
			"marine_5": 0.0, "marine_low": 14.0, "marine_commons": 4.0, "exchange": 8.0}
	# Places by campus coordinates from the middle of the outline: from, to, and is it open.
	var ways := {"rec_north": [[Vector2(-21, -30), Vector2(-21, 27), true], [Vector2(-40, -40), Vector2(-40, 40), false], [Vector2(20, -40), Vector2(20, 40), false]],
			"tbird_court": [[Vector2(6, 30), Vector2(6, -12), true], [Vector2(-3, 30), Vector2(-3, 0), false], [Vector2(20, 0), Vector2(0, 0), false]],
			"chaucer_hall": [[Vector2(-40, -27.5), Vector2(-20, -27.5), false], [Vector2(-40, 10), Vector2(-5, 10), true]],
			"rose_garden": [[Vector2(-30, 0), Vector2(-4, 0), true], [Vector2(-8, -8), Vector2(8, 8), false]],
			"ubc_cs": [[Vector2(-60, -9.4), Vector2(-30, -9.4), false], [Vector2(-60, 10), Vector2(-30, 10), false]],
			# In under the tall wing with the buses, along under the garden and out the far end.
			"exchange": [[Vector2(40, -40.5), Vector2(-28, -40.5), true], [Vector2(-2, -44), Vector2(-2, 90), true], [Vector2(-29, -30), Vector2(-29, 80), true],
				[Vector2(40, 0), Vector2(10, 0), false], [Vector2(40, 50), Vector2(5, 50), false], [Vector2(0, -80), Vector2(0, -52), false]]}
	var found := {}
	var space := get_world_3d().direct_space_state
	for lm in city._data["landmarks"]:
		var key: String = lm["key"]
		if not (tall.has(key) or ways.has(key)):
			continue
		found[key] = true
		var at := Node3D.new()
		Campus.frame(at, lm)
		var there := Transform3D(Basis(Vector3.UP, at.rotation.y), at.position)
		at.free()
		if tall.get(key, 0.0) > 0.0:
			var top := 0.0
			for x in range(-30, 31, 3):
				for z in range(-30, 31, 3):
					var from: Vector3 = there * Vector3(x, 80.0, z)
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 79.0, 1))
					if not hit.is_empty():
						top = maxf(top, hit["position"].y)
			_check(top >= tall[key], "%s: only %.1f m of it is solid" % [key, top])
		for w: Array in ways.get(key, []):
			for y: float in [0.6, 1.1]:
				var a: Vector3 = there * Vector3(w[0].x, y, w[0].y)
				var b: Vector3 = there * Vector3(w[1].x, y, w[1].y)
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))
				var clear := hit.is_empty()
				_check(clear == w[2] or (y > 1.0 and not w[2]), "%s: %s to %s should be %s%s" % [key, w[0], w[1], "open" if w[2] else "solid",
						"" if clear else ", hit something at %s" % (there.affine_inverse() * (hit["position"] as Vector3))])
	_check(found.size() == 12, "%d of the 12 campus places are on the map" % found.size())
	await _exchange_stairs()
	_log("campus buildings checked")


## A row of cars in the hidden paints and wheels, for a picture: --screenshot=X --hidden-row
func _hidden_row() -> void:
	var at := Vector3(-6752, 0, 1290)
	var paints := Secrets.paints()
	for i in 6:
		var w := MeshInstance3D.new()
		w.mesh = Rims.wheel(Rims.STYLES[i], 0.5, 0.36)
		add_child(w)
		w.global_position = at + Vector3(i * 1.15, 0.9, 11.0)
		w.rotation.y = -PI * 0.5 + 0.35
	for i in 8:
		var c: Node3D = Treasure.CAR_SCENE.instantiate()
		c.display_only = true
		c.paint_override = paints[i][1]
		c.rim_style = Rims.STYLES[i % 6]
		add_child(c)
		c.spawn(Transform3D(Basis(Vector3.UP, 2.2), at + Vector3((i % 4) * 4.6, 0, (i / 4) * 6.5)), CARS[[0, 8, 1, 9, 5, 6, 8, 0][i]])


## The hidden collection: every find can be driven to and picked up, turns up in the garage,
## stays found, and isn't there in a race. Secret cars can be driven off on the spot.
func _treasure_test() -> void:
	var keep := SaveData.path
	SaveData.path = "user://treasure_test.cfg"
	SaveData.reset()
	front_end._paint = {}
	front_end._rims = {}
	_check(Secrets.of(Secrets.PAINT).size() == 8 and Secrets.of(Secrets.RIMS).size() == 6, "paints or wheels are missing")
	for path: String in Secrets.CAR_FILES:  # (their models aren't in the public repository)
		var s := load(path) as CarStats
		_check(not ResourceLoader.exists(s.model_path) or CARS.any(func(c: CarStats) -> bool: return c.secret == s.secret), "%s has no car" % path)
		_check(not s.in_opponent_pool, "opponents could turn up in the %s" % s.display_name)
	_check(LINE_UP.size() == 10 and CARS.slice(0, 10) == LINE_UP, "the secret cars moved the line-up about")
	treasure.refresh()
	var ex: Dictionary = city._data["landmarks"].filter(func(l: Dictionary) -> bool: return l["key"] == "exchange")[0]
	var court: Dictionary = city._data["landmarks"].filter(func(l: Dictionary) -> bool: return l["key"] == "tbird_court")[0]
	# The ones you can't drive straight to from the road: the way in, in the building's own frame.
	var ways := {"halo": [ex, [Vector3(10.4, 0, 112), Vector3(10.4, 0, 95), Vector3(10.4, 5.6, 78.4), Vector3(-6, 5.6, 58)]],
			"showstopper": [ex, [Vector3(38, 0, -40.8), Vector3(18, 0, -41.8), Vector3(1, 0, -36), Vector3(2, 0, -14)]],
			"candy_apple": [court, [Vector3(6, 0, 44), Vector3(6, 0, 30)]]}
	# Down through the Third Beach car park and across the seawall.
	var beach := [Vector3(-2181, 0, -1425), Vector3(-2149, 0, -1458), Vector3(-2134, 0, -1490), Vector3(-2140, 0, -1516), Vector3(-2160, 0, -1532), Vector3(-2182, 0, -1572)]
	var stood: CarStats = car.stats
	for it: Array in Secrets.all():
		var id: String = it[0]
		select_car(_car_named("Cascade"))
		var pts := PackedVector3Array()
		if ways.has(id):
			var at := Node3D.new()
			Campus.frame(at, ways[id][0])
			for q: Vector3 in ways[id][1]:
				pts.append(at.transform * q)
			at.free()
		elif id == "pacific_sunset":
			pts.append_array(PackedVector3Array(beach))
		else:
			pts.append(city.road_point_near(it[3], 0.0)["pos"])
		pts.append(it[3])
		pts.append((it[3] as Vector3) + (pts[-1] - pts[-2]).normalized() * 6.0)
		_check(not Secrets.has(id), "%s was found before anyone went there" % it[2])
		if it[1] == Secrets.CAR:
			_check(not Garage.is_open(Secrets.car_stats(id)), "the %s was open before it was found" % it[2])
		await _follow(pts, 11.0)
		await get_tree().physics_frame
		print("    %-18s %s" % [it[2], "found" if Secrets.has(id) else "MISSED: stopped at %s on the way from %s" % [car.ball.global_position, pts[0]]])
		_check(Secrets.has(id), "couldn't get to the %s" % it[2])
		if it[1] == Secrets.CAR:
			_check(Garage.is_open(Secrets.car_stats(id)) and treasure._offer == id, "finding the %s didn't open it" % it[2])
			await _press_action("take_car")
			await get_tree().physics_frame
			await get_tree().physics_frame
			_check(car.stats.secret == id and car.paint_override.a == 0.0, "couldn't drive off in the %s" % it[2])
			_check(car._wheels.size() == 4, "the %s has %d wheels" % [it[2], car._wheels.size()])
			await _hold("accelerate", 1.5)
			_check(car.speed > 10.0, "the %s won't go (%.1f m/s)" % [it[2], car.speed])
	# In the garage: hidden paints and wheels can be worn, and only once they're found.
	_check(front_end.all_paints().size() == FrontEnd.PAINTS.size() + 8, "the garage is short of paints")
	var cascade: CarStats = CARS[0]
	front_end._paint = {"Cascade": FrontEnd.PAINTS.size() + 2}
	front_end._rims = {"Cascade": "halo"}
	var c: Color = front_end.paint_for(cascade)
	_check(Secrets.finish(c) != null and front_end.rims_for(cascade) == "halo", "the found paint or wheels can't be worn")
	select_car(1)
	select_car(0)
	_check(car.model.find_children("Rim", "MeshInstance3D", true, false).size() == 4, "the new wheels aren't on the car")
	for i in FrontEnd.PAINTS.size():
		_check(Secrets.finish(FrontEnd.PAINTS[i][1]) == null, "%s has a hidden paint's finish" % FrontEnd.PAINTS[i][0])
	SaveData.reset()
	_check(front_end.paint_for(cascade).a == 0.0 and front_end.rims_for(cascade) == "", "unfound paint or wheels can be worn")
	SaveData.set_setting("unlock_all_cars", true)
	_check(Secrets.cars().all(func(s: CarStats) -> bool: return not Garage.is_open(s)), "Unlock all cars gave the secret ones away")
	# Not in a race: nothing standing about, nothing to hit.
	SaveData.reset()
	treasure.refresh()
	blitz.start(0)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not treasure.visible, "the hidden collection is out during a race")
	blitz.stop()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(treasure.visible, "the hidden collection didn't come back after a race")
	SaveData.reset()
	SaveData.path = keep
	front_end._load_choices()
	treasure.refresh()
	select_car(CARS.find(stood))
	car.respawn()
	_log("hidden collection checked")


## Finds a place near each hidden thing that a car can drive straight to from the road
## (for choosing the positions in scripts/secrets.gd): --only=hiding_place
func _hiding_place_test() -> void:
	for it: Array in Secrets.ITEMS:
		var want: Vector3 = it[3]
		var best := []
		for ring in 16:
			for a in maxi(ring * 6, 1):
				var p := want + Vector3(ring * 4.0, 0, 0).rotated(Vector3.UP, TAU * a / maxi(ring * 6, 1))
				var way := _way_in(p)
				if way.is_empty():
					continue
				best = [p.distance_to(want), way]
				break
			if not best.is_empty():
				break
		if best.is_empty():
			print("%-16s nothing near %s" % [it[0], want])
		else:
			print("%-16s %s  %.0f m off, %.0f m from the road, on %s, %s" % [it[0], (best[1][0] as Vector3).snapped(Vector3.ONE * 0.1), best[0], best[1][1], best[1][2], city.place_at(want)])


## [the ground here, metres to the road, what it's made of] if a car could drive straight in, or [].
func _way_in(p: Vector3) -> Array:
	var space := get_world_3d().direct_space_state
	var ground := func(q: Vector3, from: float) -> Dictionary:
		return space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(q.x, from, q.z), Vector3(q.x, from - 60.0, q.z), 1))
	var here: Dictionary = ground.call(p, 40.0)
	if here.is_empty() or here["position"].y < -0.4 or here["position"].y > 1.5:
		return []
	var at: Vector3 = here["position"]
	if not _clear_box(at + Vector3.UP * 1.3, Vector3(4.4, 1.7, 4.4)):
		return []
	var road: Dictionary = city.road_point_near(at, 0.0)
	var from: Vector3 = road["pos"]
	var d := Vector2(at.x - from.x, at.z - from.z)
	if d.length() < 9.0:
		return []  # in the road isn't hidden
	var last := at.y
	for i in int(d.length() / 1.5) + 1:
		var q := at.lerp(from, minf(i * 1.5 / d.length(), 1.0))
		var g: Dictionary = ground.call(q, last + 2.0)
		if g.is_empty() or absf(g["position"].y - last) > 0.45 or not _clear_box(g["position"] + Vector3.UP * 1.25, Vector3(2.6, 1.4, 2.6)):
			return []
		last = g["position"].y
	return [at, d.length(), (here["collider"] as Node).name]


## Up both of the Exchange residence's staircases onto the garden, and through the bus loop.
func _exchange_stairs() -> void:
	var lm: Dictionary = city._data["landmarks"].filter(func(l: Dictionary) -> bool: return l["key"] == "exchange")[0]
	var at := Node3D.new()
	Campus.frame(at, lm)
	var there := Transform3D(Basis(Vector3.UP, at.rotation.y), at.position)
	at.free()
	select_car(_car_named("Cascade"))
	for run: Array in [["the south stairs", [Vector3(10.4, 0, 112), Vector3(10.4, 0, 95), Vector3(10.4, 5.6, 78.4), Vector3(-8, 5.6, 64), Vector3(-10, 5.6, 30)], 5.0],
			["the west stairs", [Vector3(-40.6, 0, -78), Vector3(-40.6, 0, -66.5), Vector3(-40.6, 5.6, -51), Vector3(-33, 5.6, -45), Vector3(-14, 5.6, -34)], 5.0],
			["the bus loop", [Vector3(38, 0, -40.8), Vector3(18, 0, -41.8), Vector3(1, 0, -38), Vector3(1, 0, 40), Vector3(1, 0, 88)], -1.0]]:
		var pts := PackedVector3Array()
		for p: Vector3 in run[1]:
			pts.append(there * p)
		await _follow(pts, 13.0)
		var end: Vector3 = there.affine_inverse() * car.ball.global_position
		var want: Vector3 = run[1][-1]
		print("    %s: ended at %s, wanted %s" % [run[0], end.snapped(Vector3.ONE * 0.1), want])
		_check(Vector2(end.x - want.x, end.z - want.z).length() < 9.0 and end.y > run[2], "couldn't drive %s" % run[0])


## Pictures of a job at the moments asked for (--play).
func _picture_job(what: PackedStringArray, path: String) -> void:
	SaveData.path = "user://pictures.cfg"
	var job: Job = bus_run if what[0] == "bus" else taxi
	get_viewport().disable_3d = true
	traffic.density = 1.0
	people.density = 1.0
	job.start(int(what[1]))
	var bot := JobDriver.new()
	add_child(bot)
	await get_tree().physics_frame
	bot.begin(job, versus, 0.6)
	traffic.reset_around()
	people.reset_around()
	for moment in what[2].split("+"):
		var ready := func() -> bool:
			match moment:
				"hail": return job.running and taxi.phase == Taxi.LOOKING and taxi.waiting.any(func(f): return Taxi._flat(taxi.at(f.from), car.ball.global_position) < 26.0)
				"in": return taxi.phase == Taxi.BOARDING and taxi.aboard.person.pos.distance_to(car.ball.global_position) < 4.5
				"ride": return taxi.phase == Taxi.CARRYING and taxi.patience < taxi._patience_all - 5.0
				"arrive": return taxi.phase == Taxi.CARRYING and Taxi._flat(taxi.at(taxi.aboard.to), car.ball.global_position) < 45.0
				"drop": return taxi.phase == Taxi.PAYING and taxi._pay < 0.2
				"near": return bus_run.running and not bus_run.calling and bus_run.next > 1 and bus_run.metres_to_stop() < 24.0
				"stop": return bus_run.calling and bus_run._open > 1.1 and bus_run.next > 1
				"road": return bus_run.running and not bus_run.calling and bus_run.metres_to_stop() > 120.0 and bus_run.next > 1
				"end": return menu.is_open()
			return true
		if moment == "end":
			await get_tree().create_timer(1.0).timeout
			if job == taxi:
				taxi.time_left = 0.0
				taxi.patience = 0.0
			else:
				bus_run._end_of_the_line()
		while not ready.call():
			await get_tree().physics_frame
		get_viewport().disable_3d = false
		hud.hide_help()
		for n in 4:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(path.replace(".png", "_%s.png" % moment))
		print("saved %s   draws %d  tris %dk" % [moment, Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000])
		get_viewport().disable_3d = true


## Waits up to `most` seconds for something to come true.
func _until(what: Callable, most: float) -> bool:
	for f in ceili(most * 60.0):
		if what.call():
			return true
		await get_tree().physics_frame
	return what.call()


## Puts the car down at a spot on the road, stopped.
func _park(at: Vector3, dir: Vector3) -> void:
	car._teleport(car._surface_below(at + Vector3.UP * 3.0), atan2(-dir.x, -dir.z))


## Taxi: everywhere anyone wants to go can be pulled up to, and a shift works: people get in,
## the clock goes up, tips shrink, they pay, time runs out, and you get your own car back.
func _taxi_test() -> void:
	SaveData.path = "user://autotest_taxi.cfg"
	SaveData.reset()
	select_car(_car_named("Velox"))
	traffic.density = 0.0
	people.density = 0.0
	for i in taxi.spots.size():
		var what: String = taxi.spots[i]["name"]
		var p := taxi.at(i)
		var ground: Vector3 = car._surface_below(p + Vector3.UP * 3.0)
		_check(absf(ground.y) < 0.3, "%s: the stopping place is at %.1f m" % [what, ground.y])
		_check(_clear_box(p + Vector3.UP * 1.3, Vector3(2.6, 1.8, 2.6)), what + ": something solid where the cab stops")
		_check(_clear_box(taxi.kerb(i) + Vector3.UP * 1.2, Vector3(0.4, 1.4, 0.4)), what + ": the passenger is inside something")
		_check(taxi.kerb(i).distance_to(p) < 5.5, "%s: %.1f m from the cab to the kerb" % [what, taxi.kerb(i).distance_to(p)])
	_check(taxi.races.size() == 6, "expected 6 taxi shifts")
	for ri in taxi.races.size():
		taxi.start(ri)
		_check(taxi.waiting.size() >= 4, "%s: only %d people want a cab" % [taxi.race["name"], taxi.waiting.size()])
		for f in taxi.waiting:
			_check(f.metres >= float(taxi.race["least"]) and f.metres <= float(taxi.race["most"]) and f.price > 4.0, "%s: a fare of %.0f m for %.2f" % [taxi.race["name"], f.metres, f.price])
	taxi.start(0)
	_check(car.stats.display_name == "City Taxi", "you're not in the cab")
	_check(await _until(func() -> bool: return taxi.running, 6.0), "the shift didn't start")
	var f: Taxi.Fare = taxi.waiting[0]
	_park(taxi.at(f.from), Vector3(taxi.spots[f.from]["dir"][0], 0, taxi.spots[f.from]["dir"][1]))
	_check(await _until(func() -> bool: return taxi.phase == Taxi.BOARDING, 1.0), "nobody got in")
	var before := taxi.time_left
	_check(await _until(func() -> bool: return taxi.phase == Taxi.CARRYING, 6.0), "they never reached the car")
	_check(taxi.time_left > before + 10.0, "picking someone up added no time")
	await get_tree().create_timer(1.5).timeout
	_check(hud._route.visible and hud._route_points.size() > 5, "no way there on the minimap")
	var tip := taxi.tip_now()
	_check(tip > 0.0, "no tip on offer at the start")
	car.crashed.emit(14.0)
	_check(taxi.tip_now() < tip or taxi.patience < taxi._patience_all - 8.0, "they didn't mind a crash")
	# A wreck costs time but not the job.
	taxi.patience = taxi._patience_all
	_park(taxi.at(f.to), Vector3(taxi.spots[f.to]["dir"][0], 0, taxi.spots[f.to]["dir"][1]))
	_check(await _until(func() -> bool: return taxi.fares == 1, 2.0), "they didn't get out")
	_check(is_equal_approx(taxi.earned, f.price * 2.0), "a perfect ride of %.2f paid %.2f" % [f.price, taxi.earned])
	_check(await _until(func() -> bool: return taxi.phase == Taxi.LOOKING, 3.0) and taxi.waiting.all(func(w: Taxi.Fare) -> bool: return w.mark.visible), "no more fares")
	# Out of time with someone aboard: you can finish the ride.
	f = taxi.waiting[0]
	_park(taxi.at(f.from), Vector3(taxi.spots[f.from]["dir"][0], 0, taxi.spots[f.from]["dir"][1]))
	await _until(func() -> bool: return taxi.phase == Taxi.CARRYING, 8.0)
	taxi.time_left = 0.0
	await get_tree().create_timer(0.3).timeout
	_check(taxi.running, "the shift ended with someone still in the back")
	taxi.earned = 500.0
	taxi.result["score"] = 500.0
	taxi.patience = 0.0
	_check(await _until(func() -> bool: return not taxi.running, 1.0), "the shift never ended")
	_check(await _until(func() -> bool: return menu.is_open(), 4.0), "no results after the shift")
	_check(is_equal_approx(SaveData.best_score("first_fare"), 500.0) and Medals.won("first_fare") == Medals.GOLD, "the money wasn't saved")
	_check(SaveData.unlocked("taxi") == 2, "a medal didn't open the next shift")
	_restart_race()
	_check(await _until(func() -> bool: return taxi.running, 5.0) and taxi.earned == 0.0 and car.stats.display_name == "City Taxi", "the shift didn't start again")
	_check(people.riders.size() <= taxi.hopefuls + 1, "%d people left over from the last shift" % people.riders.size())
	taxi.stop()
	await get_tree().physics_frame
	await get_tree().process_frame
	_check(car.stats.display_name == "Velox" and car.controls_enabled and not race_mode().in_race(), "you didn't get your own car back")
	_check(taxi.get_child_count() == 0 and people.riders.is_empty(), "markers or passengers left in the street")
	_log("taxi: %d places checked" % taxi.spots.size())
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## Bus routes: the whole line is open road with headroom for a bus, every bay is clear, and a run
## works: doors, passengers, marks for lateness, comfort and parking, missed stops, the end.
func _bus_route_test() -> void:
	SaveData.path = "user://autotest_bus.cfg"
	SaveData.reset()
	select_car(_car_named("Velox"))
	traffic.density = 0.0
	people.density = 0.0
	var space := get_world_3d().direct_space_state
	_check(bus_run.races.size() == 8, "expected 8 bus routes")
	for r: Dictionary in bus_run.races:
		var what: String = r["name"]
		var line: Array = r["line"]
		for i in range(1, line.size()):
			for up: float in [1.0, 3.3]:
				var a := Vector3(line[i - 1][0], line[i - 1][1] + up, line[i - 1][2])
				var b := Vector3(line[i][0], line[i][1] + up, line[i][2])
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))
				_check(hit.is_empty(), "%s: something in the way at %s" % [what, b])
		var at := -1
		var due := -1
		for st: Dictionary in r["stops"]:
			_check(int(st["at"]) > at and int(st["due"]) > due, "%s: %s is out of order" % [what, st["label"]])
			at = int(st["at"])
			due = int(st["due"])
			var p := Vector3(st["pos"][0], 0.0, st["pos"][1])
			var d := Vector3(st["dir"][0], 0.0, st["dir"][1])
			_check(p.distance_to(Vector3(line[at][0], 0, line[at][2])) < 6.0, "%s: %s isn't on the line" % [what, st["label"]])
			for back: float in [0.0, 3.0, 6.0, 9.0]:
				_check(_clear_box(p - d * back + Vector3.UP * 1.9, Vector3(2.0, 2.4, 2.0)), "%s: something solid in the bay at %s" % [what, st["label"]])
			_check(_clear_box(Vector3(st["kerb"][0], 1.2, st["kerb"][1]), Vector3(0.4, 1.4, 0.4)), "%s: the queue at %s is inside something" % [what, st["label"]])
	bus_run.start(0)
	_check(car.stats.display_name == "Metro Bus" and car.ease_pedals > 0.0, "you're not in the bus")
	_check(await _until(func() -> bool: return bus_run.running, 6.0), "the route didn't start")
	var pull_in := func(i: int, off: float, out_by: float) -> void:
		var d := bus_run.stop_dir(i)
		_park(bus_run.stop_at(i) - d * (BusRun.FRONT_DOOR + off) + Vector3(d.z, 0, -d.x) * out_by, d)
	await pull_in.call(0, 0.0, 4.5)
	await get_tree().create_timer(0.5).timeout
	_check(not bus_run.calling, "the doors opened out in the road")
	pull_in.call(0, 0.0, 0.0)
	_check(await _until(func() -> bool: return bus_run.calling, 1.5), "the doors didn't open at the stop")
	_check(await _until(func() -> bool: return bus_run.next == 1 and not bus_run.calling, 10.0), "the doors never shut")
	_check(bus_run.riding > 0 and bus_run.marks[0] > 95.0, "stop 1: %d on board, %.0f%%" % [bus_run.riding, bus_run.marks[0]])
	car.crashed.emit(12.0)
	_check(bus_run.comfort < 80.0, "nobody minded a crash")
	bus_run.elapsed = float(bus_run.stops[1]["due"]) + 70.0
	pull_in.call(1, 0.5, 0.2)
	_check(await _until(func() -> bool: return bus_run.next == 2, 12.0) and bus_run.marks[1] < 90.0 and bus_run.punctual == 1, "a late, rough stop scored %s" % [bus_run.marks])
	pull_in.call(2, -52.0, 0.0)
	_check(await _until(func() -> bool: return bus_run.missed == 1 and bus_run.next == 3, 3.0), "driving past a stop wasn't a miss")
	bus_run.next = bus_run.stops.size() - 1
	bus_run._place_bays()
	pull_in.call(bus_run.next, 0.0, 0.0)
	_check(await _until(func() -> bool: return bus_run.at_finish(), 14.0) and bus_run.riding == 0, "the last stop didn't finish the route")
	_check(await _until(func() -> bool: return menu.is_open(), 4.0) and SaveData.best_score("bus_5") > 0.0, "no results, or nothing saved")
	_resume()
	bus_run.stop()
	await get_tree().process_frame
	_check(car.stats.display_name == "Velox" and car.ease_pedals == 0.0 and bus_run.get_child_count() == 0, "the bus wasn't handed back")
	_log("buses: 8 routes checked")
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## The buses in the traffic pull in at their stops, except during races.
func _bus_stop_test() -> void:
	_check(traffic._stops.size() > 200, "only %d streets have bus stops" % traffic._stops.size())
	car._teleport(car._surface_below(Vector3(620, 40, 250)), 0.0)
	people.density = 0.0
	traffic.density = 1.0
	traffic.reset_around()
	_check(traffic.stops_on, "the buses aren't serving their stops")
	traffic.calls = 0
	await _until(func() -> bool: return traffic.calls >= 3, 90.0)
	var n := traffic.cars.filter(func(c: Traffic.TrafficCar) -> bool: return c.kind == Traffic.BUS).size()
	_check(traffic.calls >= 3 and n >= 3, "%d buses, and only %d calls at stops in 90 s" % [n, traffic.calls])
	print("  buses: %d around, %d calls at stops" % [n, traffic.calls])
	blitz.start(0)
	traffic.reset_around()
	_check(not traffic.stops_on, "buses would stop during a race")
	blitz.stop()
	traffic.density = 0.0
	traffic.reset_around()


## Plays a whole shift or route with the robot. Returns [score, seconds, the driver's notes].
func _play_job(job: Job, i: int, how_well: float, busy := 1.0) -> Array:
	traffic.density = busy
	people.density = busy
	job.start(i)
	var bot := JobDriver.new()
	bot.racer_name = job.race["name"]
	add_child(bot)
	await get_tree().physics_frame
	bot.begin(job, versus, how_well)
	bot.keys = true
	traffic.reset_around()
	people.reset_around()
	var ticks := 0
	while job.in_race() and not job.at_finish() and ticks < 60 * 60 * 22:
		await get_tree().physics_frame
		ticks += 1
	var out := [job.score(), job.elapsed, job.result.duplicate(), bot.rescues, bot.backups, bot.metres]
	car.driver = null
	bot.queue_free()
	return out


## What the robot scores in every shift and route, at three levels of skill: the medals in
## tools/make_jobs.py are set from this. `--job=taxi|bus`, `--race=N`, `--runs=N`.
func _job_target_test() -> void:
	SaveData.path = "user://autotest_jobs.cfg"
	var only := -1
	var runs := 1
	var which := ""
	var levels: Array = [0.35, 0.65, 0.95]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--race="):
			only = int(a.get_slice("=", 1))
		elif a.begins_with("--runs="):
			runs = int(a.get_slice("=", 1))
		elif a.begins_with("--job="):
			which = a.get_slice("=", 1)
		elif a.begins_with("--skill="):
			levels = [float(a.get_slice("=", 1))]
	for job: Job in [taxi, bus_run]:
		if which != "" and job.mode_id() != which:
			continue
		for i in job.races.size():
			if only >= 0 and i != only:
				continue
			for level: float in levels:
				for n in runs:
					var got: Array = await _play_job(job, i, level)
					print("  JOB %-18s skill %.2f: %s in %s, %.1f km, %d rescues, %d stuck   %s" % [job.races[i]["name"], level, Medals.say(job.races[i]["id"], got[0]),
							Menu.clock(got[1]), got[5] / 1000.0, got[3], got[4], got[2]])
					get_tree().paused = false
					menu.close()
	taxi.stop()
	bus_run.stop()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## Out to UBC: over the join between the two map pieces at speed on every road that crosses it,
## then the whole way from Senakw to the Clock Tower by road, and life on campus.
func _ubc_test() -> void:
	select_car(_car_named("Velox"))
	var before := [traffic.density, traffic.patrols, people.density]
	traffic.density = 0.0
	traffic.patrols = 0
	people.density = 0.0
	traffic.reset_around()
	people.reset_around()
	var seam: float = city.core.position.x
	var crossed := 0
	var kicks := 0
	for e in traffic.net.e_from.size():
		var pts: PackedVector3Array = traffic.net.e_pts[e]
		for k in pts.size() - 1:
			if (pts[k].x - seam) * (pts[k + 1].x - seam) >= 0.0:
				continue
			crossed += 1
			var at := pts[k].lerp(pts[k + 1], (seam - pts[k].x) / (pts[k + 1].x - pts[k].x))
			var along := (pts[k + 1] - pts[k]).normalized()
			for dir in [1.0, -1.0]:
				var d := along * float(dir)
				car._teleport(at - d * 26.0 + Vector3.UP * 0.1, atan2(-d.x, -d.z))
				car.ball.linear_velocity = d * 40.0
				Input.action_press("accelerate")
				for f in 70:
					await get_tree().physics_frame
					if car.ball.linear_velocity.y > 0.4:
						kicks += 1
				Input.action_release("accelerate")
				_check((car.ball.global_position - at).dot(d) > 10.0, "stopped at the join near (%.0f, %.0f)" % [at.x, at.z])
	_check(crossed >= 2, "only %d roads cross to the west side" % crossed)
	_check(kicks == 0, "the car is kicked up crossing the join (%d frames)" % kicks)
	print("  the join: %d roads crossed both ways at speed, %d kicks" % [crossed, kicks])

	# The way there: shortest path through the road network.
	var from: Vector3
	var to: Vector3
	for lm in city._data["landmarks"]:
		if lm["key"] == "senakw_tower":
			from = Vector3(lm["pos"][0], 0, lm["pos"][1])
		elif lm["key"] == "clock_tower":
			to = Vector3(lm["pos"][0], 0, lm["pos"][1])
	var way := _road_path(from, to)
	_check(way.size() > 10, "there is no way to UBC by road")
	if way.size() <= 10:
		return
	var line := []
	var metres := 0.0
	for i in way.size():
		line.append([way[i].x, way[i].z])
		metres += way[i].distance_to(way[i - 1]) if i > 0 else 0.0
	select_car(_car_named("Cascade"))
	var d0 := (way[1] - way[0]).normalized()
	car._teleport(car._surface_below(way[0] + Vector3.UP * 30.0), atan2(-d0.x, -d0.z))
	var bumps := 0
	var names := {}
	var areas := {}
	var stuck := 0.0
	var clock := 0.0
	var passed := 0
	while clock < metres / 9.0:
		await get_tree().physics_frame
		clock += 1.0 / 60.0
		var p: Vector3 = car.model.global_position
		if p.distance_to(way[-1]) < 25.0:
			break
		# Aim a little ahead on the line, never back along it.
		while passed < way.size() - 1 and (p.distance_to(way[passed]) < 9.0 or
				passed + 1 < way.size() and p.distance_to(way[passed + 1]) < p.distance_to(way[passed])):
			passed += 1
		var aim := way[passed]
		var turn := angle_difference(car.heading, atan2(p.x - aim.x, p.z - aim.z))
		var later := way[mini(passed + 4, way.size() - 1)]
		var bend := absf(angle_difference(car.heading, atan2(p.x - later.x, p.z - later.z)))
		var want := clampf(24.0 - bend * 26.0, 6.0, 24.0)
		Input.action_press("steer_left", clampf(turn * 3.0, 0.0, 1.0))
		Input.action_press("steer_right", clampf(-turn * 3.0, 0.0, 1.0))
		Input.action_press("accelerate", 1.0 if car.speed < want else 0.0)
		Input.action_press("brake", 1.0 if car.speed > want + 5.0 else 0.0)
		if car.ground_normal.y > 0.995 and p.y < 0.5 and car.ball.linear_velocity.y > 0.6:
			bumps += 1
		stuck = stuck + 1.0 / 60.0 if absf(car.speed) < 1.0 and clock > 3.0 else 0.0
		if stuck > 4.0:
			break
		names[city.street_at(p)] = true
		areas[city.place_at(p)] = true
	for a in ["steer_left", "steer_right", "accelerate", "brake"]:
		Input.action_release(a)
	var end: Vector3 = car.model.global_position
	print("  Senakw to the Clock Tower: %.1f km in %d:%02d, by %s" % [metres / 1000.0, int(clock) / 60, int(clock) % 60, ", ".join(names.keys())])
	print("  through ", ", ".join(areas.keys()))
	_check(end.distance_to(way[-1]) < 40.0, "did not reach UBC: stopped at (%.0f, %.0f), %.0f m short" % [end.x, end.z, end.distance_to(way[-1])])
	_check(bumps == 0, "%d bumps on the way to UBC" % bumps)
	_check(areas.has("UBC"), "the campus has no name on the HUD")

	# Traffic and people there too.
	traffic.density = 1.0
	people.density = 1.0
	traffic.reset_around()
	people.reset_around()
	await get_tree().create_timer(12.0).timeout
	var driving := 0
	for c in traffic.cars:
		driving += 1 if (c as Object).get("pos").distance_to(end) < 700.0 else 0
	print("  on campus: %d cars, %d people" % [driving, people.people.size()])
	_check(driving >= 8, "no traffic at UBC (%d)" % driving)
	_check(people.people.size() >= 8, "nobody at UBC (%d)" % people.people.size())
	traffic.density = before[0]
	traffic.patrols = before[1]
	people.density = before[2]
	traffic.reset_around()
	people.reset_around()


## Shortest way by road between two places: points every few metres.
func _road_path(from: Vector3, to: Vector3) -> Array[Vector3]:
	var net: RoadNet = traffic.net
	var a := 0
	var b := 0
	for i in net.node_pos.size():
		if (net.leaving[i] as Array).is_empty():
			continue
		if net.node_pos[i].distance_to(from) < net.node_pos[a].distance_to(from):
			a = i
		if net.node_pos[i].distance_to(to) < net.node_pos[b].distance_to(to):
			b = i
	var cost := {a: 0.0}
	var came := {}
	var todo := {a: true}
	while not todo.is_empty():
		var n := -1
		for q in todo:
			if n < 0 or cost[q] < cost[n]:
				n = q
		todo.erase(n)
		if n == b:
			break
		for l in net.leaving[n]:
			var m: int = net.e_to[l[0]] if l[1] > 0 else net.e_from[l[0]]
			var c: float = cost[n] + net.e_len[l[0]]
			if c < cost.get(m, INF):
				cost[m] = c
				came[m] = [n, l[0], l[1]]
				todo[m] = true
	var out: Array[Vector3] = []
	if not came.has(b):
		return out
	var at := b
	while at != a:
		var step: Array = came[at]
		var length: float = net.e_len[step[1]]
		var s := 0.0
		while s < length:
			out.append(net.centre_at(step[1], length - s if step[2] > 0 else s))
			s += 8.0
		at = step[0]
	out.reverse()
	return out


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
	select_car(_car_named("Cruiser"))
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
				# 1.2 m/s in one frame: real deck bumps were 1.5-30; the suspension settling at
				# 120 mph gives up to ~0.9.
				if frames > 20 and car.ball.global_position.y > 2.0 and (kick > 1.2 or not car.grounded):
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


## Every place a road starts to climb (each ramp and bridge approach), driven up and down
## at three speeds: the car should follow the road, not hop. `--slope=N` drives just one.
func _slope_test() -> void:
	select_car(_car_named("Cruiser"))
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://map/roads.json"))
	var at_node := {}
	var lines: Array[PackedVector3Array] = []
	for i in data["edges"].size():
		var e: Array = data["edges"][i]
		var flat: Array = e[7]
		var pts := PackedVector3Array()
		for k in range(0, flat.size(), 3):
			pts.append(Vector3(flat[k], flat[k + 1], flat[k + 2]))
		lines.append(pts)
		for n: int in [int(e[0]), int(e[1])]:
			if not at_node.has(n):
				at_node[n] = []
			at_node[n].append(i)
	var runs: Array = []  # [points from the flat to the top]
	for i in data["edges"].size():
		for rev in [false, true]:
			var e: Array = data["edges"][i]
			var up := _way(lines[i], rev)
			if up[0].y > 0.3 or up[-1].y < 0.6:
				continue
			var foot: int = int(e[1]) if rev else int(e[0])
			var top: int = int(e[0]) if rev else int(e[1])
			var back := _straight_on(data, at_node, lines, foot, i, up[1] - up[0], -1.0, 70.0)
			var on := _straight_on(data, at_node, lines, top, i, up[-1] - up[-2], 1.0, maxf(150.0 - _length(up), 0.0))
			back.reverse()
			back.append_array(up)
			back.append_array(on)
			runs.append([back, up[0]])
	var bad := 0
	var worst_gap := 0.0
	var only := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--slope="):
			only = int(a.get_slice("=", 1))
	for q in runs.size():
		if only >= 0 and q != only:
			continue
		var worst := 0.0
		var kicked := 0.0
		var how := ""
		for down in [false, true]:
			for pace: float in [11.0, 22.0, 34.0]:
				var pts: PackedVector3Array = (runs[q][0] as PackedVector3Array).duplicate()
				if down:
					pts.reverse()
				var got: Array = await _follow(pts, pace)
				got[0] *= 0.6 if pace > 30.0 else 1.0  # flat out, a little lightness is fine
				if got[0] > worst:
					worst = got[0]
					how = "%s at %.0f mph, %s" % ["down" if down else "up", pace * MPH, (got[2] as Vector3).snapped(Vector3.ONE * 0.1)]
				kicked = maxf(kicked, got[1])
		worst_gap = maxf(worst_gap, worst)
		if worst > 0.2:  # with a 4 cm lip at the foot of each it was 2.6 m
			bad += 1
			if bad <= 40:
				print("    slope %d at (%.0f, %.0f): %.2f m off the road %s; kick %.1f m/s" % [q, runs[q][1].x, runs[q][1].z, worst, how, kicked])
	print("  slopes: %d driven up and down at 3 speeds, %d make the car hop, worst %.2f m" % [runs.size(), bad, worst_gap])
	_check(runs.size() > 20 and bad == 0, "%d slopes make the car hop" % bad)


## Every raised road, both sides, every 3 m: there's a wall before any drop, and headroom
## for whatever drives below.
func _bridge_edge_test() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://map/roads.json"))
	var space := get_world_3d().direct_space_state
	var gaps := 0
	var looked := 0
	for e in data["edges"]:
		var flat: Array = e[7]
		var pts := PackedVector3Array()
		for k in range(0, flat.size(), 3):
			pts.append(Vector3(flat[k], flat[k + 1], flat[k + 2]))
		for i in pts.size() - 1:
			var leg := pts[i].distance_to(pts[i + 1])
			var d := (pts[i + 1] - pts[i]).normalized()
			var r := Vector3(-d.z, 0.0, d.x).normalized()
			for n in ceili(leg / 3.0):
				var p := pts[i].lerp(pts[i + 1], n * 3.0 / leg)
				if p.y < 1.2:
					continue
				for side: float in [-1.0, 1.0]:
					looked += 1
					var last: float = p.y
					var q := p + Vector3.UP * 0.55
					for step in 60:
						var to := q + r * side * 0.5
						if not space.intersect_ray(PhysicsRayQueryParameters3D.create(q, to, 1)).is_empty():
							break
						var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(to + Vector3.UP * 0.2, to - Vector3.UP * 40.0, 1))
						if hit.is_empty() or hit.position.y < last - 1.0:
							var slit := true  # walls half a wheel either side: nothing gets through
							for along: float in [-0.35, 0.35]:
								var from := q + d * along
								slit = slit and not space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + r * side * 1.2, 1)).is_empty()
							if slit:
								break
							gaps += 1
							if gaps <= 60:
								print("    gap at %s, %s side, beside (%.0f, %.1f, %.0f)" % [to.snapped(Vector3.ONE * 0.1), "left" if side < 0 else "right", p.x, p.y, p.z])
							break
						last = hit.position.y
						q = Vector3(to.x, last + 0.55, to.z)
	print("  bridge edges: %d places looked at, %d open to a drop" % [looked, gaps])
	_check(gaps == 0, "%d gaps in the bridge walls" % gaps)
	var low := 0
	for e in traffic.net.e_from.size():
		if traffic.net.e_room[e] < 2.2:
			low += 1
	_check(low == 0, "%d streets pass under a deck too low even for a car" % low)


func _way(pts: PackedVector3Array, rev: bool) -> PackedVector3Array:
	var out := pts.duplicate()
	if rev:
		out.reverse()
	return out


func _length(pts: PackedVector3Array) -> float:
	var sum := 0.0
	for i in pts.size() - 1:
		sum += pts[i].distance_to(pts[i + 1])
	return sum


## Carries on from a node along the straightest road (sense 1), or where you'd have come
## from (sense -1; points are then in order going away), for so many metres.
func _straight_on(data: Dictionary, at_node: Dictionary, lines: Array[PackedVector3Array], node: int, edge: int, dir: Vector3, sense: float, metres: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var d := Vector3(dir.x, 0.0, dir.z).normalized() * sense
	while metres > 0.0:
		var best := 0.8
		var pick := -1
		var way := PackedVector3Array()
		for i: int in at_node[node]:
			if i == edge:
				continue
			var w := _way(lines[i], int(data["edges"][i][0]) != node)
			var to := w[1] - w[0]
			var f := Vector3(to.x, 0.0, to.z).normalized().dot(d)
			if f > best:
				best = f
				pick = i
				way = w
		if pick < 0:
			break
		for k in range(1, way.size()):
			var leg := way[k].distance_to(way[k - 1])
			if leg > metres:
				out.append(way[k - 1].lerp(way[k], metres / leg))
				metres = 0.0
				break
			metres -= leg
			out.append(way[k])
		var e: Array = data["edges"][pick]
		node = int(e[1]) if int(e[0]) == node else int(e[0])
		edge = pick
		var last := way[-1] - way[-2]
		d = Vector3(last.x, 0.0, last.z).normalized()
	return out


## Drives the car along points at a speed: [highest it got off the road, biggest kick, where].
func _follow(pts: PackedVector3Array, pace: float) -> Array:
	var d := pts[1] - pts[0]
	car._teleport(car._surface_below(pts[0] + Vector3.UP * 1.5), atan2(-d.x, -d.z))
	await get_tree().physics_frame
	var fwd := Vector3(d.x, 0.0, d.z).normalized()
	car.ball.linear_velocity = fwd * pace
	var space := get_world_3d().direct_space_state
	var at := 0
	var gap := 0.0
	var kick := 0.0
	var where := pts[0]
	var last_vy := 0.0
	for f in int(_length(pts) / pace * 60.0 * 1.6) + 30:
		var p: Vector3 = car.ball.global_position
		while at < pts.size() - 2 and Vector2(pts[at + 1].x - p.x, pts[at + 1].z - p.z).dot(Vector2(pts[at + 1].x - pts[at].x, pts[at + 1].z - pts[at].z)) < 0.0:
			at += 1
		var i := at
		var ahead := 6.0 + pace * 0.4
		var target := pts[-1]
		var from := p
		while i < pts.size() - 1:
			var leg := Vector2(pts[i + 1].x - from.x, pts[i + 1].z - from.z).length()
			if leg >= ahead:
				target = from.lerp(pts[i + 1], ahead / leg)
				break
			ahead -= leg
			i += 1
			from = pts[i]
		if Vector2(pts[-1].x - p.x, pts[-1].z - p.z).length() < 8.0:
			break
		var turn := wrapf(atan2(-(target - p).x, -(target - p).z) - car.heading, -PI, PI)
		Input.action_release("steer_left")
		Input.action_release("steer_right")
		if absf(turn) > 0.02:
			Input.action_press("steer_left" if turn > 0.0 else "steer_right", clampf(absf(turn) * 3.0, 0.0, 1.0))
		Input.action_release("accelerate")
		Input.action_release("brake")
		if car.speed < pace:
			Input.action_press("accelerate", clampf((pace - car.speed) * 0.5 + 0.2, 0.0, 1.0))
		await get_tree().physics_frame
		p = car.ball.global_position
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p, p - Vector3.UP * 12.0, 1))
		if f > 12 and not hit.is_empty():
			var off: float = p.y - hit.position.y - car.stats.ball_radius
			if off > gap:
				gap = off
				where = p
			if car.ball.linear_velocity.y - last_vy > 2.0 and "--slope=" in " ".join(OS.get_cmdline_user_args()):
				var f3: Vector3 = car.forward()
				var r3: Vector3 = car.right()
				var txt := ""
				for side: float in [-0.5, 0.0, 0.5]:
					txt += " |"
					for q in range(-6, 7):
						var c: Vector3 = p + f3 * q * 0.25 + r3 * side
						var h := space.intersect_ray(PhysicsRayQueryParameters3D.create(c, c - Vector3.UP * 4.0, 1))
						txt += " %.2f" % (h.position.y if not h.is_empty() else -1.0)
				print("KICK %.1f at %s off %.2f v %s %s" % [car.ball.linear_velocity.y - last_vy, p.snapped(Vector3.ONE * 0.1), off, car.ball.linear_velocity.snapped(Vector3.ONE * 0.1), txt])
			kick = maxf(kick, car.ball.linear_velocity.y - last_vy)
		last_vy = car.ball.linear_velocity.y
	for a in ["accelerate", "brake", "steer_left", "steer_right"]:
		Input.action_release(a)
	return [gap, kick, where]


## First point of a named street and the heading along it.
func _street_start(street: String) -> Dictionary:
	for s in city._data["streets"]:
		if s["name"] == street:
			var a := Vector2(s["pts"][0][0], s["pts"][0][1])
			var b := Vector2(s["pts"][1][0], s["pts"][1][1])
			var d := (b - a).normalized()
			return {"pos": Vector3(a.x, 0.0, a.y), "heading": atan2(-d.x, -d.y)}
	return {}


## An AI in your seat, for tests and screenshots of races against opponents.
func _autopilot(line := 0) -> Racer:
	var mode := race_mode() as Versus
	var lines := mode.lines()
	var bot := mode._new_racer()
	bot.versus = mode
	add_child(bot)
	bot.adopt(car)
	bot.skill = 0.7
	bot.set_line(lines[line % lines.size()])
	return bot


func _end_autopilot(bot: Racer) -> void:
	car.driver = null
	bot.queue_free()


## Checkpoint races: the racing lines are drivable, everyone starts on open road, the
## opponents get to the finish through traffic without help, and places, unlocks and
## records work. `--race=N` with --only=checkpoint checks just one race.
func _checkpoint_test() -> void:
	SaveData.path = "user://autotest_progress.cfg"
	SaveData.reset()
	var only := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--race="):
			only = int(a.get_slice("=", 1))
	_check(versus.races.size() >= 8, "expected 8 Checkpoint races")
	var space := get_world_3d().direct_space_state
	for ri in versus.races.size():
		var r: Dictionary = versus.races[ri]
		var lines: Array = JSON.parse_string(FileAccess.get_file_as_string("res://races/lines/%s.json" % r["id"]))
		_check(lines.size() >= 2, "%s: fewer than 2 routes" % r["name"])
		var blocked := 0
		var holes := 0
		var first := Vector3.ZERO
		for line in lines:
			_check((line["gates"] as Array).size() == r["checkpoints"].size(), "%s: a line misses checkpoints" % r["name"])
			var pts: Array = line["points"]
			for i in pts.size() - 1:
				var p := Vector3(pts[i][0], pts[i][1] + 0.9, pts[i][2])
				var q := Vector3(pts[i + 1][0], pts[i + 1][1] + 0.9, pts[i + 1][2])
				var ray := PhysicsRayQueryParameters3D.create(p, q, 1 | 4)
				var bump := space.intersect_ray(ray)
				if not bump.is_empty():
					blocked += 1
					print("    %s: line %d blocked at %s by %s (layer %d)" % [r["name"], lines.find(line), bump.position,
							(bump.collider as Node).get_path(), (bump.collider as CollisionObject3D).collision_layer])
					if first == Vector3.ZERO:
						first = p
				# Up on a bridge, a whole car's width of it.
				if p.y > 2.0:
					var way := (q - p).normalized()
					for side: float in [-0.9, 0.9]:
						var o := Vector3(-way.z, 0.0, way.x) * side
						var wide := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + o, q + o, 1 | 4))
						if not wide.is_empty():
							blocked += 1
							print("    %s: something beside line %d at %s" % [r["name"], lines.find(line), wide.position])
							if first == Vector3.ZERO:
								first = p
				var down := PhysicsRayQueryParameters3D.create(p, p - Vector3.UP * 2.2, 1)
				if space.intersect_ray(down).is_empty():
					holes += 1
					if first == Vector3.ZERO:
						first = p
		_check(blocked == 0 and holes == 0, "%s: racing lines blocked in %d places, no road under %d (first at %s)" % [r["name"], blocked, holes, first])
		for g in r["grid"]:
			_check(_clear_box(Vector3(g[0], 1.5, g[1]), Vector3(3.0, 2.0, 5.0)), "%s: a grid place is blocked at %s" % [r["name"], g])
	# The autotest races a short one and one over the bridges; --all-races does the lot.
	for ri in versus.races.size():
		if only >= 0 and ri != only:
			continue
		if only < 0 and ri not in [0, 6] and "--all-races" not in OS.get_cmdline_user_args():
			continue
		await _run_versus(ri)
	await _bump_check()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"
	time_of_day.apply(0)
	_log("Checkpoint races checked")


## Ram an opponent: both cars feel it, they don't end up inside each other, and a knock
## on the back corner turns it.
func _bump_check() -> void:
	select_car(0)
	versus.opponents = 1
	versus.start(0)
	await get_tree().create_timer(4.0).timeout
	var foe: Node3D = versus.racers[0].car
	foe.driver = null
	foe.controls_enabled = false
	car.controls_enabled = false
	var d: Vector3 = foe.forward()
	var side := Vector3(-d.z, 0.0, d.x)
	var turned: float = foe.heading
	car._teleport(foe.ball.global_position - Vector3.UP * foe.stats.ball_radius - d * 12.0 + side * 0.9, foe.heading)
	car.ball.linear_velocity = d * 22.0
	var closest := INF
	var pushed := 0.0
	for f in 90:
		await get_tree().physics_frame
		closest = minf(closest, car.ball.global_position.distance_to(foe.ball.global_position))
		pushed = maxf(pushed, foe.ball.linear_velocity.length())
	var turn := absf(rad_to_deg(angle_difference(turned, foe.heading)))
	print("  bump: opponent shoved to %.0f mph and turned %.0f degrees; cars never closer than %.1f m (length %.1f m)" % [
		pushed * MPH, turn, closest, foe.half_length() * 2.0])
	_check(pushed > 5.0, "ramming an opponent did nothing")
	_check(turn > 3.0, "a knock on the corner did not turn the opponent")
	_check(closest > foe.half_length() * 2.0 - 1.2, "cars went through each other (%.1f m apart)" % closest)
	versus.stop()


## Circuit races: nothing stands on any course, the barriers hold all the way round however
## hard you hit them, laps count, and everyone gets round. `--race=N` with --only=circuit
## races just one; --all-races the lot; --no-race checks only the courses.
func _circuit_test() -> void:
	SaveData.path = "user://autotest_circuit.cfg"
	SaveData.reset()
	var only := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--race="):
			only = int(a.get_slice("=", 1))
	_check(circuit.races.size() >= 8, "expected 8 circuits")
	# In a race the neighbourhood's name keeps out of the middle of the screen; in Cruise it's there.
	circuit.start(0)
	await get_tree().process_frame
	hud._toast.text = ""
	hud.show_area("Gastown")
	await get_tree().process_frame
	_check(hud._toast.text == "" and hud._area.text == "GASTOWN" and hud._area.modulate.a > 0.9, "the place name isn't by the street name in a race")
	_check(hud._area.get_global_rect().position.y > get_viewport().get_visible_rect().size.y * 0.8, "the place name is in the way in a race")
	_check(not hud._area.get_global_rect().intersects(hud._street.get_global_rect().grow(-4.0)), "the place name covers the street name")
	circuit.stop()
	hud.show_area("Yaletown")
	_check(hud._toast.text == "YALETOWN", "the place name isn't shown in Cruise")
	for ri in circuit.races.size():
		if only < 0 or ri == only:
			await _course_check(ri)
	for ri in circuit.races.size():
		if "--no-race" in OS.get_cmdline_user_args():
			break
		if ri == only or (only < 0 and (ri == 0 or "--all-races" in OS.get_cmdline_user_args())):
			await _run_versus(ri, circuit)
	await _lap_check()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"
	time_of_day.apply(0)
	_log("Circuits checked")


## Not a test: measures how far each side of every course's centreline the road is smooth
## and clear, for the barriers to fit (tools/course_room.json; see tools/make_races.py).
func _course_room_test() -> void:
	var all := {}
	for ri in circuit.races.size():
		circuit.opponents = 1
		circuit.start(ri)
		circuit._barriers.free()
		circuit._barriers = Barriers.new()
		var none := Node3D.new()
		none.name = "Solid"
		circuit._barriers.add_child(none)
		circuit.add_child(circuit._barriers)
		await get_tree().physics_frame
		await get_tree().physics_frame
		var ring := circuit._ring
		var rows: Array = []
		var tight := 99.0
		# Per side, 8 readings per ring point: to something solid or a real step, and to any
		# small lip. A lip right across the road is just a joint you drive over; only one
		# that runs along beside you for a while is an edge to keep off.
		var hard: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
		var soft: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
		for i in ring.size():
			var d := circuit._heading_at(i)
			var r := Vector3(-d.z, 0.0, d.x)
			for part in 8:
				var base := ring[i].lerp(ring[(i + 1) % ring.size()], part / 8.0)
				for s in 2:
					var way := r * (1.0 if s == 1 else -1.0)
					hard[s].append(_smooth_road(base, way, 14.0, 0.16))
					soft[s].append(_smooth_road(base, way, 14.0, 0.05))
		for s in 2:
			soft[s] = _spread(_spread(soft[s], 9, true), 9, false)
		for i in ring.size():
			var room := [14.0, 14.0]
			for s in 2:
				for part in 8:
					room[s] = minf(room[s], minf(hard[s][i * 8 + part], soft[s][i * 8 + part]))
			tight = minf(tight, room[0] + room[1])
			rows.append([snappedf(ring[i].x, 0.01), snappedf(ring[i].z, 0.01), snappedf(room[0], 0.01), snappedf(room[1], 0.01)])
		all[circuit.race["id"]] = rows
		print("  %s: %.1f m of smooth road at the tightest" % [circuit.race["name"], tight])
		circuit.stop()
	var f := FileAccess.open("res://tools/course_room.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(all))
	_check(f != null, "could not write tools/course_room.json")


## Each value becomes the largest (or smallest) within `reach` places either way, on a ring.
func _spread(a: PackedFloat32Array, reach: int, largest: bool) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in a.size():
		var v := a[i]
		for k in range(-reach, reach + 1):
			var w := a[posmod(i + k, a.size())]
			v = maxf(v, w) if largest else minf(v, w)
		out.append(v)
	return out


## Metres from `at` in direction `way` until something solid, or a step in the surface.
func _smooth_road(at: Vector3, way: Vector3, most: float, step_up: float) -> float:
	var space := get_world_3d().direct_space_state
	for h: float in [0.35, 0.9]:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * h, at + Vector3.UP * h + way * most, 1 | 4))
		if not hit.is_empty():
			most = minf(most, (hit.position - at).dot(way))
	const STEP := 0.25
	var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.2, at - Vector3.UP * 2.0, 1))
	var last: float = under.position.y if not under.is_empty() else at.y
	var bad := 0
	for k in int(most / STEP) + 1:
		var p := at + way * k * STEP + Vector3.UP * 1.2
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p, p - Vector3.UP * 3.0, 1))
		if hit.is_empty() or absf(hit.position.y - last) > step_up:
			bad += 1  # one odd reading is a hairline seam between two pieces of ground
			if bad > 1:
				return maxf((k - 2) * STEP, 0.0)
		else:
			bad = 0
			last = hit.position.y
	return most


## One course: clear road between the barriers, and no way out of them.
func _course_check(ri: int) -> void:
	select_car(0)
	circuit.opponents = 7
	circuit.start(ri)
	var what: String = circuit.race["name"]
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(traffic.active_count() == 0 and people.people.is_empty(), what + ": traffic or people on a closed course")
	for x: Node3D in [car] + circuit.racers.map(func(r): return r.car):
		var near := circuit._along(x.ball.global_position, -14, 2)
		_check(absf(x.ball.global_position.y - circuit._ring[posmod(near, circuit._ring.size())].y) < 1.5,
				"%s: a car starts %.1f m off the road's height" % [what, x.ball.global_position.y - circuit._ring[posmod(near, circuit._ring.size())].y])
	var space := get_world_3d().direct_space_state
	var solid: StaticBody3D = circuit._barriers.get_node("Solid")
	var found := {}
	var holes := 0
	var gaps := 0
	var ring := circuit._ring
	for i in ring.size():
		var a := ring[i] + Vector3.UP * 0.9
		var b := ring[(i + 1) % ring.size()] + Vector3.UP * 0.9
		var d := circuit._heading_at(i)
		var r := Vector3(-d.z, 0.0, d.x)
		var bend := false
		for k in range(-7, 8):
			bend = bend or circuit._heading_at(i + k).dot(d) < 0.95
		for side: float in [-1.0, 1.0]:
			# Out to the barrier: it must be there, with nothing in front of it. (Not at
			# corners, where straight out is down the next street. On bridges the railing
			# may come just before it.)
			if bend:
				continue
			var ray := PhysicsRayQueryParameters3D.create(a, a + r * side * 40.0, 1 | 4)
			var hit := space.intersect_ray(ray)
			if hit.is_empty():
				gaps += 1
				continue
			if hit.collider != solid:
				var first: Vector3 = hit.position
				var what_hit: String = (hit.collider as Node).name
				ray.exclude = [hit.rid]
				hit = space.intersect_ray(ray)
				if ring[i].y < 1.0 or hit.is_empty() or hit.collider != solid or first.distance_to(hit.position) > 1.6:
					found[first.snapped(Vector3.ONE * 2.0)] = "%s (%.1f m out, barrier %.1f m)" % [what_hit, first.distance_to(a), a.distance_to(hit.position) if not hit.is_empty() else -1.0]
					continue
				hit.position = first
			var room: float = (hit.position - a).dot(r * side)
			for f: float in [0.3, 0.6, 0.85]:
				var o := r * side * room * f
				var along := PhysicsRayQueryParameters3D.create(a + o, b + o, 1 | 4)
				var bump := space.intersect_ray(along)
				if not bump.is_empty() and bump.collider != solid:
					found[Vector3(bump.position).snapped(Vector3.ONE * 2.0)] = (bump.collider as Node).name
				var down := PhysicsRayQueryParameters3D.create(a + o, a + o - Vector3.UP * 2.2, 1)
				if space.intersect_ray(down).is_empty():
					holes += 1
	for k in found:
		print("    %s: %s stands on the course at %s" % [what, found[k], k])
	_check(found.is_empty() and holes == 0 and gaps == 0, "%s: %d things on the course, %d holes in the road, %d gaps in the barriers" % [what, found.size(), holes, gaps])
	# Now throw the car at the barriers, all round the lap, at up to 110 mph.
	for r in circuit.racers:
		r.car.driver = null
		r.car.process_mode = Node.PROCESS_MODE_DISABLED
		r.process_mode = Node.PROCESS_MODE_DISABLED
	var escapes := 0
	var tries := 0
	var where := Vector3.ZERO
	for i in range(0, ring.size(), maxi(ring.size() / 36, 1)):
		for side: float in [-1.0, 1.0]:
			var d := circuit._heading_at(i)
			var angle: float = [25.0, 50.0, 90.0][tries % 3]
			var way := d.rotated(Vector3.UP, -deg_to_rad(angle) * side)
			tries += 1
			car._teleport(car._surface_below(ring[i] + Vector3.UP * 2.0), atan2(-way.x, -way.z))
			car.ball.linear_velocity = way * (85.0 if tries % 2 == 0 else 50.0)
			for f in 45:
				await get_tree().physics_frame
			var p: Vector3 = car.ball.global_position
			var k := circuit._along(p, i - 30, i + 30)
			var q := ring[posmod(k, ring.size())]
			if not _inside_barriers(p) or absf(p.y - q.y) > 4.0:
				escapes += 1
				where = p
				print("    %s: out at ring %d, side %d, %d degrees: from %s to %s" % [what, i, side, angle, ring[i], p])
	_check(escapes == 0, "%s: got out of the barriers %d times of %d (last at %s)" % [what, escapes, tries, where])
	print("  %s: %d m lap, clear road, barriers held %d of %d hits" % [what, circuit.race["lap_m"], tries - escapes, tries])
	circuit.stop()
	await get_tree().physics_frame


func _inside_barriers(p: Vector3) -> bool:
	var inside: Array = []
	for w in circuit.race["walls"]:
		var poly := PackedVector2Array()
		for q in w:
			poly.append(Vector2(q[0], q[2]))
		inside.append(Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), poly))
	return inside[0] and not inside[1]


func _hold_two(a: String, b: String, seconds: float) -> void:
	Input.action_press(a)
	Input.action_press(b)
	await get_tree().create_timer(seconds).timeout
	Input.action_release(a)
	Input.action_release(b)


## Laps: driving round counts them and keeps the best; the wrong way is noticed; Reset
## puts you back on the course; leaving opens the streets again.
func _lap_check() -> void:
	select_car(0)
	traffic.density = 0.45
	circuit.opponents = 1
	circuit.lap_choice = 2
	circuit.start(0)
	await get_tree().create_timer(4.0).timeout
	_check(circuit.running and circuit.laps == 2 and circuit._gates.size() == 2 * circuit._per_lap, "the number of laps picked was not used")
	circuit.racers[0].process_mode = Node.PROCESS_MODE_DISABLED
	circuit.racers[0].car.driver = null
	# The wrong way.
	var d := circuit._heading_at(6)
	car._teleport(car._surface_below(circuit._ring[6] + Vector3.UP * 2.0), atan2(d.x, d.z))
	var warned := false
	Input.action_press("accelerate")
	for f in 180:
		await get_tree().physics_frame
		warned = warned or hud._toast.text == "WRONG WAY!"
	Input.action_release("accelerate")
	_check(warned, "driving the wrong way was not noticed")
	car.reset_upright()
	await get_tree().physics_frame
	var k := circuit._along(car.ball.global_position, -30, 30)
	_check(car.forward().dot(circuit._heading_at(k)) > 0.95 and _inside_barriers(car.ball.global_position), "Reset did not put the car back on the course, facing forward")
	# Wedged into the outside of a corner, nose and tail against the barriers: a driver
	# rocking it back and forth with the wheel over gets out.
	var turn: Array = circuit.race["turns"][0]
	for c in [0, _car_named("Metro Bus")]:
		car.swap_stats(CARS[c])
		var facing: float = turn[3]
		car._teleport(car._surface_below(Vector3(turn[0], turn[1] + 2.0, turn[2]) + Vector3(sin(facing), 0.0, cos(facing)) * (car.half_length() + 0.4)), facing)
		var side := "steer_right" if turn[4] > 0 else "steer_left"
		var other := "steer_left" if turn[4] > 0 else "steer_right"
		var goes := 0
		var clear := false
		while goes < 8 and not clear:
			goes += 1
			await _hold_two("brake", other, 0.9)
			await _hold_two("accelerate", side, 1.0)
			var by := circuit._along(car.ball.global_position, 0, circuit._ring.size() - 1)
			clear = car.forward().dot(circuit._heading_at(by + 3)) > 0.75
		_check(clear, "%s could not be turned round out of a corner" % CARS[c].display_name)
		print("  %s: out of a corner in %d goes" % [CARS[c].display_name, goes])
	car.swap_stats(CARS[0])
	for i in circuit._gates.size():
		var at := circuit._gate_at[i]
		var h := circuit._heading_at(at)
		car._teleport(circuit._gates[i].position + Vector3.UP * 0.2, atan2(-h.x, -h.z))
		await get_tree().create_timer(0.1).timeout
		_check(circuit.next_index == i + 1, "circuit checkpoint %d did not register" % (i + 1))
		if i == circuit._per_lap - 1:
			_check(circuit.lap == 2 and circuit.best_lap > 0.0, "crossing the line did not start lap 2")
	_check(circuit.at_finish() and circuit.player_place == 1, "two laps did not finish the race")
	await get_tree().create_timer(2.6).timeout
	_check(menu.is_open() and is_equal_approx(SaveData.best_time(circuit.races[0]["id"]), circuit.best_lap), "best lap not saved, or no results")
	_check(SaveData.unlocked("circuit") == 2, "winning did not open the next circuit")
	_resume()
	circuit.stop()
	circuit.lap_choice = 0
	await get_tree().physics_frame
	_check(not circuit.in_race() and is_equal_approx(traffic.density, 0.45) and circuit._barriers == null and car.controls_enabled,
			"leaving a circuit did not open the streets again")
	traffic.density = 0.0
	traffic.reset_around()


func _run_versus(ri: int, mode: Versus = versus) -> void:
	var r: Dictionary = mode.races[ri]
	select_car(0)
	mode.opponents = 5
	mode.level = 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			mode.level = int(a.get_slice("=", 1))
		elif a.begins_with("--car="):
			select_car(int(a.get_slice("=", 1)))
	mode.start(ri)
	if mode == versus:
		traffic.density = 1.0
		traffic.reset_around()
		people.density = 1.0
		people.reset_around()
	people.closest = INF
	await get_tree().create_timer(2.0).timeout
	for x in mode.racers:
		_check(absf(x.car.speed) < 1.0, "an opponent moved during the countdown")
	await get_tree().create_timer(2.0).timeout
	_check(mode.running and mode.racers.size() == 5, "the race did not start with 5 opponents")
	var bot := _autopilot(1)
	bot.top_cap = 32.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bot="):  # drive as well as this: top speed in m/s
			bot.top_cap = float(a.get_slice("=", 1))
			bot.skill = 0.35
		elif a.begins_with("--police=") and mode == versus:  # with the police about (1 to 3)
			police.set_density(FrontEnd.DENSITIES[int(a.get_slice("=", 1))][1])
	bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
	var limit := float(mode.race["route_m"]) / 7.0 + 60.0
	var t := 0.0
	var peak := 0.0
	var places := {}
	# The autopilot's car can't be wrecked here, but count what a normal one would have had.
	var beating := [0.0]
	var on_crash := func(hit: float) -> void: beating[0] += minf(maxf(hit - car.scratch, 0.0) * car.damage_rate / car.stats.toughness, car.worst_knock)
	car.crashed.connect(on_crash)
	car.armour = 0.0
	while t < limit and mode._finishers() + _wrecks(mode) < 6:
		await get_tree().physics_frame
		t += 1.0 / Engine.physics_ticks_per_second
		if mode.running:
			places[mode.player_place] = true
		for x in mode.racers:
			peak = maxf(peak, x.car.speed)
		if get_tree().paused:
			_resume()
	var rescues := 0
	var backups := 0
	var slowest := 0.0
	var fastest := INF
	for x in mode.racers:
		rescues += x.rescues
		backups += x.backups
		slowest = maxf(slowest, x.finish_time)
		if x.finished:
			fastest = minf(fastest, x.finish_time)
	print("  %s: %d of 5 opponents finished, %s to %s (%.0f mph average), top %.0f mph; you %s in %s; places seen %s; %d stuck, %d put back on the road (you %d/%d)" % [
		r["name"], mode._finishers() - (1 if mode.player_finished else 0), Menu.clock(fastest), Menu.clock(slowest),
		float(mode.race["route_m"]) / maxf(fastest, 1.0) * MPH, peak * MPH, Versus.ordinal(mode.player_place), Menu.clock(mode.elapsed),
		places.keys(), backups, rescues, bot.backups, bot.rescues])
	car.crashed.disconnect(on_crash)
	car.armour = 1.0
	print("    damage: opponents %s, you would have had %.2f%s" % [mode.racers.map(func(x): return snappedf(x.car.damage, 0.01)), beating[0],
			"; %d chases" % police.chases if police.chases > 0 else ""])
	_check(_wrecks(mode) <= 2, "%s: %d opponents wrecked themselves" % [r["name"], _wrecks(mode)])
	for x in mode.racers:
		_check(x.finished or x.car.wrecked, "%s: %s never finished (stopped at checkpoint %d, %s)" % [r["name"], x.racer_name, x.next_index, x.position_now()])
	_check(mode.player_finished, "%s: the autopilot never finished" % r["name"])
	_check(rescues <= 5, "%s: opponents had to be put back on the road %d times" % [r["name"], rescues])
	if mode.player_finished:
		_check(SaveData.best_place(r["id"]) == mode.player_place, "%s: finishing place not saved" % r["name"])
		_check((SaveData.unlocked(mode.mode_id()) >= ri + 2) == (mode.player_place <= 3) or ri + 1 < SaveData.unlocked(mode.mode_id()),
				"%s: finishing %d did not set the unlock right" % [r["name"], mode.player_place])
	if mode == versus:
		print("    pedestrians: closest any racing car got %.1f m, %d leaps" % [people.closest, people.dives])
	_check(mode != versus or people.closest > 0.2, "%s: a racing car got within %.1f m of a pedestrian" % [r["name"], people.closest])
	people.density = 0.0
	people.reset_around()
	_end_autopilot(bot)
	mode.stop()
	police.set_density(0.0)
	_check(traffic.racers.is_empty() and mode.racers.is_empty() and car.controls_enabled, "leaving the race left opponents behind")
	traffic.density = 0.0
	traffic.reset_around()
	_resume()
	await get_tree().create_timer(2.5).timeout
	_resume()


func _wrecks(mode: Versus) -> int:
	var n := 0
	for x in mode.racers:
		if x.car.wrecked and not x.finished:
			n += 1
	return n


## A wall near the car: [spot 14 m back from it, heading straight at it].
func _find_wall() -> Array:
	var space := get_world_3d().direct_space_state
	for k in 40:
		var from: Vector3 = car.ball.global_position + Vector3(0, 0.3, 0)
		var way := Vector3(sin(k * TAU / 40.0), 0, cos(k * TAU / 40.0))
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + way * 60.0, 1))
		if hit.is_empty() or absf(hit.normal.y) > 0.1 or (hit.normal as Vector3).dot(way) > -0.4:
			continue
		var n: Vector3 = hit.normal
		var back: Vector3 = hit.position + n * 14.0
		if _clear_box(back + Vector3.UP * 0.6, Vector3(2.5, 1.0, 2.5)) and space.intersect_ray(
				PhysicsRayQueryParameters3D.create(back + n * 2.0, hit.position + n * 0.3, 1 | 4)).is_empty():
			return [back, atan2(n.x, n.z)]
	return []


## Damage: crashes hurt by how hard they are, scrapes don't, tougher cars take more, a
## wreck smokes and costs you a Blitz or Checkpoint race but only time elsewhere.
func _damage_test() -> void:
	SaveData.path = "user://autotest_damage.cfg"
	SaveData.reset()
	var took := {}
	for i in CARS.size():
		select_car(i)
		car.respawn()
		await get_tree().create_timer(0.3).timeout
		var wall := _find_wall()
		_check(not wall.is_empty(), "no wall to drive into near the start")
		if wall.is_empty():
			return
		for mph: float in [15.0, 35.0, 60.0]:
			car.repair()
			car._teleport(car._surface_below(wall[0] + Vector3.UP), wall[1])
			await get_tree().physics_frame
			car.ball.linear_velocity = car.forward() * mph / MPH
			car._last_vel = car.ball.linear_velocity
			for f in 100:
				await get_tree().physics_frame
			took[[i, mph]] = car.damage
			while car._looks._task >= 0:  # tests run faster than the dents are worked out
				await get_tree().process_frame
		print("  %s into a wall: %.2f at 15 mph, %.2f at 35, %.2f at 60; %d dents" % [CARS[i].display_name,
				took[[i, 15.0]], took[[i, 35.0]], took[[i, 60.0]], car._looks.dents])
		_check(took[[i, 15.0]] < 0.08 and took[[i, 35.0]] > took[[i, 15.0]] and took[[i, 60.0]] > took[[i, 35.0]], "damage doesn't grow with speed")
		_check(car._looks.dents > 0, "no dents after a 60 mph crash")
		_check(took[[i, 60.0]] < 0.6, "one crash nearly wrecks the %s" % CARS[i].display_name)
	_check(took[[_car_named("Metro Bus"), 60.0]] < took[[_car_named("Fiamma"), 60.0]], "the bus isn't tougher than the sports car")
	select_car(0)
	# Along a wall at a shallow angle: noise, not harm.
	car.respawn()
	await get_tree().create_timer(0.3).timeout
	var wall := _find_wall()
	car._teleport(car._surface_below(wall[0] + Vector3(sin(wall[1]), 0, cos(wall[1])) * -11.4 + Vector3.UP), wall[1] + 1.35)
	await get_tree().physics_frame
	car.ball.linear_velocity = car.forward() * 18.0
	car._last_vel = car.ball.linear_velocity
	for f in 40:
		await get_tree().physics_frame
	print("  a scrape along the wall: %.2f" % car.damage)
	_check(car.damage < 0.1, "scraping along a wall does too much damage (%.2f)" % car.damage)
	# Cruise: broken down for a few seconds, then as new.
	car.respawn()
	await get_tree().create_timer(0.3).timeout
	car.take_damage(0.6)
	_check(car._looks._level == 1 and car._looks._smoke.emitting, "no smoke at 60% damage")
	car.take_damage(0.2)
	_check(car._looks._level == 2, "smoke didn't get worse")
	car.take_damage(0.5)
	_check(car.wrecked and car._looks._level == 3, "full damage did not wreck the car")
	await _hold("accelerate", 1.5)
	_check(absf(car.speed) < 1.0, "a wrecked car still drives")
	await get_tree().create_timer(3.0).timeout
	_check(not car.wrecked and car.damage == 0.0 and not car._looks._smoke.emitting, "the car wasn't fixed after a few seconds in Cruise")
	await _hold("accelerate", 1.0)
	_check(car.speed > 3.0, "the car doesn't drive after being fixed")
	# Blitz, Checkpoint: that's the race. Circuit: carry on.
	for mode: Blitz in [blitz, versus, circuit]:
		mode.start(0)
		if mode is Versus:
			_check(mode.racers.size() > 0, "no opponents")
		_check(car.damage == 0.0, "a race started with a damaged car")
		await get_tree().create_timer(4.2).timeout
		if mode == versus:
			versus.racers[0].car.take_damage(1.0)
			_check(versus.standings()[-1]["name"] == versus.racers[0].racer_name and versus.standings()[-1]["out"], "a wrecked opponent isn't last")
		car.take_damage(1.0)
		await get_tree().create_timer(0.2).timeout
		if mode == circuit:
			_check(mode.running, "wrecking the car ended a circuit race")
			circuit.racers[0].car.take_damage(1.0)
			await get_tree().create_timer(4.5).timeout
			_check(not car.wrecked and not circuit.racers[0].car.wrecked, "cars weren't fixed in a circuit race")
		else:
			_check(not mode.running and mode.wrecked_out, "wrecking the car didn't end the %s race" % mode.mode_id())
			await get_tree().create_timer(2.6).timeout
			_check(menu.is_open() and menu._title.text.to_upper() == "WRECKED!", "no results after a wreck (%s)" % menu._title.text)
			_check(SaveData.best_place(mode.races[0]["id"]) == 0 and SaveData.unlocked(mode.mode_id()) == 1, "a wreck counted as a result")
			_resume()
		mode.stop()
		_check(not car.wrecked and car.controls_enabled, "still wrecked after leaving the race")
	SaveData.reset()
	SaveData.path = "user://progress.cfg"
	time_of_day.apply(0)
	_log("damage checked")


## Police: patrols by setting, chases for speeding and for hitting things, being let off,
## getting away, backup, and none of it in a police car.
func _police_test() -> void:
	select_car(0)
	car.respawn()
	traffic.density = 0.45
	police.set_density(1.0)
	traffic.reset_around()
	var ended := []
	var started := []
	var on_end := func(how: String): ended.append(how)
	var on_start := func(why: String): started.append(why)
	police.chase_ended.connect(on_end)
	police.chase_started.connect(on_start)
	await get_tree().create_timer(1.0).timeout
	_check(traffic.patrol_count() == 2, "expected 2 patrols, got %d" % traffic.patrol_count())
	await get_tree().create_timer(1.0).timeout
	_check(not police.chasing, "a chase began while parked")

	# Tear past one.
	var ran := await _speed_past()
	_check(ran and police.chasing and police._chasers() == 1, "speeding past a patrol didn't start a chase")
	if not police.chasing:
		police.set_density(0.0)
		traffic.density = 0.0
		traffic.reset_around()
		police.chase_ended.disconnect(on_end)
		police.chase_started.disconnect(on_start)
		return
	var c: Cop = police.active[0]
	_check(c.car.siren_on and c._siren.playing, "no siren")
	await get_tree().process_frame
	_check(hud._chase_box.visible, "no sign of the chase on screen")
	# Pull over: it comes alongside, doesn't batter us, and lets us off.
	var t := 0.0
	Input.action_press("brake")
	while car.speed > 0.6 and t < 5.0:
		await get_tree().physics_frame
		t += 1.0 / 60.0
	Input.action_release("brake")
	var hurt: float = car.damage  # one ram on the way down is their job; after that it isn't
	t = 0.0
	while ended.is_empty() and t < 40.0:
		await get_tree().physics_frame
		t += 1.0 / 60.0
	print("  pulled over: %s after %.0f s, %.2f damage, police car %.0f m away" % [ended, t, car.damage, c.position_now().distance_to(car.ball.global_position)])
	_check(ended == ["stopped"], "stopping didn't end the chase")
	_check(car.damage - hurt < 0.05 and car.damage < 0.25, "police battered a car that had pulled over (%.2f, %.2f after)" % [car.damage, car.damage - hurt])
	_check(not c.car.siren_on, "siren still on after the chase")
	await get_tree().create_timer(2.0).timeout
	_check(not police.chasing, "the chase began again straight away")

	# Hit a patrol car: it becomes a real one and comes after us.
	police.clear()
	police._calm = 0.0
	traffic.reset_around()
	await get_tree().create_timer(0.6).timeout
	var patrol: Traffic.TrafficCar = null
	for go in 60:
		patrol = _a_patrol()
		if patrol:
			break
		if go % 12 == 11:
			traffic.reset_around()
		await get_tree().create_timer(0.5).timeout
	_check(patrol != null, "no patrol to hit")
	if patrol:
		var f := patrol.fwd
		car.repair()
		car._teleport(car._surface_below(patrol.pos - f * 8.0 + Vector3.UP * 1.5), atan2(-f.x, -f.z))
		car.ball.linear_velocity = f * (patrol.speed + 10.5)  # (not fast enough to be booked for speeding first)
		car._last_vel = car.ball.linear_velocity
		await get_tree().create_timer(1.6).timeout
		_check(police.chasing and "POLICE" in String(started[-1]), "hitting a police car didn't start a chase: %s, chasing %s, you %s at %.0f, patrol %s at %.1f, active %d" % [started, police.chasing, car.ball.global_position, car.speed, patrol.pos, patrol.speed, police.active.size()])
		_check(car.damage > 0.0 and police.active.size() > 0 and police.active[0].car.damage > 0.0, "nobody was hurt hitting a police car")
		# Get right away.
		ended.clear()
		car.respawn()
		var far: Dictionary = city.road_point_near(car.ball.global_position + Vector3(-900, 0, 900), 0.0)
		car._teleport(car._surface_below(far["pos"] + Vector3.UP * 30.0), far["heading"])
		await get_tree().create_timer(police.lose_after + 1.5).timeout
		_check(ended == ["lost"], "getting away didn't end the chase (%s)" % [ended])
		await get_tree().create_timer(8.0).timeout
		_check(police.active.is_empty(), "police cars left lying about after a chase: %s" % [police.active.map(func(x): return [x.state, x.state_time, x.position_now().distance_to(car.ball.global_position), police.chasing, started])])

	# A wrecked police car is out of it, and backup turns up.
	police.clear()
	police._calm = 0.0
	car.respawn()
	traffic.reset_around()
	await _speed_past()
	if police.chasing:
		police.active[0].car.take_damage(1.0)
		_check(police._chasers() == 0, "a wrecked police car is still chasing")
		police._send_backup()
		_check(police._chasers() == 1 and police.active[-1].position_now().distance_to(car.ball.global_position) > 80.0, "no backup, or it appeared on top of us")
		# And being wrecked ourselves ends it.
		ended.clear()
		car.take_damage(1.0)
		await get_tree().create_timer(0.3).timeout
		_check(ended == ["wrecked"], "being wrecked didn't end the chase")

	# None in a police car, on a circuit, or when they're turned off.
	select_car(_car_named("Cruiser"))
	traffic.reset_around()
	_check(traffic.patrols == 0 and not police.on_duty(), "police after a police car")
	select_car(0)
	_check(traffic.patrols == 2, "police didn't come back with a normal car")
	circuit.start(0)
	_check(traffic.patrols == 0 and police.active.is_empty(), "police on a circuit")
	circuit.stop()
	_check(traffic.patrols == 2, "police didn't come back after a circuit")
	police.set_density(0.0)
	traffic.density = 0.0
	traffic.reset_around()
	_check(traffic.cars.is_empty() and traffic.cops.is_empty(), "police still about when turned off")
	police.chase_ended.disconnect(on_end)
	police.chase_started.disconnect(on_start)
	car.respawn()
	_log("police checked")


func _a_patrol() -> Traffic.TrafficCar:
	var best: Traffic.TrafficCar = null
	for c: Traffic.TrafficCar in traffic.cars:
		# (Jumping further than 200 m would send all the traffic home.)
		if c.kind == Traffic.POLICE and not c.knocked and not c.turning and c.span.y - c.s > 30.0 and c.s > 14.0 \
				and c.pos.distance_to(traffic._area_centre) < 180.0:
			if best == null or c.span.y - c.s > best.span.y - best.s:
				best = c
	return best


## Drives past a patrol car at 75 mph. True if that started a chase.
func _speed_past() -> bool:
	for go in 24:
		var patrol := _a_patrol()
		if go % 3 == 2:
			traffic.reset_around()  # both of them are in awkward spots: send for two more
			await get_tree().create_timer(0.5).timeout
			patrol = _a_patrol()
		if patrol == null:
			await get_tree().create_timer(1.5).timeout
			continue
		var f := patrol.fwd
		var r := Vector3(-f.z, 0.0, f.x)
		car._teleport(car._surface_below(patrol.pos - f * 14.0 - r * 3.4 + Vector3.UP * 1.5), atan2(-f.x, -f.z))
		car.ball.linear_velocity = f * 33.0
		car._last_vel = car.ball.linear_velocity
		Input.action_press("accelerate")
		for k in 60:
			await get_tree().physics_frame
			if police.chasing:
				break
		Input.action_release("accelerate")
		if police.chasing:
			return true
		await get_tree().create_timer(0.5).timeout
	return false


## Not part of the full run: an AI in your seat drives race routes with the police after
## it, to see how a chase goes. --level=1..3 police setting, --bot=N top speed (m/s),
## --race=N route.
func _chase_test() -> void:
	var level := 2
	var race := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			level = int(a.get_slice("=", 1))
		elif a.begins_with("--race="):
			race = int(a.get_slice("=", 1))
		elif a.begins_with("--car="):
			select_car(int(a.get_slice("=", 1)))
	versus.opponents = 1
	versus.start(race)
	await get_tree().create_timer(4.2).timeout
	versus.racers[0].car.take_damage(5.0)
	traffic.density = 1.0
	traffic.reset_around()
	police.set_density(FrontEnd.DENSITIES[level][1])
	var bot := _autopilot(0)
	bot.top_cap = 30.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bot="):
			bot.top_cap = float(a.get_slice("=", 1))
	bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
	var log_end := func(how: String): print("    %.0f s: chase over (%s)" % [versus.elapsed, how])
	var log_start := func(why: String): print("    %.0f s: %s" % [versus.elapsed, why])
	police.chase_ended.connect(log_end)
	police.chase_started.connect(log_start)
	await get_tree().physics_frame
	var spot := police._hidden_spot()
	police._enlist(spot[0], spot[1], Vector3.ZERO)
	police._start_chase("CHASE!")
	var t := 0.0
	var chased := 0.0
	var close := 0.0
	var most := 0
	var hits := 0
	var hurt := 0.0
	var seen_hits := {}
	var cost := 0.0
	var worst := 0.0
	while versus.running and t < 240.0:
		await get_tree().physics_frame
		t += 1.0 / 60.0
		if police.chasing:
			chased += 1.0 / 60.0
		var ms := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		cost += ms
		worst = maxf(worst, ms)
		most = maxi(most, police._chasers())
		var near := INF
		for c in police.active:
			near = minf(near, c.position_now().distance_to(car.ball.global_position))
			if c.hits > int(seen_hits.get(c, 0)):
				hits += 1
			seen_hits[c] = c.hits
		if near < 30.0:
			close += 1.0 / 60.0
		if int(t * 60.0) % 300 == 0:
			print("      %3.0f s  you %3.0f mph, damage %.2f | %s" % [t, car.speed * MPH, car.damage, ", ".join(police.active.map(
					func(c: Cop): return "%s %.0f m %.0f mph%s dmg %.2f res %d back %d" % [["idle", "chase", "leave"][c.state], c.position_now().distance_to(car.ball.global_position),
					c.car.speed * MPH, " sees" if c.sees else "", c.car.damage, c.rescues, c.backups]))])
	print("  %s: %s after %.0f s; chased %.0f s, police within 30 m for %.0f s, up to %d cars, %d hits, damage %.2f, %d chases, %d relocations" % [
		versus.race["name"], "WRECKED" if versus.wrecked_out else ("finished" if versus.player_finished else "still going"), t, chased, close, most, hits,
		car.damage, police.chases, police.relocations])
	print("    physics %.2f ms a tick on average, %.1f at worst" % [cost / maxf(t * 60.0, 1.0), worst])
	_end_autopilot(bot)
	_resume()
	versus.stop()


func _points_of(bot: Racer) -> Array:
	var out: Array = []
	for i in bot.points.size():
		var p := bot.points[i]
		out.append([p.x, p.y, p.z, bot.room_left[i], bot.room_right[i]])
	return out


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
		elif a.begins_with("--versus=") or a.begins_with("--circuit="):
			var mode: Versus = circuit if a.begins_with("--circuit=") else versus
			var v := a.get_slice("=", 1).split(",")
			get_viewport().disable_3d = true  # skip drawing until we get there
			for b in OS.get_cmdline_user_args():
				if b.begins_with("--opponents="):
					mode.opponents = int(b.get_slice("=", 1))
			mode.start(int(v[0]))
			traffic.reset_around()
			people.reset_around()
			await get_tree().create_timer(3.9).timeout
			var bot := _autopilot()
			bot.top_cap = 24.0
			bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
			await get_tree().create_timer(float(v[1]) if v.size() > 1 else 4.0).timeout
			hud.hide_help()
			hud.toast("")
			if "--results" in OS.get_cmdline_user_args():
				mode._end(true)
				await get_tree().create_timer(2.6).timeout
			get_viewport().disable_3d = false
			await get_tree().process_frame
			await get_tree().process_frame
			if "--perf" not in OS.get_cmdline_user_args():
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(path)
				print("saved ", path)
				get_tree().quit()
				return
			drive = 0.0
		elif a.begins_with("--play="):
			await _picture_job(a.get_slice("=", 1).split(","), path)
			get_tree().quit()
			return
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
	var shots := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cam="):
			# --cam=X,Y,Z,LX,LY,LZ: put the camera here, looking at that point.
			var v := a.get_slice("=", 1).split_floats(",")
			cam.set_physics_process(false)
			cam.global_position = Vector3(v[0], v[1], v[2])
			cam.look_at(Vector3(v[3], v[4], v[5]), Vector3.UP)
			cam.fov = 60.0
			await get_tree().create_timer(0.3).timeout
			shots += 1
			if shots > 1 or Array(OS.get_cmdline_user_args()).filter(func(b: String): return b.begins_with("--cam=")).size() > 1:
				# Several --cam= views: saved one by one as NAME_1.png, NAME_2.png...
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(path.replace(".png", "_%d.png" % shots))
				print("saved ", path.replace(".png", "_%d.png" % shots))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--damage="):  # knocked about this much (0..1)
			for wait in 200:  # let it roll to a stop
				await get_tree().physics_frame
				if absf(car.speed) < 0.2:
					break
			if "--front" in OS.get_cmdline_user_args():  # seen from its front corner
				cam.set_physics_process(false)
				cam.global_position = car.model.global_position + car.forward() * 4.4 + car.right() * 2.6 + Vector3.UP * 1.9
				cam.look_at(car.model.global_position + Vector3.UP * 0.7, Vector3.UP)
			var want := float(a.get_slice("=", 1))
			var knocks := [Vector3(0.3, 0, 1), Vector3(-1, 0, 0.5), Vector3(-0.2, 0, -1), Vector3(1, 0, 0.1), Vector3(-0.4, 0, 1)]
			for i in roundi(want * 5.0):
				car._looks.strike(car.model.global_basis * (knocks[i % 5] as Vector3).normalized(), 17.0)
				for wait in 60:
					await get_tree().physics_frame
					if car._looks._task < 0 and wait > 20:
						break
			car.restore_after = 60.0
			car.take_damage(want)
			await get_tree().create_timer(2.0).timeout
		elif a.begins_with("--smash="):  # just after hitting one of this kind (0 newspaper box ... 6 lamp)
			var run := _run_at(int(a.get_slice("=", 1)), props._first_lamp if a.ends_with("6") else 0, 9.0)
			var t: Vector3 = run[2]
			car._teleport(car._surface_below(run[1] + Vector3.UP), atan2(-t.x, -t.z))
			await get_tree().physics_frame
			car.ball.linear_velocity = t * 17.0
			for f in 50:
				await get_tree().physics_frame
		elif a.begins_with("--chase="):  # this many police cars right behind
			police.set_density(1.4)
			var f: Vector3 = car.forward()
			var r: Vector3 = car.right()
			for i in int(a.get_slice("=", 1)):
				police._enlist(car.model.global_position - f * (-9.0 + 7.5 * i) + r * [2.4, -2.6, 1.6, -1.0][i], car.heading, Vector3.ZERO)
			police._start_chase("SPEEDING!")
			await get_tree().create_timer(0.7).timeout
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
			SaveData.set_setting("unlock_all_cars", not "--locked" in OS.get_cmdline_user_args())
			for b in OS.get_cmdline_user_args():
				if b.begins_with("--car="):
					SaveData.set_setting("car_name", CARS[int(b.get_slice("=", 1))].display_name)
			SaveData.unlock(3, "checkpoint")
			SaveData.unlock(3, "circuit")
			for b in OS.get_cmdline_user_args():
				if b.begins_with("--found="):  # --found=all or --found=halo,sovrana
					for it: Array in Secrets.all():
						if b == "--found=all" or it[0] in b.get_slice("=", 1).split(","):
							Secrets.find(it[0])
				if b.begins_with("--wear="):  # --wear=PAINT,WHEELS on whichever car it is
					var worn := b.get_slice("=", 1).split(",")
					var who := String(SaveData.setting("car_name", "Cascade"))
					for i in Secrets.paints().size():
						if Secrets.paints()[i][2] == worn[0]:
							SaveData.set_setting("paints", {who: FrontEnd.PAINTS.size() + i})
					SaveData.set_setting("rims", {who: worn[1]})
					front_end._paint = SaveData.setting("paints", {})
					front_end._rims = SaveData.setting("rims", {})
			car.rim_style = front_end.rims_for(CARS[FrontEnd.saved_car(CARS)])
			car.paint_override = front_end.paint_for(CARS[FrontEnd.saved_car(CARS)])
			var drop := -1
			for b in OS.get_cmdline_user_args():
				if b.begins_with("--open-list="):
					drop = int(b.get_slice("=", 1))
			SaveData.set_setting("mode", "circuit" if "--circuit-menu" in OS.get_cmdline_user_args() else ("checkpoint" if "--versus-menu" in OS.get_cmdline_user_args() else "blitz"))
			for b in OS.get_cmdline_user_args():
				if b.begins_with("--kind="):  # which races (or jobs) the Races and Records panels show
					front_end.mode = b.get_slice("=", 1)
					SaveData.set_setting("race_kind", front_end.mode)
					SaveData.set_setting("mode", front_end.mode)
					SaveData.unlock(4, front_end.mode)
					front_end._record_tab = front_end.mode
			var which := a.get_slice("=", 1)
			if which == "pause":
				get_tree().paused = true
				menu.open_pause(blitz.in_race())
				await get_tree().create_timer(0.4).timeout
			elif which == "newcar":  # what you see after earning --car=N
				get_tree().paused = true
				menu._new_car(CARS[FrontEnd.saved_car(CARS)], func() -> void: pass)
				await get_tree().create_timer(1.0).timeout
			else:
				open_front_end(which, "--opening" in OS.get_cmdline_user_args())
				for b in OS.get_cmdline_user_args():
					if b.begins_with("--roof="):  # --roof=X,Z,DEGREES: the car there
						var v := b.get_slice("=", 1).split_floats(",")
						roof._driven = true
						roof._moved = 1.0
						roof._put(Vector3(v[0], 0, v[1]), deg_to_rad(v[2]))
				await get_tree().create_timer(2.2).timeout
				if drop >= 0:  # --open-list=N: with the Nth selector's list open
					(front_end._layer.find_children("*", "MenuSelector", true, false)[drop] as MenuSelector).open_list()
					await get_tree().create_timer(0.3).timeout
	if "--hidden-row" in OS.get_cmdline_user_args():
		_hidden_row()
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
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--look-at="):  # a traffic car of this kind (traffic.gd KINDS), up close
			var kind := int(a.get_slice("=", 1).get_slice(",", 0))
			var side := -1.0 if a.ends_with(",back") else 1.0
			var found: Traffic.TrafficCar = null
			for c: Traffic.TrafficCar in traffic.cars:
				if c.kind == kind and (found == null or c.pos.distance_to(car.ball.global_position) < found.pos.distance_to(car.ball.global_position)):
					found = c
			if found:
				cam.set_physics_process(false)
				cam.fov = 50.0
				for i in 6:  # ride along while it's drawn there
					var f := -found.xf.basis.z * side
					cam.global_position = found.xf.origin + f * 5.6 + f.cross(Vector3.UP) * 3.4 + Vector3.UP * 1.7
					cam.look_at(found.xf.origin + Vector3.UP * 0.6)
					cam.reset_physics_interpolation()
					await get_tree().physics_frame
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


# --- Collisions and pace ----------------------------------------------------------------

## How crashes feel, measured on an empty floor high above the city: scrapes cost a little,
## head-ons stop you without a bounce, a nudge from behind doesn't spin you, a swipe at
## someone's back corner spins them.
func _collision_test() -> void:
	select_car(0)
	var floor_ := _slab(Vector3(1600, 1, 1600), Vector3(0, 299.5, 0))
	var wall := _slab(Vector3(1400, 9, 0.6), Vector3(0, 304, 0))
	var kept := {}
	var turned := {}
	for deg: float in [5.0, 10.0, 20.0, 30.0, 45.0, 90.0]:
		var a := deg_to_rad(deg)
		var way := Vector3(cos(a), 0, -sin(a))
		var gap := 0.3 + 1.2 + 2.6 * sin(a)
		car._teleport(Vector3(-300.0, 300.0, gap), atan2(-way.x, -way.z))
		await get_tree().physics_frame
		car.ball.linear_velocity = way * 27.0
		Input.action_press("accelerate")
		var back := 0.0
		var one := 0.0
		var half := 0.0
		var off := 0.0
		for f in 90:
			await get_tree().physics_frame
			var v: Vector3 = car.ball.linear_velocity
			if f > 2:
				back = maxf(back, v.z)
			if f == 29:
				half = v.length()
			if f == 59:
				one = v.length()
			off = maxf(off, car.ball.global_position.z)
		Input.action_release("accelerate")
		kept[deg] = half
		print("  wall at %2.0f deg, 60 mph: %2.0f mph after half a second, %2.0f after one; away from it at up to %.0f mph; %.1f m off it" % [
			deg, half * MPH, one * MPH, back * MPH, car.ball.global_position.z - 0.3])
		_check(car.ball.global_position.z > 0.5, "went through a wall")
	for off: float in [0.0, 0.6, 1.0, 1.4]:
		for faster: float in [5.0, 10.0]:
			versus.opponents = 1
			versus.start(0)
			versus._run += 1
			await get_tree().physics_frame
			var foe: Node3D = versus.racers[0].car
			foe.driver = null
			foe.controls_enabled = true
			car.controls_enabled = true
			car._teleport(Vector3(-200, 300, 100), -PI * 0.5)
			foe._teleport(Vector3(-206.0, 300, 100 + off), -PI * 0.5)
			await get_tree().physics_frame
			car.ball.linear_velocity = Vector3(27, 0, 0)
			foe.ball.linear_velocity = Vector3(27 + faster, 0, 0)
			var h0: float = car.heading
			Input.action_press("accelerate")
			var turn := 0.0
			var side := 0.0
			for f in 90:
				await get_tree().physics_frame
				turn = maxf(turn, absf(angle_difference(h0, car.heading)))
				side = maxf(side, absf(car.ball.global_position.z - 100.0))
			Input.action_release("accelerate")
			turned[[off, faster]] = rad_to_deg(turn)
			print("  hit from behind, %2.0f mph faster, %.1f m off centre: turned %2.0f deg, %.1f m sideways" % [faster * MPH, off, rad_to_deg(turn), side])
			versus.stop()
	for into: float in [3.0, 6.0]:
		versus.opponents = 1
		versus.start(0)
		versus._run += 1
		await get_tree().physics_frame
		var foe: Node3D = versus.racers[0].car
		foe.driver = null
		foe.controls_enabled = true
		car.controls_enabled = true
		foe._teleport(Vector3(-200, 300, 100), -PI * 0.5)
		var turn_in := asin(into / 29.0)
		car._teleport(Vector3(-203.4, 300, 102.9), -PI * 0.5 + turn_in)
		await get_tree().physics_frame
		foe.ball.linear_velocity = Vector3(27, 0, 0)
		car.ball.linear_velocity = car.forward() * 29.0
		var h0: float = foe.heading
		var turn := 0.0
		for f in 90:
			await get_tree().physics_frame
			turn = maxf(turn, absf(angle_difference(h0, foe.heading)))
		print("  you swipe a rival's back corner at %2.0f mph: it turns %2.0f deg" % [into * MPH, rad_to_deg(turn)])
		versus.stop()
		_check(kept[5.0] > 21.0 and kept[20.0] > 11.0, "a scrape still stops the car")
		_check(kept[90.0] < 6.0, "a head-on doesn't stop the car")
	wall.queue_free()
	floor_.queue_free()
	car.respawn()


func _slab(size: Vector3, at: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var s := BoxShape3D.new()
	s.size = size
	cs.shape = s
	b.add_child(cs)
	add_child(b)
	b.global_position = at
	return b


## Not in the full run: one race, to tune the opponents by. --race=N --level=N --car=N,
## --checkpoint for a Checkpoint race, and to try numbers out: --slip= --late= --top=
## --behind= --ahead=.
func _pace_test() -> void:
	var mode: Versus = circuit
	var ri := 0
	var seat := _car_named("Fiamma")
	circuit.level = 2
	versus.level = 2
	for a in OS.get_cmdline_user_args():
		if a == "--checkpoint":
			mode = versus
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		match a.get_slice("=", 0):
			"--race": ri = int(v)
			"--weather": weather.apply(int(v))
			"--level": mode.level = int(v)
			"--car": seat = int(v)
			"--slip", "--late", "--top", "--behind", "--ahead", "--even": mode.tweak[a.get_slice("=", 0).trim_prefix("--")] = float(v)
	select_car(seat)
	mode.opponents = 5
	mode.start(ri)
	if mode == versus:
		traffic.density = 1.0
		traffic.reset_around()
	await get_tree().create_timer(4.1).timeout
	var bot := _autopilot(1)
	# --you=N: how good a driver is in your seat (its cornering slip; about 3.6 is good).
	bot.top_cap = 200.0 if mode == circuit else 50.0
	bot.slip = 3.0
	bot.late = 0.65
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--you="):
			bot.slip = float(a.get_slice("=", 1))
	bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
	car.armour = 0.0
	var walls := {}
	var peak := {}
	for x in mode.racers:
		walls[x] = 0.0
		peak[x] = 0.0
	var t := 0.0
	var limit := float(mode.race["route_m"]) / 8.0 + 60.0
	while t < limit and mode._finishers() + _wrecks(mode) < 6:
		await get_tree().physics_frame
		t += 1.0 / 60.0
		for x in mode.racers:
			if x.car.scraping > 3.0 and not x.finished:
				walls[x] += 1.0 / 60.0
			peak[x] = maxf(peak[x], x.car.speed)
		if get_tree().paused:
			_resume()
	print("PACE %s %s %s %s (you: %s %s, %s): %s" % [mode.race["name"], Versus.SKILLS[mode.level]["name"], weather.now()["name"], mode.tweak, Versus.ordinal(mode.player_place), car.stats.display_name,
			Menu.clock(mode.elapsed) if mode.player_finished else "not done", ", ".join(mode.racers.map(func(x: Racer) -> String:
				return "%s %s %.0f mph wall %.1fs dmg %.2f%s" % [x.car.stats.display_name, Menu.clock(x.finish_time) if x.finished else "DNF", peak[x] * MPH,
						walls[x], x.car.damage, " stuck %d/%d" % [x.backups, x.rescues] if x.backups + x.rescues > 0 else ""]))])
	mode.tweak = {}
	_end_autopilot(bot)
	_resume()
	mode.stop()
	weather.apply(0)


# --- Street props and weather -----------------------------------------------------------------

## A standing prop of this kind with a clear run-up along its kerb: [index, start, direction].
func _run_at(kind: int, from := 0, back := 14.0) -> Array:
	var space := get_world_3d().direct_space_state
	for i in range(from, props._kind.size()):
		if props._kind[i] != kind or props._down[i] or props._at[i].y > 0.2:
			continue
		var at := props._at[i]
		var here := traffic.net.locate(at, 20.0)
		if here.is_empty():
			continue
		var t := traffic.net.tangent_at(here[0], here[1], 1)
		var start := at - t * back
		var q := PhysicsRayQueryParameters3D.create(start - t * 3.0 + Vector3.UP, at + t * 12.0 + Vector3.UP, 1 | 4)
		if not space.intersect_ray(q).is_empty() or not _clear_box(start + Vector3.UP * 0.9, Vector3(2.4, 1.2, 5.0)):
			continue
		return [i, start, t]
	return []


## Props stand clear of roads and walls; every kind goes flying when hit, costs a little
## speed and no damage, and comes back; bumping one at walking pace just stops you.
func _prop_test() -> void:
	var space := get_world_3d().direct_space_state
	var ball := SphereShape3D.new()
	ball.radius = 0.2
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = ball
	q.collision_mask = 1 | 4
	var stuck := 0
	var in_road := 0
	for i in props._first_lamp:
		q.transform = Transform3D(Basis(), props._at[i] + Vector3.UP * 0.8)
		var hit := space.intersect_shape(q, 1)
		if not hit.is_empty():
			stuck += 1
			print("    inside %s: %s at %.1f, %.1f" % [hit[0]["collider"].name, StreetProps.KINDS[props._kind[i]]["name"], props._at[i].x, props._at[i].z])
		for e: int in traffic.net.edges_near(props._at[i], 40.0):
			var pts := traffic.net.e_pts[e]
			for k in pts.size() - 1:
				var c := Geometry3D.get_closest_point_to_segment(props._at[i], pts[k], pts[k + 1])
				if absf(c.y - props._at[i].y) < 2.0 and Vector2(c.x - props._at[i].x, c.z - props._at[i].z).length() < traffic.net.e_width[e] * 0.5 + 0.1:
					in_road += 1
	print("  props: %d standing, %d inside something solid, %d in a road" % [props._first_lamp, stuck, in_road])
	_check(stuck == 0, "%d props are inside walls or trees" % stuck)
	_check(in_road == 0, "%d props stand in a road" % in_road)
	select_car(0)
	traffic.density = 0.0
	traffic.reset_around()
	props.reset()
	for kind in StreetProps.KINDS.size():
		var name: String = StreetProps.KINDS[kind]["name"]
		var run := _run_at(kind, props._first_lamp if kind == StreetProps.LAMP else 0)
		_check(not run.is_empty(), "no %s to drive at" % name)
		if run.is_empty():
			continue
		var i: int = run[0]
		var t: Vector3 = run[2]
		car.repair()
		car._teleport(car._surface_below(run[1] + Vector3.UP), atan2(-t.x, -t.z))
		await get_tree().physics_frame
		await get_tree().physics_frame
		car.ball.linear_velocity = t * 20.0
		car._last_vel = car.ball.linear_velocity
		var before := props.knocked
		var was := 20.0
		var lost := 0.0
		for f in 60:
			await get_tree().physics_frame
			var v: float = car.ball.linear_velocity.length()
			if props._down[i] and lost == 0.0:
				lost = was - v
			was = v
		var loose := props._bodies.filter(func(b: RigidBody3D) -> bool: return b.visible and b.global_position.distance_to(props._at[i]) > 1.0).size()
		print("  %s: knocked %s, cost %.1f mph, %d loose, damage %.2f" % [name, props._down[i] == 1, lost * MPH, loose, car.damage])
		_check(props._down[i] == 1 and props.knocked > before, "driving into a %s did nothing" % name)
		_check(car.damage == 0.0, "a %s damaged the car (%.2f)" % [name, car.damage])
		_check(loose > 0, "the %s didn't fly" % name)
		_check(lost < 2.6, "a %s cost %.1f m/s" % [name, lost])
		if kind == StreetProps.LAMP:
			var mm: MultiMesh = city._lamp_mm[i - props._first_lamp]
			_check(city._lamp_slot[i - props._first_lamp] >= mm.visible_instance_count, "a knocked-over lamp is still drawn")
	# Walking pace: a lamp holds.
	props.reset()
	var run := _run_at(StreetProps.LAMP, props._first_lamp, 5.0)
	var t: Vector3 = run[2]
	car._teleport(car._surface_below(run[1] + Vector3.UP), atan2(-t.x, -t.z))
	await get_tree().physics_frame
	for f in 150:
		car.ball.linear_velocity = t * minf(maxf(car.ball.linear_velocity.dot(t), 0.0) + 0.2, 2.5)
		await get_tree().physics_frame
	_check(props._down[run[0]] == 0, "a lamp fell over at walking pace")
	_check((car.ball.global_position - props._at[run[0]]).dot(t) < 0.0, "drove through a standing lamp")
	# Everything back, and the lamps' bookkeeping still right after a lot of shuffling.
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var places := {}
	for i in 60:
		places[i] = city._lamp_mm[i].get_instance_transform(city._lamp_slot[i]).origin
	for k in 400:
		city.show_lamp(rng.randi() % 60, rng.randf() < 0.5)
	for i in 60:
		city.show_lamp(i, true)
	var moved := 0
	for i in 60:
		var mm: MultiMesh = city._lamp_mm[i]
		if mm.get_instance_transform(city._lamp_slot[i]).origin.distance_to(places[i]) > 0.01 or city._lamp_slot[i] >= mm.visible_instance_count:
			moved += 1
	_check(moved == 0, "%d lamps are lost after being knocked down and put back" % moved)
	props.reset()
	_check(props._down.count(1) == 0, "props still down after a reset")
	_check(sfx._clanks.size() == StreetProps.KINDS.size(), "the knock sounds weren't ready")
	var slowest := 0
	for k in StreetProps.KINDS.size():
		var run2 := _run_at(k, props._first_lamp if k == StreetProps.LAMP else 0)
		var t0 := Time.get_ticks_usec()
		props._hit(run2[0], car, run2[2] * 20.0, 20.0, run2[2])
		slowest = maxi(slowest, Time.get_ticks_usec() - t0)
	print("  slowest knock: %.2f ms" % (slowest / 1000.0))
	_check(slowest < 4000, "knocking something over stalls the game for %.1f ms" % (slowest / 1000.0))
	props.reset()
	# A circuit's barriers clear what they touch, and it's all back afterwards.
	circuit.start(0)
	await get_tree().physics_frame
	var cleared := props._cleared.size()
	_check(cleared > 0 and props._down.count(1) == cleared, "a circuit left props in its barriers (%d cleared)" % cleared)
	circuit.stop()
	_check(props._down.count(1) == 0, "props missing after a circuit")
	print("  %d props cleared for %s" % [cleared, circuit.races[0]["name"]])
	car.repair()
	car.respawn()
	_log("street props checked")


## Sunny changes nothing; rain and snow lengthen braking and widen corners, in that order;
## the city gets wet or white and dries again; and the menu's choice reaches the game.
func _weather_test() -> void:
	select_car(_car_named("Fiamma"))
	traffic.density = 0.0
	traffic.reset_around()
	_check(Weather.STATES[0]["grip"] == 1.0 and Weather.STATES[0]["brake"] == 1.0 and Weather.STATES[0]["power"] == 1.0
			and Weather.STATES[1]["grip"] == 1.0 and Weather.STATES[1]["brake"] == 1.0 and Weather.STATES[1]["power"] == 1.0, "dry weather changes how cars drive")
	var stops: Array[float] = []
	var turns: Array[float] = []
	var floor_ := _slab(Vector3(800, 1, 800), Vector3(0, 299.5, 0))
	var spot := Vector3(0, 300, 0)
	for w in Weather.STATES.size():
		weather.apply(w)
		_check(Weather.now()["name"] == Weather.STATES[w]["name"], "weather %d didn't take" % w)
		car._teleport(spot, 0.0)
		for f in 5:
			await get_tree().physics_frame
		car.ball.linear_velocity = car.forward() * 22.0
		car._last_vel = car.ball.linear_velocity
		Input.action_press("brake")
		var start: Vector3 = car.ball.global_position
		for f in 400:
			await get_tree().physics_frame
			if car.ball.linear_velocity.length() < 0.6:
				break
		Input.action_release("brake")
		stops.append(start.distance_to(car.ball.global_position))
		car._teleport(spot, 0.0)
		for f in 5:
			await get_tree().physics_frame
		car.ball.linear_velocity = car.forward() * 20.0
		car._last_vel = car.ball.linear_velocity
		Input.action_press("steer_left")
		start = car.ball.global_position
		for f in 45:
			await get_tree().physics_frame
		var moved: Vector3 = car.ball.global_position - start
		turns.append(absf(moved.x))
		Input.action_release("steer_left")
	print("  braking from 49 mph: %s m;  sideways after 0.75 s of full lock: %s m" % [stops.map(func(x: float) -> String: return "%.1f" % x), turns.map(func(x: float) -> String: return "%.1f" % x)])
	_check(absf(stops[0] - stops[1]) < 0.5, "cloudy brakes differently from sunny")
	_check(stops[2] > stops[0] * 1.1 and stops[3] > stops[2] * 1.1, "rain and snow don't lengthen braking: %s" % [stops])
	_check(turns[2] < turns[0] * 0.97 and turns[3] < turns[2] * 0.97, "rain and snow don't widen corners: %s" % [turns])
	_on_go({"weather": 3, "time": time_of_day.index, "mode": "cruise", "car": 0, "paint": Color(0, 0, 0, 0), "start": 0})
	await get_tree().physics_frame
	_check(Weather.index == 3, "the menu's weather didn't reach the game")
	floor_.queue_free()
	weather.apply(0)
	_check(Weather.grip == 1.0, "it's still slippery after the snow")
	car.respawn()
	_log("weather checked")


## Cars are earned: locked ones can't be picked, each opens when its rule is met and is shown
## off, old results don't count, and Options can open the lot.
func _garage_test() -> void:
	var keep := SaveData.path
	SaveData.path = "user://garage_test.cfg"
	SaveData.reset()
	var shut := func() -> Array:
		return Array(LINE_UP).filter(func(c: CarStats) -> bool: return not Garage.is_open(c)).map(func(c: CarStats) -> String: return c.display_name)
	_check(shut.call() == ["Tantalus", "Blackcomb", "Galvani", "Fiamma", "Velox"], "wrong cars locked at the start: %s" % [shut.call()])
	SaveData.record_place("old_race", 1)
	SaveData.record_time("old_race", 60.0)
	_check((shut.call() as Array).size() == 5, "results from before the garage opened a car")
	var names := func(list: Array) -> Array: return list.map(func(c: CarStats) -> String: return c.display_name)
	var all := Array(CARS)
	_check(Garage.record("a", 0, all).is_empty() and Garage.record("a", 0, all).is_empty(), "the same race counted twice")
	_check(Garage.record("b", 4, all).is_empty(), "fourth place counted")
	_check(names.call(Garage.record("b", 3, all)) == ["Tantalus"], "two top threes didn't open the Tantalus")
	Garage.record("c", 1, all)
	_check(names.call(Garage.record("d", 1, all)) == ["Blackcomb"], "four top threes didn't open the Blackcomb")
	_check(names.call(Garage.record("b", 1, all)) == ["Galvani"], "three wins didn't open the Galvani")
	Garage.record("e", 2, all)
	_check(names.call(Garage.record("f", 2, all)) == ["Fiamma"], "six top threes didn't open the Fiamma")
	Garage.record("e", 1, all)
	Garage.record("f", 1, all)
	_check(names.call(Garage.record("g", 1, all)) == ["Velox"] and shut.call() == [], "six wins didn't open the Velox")
	SaveData.reset()
	# The menu, the Tab key and a saved choice all respect it.
	SaveData.set_setting("car_name", "Velox")
	_check(FrontEnd.saved_car(CARS) == 0, "the menu starts on a locked car")
	get_tree().paused = false
	menu.close()
	select_car(_car_named("Metro Bus"))
	var tab := InputEventAction.new()
	tab.action = "next_car"
	tab.pressed = true
	_unhandled_input(tab)
	_check(car.stats.display_name == "Cascade", "Tab went from the last open car to the %s" % car.stats.display_name)
	SaveData.set_setting("unlock_all_cars", true)
	_check(shut.call() == [], "Unlock all cars didn't")
	SaveData.reset()
	var first_race := (blitz.races[0] as Dictionary).duplicate()
	first_race["index"] = 0
	menu.open_results({"race": first_race, "success": true, "seconds": 60.0, "best": 60.0, "record": true, "new_cars": [CARS[_car_named("Galvani")]]})
	await get_tree().process_frame
	_check(menu._title.text.to_lower().begins_with("new car"), "a new car isn't shown off")
	var go_on: Array = menu._panel.get_children().filter(func(n: Node) -> bool: return n is Button and not n.is_queued_for_deletion())
	(go_on[0] as Button).pressed.emit()
	await get_tree().process_frame
	_check(menu._title.text.to_lower().begins_with("finished"), "the results didn't follow")
	menu.close()
	SaveData.reset()
	SaveData.path = keep
	select_car(0)
	_log("garage checked")


## Every car has its engine's loops, the gears behave, only two loops are heard at a time,
## the music changes between menus and driving, and N skips.
func _sound_test() -> void:
	for c in CARS:
		var d := EngineVoice.info(c.engine_sound)
		_check((d["speeds"] as Array).size() == 5 and EngineVoice._info.has(c.engine_sound), "%s has no engine sound" % c.display_name)
		_check(d.get("electric", false) == (c.gears == 1), "%s: one gear should mean electric" % c.display_name)
		for i in 5:
			for on: bool in [true, false]:
				var w := EngineVoice.loop(c.engine_sound, i, on) as AudioStreamWAV
				_check(w != null and w.loop_mode == AudioStreamWAV.LOOP_FORWARD and w.get_length() > 1.0, "%s loop %d doesn't loop" % [c.display_name, i])
	for n: int in [1, 5, 8]:
		var g := Gearbox.new()
		var top := 0
		var ups := 0
		for f in 1200:
			g.update(1.0 / 60.0, f / 1200.0, 1.0, n)
			top = maxi(top, g.gear)
			ups += 1 if g.went_up else 0
			_check(g.revs <= 1.04, "revs past the red line")
		_check(top == n - 1 and ups == n - 1, "%d gears: reached gear %d in %d shifts" % [n, top + 1, ups])
		var hunting := 0
		for f in 300:  # holding a steady speed
			g.update(1.0 / 60.0, 0.5, 0.6, n)
			if f > 120 and g.shifting > 0.0:
				hunting += 1
		_check(hunting == 0, "%d gears: keeps changing gear at a steady speed" % n)
		for f in 1200:
			g.update(1.0 / 60.0, 1.0 - f / 1200.0, 0.0, n)
		_check(g.gear == 0, "%d gears: stopped in gear %d" % [n, g.gear + 1])
	for i in CARS.size():
		select_car(i)
		await get_tree().process_frame
		await get_tree().process_frame
		var heard: int = (engine._on + engine._off).filter(func(p: AudioStreamPlayer) -> bool: return p.volume_db > -70.0).size()
		_check(heard <= 4, "%s: %d engine loops at once" % [CARS[i].display_name, heard])
		_check(engine._on.all(func(p: AudioStreamPlayer) -> bool: return p.playing), "%s: an engine loop stopped" % CARS[i].display_name)
	select_car(0)
	music.menus()
	_check(music.current == Music.MENU, "no music in the menus")
	music.drive()
	var first := music.current
	_check(first in Music.DRIVING, "no driving music")
	music.drive()
	_check(music.current == first, "the song changed though we were already driving")
	var seen := {}
	for i in Music.DRIVING.size():
		var was := music.current
		music.skip()
		_check(music.current != was, "skipping played the same song again")
		seen[music.current] = true
		_check((music._players[music._use].stream as AudioStreamOggVorbis).loop, "%s doesn't loop" % music.current)
	_log("sound checked")


## Tool, not a check: records what each car sounds like: idle, flat out through the gears, lift,
## slide. Always run it in movie mode, `godot --path . --write-movie /tmp/x.avi --fixed-fps 60 --
## --autotest --only=listen [--car=N] [--out=folder]`: there the sound is mixed frame by frame, as
## on real speakers. Headless mixes it ten times a second, which turns every rise into a staircase
## of separate notes that the game doesn't have.
func _listen_test() -> void:
	if not "--only=listen" in OS.get_cmdline_user_args():
		return
	var out := "/tmp/listen"
	var only := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
		elif a.begins_with("--car="):
			only = int(a.get_slice("=", 1))
	if not OS.has_feature("movie"):
		push_warning("listen: use --write-movie, or rising sounds come out as steps")
	get_viewport().disable_3d = true
	DirAccess.make_dir_recursive_absolute(out)
	var rec := AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, rec)
	Settings.set_volume("Music", 0.0)
	var floor_ := _slab(Vector3(6000, 1, 6000), Vector3(0, 299.5, 0))
	traffic.density = 0.0
	traffic.reset_around()
	for i in CARS.size():
		if only >= 0 and i != only:
			continue
		select_car(i)
		car._teleport(Vector3(0, 300, 0), 0.0)
		await get_tree().create_timer(0.6).timeout
		rec.set_recording_active(true)
		await get_tree().create_timer(1.0).timeout
		Input.action_press("accelerate")
		await get_tree().create_timer(9.0).timeout
		Input.action_release("accelerate")
		await get_tree().create_timer(1.6).timeout
		Input.action_press("steer_left")
		Input.action_press("handbrake")
		await get_tree().create_timer(1.4).timeout
		Input.action_release("steer_left")
		Input.action_release("handbrake")
		rec.set_recording_active(false)
		var wav := rec.get_recording()
		wav.save_to_wav("%s/%s.wav" % [out, CARS[i].display_name.to_snake_case()])
		print("  recorded %s" % CARS[i].display_name)
	get_viewport().disable_3d = false
	floor_.queue_free()
	car.respawn()


## Drives Blitz race 0 by hopping from gate to gate, `pause` seconds apart.
func _hop_round(pause: float) -> void:
	var cps: Array = blitz.race["checkpoints"]
	for i in cps.size():
		var d := Vector2(cps[i]["dir"][0], cps[i]["dir"][1])
		car._teleport(blitz._gates[i].position + Vector3.UP * 0.2 - Vector3(d.x, 0, d.y) * 20.0, atan2(-d.x, -d.y))
		await get_tree().create_timer(pause).timeout
		car._teleport(blitz._gates[i].position + Vector3.UP * 0.2, atan2(-d.x, -d.y))
		await get_tree().physics_frame
		await get_tree().physics_frame


## Ghosts: your best run is saved, plays back where you drove it, can't be touched, and tells
## you the gap; laps have their own; files go to a friend and back, and rubbish is refused.
## Restarting: only if you hold the button.
func _ghost_test() -> void:
	SaveData.path = "user://autotest_ghosts.cfg"
	SaveData.reset()
	for f in Ghosts.friends():
		Ghosts.forget_friend(f)
	select_car(0)
	ghosts.choice = "mine"
	var r: Dictionary = blitz.races[0]
	blitz.start(0)
	_check(ghosts._shown == null, "a ghost before there was a first run")
	await get_tree().create_timer(4.0).timeout
	await _hop_round(1.0)
	await get_tree().physics_frame
	var first: Dictionary = Ghosts.mine(r).get("run", {})
	_check(not first.is_empty() and FileAccess.file_exists(Ghosts.folder() + "/mine/gastown_getaway.ghosts"), "the first run was not saved as a ghost")
	if first.is_empty():
		return
	_check(is_equal_approx(first["time"], SaveData.best_time(r["id"])), "the ghost's time is not the best time")
	var n: int = first["path"].size() / Ghosts.FIELDS
	_check(absf(n - float(first["time"]) * Ghosts.RATE) < 3.0, "%d samples for %.1f s" % [n, first["time"]])
	_check(first["splits"].size() == r["checkpoints"].size() and is_equal_approx(first["splits"][-1], first["time"]), "the ghost's checkpoint times are wrong")
	# Read back from the disk, it's the same.
	Ghosts._mine.clear()
	_check(Ghosts.mine(r).get("run", {}) == first, "the ghost came back from its file changed")

	# Against it: too soon after the start to tell them apart, then it goes where you went.
	await get_tree().create_timer(0.5).timeout
	Input.action_press("restart_race")  # finished: a tap is enough
	await get_tree().process_frame
	await get_tree().process_frame
	Input.action_release("restart_race")
	_check(blitz.in_race() and not blitz.at_finish(), "a tap after the finish did not restart")
	_check(ghosts._shown != null, "no ghost to race")
	if ghosts._shown == null:
		return
	_check(ghosts._shown.fade < 0.05, "the ghost is showing during the countdown")
	await get_tree().create_timer(2.4).timeout
	_check(blitz.running, "a restart should be off again within two and a half seconds")
	for n2 in ghosts._shown.find_children("*", "CollisionObject3D", true, false):
		_check((n2 as CollisionObject3D).collision_layer == 0 and (n2 as CollisionObject3D).collision_mask == 0, "the ghost can be hit (%s)" % n2.name)
	var worst := 0.0
	var seen := 0.0
	while ghosts._tick < 200:
		await get_tree().physics_frame
		if ghosts._tick % GhostRace.EVERY == 0:
			var i := ghosts._tick / GhostRace.EVERY * Ghosts.FIELDS
			worst = maxf(worst, ghosts._shown.car.model.global_position.distance_to(Vector3(first["path"][i], first["path"][i + 1], first["path"][i + 2])))
		seen = maxf(seen, ghosts._shown.fade)
	_check(worst < 0.05, "the ghost strayed %.2f m from where it was driven" % worst)
	_check(seen > 0.9, "the ghost never showed (%.2f)" % seen)
	_check(hud._ghost_dot.visible or ghosts._shown.car.model.global_position.distance_to(car.model.global_position) > 120.0, "the ghost is not on the minimap")
	await _hop_round(1.4)
	_check(hud._gap_box.visible and hud._gap.text.begins_with("+"), "behind the ghost, but the gap says %s" % hud._gap.text)
	_check(Ghosts.mine(r)["run"]["time"] == first["time"], "a slower run replaced the ghost")
	_check(float(ghosts.result.get("gap", -1.0)) > 0.0, "the results would not say you were slower")
	# Quicker.
	var began := Time.get_ticks_usec()
	blitz.restart()
	print("  a restart takes %.1f ms" % ((Time.get_ticks_usec() - began) / 1000.0))
	await get_tree().create_timer(2.4).timeout
	await _hop_round(0.3)
	_check(hud._gap.text.begins_with("−"), "ahead of the ghost, but the gap says %s" % hud._gap.text)
	var quick: float = Ghosts.mine(r)["run"]["time"]
	_check(quick < float(first["time"]) and is_equal_approx(quick, SaveData.best_time(r["id"])), "a quicker run did not replace the ghost")
	await get_tree().create_timer(2.6).timeout
	_check(menu.is_open(), "no results")
	_check(menu._panel.find_children("*", "MedalIcon", true, false).size() > 0, "no medal in the results")
	_resume()

	# Restarting halfway: a brush of the button does nothing, holding it does.
	blitz.restart()
	await get_tree().create_timer(3.0).timeout
	var run := blitz._run
	Input.action_press("restart_race")
	await get_tree().create_timer(0.2).timeout
	Input.action_release("restart_race")
	await get_tree().create_timer(0.5).timeout
	_check(blitz._run == run, "a tap in the middle of a race restarted it")
	Input.action_press("restart_race")
	await get_tree().create_timer(RESTART_HOLD + 0.2).timeout
	_check(blitz._run != run and blitz.in_race() and not blitz.running, "holding the button did not restart the race")
	run = blitz._run
	await get_tree().create_timer(1.0).timeout
	Input.action_release("restart_race")
	_check(blitz._run == run, "it kept restarting while the button was held")
	# No fast travel in a race.
	var at: Vector3 = car.ball.global_position
	city_map.travel.emit(Vector3(500, 0, 500), {})
	_check(car.ball.global_position.distance_to(at) < 5.0, "the city map let you jump ahead in a race")
	blitz.stop()
	_check(ghosts._cars.values().all(func(g: GhostCar) -> bool: return not g.car.model.visible) and hud._ghost == null, "the ghost stayed after the race")

	# To a friend and back.
	SaveData.set_setting("player_name", "Tester")
	var file := "user://autotest_share.ghosts"
	_check(Ghosts.share(file, blitz.races + versus.races + circuit.races) == 1, "one ghost to share, but that's not what was saved")
	SaveData.reset()
	_check(Ghosts.mine(r).is_empty(), "resetting progress left your ghosts")
	var added := Ghosts.add_friend(file)
	_check(added.get("name", "") == "Tester" and added.get("count", 0) == 1, "a friend's ghosts were not added (%s)" % added)
	Ghosts._friends.clear()
	Ghosts._friends_read = false
	_check(Ghosts.friends() == ["Tester"] and is_equal_approx(Ghosts.best(Ghosts.friend("Tester", r)), quick), "a friend's ghosts were not there next time")
	ghosts.choice = "Tester"
	blitz.start(0)
	await get_tree().create_timer(4.0).timeout
	_check(ghosts._shown != null, "a friend's ghost did not turn up")
	var pieces := 0
	for m: MeshInstance3D in ghosts._shown.car.model.find_children("*", "MeshInstance3D", true, false):
		pieces += m.mesh.get_surface_count()
	_check(pieces <= 5, "a ghost should be the body and four wheels, not %d pieces" % pieces)
	await _hop_round(0.7)
	_check(ghosts.result.get("who", "") == "Tester" and float(ghosts.result.get("gap", 0.0)) > 0.0, "the race against a friend was not worked out (%s)" % ghosts.result)
	await get_tree().create_timer(2.6).timeout
	_resume()
	blitz.stop()
	ghosts.choice = "off"
	blitz.start(0)
	_check(ghosts._shown == null, "a ghost, with ghosts off")
	blitz.stop()
	ghosts.choice = "mine"

	# Files that aren't ghosts, or that someone has been at.
	var good := FileAccess.get_file_as_bytes(file)
	var bad: Array[PackedByteArray] = [PackedByteArray(), "hello".to_utf8_buffer(), good.slice(0, good.size() / 2), good.slice(0, 12)]
	var twisted := good.duplicate()
	for i in range(20, twisted.size(), 97):
		twisted[i] = (twisted[i] + 101) % 256
	bad.append(twisted)
	var broken := first.duplicate(true)
	broken["path"][5] = NAN
	var odd: Array = [{"name": 5, "races": {}}, {"name": "X"}, {"name": "X", "races": {"gastown_getaway": {"run": 7}}},
			{"name": "X", "races": {"gastown_getaway": {"run": broken}}}, {"name": "X", "races": {"another": {"run": first}}}]
	for b in bad.size() + odd.size():
		var f := "user://autotest_bad.ghosts"
		if b < bad.size():
			var w := FileAccess.open(f, FileAccess.WRITE)
			w.store_buffer(bad[b])
			w.close()
		else:
			Ghosts._write(f, odd[b - bad.size()])
		_check(Ghosts.add_friend(f).has("error"), "bad ghost file %d was accepted" % b)
	_check(Ghosts.friends() == ["Tester"], "a bad file changed the list of friends")
	Ghosts.forget_friend("Tester")
	Ghosts._friends_read = false
	_check(Ghosts.friends().is_empty(), "a friend could not be removed")
	_check(Ghosts.tidy_name("  a\nb\t<%s> " % "x".repeat(40)).length() <= Ghosts.NAME_LENGTH, "a name could be any length")

	# A circuit: the lap from the grid and the flying one are separate ghosts.
	circuit.opponents = 1
	circuit.lap_choice = 3
	circuit.start(1)
	await get_tree().create_timer(4.0).timeout
	circuit.racers[0].process_mode = Node.PROCESS_MODE_DISABLED
	for i in circuit._gates.size():
		var h := circuit._heading_at(circuit._gate_at[i])
		await get_tree().create_timer([0.5, 0.4, 0.2][i / circuit._per_lap]).timeout
		car._teleport(circuit._gates[i].position + Vector3.UP * 0.2, atan2(-h.x, -h.z))
		await get_tree().physics_frame
		await get_tree().physics_frame
		if i == circuit._per_lap * 2:
			_check(ghosts._shown != null and hud._gap_box.visible, "the lap just driven is not there to race on the next one")
	var laps := Ghosts.mine(circuit.races[1])
	_check(laps.has("first") and laps.has("lap") and not laps.has("run"), "a circuit's ghosts should be the first lap and a flying lap (%s)" % [laps.keys()])
	_check(is_equal_approx(Ghosts.best(laps), circuit.best_lap), "the lap ghost is %.2f s, but the best lap %.2f" % [Ghosts.best(laps), circuit.best_lap])
	await get_tree().create_timer(2.6).timeout
	_resume()
	circuit.stop()
	circuit.lap_choice = 0
	print("  ghosts: %d samples for %s, %.1f KB on disk" % [n, Menu.clock(first["time"]), good.size() / 1024.0])
	SaveData.reset()
	SaveData.path = "user://progress.cfg"
	time_of_day.apply(0)


## Tool, not a check: photographs a ghost just ahead of you (`--only=ghost_photo [--race=N]
## [--car=N] [--time=N] [--blitz]`, in a window).
func _ghost_photo_test() -> void:
	SaveData.path = "user://autotest_ghosts.cfg"
	SaveData.reset()
	var ri := 0
	var tod := -1
	for a in OS.get_cmdline_user_args():
		match a.get_slice("=", 0):
			"--race": ri = int(a.get_slice("=", 1))
			"--car": select_car(int(a.get_slice("=", 1)))
			"--time": tod = int(a.get_slice("=", 1))
	get_viewport().disable_3d = true
	versus.time_choice = tod
	versus.opponents = 3
	versus.start(ri)
	await get_tree().create_timer(4.0).timeout
	var bot := _autopilot(0)
	bot.top_cap = 45.0
	bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
	while versus.next_index < 2:
		await get_tree().physics_frame
	# Half a run is enough of a ghost for this.
	var g := {"race": versus.race["id"], "course": Ghosts.course(versus.races[ri]), "slot": "run", "time": 60.0, "splits": ghosts._splits.duplicate(),
			"car": car.stats.display_name, "paint": FrontEnd.PAINTS[4][1], "path": ghosts._path.duplicate()}
	while g["splits"].size() < versus.races[ri]["checkpoints"].size():
		g["splits"].append(60.0 + g["splits"].size())
	Ghosts.keep(versus.races[ri], {"run": g})
	_end_autopilot(bot)
	versus.start(ri)
	await get_tree().create_timer(4.0).timeout
	bot = _autopilot(0)
	bot.top_cap = 40.0
	bot.set_line({"points": _points_of(bot), "gates": Array(bot.gates)})
	for shot in 4:
		await get_tree().create_timer([2.5, 3.0, 6.0, 8.0][shot]).timeout
		_ghost_ahead([13.0, 20.0, 12.0, 30.0][shot])
		get_viewport().disable_3d = false
		for i in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("/tmp/shots/ghost_%d.png" % shot)
		get_viewport().disable_3d = true
	# And one just past a checkpoint, with the gap.
	while versus.next_index < 1:
		await get_tree().physics_frame
	await get_tree().create_timer(0.6).timeout
	_ghost_ahead(10.5)
	await get_tree().physics_frame
	var draws := [0, 0]
	for on in 2:
		ghosts._shown.car.model.visible = on == 1
		get_viewport().disable_3d = false
		for i in 6:
			await get_tree().process_frame
			ghosts._shown.car.model.visible = on == 1
		await RenderingServer.frame_post_draw
		draws[on] = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		get_viewport().get_texture().get_image().save_png("/tmp/shots/ghost_4.png")
	print("  draw calls %d without the ghost, %d with it" % draws)
	_end_autopilot(bot)
	versus.stop()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## Puts the ghost this far up the road, as makes a good picture.
func _ghost_ahead(metres: float) -> void:
	var path: PackedFloat32Array = ghosts._now["path"]
	for i in path.size() / Ghosts.FIELDS:
		var q := Vector3(path[i * Ghosts.FIELDS], path[i * Ghosts.FIELDS + 1], path[i * Ghosts.FIELDS + 2])
		if (q - car.model.global_position).dot(car.forward()) > 0.0 and absf(q.distance_to(car.model.global_position) - metres) < 1.6:
			ghosts._tick = i * GhostRace.EVERY
			return


## Every race has its three times, in order and within reach of the clock.
func _medal_test() -> void:
	for mode: Blitz in [blitz, versus, circuit]:
		for r in mode.races:
			var t := Medals.times(r["id"])
			_check(t.size() == 3 and t[0] > t[1] and t[1] > t[2] and t[2] > 5.0, "%s: medal times %s" % [r["name"], t])
			if mode == blitz:
				_check(t[0] <= float(r["time_limit"]), "%s: bronze is slower than the time limit" % r["name"])
			_check(Medals.worth(r["id"], t[2]) == Medals.GOLD and Medals.worth(r["id"], t[2] + 0.2) == Medals.SILVER
					and Medals.worth(r["id"], t[0] + 0.2) == Medals.NONE and Medals.worth(r["id"], 0.0) == Medals.NONE, "%s: medals given out wrong" % r["name"])
			var pace := float(r.get("lap_m", r.get("route_m", 0.0))) / float(t[2]) * MPH
			_check(pace > 25.0 and pace < 125.0, "%s: gold needs %.0f mph on average" % [r["name"], pace])


## Tool, not a check: how long a good driver takes over every race, alone on empty streets,
## for tools/make_medals.py. `--only=medal_time --folder=PATH [--car=N] [--level=N]
## [--race=ID] [--races=blitz,checkpoint,circuit]`.
func _medal_time_test() -> void:
	SaveData.path = "user://autotest_medals.cfg"
	SaveData.reset()
	var folder := "/tmp/medals"
	var seat := 0
	var level := 2
	var one := ""
	var only := PackedStringArray(["blitz", "checkpoint", "circuit"])
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		match a.get_slice("=", 0):
			"--folder": folder = v
			"--car": seat = int(v)
			"--level": level = int(v)
			"--race": one = v
			"--races": only = v.split(",")
	select_car(seat)
	var how: Dictionary = Versus.SKILLS[level]
	var times := {}
	for mode: Blitz in [blitz, versus, circuit].filter(func(m: Blitz) -> bool: return m.mode_id() in only):
		for ri in mode.races.size():
			var id: String = mode.races[ri]["id"]
			if one != "" and id != one:
				continue
			var lines: Array
			circuit.lap_choice = 2
			versus.opponents = 1
			circuit.opponents = 1
			mode.start(ri)
			if mode is Versus:
				lines = (mode as Versus).lines()
				for r in (mode as Versus).racers:
					r.queue_free()
				hud.set_rivals([])
				(mode as Versus).racers.clear()
				traffic.racers = []
			else:
				lines = JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [folder, id]))
			var best := 0.0
			# The two best ways of doing it; only the quicker counts.
			for li in mini(lines.size(), 2):
				if li > 0:
					mode.start(ri)
					if mode is Versus:
						for r in (mode as Versus).racers:
							r.queue_free()
						hud.set_rivals([])
						(mode as Versus).racers.clear()
						traffic.racers = []
				var bot := Racer.new()
				bot.versus = versus
				bot.tidy = mode == circuit
				add_child(bot)
				bot.adopt(car)
				bot.top_cap = 200.0
				bot.slip = how["slip"]
				bot.late = how["late"]
				bot.set_line(lines[li])
				if not mode is Versus:
					var p := bot.points[0]
					var q := bot.points[2]
					car._teleport(car._surface_below(p + Vector3.UP * 3.0), atan2(p.x - q.x, p.z - q.z))
				car.armour = 0.0
				await get_tree().create_timer(3.8).timeout
				car.armour = 0.0
				if not mode is Versus:
					mode.time_left = 9999.0
				var limit := float(mode.race["route_m"]) / 8.0 + 60.0
				while mode.running and mode.elapsed < limit:
					await get_tree().physics_frame
				var t := circuit.best_lap if mode == circuit else mode.elapsed
				if mode.running:
					print("  %s line %d: never finished (checkpoint %d at %s)" % [id, li, mode.next_index, bot.position_now()])
				elif best == 0.0 or t < best:
					best = t
				_end_autopilot(bot)
				_resume()
			mode.stop()
			_resume()
			times[id] = best
			print("  %-18s %s  (%.0f mph)" % [id, Menu.clock(best), float(mode.races[ri].get("lap_m", mode.races[ri].get("route_m", 0.0))) / maxf(best, 1.0) * MPH])
	circuit.lap_choice = 0
	var f := FileAccess.open("%s/times_%s_%s_%s.json" % [folder, CARS[seat].display_name, how["name"], only[0]], FileAccess.WRITE)
	f.store_string(JSON.stringify(times, " "))
	f.close()
	SaveData.reset()
	SaveData.path = "user://progress.cfg"


## Tool, not a check: photographs the city map's pages (`--only=map_photo`, in a window).
func _map_photo_test() -> void:
	for i in 3:
		if not city_map.is_open():
			city_map.toggle()
		city_map.turn_to(i)
		for f in 12:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("/tmp/shots/map_%d.png" % i)
	city_map.toggle()
