class_name RoadNet
extends RefCounted
## The streets traffic drives on, from map/roads.json (made by tools/build_city.py):
## junctions, and road pieces between them with lanes, one-way rules and 3D centrelines.
## Traffic drives on the right. A lane is a centreline offset to the right of travel.

const FLAG_LIGHTS := 1
const FLAG_STOP := 2
const CELL := 100.0  # spatial grid, metres

## Speed limits (m/s) by road type, roughly Vancouver's.
const SPEED := {
	"trunk": 17.0, "primary": 15.5, "secondary": 14.0, "tertiary": 13.0,
	"unclassified": 11.0, "residential": 11.0, "living_street": 6.0,
}

var node_pos := PackedVector3Array()
var node_flags := PackedInt32Array()
## Per edge: from, to, type, oneway, lanes forward, lanes back, width, points, cumulative lengths.
var e_from := PackedInt32Array()
var e_to := PackedInt32Array()
var e_type: Array[String] = []
var e_oneway := PackedInt32Array()
var e_lanes_f := PackedInt32Array()
var e_lanes_b := PackedInt32Array()
var e_room := PackedFloat32Array()  # headroom under the lowest deck above
var e_width := PackedFloat32Array()
var e_pts: Array[PackedVector3Array] = []
var e_cum: Array[PackedFloat32Array] = []
var e_len := PackedFloat32Array()
## node -> [[edge, dir], ...] that can be driven away from it (dir 1 = from->to).
var leaving: Array = []
## node -> [edge, ...] touching it
var touching: Array = []
## Clearance at each junction: how far before it a lane stops (the stop line).
var node_trim := PackedFloat32Array()
var _grid := {}  # Vector2i -> [edge, ...]


## Loads the network, with `more` (map/west_roads.json) added on: its road pieces number the
## junctions on from the first file's.
func load_file(path: String, more := "") -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	if more != "":
		var extra: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(more))
		if int(extra["after"]) != (data["nodes"] as Array).size():
			push_error("%s was made for another %s: run tools/build_west.py again" % [more, path])
			return false
		(data["nodes"] as Array).append_array(extra["nodes"])
		(data["edges"] as Array).append_array(extra["edges"])
	for n in data["nodes"]:
		node_pos.append(Vector3(n[0], n[1], n[2]))
		node_flags.append(int(n[3]))
	leaving.resize(node_pos.size())
	touching.resize(node_pos.size())
	for i in node_pos.size():
		leaving[i] = []
		touching[i] = []
	for e in data["edges"]:
		var i := e_from.size()
		e_from.append(int(e[0]))
		e_to.append(int(e[1]))
		e_type.append(String(e[2]))
		e_oneway.append(int(e[3]))
		e_lanes_f.append(int(e[4]))
		e_lanes_b.append(int(e[5]))
		e_width.append(float(e[6]))
		e_room.append(float(e[8]) if e.size() > 8 else 99.0)
		var flat: Array = e[7]
		var pts := PackedVector3Array()
		var cum := PackedFloat32Array()
		var run := 0.0
		for k in range(0, flat.size(), 3):
			var p := Vector3(flat[k], flat[k + 1], flat[k + 2])
			if not pts.is_empty():
				run += pts[-1].distance_to(p)
			pts.append(p)
			cum.append(run)
		e_pts.append(pts)
		e_cum.append(cum)
		e_len.append(run)
		if e_lanes_f[i] > 0 and e_oneway[i] != -1:
			(leaving[e_from[i]] as Array).append([i, 1])
		if e_lanes_b[i] > 0 and e_oneway[i] != 1:
			(leaving[e_to[i]] as Array).append([i, -1])
		(touching[e_from[i]] as Array).append(i)
		(touching[e_to[i]] as Array).append(i)
		var seen := {}
		for p in pts:
			var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
			if not seen.has(c):
				seen[c] = true
				if not _grid.has(c):
					_grid[c] = []
				(_grid[c] as Array).append(i)
	node_trim.resize(node_pos.size())
	for n in node_pos.size():
		var t: Array = touching[n]
		var w := 0.0
		for e in t:
			w = maxf(w, e_width[e])
		# Real junctions need room to turn; a plain join between two road pieces doesn't.
		node_trim[n] = w * 0.5 + 2.0 if t.size() >= 3 else 1.0
	return true


func is_junction(n: int) -> bool:
	return (touching[n] as Array).size() >= 3


