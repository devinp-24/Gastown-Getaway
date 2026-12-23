class_name Showroom
extends SubViewportContainer
## The vehicle screen's turntable: the car slowly rotating on a lit platform in its own
## little 3D studio, so you see it from every side. Drag with the mouse (or the right
## stick) to spin it yourself; it carries on turning by itself after a moment.

const CAR_SCENE := preload("res://scenes/car.tscn")
const SPIN := 0.42  # radians a second

var angle := 0.6
## Turn by itself (off for screenshots from a set angle).
var spin := true
var accent := UiKit.GREEN
var _viewport: SubViewport
var _stage: Node3D
var _car: Node3D
var _cam: Camera3D
var _rim: StandardMaterial3D
var _dragging := false
var _idle := 0.0
var _env: Environment
static var _dark: StandardMaterial3D


func _ready() -> void:
	stretch = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.transparent_bg = false
	_viewport.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_viewport)
	_build_stage()


func _build_stage() -> void:
	_stage = Node3D.new()
	_viewport.add_child(_stage)

	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = accent.darkened(0.72)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.75, 0.8, 0.9)
	_env.ambient_light_energy = 0.55
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.glow_enabled = true
	_env.glow_intensity = 0.5
	_env.fog_enabled = true
	_env.fog_light_color = accent.darkened(0.72)
	_env.fog_density = 0.025
	var we := WorldEnvironment.new()
	we.environment = _env
	_stage.add_child(we)

	# Key light with shadows, a cool fill and a warm rim.
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-50, 35, 0)
	key.light_energy = 1.25
	key.shadow_enabled = true
	key.directional_shadow_max_distance = 40.0
	_stage.add_child(key)
	var fill := OmniLight3D.new()
	fill.position = Vector3(-7, 4, 6)
	fill.omni_range = 30.0
	fill.light_color = Color(0.6, 0.75, 1.0)
	fill.light_energy = 1.2
	_stage.add_child(fill)
	var rim := OmniLight3D.new()
	rim.position = Vector3(6, 5, -8)
	rim.omni_range = 30.0
	rim.light_color = Color(1.0, 0.8, 0.55)
	rim.light_energy = 1.6
	_stage.add_child(rim)

	# The turntable: a dark glossy disc with a glowing rim, on a big floor.
	var floor_mi := MeshInstance3D.new()
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(120, 120)
	floor_mi.mesh = floor_mesh
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = accent.darkened(0.78)
	floor_mat.roughness = 0.6
	floor_mi.material_override = floor_mat
	_stage.add_child(floor_mi)
	var disc := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 0.12
	cyl.radial_segments = 64
	disc.mesh = cyl
	var disc_mat := StandardMaterial3D.new()
	disc_mat.albedo_color = Color(0.1, 0.11, 0.12)
	disc_mat.roughness = 0.2
	disc_mat.metallic = 0.4
	disc.material_override = disc_mat
	disc.position.y = 0.06
	disc.name = "Disc"
	_stage.add_child(disc)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.985
	torus.outer_radius = 1.0
	torus.rings = 64
	ring.mesh = torus
	_rim = StandardMaterial3D.new()
	_rim.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rim.albedo_color = UiKit.YELLOW
	_rim.emission_enabled = true
	_rim.emission = UiKit.YELLOW
	_rim.emission_energy_multiplier = 2.0
	ring.material_override = _rim
	ring.position.y = 0.12
	ring.name = "Ring"
	_stage.add_child(ring)

	_cam = Camera3D.new()
	_cam.fov = 36.0
	_cam.current = true
	_stage.add_child(_cam)


## Show this car, in this paint (alpha 0 = its own colour).
func show_car(stats: CarStats, paint := Color(0, 0, 0, 0)) -> void:
	if _car:
		_car.queue_free()
	_car = CAR_SCENE.instantiate()
	_car.display_only = true
	_car.paint_override = paint
	_viewport.add_child(_car)
	_car.spawn(Transform3D(Basis(Vector3.UP, angle), Vector3(0, 0.12, 0)), stats)
	_car.set_headlights(true)
	if stats.emergency_lights:
		_car.toggle_siren()  # flashers on show (silent: no engine sound here)
	_frame()


func set_paint(paint: Color) -> void:
	if _car:
		_car.set_paint(paint)


## Just its shape, in the dark: a car you haven't earned yet.
func set_locked(on: bool) -> void:
	if _car == null or not on:
		return
	if _dark == null:
		_dark = StandardMaterial3D.new()
		_dark.albedo_color = Color(0.02, 0.025, 0.03)
		_dark.roughness = 0.35
		_dark.metallic_specular = 0.5
	for m in _car.model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			mi.set_surface_override_material(i, _dark)
	_car.set_headlights(false)


## Fit the platform and camera to the car's size (a bus needs a lot more room).
func _frame() -> void:
	var box := AABB()
	var first := true
	for mi in _car.model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var b: AABB = _car.model.global_transform.affine_inverse() * m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var length := maxf(box.size.z, box.size.x)
	var radius := length * 0.5 + 0.6
	var disc := _stage.get_node("Disc") as MeshInstance3D
	disc.scale = Vector3(radius, 1, radius)
	(_stage.get_node("Ring") as Node3D).scale = Vector3(radius, 1, radius)
	var height := maxf(box.size.y, 1.0)
	var dist := radius * 2.0 + height * 0.5
	_cam.position = Vector3(dist * 0.62, height * 0.5 + dist * 0.17, dist * 0.78)
	_cam.look_at(Vector3(0, height * 0.38, 0), Vector3.UP)
	_cam.far = dist * 6.0


func _process(delta: float) -> void:
	if _car == null:
		return
	var stick := Input.get_joy_axis(0, JOY_AXIS_RIGHT_X) if Input.get_connected_joypads().size() > 0 else 0.0
	if absf(stick) > 0.2:
		angle += stick * delta * 2.5
		_idle = 0.0
	elif not _dragging and spin:
		_idle += delta
		# Ease back into turning on its own after you let go.
		angle += SPIN * delta * clampf((_idle - 1.2) / 1.0, 0.0, 1.0)
	_car.model.global_transform = Transform3D(Basis(Vector3.UP, angle), Vector3(0, 0.12, 0))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		_idle = 0.0
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		angle += event.relative.x * 0.012
		accept_event()


## The car on the turntable (for tests).
func car() -> Node3D:
	return _car
