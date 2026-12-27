# Gastown Getaway: design notes

Gastown Getaway is a fan-made open-world arcade city racer set in Vancouver. The goal is
to play as close to **Midtown Madness (Angel Studios / Microsoft, 1999)** as possible,
while using only original content. Midtown Madness had Chicago; we have Vancouver.

## The one rule: copy the feel, not the assets

Game mechanics, modes and handling can't be owned, so we recreate them closely. Copyrighted
and trademarked material can be owned, so we don't use any of it:

| Recreate freely | Never use |
|---|---|
| Free-roam driving in a real city grid | The name "Midtown Madness" or its logo |
| Blitz / Circuit / Checkpoint / Cruise / Cops & Robbers rules | Models, textures, sounds, music or UI art from the original game files |
| Unlocking cars by winning races | Real car brand names or logos (use lookalikes with made-up names) |
| Weather and time-of-day choices | |
| Traffic that obeys lights while you don't | |
| A real city's street layout and buildings (OpenStreetMap, credit required) | Company names on buildings (e.g. the stadiums' sponsor names) |

This keeps the game free to share with friends and safe to put on GitHub and in a portfolio.

## What Midtown Madness 1 had (the parity checklist)

### Modes
- [x] **Cruise**: drive anywhere with no goal. *(Milestone 1)*
- [x] **Blitz**: hit the checkpoints in order, then the finish, inside a time limit. Choose
      your own route. *(Milestone 3: six races, see below)*
- [x] **Checkpoint**: race AI opponents to a finish through live traffic and pedestrians.
      *(Milestone 5: eight races, see "Checkpoint races" below)*
- [x] **Circuit**: barriers close off city streets to form a lap course, racing AI opponents.
      *(Milestone 5: eight courses, see "Circuit races" below)*
- [ ] **Cops & Robbers** (multiplayer): two teams each steal the other team's gold and bring it back to their own hideout.
- [x] Each race mode is a list of missions; winning one unlocks the next. Best times saved.

### Cars
- [x] Several cars with very different handling, from a compact to a city bus.
- [x] Custom `.glb` car models: see `cars/models/README.md`.
- [x] 10 total: 5 to start with and 5 to unlock. *(Milestone 8, see "Unlocking cars")*
- [x] Roster so far, all with made-up names (models made by Dev, cleaned with
      `tools/clean_model.gd`): Cascade (sedan, the default), Cruiser (police pursuit car:
      flashers, and the horn button works the siren, like the original's cop car),
      Cypress (luxury SUV), Tantalus (sports sedan), Fiamma (mid-engined supercar), Velox (hypercar, the fastest),
      Metro Bus. Performance is scaled from real-world figures; the autotest drag-races
      them to keep the order (bus < Cascade < Cruiser < Cypress < Tantalus < Fiamma < Velox).
      The Tantalus isn't one of the opponents' cars (`in_opponent_pool`): who you race decides
      how hard the races are, and that was settled before it arrived.
- [x] Also: Kits (turbo hatchback, the most agile), Galvani (electric super sedan: the hardest
      launch of all, but a lower top speed than the supercars) and Blackcomb (three-tonne
      electric pickup). None is in the opponents' pool.
- [x] Damage: smoke as it builds up, then the car is disabled. That fails a Blitz or Checkpoint
      race. In Circuit or Cruise, the car is restored after a short delay. *(Milestone 6)*

### City and atmosphere
- [x] Downtown Vancouver imported from OpenStreetMap: about 7,400 buildings (with real
      heights and 3D shapes where mapped), streets, sidewalks, parks, beaches, the seawall,
      30,000 trees and drivable bridges (Burrard, Granville, Cambie, the Georgia viaducts).
- [x] Recognisable landmarks: Steam Clock, Gassy Jack, Harbour Centre, Canada Place sails,
      Science World, BC Place, Rogers Arena, Vancouver House, Hotel Vancouver, Marine
      Building, Central Library, Digital Orca, Olympic Cauldron, Inukshuk, Brockton Point
      totems and lighthouse, Nine O'Clock Gun, Chinatown Millennium Gate, Burrard Bridge
      towers, Davie Village rainbow crosswalks, and cobbled Water Street.
- [x] Street and neighbourhood names on the HUD as you drive.
- [x] Granville Strip: neon blade signs, an arch, and the famous venues' signs (parody names:
      THE ROXIE, ADMIRAL BALLROOM, ORPHEON, ROGUE). Real names would be a one-line change
      in `VENUES` in `tools/build_city.py`, but parody keeps the game free to share.
- [x] Senakw towers at the south end of the Burrard Bridge, with lit crowns.
- [x] Facade variety: office, ribbon-window, grid, glass curtain, Vancouver glass-and-balcony
      condo, Gastown brick, West End walk-ups, Kits houses; shopfronts on shopping streets;
      rooftop structures on towers.
- [x] North Shore mountains on the horizon.
- [ ] More landmarks: Granville Island sign and market, Lions Gate Bridge towers, Granville
      Street neon, Olympic Village, Kits Pool, the Aquarium.
- [x] Knock-over street props (lamp posts, mailboxes, newspaper boxes).
- [x] Time of day: sunrise, afternoon, sunset, night (T). Lit windows, shops, lamps and neon at night.
- [x] Weather: sunny, cloudy, rain, snow.
- [x] Ambient traffic that follows lanes and stops at traffic lights. *(Milestone 4)*
- [x] Pedestrians on sidewalks who dive out of the way (they never get hit, as in the original).
- [x] Police who chase you for speeding or crashing into them. *(Milestone 6)*
- [x] Settings for traffic, pedestrian and police density.

### Presentation
- [x] Chase cameras (near and far) and a hood camera.
- [x] North-up minimap, plus a full city map (M) with landmarks and fast travel.
- [x] Speed in MPH. Engine sound with gear changes, and a horn.
- [x] Main menu, car select screen with car stats, race results screen. *(A rooftop you drive
      around: see "The menus" below)*
- [x] Radio-style music: four original tracks. *(Milestone 8, see "Sound and music")*

## Milestones

1. **Drive around a city block** ✅
   Arcade car physics, placeholder grid city, cameras, HUD, minimap, engine sound, 3 cars.
