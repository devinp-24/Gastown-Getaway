extends Node3D
## Arcade "sphere car".
##
## Physics: an invisible, frictionless ball (Ball, a RigidBody3D) slides around
## the world. We push it with forces each physics tick and cancel some of its
## sideways motion so it grips the road - less grip means more drift.
##
## Visuals: the car body (Model) is not simulated at all. It just sits on top of
## the ball, faces `heading`, leans into turns and spins its wheels.
##
## Short "bumper" rays stop the long car body from sliding into walls, since the
## ball alone is much shorter than the car.

signal stats_changed(stats: CarStats)
## Emitted after the car is moved instantly (spawn, reset), so the camera can follow.
signal teleported

const MPH := 2.23694
const UP := Vector3.UP

var stats: CarStats
## Yaw in radians. 0 = facing -Z (north on the minimap).
var heading := 0.0
## Signed forward speed in m/s (negative when reversing).
var speed := 0.0
## 0..1, how hard the player is on the throttle (drives the engine sound).
var throttle_amount := 0.0
var grounded := false
var ground_normal := Vector3.UP
var _steer := 0.0
var _lean := 0.0
var _pitch := 0.0
var _last_speed := 0.0
var _wheels: Array = []  # [steer_pivot: Node3D, spin: Node3D, is_front: bool]
var _body_pivot: Node3D
## Off during a race countdown and after the finish.
var controls_enabled := true
## Half the body length, for the wall bumpers (from stats or the custom model).
var _half_length := 2.0
var _light_materials: Array[StandardMaterial3D] = []
var _headlights: Array[SpotLight3D] = []
var _headlights_on := false
var _spawn := Transform3D.IDENTITY
## Optional: func(pos: Vector3, heading: float) -> {pos, heading} giving the
## nearest point on a road. Set by the city so resets land you on a street.
var road_finder: Callable
## Paint colour chosen in the menus (alpha 0 = the car's own colour).
var paint_override := Color(0, 0, 0, 0)
## For the showroom: a frozen car that only shows its model.
var display_only := false

@onready var ball: RigidBody3D = $Ball
@onready var model: Node3D = $Model
@onready var _shape: CollisionShape3D = $Ball/CollisionShape3D


func _ready() -> void:
	# Ball and model move freely in world space, independent of this node.
	ball.top_level = true
	model.top_level = true
	if display_only:
		ball.freeze = true
		ball.collision_layer = 0
		ball.collision_mask = 0
		set_physics_process(false)


## Places the car at `at` (on the ground, facing its -Z) using `new_stats`.
func spawn(at: Transform3D, new_stats: CarStats) -> void:
	_spawn = at
	set_stats(new_stats)
	_teleport(at.origin, atan2(at.basis.z.x, at.basis.z.z))


func set_stats(new_stats: CarStats) -> void:
	stats = new_stats
	var sphere := SphereShape3D.new()
	sphere.radius = stats.ball_radius
	_shape.shape = sphere
	ball.mass = stats.mass
	_build_model()
	stats_changed.emit(stats)


## Repaint the car (alpha 0 = back to its own colour). Keeps position and lights.
func set_paint(c: Color) -> void:
	paint_override = c
	var t := model.global_transform
	_build_model()
	model.global_transform = t
	set_headlights(_headlights_on)


## Swap to a different car in place (keeps position and heading).
func swap_stats(new_stats: CarStats) -> void:
	var ground_pos := ball.global_position - UP * stats.ball_radius
	set_stats(new_stats)
	_teleport(ground_pos + UP * 0.5, heading)


## Back to the starting point.
func respawn() -> void:
	_teleport(_spawn.origin, atan2(_spawn.basis.z.x, _spawn.basis.z.z))


## Puts the car back on its wheels on the nearest road, like Midtown Madness' reset.
func reset_upright() -> void:
	var pos := ball.global_position
	if road_finder.is_valid():
		var d: Dictionary = road_finder.call(pos, heading)
		var p: Vector3 = d["pos"]
		_teleport(_surface_below(Vector3(p.x, pos.y + 25.0, p.z)), d["heading"])
	elif pos.y < -3.0:
		respawn()
	else:
		_teleport(Vector3(pos.x, maxf(pos.y, 0.0) + 1.0, pos.z), heading)


