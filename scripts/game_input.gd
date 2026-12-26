extends Node
## Autoload that registers every input action in code, so keyboard and gamepad
## controls work without hand-editing the Input Map. If you add an action with
## the same name in Project Settings > Input Map, that one wins.


func _ready() -> void:
	# name, keyboard keys, gamepad buttons, gamepad axes [axis, direction]
	_add("accelerate", [KEY_W, KEY_UP], [JOY_BUTTON_A], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]])
	_add("brake", [KEY_S, KEY_DOWN], [JOY_BUTTON_X], [[JOY_AXIS_TRIGGER_LEFT, 1.0]])
	_add("steer_left", [KEY_A, KEY_LEFT], [JOY_BUTTON_DPAD_LEFT], [[JOY_AXIS_LEFT_X, -1.0]])
	_add("steer_right", [KEY_D, KEY_RIGHT], [JOY_BUTTON_DPAD_RIGHT], [[JOY_AXIS_LEFT_X, 1.0]])
	_add("handbrake", [KEY_SPACE], [JOY_BUTTON_B], [])
	_add("horn", [KEY_H], [JOY_BUTTON_LEFT_STICK], [])
	_add("reset_car", [KEY_R], [JOY_BUTTON_Y], [])
	_add("restart_race", [KEY_BACKSPACE], [JOY_BUTTON_LEFT_SHOULDER], [])  # hold it
	_add("take_car", [KEY_E, KEY_ENTER], [JOY_BUTTON_Y], [])  # on the rooftop menu
	_add("camera", [KEY_C], [JOY_BUTTON_BACK], [])
	_add("next_car", [KEY_TAB], [JOY_BUTTON_RIGHT_SHOULDER], [])
	_add("toggle_help", [KEY_F1], [], [])
	_add("show_fps", [KEY_F3], [JOY_BUTTON_RIGHT_STICK], [])
	_add("time_of_day", [KEY_T], [JOY_BUTTON_DPAD_UP], [])
	_add("weather", [KEY_Y], [], [])
	_add("next_track", [KEY_N], [], [])
	_add("map", [KEY_M], [JOY_BUTTON_DPAD_DOWN], [])
	_add("pause", [KEY_ESCAPE], [JOY_BUTTON_START], [])


func _add(action: StringName, keys: Array, buttons: Array, axes: Array) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for k in keys:
		var e := InputEventKey.new()
		e.physical_keycode = k
		InputMap.action_add_event(action, e)
	for b in buttons:
		var e := InputEventJoypadButton.new()
		e.button_index = b
		InputMap.action_add_event(action, e)
	for a in axes:
		var e := InputEventJoypadMotion.new()
		e.axis = a[0]
		e.axis_value = a[1]
		InputMap.action_add_event(action, e)
