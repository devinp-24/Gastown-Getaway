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

## Before adding a model: clean it

Run every new model through the cleaner, then copy the result here:

```
godot --headless --script tools/clean_model.gd -- MyCar.glb cars/models/mycar.glb
```

Add `--gentle` for ordinary cars with nothing written on their sides: it takes only the badges
on the nose, tail and wheel hubs and the model name on the boot. Without it, detailed wheels
lose their spokes and doors their handles. Look at the car afterwards either way.

Whatever it misses (a model name, plate text, a company's name on the doors), take off with
`--clear=x0,y0,z0,x1,y1,z1,size`: every piece smaller than `size` in that box, with x measured
from the centreline. The game can add its own lettering: `door_text` and `roof_sign`.

It keeps only the vehicle (Blender files often carry other models along), strips the
suffixes Blender adds to names (`wheel_fl.Urus` becomes `wheel_fl`), and removes lettering
and badges, since the game has no real brand names or logos: text turned into a mesh,
stacked decal emblems, and small parts on the centreline of the nose and tail. Name the
file after the kind of vehicle (`suv.glb`), not the real model, and give the car a made-up
`display_name`.

Colours can be vertex colours (what most Blender scripts produce) or material colours;
both work, and the paint picker recolours either. A police car can set
`emergency_lights = true` (flashers, horn button works the siren) and `door_text`.

## A car that only appears in traffic

Put its `.tres` in `cars/traffic/` and add it to `KINDS` in `scripts/traffic/traffic.gd` with how
common it is (the numbers should add up to 1), whether to repaint it, and whether it keeps to
main roads. `POLICE` below it is the police car's place in that list. Check it with
`--screenshot=/tmp/a.png --traffic --look-at=N`.
