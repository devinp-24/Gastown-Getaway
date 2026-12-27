class_name Treasure
extends Node3D
## The hidden collection, out in the world: cars parked where few people look, and paints and
## wheels turning in the air. Only in Free Roam, and only what you haven't found yet. See
## scripts/secrets.gd for what they are and where.

signal found(id: String)

const CAR_SCENE := preload("res://scenes/car.tscn")
const HEAR := 75.0     # you start to hear one from here
const REACH := 3.4     # how close picks a paint or wheels up
const REACH_CAR := 6.5
const SHOW := 260.0

var car: Node3D
var hud: CanvasLayer
var sfx: Node
var camera: Camera3D
## Is it Free Roam, and are you out in the city?
var active: Callable = func() -> bool: return true
## Take the wheel of the car just found (its id).
var take: Callable

var _out := {}  # id -> {node, spin, at, what, body}
var _ping := 0.0
var _offer := ""       # the car you may hop into
var _offer_time := 0.0
var _banner: Control
var _banner_time := 0.0
var _was := false


func _ready() -> void:
	_build_banner()
	refresh()


## Puts out everything still to be found, and clears away what isn't.
func refresh() -> void:
	for it: Array in Secrets.all():
		var id: String = it[0]
		if Secrets.has(id):
			_clear(id)
		elif not _out.has(id):
			_place(it)


func spot(id: String) -> Vector3:
	return _out[id]["at"] if _out.has(id) else Vector3.INF


func _clear(id: String) -> void:
	if _out.has(id):
		(_out[id]["node"] as Node3D).queue_free()
		_out.erase(id)


func _place(it: Array) -> void:
	var at: Vector3 = it[3]
	var node := Node3D.new()
	node.name = String(it[0]).to_pascal_case()
	add_child(node)
	node.global_position = at
	var d := {"node": node, "at": at, "what": it[1], "spin": null, "built": false, "heading": it[4]}
	_out[it[0]] = d


## Models are only built when you first come near: until then a secret costs nothing.
func _build(id: String) -> void:
	var d: Dictionary = _out[id]
	d["built"] = true
	var node: Node3D = d["node"]
	if d["what"] == Secrets.CAR:
		var s := Secrets.car_stats(id)
		var c := CAR_SCENE.instantiate()
		c.display_only = true
		node.add_child(c)
		c.spawn(Transform3D(Basis(Vector3.UP, d["heading"]), node.global_position), s)
		c.set_headlights(false)
		c.process_mode = Node.PROCESS_MODE_DISABLED
		for mi: MeshInstance3D in c.model.find_children("*", "MeshInstance3D", true, false):
			mi.visibility_range_end = SHOW
		var body := StaticBody3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(s.body_size.x, 1.6, s.body_size.z)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position.y = 0.85
		body.add_child(cs)
		node.add_child(body)
		body.rotation.y = d["heading"]
		return
	var spin := Node3D.new()
	spin.position.y = 1.25
	node.add_child(spin)
	d["spin"] = spin
	if d["what"] == Secrets.RIMS:
		var mi := MeshInstance3D.new()
		mi.mesh = Rims.wheel(id, 0.75, 0.46)
		spin.add_child(mi)
	else:
		_paint_pot(spin, Secrets.PAINTS[id][0])
	# A soft light on the ground under it, so it reads from down the street.
	var ring := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 1.5
	disc.bottom_radius = 1.5
	disc.height = 0.02
	disc.radial_segments = 28
	disc.rings = 1
	ring.mesh = disc
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.albedo_color = Color(1.0, 0.85, 0.35, 0.35)
	glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = glow
	ring.position.y = 0.09
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(ring)
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		mi.visibility_range_end = SHOW


