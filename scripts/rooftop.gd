class_name Rooftop
extends Node3D
## The main menu, as a place: the top of a Gastown parkade at night, with your car on it.
## You drive from the moment the game opens. Glowing bays along the edge are the menu:
## drive into one to open it. Your cars are parked down the sides (pull up to one to take
## it) and the ones you haven't earned sit under covers. The ramp leads out of the game.
##
## It hangs over the real city by the Steam Clock, looking west at Harbour Centre, and only
## exists while the menus are open. Local axes: x = right, -z = towards the skyline.
## front_end.gd draws the panels; main.gd connects the two.

signal bay_entered(which: String)
signal swap_wanted(car: int)
signal ramp_taken
## The car next to you, or -1.
signal beside(car: int)

const CAR_SCENE := preload("res://scenes/car.tscn")
const WIDTH := 84.0
const DEPTH := 60.0
const BAY := Vector2(12.4, 13.0)
const BAY_Z := -17.5
## The line the neon signs stand on.
const SIGNS_Z := -27.0
const START := Vector3(0, 0, 11)
## The exit's gap in the right-hand wall.
const GAP := Vector2(-10.4, -2.6)
const RAMP := 24.0  # how far it runs out
const RAMP_DROP := 6.0
## The parked cars: the first one's place, and the space each has.
const ROW_Z := -4.6
const ROW_STEP := 4.9
## id, name, x, colour. The ids are front_end.gd's screens.
const BAYS := [
	["records", "RECORDS", -30.4, Color(1.0, 0.25, 0.55)],
	["cruise", "FREE ROAM", -15.2, Color(0.15, 1.0, 0.55)],
	["races", "RACES", 0.0, Color(1.0, 0.68, 0.1)],
	["garage", "GARAGE", 15.2, Color(0.2, 0.62, 1.0)],
	["options", "OPTIONS", 30.4, Color(0.74, 0.35, 1.0)],
]
const EXIT_RED := Color(1.0, 0.22, 0.14)

## Where it stands: over the block between Water and Cordova streets.
@export var site := Vector3(1335.0, 34.0, 452.0)
@export var facing := 93.0  # degrees; 90 = west
@export var roam_fov := 57.0
@export var panel_fov := 46.0

var car: Node3D  # the player's
var cars: Array = []  # CarStats
var paint_for: Callable  # (CarStats) -> Color
var fade: ColorRect
var sfx: Node
var view: Camera3D

enum { AWAY, ROAM, PARKED, TURNING, GONE }
var state := AWAY
## The bay whose panel is open.
var bay := ""
var current := 0  # the roster place of the car you're in

var _solids: Array[CollisionObject3D] = []
var _slots: Array[Transform3D] = []
var _parked: Array = []  # {node, body, tag} per car
var _glow := {}  # bay -> {paint, fill, curtain, sign, level}
var _armed := true  # a bay only opens once you've been out of it
var _near := -1
var _park_yaw := 0.0
var _turn_t := 0.0
var _turn_from := 0.0
var _t := 0.0
var _moved := 0.0  # 0 = the opening shot, 1 = the view you drive with
var _driven := false
var _eye := Vector3.ZERO
var _look := Vector3.ZERO
var _orbit := 0.0
var _dragging := false
var _busy := false  # fading
## All the signs along the front. In the garage they fold down as the camera goes behind them.
var _row: Node3D
var _row_up := 1.0
var _into: Node3D  # what new pieces are added to, while building
var _exit_sign: Array[Node3D] = []  # hidden while it would be in front of the Options panel's view
var _dark := 1.0  # 1 at night; the lamps hardly show by day
var _lamps: Array = []  # [light, energy]
var _boxes := {}  # material -> SurfaceTool, while building
var _shared := {}  # colour -> plain material


func _ready() -> void:
	global_position = site
	rotation_degrees.y = facing
	view = Camera3D.new()
	view.far = 16000.0
	view.near = 0.3
	view.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(view)
	view.top_level = true
	_build()
	visible = false
	_set_solid(false)


# --- Coming and going -------------------------------------------------------------------

## On to the roof. `opening`: the low shot behind the car that the game starts with.
func open(opening: bool) -> void:
	visible = true
	_set_solid(true)
	refresh_parked()
	state = ROAM
	bay = ""
	_armed = true
	_near = -1
	_driven = not opening
	_moved = 0.0 if opening else 1.0
	car.can_reset = false
	car.armour = 0.0
	car.controls_enabled = true
	_put(START, 0.0)
	view.make_current()
	_aim_camera(1.0, true)


func close() -> void:
	state = AWAY
	visible = false
	_set_solid(false)
	car.can_reset = true
	car.armour = 1.0
	car.controls_enabled = true
	for p in _parked:
		_empty(p)


## Straight to a bay, for the shortcuts: no need to drive there.
func jump(which: String) -> void:
	if _busy or state == AWAY:
		return
	_driven = true
	await _through_black(func() -> void:
		_moved = 1.0
		_put(Vector3(_bay_x(which), 0, BAY_Z), 0.0)
		_park(which)
		_aim_camera(1.0, true))


## The panel is closed: spin round and drive out.
func leave() -> void:
	if state != PARKED:
		return
	bay = ""
	_armed = false
	state = TURNING
	_turn_t = 0.0
	_turn_from = car.heading
	car.repair()


## Back to the middle of the roof (after changing your mind on the ramp, or with R).
func restart() -> void:
	if _busy:
		return
	await _through_black(func() -> void:
		state = ROAM
		bay = ""
		_armed = true
		car.controls_enabled = true
		_put(START, 0.0)
		_aim_camera(1.0, true))


