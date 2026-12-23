class_name Spray
extends CPUParticles3D
## Water (or snow) thrown up behind a car's wheels. Hidden, and costing nothing, when it's
## dry or the car is slow.

var car: Node3D

static var _mist: StandardMaterial3D


func _ready() -> void:
	if _mist == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 0.8), Color(1, 1, 1, 0.35), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 32
		t.height = 32
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_mist = StandardMaterial3D.new()
		_mist.albedo_texture = t
		_mist.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mist.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mist.vertex_color_use_as_albedo = true
		_mist.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_mist.billboard_keep_scale = true
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	q.material = _mist
	mesh = q
	amount = 14
	lifetime = 0.5
	local_coords = false
	emitting = false
	visible = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	direction = Vector3(0, 0.55, 1)
	spread = 16.0
	gravity = Vector3(0, -3.0, 0)
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.35))
	grow.add_point(Vector2(1, 1.0))
	scale_amount_curve = grow


func _process(_delta: float) -> void:
	var on: bool = Weather.index >= 2 and car.grounded and absf(car.speed) > 9.0
	if on == emitting:
		return
	emitting = on
	if on:
		visible = true
		var snow := Weather.index == 3
		var dim := 0.4 if car._headlights_on and Weather.index == 2 else 0.85
		color = Color(dim, dim, dim, 0.5 if snow else 0.26)
		position = Vector3(0, 0.25, car.half_length() * 0.75)
		emission_box_extents = Vector3(car.stats.body_size.x * 0.45, 0.05, 0.2)
		initial_velocity_min = 2.0
		initial_velocity_max = 5.0
		scale_amount_min = 0.8
		scale_amount_max = 1.5