## The first solid surface below `from` (a bridge deck, the street...).
func _surface_below(from: Vector3) -> Vector3:
	var query := PhysicsRayQueryParameters3D.create(from, from - UP * 200.0)
	query.exclude = [ball.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit.position if not hit.is_empty() else Vector3(from.x, 0.0, from.z)


func _teleport(ground_pos: Vector3, yaw: float) -> void:
	heading = yaw
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.global_position = ground_pos + UP * (stats.ball_radius + 0.05)
	speed = 0.0
	_steer = 0.0
	model.global_transform = Transform3D(Basis(UP, heading), ground_pos)
	ball.reset_physics_interpolation()
	model.reset_physics_interpolation()
	teleported.emit()


## Real headlights for night driving.
func set_headlights(on: bool) -> void:
	_headlights_on = on
	for l in _headlights:
		l.visible = on
	for m in _light_materials:
		m.emission_energy_multiplier = 3.0 if on else 1.2


func forward() -> Vector3:
	return Vector3(-sin(heading), 0.0, -cos(heading))


func right() -> Vector3:
	return Vector3(cos(heading), 0.0, -sin(heading))


func top_speed() -> float:
	return stats.top_speed_mph / MPH


## 0..1 pretend engine revs, stepping through gears as speed rises.
func engine_rpm() -> float:
	var s := clampf(absf(speed) / top_speed(), 0.0, 1.0)
	var g := float(stats.gears)
	var gear := minf(floorf(s * g), g - 1.0)
	var within := s * g - gear
	var rpm := 0.25 + 0.75 * within * (0.85 if gear > 0.0 else 1.0)
	return maxf(rpm, 0.2 + 0.35 * throttle_amount * (1.0 - s))


func _physics_process(delta: float) -> void:
	if stats == null:
		return

	var throttle := Input.get_action_strength("accelerate")
	var brake := Input.get_action_strength("brake")
	var steer_in := Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
	var handbrake := Input.is_action_pressed("handbrake")
	if not controls_enabled:
		throttle = 0.0
		brake = 0.0
		steer_in = 0.0
		handbrake = true
	elif Input.is_action_just_pressed("reset_car"):
		reset_upright()
		return
	throttle_amount = throttle

	var fwd := forward()
	var rgt := right()
	var vel := ball.linear_velocity
	speed = vel.dot(fwd)
	var lateral := vel.dot(rgt)
	var top := top_speed()
	_check_ground()

	var force := Vector3.ZERO
	if grounded:
		# Throttle: strong at low speed, fading out toward top speed.
		if throttle > 0.0:
			if speed < -0.5:
				force += fwd * stats.brake_strength * throttle
			else:
				var room := clampf(1.0 - speed / top, 0.0, 1.0)
				force += fwd * stats.acceleration * throttle * sqrt(room)
		# Brake, then reverse once stopped.
		if brake > 0.0:
			if speed > 0.5:
				force -= fwd * stats.brake_strength * brake
			else:
				var rev_top := stats.reverse_speed_mph / MPH
				var room_r := clampf(1.0 + speed / rev_top, 0.0, 1.0)
				force -= fwd * stats.acceleration * 0.7 * brake * room_r
		# Rolling resistance and air drag.
		force -= fwd * (speed * 0.08 + signf(speed) * 0.4)
		# Grip: cancel sideways sliding. Handbrake lets the back step out.
		var grip := stats.handbrake_grip if handbrake else stats.grip
		force -= rgt * lateral * grip
		if handbrake:
			force -= fwd * signf(speed) * minf(absf(speed) * 2.0, 6.0)
		# Settle to a stop instead of creeping.
		if throttle == 0.0 and brake == 0.0 and absf(speed) < 0.6:
			force -= Vector3(vel.x, 0.0, vel.z) * 4.0
	ball.apply_central_force(force * ball.mass)

	# Steering turns the heading directly - classic arcade handling.
	_steer = move_toward(_steer, steer_in, delta * 4.0)
	# Turning circle limits slow-speed turns; steer_rate caps fast ones.
	var min_radius := stats.wheelbase * 2.2
	var high_speed_damp := lerpf(1.0, 0.55, clampf(absf(speed) / top, 0.0, 1.0))
	var max_yaw := minf(stats.steer_rate * high_speed_damp, absf(speed) / min_radius)
	var yaw_rate := _steer * max_yaw
	if speed < -0.1:
		yaw_rate = -yaw_rate
	if handbrake:
		yaw_rate *= 1.5
	if not grounded:
		yaw_rate *= 0.25
	heading = wrapf(heading + yaw_rate * delta, -PI, PI)

	_apply_bumpers()
	_update_model(delta, lateral)
	if ball.global_position.y < -3.5:
		reset_upright()  # fell in the water: back to the nearest road


func _check_ground() -> void:
	var space := get_world_3d().direct_space_state
	var from := ball.global_position
	var query := PhysicsRayQueryParameters3D.create(from, from - UP * (stats.ball_radius + 0.35))
	query.exclude = [ball.get_rid()]
	var hit := space.intersect_ray(query)
	grounded = not hit.is_empty()
	ground_normal = hit.normal if grounded else UP


## Rays from the ball out to the ends of the car body. If the body would poke
## into a wall, kill the speed toward it and nudge the ball back.
func _apply_bumpers() -> void:
	var space := get_world_3d().direct_space_state
	var half_len := _half_length
	var half_w := stats.body_size.x * 0.4
	var fwd := forward()
	var rgt := right()
	var center := ball.global_position + UP * 0.25
	var probes := [[0.0, 1.0], [-half_w, 1.0], [half_w, 1.0], [0.0, -1.0]]
	for p in probes:
		var dir: Vector3 = fwd * p[1]
		var from: Vector3 = center + rgt * p[0]
		var query := PhysicsRayQueryParameters3D.create(from, from + dir * half_len)
		query.exclude = [ball.get_rid()]
		var hit := space.intersect_ray(query)
		if hit.is_empty() or hit.normal.dot(UP) > 0.6:
			continue  # nothing there, or it's a ramp we can drive up
		# Stop moving into the wall, and ease back out if the nose is inside it.
		# (Moving the body directly here used to make the car jitter and hop.)
		var into := ball.linear_velocity.dot(dir)
		if into > 0.0:
			ball.linear_velocity -= dir * into * 0.9
		var depth: float = half_len - from.distance_to(hit.position)
		if depth > 0.05:
			ball.linear_velocity -= dir * minf(depth * 3.0, 4.0)


func _update_model(delta: float, lateral: float) -> void:
	var ground_pos := ball.global_position - UP * stats.ball_radius
	model.global_position = ground_pos
	# Face heading, tilted to match the ground (ramps).
	var yaw := Basis(UP, heading)
	var target_up := ground_normal if grounded else UP
	var tilt := Basis(Quaternion(UP, target_up))
	var target := Quaternion(tilt * yaw)
	var current := model.global_basis.get_rotation_quaternion()
	model.global_basis = Basis(current.slerp(target, clampf(delta * 12.0, 0.0, 1.0)))

	# Body lean (roll) into corners and pitch under braking/acceleration.
	var accel := (speed - _last_speed) / maxf(delta, 0.0001)
	_last_speed = speed
	var lean_target := clampf(-lateral * 0.015 - _steer * absf(speed) * 0.004, -0.12, 0.12)
	var pitch_target := clampf(accel * 0.006, -0.08, 0.08)
	_lean = lerpf(_lean, lean_target, clampf(delta * 6.0, 0.0, 1.0))
	_pitch = lerpf(_pitch, pitch_target, clampf(delta * 6.0, 0.0, 1.0))
	_body_pivot.rotation = Vector3(_pitch, 0.0, _lean)

	# Wheels: spin with speed, front wheels steer.
	var spin := speed / stats.wheel_radius * delta
	for w in _wheels:
		var steer_pivot: Node3D = w[0]
		var spinner: Node3D = w[1]
		spinner.rotation.x -= spin
		if w[2]:
			steer_pivot.rotation.y = _steer * 0.45


# --- Building the placeholder car model out of boxes -------------------------

func _build_model() -> void:
	for c in model.get_children():
		c.queue_free()
	_wheels.clear()
	_light_materials.clear()
	_body_pivot = Node3D.new()
	_body_pivot.name = "Body"
	model.add_child(_body_pivot)

	var s := stats
	_half_length = s.body_size.z * 0.5
	if s.model:
		_build_custom_model()
		return
	var paint := _mat(paint_override if paint_override.a > 0.0 else s.body_color, 0.35, 0.3)
	var trim := _mat(s.trim_color, 0.7, 0.0)
	var glass := _mat(Color(0.08, 0.11, 0.15), 0.08, 0.6)
	var base_y := s.ground_clearance

	# Main body.
	_box(_body_pivot, Vector3(0, base_y + s.body_size.y * 0.5, 0), s.body_size, paint)
	# Bumpers.
	var bumper := Vector3(s.body_size.x + 0.04, 0.18, 0.2)
	_box(_body_pivot, Vector3(0, base_y + 0.12, -s.body_size.z * 0.5), bumper, trim)
	_box(_body_pivot, Vector3(0, base_y + 0.12, s.body_size.z * 0.5), bumper, trim)

	var roof_top := base_y + s.body_size.y
	if s.cabin_size.y > 0.0:
		# Cabin: glass box with a painted roof.
		var cab_center := Vector3(0, base_y + s.body_size.y + s.cabin_size.y * 0.5, s.cabin_offset_z)
		_box(_body_pivot, cab_center, s.cabin_size, glass)
		var roof := Vector3(s.cabin_size.x + 0.02, 0.08, s.cabin_size.z * 0.82)
		_box(_body_pivot, cab_center + Vector3(0, s.cabin_size.y * 0.5, 0), roof, paint)
		roof_top += s.cabin_size.y
	if s.glass_band:
		var band := Vector3(s.body_size.x + 0.03, s.body_size.y * 0.3, s.body_size.z * 0.86)
		_box(_body_pivot, Vector3(0, base_y + s.body_size.y * 0.68, -s.body_size.z * 0.02), band, glass)
		var windshield := Vector3(s.body_size.x * 0.9, s.body_size.y * 0.45, 0.06)
		_box(_body_pivot, Vector3(0, base_y + s.body_size.y * 0.62, -s.body_size.z * 0.5 - 0.01), windshield, glass)
		var rear := Vector3(s.body_size.x * 0.8, s.body_size.y * 0.25, 0.06)
		_box(_body_pivot, Vector3(0, base_y + s.body_size.y * 0.7, s.body_size.z * 0.5 + 0.01), rear, glass)
		var stripe := Vector3(s.body_size.x + 0.025, s.body_size.y * 0.08, s.body_size.z * 0.98)
		_box(_body_pivot, Vector3(0, base_y + s.body_size.y * 0.42, 0), stripe, trim)

	# Lights.
	var head := _emissive(Color(1.0, 0.95, 0.8), 2.0)
	var tail := _emissive(Color(0.9, 0.05, 0.05), 1.5)
	var lx := s.body_size.x * 0.5 - 0.3
	var ly := base_y + s.body_size.y * 0.6
	for side in [-1.0, 1.0]:
		_box(_body_pivot, Vector3(side * lx, ly, -s.body_size.z * 0.5 - 0.01), Vector3(0.32, 0.14, 0.04), head)
		_box(_body_pivot, Vector3(side * lx, ly, s.body_size.z * 0.5 + 0.01), Vector3(0.32, 0.12, 0.04), tail)

	# Wheels.
	var tyre := _mat(Color(0.06, 0.06, 0.06), 0.9, 0.0)
	var hub := _mat(Color(0.7, 0.7, 0.72), 0.3, 0.8)
	var wx := s.body_size.x * 0.5 - s.wheel_width * 0.35
	for axle in [-1.0, 1.0]:
		for side in [-1.0, 1.0]:
			var steer_pivot := Node3D.new()
			steer_pivot.position = Vector3(side * wx, s.wheel_radius, axle * s.wheelbase * 0.5)
			model.add_child(steer_pivot)
			var spinner := Node3D.new()
			steer_pivot.add_child(spinner)
			var tyre_mesh := CylinderMesh.new()
			tyre_mesh.top_radius = s.wheel_radius
			tyre_mesh.bottom_radius = s.wheel_radius
			tyre_mesh.height = s.wheel_width
			tyre_mesh.radial_segments = 14
			tyre_mesh.rings = 1
			var t := MeshInstance3D.new()
			t.mesh = tyre_mesh
			t.material_override = tyre
			t.rotation.z = PI * 0.5
			spinner.add_child(t)
			# Hub cap off-centre so you can see the wheel spin.
			_box(spinner, Vector3(side * (s.wheel_width * 0.5 + 0.01), 0, 0),
					Vector3(0.02, s.wheel_radius * 1.1, s.wheel_radius * 0.35), hub)
			_wheels.append([steer_pivot, spinner, axle < 0.0])

	# Headlights (two spotlights, only switched on at night).
	_headlights.clear()
	for side in [-1.0, 1.0]:
		var spot := SpotLight3D.new()
		spot.position = Vector3(side * lx, ly, -s.body_size.z * 0.5 - 0.2)
		spot.rotation.x = deg_to_rad(-6)
		spot.light_color = Color(1.0, 0.95, 0.85)
		spot.light_energy = 4.0
		spot.spot_range = 45.0
		spot.spot_angle = 28.0
		spot.spot_attenuation = 0.8
		spot.shadow_enabled = false
		spot.visible = _headlights_on
		_body_pivot.add_child(spot)
		_headlights.append(spot)

	# Fake blob shadow keeps the car grounded visually even when far from the sun's shadow range.
	var blob := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(s.body_size.x * 1.1, s.body_size.z * 1.05)
	quad.orientation = PlaneMesh.FACE_Y
	blob.mesh = quad
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0, 0, 0, 0.35)
	bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blob.material_override = bm
	blob.position.y = 0.03
	blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	model.add_child(blob)