## Hold the car where it is, while the shortcut bar has the keys.
func hold(on: bool) -> void:
	if state == ROAM:
		car.controls_enabled = not on


func _through_black(then: Callable) -> void:
	_busy = true
	var tw := create_tween()
	tw.tween_property(fade, "modulate:a", 1.0, 0.13)
	await tw.finished
	then.call()
	tw = create_tween()
	tw.tween_property(fade, "modulate:a", 0.0, 0.22)
	_busy = false


func _put(at: Vector3, yaw: float) -> void:
	car.repair()
	car._teleport(to_global(at), wrapf(rotation.y + yaw, -PI, PI))


func _bay_x(which: String) -> float:
	for b in BAYS:
		if b[0] == which:
			return b[2]
	return 0.0


## The car's place on the roof.
func here() -> Vector3:
	return to_local(car.model.global_position)


# --- Driving about ----------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if state == AWAY or car.stats == null:
		return
	var p := here()
	match state:
		ROAM:
			if not _driven and (car.throttle_amount > 0.05 or absf(car.speed) > 0.8 or p.distance_to(START) > 1.0):
				_driven = true
			if Input.is_action_just_pressed("reset_car") and car.controls_enabled or p.y < -RAMP_DROP - 4.0:
				restart()
				return
			var inside := ""
			for b in BAYS:
				if absf(p.x - b[2]) < BAY.x * 0.5 - 1.2 and absf(p.z - BAY_Z) < BAY.y * 0.5 - 0.8:
					inside = b[0]
			if inside == "":
				_armed = true
			elif _armed and not _busy:
				_park(inside)
			if p.x > WIDTH * 0.5 + RAMP * 0.55 and not _busy:
				state = GONE
				car.controls_enabled = false
				ramp_taken.emit()
			_look_beside(p)
		PARKED:
			# Ease into the middle of the bay, however fast you came in.
			var to: Vector3 = to_global(Vector3(_bay_x(bay), 0, BAY_Z)) - car.model.global_position
			var v: Vector3 = car.ball.linear_velocity
			var push := Vector3(to.x, 0, to.z) * 26.0 - Vector3(v.x, 0, v.z) * 10.0
			car.ball.linear_velocity = v + push * delta
			car.heading = lerp_angle(car.heading, _park_yaw, 1.0 - exp(-7.0 * delta))
		TURNING:
			_turn_t += delta / 0.7
			var out := rotation.y + PI
			car.heading = lerp_angle(_turn_from, out, smoothstep(0.0, 1.0, _turn_t))
			if _turn_t >= 1.0:
				state = ROAM
				car.controls_enabled = true


func _park(which: String) -> void:
	state = PARKED
	bay = which
	_set_near(-1)
	car.controls_enabled = false
	# Nose in, tail in or sideways: whichever is nearest to how you arrived.
	_park_yaw = rotation.y + snappedf(wrapf(car.heading - rotation.y, -PI, PI), PI * 0.5)
	_orbit = 0.0
	_glow[which]["level"] = 3.0
	bay_entered.emit(which)


## Which parked car you've pulled up to.
func _look_beside(p: Vector3) -> void:
	var best := -1
	var least := 8.0
	for i in cars.size():
		if i == current:
			continue
		var c := _slots[i].origin
		var reach: float = cars[i].body_size.z * 0.5 - 2.4  # the bus is long
		var along := _slots[i].basis.z
		var d := p.distance_to(c + along * clampf((p - c).dot(along), -reach, reach))
		if d < least:
			least = d
			best = i
	_set_near(best if absf(car.speed) < 7.0 else -1)


func _set_near(i: int) -> void:
	if i != _near:
		_near = i
		beside.emit(i)


## Take the car you're next to.
func take() -> void:
	if _near < 0 or state != ROAM or _busy:
		return
	var i := _near
	if not Garage.is_open(cars[i]):
		if sfx:
			sfx.beep()
		return
	if sfx:
		sfx.ui_select()
	_set_near(-1)
	await _through_black(func() -> void:
		swap_wanted.emit(i)
		var out := _slots[i]
		_put(out.origin, atan2(out.basis.z.x, out.basis.z.z)))


# --- The camera -------------------------------------------------------------------------

func _process(delta: float) -> void:
	if state == AWAY:
		return
	_t += delta
	_moved = move_toward(_moved, 1.0 if _driven else 0.0, delta / 1.4)
	if state == PARKED and bay == "garage" and not _dragging:
		_orbit += delta * 0.22
	_aim_camera(delta, false)
	_fold_signs()
	var clear := bay == "options" or bay == "garage"
	for n in _exit_sign:
		n.visible = not clear
	var p := here()
	for b in BAYS:
		var g: Dictionary = _glow[b[0]]
		var near := 1.0 - clampf((Vector2(p.x - b[2], p.z - BAY_Z).length() - 5.0) / 16.0, 0.0, 1.0)
		var want := 1.0 + near * 0.9 + (0.6 if bay == b[0] else 0.0)
		g["level"] = lerpf(g["level"], want, 1.0 - exp(-6.0 * delta))
		var l: float = g["level"]
		var c: Color = b[3]
		(g["paint"] as StandardMaterial3D).albedo_color = Color(c.r * l * 1.25, c.g * l * 1.25, c.b * l * 1.25)
		(g["fill"] as StandardMaterial3D).albedo_color = Color(c.r, c.g, c.b, 0.10 * l)
		(g["curtain"] as StandardMaterial3D).albedo_color = Color(c.r, c.g, c.b, clampf(0.16 + near * 0.3, 0.0, 0.6))
		(g["light"] as OmniLight3D).light_energy = 2.2 * l * _dark
		(g["sign"] as StandardMaterial3D).albedo_color = c.lerp(Color.WHITE, 0.72) * minf(1.35 + 0.3 * l, 2.0)