2. **Real Vancouver** ✅ Import the downtown peninsula from OpenStreetMap: Gastown, Coal
   Harbour, the West End, Yaletown and Stanley Park, with water on three sides as the natural
   edge of the map. The Burrard, Granville and Cambie bridges and the Lions Gate causeway are
   stretch goals. Pipeline: export the area from openstreetmap.org → build it in Blender with
   the free Blosm add-on (or a custom importer script) → export glTF → load it in Godot with
   collision. Landmarks get simple original models (Gastown Steam Clock, Canada Place sails,
   Science World's dome and more).
3. **Blitz mode** ✅ Checkpoint gates with light beams, countdown, timer, direction arrow,
   minimap marker, race select, results, unlocks and best times (`user://progress.cfg`).
   Races are generated by `tools/make_races.py`, which snaps each checkpoint to the road
   network and sets the time limit from the shortest road route:

   | # | Race | Time of day | Route | Limit |
   |---|---|---|---|---|
   | 1 | Gastown Getaway: Waterfront, Gassy Jack, Chinatown, Harbour Centre, Steam Clock | Afternoon | 2.2 km | 3:15 |
   | 2 | Senakw Commute: Senakw, Burrard Bridge, Hotel Vancouver, Marine Building, Canada Place | Sunrise | 3.7 km | 4:20 |
   | 3 | Strip Night: Robson Square, the Strip, the Orpheon, Davie Village, Vancouver House, the Roxie | Night | 4.1 km | 5:10 |
   | 4 | Seawall Sprint: Coal Harbour, totems, Lumberman's Arch, Prospect Point, Third and Second Beach, English Bay | Afternoon | 10.6 km | 10:40 |
   | 5 | Bridge Run: BC Place, Cambie Bridge, Olympic Village, Granville Island, Granville Bridge, Senakw, Burrard Bridge, Sunset Beach | Sunset | 9.0 km | 8:35 |
   | 6 | False Creek Loop: all the way round False Creek from Science World | Afternoon | 11.1 km | 9:55 |

   Time limits assume an average of 13 to 19 m/s, getting harder through the list. Tune
   `pace` and `slack` in `tools/make_races.py` after real playtesting.
4. **Traffic** ✅ Lane graph built from the street data, AI cars and buses, traffic
   lights and stop signs, crashes, pedestrians, density settings. See "Traffic and
   pedestrians" below.
5. **Checkpoint and Circuit races** ✅ Eight races through live traffic and eight closed
   lap courses against AI opponents, at three skill levels. See "Checkpoint races" and
   "Circuit races" below.
   Traffic has its own cars (`cars/traffic/`: Kerrisdale, Lonsdale, Fraser, Capilano, taxis) and the bus;
   nothing you race is in it, so in a Checkpoint race you can tell who's who.
6. **Damage and police** ✅ Cars dent, smoke and give out; patrol cars chase you for
   speeding and hit-and-runs. See "Damage" and "Police" below. (Pedestrians came with the
   traffic in Milestone 4.)
7. **Weather and knock-over street props** ✅ Sunny, cloudy, rain and snow, each with its own
   grip; 16,600 lamp posts, boxes, bins, meters and signs to drive through. See "Weather" and
   "Street props" below.
8. **Full car roster, unlockable cars, sound and music** ✅ See "Unlocking cars" and "Sound and
   music" below.
9. **Interactive menus** ✅ A rooftop car meet you drive around. See "The menus" below.

10. **Ghost racing and medals** ✅ Race your own best run or a friend's; bronze, silver and gold times;
    instant restart. See "Ghosts and medals" below.

Agreed after that, in this order (not started):

11. **Hidden collectibles and secret cars** ✅ Eight paints, six sets of wheels and three cars, found and
    never won: a clue and a chime instead of a map marker. See "The hidden collection" below.
12. **Taxi mode** ✅ Pick people up and drop them at real landmarks; each fare adds time to the clock.
    See "Jobs" below. (Done before 11, while Dev makes the secret cars.)
13. **Bus driver mode** ✅ Drive a real route, stop on time, go easy on the passengers. Traffic buses
    pull in at the real stops too, and are more common on the main bus streets.
14. **World leaderboard.** Best times online, with a board per car. Each time is sent with its ghost,
    so anyone can race the record and a faked time shows. Needs a small online service, not multiplayer.
15. **Cops & Robbers online.** Godot's high-level multiplayer API; host on one PC, friends join.

Added between 9 and 10: **the UBC campus** ✅, joined to Kits by the real roads. See "UBC and the
way there" below.

## How the map is made (Milestone 2)

`tools/osm_extract.py` pulls roads, buildings, the coastline, parks, trees, place names and
named landmarks for the downtown area out of an OpenStreetMap extract.
`tools/build_city.py` turns that into `map/vancouver.glb` and `map/vancouver.json`:

- **Land and water**: the coastline is split into land and water faces (OSM keeps land on
  the left of coastline ways), and lakes are cut out. The water itself is one big plane in
  Godot, lower than the land, with a seawall face around every shore.
- **Ground**: streets are buffered to a width based on road type and lanes, then parks,
  beaches, forest and paths are cut so that no two surfaces overlap. Overlaps would
  flicker at a distance.
- **Buildings**: footprints are extruded using `height`, `building:levels` or a sensible
  default for the type. Where mappers drew 3D parts (`building:part`), the parts are used
  instead, which is how Harbour Centre gets its lookout and the Hotel Vancouver its
  stepped shape. Glass towers, Gastown brick and so on are picked by height and
  neighbourhood.
- **Bridges**: OSM bridges are flat, so deck height is made up: it climbs at 7.5% from
  wherever the bridge meets a street, up to 16 m over water or 8 m over land, with
  railings over water and piers that avoid the roads below.
- **Landmarks**: special buildings are matched by OSM name. Some are re-skinned, and some
  are hidden and rebuilt as hand-made models in `scripts/landmarks.gd`.

## Ghosts and medals (Milestone 10)

- **Recording** (`ghost_race.gd`): every race, the car's place, tilt, lean and steering are noted 15 times a
  second, counted in physics ticks so playback is exact at any frame rate. The race modes tell it when a race
  is lined up, starts and stops; checkpoints come from their signals.
- **What's kept** (`ghosts.gd`): your quickest run of each race, whatever place you finished. A circuit's
  ghost is a lap, and there are two: the lap from the grid and the best flying lap, so each lap is against one
  that started the same way. Beat your flying lap and you're racing the new one straight away.
- **The gap** at each checkpoint is beside the clock: green ahead, red behind.
- **The car** (`ghost_car.gd`) has no collision, casts no shadow, and fades out when it's on top of you.
  It's baked into five meshes (about 25 draw calls) and drawn in two passes, depth first, so you never see its
  insides.
- **Sharing**: Records, Ghosts. All your ghosts go in one `.ghosts` file; a friend's file is added with the
  button or by dropping it on the window. Files are read as plain values and checked thoroughly before
  use. A ghost made on different checkpoints (`course`) is ignored.
- **Medals** (`medals.gd`, `races/medals.json`) are worked out from your best times, so nothing extra is
  saved. The times come from the AI driving each race alone (`tools/make_medals.py`): on circuits gold is just
  off a Legendary Fiamma's lap, silver a Legendary Cypress, bronze a Professional Cascade; in traffic gold is
  about the quickest car on a Legendary grid. If they feel wrong, change the factors at the end of that file.
- **Restart**: hold Backspace or LB for half a second during a race, tap it afterwards. The countdown is shorter.
- No fast travel during a race any more, or any record could be faked.
- **Tests**: `--only=ghost,medal`. `--only=ghost_photo` takes pictures in a window.

## UBC and the way there

A second piece of map, west of the downtown one (`map/west.*`, from `tools/build_west.py`). They're
separate so that **downtown never changes**: its files, its races and the difficulty are untouched. The
new piece uses the same code as downtown (`build_city.py`), with its own lists.

- **What's in it**: the whole campus (every building and street west of the Pacific Spirit forest) plus
  the real roads there (West 4th, Broadway, West 10th, NW and SW Marine Drive, Chancellor, University
  Boulevard, 16th, and the streets that link them), with only the buildings along those roads
  (`CORRIDORS`). Side streets are short stubs, and traffic doesn't turn into them.
- **The joins**: both pieces meet at the old west edge, x = -2831.6. Roads cross it level. The west road
  graph continues downtown's numbering (`after` in `west_roads.json`), so traffic drives straight across.
  Rebuild the west piece whenever downtown is rebuilt.
- **Landmarks**: the Ladner Clock Tower, the Nest, Koerner Library, the Barber Learning Centre, the Museum
  of Anthropology, the Chan Centre, War Memorial Gym, Thunderbird Arena, the Engineering Cairn, the
  Reconciliation Pole, Martha Piper Plaza, Nitobe Garden and the entrance sign. All built in code in
  `scripts/landmarks.gd`, placed from OpenStreetMap.
- **Modelled from photos** (`scripts/campus.gd`): Chaucer Hall, the Marine Drive residences (three towers,
  the low blocks and the Commonsblock), ICICS with the X-Wing, Dempster next door, Rec North, the outdoor
  basketball court at Thunderbird and Health Sciences Mall, the Rose Garden, and the Exchange residence at Wesbrook
  Mall and Student Union Boulevard: four brick wings and a corner tower, the townhouses along the pavement, the
  garden on the podium, and the bus loop under it (`EX_*`). You can drive through the loop, and up both big
  staircases to the garden. `Kit` collects each one into
  a mesh with a surface per material, a separate mesh for railings and mullions that's only drawn nearby, and
  one plain shape for its shadow. Windows are holes with glass set back in them; never lay a pane on a wall, it
  flickers. Coordinates are metres on the campus grid from the middle of the building's outline. A new one
  needs an entry in `LANDMARKS` in `build_west.py` with `"replace": True` (that hides the plain building and
  its collision), a `_key()` in `landmarks.gd`, and `stop()` calls so cars can't drive through it.
- **Arriving**: map travel picks its own viewpoint; `ARRIVE` in `build_west.py` sets it by hand (Chaucer Hall
  and the court, which are best seen from the front).
- **What isn't real**: it's flat. The real campus is on a plateau about 90 m up, and 4th climbs to it.
- **Speed**: things are drawn less far out here than downtown (`_see_to()` in `vancouver.gd`), because the
  campus is dense with small buildings.
- **City map**: three pages (Downtown, UBC, Kits to Point Grey). Tab or the shoulder buttons turn them.
- **Tests**: `--only=ubc` drives the four roads over the join both ways at speed, then all the way from
  Senakw to the Clock Tower (8.9 km), and checks for traffic and people on campus. `--only=ubc_buildings`
  checks the ones in `campus.gd` are solid, and open where you can go in (through Rec North, onto the court).

## Jobs: Taxi and Bus

`scripts/job.gd` (extends `blitz.gd`) is what they share: it puts you in the job's vehicle and gives your
own car back after, listens for crashes, and ends with a score instead of a time. Medals for them are
scores where more is better (`Medals.scored()`), and a medal opens the next one.

- **Taxi** (`scripts/taxi.gd`, six shifts). Six people near you are hailing a cab, marked by how far they're
  going (green, amber, red). Stop beside one (within 9 m) and they get in. Each pickup adds time for the
  distance, plus the drive to them, at a pace that gets 12% quicker every fare, so every shift ends in the
  end. The tip starts at 100% of the fare and drains; crashes take chunks out of it. When the clock runs out
  you may finish the ride you're on while there's still a tip. The minimap shows the legal way there
  (`RoadNet.route(..., legal)`), worked out again if you go your own way.
- **Bus** (`scripts/bus_run.gd`, eight real routes). Stop with the front door in the bay (within 5 m along it and
  1.9 m of the kerb lane mark) and the doors open by themselves. Each stop is marked on the timetable (40%), comfort since
  the last one (45%) and parking (15%). Being early costs nothing. Comfort drops for braking over 5.6 m/s²,
  cornering over 5.2 m/s² and crashes. The pedals ease in (`car.ease_pedals`), so a key can be used gently.
  A stop you drive past scores nothing.
- **People** getting on and off are `Pedestrians.riders`: they still leap out of the way.
- **Data** comes from `tools/make_jobs.py`: places snapped to a kerb with the road distance between each
  pair, and the routes, matched from OpenStreetMap's own route lines onto our streets. Rebuild it after
  the map. Some real routes use streets we don't have, so the 68 stays on Marine Drive past Lower Mall,
  and the 42 ends at Tolmie, before its turning loop.
- **Traffic buses** call at all 460 real stops for 4 to 8 seconds, and there are more of them on bus streets.
  Not during races (`traffic.stops_wanted`), so the races stay as they were tuned. The bus stop signs are
  street props that cost you no speed.
- **Targets and timetables** come from a robot (`scripts/job_driver.gd`) that plays every job as if on a
  keyboard: `--only=job_target [--job=taxi|bus] [--race=N] [--skill=0.65]`. Then set `secs` and `targets` in
  `make_jobs.py`. Other tests: `--only=taxi,bus_route,bus_stop`. Pictures: `--screenshot=... --play=taxi,0,hail+ride+drop`.

## Checkpoint races (Milestone 5)

- **Rules** (`scripts/versus.gd`, extends `blitz.gd`): grid start with you at the back,
  every checkpoint in order, any route, no time limit. Top three opens the next race.
  Places come from checkpoints passed, then road distance to the next one.
- **Opponents** (`scripts/racer.gd`) drive the same `car.tscn` and physics as you: the car
  asks its `driver` for throttle, brake and steering instead of the player. They follow a
  racing line, plan speeds from its bends (braking in time), look 3 seconds ahead ten times
  a second for traffic, wrecks and other racers and pick the clearest place across the
  road, mount the sidewalk to get round a jam, back out when wedged, and as a last resort
  are put back on the road.
- **Racing lines** (`tools/race_lines.py`, run by `make_races.py`) are worked out ahead of
  time into `races/lines/`: the quickest route through the checkpoints on the traffic graph
  (one-way streets obeyed, no U-turns), three or four different routes per race, each
  smoothed out-in-out within the road.
- **Fair races.** Opponents drive cars near yours in pace (take the bus and you race
  buses). They speed up a little when behind you and ease off when well ahead; `SKILLS` in
  `versus.gd` sets how much, and how hard they corner.
- **Contact** between racing cars: see "Collisions".
- **Drawing.** An opponent's body is one merged mesh and only the body casts shadows.
- **Tests.** `--only=checkpoint` checks every racing line is drivable, races two of the
  eight to the finish with an AI in your seat, and rams an opponent. Add `--race=N`,
  `--all-races`, `--level=1`, `--bot=SPEED`, `--debug-racers`. Run it with
  `--fixed-fps 60` before the `--` and a 7 minute race takes about 40 seconds.

## Circuit races (Milestone 5)

- **Rules** (`scripts/circuit.gd`, extends `versus.gd`): 1 to 6 laps (each course has its
  own number) of a closed course, no traffic or pedestrians. Top three opens the next one.
  Records keep your best *lap*, whatever the number of laps.
- **Courses** are listed in `CIRCUITS` in `tools/make_races.py` as street corners in driving
  order. `race_lines.py` finds the loop (any street, either way: the traffic is out), puts
  the start on a straight, spaces the checkpoints, and works out the barriers, arrow boards
  and three racing lines that stay `CAR_ROOM` from the concrete. One lap is stored; the
  game repeats it.
- **The barriers fit the road the game really has.** `tools/course_room.json` holds how far
  each side of a course is smooth and clear, measured by `--only=course_room`. Rebuild in
  three steps (top of `make_races.py`) after changing the map or a course's corners.
- **Barriers** (`scripts/barriers.gd`) are built at the start of the race and freed after:
  concrete, red and white near sharp corners, tapered where the road narrows. You see 0.9 m;
  the solid part is 9 m high so nobody flies over. The course also shows on the minimap
  (its own render layer).
- **Opponents** are `tidy` here (a little slower in corners, closer to their line) and keep
  rolling at `COOL_DOWN` pace after the finish instead of parking on the track.
- **Reset** puts you back on the course facing the right way. "WRONG WAY!" shows after a
  second of driving backwards.
- **Tests.** `--only=circuit` checks every course for obstacles, throws the car at the
  barriers at 110 mph all the way round, wedges the car and the bus in a corner and drives
  them out, counts laps, and races one. `--race=N`, `--all-races`, `--no-race`, `--level=N`.

## Skill levels

See "How hard the opponents are".

## Collisions

Picked by driving, not by theory. Four versions were built into a separate test app (the
Lab) and raced blind: the old one scored 2.0 out of 5, the three new ones 4.0. This is the
walls of one (mistakes should cost you) with the car contact of another (being hit by
someone else shouldn't).

- **Walls** (`car.gd` `_meet_walls()`): the body is a row of circles along the car, with
  feelers all round. Only the speed headed *into* the wall goes, plus a scrape in proportion,
  and the wall turns the car to run along it. Squarer than `glance` (45 degrees), you stop.
  You're never pushed back the way you came: that's what used to feel like a toy car.
- **Cars** (`contacts.gd`): rows of circles again, but a car's ends are treated as flat, so
  a shunt from behind shoves you forwards, not sideways. A push has to be big to turn you,
  unless it's sideways on a back corner, which is how you (and the police) spin someone.
  Steering against a spin catches it, and whoever was hit gets extra grip for a moment.
- Opponents leave `manners` (4 m) before they brake for the car in front.
- `--only=collision` measures all of it: speed kept at each angle, degrees turned per shunt.

## How hard the opponents are

`SKILLS` in `versus.gd`. On **Legendary** cars have their real top speed on every straight
(`top`), and drivers use 72% of the brakes and 4 m/s of slide in corners.

- **Fast cars, slow cars.** With real speeds alone the Velox won everything. So drivers of
  cars faster than yours are careful in the corners and drivers of slower ones attack them
  (`even`). The Velox comes past on the straight and you get it back in the bends.
- **Out of reach.** Cars over 25% faster than yours are held to about your top speed.
- **Easing off.** Well ahead of you they lift a little, on circuits only in the corners. In
  traffic they lift on the straights too, and nearly twice as much.
- **Times**, best opponent, you in a Fiamma: Georgia Flyer 2:46 on Legendary, 3:02 on
  Professional (the old Legendary was 3:23); Gastown Ring 2:34 and 2:39.
- `--only=pace` runs one race and prints every car's time, top speed, wall time and damage.
  `--race --level --car --checkpoint` choose it; `--slip --late --top --even --ahead
  --behind` try other numbers without editing anything.

## Damage (Milestone 6)

- **How much.** `car.gd` `_feel_knocks()` compares the car's velocity with a tick ago: any
  sudden change is a crash, whatever it was (wall, traffic, racer, police). Up to `scratch`
  (4 m/s) is free, every m/s after that costs `damage_rate`, divided by the car's `toughness`
  (in its `.tres`), and no single knock does more than `worst_knock`. A sedan takes about five 60 mph head-ons.
- **Wrecked** (damage 1): the engine's gone and it rolls to a stop. Blitz and Checkpoint:
  the race is lost. Circuit and Cruise: running again after `restore_after` (4 s). Modes say
  which with `restore_time()`.
- **Longer races are gentler** (`TOUGH_AFTER` in `blitz.gd`): past 3.5 km your car takes
  proportionally less, down to 40%, or a bump a minute would end the Grand Tour. Opponents
  take 45% (`OPPONENT_ARMOUR`) because they bump more. They can still be wrecked, and in a
  Checkpoint race they're then out.
- **Looks** (`car_damage.gd`): dents where it was hit, sparks, smoke from 45%, dark smoke from
  75%, fire when wrecked. The first dent splits the body's big panels into small pieces, or
  they'd bend only at their corners and swallow the lights. Runs on a worker thread. A new
  race, another car or a repair puts the original mesh back.
- **No hitches**: `CarDamage.warm_up()` draws a speck of everything as you set off so shaders
  compile then and not during your first crash.
- `--only=damage` drives every car into a wall at three speeds and checks the rules in each
  mode. `--screenshot=... --damage=0.8 --front` shows a dented car.

## Unlocking cars (Milestone 8)

Rules are in `garage.gd` `RULES`: Tantalus (top three in 2 races), Blackcomb (4), Fiamma (6),
Galvani (win 3), Velox (win 6). What counts is the best result in each *different* race since
this was added, kept in the save's `garage` section: a finished Blitz counts as a top three, a
win means beating opponents. Older best times and places are kept but don't open cars. Options
has "Unlock all cars". Opponents may drive cars you haven't earned.

## The hidden collection (Milestone 11)

Seventeen things to find in Free Roam: `scripts/secrets.gd` lists them (what, where, clue), `scripts/treasure.gd`
puts them in the world, `scripts/rims.gd` builds the wheels. What you've found is in the save's `found` section.

- **Finding**: nothing on the map marks them. Records > Hidden has a clue for each, and from 75 m you hear a
  chime that quickens as you close in. Drive through a paint or a set of wheels; pull up beside a car. A car you've
  just found can be driven off there and then (E, Enter or Y).
- **Not in races or jobs**: `treasure.active` hides them and takes their collision away.
- **Paints** are known by their exact colour (`Secrets.finish()`), so cars, ghosts and saves only carry a colour. The
  finish is a small shader that shifts towards a second colour at the edges, with glitter up close.
- **Wheels** are built to the size of the wheel they replace, so any set fits any car.
- **Secret cars** come after the line-up in `main.gd` `CARS`, are never opponents or traffic, keep their own colours
  (`fixed_paint`), stay out of the garage list until found, and ignore "Unlock all cars". Their **models aren't in the
  public repository** (`cars/secret/*.glb` is in `.gitignore`): `model_path` is loaded only if it's there, and without
  it that car isn't in the game. They came through `tools/pick_car.py`, which takes one car out of a file and
  changes nothing. **Never run `clean_model.gd` on them**: it strips details they must keep.
- **Adding one**: a line in `ITEMS`. Find a spot a car can get to with `--only=hiding_place`, then run
  `--only=treasure`, which drives to every one, picks it up and wears it.
- To see things for a picture: `--menu=garage --found=all --car=N --wear=PAINT,WHEELS`, or `--hidden-row`.

## Alberni Street

`scripts/alberni.gd` puts two detailed fronts on Alberni: the sandstone shops at 1028 with the long glass canopy, and
the granite front at 1132 with the stair up to the dumpling restaurant. They stand 0.75 m and 1.5 m out from the
map's plain walls and are added when the game loads, so **no file in `map/` changes and neither do the races**. The
architecture follows photos; the business names and window displays are the game's own (`SIGNS`).

## Sound and music (Milestone 8)

Nothing is sampled from a recording: `tools/make_sounds.py` and `tools/make_music.py` make it all.

- **Engines:** `tools/sound/engine_synth.c` fires each cylinder in its real order into its own
  pipe, then a bank's exhaust and a muffler. What makes a V8 rumble is its two banks firing
  unevenly into separate exhausts (`split`); a flat-plane V8 fires evenly, so it howls. Each
  engine has loops at five speeds, on and off the throttle, that all last a whole number of
  engine cycles. `engine_audio.gd` plays all ten in step and fades between the nearest two.
- **Electric cars** are motor tones over a growl, silent standing still, with one gear. Pulling away
  they're a single gliding tone in soft noise (`pull_away()`): several clean tones there sound like a
  chord on an instrument, and a sudden start like a struck key. Their fast loops are signed off.
- `gearbox.gd` is only for sound: revs rise and drop with the gears. It never touches physics.
- Turbo whistle and dump valve, pops on lift-off and hard shifts, tyre squeal (a hiss in the wet
  or snow) and wind are in `engine_audio.gd`. Opponents play one loop each, in 3D.
- **Dev has signed off** the Cruiser, Kits and Velox: use them as the yardstick. Too few strong tones
  (the first Fiamma had 60% of its energy in a handful) sounds like a piano; too even a spread
  loses the main note. The good ones have 25-40% there.
- To check without ears: `godot --path . --write-movie /tmp/x.avi --fixed-fps 60 -- --autotest
  --only=listen [--car=N]` records every car flat out through the gears to `/tmp/listen`; look at the
  spectrograms for steps, clicks or missing harmonics. Never record headless: it changes pitch only
  ten times a second, so a rising engine turns into separate notes.
- **Music:** four tracks written as notes in `make_music.py`. One is for the menus; the others are
  shuffled while driving, twice through each. `music.gd` fades and ducks them.

## Police (Milestone 6)

- **Patrols** are ordinary traffic (`traffic.gd`, kind `POLICE`, `patrols` of them near you).
  They cost what any traffic car costs. None on circuits, and none if you drive the Cruiser.
- **What sets them off** (`police.gd`), within 75 m and in plain view: going 12 m/s (27 mph)
  over the limit, hitting another car, or hitting one of them. On Heavy, someone may also
  phone in a crash nobody saw.
- **The chase.** The patrol's traffic car is swapped for a real one (`cop.gd`, which extends
  `racer.gd`) from a few built before you set off. It gets a route through the streets every
  0.7 s (`RoadNet.route()`, A* over the junctions, either way up a one-way street), dodging
  traffic like an opponent does. Within 30 m it comes straight for you and aims at your back
  corner, then drops back for another go. Backup joins every 14 s, from out of sight.
- **Getting away:** out of everyone's sight for 7 s, or wreck them, or pull over next to one
  for 4 s and be let off with a warning (ours: the original's never let you go).
- **Settings** (`FORCE`): Light is 1 patrol and 1 chaser, Normal 2 and 2, Heavy 4 and 4.
- Only the nearest one's flashers are real lights (`flash_street`).
- **Tests.** `--only=police` checks all of the above. `--only=chase` (not in the full run) puts
  an AI in your seat to flee along a race route and prints how it went: `--level=1..3`,
  `--bot=N` (top speed, m/s), `--race=N`, `--car=N`. Use it after changing any number here.
- **Contact** between cars you can ram is in `contacts.gd` (opponents, police and you).

## Weather (Milestone 7)

`weather.gd` has one row per state in `STATES`. **Sunny and Cloudy change nothing about how
cars drive** (the difficulty was tuned there: keep it so). Rain has 70% of the grip and 78% of
the brakes, snow 50% and 60%. They're static multipliers (`Weather.grip`, `brake`, `power`,
`traffic`) that the player's car, the opponents, the police and the traffic all read, and the
opponents plan their corners and braking with them, so races stay as close as they are in the
dry: on Legendary, laps are 6-7% slower in rain and 15-20% in snow.

- Falling rain and snow is one mesh of 1,500 pieces, moved by its shader and wrapped round the
  camera: one draw call and no work per frame. A ray straight up hides it under bridges.
- `time_of_day.gd` mixes the weather into the sky, sun, fog and shadows; `vancouver.gd`
  `set_weather()` wets or whitens the ground, roofs and trees in the shaders they already have.
- On a wet night each lamp's light is mirrored on the road (`SHINE_SHADER`): a second surface
  on the lamp mesh, worked out in the vertex shader, swapped in only when it can be seen.
- The menu's choice is used for every kind of race. The Y key changes it in Cruise only.

## Street props (Milestone 7)

- `tools/make_props.py` places the small ones (`map/props.json`) at the kerb of streets that
  have lamps, clear of roads, junctions, trees and each other. Run it after `build_city.py`;
  if `--only=prop` then reports any inside a wall, add them to `BLOCKED` in the tool.
- Standing props have no physics. Each tick the player, opponents and police look up the props
  around them in an 8 m grid. One that's hit is taken out of the drawing and one of 28 pooled
  bodies takes its place and tumbles away.
- **They never damage a car** and cost it 1 to 5% of its speed (`loss`), at most 2.2 m/s, which
  is under what `car.gd` counts as a crash. Below `low` m/s they hold and just stop you.
- Small ones are drawn within 130 m, one MultiMesh per kind, gathered every 12 m. Lamps stay in
  `vancouver.gd`'s chunks: `show_lamp()` swaps a fallen one past `visible_instance_count`.
- The seven knock sounds take half a second to synthesise, so `sfx.gd` makes them on a worker
  thread at launch. Never build sounds the first time they're needed.
- On a circuit, whatever is within 1 m of a barrier is taken away, lamps aside (`clear_beside()`), so nobody
  loses speed to a prop on the other side of a wall.
- All of it stands again at the start of a race, or after 75 s once you're 220 m away.

## Streets, lanes and bridges

- **Every lane is clear**: `_lanes_clear_test` drives a ray down every lane on the map.
  `build_city.py` cuts buildings back from streets, keeps bridge columns out of decks
  passing below, brings merging ramps level with the deck they join (no ledges), and fits
  the arena between its viaducts.

- **Lane markings come from the traffic road graph** (`build_markings` in
  `tools/build_city.py`), with the same lane maths as `RoadNet.lane_offset` and
  `node_trim`, so traffic drives exactly between the lines. Lanes share the road's width
  equally; the other direction's lanes take the left side (so the centre line is off
  middle when the counts differ). Double yellow centre lines on main roads and bridges,
  dashed yellow on smaller ones, dashed white between lanes going the same way, white
  edge lines on bridges, stop lines at lights and stop signs (4 m before the lanes end),
  zebra crosswalks at lights. Residential streets are unmarked, like the real ones.
