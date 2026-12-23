extends Node
## Little synthesised sound effects for races: countdown beeps, checkpoint chime, fanfare.

const RATE := 22050

var _player: AudioStreamPlayer
var _cache := {}
var _bang: AudioStreamPlayer  # its own player, so a crash never cuts off a chime
var _bangs: Array[AudioStreamWAV] = []
var _last_bang := 0
var _clank: AudioStreamPlayer
var _clanks: Array[AudioStreamWAV] = []
var _maker := 0
var _scrape: AudioStreamPlayer
var car: Node3D  # yours, for the sound of scraping along a wall


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.volume_db = -6.0
	_player.bus = "Effects"
	add_child(_player)
	_bang = AudioStreamPlayer.new()
	_bang.bus = "Effects"
	_bang.max_polyphony = 3
	add_child(_bang)
	_scrape = AudioStreamPlayer.new()
	_scrape.stream = _grind()
	_scrape.bus = "Effects"
	_scrape.volume_db = -60.0
	add_child(_scrape)
	for i in 3:
		_bangs.append(_make_bang(i))
	_clank = AudioStreamPlayer.new()
	_clank.bus = "Effects"
	_clank.max_polyphony = 5
	add_child(_clank)
	# These take half a second to make: in the background, long before you hit anything.
	_maker = WorkerThreadPool.add_task(_make_clanks)


func _make_clanks() -> void:
	var made: Array[AudioStreamWAV] = []
	for k in 7:
		made.append(_make_clank(k))
	_clanks = made


func _exit_tree() -> void:
	WorkerThreadPool.wait_for_task_completion(_maker)