func _aim_camera(delta: float, now: bool) -> void:
	var m: Vector3 = to_local((car.model.get_global_transform_interpolated() if not now else car.model.global_transform).origin)
	var eye: Vector3
	var look: Vector3
	var fov := roam_fov
	if state == PARKED:
		# The car on the left, the panel on the right.
		var b := Vector3(_bay_x(bay), 0, BAY_Z)
		var long: float = car.stats.body_size.z
		var dist := 6.2 + long * (1.2 if bay == "garage" else 1.15)
		if bay == "garage":
			dist += maxf(long - 6.0, 0.0) * 1.35  # the whole bus, side on
		var a := 0.3 if bay != "garage" else 0.75 + _orbit
		var off := Vector3(sin(a) * dist, 1.0 + dist * 0.17, cos(a) * dist)
		fov = panel_fov
		var size := get_viewport().get_visible_rect().size
		var half := tan(deg_to_rad(fov * 0.5)) * size.x / maxf(size.y, 1.0)
		var side := Vector3(cos(a), 0, -sin(a))  # the camera's right
		var shift := side * half * dist * (0.6 if bay != "garage" else 0.44)
		eye = b + off + shift
		look = b + shift + Vector3.UP * (1.7 if bay != "garage" else car.stats.camera_scale * 0.7)
	else:
		# Always looking at the skyline, so every bay stays in sight whichever way you point.
		var back := clampf(m.z, -24.0, 26.0)
		var over := clampf(m.x, -36.0, 44.0)
		eye = Vector3(over * 0.5, 13.5, back * 0.55 + 29.5)
		look = Vector3(over * 0.62, 1.4, back * 0.62 - 9.0)
		if _moved < 1.0:
			var low := Vector3(3.2 + sin(_t * 0.25) * 0.9, 1.5, START.z + 8.0)
			var ahead := Vector3(-0.2, 3.4, START.z - 12.0)
			var k := smoothstep(0.0, 1.0, _moved)
			eye = low.lerp(eye, k)
			look = ahead.lerp(look, k)
	eye = to_global(eye)
	look = to_global(look)
	var f := 1.0 if now else 1.0 - exp(-(5.0 if state != PARKED else 4.0) * delta)
	_eye = _eye.lerp(eye, f)
	_look = _look.lerp(look, f)
	view.fov = lerpf(view.fov, fov, f)
	view.global_position = _eye
	view.look_at(_look, Vector3.UP)


## The garage camera goes right round the car, so it passes behind the signs. They sink out of
## its way as it gets there: a sign it's in front of can't be between it and the car.
func _fold_signs() -> void:
	var z := to_local(view.global_position).z if state != AWAY else 0.0
	_row_up = smoothstep(SIGNS_Z + 0.8, SIGNS_Z + 4.5, z) if state == PARKED and bay == "garage" else move_toward(_row_up, 1.0, 0.06)
	_row.visible = _row_up > 0.01
	_row.scale.y = maxf(_row_up, 0.01)


## Turn the camera round your car in the garage: drag, or the right stick.
func _unhandled_input(event: InputEvent) -> void:
	if state != PARKED or bay != "garage":
		_dragging = false
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	elif event is InputEventMouseMotion and _dragging:
		_orbit -= event.relative.x * 0.01


## How dark it is (0..1), for the lamps.
func set_night(night: float) -> void:
	_dark = 0.12 + 0.88 * night
	for l in _lamps:
		(l[0] as OmniLight3D).light_energy = float(l[1]) * _dark


# --- The cars ---------------------------------------------------------------------------

