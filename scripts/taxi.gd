class_name Taxi
extends Job
## Taxi mode. A shift in a cab: people hail you from the kerb all round you, each with
## somewhere to go. Pull up beside one, take them there, and they pay the fare plus a tip that
## shrinks the longer it takes and every time you hit something. The clock is always running
## down; every fare you pick up puts time back on it, a little less generously each time. The
## shift ends when it runs out. Shifts, places and the distances between them are in
## races/taxi.json (made by tools/make_jobs.py).

enum { LOOKING, BOARDING, CARRYING, PAYING }

const CAB := preload("res://cars/traffic/taxi.tres")
## Short, middling and long trips: the furthest (metres), and what colour they're marked.
const TRIPS := [[1100.0, Color(0.35, 0.95, 0.45)], [2600.0, Color(1.0, 0.82, 0.2)], [1e9, Color(1.0, 0.42, 0.25)]]
const GOLD := Color(1.0, 0.85, 0.2)

## How many people are after a cab at once.
@export var hopefuls := 6
## Pull up this close to them (metres) and slower than this (m/s).
@export var near := 9.0
@export var slow := 1.4
## What a ride costs: to get in, and each kilometre.
@export var flag := 4.0
@export var per_km := 3.2
## The biggest tip, as a share of the fare.
@export var best_tip := 1.0
## Seconds each new fare puts on the clock, on top of its distance and the way to it.
@export var bonus := 5.0
## Passengers put up with going this slowly (m/s) before the tip's all gone.
@export var dawdle := 9.5
## How much less time each one gives you than the one before.
@export var squeeze := 1.12

var spots: Array = []
var far: Array = []
var named := 0
var phase := LOOKING
var earned := 0.0
var tips := 0.0
var fares := 0
var waiting: Array[Fare] = []
var aboard: Fare
## Seconds left before the tip is gone, and how many there were.
var patience := 0.0
var _patience_all := 1.0

var _check := 0.0
var _pay := 0.0
var _goal: Node3D
var _rng := RandomNumberGenerator.new()
var _last_places: Array[int] = []
var _gps := PackedVector3Array()  # the way there, for the minimap
var _gps_in := 0.0
var _from := Vector3.ZERO  # where the last ride ended


class Fare:
	var from := 0
	var to := 0
	var metres := 0.0
	var price := 0.0
	var colour := Color.WHITE
	var person: Pedestrians.Person
	var mark: Node3D


func _load_races() -> Array:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(races_file()))
	spots = d["spots"]
	far = d["far"]
	named = int(d["named"])
	return d["shifts"]


func races_file() -> String:
	return "res://races/taxi.json"


func mode_id() -> String:
	return "taxi"


func vehicle() -> CarStats:
	return CAB


func _build_gates() -> void:
	_rng.randomize()
	phase = LOOKING
	earned = 0.0
	tips = 0.0
	fares = 0
	aboard = null
	patience = 0.0
	_last_places.clear()
	result = {"score": 0.0, "best": 0.0, "best_to": ""}
	race["time_limit"] = float(race["clock"])


func _line_up() -> void:
	super._line_up()
	_from = car.ball.global_position
	_top_up(true)


func _clear_up() -> void:
	for f in waiting:
		_drop(f)
	waiting.clear()
	if aboard:
		_drop(aboard)  # (someone in the back has gone already)
		aboard = null
	if _goal:
		_goal.queue_free()
		_goal = null
	if hud and hud.has_method("set_job_marks"):
		hud.set_job_marks([])
		hud.set_job_route(PackedVector3Array())


func at(i: int) -> Vector3:
	return Vector3(spots[i]["pos"][0], 0.0, spots[i]["pos"][1])


func kerb(i: int) -> Vector3:
	return Vector3(spots[i]["kerb"][0], 0.0, spots[i]["kerb"][1])


# --- Who wants a cab -------------------------------------------------------------------------

## Keeps a few people waiting around you: new ones where you're heading, none left far behind.
func _top_up(first := false) -> void:
	var p: Vector3 = car.ball.global_position
	for f in waiting.duplicate():
		if at((f as Fare).from).distance_to(p) > 1500.0:
			_drop(f)
			waiting.erase(f)
	var zones: Array = race["zones"]
	var hot: Array = race["hot"]
	for reach: float in [380.0 if first else 600.0, 1200.0, 3500.0]:
		if waiting.size() >= hopefuls:
			break
		var pool: Array[int] = []
		var weights: Array[float] = []
		var total := 0.0
		for i in spots.size():
			var d := at(i).distance_to(p)
			if d < (35.0 if first else 110.0) or d > reach or not spots[i]["zone"] in zones or i in _last_places:
				continue
			if waiting.any(func(f: Fare) -> bool: return at(f.from).distance_to(at(i)) < 90.0):
				continue
			var w := (4.0 if spots[i]["name"] in hot else 1.0) * lerpf(2.0, 0.6, d / reach)
			pool.append(i)
			weights.append(w)
			total += w
		while waiting.size() < hopefuls and not pool.is_empty():
			var r := _rng.randf() * total
			var k := 0
			while k < pool.size() - 1 and r > weights[k]:
				r -= weights[k]
				k += 1
			var i := pool[k]
			total -= weights[k]
			pool.remove_at(k)
			weights.remove_at(k)
			if waiting.any(func(f: Fare) -> bool: return at(f.from).distance_to(at(i)) < 90.0):
				continue
			var f := _new_fare(i)
			if f:
				waiting.append(f)


