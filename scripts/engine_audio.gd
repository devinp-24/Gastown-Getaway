extends Node
## How your car sounds: the engine (or motors), turbo, pops from the exhaust, tyres sliding,
## wind, horn and siren.
##
## Every engine has loops recorded at five speeds, on and off the throttle. All ten play
## together, kept in step by playing each at exactly the right pitch, and only the two either
## side of the current revs are heard. That keeps a V8's beat and a supercar's howl right at
## any speed, which bending one recording can't.

const LEVELS := 5

## How loud the pieces are against each other (dB).
@export var engine_db := -5.0
@export var electric_db := -6.5
@export var tyres_db := -9.0
@export var wind_db := -13.0
## Sideways speed (m/s) at which tyres start to squeal, and at which they're loudest.
@export var squeal_from := 3.6
@export var squeal_full := 11.0

var car: Node3D
var gearbox := Gearbox.new()
var bus := "Engine":
	set(v):
		bus = v
		for p in find_children("*", "AudioStreamPlayer", true, false):
			if not p in _effects:
				(p as AudioStreamPlayer).bus = v

var _id := ""
var _on: Array[AudioStreamPlayer] = []
var _off: Array[AudioStreamPlayer] = []
var _speeds: Array = []
var _extras: Array = []
var _electric := false
var _load := 0.0
var _boost := 0.0
var _pull := 0.0
var _turbo: AudioStreamPlayer
var _blow: AudioStreamPlayer
var _pop: AudioStreamPlayer
var _pops: Array[AudioStream] = []
var _pops_due: Array[float] = []
var _squeal: AudioStreamPlayer
var _slush: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _horn: AudioStreamPlayer
var _siren: AudioStreamPlayer
var _effects: Array = []


func _ready() -> void:
	for i in LEVELS:
		_on.append(_player(null))
		_off.append(_player(null))
	_turbo = _player("turbo")
	_blow = _player("blowoff")
	_pop = _player(null)
	_pop.max_polyphony = 4
	for i in 3:
		_pops.append(load("res://sounds/pop_%d.wav" % i))
	_squeal = _player("squeal", "Effects")
	_slush = _player("slush", "Effects")
	_wind = _player("wind", "Effects")
	_horn = _player("horn", "Effects")
	_siren = _player(null, "Effects")
	_siren.stream = Cop._siren_loop()
	for p: AudioStreamPlayer in [_turbo, _squeal, _slush, _wind]:
		p.play()


func _player(sound: Variant, to := "") -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	if sound != null:
		p.stream = load("res://sounds/%s.wav" % sound)
	p.volume_db = -80.0
	p.bus = to if to != "" else bus
	add_child(p)
	if to != "":
		_effects.append(p)
	return p


## Another car: swap its recordings in, all starting on the same beat.
func _fit(id: String) -> void:
	_id = id
	var d := EngineVoice.info(id)
	_speeds = d["speeds"]
	_extras = d["extras"]
	_electric = d.get("electric", false)
	_boost = 0.0
	_pops_due.clear()
	for i in LEVELS:
		_on[i].stream = EngineVoice.loop(id, i, true)
		_off[i].stream = EngineVoice.loop(id, i, false)
	for i in LEVELS:
		_on[i].play()
		_off[i].play()
	_horn.stream = load("res://sounds/%s.wav" % ("horn_bus" if id == "metro_bus" else "horn"))


func _process(delta: float) -> void:
	if car == null or car.stats == null:
		return
	if car.stats.engine_sound != _id:
		_fit(car.stats.engine_sound)
	var throttle := clampf(absf(car.throttle_amount), 0.0, 1.0)
	var dead: bool = car.wrecked
	if dead:
		throttle = 0.0
	var frac := clampf(absf(car.speed) / car.top_speed(), 0.0, 1.05)
	gearbox.update(delta, frac, throttle, car.stats.gears)
	_engine(delta, throttle, frac, dead)
	_tyres(delta)
	_wind.volume_db = wind_db + linear_to_db(pow(clampf(absf(car.speed) / 75.0, 0.0, 1.0), 1.6) * (1.5 if _electric else 1.0) + 0.0001)
	_wind.pitch_scale = 0.75 + 0.5 * clampf(absf(car.speed) / 75.0, 0.0, 1.0)
	_horns()


