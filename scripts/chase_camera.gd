extends Camera3D
## Follows the car. Press C (or Back on a gamepad) to cycle views,
## like the original's near chase, far chase and in-car cameras.

const UP := Vector3.UP
const VIEWS := [
	{"name": "Near chase", "dist": 7.0, "height": 2.4, "look": 1.1},
	{"name": "Far chase", "dist": 12.5, "height": 4.6, "look": 1.4},
	{"name": "Hood", "dist": 0.0, "height": 0.0, "look": 0.0},
]

var car: Node3D
var view := 0
var _shake := 0.0


## A thump. `hit`: speed lost in it (m/s).
func shake(hit: float) -> void:
	_shake = maxf(_shake, clampf((hit - 2.0) * 0.02, 0.0, 0.3))


func snap() -> void:
	_follow(1.0, true)
	reset_physics_interpolation()


func _physics_process(delta: float) -> void:
	if car == null or car.stats == null:
		return
	if Input.is_action_just_pressed("camera"):
		view = (view + 1) % VIEWS.size()
	_follow(delta, false)
	if _shake > 0.003:
		global_position += global_basis.x * randf_range(-_shake, _shake) + global_basis.y * randf_range(-_shake, _shake)
		_shake *= exp(-9.0 * delta)


func _follow(delta: float, instant: bool) -> void:
	var m: Transform3D = car.model.global_transform
	var fwd: Vector3 = car.forward()
	var scale_k: float = car.stats.camera_scale
	var speed_ratio := clampf(absf(car.speed) / car.top_speed(), 0.0, 1.0)
	var v: Dictionary = VIEWS[view]

	if v["dist"] == 0.0:
		# Hood cam: just above the bonnet, looking straight ahead.
		var s: CarStats = car.stats
		var height := s.ground_clearance + s.body_size.y + 0.35
		var pos := m.origin + m.basis.y * height + fwd * (s.body_size.z * 0.15)
		global_transform = Transform3D(m.basis, pos)
		fov = 75.0 + 10.0 * speed_ratio
		return

	var target: Vector3 = m.origin + UP * float(v["look"]) * scale_k
	var desired: Vector3 = m.origin - fwd * v["dist"] * scale_k + UP * v["height"] * scale_k
	# Pull in if a building is between the car and the camera.
	# Only the city itself (layer 1) pulls the camera in; trees and the car don't,
	# or the camera would jump every time a trunk passed between it and the car.
	var query := PhysicsRayQueryParameters3D.create(target, desired, 1)
	query.exclude = [car.ball.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		desired = hit.position + (target - hit.position).normalized() * 0.5

	var t := 1.0 if instant else 1.0 - exp(-7.0 * delta)
	global_position = global_position.lerp(desired, t)
	if global_position.distance_to(target) > 0.1:
		look_at(target + fwd * 4.0, UP)
	var want_fov := 68.0 + 16.0 * speed_ratio
	fov = want_fov if instant else lerpf(fov, want_fov, 1.0 - exp(-3.0 * delta))