func _new_fare(i: int) -> Fare:
	var zones: Array = race["zones"]
	for tries in 40:
		var j := _rng.randi() % named
		var metres := float(far[i][j])
		if j == i or not spots[j]["zone"] in zones or metres < float(race["least"]) or metres > float(race["most"]):
			continue
		# Not next door as the crow flies, however long the one-way streets make it.
		if at(i).distance_to(at(j)) < float(race["least"]) * 0.6:
			continue
		var f := Fare.new()
		f.from = i
		f.to = j
		f.metres = metres
		f.price = snappedf(flag + per_km * metres / 1000.0, 0.25)
		for t: Array in TRIPS:
			if metres < float(t[0]):
				f.colour = t[1]
				break
		f.person = people.add_waiting(kerb(i), true)
		f.mark = Node3D.new()
		f.mark.position = at(i)
		f.mark.add_child(_halo(_circle(4.2), 1.5, f.colour))
		f.mark.add_child(_beam(f.colour, 0.9, 46.0))
		var words := _words("%s\n%s" % [spots[j]["name"], Taxi.money(f.price)], f.colour, 3.6)
		words.visibility_range_end = 130.0
		f.mark.add_child(words)
		add_child(f.mark)
		return f
	return null


func _drop(f: Fare) -> void:
	people.remove_rider(f.person)
	if is_instance_valid(f.mark):
		f.mark.queue_free()


# --- Driving them --------------------------------------------------------------------------------

## Metres a second you have to average for the next fare to pay for its own time.
func pace_now() -> float:
	return float(race["pace"]) * pow(squeeze, fares)


func _physics_process(delta: float) -> void:
	_moaned -= delta
	if not running:
		return
	elapsed += delta
	time_left = maxf(time_left - delta, 0.0)
	var p: Vector3 = car.ball.global_position
	var still: bool = absf(car.speed) < slow and car.grounded
	match phase:
		LOOKING:
			_check -= delta
			if _check <= 0.0:
				_check = 0.4
				_top_up()
			if still and not car.wrecked:
				for f in waiting:
					if _flat(p, at(f.from)) < near:
						_let_in(f)
						break
		BOARDING:
			if aboard.person.gone:
				_set_off()
			elif absf(car.speed) > 4.0:
				people.leave_behind(aboard.person)
				waiting.append(aboard)
				aboard = null
				phase = LOOKING
				_moan(["HEY! WAIT FOR ME!", "COME BACK!"])
		CARRYING:
			patience = maxf(patience - delta, 0.0)
			_gps_in -= delta
			if _gps_in <= 0.0:
				_guide()
			if still and _flat(p, at(aboard.to)) < near + 2.0:
				_arrive()
		PAYING:
			_pay -= delta
			if _pay <= 0.0:
				aboard = null
				for f in waiting:
					f.mark.visible = true
				phase = LOOKING
				_check = 0.0
	# Out of time. With someone in the back you can still finish the ride, while they'll wait.
	if time_left <= 0.0 and phase != PAYING and not (phase == CARRYING and patience > 0.0):
		result["fares"] = fares
		result["tips"] = tips
		_finish_up("SHIFT OVER")
		return
	_push_hud()


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _let_in(f: Fare) -> void:
	phase = BOARDING
	aboard = f
	waiting.erase(f)
	var side := 1.0 if (f.person.pos - car.ball.global_position).dot(car.right()) >= 0.0 else -1.0
	people.board(f.person, func() -> Vector3: return door(-0.7, side))


