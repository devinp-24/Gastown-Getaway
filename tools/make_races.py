"""Builds races/blitz.json (Blitz), races/checkpoint.json (Checkpoint) and
races/circuit.json (Circuit), with the opponents' racing lines in races/lines/*.json (see
race_lines.py), and every checkpoint snapped onto a real road.

For each race, checkpoints are named by landmark key (from map/vancouver.json) or by
OpenStreetMap place name. Each one is moved to the nearest node of a proper street at
ground level with open space around it (see CHECKPOINT_ROADS and CLEARANCE). Then the
shortest road route between consecutive checkpoints is measured to set a fair time limit.

Usage:  python3 tools/make_races.py build/osm_raw.pkl map/vancouver.json races/blitz.json
        (add --circuits to rebuild only the circuits, which takes half a minute)

After changing the map or a circuit's corners, measure how much smooth, clear road the
courses really have, so the barriers fit it (tools/course_room.json):
        python3 tools/make_races.py ... --circuits --raw
        godot --headless --path . -- --autotest --only=course_room
        python3 tools/make_races.py ... --circuits
"""
import heapq
import json
import math
import os
import pickle
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_city import DRIVABLE_FOR_RACES, ROAD_WIDTH, Proj  # noqa: E402
import race_lines  # noqa: E402
from shapely.geometry import LineString, Point, Polygon  # noqa: E402
from shapely.strtree import STRtree  # noqa: E402

# Checkpoints and starts only go on real streets at ground level: never a service lane,
# alley, parking aisle or ramp (they run under buildings and between walls).
CHECKPOINT_ROADS = {"trunk", "primary", "secondary", "tertiary", "residential",
                    "unclassified", "living_street"}
# Metres of open space a checkpoint needs beyond the drawn road edge.
CLEARANCE = 1.5
# Landmarks that stand on or over the road (metres to keep checkpoints away from them).
KEEP_OUT = {"millennium_gate": 18.0, "burrard_tower": 12.0, "steam_clock": 6.0}