func lanes(edge: int, dir: int) -> int:
	return e_lanes_f[edge] if dir > 0 else e_lanes_b[edge]


func speed_limit(edge: int) -> float:
	return float(SPEED.get(e_type[edge].trim_suffix("_link"), 11.0)) * (0.75 if e_type[edge].ends_with("_link") else 1.0)


## Point on the centreline `d` metres from the `from` end.
func centre_at(edge: int, d: float) -> Vector3:
	var pts := e_pts[edge]
	var cum := e_cum[edge]
	d = clampf(d, 0.0, e_len[edge])
	var k := cum.bsearch(d)
	if k <= 0:
		return pts[0]
	if k >= pts.size():
		return pts[-1]
	var seg := cum[k] - cum[k - 1]
	return pts[k - 1].lerp(pts[k], (d - cum[k - 1]) / maxf(seg, 0.001))


## Direction of travel along the centreline at `d` (unit, includes slope).
func tangent_at(edge: int, d: float, dir: int) -> Vector3:
	var a := centre_at(edge, d - 1.5)
	var b := centre_at(edge, d + 1.5)
	var t := (b - a) * float(dir)
	return t.normalized() if t.length_squared() > 1e-6 else Vector3.FORWARD


## Set by lane_pose(): direction of travel there (unit, includes slope).
var pose_tangent := Vector3.FORWARD


## Where a car is, in one lookup: returns its position and sets pose_tangent. Corners of
## the polyline are rounded off over a few metres so cars turn smoothly through them.
func lane_pose(edge: int, dir: int, lane: int, s: float) -> Vector3:
	var pts := e_pts[edge]
	var cum := e_cum[edge]
	var L := e_len[edge]
	var d := clampf(s if dir > 0 else L - s, 0.0, L)
	var k := clampi(cum.bsearch(d), 1, pts.size() - 1)
	var a := pts[k - 1]
	var b := pts[k]
	var seg := maxf(cum[k] - cum[k - 1], 0.001)
	var f := (d - cum[k - 1]) / seg
	var c := a.lerp(b, f)
	var t := (b - a) / seg
	# Blend toward the neighbouring segment within 3 m of a corner.
	var into := d - cum[k - 1]
	var left := cum[k] - d
	if into < 3.0 and k >= 2:
		var tp := (a - pts[k - 2]).normalized()
		t = tp.lerp(t, 0.5 + 0.5 * into / 3.0)
	elif left < 3.0 and k + 1 < pts.size():
		var tn := (pts[k + 1] - b).normalized()
		t = tn.lerp(t, 0.5 + 0.5 * left / 3.0)
	t = (t * float(dir)).normalized()
	pose_tangent = t
	var right := Vector3(-t.z, 0.0, t.x).normalized()
	return c + right * lane_offset(edge, dir, lane)


## Sideways offset of a lane from the centreline (metres, to the right of travel).
## How far right of the centreline (looking along `dir`) a lane's middle is. The road's
## width is shared equally between all lanes; the other direction's lanes take the left
## side, so the dividing line is not in the middle when the counts differ. The painted
## lines (tools/build_city.py build_markings) use exactly this.
func lane_offset(edge: int, dir: int, lane: int) -> float:
	var mine := lanes(edge, dir)
	var other := lanes(edge, -dir)
	var lw := e_width[edge] / float(maxi(mine + other, 1))
	return -e_width[edge] * 0.5 + (float(other) + float(lane) + 0.5) * lw


## The right-hand lane nearest `pos` for driving roughly along `facing`: {point, along}
## or {} if no road is within `reach` metres (at about this height).
func nearest_lane(pos: Vector3, facing: Vector3, reach: float) -> Dictionary:
	var best := {}
	var best_d := reach
	for e in edges_near(pos, reach + 20.0):
		var pts := e_pts[e]
		var run := 0.0
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var seg := ab.length()
			if seg < 0.01:
				continue
			var k := clampf(Vector2(pos.x - a.x, pos.z - a.z).dot(ab) / (seg * seg), 0.0, 1.0)
			var q := a.lerp(b, k)
			var d := Vector2(q.x - pos.x, q.z - pos.z).length()
			if d < best_d and absf(q.y - pos.y) < 4.0:
				var fwd := Vector3(ab.x, 0.0, ab.y) / seg
				var dir := 1 if fwd.dot(facing) >= 0.0 else -1
				if lanes(e, dir) == 0:
					dir = -dir
				var along := run + seg * k  # from the `from` end
				var s := along if dir > 0 else e_len[e] - along
				var span := lane_span(e, dir)
				s = clampf(s, span.x, maxf(span.x, span.y))
				best_d = d
				best = {"point": lane_pose(e, dir, lanes(e, dir) - 1, s), "along": pose_tangent}
			run += seg
	return best