## Your cars where they're parked, minus the one you're in; covers over the locked ones.
func refresh_parked() -> void:
	for i in cars.size():
		var p: Dictionary = _parked[i]
		_empty(p)
		var s: CarStats = cars[i]
		var open := Garage.is_open(s)
		(p["tag"] as Label3D).text = s.display_name.to_upper() if open else "LOCKED"
		(p["tag"] as Label3D).modulate = Color(1, 1, 1, 0.75) if open else Color(1.0, 0.55, 0.4, 0.75)
		if i == current:
			continue
		var c := CAR_SCENE.instantiate()
		c.display_only = true
		c.paint_override = paint_for.call(s)
		add_child(c)
		c.spawn(global_transform * _slots[i], s)
		c.set_headlights(false)
		for n in c.model.find_children("*", "MeshInstance3D", true, false):
			(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.process_mode = Node.PROCESS_MODE_DISABLED
		p["node"] = c
		if not open:
			var box := _size_of(c)
			c.model.visible = false
			var cover := MeshInstance3D.new()
			cover.mesh = _cover(box)
			cover.material_override = _cloth()
			add_child(cover)
			cover.transform = _slots[i]
			p["cover"] = cover
		var shape := BoxShape3D.new()
		shape.size = Vector3(s.body_size.x, 2.4, s.body_size.z)
		(p["shape"] as CollisionShape3D).shape = shape
		(p["shape"] as CollisionShape3D).set_deferred("disabled", false)


func _empty(p: Dictionary) -> void:
	for k in ["node", "cover"]:
		if is_instance_valid(p.get(k)):
			p[k].queue_free()
		p[k] = null
	(p["shape"] as CollisionShape3D).set_deferred("disabled", true)


func _size_of(c: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for n in c.model.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		var b: AABB = c.model.global_transform.affine_inverse() * m.global_transform * m.get_aabb()
		if b.size.y < 0.02:
			continue  # the painted-on shadow
		box = b if first else box.merge(b)
		first = false
	return box


static var _cloth_mat: StandardMaterial3D


static func _cloth() -> StandardMaterial3D:
	if _cloth_mat == null:
		_cloth_mat = StandardMaterial3D.new()
		_cloth_mat.albedo_color = Color(0.17, 0.2, 0.3)
		_cloth_mat.roughness = 0.95
		_cloth_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _cloth_mat


## A cover thrown over a car this size: low at the ends, high over the cabin, in folds.
func _cover(box: AABB) -> ArrayMesh:
	var hw := box.size.x * 0.5 + 0.1
	var hl := box.size.z * 0.5 + 0.12
	var tall := box.end.y + 0.06
	var rng := RandomNumberGenerator.new()
	rng.seed = int(box.size.z * 1000.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	# Across the car: hem, side, shoulder, roof, and down again.
	var across := [[-1.0, 0.0], [-0.99, 0.3], [-0.95, 0.62], [-0.8, 0.84], [-0.55, 0.97], [0.0, 1.0],
			[0.55, 0.97], [0.8, 0.84], [0.95, 0.62], [0.99, 0.3], [1.0, 0.0]]
	var along := [[-1.0, 0.0], [-0.995, 0.34], [-0.95, 0.52], [-0.72, 0.62], [-0.38, 0.68], [-0.1, 0.96], [0.12, 1.0],
			[0.34, 0.96], [0.66, 0.74], [0.93, 0.68], [0.995, 0.36], [1.0, 0.0]]
	var rows := along.size()
	var cols := across.size()
	for r in rows:
		for c in cols:
			var side: float = across[c][1]
			var h: float = minf(along[r][1], 1.0) * tall * (0.35 + 0.65 * side) if side > 0.0 else 0.0
			h = minf(h, along[r][1] * tall)
			var fold := (1.0 - side) * rng.randf_range(-0.05, 0.09)
			var in_at := lerpf(1.0, 0.72, smoothstep(0.6, 0.95, h / tall))  # the cabin's narrower
			st.add_vertex(Vector3((float(across[c][0]) * hw * in_at + signf(across[c][0]) * fold), maxf(h, 0.05) + rng.randf_range(-0.012, 0.012),
					float(along[r][0]) * hl))
	for r in rows - 1:
		for c in cols - 1:
			var a := r * cols + c
			for k in [a, a + 1, a + cols, a + 1, a + cols + 1, a + cols]:
				st.add_index(k)
	st.generate_normals()
	return st.commit()


# --- Building it ------------------------------------------------------------------------

func _set_solid(on: bool) -> void:
	for s in _solids:
		s.collision_layer = 1 if on else 0


func _build() -> void:
	_into = self
	_row = Node3D.new()
	add_child(_row)
	var body := StaticBody3D.new()
	body.name = "Solid"
	body.collision_mask = 0
	add_child(body)
	_solids.append(body)
	_build_deck(body)
	for b in BAYS:
		_build_bay(b[0], b[1], b[2], b[3])
	_build_ramp(body)
	_build_slots()
	_build_lights()
	_build_sign()
	_pour()
	_build_crowd()


func _solid(body: StaticBody3D, at: Vector3, size: Vector3, tilt := 0.0) -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	cs.position = at
	cs.rotation.z = tilt
	body.add_child(cs)


## A box. They're gathered up by material and become one mesh each (see _pour), so posts and
## boards cost next to nothing to draw.
func _slab(at: Vector3, size: Vector3, mat: Material, tilt := 0.0) -> void:
	if not _boxes.has(mat):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_boxes[mat] = st
	var b := BoxMesh.new()
	b.size = size
	(_boxes[mat] as SurfaceTool).append_from(b, 0, Transform3D(Basis(Vector3.BACK, tilt), at))


## Makes the meshes for the boxes so far.
func _pour() -> void:
	for mat: Material in _boxes:
		_mesh((_boxes[mat] as SurfaceTool).commit(), mat)
	_boxes.clear()


func _mesh(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_into.add_child(mi)
	return mi


func _mat(c: Color, rough := 0.9) -> StandardMaterial3D:
	if _shared.has(c):
		return _shared[c]
	var m := StandardMaterial3D.new()
	_shared[c] = m
	m.albedo_color = c
	m.roughness = rough
	return m


## Lit from within: neon, bulbs, paint that glows.
func _bright(c: Color, add := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.disable_fog = true
	if add:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _build_deck(body: StaticBody3D) -> void:
	var concrete := _mat(Color(0.36, 0.365, 0.39), 0.5)
	var noise := FastNoiseLite.new()
	noise.seed = 4
	noise.frequency = 0.02
	noise.fractal_octaves = 5
	var img := noise.get_seamless_image(256, 256)
	img.convert(Image.FORMAT_RGB8)
	for y in 256:
		for x in 256:
			var v := 0.72 + img.get_pixel(x, y).r * 0.5
			if x < 2 or y < 2:
				v *= 0.6  # joints between the slabs
			img.set_pixel(x, y, Color(v, v, v))
	img.generate_mipmaps()
	concrete.albedo_texture = ImageTexture.create_from_image(img)
	concrete.uv1_triplanar = true
	concrete.uv1_scale = Vector3(1.0 / 13.0, 1.0 / 13.0, 1.0 / 13.0)
	# In pieces, so each is lit by only the lamps near it.
	for ix in 4:
		for iz in 2:
			var size := Vector3(WIDTH / 4.0, 0.6, DEPTH / 2.0)
			_slab(Vector3((ix - 1.5) * size.x, -0.3, (iz - 0.5) * size.z), size, concrete)
			_pour()
	_solid(body, Vector3(0, -1.0, 0), Vector3(WIDTH, 2.0, DEPTH))
	# The storeys below, in case you catch sight of them.
	var under := _mat(Color(0.1, 0.1, 0.12))
	for f in 4:
		_slab(Vector3(0, -1.9 - f * 3.2, 0), Vector3(WIDTH - 1.0, 1.4, DEPTH - 1.0), under)

	# A low wall all round, with a gap for the ramp. Taller than it looks.
	var wall := _mat(Color(0.3, 0.3, 0.33))
	var w := WIDTH * 0.5
	var d := DEPTH * 0.5
	var walls := [
		[Vector3(0, 0, -d), Vector3(WIDTH, 1.0, 0.5)],
		[Vector3(0, 0, d), Vector3(WIDTH, 1.0, 0.5)],
		[Vector3(-w, 0, 0), Vector3(0.5, 1.0, DEPTH)],
		[Vector3(w, 0, (-d + GAP.x) * 0.5), Vector3(0.5, 1.0, GAP.x + d)],
		[Vector3(w, 0, (d + GAP.y) * 0.5), Vector3(0.5, 1.0, d - GAP.y)],
	]
	var cap := _bright(Color(0.9, 0.55, 0.2) * 1.1)
	for q in walls:
		var size: Vector3 = q[1]
		_slab(q[0] + Vector3.UP * 0.5, size, wall)
		_slab(q[0] + Vector3.UP * 1.03, Vector3(size.x, 0.06, 0.1) if size.x > size.z else Vector3(0.1, 0.06, size.z), cap)
		_solid(body, q[0] + Vector3.UP * 3.0, Vector3(size.x, 6.0, size.z))

	# White lines round the parking places down the sides.
	var paint := _mat(Color(0.75, 0.75, 0.75), 0.8)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1.0, 1.0]:
		for k in 6:
			if side < 0.0 or k > 0:
				var z := ROW_Z + (k - 0.5) * ROW_STEP
				_line(st, Vector3(side * 37.2, 0, z), Vector3(side * 30.2, 0, z), 0.14)
	_line(st, Vector3(-27, 0, 25.0), Vector3(-11, 0, 25.0), 0.14)
	for x in [-27.0, -11.0]:
		_line(st, Vector3(x, 0, 25.0), Vector3(x, 0, 29.0), 0.14)
	# Arrows on the floor towards the bays.
	for x in [-15.2, 0.0, 15.2]:
		_line(st, Vector3(x, 0, -0.5), Vector3(x, 0, -4.2), 0.32)
		_line(st, Vector3(x - 1.2, 0, -3.2), Vector3(x + 0.1, 0, -5.0), 0.32)
		_line(st, Vector3(x + 1.2, 0, -3.2), Vector3(x - 0.1, 0, -5.0), 0.32)
	# Tyre marks: someone's been doing doughnuts.
	var tyre := SurfaceTool.new()
	tyre.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in [[Vector3(-9.0, 0, 15.0), 4.2, 0.4, 5.6], [Vector3(-9.0, 0, 15.0), 5.7, 0.2, 5.3], [Vector3(16.0, 0, 7.0), 6.0, 2.4, 6.4],
			[Vector3(16.0, 0, 7.0), 7.5, 2.6, 6.2]]:
		var steps := 34
		for k in steps:
			var a0: float = lerpf(ring[2], ring[3], float(k) / steps)
			var a1: float = lerpf(ring[2], ring[3], float(k + 1) / steps)
			_line(tyre, ring[0] + Vector3(cos(a0), 0, sin(a0)) * ring[1], ring[0] + Vector3(cos(a1), 0, sin(a1)) * ring[1], 0.24, 0.012)
	var marks := MeshInstance3D.new()
	marks.mesh = tyre.commit()
	var rubber := _bright(Color(0.0, 0.0, 0.0, 0.4))
	rubber.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	marks.material_override = rubber
	marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(marks)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = paint
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## A flat stripe on the floor.
func _line(st: SurfaceTool, a: Vector3, b: Vector3, wide: float, y := 0.02) -> void:
	var s := (b - a).normalized().cross(Vector3.UP) * wide * 0.5
	var u := Vector3.UP * y
	st.set_normal(Vector3.UP)
	for v: Vector3 in [a - s, b + s, b - s, a - s, a + s, b + s]:
		st.add_vertex(v + u)


func _build_bay(id: String, title: String, x: float, c: Color) -> void:
	var g := {"level": 1.0}
	_glow[id] = g
	var hx := BAY.x * 0.5
	var hz := BAY.y * 0.5
	var paint := _bright(c)
	g["paint"] = paint
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var m := Vector3(x, 0, BAY_Z)
	for q in [[Vector3(-hx, 0, hz), Vector3(-hx, 0, -hz)], [Vector3(hx, 0, -hz), Vector3(hx, 0, hz)],
			[Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz)],
			# The way in: only the corners.
			[Vector3(-hx, 0, hz), Vector3(-hx + 2.6, 0, hz)], [Vector3(hx - 2.6, 0, hz), Vector3(hx, 0, hz)]]:
		_line(st, m + q[0], m + q[1], 0.32, 0.03)
	var lines := MeshInstance3D.new()
	lines.mesh = st.commit()
	lines.material_override = paint
	lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lines)

	var fill := _bright(Color(c.r, c.g, c.b, 0.1), true)
	fill.albedo_texture = _soft_square()
	g["fill"] = fill
	_flat(m + Vector3(0, 0.025, 0), Vector2(BAY.x + 5.0, BAY.y + 5.0), fill)

	# Thin curtains of light rising from three sides.
	var curtain := _bright(c, true)
	curtain.albedo_texture = _rising()
	g["curtain"] = curtain
	var folds := SurfaceTool.new()
	folds.begin(Mesh.PRIMITIVE_TRIANGLES)
	for q in [[Vector3(-hx, 0, 0), PI * 0.5, BAY.y], [Vector3(hx, 0, 0), PI * 0.5, BAY.y], [Vector3(0, 0, -hz), 0.0, BAY.x]]:
		var quad := QuadMesh.new()
		quad.size = Vector2(q[2], 1.9)
		folds.append_from(quad, 0, Transform3D(Basis(Vector3.UP, q[1]), m + q[0] + Vector3.UP * 0.95))
	_mesh(folds.commit(), curtain)

	# The name on the floor, and in neon behind.
	var floor_name := _text(title, UiKit.BOLD, 190, Color(c.r, c.g, c.b, 0.85), 0.017)
	floor_name.position = m + Vector3(0, 0.04, hz + 1.9)
	floor_name.rotation.x = -PI * 0.5
	_pour()
	_into = _row
	var board := _mat(Color(0.05, 0.05, 0.07), 0.5)
	var up := m + Vector3(0, 4.0, -hz - 3.0)
	g["sign"] = _neon(title, up, 2.7, c)
	var wide := UiKit.MARKER.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 160).x * 2.7 / 160.0 + 1.3
	_slab(up + Vector3(0, 0, -0.35), Vector3(wide, 3.3, 0.25), board)
	for s in [-1.0, 1.0]:
		_slab(m + Vector3(s * (wide * 0.5 - 0.5), 1.2, -hz - 3.4), Vector3(0.22, 2.6, 0.22), board)
	var edge := SurfaceTool.new()
	edge.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in [-1.0, 1.0]:
		_bar(edge, up + Vector3(0, s * 1.65, -0.15), Vector2(wide, 0.09))
		_bar(edge, up + Vector3(s * wide * 0.5, 0, -0.15), Vector2(0.09, 3.3))
	_mesh(edge.commit(), paint)
	_pour()
	_into = self

	var light := OmniLight3D.new()
	light.position = m + Vector3(0, 3.2, -hz + 1.0)
	light.light_color = c
	light.light_energy = 2.2
	light.omni_range = 17.0
	light.omni_attenuation = 1.2
	add_child(light)
	g["light"] = light


## An upright stripe facing you.
func _bar(st: SurfaceTool, at: Vector3, size: Vector2) -> void:
	var x := Vector3(size.x * 0.5, 0, 0)
	var y := Vector3(0, size.y * 0.5, 0)
	st.set_normal(Vector3.BACK)
	for v: Vector3 in [-x - y, x + y, x - y, -x - y, -x + y, x + y]:
		st.add_vertex(at + v)


func _flat(at: Vector3, size: Vector2, mat: Material) -> void:
	var quad := QuadMesh.new()
	quad.size = size
	quad.orientation = PlaneMesh.FACE_Y
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = mat
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _text(text: String, font: Font, size: int, colour: Color, pixel: float) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = size
	l.pixel_size = pixel
	l.modulate = colour
	l.outline_size = 0
	l.shaded = false
	l.double_sided = false
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_into.add_child(l)
	return l


## A name in neon: white-hot letters, a coloured edge, and a haze of light round them.
## Returns the letters' material, to make it flicker or flare.
func _neon(text: String, at: Vector3, tall: float, c: Color) -> StandardMaterial3D:
	const SIZE := 160
	var pixel := tall / SIZE
	var letters := TextMesh.new()
	letters.text = text
	letters.font = UiKit.MARKER
	letters.font_size = SIZE
	letters.pixel_size = pixel
	letters.depth = 0.0
	letters.curve_step = 6.0
	var mat := _bright(c.lerp(Color.WHITE, 0.72) * 1.9)
	var mi := MeshInstance3D.new()
	mi.mesh = letters
	mi.material_override = mat
	mi.position = at + Vector3(0, 0, 0.06)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_into.add_child(mi)
	var wide := UiKit.MARKER.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, SIZE).x * pixel
	# The two kinds of 3D text don't quite agree on size.
	mi.scale = Vector3.ONE * (wide / maxf(letters.get_aabb().size.x, 0.1)) * 0.985
	var edge := _text(text, UiKit.MARKER, SIZE, Color(c, 1.0), pixel)
	edge.outline_size = 20
	edge.outline_modulate = Color(c.r, c.g, c.b, 0.95)
	edge.position = at
	var haze := _bright(Color(c.r, c.g, c.b, 0.4), true)
	haze.albedo_texture = _soft_square()
	var quad := QuadMesh.new()
	quad.size = Vector2(wide + tall * 2.2, tall * 3.0)
	var h := MeshInstance3D.new()
	h.mesh = quad
	h.material_override = haze
	h.position = at - Vector3(0, 0, 0.03)
	h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_into.add_child(h)
	return mat