# Average speed (m/s) a decent driver manages through the city, and extra seconds.
# Later races ask for more pace.
RACES = [
    {
        "id": "gastown_getaway", "name": "Gastown Getaway", "time": 0, "pace": 13.0, "slack": 20,
        "blurb": "Warm up in old Gastown: Gassy Jack, Chinatown's gate, and back to the Steam Clock.",
        "start": ("landmark", "waterfront_station", "Waterfront Station"),
        "checkpoints": [("landmark", "gassy_jack", "Maple Tree Square"),
                        ("landmark", "millennium_gate", "Chinatown"),
                        ("landmark", "harbour_centre", "Harbour Centre"),
                        ("landmark", "steam_clock", "Steam Clock")],
    },
    {
        "id": "senakw_commute", "name": "Senakw Commute", "time": 3, "pace": 15.0, "slack": 15,
        "blurb": "Sunrise run from Senakw over the Burrard Bridge to the cruise ships at Canada Place.",
        "start": ("landmark", "senakw_tower", "Senakw"),
        "checkpoints": [("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("landmark", "hotel_vancouver", "Hotel Vancouver"),
                        ("landmark", "marine_building", "Marine Building"),
                        ("landmark", "canada_place", "Canada Place")],
    },
    {
        "id": "strip_night", "name": "Strip Night", "time": 2, "pace": 14.0, "slack": 12,
        "blurb": "Neon, clubs and theatres: tear down the Granville Strip after dark.",
        "start": ("poi", "UBC Robson Square", "Robson Square"),
        "checkpoints": [("landmark", "strip_banner", "Granville Strip"),
                        ("venue", "Orpheum", "The Orpheon"),
                        ("landmark", "rainbow_crosswalk", "Davie Village"),
                        ("landmark", "vancouver_house", "Vancouver House"),
                        ("venue", "The Roxy Cabaret", "The Roxie")],
    },
    {
        "id": "seawall_sprint", "name": "Seawall Sprint", "time": 0, "pace": 17.0, "slack": 12,
        "blurb": "A lap of Stanley Park: the totems, Prospect Point, the beaches, then English Bay.",
        "start": ("area", "Coal Harbour Park", "Coal Harbour"),
        "checkpoints": [("landmark", "totems", "Totem Poles", "Stanley Park Drive"),
                        ("poi", "Lumberman's Arch", "Lumberman's Arch", "Stanley Park Drive"),
                        ("poi", "Prospect Point", "Prospect Point", "Stanley Park Drive"),
                        ("area", "Third Beach", "Third Beach", "Stanley Park Drive"),
                        ("area", "Second Beach", "Second Beach", "Stanley Park Drive"),
                        ("landmark", "inukshuk", "English Bay")],
    },
    {
        "id": "bridge_run", "name": "Bridge Run", "time": 1, "pace": 18.0, "slack": 10,
        "blurb": "Sunset over False Creek: take the Cambie, Granville and Burrard bridges in one go.",
        "start": ("landmark", "bc_place", "BC Place"),
        "checkpoints": [("street", "Cambie Street Bridge", "Cambie Bridge"),
                        ("poi", "Olympic Village Station", "Olympic Village"),
                        ("poi", "Granville Island", "Granville Island"),
                        ("street", "Granville Bridge", "Granville Bridge"),
                        ("landmark", "senakw_tower", "Senakw"),
                        ("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("area", "Sunset Beach", "Sunset Beach")],
    },
    {
        "id": "false_creek_loop", "name": "False Creek Loop", "time": 0, "pace": 19.0, "slack": 8,
        "blurb": "The big one: all the way round False Creek, from Science World and back.",
        "start": ("landmark", "science_world", "Science World"),
        "checkpoints": [("landmark", "bc_place", "BC Place"),
                        ("poi", "Yaletown-Roundhouse Station", "Yaletown"),
                        ("poi", "David Lam Park", "David Lam Park"),
                        ("area", "Sunset Beach", "Sunset Beach"),
                        ("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("poi", "Granville Island", "Granville Island"),
                        ("poi", "Olympic Village Station", "Olympic Village"),
                        ("landmark", "science_world", "Science World")],
    },
]


# Checkpoint races, against opponents. No time limit; first to the finish wins.
CHECKPOINT_RACES = [
    {
        "id": "harbour_dash", "name": "Harbour Dash", "time": 0,
        "blurb": "A quick sprint through the business district. Learn to share the road.",
        "start": ("landmark", "canada_place", "Canada Place"),
        "checkpoints": [("landmark", "marine_building", "Marine Building"),
                        ("landmark", "hotel_vancouver", "Hotel Vancouver"),
                        ("landmark", "library", "Central Library"),
                        ("landmark", "harbour_centre", "Harbour Centre")],
    },
    {
        "id": "robson_rumble", "name": "Robson Rumble", "time": 1,
        "blurb": "Across downtown at sunset, from the stadium to the sand at English Bay.",
        "start": ("landmark", "bc_place", "BC Place"),
        "checkpoints": [("landmark", "library", "Central Library"),
                        ("poi", "UBC Robson Square", "Robson Square"),
                        ("poi", "Denman Market", "Denman Street"),
                        ("landmark", "inukshuk", "English Bay")],
    },
    {
        "id": "chinatown_charge", "name": "Chinatown Charge", "time": 0,
        "blurb": "Old Vancouver flat out: Gastown, Chinatown and round the hockey arena.",
        "start": ("landmark", "waterfront_station", "Waterfront Station"),
        "checkpoints": [("landmark", "gassy_jack", "Maple Tree Square"),
                        ("landmark", "millennium_gate", "Chinatown"),
                        ("area", "Andy Livingstone Park", "Livingstone Park"),
                        ("landmark", "arena", "Hockey Arena"),
                        ("landmark", "sun_tower", "Sun Tower")],
    },
    {
        "id": "west_end_weave", "name": "West End Weave", "time": 3,
        "blurb": "Sunrise corners. The West End is all side streets, so pick yours well.",
        "start": ("landmark", "inukshuk", "English Bay"),
        "checkpoints": [("landmark", "rainbow_crosswalk", "Davie Village"),
                        ("landmark", "strip_banner", "Granville Strip"),
                        ("landmark", "marine_building", "Marine Building"),
                        ("area", "Coal Harbour Park", "Coal Harbour"),
                        ("poi", "Denman Market", "Denman Street"),
                        ("area", "Sunset Beach", "Sunset Beach")],
    },
    {
        "id": "midnight_strip", "name": "Midnight Strip", "time": 2,
        "blurb": "Neon, two bridges and the Strip after dark. Watch for taxis.",
        "start": ("landmark", "science_world", "Science World"),
        "checkpoints": [("landmark", "bc_place", "BC Place"),
                        ("landmark", "strip_banner", "Granville Strip"),
                        ("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("street", "Granville Bridge", "Granville Bridge"),
                        ("venue", "The Roxy Cabaret", "The Roxie")],
    },
    {
        "id": "park_stampede", "name": "Stanley Park Stampede", "time": 0,
        "blurb": "A lap of the park, everyone fighting for one road, then back to town.",
        "start": ("area", "Devonian Harbour Park", "Devonian Harbour Park"),
        "checkpoints": [("landmark", "totems", "Totem Poles", "Stanley Park Drive"),
                        ("poi", "Lumberman's Arch", "Lumberman's Arch", "Stanley Park Drive"),
                        ("poi", "Prospect Point", "Prospect Point", "Stanley Park Drive"),
                        ("area", "Third Beach", "Third Beach", "Stanley Park Drive"),
                        ("landmark", "inukshuk", "English Bay"),
                        ("landmark", "hotel_vancouver", "Hotel Vancouver")],
    },
    {
        "id": "bridge_brawl", "name": "Bridge Brawl", "time": 1,
        "blurb": "Three bridges, no mercy. Speed counts here: bring something quick.",
        "start": ("landmark", "senakw_tower", "Senakw"),
        "checkpoints": [("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("landmark", "rainbow_crosswalk", "Davie Village"),
                        ("street", "Cambie Street Bridge", "Cambie Bridge"),
                        ("poi", "Olympic Village Station", "Olympic Village"),
                        ("street", "Granville Bridge", "Granville Bridge"),
                        ("landmark", "bc_place", "BC Place")],
    },
    {
        "id": "grand_tour", "name": "Vancouver Grand Tour", "time": 0,
        "blurb": "The whole city in one race: harbour, creek, bridges, beaches and park.",
        "start": ("landmark", "canada_place", "Canada Place"),
        "checkpoints": [("landmark", "gassy_jack", "Maple Tree Square"),
                        ("landmark", "science_world", "Science World"),
                        ("poi", "Olympic Village Station", "Olympic Village"),
                        ("landmark", "senakw_tower", "Senakw"),
                        ("street", "Burrard Street Bridge", "Burrard Bridge"),
                        ("landmark", "inukshuk", "English Bay"),
                        ("poi", "Prospect Point", "Prospect Point", "Stanley Park Drive"),
                        ("landmark", "marine_building", "Marine Building"),
                        ("landmark", "waterfront_station", "Waterfront Station")],
    },
]
GRID_PLACES = 8

# Circuits: laps of a closed course. Corners in driving order: where two streets cross, or
# ("on", street, landmark key or place name) for the spot on a street nearest something, or
# ("at", x, z) for a spot with no name (the foot of the Cambie Bridge).
# "near": landmark key the start line should be close to.
CIRCUITS = [
    {
        "id": "gastown_ring", "name": "Gastown Ring", "time": 0, "laps": 3, "near": "steam_clock",
        "blurb": "Brick, steam and tight corners, round the oldest streets in town.",
        "corners": [("Water Street", "Richards Street"), ("Water Street", "Carrall Street"),
                    ("Carrall Street", "East Cordova Street"), ("West Cordova Street", "Cambie Street")],
    },
    {
        "id": "georgia_flyer", "name": "Georgia Flyer", "time": 1, "laps": 3, "near": "hotel_vancouver",
        "blurb": "Flat out along six lanes of Georgia, then squeeze back up Robson.",
        "corners": [("Burrard Street", "West Georgia Street"), ("West Georgia Street", "Denman Street"),
                    ("Robson Street", "Denman Street"), ("Burrard Street", "Robson Street")],
    },
    {
        "id": "stadium_circuit", "name": "Stadium Circuit", "time": 0, "laps": 3, "near": "bc_place",
        "blurb": "Round both stadiums, with every kind of corner on the way.",
        "corners": [("Pacific Boulevard", "Griffiths Way"), ("Expo Boulevard", "Griffiths Way"),
                    ("Expo Boulevard", "Smithe Street"), ("Pacific Boulevard", "Smithe Street")],
    },
    {
        "id": "english_bay", "name": "English Bay Grand Prix", "time": 1, "laps": 2, "near": "inukshuk",
        "blurb": "Ocean on one side, barriers on the other. Beach, Davie, Burrard, repeat.",
        "corners": [("Beach Avenue", "Denman Street"), ("Denman Street", "Davie Street"),
                    ("Davie Street", "Burrard Street"), ("Burrard Street", "Pacific Street")],
    },
    {
        "id": "neon_loop", "name": "Neon Loop", "time": 2, "laps": 4, "near": "strip_banner",
        "blurb": "Four hairy corners and two long blasts under the lights of the Strip.",
        "corners": [("Granville Street", "Robson Street"), ("Granville Street", "Drake Street"),
                    ("Seymour Street", "Drake Street"), ("Seymour Street", "Robson Street")],
    },
    {
        "id": "park_raceway", "name": "Stanley Park Raceway", "time": 3, "laps": 2, "near": "totems",
        "blurb": "A narrow ribbon through the trees at sunrise. Make your own room.",
        "corners": [("on", "Stanley Park Drive", "totems"), ("on", "Stanley Park Drive", "Lumberman's Arch"),
                    ("Stanley Park Drive", "Pipeline Road")],
    },
    {
        "id": "twin_bridges", "name": "Twin Bridges", "time": 0, "laps": 2, "near": (-560, 1890),
        "blurb": "Out over the Burrard, back over the Granville. Bring top speed.",
        "corners": [("Burrard Street", "Pacific Street"), ("Burrard Street", "West 2nd Avenue"),
                    ("Granville Street", "West 5th Avenue"), ("Howe Street", "Drake Street")],
    },
    {
        "id": "false_creek_ring", "name": "False Creek Ring", "time": 2, "laps": 2, "near": "science_world",
        "blurb": "The final, by night: both stadiums, Science World and the Cambie Bridge.",
        "corners": [("at", 846, 2542), ("Yukon Street", "West 5th Avenue"), ("Quebec Street", "Terminal Avenue"),
                    ("Pacific Boulevard", "Griffiths Way"), ("Expo Boulevard", "Griffiths Way"),
                    ("Beatty Street", "Smithe Street"), ("Beatty Street", "Nelson Street")],
    },
]


def make_circuits(raw, info, P, roads_path, folder, measure=False):
    """races/circuit.json: each course's lap (checkpoints, grid, barriers, arrow boards) and
    races/lines/<id>.json: the lap's centreline and racing lines."""
    g = race_lines.OpenGraph(json.load(open(roads_path)))
    streets, segs = {}, []
    for h in raw["highways"]:
        name = h["tags"].get("name")
        if name and h["tags"].get("highway") in DRIVABLE_FOR_RACES:
            pts = [(P.xy(*c)[0], -P.xy(*c)[1]) for c in h["coords"]]
            streets.setdefault(name, []).extend(pts)
            if len(pts) > 1:
                segs.append((LineString(pts), name))
    tree = STRtree([s for s, _ in segs])
    marks = {lm["key"]: lm["pos"] for lm in info["landmarks"]}
    for t, lon, lat in raw["pois"]:
        if t.get("name"):
            x, y = P.xy(lon, lat)
            marks.setdefault(t["name"], (x, -y))

    def corner(c):
        if c[0] == "at":
            return c[1:]
        if c[0] == "on":
            return min(streets[c[1]], key=lambda p: math.dist(p, marks[c[2]]))
        a, b = streets[c[0]], streets[c[1]]
        gap, p = min(((math.dist(p, q), p) for p in a for q in b), key=lambda k: k[0])
        if gap > 60.0:
            raise SystemExit(f"{c[0]} and {c[1]} don't meet ({gap:.0f} m apart)")
        return p

    def street_at(p, d):
        """Name of the street under p that runs the way we're going."""
        def off(j):
            s = segs[j][0]
            at = s.project(Point(p))
            a, b = s.interpolate(max(at - 3, 0)), s.interpolate(min(at + 3, s.length))
            m = math.dist((a.x, a.y), (b.x, b.y)) or 1.0
            across = 1.0 - abs((b.x - a.x) * d[0] + (b.y - a.y) * d[1]) / m
            return s.distance(Point(p)) + 20.0 * across
        near = tree.query(Point(p).buffer(25.0))
        return segs[min(near, key=off)][1] if len(near) else ""

    room_file = os.path.join(os.path.dirname(__file__), "course_room.json")
    room = {} if measure or not os.path.exists(room_file) else json.load(open(room_file))
    out = []
    for r in CIRCUITS:
        try:
            c = race_lines.circuit(g, [(*corner(k), None) for k in r["corners"]],
                                   marks[r["near"]] if isinstance(r["near"], str) else r["near"], GRID_PLACES,
                                   room.get(r["id"]))
        except ValueError as e:
            raise SystemExit(f"{r['name']}: {e}")
        ring, n = c["ring"], len(c["ring"])
        cps, last = [], 0
        for i in c["gates"]:
            p, d = ring[i % n], ring[(i + 1) % n] - ring[(i - 1) % n]
            m = math.hypot(d[0], d[2])
            d = (float(d[0] / m), float(d[2] / m))
            cps.append({"pos": [round(float(p[0]), 1), round(float(p[2]), 1)], "y": round(float(p[1]), 2),
                        "dir": [round(d[0], 4), round(d[1], 4)], "at": i,
                        "label": "Start / Finish" if i == n else street_at((p[0], p[2]), d),
                        "leg_m": round((i - last) * c["metres"] / n), "on_bridge": bool(p[1] > 1.5),
                        "span": round(float(c["half"][i % n]) + 1.4, 1)})
            last = i
        out.append({"id": r["id"], "name": r["name"], "blurb": r["blurb"], "time_of_day": r["time"],
                    "laps": r["laps"], "lap_m": round(c["metres"]), "grid": c["grid"], "checkpoints": cps,
                    "walls": c["walls"], "turns": c["turns"]})
        with open(os.path.join(folder, "lines", r["id"] + ".json"), "w") as f:
            tidy = lambda L: [[round(float(v), 1 if k > 2 else 2) for k, v in enumerate(p)] for p in L]  # noqa: E731
            json.dump({"ring": tidy(ring), "lines": [tidy(L) for L in c["lines"]]}, f, separators=(",", ":"))
        bend = max(race_lines._ring_bend(L).max() for L in c["lines"])
        print(f"{r['name']:<24} {c['metres'] / 1000:.2f} km lap x{r['laps']}, {len(cps)} checkpoints, "
              f"{len(c['turns'])} sharp corners, road {2 * c['half'].min():.0f} to {2 * c['half'].max():.0f} m wide, "
              f"tightest line {1 / bend:.0f} m; {', '.join(dict.fromkeys(k['label'] for k in cps))}")
    with open(os.path.join(folder, "circuit.json"), "w") as f:
        json.dump(out, f, separators=(",", ":"))


def main(raw_path, map_json, out_path, only_circuits=False, measure=False):
    raw = pickle.load(open(raw_path, "rb"))
    info = json.load(open(map_json))
    P = Proj(raw["bbox"])
    roads_path = os.path.join(os.path.dirname(map_json), "roads.json")
    folder = os.path.dirname(out_path)
    os.makedirs(os.path.join(folder, "lines"), exist_ok=True)
    make_circuits(raw, info, P, roads_path, folder, measure)
    if only_circuits:
        return

    # Road graph in game coordinates (x, z).
    pos, adj, names, bridge_nodes = {}, {}, {}, set()
    gate_ok = {}  # node -> half width of the widest proper street through it (ground level)
    blocked = set()  # nodes on a ramp, bridge, covered or raised road: no gates there
    for h in raw["highways"]:
        t = h["tags"]
        if t.get("highway") not in DRIVABLE_FOR_RACES or t.get("tunnel") == "yes":
            continue
        ids = h["nodes"]
        x0, y0, x1, y1 = P.box.bounds
        for nid, c in zip(ids, h["coords"]):
            x, y = P.xy(*c)
            if x0 + 20 <= x <= x1 - 20 and y0 + 20 <= y <= y1 - 20:
                pos[nid] = (x, -y)
        if t.get("bridge") and t.get("bridge") != "no":
            bridge_nodes.update(ids)
        raised = (t.get("bridge", "no") != "no" or t.get("covered", "no") != "no"
                  or t.get("layer", "0") not in ("0", "") or t.get("indoor") == "yes")
        if raised:
            blocked.update(ids)
        elif t["highway"] in CHECKPOINT_ROADS:
            for nid in ids:
                gate_ok[nid] = max(gate_ok.get(nid, 0.0), ROAD_WIDTH[t["highway"]] * 0.5)
        for a, b in zip(ids[:-1], ids[1:]):
            if a not in pos or b not in pos:
                continue
            L = math.dist(pos[a], pos[b])
            adj.setdefault(a, []).append((b, L))
            adj.setdefault(b, []).append((a, L))
            names.setdefault(t.get("name", ""), set()).update((a, b))
    # Keep only the biggest connected road network (no orphan parking lots).
    comp, best = {}, None
    for s in adj:
        if s in comp:
            continue
        stack, members = [s], [s]
        comp[s] = s
        while stack:
            n = stack.pop()
            for m, _ in adj[n]:
                if m not in comp:
                    comp[m] = s
                    stack.append(m)
                    members.append(m)
        if best is None or len(members) > len(best):
            best = members
    network = set(best)

    # Buildings, to keep checkpoints out of alleys and away from walls.
    blds = []
    for ar in raw["areas"]:
        if ar["kind"] != "building" or ar["tags"].get("building") in ("roof", "carport"):
            continue
        for o, _ in ar["polys"]:
            if len(o) >= 4:
                pg = Polygon([(x, -y) for x, y in P.pts(o)]).buffer(0)
                if not pg.is_empty:
                    blds.append(pg)
    bld_tree = STRtree(blds)

    keep_out = [(lm["pos"], KEEP_OUT[lm["key"]]) for lm in info["landmarks"] if lm["key"] in KEEP_OUT]

    # Streets that have begun to climb towards a bridge (map/roads.json) hold no gates.
    climbing = STRtree(climbs := [LineString([(a[0], a[2]), (b[0], b[2])]) for e in json.load(open(roads_path))["edges"]
                                  for a, b in zip(*(lambda q: (q[:-1], q[1:]))([e[7][i:i + 3] for i in range(0, len(e[7]), 3)]))
                                  if 0.25 < max(a[1], b[1]) < 6.0 and (a[0], a[2]) != (b[0], b[2])])

    def roomy(n):
        half = gate_ok.get(n)
        if half is None or n in blocked:
            return False
        if any(math.dist(pos[n], c) < r for c, r in keep_out):
            return False
        p = Point(pos[n])
        if any(climbs[j].distance(p) < half + 6.0 for j in climbing.query(p.buffer(half + 6.0))):
            return False
        need = half + CLEARANCE
        return not any(blds[j].distance(p) < need for j in bld_tree.query(p.buffer(need)))

    gate_nodes = {n for n in network if roomy(n)}
    print(f"  {len(gate_nodes)} of {len(network)} road nodes can hold a checkpoint")

    g = race_lines.Graph(json.load(open(roads_path)))
    streets = [LineString([(p[0], p[2]) for p in e["pts"]]) for i, e in enumerate(g.e) if g.on_main(i)]
    street_tree = STRtree(streets)
    # Checkpoint races also need every gate on a street the opponents can drive.
    versus_nodes = {n for n in gate_nodes
                    if any(streets[j].distance(Point(pos[n])) < 3.0 for j in street_tree.query(Point(pos[n]).buffer(3.0)))}
    allowed = [gate_nodes]

    def nearest(x, z, pool=None):
        """Candidate checkpoint nodes: every allowed node within 60 m of the closest one.
        The race picks among them by how sensible they are to drive to (see pick)."""
        pool = (pool or network) & allowed[0]
        d = {n: math.dist(pos[n], (x, z)) for n in pool}
        best = min(d.values())
        return [n for n in pool if d[n] <= best + 60.0], (x, z)

    def landmark(key):
        for lm in info["landmarks"]:
            if lm["key"] == key:
                return lm["pos"]
        raise KeyError(key)

    def resolve(spec):
        kind, key, label = spec[:3]
        # Optional 4th item: snap onto this street only (e.g. Stanley Park Drive).
        pool = (names[spec[3]] & network) if len(spec) > 3 else None
        if kind == "landmark":
            x, z = landmark(key)
            return nearest(x, z, pool), label
        if kind == "venue":
            lm = next(l for l in info["landmarks"] if l["key"] == "venue" and l["name"] == key)
            return nearest(*lm["pos"], pool), label
        if kind == "street":
            street = names[key] & network
            # Middle of the street (for a bridge: the middle of the span).
            cx = sum(pos[n][0] for n in street) / len(street)
            cz = sum(pos[n][1] for n in street) / len(street)
            return ([min(street, key=lambda n: (pos[n][0] - cx) ** 2 + (pos[n][1] - cz) ** 2)], (cx, cz)), label
        if kind == "poi":
            for t, lon, lat in raw["pois"]:
                if t.get("name") == key:
                    x, y = P.xy(lon, lat)
                    return nearest(x, -y, pool), label
        if kind == "area":
            for ar in raw["areas"]:
                if ar["tags"].get("name") == key:
                    o = ar["polys"][0][0]
                    lon = sum(p[0] for p in o) / len(o)
                    lat = sum(p[1] for p in o) / len(o)
                    x, y = P.xy(lon, lat)
                    return nearest(x, -y, pool), label
        raise KeyError(spec)

    def road_dist(a):
        dist = {a: 0.0}
        pq = [(0.0, a)]
        while pq:
            d, n = heapq.heappop(pq)
            if d > dist[n]:
                continue
            for m, L in adj[n]:
                nd = d + L
                if nd < dist.get(m, 1e18):
                    dist[m] = nd
                    heapq.heappush(pq, (nd, m))
        return dist

    def pick(found, prev):
        """Closest to the place, but not one that needs a long detour to reach."""
        cands, target = found
        if prev is None or len(cands) == 1:
            return min(cands, key=lambda n: math.dist(pos[n], target))
        dist = road_dist(prev)
        return min(cands, key=lambda n: math.dist(pos[n], target) + 0.2 * dist.get(n, 1e9))

    def route(a, b):
        dist, prev = {a: 0.0}, {}
        pq = [(0.0, a)]
        while pq:
            d, n = heapq.heappop(pq)
            if n == b:
                break
            if d > dist[n]:
                continue
            for m, L in adj[n]:
                nd = d + L
                if nd < dist.get(m, 1e18):
                    dist[m] = nd
                    prev[m] = n
                    heapq.heappush(pq, (nd, m))
        path = [b]
        while path[-1] != a:
            path.append(prev[path[-1]])
        return dist[b], path[::-1]

    def direction(path, i):
        a = pos[path[max(0, i - 1)]]
        b = pos[path[min(len(path) - 1, i + 1)]]
        dx, dz = b[0] - a[0], b[1] - a[1]
        L = math.hypot(dx, dz) or 1.0
        return [dx / L, dz / L]

    out = []
    for r in RACES:
        if r["start"] == "spawn":
            sx, sz = info["spawn"]["pos"]
            start = pick(nearest(sx, sz), None)
        else:
            found, _ = resolve(r["start"])
            start = pick(found, None)
        nodes = [start]
        labels = []
        for spec in r["checkpoints"]:
            found, label = resolve(spec)
            nodes.append(pick(found, nodes[-1]))
            labels.append(label)
        total = 0.0
        cps = []
        start_dir = None
        for k in range(len(nodes) - 1):
            L, path = route(nodes[k], nodes[k + 1])
            total += L
            if start_dir is None:
                start_dir = direction(path, 0)
            cps.append({"pos": [round(pos[nodes[k + 1]][0], 1), round(pos[nodes[k + 1]][1], 1)],
                        "dir": direction(path, len(path) - 1), "label": labels[k],
                        "leg_m": round(L), "on_bridge": nodes[k + 1] in bridge_nodes})
        limit = math.ceil((total / r["pace"] + r["slack"]) / 5.0) * 5
        out.append({
            "id": r["id"], "name": r["name"], "blurb": r["blurb"], "time_of_day": r["time"],
            "start": {"pos": [round(pos[start][0], 1), round(pos[start][1], 1)], "dir": start_dir},
            "checkpoints": cps, "route_m": round(total), "time_limit": limit,
        })
        print(f"{r['name']:<18} {len(cps)} checkpoints, {total / 1000:.1f} km by road, limit {limit} s")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(out, f, indent=1)

    # --- Checkpoint races ---
    allowed[0] = versus_nodes

    def clear(a, b, half):
        strip = LineString([a, b]).buffer(half, cap_style=2)
        return not any(blds[j].intersects(strip) for j in bld_tree.query(strip)) \
            and not any(math.dist((a + b) / 2, c) < r + 20 for c, r in keep_out)

    versus = []
    for r in CHECKPOINT_RACES:
        found, start_label = resolve(r["start"])
        target = found[1]
        prev = pick(found, None)
        nodes, labels = [], []
        for spec in r["checkpoints"]:
            found, label = resolve(spec)
            nodes.append(pick(found, prev))
            prev = nodes[-1]
            labels.append(label)
        gates = [(*pos[n], n in bridge_nodes) for n in nodes]
        hits = race_lines.gate_hits(g, gates)
        for k, label in enumerate(labels):
            if not any(gi == k for h in hits.values() for gi, *_ in h):
                raise SystemExit(f"{r['name']}: no traffic street goes through {label}")
        s = race_lines.choose_start(g, *target, hits, len(gates), clear)
        if s is None:
            raise SystemExit(f"{r['name']}: no room for a starting grid near {start_label}")
        lines = race_lines.build(g, *s, gates, narrow=[
            (*lm["pos"], 20.0) for lm in info["landmarks"] if lm["key"] == "millennium_gate"])
        if not lines:
            raise SystemExit(f"{r['name']}: no route through every checkpoint")
        first = lines[0]
        cps, last = [], 0
        for k, n in enumerate(nodes):
            i = first["gates"][k]
            L = first["points"]
            d = L[min(i + 1, len(L) - 1)] - L[max(i - 1, 0)]
            m = math.hypot(d[0], d[2])
            seg = L[last:i + 1, :][:, [0, 2]]
            leg = sum(math.dist(p, q) for p, q in zip(seg[:-1], seg[1:]))
            cps.append({"pos": [round(pos[n][0], 1), round(pos[n][1], 1)],
                        "dir": [round(d[0] / m, 4), round(d[2] / m, 4)], "label": labels[k],
                        "leg_m": round(leg), "on_bridge": n in bridge_nodes})
            last = i
        spots = race_lines.grid(g, *s, GRID_PLACES)
        versus.append({"id": r["id"], "name": r["name"], "blurb": r["blurb"], "time_of_day": r["time"],
                       "start_label": start_label, "grid": spots, "checkpoints": cps,
                       "route_m": round(first["metres"])})
        with open(os.path.join(folder, "lines", r["id"] + ".json"), "w") as f:
            json.dump([{"gates": ln["gates"], "points": [[round(float(v), 1 if k > 2 else 2) for k, v in enumerate(p)]
                                                         for p in ln["points"]]} for ln in lines],
                      f, separators=(",", ":"))
        curv = race_lines.curvature(first["points"])
        print(f"{r['name']:<22} {len(cps)} checkpoints, {first['metres'] / 1000:.1f} km, {len(lines)} lines "
              f"({', '.join('%.1f' % (ln['metres'] / 1000) for ln in lines)} km), tightest bend "
              f"{1 / max(curv.max(), 1e-6):.0f} m")
    with open(os.path.join(folder, "checkpoint.json"), "w") as f:
        json.dump(versus, f, indent=1)


if __name__ == "__main__":
    main(*sys.argv[1:4], only_circuits="--circuits" in sys.argv, measure="--raw" in sys.argv)
