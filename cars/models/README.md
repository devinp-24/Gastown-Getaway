# Custom car models

Drop a `.glb` here and point a car's `.tres` file at it (`model = ExtResource(...)`, or set
**Model** in the Godot inspector). Cars without a model are built from boxes.

## What the game expects

- **Format:** glTF 2.0 binary (`.glb`), one file per vehicle.
- **Scale:** metres, at real-world size.
- **Orientation:** Y up, and the front of the vehicle facing **−Z**. In Blender that means
  front facing **+Y**; the glTF exporter converts it.
- **Origin:** at ground level, in the middle of the footprint, with the tyres on the ground.
- **Wheels:** four objects named `wheel_fl`, `wheel_fr`, `wheel_rl` and `wheel_rr`, each
  with its origin at the wheel centre. The game spins all four and steers the front two.
- **Materials** recognised by name:
  - `paint`: recoloured with the car's `body_color` if `recolor_paint` is on.
  - `lights_front` and `lights_rear`: glow, and brighter at night.
  - Anything else (`glass`, `trim`...) is used as is.
- **Budget:** under about 5,000 triangles per car (8,000 for a bus), so it runs smoothly on
  older laptops.
- The collision body is still the invisible sphere, so set the `.tres` `ball_radius` and
  `wheelbase` to roughly match the model.