## Metal on something solid. `hit`: speed lost in it (m/s).
func crash(hit: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_bang < 120:
		return
	_last_bang = now
	_bang.stream = _bangs[0 if hit < 6.0 else (1 if hit < 14.0 else 2)]
	_bang.volume_db = lerpf(-16.0, 0.0, clampf(hit / 20.0, 0.0, 1.0))
	_bang.pitch_scale = randf_range(0.9, 1.12)
	_bang.play()


## A thud, a burst of crunch and, for the bigger ones, ringing metal and falling glass.
func _make_bang(size: int) -> AudioStreamWAV:
	var length: float = [0.22, 0.5, 1.0][size]
	var count := int(length * RATE)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + size
	var low := 0.0
	var tones: Array = []
	for i in 5:
		tones.append([rng.randf_range(310.0, 2300.0), rng.randf_range(9.0, 20.0)])
	for i in count:
		var t := float(i) / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		low = lerpf(low, noise, 0.22)
		var v := sin(TAU * (75.0 - 60.0 * minf(t, 0.4)) * t) * exp(-t * 16.0) * 0.8
		v += low * exp(-t * [26.0, 13.0, 8.0][size]) * 1.3
		if size > 0:
			for n in tones:
				v += sin(TAU * n[0] * t) * exp(-t * n[1]) * 0.09
		if size == 2 and t > 0.08:
			v += noise * exp(-(t - 0.08) * 5.0) * 0.16 * (1.0 if rng.randf() < 0.3 else 0.15)
		data.encode_s16(i * 2, int(clampf(v * minf(1.0, t * 900.0), -1.0, 1.0) * 30000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav


## Menu ticks: moving between items, and choosing one.
func ui_move() -> void:
	_play("ui_move", [[1500.0, 0.0, 0.035]], -14.0)


func ui_select() -> void:
	_play("ui_select", [[880.0, 0.0, 0.06], [1320.0, 0.05, 0.09]], -8.0)


func beep(high := false) -> void:
	_play("beep_hi" if high else "beep", [[880.0 if high else 440.0, 0.0, 0.18]])


func checkpoint() -> void:
	_play("cp", [[660.0, 0.0, 0.12], [990.0, 0.09, 0.22]])


func finish() -> void:
	_play("finish", [[523.0, 0.0, 0.18], [659.0, 0.15, 0.18], [784.0, 0.3, 0.18], [1047.0, 0.45, 0.5]])


func fail() -> void:
	_play("fail", [[392.0, 0.0, 0.25], [330.0, 0.22, 0.25], [262.0, 0.44, 0.6]])


## notes: [frequency, start seconds, length seconds]
func _play(key: String, notes: Array, volume := -6.0) -> void:
	if not _cache.has(key):
		var length := 0.0
		for n in notes:
			length = maxf(length, n[1] + n[2])
		var count := int(length * RATE) + 1
		var data := PackedByteArray()
		data.resize(count * 2)
		for i in count:
			var t := float(i) / RATE
			var v := 0.0
			for n in notes:
				var local: float = t - n[1]
				if local >= 0.0 and local < n[2]:
					var env: float = minf(1.0, local * 60.0) * (1.0 - local / float(n[2]))
					v += sin(TAU * n[0] * local) * env * 0.35 + sin(TAU * n[0] * 2.0 * local) * env * 0.1
			data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
		var wav := AudioStreamWAV.new()
		wav.format = AudioStreamWAV.FORMAT_16_BITS
		wav.mix_rate = RATE
		wav.data = data
		_cache[key] = wav
	_player.stream = _cache[key]
	_player.volume_db = volume
	_player.play()


func _process(_delta: float) -> void:
	if car:
		scrape(0.0 if get_tree().paused or not car.model.visible else car.scraping)


## Street furniture going over. `kind`: see street_props.gd. `loud` 0..1.
func clatter(kind: int, loud: float) -> void:
	if _clanks.is_empty():
		return  # still being made
	_clank.stream = _clanks[kind]
	_clank.volume_db = linear_to_db(maxf(loud, 0.02)) - 3.0
	_clank.pitch_scale = randf_range(0.88, 1.14)
	_clank.play()


## Hollow boxes thud, posts ring, and all of it lands again a moment later.
func _make_clank(kind: int) -> AudioStreamWAV:
	# [length, thud pitch, thud, ring pitch, ring, how fast the ring dies]
	var how: Array = [
		[0.7, 170.0, 0.9, 640.0, 0.25, 13.0], [0.7, 110.0, 1.0, 420.0, 0.3, 11.0], [0.8, 210.0, 0.7, 890.0, 0.35, 10.0],
		[0.8, 90.0, 0.9, 1250.0, 0.35, 8.0], [0.7, 260.0, 0.3, 1900.0, 0.5, 9.0], [0.9, 230.0, 0.3, 1500.0, 0.5, 7.0],
		[1.5, 80.0, 0.9, 520.0, 0.6, 3.6]][kind]
	var count := int(how[0] * RATE)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 300 + kind
	var tones: Array = []
	for i in 5:
		tones.append(float(how[3]) * [1.0, 1.51, 2.34, 2.97, 4.12][i] * rng.randf_range(0.97, 1.03))
	var hits := [[0.0, 1.0], [0.19 + kind * 0.02, 0.45], [0.36 + kind * 0.03, 0.22]]
	var low := 0.0
	for i in count:
		var t := float(i) / RATE
		var x := rng.randf_range(-1.0, 1.0)
		low = lerpf(low, x, 0.3)
		var v := 0.0
		for h: Array in hits:
			var u: float = t - h[0]
			if u < 0.0:
				continue
			var a: float = h[1] * minf(1.0, u * 1200.0)
			v += a * (sin(TAU * how[1] * u) * exp(-u * 26.0) * how[2] + low * exp(-u * 40.0) * 0.9)
			for n: float in tones:
				v += a * sin(TAU * n * u) * exp(-u * how[5]) * how[4] * 0.2
		data.encode_s16(i * 2, int(clampf(v * 0.8, -1.0, 1.0) * 30000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav


## Running along a wall: `speed` in m/s (0 = not). Called every frame.
func scrape(speed: float) -> void:
	var loud := clampf(speed / 25.0, 0.0, 1.0)
	if loud > 0.05 and not _scrape.playing:
		_scrape.play()
	_scrape.volume_db = lerpf(_scrape.volume_db, linear_to_db(loud * 0.45 + 0.001), 0.35)
	if loud <= 0.05 and _scrape.volume_db < -45.0:
		_scrape.stop()


## A second of grinding metal that loops.
static func _grind() -> AudioStreamWAV:
	var rate := 22050
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var data := PackedByteArray()
	data.resize(rate * 2)
	var a := 0.0
	var b := 0.0
	for i in rate:
		var x := rng.randf_range(-1.0, 1.0)
		a = lerpf(a, x, 0.5)
		b = lerpf(b, a, 0.12)
		var v := (a - b) * (0.75 + 0.25 * sin(TAU * 31.0 * i / rate)) + sin(TAU * 1180.0 * i / rate) * 0.05
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 26000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = rate
	return w
