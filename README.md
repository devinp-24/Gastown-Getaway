# Gastown Getaway

A free-roam arcade city racer set in Vancouver, inspired by **Midtown Madness** (1999).
Built with Godot 4.8, runs on macOS (Intel and Apple Silicon) and Windows.

**Status:** Milestone 2 is done: drive around real downtown Vancouver, built from
OpenStreetMap, with Stanley Park, the bridges and landmarks from the Steam Clock to Science
World. Next up is Blitz mode. See [docs/DESIGN.md](docs/DESIGN.md) for the roadmap.

![Gastown Getaway: Science World](docs/screenshot.png)
![Gastown Getaway: downtown from above](docs/aerial.png)

> Fan project. It isn't affiliated with Microsoft or Rockstar, and it contains no assets
> from the original game.
>
> Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, ODbL.

## Open it

1. Download **Godot 4.8** (the standard version, not .NET) from https://godotengine.org/download.
2. Open Godot, click **Import**, and choose this folder's `project.godot`.
3. Press **F5**, or the ▶ button in the top right, to play.

The first time you open it, Godot takes a minute or so to import the city.

You start on cobbled Water Street in Gastown, facing the Steam Clock. The street you're on
shows at the bottom of the screen, and the neighbourhood name pops up as you enter it.
Fall into the water and you're put back on the nearest road.

Press **M** for the city map: it labels the landmarks (BC Place, Science World, Canada
Place, the Granville Strip, Senakw...) and you can click one to drive straight there.
Press **T** to change the time of day: afternoon, sunset, night and sunrise. At night,
the windows, shopfronts, street lamps and Granville's neon light up.

## Controls

| Action | Keyboard | Gamepad |
|---|---|---|
| Accelerate | W / Up | A or Right trigger |
| Brake / reverse | S / Down | X or Left trigger |
| Steer | A, D / Left, Right | Left stick or D-pad |
| Handbrake (slide) | Space | B |
| Horn | H | Left stick click |
| Reset car upright | R | Y |
| Change camera | C | Back / View |
| Change car | Tab or 1-3 | Right bumper |
| City map (click a place to go there) | M | D-pad down |
| Time of day | T | D-pad up |
| Show / hide help | F1 | |
| Pause (Q to quit) | Esc | Start / Menu |

## Share it with friends (Mac + Windows)

You make the builds once from your Mac. Friends don't need Godot installed.

1. In Godot: **Editor → Manage Export Templates → Download and Install**. This is a one-time
   download of about 1 GB.
2. **Project → Export**. Two presets are already set up:
   - **Windows**: a single `Gastown Getaway Windows.exe` file. Send it as is.
   - **macOS**: `Gastown Getaway Mac.zip`, containing `Gastown Getaway.app`. It runs on Intel and Apple Silicon Macs.
3. Click **Export All**. The files go into `build/`.

The builds aren't signed with a paid Apple or Microsoft certificate, so the first launch shows
a warning:
- **Windows** ("Windows protected your PC"): click **More info → Run anyway**.
- **Mac** ("can't be opened" / "not verified"): open **System Settings → Privacy & Security**,
  scroll down and click **Open Anyway**.

## Project layout

```
cars/            one .tres file per car (all handling numbers live here)
docs/DESIGN.md   Midtown Madness feature checklist and roadmap
map/             generated Vancouver city (see map/README.md)
textures/        building facade textures + night window maps (tools/make_textures.py)
tools/           OpenStreetMap to Godot map importer and texture generator (Python)
scenes/          main.tscn (the game), car.tscn
scripts/
  main.gd          wires everything together, car switching, pause, test hooks
  car.gd           arcade sphere-car physics and the box-built car model
  car_stats.gd     the CarStats resource type
  vancouver.gd     loads the city, materials, water, mountains, trees, street names
  landmarks.gd     hand-built landmark models, Granville neon and venue signs
  time_of_day.gd   afternoon / sunset / night / sunrise
  city_map.gd      full-screen map with fast travel
  chase_camera.gd  near, far and hood cameras
  hud.gd           speedometer, minimap, help, pause screen
  engine_audio.gd  synthesised engine and horn
  game_input.gd    keyboard and gamepad bindings
```

## Automated checks

Run from this folder with Godot on your PATH. On a Mac, the binary is at
`/Applications/Godot.app/Contents/MacOS/Godot`.

```
godot --headless --path . -- --autotest
```

This drives scripted checks (start in Gastown on Water Street, throttle, brake, reverse,
every car, up the Burrard Bridge, a swim in False Creek, a reset, night mode, the city map
and fast travel) and a bounce test: flat out down the 16 longest straight streets, failing
if the car is ever kicked into the air on level ground. It prints `AUTOTEST PASSED` or the
problems it found.

`-- --screenshot=shot.png [--at=science_world] [--aerial] [--view=0|1|2] [--car=0|1|2]`
saves a gameplay screenshot, optionally near a landmark (keys are in
`map/vancouver.json`). This one needs a window, so leave out `--headless`.
