class_name CarStats
extends Resource
## Everything that makes one car feel different from another.
## Each car is a .tres file in res://cars/ - duplicate one to add a new car.

@export_group("Identity")
@export var display_name := "Car"
@export_multiline var description := ""

@export_group("Performance")
## Top speed on flat ground.
@export var top_speed_mph := 110.0
## Forward acceleration at low speed, in m/s^2.
@export var acceleration := 10.0
## Braking deceleration, in m/s^2.
@export var brake_strength := 22.0
@export var reverse_speed_mph := 25.0

@export_group("Handling")
## Yaw rate at full lock, in radians per second.
@export var steer_rate := 2.2
## How hard sideways sliding is cancelled (higher = less drift).
@export var grip := 6.0
## Grip while the handbrake is held - low values make big slides.
@export var handbrake_grip := 1.0

@export_group("Physics body")
@export var ball_radius := 0.6
@export var mass := 1200.0
## How much of a beating it takes: 2 needs twice the crashes of 1 before it gives up.
@export_range(0.4, 4.0) var toughness := 1.0

@export_group("Look")
## Whether opponents may drive it. Adding a car to their pool changes how hard the races are.
@export var in_opponent_pool := true
## Optional .glb model (see cars/models/README.md). Without one, the car is built
## from boxes using the sizes below.
@export var model: PackedScene
## A model that may not be there (scripts/secrets.gd loads it): the public repository leaves
## the secret cars' models out.
@export var model_path := ""
## Hidden in the city: its id in scripts/secrets.gd. "" for every other car.
@export var secret := ""
## Only ever its own colours: repainting would wipe out what's drawn on it.
@export var fixed_paint := false
## Paint the model's "paint" material in body_color.
@export var recolor_paint := false
@export var body_size := Vector3(1.8, 0.7, 4.2)
## Set y to 0 for cars without a separate cabin (e.g. the bus).
@export var cabin_size := Vector3(1.6, 0.6, 2.0)
@export var cabin_offset_z := 0.2
## Draws a band of windows along the body (bus-style) instead of a cabin.
@export var glass_band := false
@export var ground_clearance := 0.3
@export var wheel_radius := 0.36
@export var wheel_width := 0.26
## Distance between the front and rear axles.
@export var wheelbase := 2.6
@export var body_color := Color(0.8, 0.1, 0.1)
@export var trim_color := Color(0.12, 0.12, 0.14)

## Police car: red and blue flashers on the roof, and the horn button works the siren.
@export var emergency_lights := false
## Lettering the game adds down both sides (e.g. "POLICE"), in its own font.
@export var door_text := ""
## Lettering on both faces of a roof sign (e.g. "TAXI"), the middle of the sign, and how far
## from it each face is.
@export var roof_sign := ""
@export var roof_sign_at := Vector3.ZERO
@export var roof_sign_depth := 0.13
@export_group("Feel")
## Multiplies the chase camera distance. Big vehicles need more.
@export var camera_scale := 1.0
## Which engine it sounds like: a name in sounds/engines.json.
@export var engine_sound := "cascade"
## Gears you can hear it change through (1: electric).
@export var gears := 5