## Where a car is: `s` metres travelled along the edge in direction `dir`, in `lane`.
func lane_point(edge: int, dir: int, lane: int, s: float) -> Vector3:
	var d := s if dir > 0 else e_len[edge] - s
	var c := centre_at(edge, d)
	var t := tangent_at(edge, d, dir)
	var right := Vector3(-t.z, 0.0, t.x).normalized()
	return c + right * lane_offset(edge, dir, lane)


## The node a car reaches at the end of an edge.
func end_node(edge: int, dir: int) -> int:
	return e_to[edge] if dir > 0 else e_from[edge]


func start_node(edge: int, dir: int) -> int:
	return e_from[edge] if dir > 0 else e_to[edge]


## Usable stretch of an edge, in travel distance: [start, end] after junction trims.
func lane_span(edge: int, dir: int) -> Vector2:
	var a := node_trim[start_node(edge, dir)]
	var b := node_trim[end_node(edge, dir)]
	var L := e_len[edge]
	if a + b > L * 0.9:
		var k := L * 0.45 / maxf(a + b, 0.01)
		a *= k
		b *= k
	return Vector2(a, L - b)


## Edges with a point in any grid cell within `radius` of `pos`.
func edges_near(pos: Vector3, radius: float) -> Array:
	var out := {}
	var r := ceili(radius / CELL)
	var c := Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			for e in _grid.get(c + Vector2i(dx, dz), []):
				out[e] = true
	return out.keys()


# --- Finding a way through the streets (police) -------------------------------------------

var _star: AStar3D
var _legal: AStar3D  # the same, but only the way the traffic goes
var _between := {}  # Vector2i(node, node) -> shortest edge joining them


## Works out how the streets join up now, not in the first moment of a chase.
func get_ready() -> void:
	if _star == null:
		_build_star()


func _build_star() -> void:
	_star = AStar3D.new()
	_star.reserve_space(maxi(node_pos.size(), 1))
	_legal = AStar3D.new()
	_legal.reserve_space(maxi(node_pos.size(), 1))
	for n in node_pos.size():
		_star.add_point(n, node_pos[n])
		_legal.add_point(n, node_pos[n])
	for e in e_len.size():
		var a := e_from[e]
		var b := e_to[e]
		if a == b:
			continue
		_star.connect_points(a, b)
		if lanes(e, 1) > 0 and e_oneway[e] != -1:
			_legal.connect_points(a, b, false)
		if lanes(e, -1) > 0 and e_oneway[e] != 1:
			_legal.connect_points(b, a, false)
		for key: Vector2i in [Vector2i(a, b), Vector2i(b, a)]:
			if not _between.has(key) or e_len[e] < e_len[_between[key]]:
				_between[key] = e


## The road under (or nearest) a spot: [edge, metres from its `from` end], or [] if there's
## none within `reach` at about this height.
func locate(pos: Vector3, reach := 40.0) -> Array:
	var best := []
	var best_d := reach * reach
	for e: int in edges_near(pos, reach + 20.0):
		var pts := e_pts[e]
		var cum := e_cum[e]
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var seg := ab.length_squared()
			if seg < 0.0001:
				continue
			var k := clampf(Vector2(pos.x - a.x, pos.z - a.z).dot(ab) / seg, 0.0, 1.0)
			var q := a.lerp(b, k)
			var d := Vector2(q.x - pos.x, q.z - pos.z).length_squared()
			if d < best_d and absf(q.y - pos.y) < 4.0:
				best_d = d
				best = [e, lerpf(cum[i], cum[i + 1], k)]
	return best


