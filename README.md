# Gastown Getaway

A free-roam arcade city racer set in Vancouver, inspired by **Midtown Madness** (1999).
Built with Godot 4.8, runs on macOS (Intel and Apple Silicon) and Windows.

**Status:** go to work: drive a taxi around town against the clock, or a city bus on eight real
Vancouver routes. Before that: UBC's best-loved places, modelled from photos: Chaucer Hall, Marine Drive, Computer Science,
Rec North, the outdoor court and the Rose Garden. Before that: race the ghost of your own best run, or a friend's, and go for bronze, silver and gold in
every race. Before that: UBC, the whole campus, from the Clock Tower to the Museum of
Anthropology, and the real roads there from Kits. Before that: the main menu became a place: a rooftop car meet at night that you drive around,
right after the title. Before that: ten cars, five of them earned by racing; engines that each sound
like what they are, from the police car's V8 rumble to the hum of the electrics; and an original
soundtrack. Before that: race in sun, cloud, rain or snow, and drive straight through
lamp posts, newspaper boxes, mailboxes, bins, hydrants, parking meters and signs. Before
that: damage, and police who come after you for speeding, hit-and-runs and running into them
(lose them, wreck them, or pull over); eight Checkpoint races through live traffic and eight
Circuit races on closed lap courses, against up to seven AI drivers at three skill levels (on
Legendary their cars do their real top speeds); traffic and buses that keep
to their lanes, stop at Vancouver's real traffic lights and stop signs, honk, and go flying
when you hit them; pedestrians who leap out of your way; Blitz races through real downtown
Vancouver (built from OpenStreetMap); and
ten cars, from a hatchback and an electric pickup to a hypercar and a city bus, plus taxis and
sedans that only appear in traffic, so racers stand out. Newest: a hidden collection (paints, wheels and secret cars, found by clue and by ear), the Exchange residence at UBC with its bus loop and rooftop garden, and two storefronts on Alberni Street. Next up: a world leaderboard. See [docs/DESIGN.md](docs/DESIGN.md) for the roadmap.

![Gastown Getaway: the rooftop menu](docs/menu.png)
![Gastown Getaway: racing a ghost](docs/ghost.png)
![Gastown Getaway: the UBC campus](docs/ubc.png)
![Gastown Getaway: Taxi and Bus](docs/jobs.png)
![Gastown Getaway: Chaucer Hall, Computer Science, Marine Drive, the court, Rec North and the Rose Garden](docs/campus.png)
![Gastown Getaway: the Exchange residence, Alberni Street and the hidden paints and wheels](docs/hidden.png)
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

Press any key on the title and you're on a parkade roof: drive into a glowing bay to open Races, Free Roam, Garage, Records or
Options, or pull up to a parked car and press **E** to take it. In a hurry? Keys **1** to **5** go
straight there.

Free Roam starts on cobbled Water Street in Gastown, facing the Steam Clock. The street you're on
shows at the bottom of the screen, and the neighbourhood name pops up as you enter it.
Fall into the water and you're put back on the nearest road.