static var _soft: ImageTexture
static var _rise: GradientTexture2D


## White in the middle, fading out at the edges.
static func _soft_square() -> ImageTexture:
	if _soft == null:
		var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
		for y in 64:
			for x in 64:
				var d := maxf(absf(x - 31.5), absf(y - 31.5)) / 32.0
				var r := Vector2(x - 31.5, y - 31.5).length() / 32.0
				img.set_pixel(x, y, Color(1, 1, 1, smoothstep(1.0, 0.45, lerpf(d, r, 0.5))))
		_soft = ImageTexture.create_from_image(img)
	return _soft


## Bright at the bottom, gone at the top.
static func _rising() -> GradientTexture2D:
	if _rise == null:
		_rise = GradientTexture2D.new()
		_rise.width = 4
		_rise.height = 64
		_rise.fill_from = Vector2(0, 0)
		_rise.fill_to = Vector2(0, 1)
		_rise.gradient = Gradient.new()
		_rise.gradient.set_color(0, Color(1, 1, 1, 0))
		_rise.gradient.set_color(1, Color(1, 1, 1, 1))
		_rise.gradient.add_point(0.6, Color(1, 1, 1, 0.25))
	return _rise


## Out through the gap on the right and down.
func _build_ramp(body: StaticBody3D) -> void:
	var w := WIDTH * 0.5
	var mid := (GAP.x + GAP.y) * 0.5
	var wide := GAP.y - GAP.x
	var tilt := -atan2(RAMP_DROP, RAMP)
	var long := Vector2(RAMP, RAMP_DROP).length()
	var road := _mat(Color(0.13, 0.13, 0.15), 0.7)
	var down := Vector3(sin(tilt), -cos(tilt), 0)  # into the ramp
	var centre := Vector3(w + RAMP * 0.5, -RAMP_DROP * 0.5, mid)
	_slab(centre + down * 0.3, Vector3(long, 0.6, wide), road, tilt)
	_solid(body, centre + down * 1.0, Vector3(long + 1.0, 2.0, wide), tilt)
	_slab(Vector3(w + RAMP + 8.0, -RAMP_DROP - 0.3, mid), Vector3(16, 0.6, wide), road)
	_solid(body, Vector3(w + RAMP + 8.0, -RAMP_DROP - 1.0, mid), Vector3(16.6, 2.0, wide))
	var wall := _mat(Color(0.24, 0.24, 0.27))
	for z in [GAP.x - 0.25, GAP.y + 0.25]:
		_slab(centre + Vector3(0, 0.6, z - mid), Vector3(long, 1.3, 0.5), wall, tilt)
		_solid(body, Vector3(w + RAMP * 0.5 + 8.0, -1.0, z), Vector3(RAMP + 17.0, 14.0, 0.5))
	_solid(body, Vector3(w + RAMP + 16.0, -2.0, mid), Vector3(0.5, 10.0, wide))
	# Red chevrons down the middle, and the sign.
	var glow := _bright(EXIT_RED * 1.5)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 7:
		var x := w - 5.0 + k * 3.4
		var y := 0.0 if x < w else -(x - w) * RAMP_DROP / RAMP
		for s in [-1.0, 1.0]:
			_line(st, Vector3(x, y, mid + s * 1.5), Vector3(x + 1.3, y, mid - s * 0.1), 0.3, 0.05)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = glow
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var board := _mat(Color(0.05, 0.05, 0.07), 0.5)
	_pour()
	var before := get_child_count()
	var at := Vector3(w - 2.6, 3.6, GAP.x - 0.4)
	_slab(at + Vector3(0, 0, -0.2), Vector3(4.6, 2.0, 0.2), board)
	_slab(Vector3(at.x, 1.3, at.z - 0.2), Vector3(0.2, 2.8, 0.2), board)
	_neon("EXIT", at, 1.6, EXIT_RED)
	_pour()
	_exit_sign.assign(get_children().slice(before))
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(w - 1.0, 3.0, mid)
	lamp.light_color = EXIT_RED
	lamp.light_energy = 1.6
	lamp.omni_range = 11.0
	add_child(lamp)


