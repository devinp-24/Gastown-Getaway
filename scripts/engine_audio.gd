extends AudioStreamPlayer
## Synthesised engine sound - no audio files needed. Pitch follows the car's
## pretend revs, which climb and drop through the gears. Also plays the horn.

const MIX_RATE := 22050.0

var car: Node3D
var _playback: AudioStreamGeneratorPlayback
var _phase := 0.0
var _rpm := 0.2
var _rough := 0.0
var _horn_phase := Vector2.ZERO


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.1
	stream = gen
	volume_db = -8.0
	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func _process(delta: float) -> void:
	if car == null or car.stats == null or _playback == null:
		return
	_rpm = lerpf(_rpm, car.engine_rpm(), 1.0 - exp(-9.0 * delta))
	var pitch: float = car.stats.engine_pitch
	var freq := (28.0 + _rpm * 95.0) * pitch
	var amp := 0.12 + 0.16 * float(car.throttle_amount)
	var inc := freq / MIX_RATE
	var horn := Input.is_action_pressed("horn")
	var frames := _playback.get_frames_available()
	for i in frames:
		_phase = fmod(_phase + inc, 1.0)
		var p := _phase * TAU
		# A few harmonics plus a little noise for a rough, buzzy engine.
		_rough = lerpf(_rough, randf_range(-1.0, 1.0), 0.15)
		var s := sin(p) + 0.6 * sin(2.0 * p + 0.4) + 0.35 * sin(3.0 * p) + 0.2 * sin(5.0 * p) + 0.25 * _rough
		s *= amp * 0.45
		if horn:
			# Classic two-tone car horn.
			_horn_phase = Vector2(fmod(_horn_phase.x + 415.0 / MIX_RATE, 1.0), fmod(_horn_phase.y + 494.0 / MIX_RATE, 1.0))
			s += 0.07 * (signf(sin(_horn_phase.x * TAU)) + signf(sin(_horn_phase.y * TAU)))
		_playback.push_frame(Vector2(s, s))
