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
- [ ] **Blitz**: hit 3 checkpoints, then the finish, inside a time limit. Choose your own route.
- [ ] **Checkpoint**: race AI opponents to a finish through live traffic, police and pedestrians.
- [ ] **Circuit**: barriers close off city streets to form a lap course, racing AI opponents.
- [ ] **Cops & Robbers** (multiplayer): two teams each steal the other team's gold and bring it back to their own hideout.
- [ ] Each race mode is a list of missions; winning one unlocks the next.

### Cars
- [x] Several cars with very different handling, from a compact to a city bus. *(3 so far)*
- [ ] 10 total: 5 to start with and 5 to unlock (for example, by finishing top 3 in two races).
- [ ] Planned roster, all fictional: Bubble (compact), Stallion GT (muscle), Metro Bus,
      Cruiser (police car), Roadster (convertible sports car), Haulmaster (pickup),
      Long Hauler (semi tractor), Monarch (luxury coupe), Cab (taxi), Panther (exotic).
- [ ] Damage: smoke as it builds up, then the car is disabled. That fails a Blitz or Checkpoint
      race. In Circuit or Cruise, the car is restored after a short delay.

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
- [ ] Knock-over street props (lamp posts, mailboxes, newspaper boxes).
- [x] Time of day: sunrise, afternoon, sunset, night (T). Lit windows, shops, lamps and neon at night.
- [ ] Weather: sunny, cloudy, rain, snow.
- [ ] Ambient traffic that follows lanes and stops at traffic lights.
- [ ] Pedestrians on sidewalks who dive out of the way (they never get hit, as in the original).
- [ ] Police who chase you for speeding or crashing into them.
- [ ] Settings for traffic, police and pedestrian density.

### Presentation
- [x] Chase cameras (near and far) and a hood camera.
- [x] North-up minimap, plus a full city map (M) with landmarks and fast travel.
- [x] Speed in MPH. Engine sound with gear changes, and a horn.
- [ ] Main menu, car select screen with car stats, race results screen.
- [ ] Radio-style music (original or royalty-free tracks).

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
3. **Blitz mode.** Checkpoint gates, timer, mission data files, results screen, unlocks.
4. **Traffic.** Lane graph built from the street data, AI cars, traffic lights.
5. **Checkpoint and Circuit races.** AI opponents racing to checkpoints, barriers for circuits.
6. **Damage, police, pedestrians.**
7. **Weather and time of day.**
8. **Menus, the full car roster, sound and music.**
9. **Cops & Robbers online.** Godot's high-level multiplayer API; host on one PC, friends join.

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

## Rendering rules learned the hard way

- **One ground collision body.** The ground and bridge decks are a single collision mesh
  (`world_collision` in the map). Separate pieces leave seams that kick the car into the air.
- **No overlapping surfaces.** Every square metre of ground is drawn exactly once
  (`build_city.py` asserts this). Lane lines float 5 cm up, bridge decks 4 cm up.
- **No mesh LODs on the city.** Godot's automatic LODs simplify adjacent road and sidewalk
  pieces differently, which made them overlap and flicker at a distance
  (`map/vancouver.glb.import`: `generate_lods=false`).
- **Night windows use multiply emission.** Godot's default emission mode adds the colour to
  the texture, which lights the whole wall.

## How the handling works (Milestone 1)

The car is an invisible, frictionless sphere (`RigidBody3D`) pushed by forces. The visible
car body sits on top of it and is never simulated. Each physics tick, the code:

1. Applies throttle, brake or reverse force along the car's heading. Throttle fades out
   toward top speed.
2. Cancels sideways velocity in proportion to `grip`. Holding the handbrake switches to
   `handbrake_grip`, which lets the car slide.
3. Turns the heading directly from steering input. Turn rate is limited by a turning circle
   (`wheelbase × 2.2`) at low speed and by `steer_rate` at high speed.
4. Casts short "bumper" rays from the sphere toward each end of the car body, so the long
   body can't slide into walls.

Every number that shapes a car's feel lives in its `.tres` file in `cars/`.

Known limitation: the corners of very long vehicles (the bus) can still clip into buildings
in tight diagonal hits. A box-shaped body collider replacing the bumper rays is on the list
for Milestone 5.
