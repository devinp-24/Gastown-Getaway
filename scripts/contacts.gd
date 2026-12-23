class_name Contacts
extends RefCounted
## Cars bumping into each other: yours, opponents (versus.gd) and police (police.gd).
##
## The cars' physics balls are much shorter than their bodies, so contact is worked out
## here: each car is a row of circles along its length. Overlapping cars are pushed apart,
## share momentum by weight, and a knock off-centre turns them, so you can tip someone
## into a spin (and so can the police).

## All of it was picked by driving four versions back to back (see "Collisions" in
## docs/DESIGN.md); `--only=collision` measures it.

## 0 = a shove, 1 = billiard balls.
const BOUNCE := 0.05
## How much a knock turns you, and the speed (m/s) below which one from behind doesn't.
const TWIST := 1.25
const TWIST_FROM := 1.4

## Pushes two cars apart if they overlap. Returns how fast they were closing (m/s), or
## -1 if they aren't touching.
static func bump(a: Node3D, b: Node3D) -> float:
	var pa: Vector3 = a.ball.global_position
	var pb: Vector3 = b.ball.global_position
	var la: float = a.half_length()
	var lb: float = b.half_length()
	var d := Vector2(pb.x - pa.x, pb.z - pa.z)
	if absf(pb.y - pa.y) > 2.0 or d.length_squared() > (la + lb + 1.0) * (la + lb + 1.0):
		return -1.0
	var ra: float = a.stats.body_size.x * 0.5
	var rb: float = b.stats.body_size.x * 0.5
	var fa: Vector3 = a.forward()
	var fb: Vector3 = b.forward()
	var na := ceili(la / ra)
	var nb := ceili(lb / rb)
	var deep := 0.0
	var normal := Vector2.ZERO
	var arm_a := 0.0
	var arm_b := 0.0
	for i in na:
		var oa := lerpf(-la + ra, la - ra, float(i) / maxf(na - 1, 1))
		var ca := Vector2(pa.x + fa.x * oa, pa.z + fa.z * oa)
		for j in nb:
			var ob := lerpf(-lb + rb, lb - rb, float(j) / maxf(nb - 1, 1))
			var cb := Vector2(pb.x + fb.x * ob, pb.z + fb.z * ob)
			var gap := ca.distance_to(cb)
			if ra + rb - gap > deep:
				deep = ra + rb - gap
				normal = (cb - ca) / maxf(gap, 0.01) if gap > 0.01 else d.normalized()
				arm_a = oa
				arm_b = ob
	if deep <= 0.0:
		return -1.0
	return _shove(a, b, Vector3(normal.x, 0.0, normal.y), deep, arm_a, arm_b)


## A shove with weight behind it. Cars have flat ends, so running into the back of someone
## pushes them forwards, not off sideways; and only a real hit on a corner turns them.
static func _shove(a: Node3D, b: Node3D, n: Vector3, deep: float, arm_a: float, arm_b: float) -> float:
	var fa: Vector3 = a.forward()
	var fb: Vector3 = b.forward()
	var pa: Vector3 = a.ball.global_position
	var pb: Vector3 = b.ball.global_position
	if absf(fa.dot(fb)) > 0.8:
		# Nose to tail, or side by side? Whichever way they overlap least. (Half a metre in
		# favour of the ends, because the circles round off the corners.)
		var d := pb - pa
		var long_over: float = a.half_length() + b.half_length() - absf(d.dot(fa))
		var wide_over: float = (a.stats.body_size.x + b.stats.body_size.x) * 0.5 - absf(d.dot(a.right()))
		if long_over < wide_over + 0.5:
			n = n.lerp(fa * signf(d.dot(fa)), 0.85).normalized()
		else:
			n = n.lerp(a.right() * signf(d.dot(a.right())), 0.6).normalized()
	var ma: float = a.stats.mass
	var mb: float = b.stats.mass
	var share_a := mb / (ma + mb)
	var share_b := ma / (ma + mb)
	var va: Vector3 = a.ball.linear_velocity
	var vb: Vector3 = b.ball.linear_velocity
	var closing := (va - vb).dot(n)
	var hit := maxf(closing, 0.0) * (1.0 + BOUNCE)
	# Ease apart at a walking pace, no faster than needed.
	var apart := maxf(clampf((deep - 0.03) * 6.0, 0.0, 1.8) - maxf(-closing, 0.0) - maxf(hit - closing, 0.0), 0.0) if deep > 0.03 else 0.0
	a.ball.linear_velocity -= n * (hit + apart) * share_a
	b.ball.linear_velocity += n * (hit + apart) * share_b
	if closing > 1.5:
		# Whoever was going faster into it did the hitting; the other gets a moment's grace.
		if absf(va.dot(n)) > absf(vb.dot(n)):
			b.steady()
		else:
			a.steady()
	if hit > 0.5:
		# Where they met, halfway between the two circles that touched.
		var at := (pa + fa * arm_a + pb + fb * arm_b) * 0.5
		a.knock_turn(_spin(a.right(), at - pa, -n, hit * share_a))
		b.knock_turn(_spin(b.right(), at - pb, n, hit * share_b))
	return maxf(closing, 0.0)


## How far a shove of `hit` m/s turns a car whose right side is `r`. A push from behind has
## to be a big one; the same push sideways on a back corner is how you spin someone.
static func _spin(r: Vector3, at: Vector3, n: Vector3, hit: float) -> float:
	var side := absf(n.dot(r))
	return _lever(at, n) * maxf(hit - TWIST_FROM * lerpf(1.0, 0.24, side), 0.0) * TWIST * lerpf(1.0, 2.6, side)


## Yaw from a push `n` at `r` from a car's middle: along its length or off to one side.
static func _lever(r: Vector3, n: Vector3) -> float:
	return clampf((r.z * n.x - r.x * n.z) * 0.09, -0.3, 0.3)