## Where each car lives: down both sides nose out, and the bus along the back.
func _build_slots() -> void:
	var k := 0
	for i in cars.size():
		var s: CarStats = cars[i]
		var t: Transform3D
		var tag_at: Vector3
		var tag_yaw := 0.0
		if s.body_size.z > 8.0:
			t = Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-19, 0, 27.0))
			tag_at = Vector3(-19, 0.03, 24.0)
		else:
			var side := -1.0 if k % 2 == 0 else 1.0
			var z := ROW_Z + (k / 2 + (1 if side > 0.0 else 0)) * ROW_STEP  # the exit's on the right
			t = Transform3D(Basis(Vector3.UP, side * PI * 0.5), Vector3(side * 33.8, 0, z))
			tag_at = Vector3(side * 27.6, 0.03, z)
			k += 1
		_slots.append(t)
		var tag := _text(s.display_name.to_upper(), UiKit.BOLD, 90, Color(1, 1, 1, 0.75), 0.0125)
		tag.basis = Basis(Vector3.UP, tag_yaw) * Basis(Vector3.RIGHT, -PI * 0.5)
		tag.position = tag_at
		var body := StaticBody3D.new()
		body.collision_mask = 0
		body.transform = t.translated(Vector3.UP * 1.2)
		var cs := CollisionShape3D.new()
		body.add_child(cs)
		add_child(body)
		_solids.append(body)
		_parked.append({"node": null, "cover": null, "shape": cs, "tag": tag})