## A ball of the paint itself, in a chrome hoop.
func _paint_pot(spin: Node3D, colour: Color) -> void:
	var ball := SphereMesh.new()
	ball.radius = 0.55
	ball.height = 1.1
	ball.radial_segments = 28
	ball.rings = 14
	# The finish reads the paint's shade from the vertices, as on a car.
	var arr := ball.get_mesh_arrays()
	var cols := PackedColorArray()
	cols.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	cols.fill(colour)
	arr[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = Secrets.finish(colour)
	spin.add_child(mi)
	var hoop := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.72
	torus.outer_radius = 0.82
	torus.rings = 32
	torus.ring_segments = 8
	hoop.mesh = torus
	hoop.material_override = Rims._mat("chrome")
	hoop.rotation = Vector3(0.5, 0.0, 0.35)
	spin.add_child(hoop)


func _process(delta: float) -> void:
	if _banner_time > 0.0:
		_banner_time -= delta
		_banner.modulate.a = clampf(_banner_time * 2.0, 0.0, 1.0)
		_banner.visible = _banner_time > 0.0
	var on: bool = active.call()
	if on != _was:
		_was = on
		visible = on
		if on:
			refresh()
		else:
			_banner_time = 0.0
			_banner.visible = false
			_offer = ""
		for id: String in _out:
			for body in (_out[id]["node"] as Node).find_children("*", "StaticBody3D", true, false):
				(body as StaticBody3D).collision_layer = 1 if on else 0
	if not on or car == null:
		return
	var p: Vector3 = car.ball.global_position
	if _offer != "":
		_offer_time -= delta
		if _offer_time <= 0.0 or p.distance_to((_out[_offer] as Dictionary)["at"]) > 45.0:
			_clear(_offer)
			_offer = ""
	var nearest := INF
	for id: String in _out.keys():
		var d: Dictionary = _out[id]
		var far := p.distance_to(d["at"])
		var seen := minf(far, get_viewport().get_camera_3d().global_position.distance_to(d["at"])) if get_viewport().get_camera_3d() else far
		if seen < SHOW * 1.15 and not d["built"]:
			_build(id)
		if seen > SHOW or id == _offer:
			continue
		var spin: Node3D = d["spin"]
		if spin:
			spin.rotation.y += delta * 1.7
			spin.position.y = 1.25 + 0.14 * sin(Time.get_ticks_msec() * 0.0022)
		nearest = minf(nearest, far)
		var up := absf(p.y - (d["at"] as Vector3).y)
		if far < (REACH_CAR if d["what"] == Secrets.CAR else REACH) + 0.5 and up < 3.0:
			_got(id)
			return
	if nearest < HEAR:
		_ping -= delta
		if _ping <= 0.0:
			_ping = lerpf(0.55, 2.0, nearest / HEAR)
			sfx.secret_near(1.0 - nearest / HEAR)


## Hop into the car you've just found.
func _unhandled_input(event: InputEvent) -> void:
	if _offer == "" or not visible or not event.is_action_pressed("take_car"):
		return
	var id := _offer
	_offer = ""
	_clear(id)
	_banner_time = 0.0
	_banner.visible = false
	get_viewport().set_input_as_handled()
	take.call(id)


func _got(id: String) -> void:
	var it := Secrets.item(id)
	Secrets.find(id)
	sfx.finish()
	var all := Secrets.all()
	var n := all.filter(func(i: Array) -> bool: return Secrets.has(i[0])).size()
	var line := ""
	if it[1] == Secrets.CAR:
		_offer = id
		_offer_time = 30.0
		var keys := InputMap.action_get_events("take_car")
		line = "It's yours. Press %s to drive it now, or pick it in the Garage any time." % (OS.get_keycode_string(keys[0].physical_keycode) if not keys.is_empty() else "E")
	else:
		line = "New %s in the Garage, for any car you like." % ("colour" if it[1] == Secrets.PAINT else "wheels")
		_clear(id)
	_say({Secrets.CAR: "SECRET CAR FOUND", Secrets.PAINT: "HIDDEN PAINT FOUND", Secrets.RIMS: "HIDDEN WHEELS FOUND"}[it[1]], it[2], line, "%d of %d found" % [n, all.size()])
	found.emit(id)


func _build_banner() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 6
	add_child(layer)
	_banner = CenterContainer.new()
	_banner.theme = UiKit.theme()
	_banner.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_banner.offset_top = 120.0
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.visible = false
	layer.add_child(_banner)


func _say(kind: String, what: String, line: String, count: String) -> void:
	for c in _banner.get_children():
		_banner.remove_child(c)
		c.queue_free()
	var card := UiKit.card(0.62)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_child(card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	card.add_child(col)
	for l: Label in [UiKit.label(kind, 24, UiKit.YELLOW, UiKit.BOLD), UiKit.title(what, 64, UiKit.WHITE), UiKit.label(line, 24), UiKit.label(count, 20, UiKit.DIM)]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(l)
	_banner.visible = true
	_banner.modulate.a = 1.0
	_banner_time = 9.0