## The way from one spot to another by road, wrong way up one-way streets if need be:
## points down the middle of the road every `step` metres, with the road's width at each,
## as [PackedVector3Array, PackedFloat32Array]. It runs on for `beyond` metres past the end
## in the direction `heading_for`, and is cut off after `most` metres. [] if there's no way.
## `legal`: only the way the traffic goes, after all.
func route(from: Vector3, facing: Vector3, to: Vector3, heading_for: Vector3, step := 4.0,
		beyond := 40.0, most := 420.0, legal := false) -> Array:
	if _star == null:
		_build_star()
	var s := locate(from)
	var t := locate(to)
	if s.is_empty() or t.is_empty():
		return []
	var se: int = s[0]
	var te: int = t[0]
	var sd: float = s[1]
	var td: float = t[1]
	var raw := PackedVector3Array()
	var wide := PackedFloat32Array()
	var into := 1  # which way we drive along the last road
	var star := _legal if legal else _star
	if se == te and (not legal or _may(se, 1 if td >= sd else -1)):
		into = 1 if td >= sd else -1
		_stretch(raw, wide, se, sd, td)
	else:
		var best := INF
		var way := PackedInt64Array()
		var out_dir := 1
		for sdir: int in [1, -1]:
			if legal and not _may(se, sdir):
				continue
			var a := end_node(se, sdir)
			var first := e_len[se] - sd if sdir > 0 else sd
			# Turning round costs time.
			if tangent_at(se, sd, sdir).dot(facing) < 0.0:
				first += 45.0
			for tdir: int in [1, -1]:
				if legal and not _may(te, tdir):
					continue
				var b := start_node(te, tdir)
				var last := td if tdir > 0 else e_len[te] - td
				if first + last + node_pos[a].distance_to(node_pos[b]) >= best:
					continue
				var ids := star.get_id_path(a, b)
				if ids.is_empty():
					continue
				var cost := first + last
				for i in ids.size() - 1:
					cost += node_pos[ids[i]].distance_to(node_pos[ids[i + 1]])
				if cost < best:
					best = cost
					way = ids
					out_dir = sdir
					into = tdir
		if best == INF:
			return []
		_stretch(raw, wide, se, sd, e_len[se] if out_dir > 0 else 0.0)
		for i in way.size() - 1:
			var e: int = _between[Vector2i(way[i], way[i + 1])]
			var ahead := e_from[e] == way[i]
			_stretch(raw, wide, e, 0.0 if ahead else e_len[e], e_len[e] if ahead else 0.0)
		_stretch(raw, wide, te, 0.0 if into > 0 else e_len[te], td)
	# And on past them, the way they're going.
	if beyond > 0.0:
		if heading_for.length_squared() > 1.0:
			into = 1 if tangent_at(te, td, 1).dot(heading_for) >= 0.0 else -1
		_stretch(raw, wide, te, td, clampf(td + beyond * into, 0.0, e_len[te]))
	return _even_out(raw, wide, step, most)


func _may(e: int, dir: int) -> bool:
	return lanes(e, dir) > 0 and e_oneway[e] != -dir


## Adds a road's centreline between two distances along it.
func _stretch(raw: PackedVector3Array, wide: PackedFloat32Array, e: int, a: float, b: float) -> void:
	var pts := e_pts[e]
	var cum := e_cum[e]
	raw.append(centre_at(e, a))
	wide.append(e_width[e])
	if b > a:
		for i in pts.size():
			if cum[i] > a and cum[i] < b:
				raw.append(pts[i])
				wide.append(e_width[e])
	else:
		for i in range(pts.size() - 1, -1, -1):
			if cum[i] < a and cum[i] > b:
				raw.append(pts[i])
				wide.append(e_width[e])
	raw.append(centre_at(e, b))
	wide.append(e_width[e])


## Evenly spaced points along a line, with its corners rounded off.
static func _even_out(raw: PackedVector3Array, wide: PackedFloat32Array, step: float, most: float) -> Array:
	var pts := PackedVector3Array()
	var w := PackedFloat32Array()
	var want := 0.0
	var run := 0.0
	for i in raw.size() - 1:
		var seg := raw[i].distance_to(raw[i + 1])
		while want <= run + seg and seg > 0.001 and want < most:
			pts.append(raw[i].lerp(raw[i + 1], (want - run) / seg))
			w.append(minf(wide[i], wide[i + 1]))
			want += step
		run += seg
	for turn in 2:
		var was := pts.duplicate()
		for i in range(1, pts.size() - 1):
			pts[i] = (was[i - 1] + was[i] * 2.0 + was[i + 1]) * 0.25
	return [pts, w] if pts.size() >= 6 else []
