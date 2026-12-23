class_name Gearbox
extends RefCounted
## Pretend gears, only for how a car sounds: revs climb to the red line, drop on each shift
## and hold a lower gear when you slow down. One gear means electric: revs follow the speed.

const SHIFT_TIME := 0.13

var gear := 0
## 0..1 of the red line.
var revs := 0.15
## Seconds left of the shift under way (the power is cut).
var shifting := 0.0
## True for the one update in which it shifted up.
var went_up := false


## How much of top speed gear `g` of `n` reaches at the red line.
static func reach(g: int, n: int) -> float:
	if n <= 1:
		return 1.0
	var first := 0.24 if n >= 6 else 0.3
	return first * pow(1.03 / first, float(g) / (n - 1))


## `frac`: speed as a share of top speed.
func update(delta: float, frac: float, throttle: float, gears: int) -> void:
	went_up = false
	shifting = maxf(shifting - delta, 0.0)
	gear = mini(gear, gears - 1)
	var want := frac / reach(gear, gears)
	if gears > 1:
		if shifting <= 0.0:
			if gear < gears - 1 and want > (0.97 if throttle > 0.4 else 0.62):
				gear += 1
				shifting = SHIFT_TIME
				went_up = throttle > 0.4
			elif gear > 0 and frac / reach(gear - 1, gears) < (0.8 if throttle > 0.4 else 0.42):
				gear -= 1
				shifting = SHIFT_TIME * 0.7
			want = frac / reach(gear, gears)
		# Pulling away, the clutch slips and the engine revs ahead of the wheels.
		if gear == 0:
			want = maxf(want, 0.1 + 0.36 * throttle * clampf(1.0 - want, 0.0, 1.0))
	want = clampf(want, 0.0, 1.03)
	revs = lerpf(revs, want, 1.0 - exp(-(16.0 if shifting > 0.0 else 11.0) * delta))