func _engine(delta: float, throttle: float, frac: float, dead: bool) -> void:
	var power := 0.0 if gearbox.shifting > 0.0 else throttle
	var was := _load
	_load = lerpf(_load, power, 1.0 - exp(-(24.0 if power > _load else 14.0) * delta))
	var idle: float = _speeds[0]
	var red: float = _speeds[LEVELS - 1]
	var now := lerpf(idle, red, gearbox.revs) if _electric else maxf(idle, red * gearbox.revs)
	# Which two recordings we're between, by ear (in octaves).
	var lo := 0
	while lo < LEVELS - 2 and now > float(_speeds[lo + 1]):
		lo += 1
	var mix := clampf(log(now / float(_speeds[lo])) / log(float(_speeds[lo + 1]) / float(_speeds[lo])), 0.0, 1.0)
	var loud: float
	if _electric:  # silent standing still
		_pull = lerpf(_pull, throttle, 1.0 - exp(-3.5 * delta))  # swells in: at once, it's a struck note
		loud = clampf(frac * 5.0 + _pull * 0.35, 0.0, 1.0) * (0.45 + 0.35 * gearbox.revs) * (0.6 + 0.4 * _load)
	else:
		loud = (0.62 + 0.38 * gearbox.revs) * (0.68 + 0.32 * _load)
	if dead:
		loud = 0.0
	var base := db_to_linear(electric_db if _electric else engine_db) * loud
	var on := sin(_load * PI * 0.5)
	var off := cos(_load * PI * 0.5) * 0.8
	for i in LEVELS:
		var part := cos(mix * PI * 0.5) if i == lo else (sin(mix * PI * 0.5) if i == lo + 1 else 0.0)
		var pitch := clampf(now / float(_speeds[i]), 0.02, 20.0)
		_on[i].pitch_scale = pitch
		_off[i].pitch_scale = pitch
		_on[i].volume_db = linear_to_db(maxf(base * part * on, 0.0001))
		_off[i].volume_db = linear_to_db(maxf(base * part * off, 0.0001))
	# Turbo: spins up behind the throttle, and lets its pressure go when you lift.
	if "turbo" in _extras:
		_boost = lerpf(_boost, _load * gearbox.revs, 1.0 - exp(-(2.6 if _load * gearbox.revs > _boost else 5.0) * delta))
		_turbo.volume_db = linear_to_db(_boost * _boost * 0.3 + 0.0001)
		_turbo.pitch_scale = 0.55 + 0.85 * _boost
		if was > 0.6 and _load <= 0.6 and _boost > 0.42 and not dead:
			_blow.volume_db = lerpf(-22.0, -11.0, _boost)
			_blow.pitch_scale = randf_range(0.92, 1.1)
			_blow.play()
	else:
		_turbo.volume_db = -80.0
	# Pops: a crack on a hard shift, a few more when you lift off at high revs.
	if "pops" in _extras and not dead:
		if gearbox.went_up and gearbox.revs > 0.8:
			_pops_due.append(0.03)
		elif was > 0.55 and _load <= 0.55 and gearbox.shifting <= 0.0 and gearbox.revs > 0.6:
			for i in randi_range(2, 5):
				_pops_due.append(randf_range(0.05, 0.6))
	for i in range(_pops_due.size() - 1, -1, -1):
		_pops_due[i] -= delta
		if _pops_due[i] <= 0.0:
			_pops_due.remove_at(i)
			_pop.stream = _pops[randi() % 3]
			_pop.volume_db = randf_range(-19.0, -12.0)
			_pop.pitch_scale = randf_range(0.85, 1.2)
			_pop.play()


func _tyres(_delta: float) -> void:
	var v: Vector3 = car.ball.linear_velocity
	var f: Vector3 = car.forward()
	var side := absf(v.x * f.z - v.z * f.x)
	# Locked or spinning wheels squeal too, a little.
	var slide := clampf((side - squeal_from) / (squeal_full - squeal_from), 0.0, 1.0)
	if car.in_handbrake and absf(car.speed) > 6.0:
		slide = maxf(slide, 0.35)
	if not car.grounded:
		slide = 0.0
	var dry := clampf((Weather.grip - 0.5) * 2.0, 0.0, 1.0)  # snow is silent but for the hiss
	_squeal.volume_db = lerpf(_squeal.volume_db, tyres_db + linear_to_db(slide * dry * dry + 0.0001), 0.35)
	_squeal.pitch_scale = 0.85 + 0.22 * slide + 0.1 * clampf(absf(car.speed) / 50.0, 0.0, 1.0)
	var wet := (1.0 - dry) * (clampf(absf(car.speed) / 45.0, 0.0, 1.0) * 0.45 + slide * 0.8) if car.grounded else 0.0
	_slush.volume_db = lerpf(_slush.volume_db, tyres_db + linear_to_db(wet + 0.0001), 0.3)
	_slush.pitch_scale = 0.8 + 0.4 * clampf(absf(car.speed) / 45.0, 0.0, 1.0)


func _horns() -> void:
	var police: bool = car.stats.emergency_lights
	if police and Input.is_action_just_pressed("horn"):
		car.toggle_siren()
	_hold(_horn, Input.is_action_pressed("horn") and not police, -11.0)
	_hold(_siren, police and car.siren_on, -13.0)


func _hold(p: AudioStreamPlayer, on: bool, db: float) -> void:
	if on and not p.playing:
		p.volume_db = db
		p.play()
	elif not on and p.playing:
		p.stop()
