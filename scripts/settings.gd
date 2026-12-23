class_name Settings
extends RefCounted
## Player settings from the Options screen, stored with SaveData and applied at startup.

const BUSES := ["Music", "Engine", "Effects"]


## Creates the Music, Engine and Effects audio buses (once) and applies every saved setting.
static func apply_all() -> void:
	for b in BUSES:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, "Master")
	for b in ["Master"] + BUSES:
		set_volume(b, volume(b))
	set_fullscreen(fullscreen())
	set_vsync(vsync())


## 0.0 to 1.0
static func volume(bus: String) -> float:
	return float(SaveData.setting("volume_" + bus, 0.8))


static func set_volume(bus: String, v: float) -> void:
	SaveData.set_setting("volume_" + bus, v)
	var i := AudioServer.get_bus_index(bus)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(i, v <= 0.001)


static func fullscreen() -> bool:
	return bool(SaveData.setting("fullscreen", false))


static func set_fullscreen(on: bool) -> void:
	SaveData.set_setting("fullscreen", on)
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)


static func vsync() -> bool:
	return bool(SaveData.setting("vsync", true))


static func set_vsync(on: bool) -> void:
	SaveData.set_setting("vsync", on)
	DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if on else DisplayServer.VSYNC_DISABLED)
