class_name Music
extends Node
## The soundtrack (music/, from tools/make_music.py): one track for the menus, the rest
## shuffled while you drive. Tracks fade into each other, and drop back while paused.

signal now_playing(title: String)

const MENU := "water_street_shuffle"
const DRIVING := ["lions_gate", "kits_beach_breakaway", "seawall_after_dark"]
const FADE := 1.4
## Each driving track loops this many times before the next one.
const ROUNDS := 2

@export var level_db := -8.0
@export var paused_db := -17.0

var current := ""
var _players: Array[AudioStreamPlayer] = []
var _use := 0
var _gain: Array[float] = [0.0, 0.0]
var _queue: Array = []
var _left := INF
var _quiet := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.bus = "Music"
		p.volume_db = -80.0
		add_child(p)
		_players.append(p)


func menus() -> void:
	if current != MENU:
		_play(MENU)
		_left = INF


## Off we go. A race starting again straight away keeps the track that's on.
func drive() -> void:
	if current == "" or current == MENU:
		skip()


func skip() -> void:
	if _queue.is_empty():
		_queue = DRIVING.duplicate()
		_queue.shuffle()
		if _queue[0] == current:
			_queue.reverse()
	_play(_queue.pop_front())
	_left = _players[_use].stream.get_length() * ROUNDS
	now_playing.emit(title())


func title() -> String:
	return current.capitalize()


func _play(track: String) -> void:
	current = track
	_use = 1 - _use
	_players[_use].stream = load("res://music/%s.ogg" % track)
	_gain[_use] = 0.0
	_players[_use].play()


func _process(delta: float) -> void:
	_quiet = move_toward(_quiet, 1.0 if get_tree().paused and current != MENU else 0.0, delta * 3.0)
	for i in 2:
		_gain[i] = move_toward(_gain[i], 1.0 if i == _use and current != "" else 0.0, delta / FADE)
		_players[i].volume_db = lerpf(level_db, paused_db, _quiet) + linear_to_db(maxf(sin(_gain[i] * PI * 0.5), 0.0001))
		if _gain[i] <= 0.0 and i != _use and _players[i].playing:
			_players[i].stop()
	if not get_tree().paused:
		_left -= delta
		if _left <= FADE:
			skip()
