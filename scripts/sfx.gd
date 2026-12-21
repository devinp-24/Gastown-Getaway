extends Node
## Little synthesised sound effects for races: countdown beeps, checkpoint chime, fanfare.

const RATE := 22050

var _player: AudioStreamPlayer
var _cache := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.volume_db = -6.0
	_player.bus = "Effects"
	add_child(_player)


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