**Blitz races:** pick one in the **Races** bay. Drive through every checkpoint
in order before the clock runs out, taking any route you like: follow the yellow arrow and
the light beam over the next checkpoint. Winning a race unlocks the next one, and your best
times are saved. There are six races, from a Gastown warm-up to a lap of Stanley Park and
a run over all three False Creek bridges.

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
| Horn (siren in the police car) | H | Left stick click |
| Reset car upright | R | Y |
| Restart the race (hold; tap once it's over) | Backspace | Left bumper |
| Take a parked car (rooftop menu) | E | Y |
| Change camera | C | Back / View |
| Change car | Tab or 1-9, 0 | Right bumper |
| City map (click a place to go there) | M | D-pad down |
| Time of day | T | D-pad up |
| Weather (Cruise only) | Y | |
| Next song | N | |
| Show / hide help | F1 | |
| Frame rate counter | F3 | Right stick click |
| Pause; on the roof, the shortcuts | Esc | Start / Menu |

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
cars/traffic/    cars that only appear in traffic
cars/models/     optional custom .glb car models (see the README there)
races/           Blitz, Checkpoint and Circuit races, and the opponents' racing lines in races/lines/
                 (generated by tools/make_races.py)
docs/DESIGN.md   Midtown Madness feature checklist and roadmap
map/             generated Vancouver city (see map/README.md)
textures/        building facade textures + night window maps (tools/make_textures.py)
fonts/           Permanent Marker and Barlow Condensed (open licences, see fonts/README.md)
music/           soundtrack (tools/make_music.py)
sounds/          engines, tyres, crashes (tools/make_sounds.py)
tools/           OpenStreetMap to Godot map importer and texture generator (Python),
                 and clean_model.gd (prepares a car .glb: see cars/models/README.md)
scenes/          main.tscn (the game), car.tscn
scripts/
  main.gd          wires everything together, car switching, pause, test hooks
  car.gd           arcade sphere-car physics and the box-built car model
  car_stats.gd     the CarStats resource type
  car_damage.gd    dents, sparks, smoke and fire
  vancouver.gd     loads the city, materials, water, mountains, trees, street names
  landmarks.gd     hand-built landmark models, Granville neon and venue signs
  time_of_day.gd   afternoon / sunset / night / sunrise
  weather.gd       sunny / cloudy / rain / snow: grip, sky, rain and snowflakes
  spray.gd         spray and snow off the wheels
  street_props.gd  lamp posts, boxes, bins and signs you can knock over
  city_map.gd      full-screen map with fast travel
  blitz.gd         Blitz races: gates, timer, checkpoints
  versus.gd        Checkpoint races: the grid, places, wrecks
  circuit.gd       Circuit races: laps, best lap, wrong way
  ghosts.gd        ghosts on disk, yours and friends'
  ghost_race.gd    records your runs and plays a ghost back
  ghost_car.gd     the see-through car
  medals.gd        bronze, silver and gold times (races/medals.json)
  barriers.gd      the barriers and arrow boards round a circuit
  racer.gd         an AI opponent
  police.gd        who gets chased, backup, getting away
  cop.gd           a police car in a chase (drives like racer.gd, but after you)
  contacts.gd      cars bumping into each other
  traffic/         road graph (road_net.gd), traffic AI (traffic.gd), traffic lights,
                   pedestrians
  rooftop.gd       the main menu: a parkade roof you drive around, its bays and parked cars
  menu_camera.gd   the slow fly-by of Vancouver behind the title
  front_end.gd     its panels: races, free roam, garage, records, options, controls
  ui/              menu look (ui_kit.gd) and widgets: neon panel, selector,
                   stat bar, arrow button, showroom (3D turntable)
  settings.gd      volumes, fullscreen, VSync
  menu.gd          in-game pause menu and race results
  save_data.gd     best times, unlocks, settings and last menu choices
  sfx.gd           race sounds, crashes and scrapes
  garage.gd        which cars are unlocked, and how to earn the rest
  gearbox.gd       pretend gears, for how a car sounds
  engine_voice.gd  finds each engine's recordings
  music.gd         menu and driving music
  chase_camera.gd  near, far and hood cameras
  hud.gd           speedometer, damage bar, minimap, police warning, help
  engine_audio.gd  your car's engine, turbo, tyres, wind, horn and siren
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
fast travel to every place, the drive from Senakw to UBC, a full Blitz race with unlock, save and time-out, all three
False Creek bridges both ways, traffic (lanes, lights, stopping, honking, a crash), pedestrians leaping clear, and the
menus from the rooftop to Go Drive!) and a bounce test: flat out down the 16 longest straight streets, failing
if the car is ever kicked into the air on level ground. It prints `AUTOTEST PASSED` or the
problems it found.

`-- --screenshot=shot.png [--at=science_world] [--aerial] [--view=0|1|2] [--car=0|1|2]`
saves a gameplay screenshot, optionally near a landmark (keys are in
`map/vancouver.json`). This one needs a window, so leave out `--headless`.