## Strings of bulbs from pole to pole round three sides, and two warm lamps over the cars.
func _build_lights() -> void:
	var poles: Array[Vector3] = []
	for z in [-28.0, -14.0, 0.5, 15.0, 29.4]:
		poles.append(Vector3(-41.4, 5.6, z))
	for x in [-27.0, -13.5, 0.0, 13.5, 27.0]:
		poles.append(Vector3(x, 5.6, 29.4))
	for z in [29.4, 15.0, 0.5, -14.0, -28.0]:
		poles.append(Vector3(41.4, 5.6, z))
	var metal := _mat(Color(0.12, 0.12, 0.14), 0.5)
	var bulbs: Array[Vector3] = []
	var wire := SurfaceTool.new()
	wire.begin(Mesh.PRIMITIVE_LINES)
	for i in poles.size():
		var p := poles[i]
		_slab(Vector3(p.x, p.y * 0.5, p.z), Vector3(0.12, p.y, 0.12), metal)
		if i == 0:
			continue
		var a := poles[i - 1]
		var n := int(a.distance_to(p) / 1.5)
		var was := a
		for j in range(1, n + 1):
			var f := float(j) / n
			var at := a.lerp(p, f) - Vector3.UP * sin(f * PI) * 1.1
			wire.add_vertex(was)
			wire.add_vertex(at)
			if j < n:
				bulbs.append(at - Vector3.UP * 0.12)
			was = at
	var wires := MeshInstance3D.new()
	wires.mesh = wire.commit()
	wires.material_override = _bright(Color(0.05, 0.05, 0.05))
	wires.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wires)
	var ball := SphereMesh.new()
	ball.radius = 0.11
	ball.height = 0.22
	ball.radial_segments = 6
	ball.rings = 3
	ball.material = _bright(Color(1.0, 0.75, 0.42) * 2.2)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = ball
	mm.instance_count = bulbs.size()
	for i in bulbs.size():
		mm.set_instance_transform(i, Transform3D(Basis(), bulbs[i]))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	for x in [-31.0, 31.0]:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(x, 7.0, 7.0)
		lamp.light_color = Color(1.0, 0.82, 0.6)
		lamp.light_energy = 5.0
		lamp.omni_range = 27.0
		lamp.omni_attenuation = 0.9
		add_child(lamp)
		_lamps.append([lamp, lamp.light_energy])
	var middle := OmniLight3D.new()
	middle.position = Vector3(1.0, 8.5, 9.0)
	middle.light_color = Color(1.0, 0.86, 0.7)
	middle.light_energy = 4.0
	middle.omni_range = 27.0
	add_child(middle)
	_lamps.append([middle, middle.light_energy])