func _set_off() -> void:
	phase = CARRYING
	aboard.mark.queue_free()
	var pace := pace_now()
	var gain := (aboard.metres + minf(_flat(_from, at(aboard.from)) * 1.3, 1500.0)) / pace + bonus
	time_left += gain
	_patience_all = aboard.metres / dawdle + 18.0
	patience = _patience_all
	_last_places = [aboard.from, aboard.to]
	for f in waiting:
		f.mark.visible = false  # one thing at a time
	sfx.aboard()
	hud.toast("%s, PLEASE!   +%d s" % [String(spots[aboard.to]["name"]).to_upper(), roundi(gain)], 2.2)
	_gps.clear()
	_gps_in = 0.0
	_goal = Node3D.new()
	_goal.position = at(aboard.to)
	_goal.add_child(_halo(_circle(6.0), 2.0, GOLD))
	_goal.add_child(_beam(GOLD))
	var words := _words(spots[aboard.to]["name"], GOLD, 4.6, 0.014)
	words.visibility_range_end = 220.0
	_goal.add_child(words)
	add_child(_goal)


## The way there from here, the way the traffic goes. Worked out again if you go your own way.
func _guide() -> void:
	_gps_in = 1.0
	var p: Vector3 = car.ball.global_position
	for q in _gps:
		if _flat(p, q) < 22.0:
			return
	_gps_in = 2.0
	var way := traffic.net.route(p, car.forward(), at(aboard.to), Vector3.ZERO, 8.0, 0.0, 40000.0, true)
	_gps = way[0] if not way.is_empty() else PackedVector3Array()
	hud.set_job_route(_gps)


func tip_now() -> float:
	if aboard == null or phase != CARRYING:
		return 0.0
	return snappedf(aboard.price * best_tip * clampf(patience / (_patience_all * 0.8), 0.0, 1.0), 0.25)


func _arrive() -> void:
	var tip := tip_now()
	earned += aboard.price + tip
	tips += tip
	fares += 1
	result["score"] = earned
	if aboard.price + tip > float(result["best"]):
		result["best"] = aboard.price + tip
		result["best_to"] = spots[aboard.to]["name"]
	_from = at(aboard.to)
	sfx.cash()
	var share := tip / maxf(aboard.price * best_tip, 0.01)
	var praise := "BRILLIANT!" if share > 0.85 else ("NICE ONE!" if share > 0.45 else ("THANKS." if share > 0.0 else "TOOK YOUR TIME..."))
	hud.toast("%s   %s%s" % [praise, Taxi.money(aboard.price), "  +  %s TIP" % Taxi.money(tip) if tip > 0.0 else ""], 2.4)
	var side := 1.0 if (kerb(aboard.to) - car.ball.global_position).dot(car.right()) >= 0.0 else -1.0
	people.add_leaving(door(-0.7, side), kerb(aboard.to))
	for f in waiting.duplicate():
		if _flat(at((f as Fare).from), _from) < 60.0:  # you'd be off again before you'd let go of the brake
			_drop(f)
			waiting.erase(f)
	_goal.queue_free()
	_goal = null
	_gps.clear()
	hud.set_job_route(_gps)
	phase = PAYING
	_pay = 0.7


func _jolt(hit: float) -> void:
	if phase != CARRYING:
		return
	patience = maxf(patience - clampf(hit * 0.7, 2.0, 14.0), 0.0)
	_moan(["HEY! WATCH IT!", "ARE YOU TRYING TO KILL US?", "THAT'S COMING OFF YOUR TIP!", "MY COFFEE!"])


static func money(m: float) -> String:
	return "$%.2f" % m


## What the city map (M) should show: [name, place, colour].
func map_marks() -> Array:
	if phase == CARRYING:
		return [[spots[aboard.to]["name"], at(aboard.to), GOLD]]
	return waiting.map(func(f: Fare) -> Array: return ["%s  %s" % [spots[f.to]["name"], money(f.price)], at(f.from), f.colour])


func _push_hud() -> void:
	if not in_race():
		return
	var goal := car.ball.global_position as Vector3
	var line := "Shift over"
	var bar := -1.0
	var marks: Array = []
	if phase in [CARRYING, PAYING] and aboard:
		goal = at(aboard.to)
		line = String(spots[aboard.to]["name"])
		if phase == CARRYING:
			bar = patience / _patience_all
			line += "   ·   tip %s" % money(tip_now())
	elif phase == BOARDING and aboard:
		goal = at(aboard.from)
		line = "Hold on..."
	else:
		var best := INF
		line = "Pull up beside someone waving"
		for f in waiting:
			marks.append([at(f.from), f.colour])
			var d := _flat(at(f.from), car.ball.global_position)
			if d < best:
				best = d
				goal = at(f.from)
	hud.update_job({"timer": Menu.clock(time_left), "hurry": time_left < 15.0, "line": line, "target": goal, "big": "$%d" % floori(earned),
			"small": "%d fare%s   ·   gold %s" % [fares, "" if fares == 1 else "s", Medals.say(race["id"], Medals.times(race["id"])[2])],
			"bar": bar, "bar_name": "PASSENGER", "marks": marks, "colour": GOLD if phase == CARRYING else Color(0.35, 0.95, 0.45)})