## Uses a .glb model (see cars/models/README.md): wheels named wheel_fl/fr/rl/rr spin
## and steer; materials named paint / lights_front / lights_rear are recognised.
func _build_custom_model() -> void:
	var s := stats
	var inst: Node3D = s.model.instantiate()
	_body_pivot.add_child(inst)
	# Size of the body from the model itself (for the wall bumpers and headlights).
	var box := AABB()
	var first := true
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var aabb := inst.global_transform.affine_inverse() * m.global_transform * m.get_aabb()
		box = aabb if first else box.merge(aabb)
		first = false
		for i in m.mesh.get_surface_count():
			var mat := m.get_active_material(i)
			if mat == null:
				continue
			var nm := mat.resource_name.to_lower()
			if nm.begins_with("paint"):
				# Glossy, not metallic: with no reflections to show, metallic paint only
				# mirrors the sky and turns a white car blue-grey in the shade.
				var p := (mat.duplicate() as StandardMaterial3D)
				if paint_override.a > 0.0:
					p.albedo_color = paint_override
				elif s.recolor_paint:
					p.albedo_color = s.body_color
				p.metallic = 0.0
				p.roughness = clampf(p.roughness, 0.3, 0.5)
				p.metallic_specular = 0.6
				m.set_surface_override_material(i, p)
			elif nm.begins_with("lights_front") or nm.begins_with("lights_rear"):
				var l := (mat.duplicate() as StandardMaterial3D)
				l.emission_enabled = true
				l.emission = l.albedo_color
				l.emission_energy_multiplier = 3.0 if _headlights_on else 1.2
				m.set_surface_override_material(i, l)
				_light_materials.append(l)
	if not first:
		_half_length = box.size.z * 0.5
	# Wheels: move each into a steer pivot + spinner so they turn and roll.
	for key in ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]:
		var w := inst.find_child(key, true, false) as Node3D
		if w == null:
			continue
		var steer_pivot := Node3D.new()
		var at: Vector3 = model.global_transform.affine_inverse() * w.global_position
		steer_pivot.position = at
		model.add_child(steer_pivot)
		var spinner := Node3D.new()
		steer_pivot.add_child(spinner)
		var xf := w.global_transform
		w.get_parent().remove_child(w)
		spinner.add_child(w)
		w.global_transform = xf
		_wheels.append([steer_pivot, spinner, key.ends_with("fl") or key.ends_with("fr")])
	# Headlights at the front of the model.
	_headlights.clear()
	var front := box.position.z if not first else -s.body_size.z * 0.5
	for side in [-1.0, 1.0]:
		var spot := SpotLight3D.new()
		spot.position = Vector3(side * box.size.x * 0.3, box.position.y + box.size.y * 0.35, front - 0.2)
		spot.rotation.x = deg_to_rad(-6)
		spot.light_color = Color(1.0, 0.95, 0.85)
		spot.light_energy = 4.0
		spot.spot_range = 45.0
		spot.spot_angle = 28.0
		spot.visible = _headlights_on
		_body_pivot.add_child(spot)
		_headlights.append(spot)


func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	m.material_override = mat
	m.position = pos
	parent.add_child(m)


func _mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _emissive(c: Color, energy: float) -> StandardMaterial3D:
	var m := _mat(c, 0.4, 0.0)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m