- **Traffic waits at the stop line** (`Traffic.STOP_BACK`), not with its nose in the
  junction.
- The graph splits roads only where they meet or end (not at signal-tagged nodes, which
  OSM often puts a few metres before the junction).
- **Traffic lights** attach only to ground-level junctions. Each pole looks for a clear
  kerb spot (`TrafficLights.pole_for`): no road within 0.8 m, no deck over the pole or
  its arm; if no corner is clear the pole is left out (the light still works).
- **Street lamps** are dropped if they'd stand in a road or under a deck
  (`clear_lamps_off_roads`).
- **Bridges** have kerbs, 2 m sidewalks, concrete parapets with a metal cap, lamps every
  35 m, and two-column piers with cap beams (solid: you can't drive through them).
  Sidewalks and parapets are left off within 20 m of ramp junctions, where they'd overlap
  another deck, and where they'd hang low over a road; a plain concrete wall
  (`rail_along`) takes over there, on every deck edge with a drop beside it.
  `_bridge_edge_test` looks for gaps every 3 m along both sides of every raised road.
- **Bridges start climbing a block early** (`climb_sooner`). OSM begins a bridge right
  before the street it crosses, so decks crossed streets a metre up and buses drove through
  them. Approaches boxed in by junctions climb more steeply instead (up to 14%). Each road
  piece in `roads.json` carries its headroom, and buses keep off the ones they don't fit.
  Low ends stand on solid ground, so nothing drives in underneath.
- **Trees:** parks, green spaces and woods keep every OSM tree. City street trees keep
  one per 28 m and none at the kerb (OSM maps nearly every Vancouver street tree, far
  more than you notice downtown).
- `_road_furniture_test` checks all of this map-wide.

## Keeping it fast (performance rules)

Measured at Hotel Vancouver with full traffic (`--screenshot=... --at=hotel_vancouver
--traffic --perf`): before this pass 1,890 draw calls and 31.5 million triangles a frame;
after, about 640 draw calls and 0.8 million. Rules that got it there:

- **MultiMesh: draw only what exists.** Never hide instances by shrinking them to zero:
  the GPU still draws every slot. Pack live instances at the front and set
  `visible_instance_count`. Traffic repacks every frame (`traffic.gd` `_process`): only
  cars in view (plus any within 30 m, for their shadows), with a box that fits them so
  shadow cascades cull properly.
- **No engine blending on MultiMeshes.** The project uses physics interpolation, and the
  engine blends each MultiMesh *slot* between ticks. Slots get reused for other cars,
  trees or people, so blending drew ghosts halfway between unrelated places (flickering
  cars, trees standing in the road). Every MultiMeshInstance3D sets
  `physics_interpolation_mode = OFF`; traffic smooths each car itself (`prev_xf` to `xf`
  with `Engine.get_physics_interpolation_fraction()`).
- **Bodies follow cars everywhere.** A traffic car's collision body must always move
  with it, even when the AI runs less often far away: a body left behind is an invisible
  car you crash into.
- **Distant detail.** Trees within 140 m are full models gathered around the camera
  (`vancouver.gd` `_gather_near_trees`); beyond, a lighter model. A shader cuts both sets
  at exactly 140 m so nothing is drawn twice or missing. Street lamps stop at 450 m.
- **One draw per block.** Buildings, ground and landmark parts are merged at load
  (`SurfaceMerger` in `vancouver.gd`): each vertex carries its material slot, and one
  shader looks up colour, texture (a texture array), UV scale, roughness, metallic and
  night windows. Materials with anything unusual (transparency, glow, custom meshes
  without UVs, squashed shapes) are left as they were. Shadows draw casters again per
  cascade, so this matters double for anything that casts shadows.
- **Check what's drawn.** `_visual_integrity_test` drives through downtown traffic and
  checks every rendered frame: no traffic instance without a car, every car in view drawn,
  no car spawning in view within 100 m, bodies where cars are, pedestrians and nearby trees
  real and complete. Headless runs only check blending and bodies (the dummy renderer
  stores no MultiMesh data); run it with a window for the rest:
  `godot --path . -- --autotest --only=visual_integrity`.
- **Check with numbers.** `-- --autotest --only=render_report` lists triangles and
  surfaces by part of the scene. F3 in game shows frames a second, the slowest frame and
  draw calls.
- Before/after screenshots must match: every change in this pass was compared at Canada
  Place, Science World, BC Place, Gastown (day and night), Stanley Park and West Georgia.

Running the game many times faster than real time (`--fixed-fps` with `--headless`) can very rarely crash in
Godot's own audio mixer (`AudioServer::_mix_step`): it counts on two frames taking longer than one mix.
It can't happen at normal speed. Run the test again.

## Rendering rules learned the hard way

- **One ground collision body.** The ground and bridge decks are a single collision mesh
  (`world_collision` in the map). Separate pieces leave seams that kick the car into the air.
- **No overlapping surfaces.** Every square metre of ground is drawn exactly once
  (`build_city.py` asserts this). Lane lines float 5 cm up, bridge decks 4 cm
  up, but their first edge starts 3 cm *below* the street (`DECK_SINK`).
- **No mesh LODs on the city.** Godot's automatic LODs simplify adjacent road and sidewalk
  pieces differently, which made them overlap and flicker at a distance
  (`map/vancouver.glb.import`: `generate_lods=false`).
- **Night windows use multiply emission.** Godot's default emission mode adds the colour to
  the texture, which lights the whole wall.
- **Cars don't touch the road.** See "How the handling works": the ball rides 14 cm above
  it. Before that, every seam, edge or lip kicked the ball: a 4 cm lip at the foot of each
  bridge threw cars 2.6 m into the air at 76 mph. `_slope_test` drives every slope in the
  city up and down at three speeds. (The older bridge test ignored everything below 2 m,
  which is exactly where slopes begin. Test the ends, not just the middle.)
- **Bridge decks are one mitred strip with smooth vertical curves.** Separate rectangles per
  piece leave hairline wedge gaps on bends that jolt the car; flat "joint patches" on a slope
  stick up as speed bumps; and a ramp that starts or stops sloping abruptly launches the car.
  So decks are built every 5 m with shared edge points, heights ease in and out
  (`deck_height`) and are then smoothed along the bridge, and patches go only at junctions,
  just below the deck. Buildings under a deck are capped below it (`under_deck_limit`).
  The autotest drives all three False Creek bridges both ways (`_bridge_test`).

## Blitz checkpoints and map travel spots

- **Checkpoints** (`tools/make_races.py`) only go on proper streets (residential and up) at
  ground level, with room around them: never service lanes, alleys, ramps, or roads that
  run under or inside a building (Canada Place's service road did). Among nearby choices
  it takes the one that doesn't need a long detour. The autotest checks every gate and
  start for open sky above and nothing solid within 3.5 m.
- **Map travel viewpoints** (`compute_views` in `tools/build_city.py`): for each place on
  the city map, a spot on a proper street or bridge deck, out in the open, at a distance
  suited to its size, with a clear sight line (over buildings, landmark models and trees)
  to its middle and both sides, preferring roads that point at it. The car arrives facing
  it. The autotest travels to every one and checks the view (`_travel_test`).

## The menus: a rooftop car meet

The main menu is somewhere you drive (Dev's idea, from platformers whose menu options are
platforms). You're on the roof of a Gastown parkade at night, by the Steam Clock, facing Harbour
Centre, and in control from the first frame.

- **The title** comes first: the game's name over a slow fly-by of Vancouver (`menu_camera.gd`), until
  you press a key. Leaving a race goes straight to the roof.
- **The place** (`scripts/rooftop.gd`): glowing bays for Records, Free Roam, Races, Garage and
  Options along the skyline side. Drive or drift into one and the car eases into the middle, the
  camera swings round and the panel opens beside it. Closing it spins you round to drive out.
- **The cars** are really parked there. Pull up to one and press E (Y) to swap into it; locked ones
  sit under covers and say how to earn them. The ramp on the right leads out of the game (it asks).
- **The panels** (`scripts/front_end.gd`, look in `scripts/ui/`): dark glass edged in the bay's
  colour. Picking a race's time and weather changes the sky around you; the garage repaints and swaps
  the car in front of you, with the camera going all the way round it. Nothing may hide it: the signs
  sink out of the way as the camera passes behind them (`_fold_signs`, `_garage_view_test`). Otherwise it's always a clear night.
- **Without driving:** keys 1-5, clicking the chips, or Esc (Start) and left/right. "Race again" repeats your
  last race. `Rooftop.jump()` cuts through black to the bay.
- It hangs over the real city and only exists while the menus are open: `open_front_end()` and
  `_on_go()` in `main.gd` stop and restart everything else (`_indoors`). Outside the menus it's
  hidden and not solid. The car can't be damaged up there.
- **Cheap to draw:** boxes are merged by material (`_slab`, `_pour`), parked cars cast no shadow, and
  only your car's surroundings do. About as heavy as driving downtown; keep it that way.
- Neon is `_neon()`: a `TextMesh` bright enough to bloom, a `Label3D` for its edge, and a soft haze.
- **Races** also sets Traffic, Pedestrians and Police: None, Light, Normal or Heavy (saved).
  **Checkpoint** and **Circuit** add Opponents (3, 5, 7) and Skill (Amateur, Professional,
  Legendary). Circuit has Laps instead of Traffic, Pedestrians and Police. Picking a race sets its
  own time of day (and laps), which you can then change.
- **Selectors** (`ui/menu_selector.gd`): the arrows, left/right or the wheel step; clicking
  the value, Enter or A opens the whole list (`ui/drop_list.gd`). `_selector_test` clicks
  every one with real mouse events in three window shapes: invisible boxes around other
  controls can cover them (set those to `MOUSE_FILTER_IGNORE`).
- Checks: `--only=rooftop` drives into every bay, takes cars, tries the ramp and rams the walls;
  `--only=menu` walks the whole flow. `--only=tour` (in a window) photographs every panel.

## Traffic and pedestrians (Milestone 4)

- **Road graph.** `tools/build_city.py` writes `map/roads.json` from the same OSM streets as
  the map: junction nodes `[x, y, z, flags]` (1 = traffic lights, 2 = stop sign) and edges
  `[from, to, type, oneway, lanes forward, lanes back, width, flat points]`. Signals and
  stop signs come from OSM nodes (`osm_extract.py` keeps them) and attach to the nearest
  junction with three or more streets. Never hand-edit it; regenerate.
- **Traffic** (`scripts/traffic/traffic.gd`, `road_net.gd`). Cars drive on the right in
  their lane at each street type's speed, turn through junctions on curves, follow the car
  ahead, give way where paths cross, stop for red lights (two phases per junction, by
  approach direction) and stop signs, take turns at unsignalled junctions, stop behind you
  and honk. Buses keep to main roads. More cars downtown, fewer at night.
- **Crashes.** Traffic cars are frozen kinematic bodies (layer 8). When you hit one it
  becomes a real physics body and flies off with a share of your momentum, and can knock
  others. Wrecks clear away when out of sight.
- **The bubble.** Cars spawn 120 to 250 m away, out of the camera's view, and go beyond
  310 m. Each kind of car is three MultiMeshes (paint, the rest, a far box past 140 m), so
  90 cars cost a handful of draw calls; cars past 150 m think every 4th frame. About 1 ms
  a frame for 45 cars.
- **Traffic lights** (`traffic_lights.gd`): Vancouver-style yellow heads on mast arms, built
  only near you as MultiMeshes, lamps showing the real phase.
- **Pedestrians** (`pedestrians.gd`): walk the sidewalks 30 to 150 m around you (about 60
  downtown), drawn as one MultiMesh with a shader that swings arms and legs and sets shirt
  and skin colours. When your path in the next 0.8 s comes within 3.2 m they leap aside,
  lie there a moment and get up. Nobody is ever hit: anyone within 1.6 m of a moving car
  leaps clear regardless.
- **Tests.** `_traffic_test` (cars move, no overlaps, no red lights run, stop and honk
  behind the player, a crash, refill after travel, frame time) and `_pedestrian_test`
  (drive down a sidewalk at someone: they must leap, nobody within 1.2 m).
- **To do later.** Traffic doesn't react to wrecks blocking a lane beyond queueing; no
  indicators or brake lights yet; pedestrians don't cross streets.

**Giving way.** Before a car enters a junction it plans its curve (`_plan`) and waits if that
crosses the curve of anyone already in there (`_way_crossed`). Turning left, it also waits for
oncoming cars less than `give_way_time` seconds away. It also waits until there's room for it on
the far side (`_exit_full`). `--only=traffic --seed=N` tries other traffic.

## How the handling works (Milestone 1)

The car is an invisible, frictionless sphere (`RigidBody3D`) pushed by forces. The visible
car body sits on top of it and is never simulated. Each physics tick, the code:

1. Applies throttle, brake or reverse force along the car's heading. Throttle fades out
   toward top speed.
2. Cancels sideways velocity in proportion to `grip`. Holding the handbrake switches to
   `handbrake_grip`, which lets the car slide.
3. Turns the heading directly from steering input. Turn rate is limited by a turning circle
   (`wheelbase × 2.2`) at low speed and by `steer_rate` at high speed.
4. Feels for walls all round the body with short rays (`_meet_walls()`): see "Collisions".

5. Holds the sphere just above the road (`_ride`): a ray gives the road's height, and the
   sphere follows it up briskly, hugs it over crests, and leaves it only when the ground
   drops away. It never rolls on the mesh, so seams and edges can't kick it.
6. When it's nearly stopped against a wall, steering still swings the car round
   (`wedged_turn`), so it can't get stuck in a corner.

Every number that shapes a car's feel lives in its `.tres` file in `cars/`.