## The game's name in lights over the bays.
func _build_sign() -> void:
	_pour()
	_into = _row
	var steel := _mat(Color(0.08, 0.08, 0.1), 0.6)
	for x in [-14.0, -4.7, 4.7, 14.0]:
		_slab(Vector3(x, 5.0, -29.6), Vector3(0.25, 10.0, 0.25), steel)
	for y in [7.0, 10.6]:
		_slab(Vector3(0, y, -29.6), Vector3(30.0, 0.18, 0.18), steel)
	_neon("Gastown Getaway", Vector3(0, 9.2, -29.2), 3.9, Color(1.0, 0.45, 0.08))
	_pour()
	_into = self


## Friends of yours, admiring the cars.
func _build_crowd() -> void:
	# Where each stands and what they look at (x, z).
	var spots := [[-29.4, 2.7, -33.8, 0.3], [-29.0, 3.9, -33.8, 5.2], [-30.0, 12.6, -33.8, 10.1], [-28.6, 18.6, -29.5, 20.0], [-29.6, 20.2, -28.6, 18.6],
			[29.4, 7.7, 33.8, 5.2], [28.9, 2.8, 33.8, 0.3], [29.8, 17.8, 28.8, 19.0], [28.6, 19.2, 29.8, 17.8], [30.2, 19.6, 28.8, 19.0],
			[-7.5, 27.2, -14.0, 27.0], [-6.6, 28.2, -7.5, 27.2], [11.6, 25.6, 12.6, 26.4], [12.6, 26.4, 11.6, 25.6], [12.8, 25.0, 11.6, 25.6]]
	var rng := RandomNumberGenerator.new()
	rng.seed = 604
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = Pedestrians._person_mesh()
	mm.instance_count = spots.size()
	for i in spots.size():
		var q: Array = spots[i]
		var to := Vector2(q[2] - q[0], q[3] - q[1])
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, atan2(-to.x, -to.y)).scaled(Vector3.ONE * rng.randf_range(0.93, 1.05)),
				Vector3(q[0], 0, q[1])))
		var shirt: Color = Pedestrians.SHIRTS[rng.randi() % Pedestrians.SHIRTS.size()]
		mm.set_instance_custom_data(i, Color(shirt.r, shirt.g, shirt.b, rng.randf() * 0.49))  # under 0.5: standing
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(mi)
	for q in spots:
		var body := StaticBody3D.new()
		body.collision_mask = 0
		body.position = Vector3(q[0], 0.9, q[1])
		var cs := CollisionShape3D.new()
		var tube := CylinderShape3D.new()
		tube.radius = 0.3
		tube.height = 1.8
		cs.shape = tube
		body.add_child(cs)
		add_child(body)
		_solids.append(body)
