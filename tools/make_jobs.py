"""Builds what Taxi and Bus mode need (scripts/taxi.gd, scripts/bus_run.gd):

  races/taxi.json       the shifts, and every place someone might want a cab from or to, at the kerb of a
                        real street, with the distance by road between them (one-way streets obeyed)
  races/bus.json        eight real routes: the line down the kerb lane, the stops and the timetable
  races/bus_stops.json  every bus stop on the map, for the buses in the traffic

Usage:  python3 tools/osm_buses.py Vancouver.osm.pbf build/buses.pkl
        python3 tools/make_jobs.py build/osm_raw.pkl build/west_raw.pkl build/buses.pkl

Rebuild after changing the map: they follow the road graph. Then run
--only=taxi,bus_route,job_target (the last one plays every shift and route; see "Jobs" in docs/DESIGN.md).
"""
import heapq
import json
import math
import os
import pickle
import random
import re
import sys

from shapely import STRtree
from shapely.geometry import LineString, Point

HERE = os.path.dirname(os.path.abspath(__file__))
MAP = os.path.join(HERE, "..", "map")
RACES = os.path.join(HERE, "..", "races")
ORIGIN = (49.289, -123.1265)
SIDEWALK = 1.9  # where people walk: metres past the edge of the road (pedestrians.gd)
STREETS = {"primary", "secondary", "tertiary", "residential", "unclassified", "living_street"}


def xz(lon, lat):
    return (lon - ORIGIN[1]) * 111320.0 * math.cos(math.radians(ORIGIN[0])), -(lat - ORIGIN[0]) * 110574.0


class Net:
    """The traffic streets, the same way scripts/traffic/road_net.gd sees them."""

    def __init__(self):
        a, b = (json.load(open(os.path.join(MAP, f))) for f in ("roads.json", "west_roads.json"))
        self.main_nodes = len(a["nodes"])
        self.nodes = a["nodes"] + b["nodes"]
        self.e = a["edges"] + b["edges"]
        self.pts, self.cum, self.len, self.touch = [], [], [], [0] * len(self.nodes)
        wide = [0.0] * len(self.nodes)
        for e in self.e:
            f = e[7]
            p = [(f[i], f[i + 1], f[i + 2]) for i in range(0, len(f), 3)]
            c = [0.0]
            for i in range(1, len(p)):
                c.append(c[-1] + math.dist(p[i - 1], p[i]))
            self.pts.append(p)
            self.cum.append(c)
            self.len.append(c[-1])
            for n in e[:2]:
                self.touch[n] += 1
                wide[n] = max(wide[n], e[6])
        self.trim = [wide[n] * 0.5 + 2.0 if self.touch[n] >= 3 else 1.0 for n in range(len(self.nodes))]
        self.lines = [LineString([(q[0], q[2]) for q in p]) for p in self.pts]
        self.tree = STRtree(self.lines)
        # Arcs: (edge, dir), and the ones leaving each node.
        self.out = [[] for _ in self.nodes]
        self.into = [[] for _ in self.nodes]
        for i, e in enumerate(self.e):
            for d in (1, -1):
                if self.lanes(i, d) > 0 and e[3] != -d:
                    s, t = self.ends(i, d)
                    self.out[s].append((i, d))
                    self.into[t].append((i, d))
        # Streets you can get to, and get away from again.
        hub = min(range(len(self.nodes)), key=lambda n: math.dist((self.nodes[n][0], self.nodes[n][2]), (1050, 400)))
        self.main = self._reach(hub, self.out, 1) & self._reach(hub, self.into, 0)

    def _reach(self, a, arcs, far):
        seen, todo = {a}, [a]
        while todo:
            for i, d in arcs[todo.pop()]:
                n = self.ends(i, d)[far]
                if n not in seen:
                    seen.add(n)
                    todo.append(n)
        return seen

    def lanes(self, i, d):
        return self.e[i][4] if d > 0 else self.e[i][5]

    def ends(self, i, d):
        return (self.e[i][0], self.e[i][1]) if d > 0 else (self.e[i][1], self.e[i][0])

    def span(self, i, d):
        a, b = (self.trim[n] for n in self.ends(i, d))
        length = self.len[i]
        if a + b > length * 0.9:
            k = length * 0.45 / max(a + b, 0.01)
            a, b = a * k, b * k
        return a, length - b

    def pose(self, i, d, s):
        """Middle of the kerb lane `s` metres along, which way it goes, and how far right the kerb is."""
        at = min(max(s if d > 0 else self.len[i] - s, 0.0), self.len[i])
        c, p = self.cum[i], self.pts[i]
        k = next((k for k in range(1, len(c)) if c[k] >= at), len(c) - 1)
        f = (at - c[k - 1]) / max(c[k] - c[k - 1], 0.001)
        q = [p[k - 1][j] + (p[k][j] - p[k - 1][j]) * f for j in range(3)]
        tx, tz = (p[k][0] - p[k - 1][0]) * d, (p[k][2] - p[k - 1][2]) * d
        m = math.hypot(tx, tz) or 1.0
        tx, tz = tx / m, tz / m
        mine, other, w = self.lanes(i, d), self.lanes(i, -d), self.e[i][6]
        off = -w / 2 + (other + mine - 0.5) * w / max(mine + other, 1)
        return (q[0] - tz * off, q[1], q[2] + tx * off), (tx, tz), w / 2 - off

    def kerbside(self, p, t, right, half):
        """The same, moved over so something `half` wide is alongside the kerb (lanes are often wide)."""
        over = max(right - half - 0.55, 0.0)
        return (p[0] - t[1] * over, p[1], p[2] + t[0] * over), t, right - over

    def ways_from(self, i, d):
        """Metres from the end of an arc to every node."""
        start = self.ends(i, d)[1]
        dist, heap = {start: 0.0}, [(0.0, start)]
        while heap:
            m, n = heapq.heappop(heap)
            if m > dist[n]:
                continue
            for j, dd in self.out[n]:
                t = self.ends(j, dd)[1]
                if m + self.len[j] < dist.get(t, 1e18):
                    dist[t] = m + self.len[j]
                    heapq.heappush(heap, (dist[t], t))
        return dist


# --- Taxi ----------------------------------------------------------------------------------------

# Where people go. What it's called on screen, the part of town, and where it is: a landmark's key
# in the map file, or a name in OpenStreetMap ("poi" or "area"). Made-up names where the races have them.
PLACES = [
    ("Canada Place", "core", "landmark", "canada_place"),
    ("Convention Centre", "core", "landmark", "convention_west"),
    ("Waterfront Station", "core", "landmark", "waterfront_station"),
    ("Harbour Centre", "core", "landmark", "harbour_centre"),
    ("Marine Building", "core", "landmark", "marine_building"),
    ("Hotel Vancouver", "core", "landmark", "hotel_vancouver"),
    ("Art Gallery", "core", "landmark", "art_gallery"),
    ("Central Library", "core", "landmark", "library"),
    ("Robson Square", "core", "poi", "UBC Robson Square"),
    ("City Centre Station", "core", "poi", "Vancouver City Centre"),
    ("The Orpheon", "strip", "venue", "Orpheum"),
    ("The Roxie", "strip", "venue", "The Roxy Cabaret"),
    ("Granville Strip", "strip", "landmark", "strip_banner"),
    ("Vancouver House", "strip", "landmark", "vancouver_house"),
    ("St. Paul's Hospital", "strip", "area", "St. Paul's Hospital"),
    ("Davie Village", "west_end", "landmark", "rainbow_crosswalk"),
    ("Nelson Park", "west_end", "area", "Nelson Park"),
    ("English Bay", "west_end", "landmark", "inukshuk"),
    ("Sunset Beach", "west_end", "area", "Sunset Beach"),
    ("Aquatic Centre", "west_end", "area", "Vancouver Aquatic Centre"),
    ("Denman Street", "west_end", "poi", "VPL: Joe Fortes Branch"),
    ("Coal Harbour", "west_end", "area", "Coal Harbour Park"),
    ("Community Centre", "west_end", "poi", "Coal Harbour Community Centre"),
    ("Second Beach", "park", "area", "Second Beach"),
    ("Third Beach", "park", "area", "Third Beach"),
    ("Prospect Point", "park", "poi", "Prospect Point"),
    ("Totem Poles", "park", "landmark", "totems"),
    ("Brockton Point", "park", "landmark", "lighthouse"),
    ("Aquarium", "park", "area", "Vancouver Aquarium"),
    ("Steam Clock", "gastown", "landmark", "steam_clock"),
    ("Maple Tree Square", "gastown", "landmark", "gassy_jack"),
    ("Chinatown Gate", "gastown", "landmark", "millennium_gate"),
    ("Sun Tower", "gastown", "landmark", "sun_tower"),
    ("Chinese Garden", "gastown", "area", "Doctor Sun Yat-Sen Classical Chinese Garden"),
    ("BC Place", "stadium", "landmark", "bc_place"),
    ("Hockey Arena", "stadium", "landmark", "arena"),
    ("Queen Elizabeth Theatre", "stadium", "poi", "Queen Elizabeth Theatre"),
    ("Yaletown Station", "stadium", "poi", "Yaletown-Roundhouse"),
    ("Roundhouse", "stadium", "area", "Roundhouse Community Centre"),
    ("David Lam Park", "stadium", "area", "David Lam Park"),
    ("Science World", "creek", "landmark", "science_world"),
    ("Main Street Station", "creek", "area", "Thornton Park"),
    ("Olympic Village", "creek", "poi", "Olympic Village"),
    ("Granville Island", "creek", "area", "Ron Basford Park"),
    ("Senakw", "creek", "landmark", "senakw_tower"),
    ("Maritime Museum", "kits", "area", "Vancouver Maritime Museum"),
    ("Kits Beach", "kits", "area", "Kitsilano Beach"),
    ("Kits High School", "kits", "area", "Kitsilano Secondary School"),
    ("Hollywood Theatre", "kits", "poi", "Hollywood Theatre"),
    ("Jericho Beach", "kits", "area", "Jericho Beach Park"),
    ("Spanish Banks", "kits", "landmark", "spanish_banks"),
    ("The Nest", "ubc", "landmark", "ubc_nest"),
    ("Clock Tower", "ubc", "landmark", "clock_tower"),
    ("Koerner Library", "ubc", "landmark", "koerner_library"),
    ("Museum of Anthropology", "ubc", "landmark", "moa"),
    ("Chan Centre", "ubc", "landmark", "chan_centre"),
    ("Rose Garden", "ubc", "landmark", "rose_garden"),
    ("Chaucer Hall", "ubc", "landmark", "chaucer_hall"),
    ("Rec North", "ubc", "landmark", "rec_north"),
    ("Computer Science", "ubc", "landmark", "ubc_cs"),
    ("Marine Drive Residence", "ubc", "landmark", "marine_drive"),
    ("Outdoor Court", "ubc", "landmark", "tbird_court"),
    ("Thunderbird Arena", "ubc", "landmark", "thunderbird_arena"),
    ("Totem Park", "ubc", "area", "Totem Park"),
    ("Wesbrook Village", "ubc", "area", "Wesbrook Community Centre"),
    ("UBC Hospital", "ubc", "poi", "UBC Hospital"),
]

TOWN = ["core", "strip", "west_end", "gastown", "stadium"]
# `most`: the furthest anyone wants to go (metres by road). `pace` is how fast (m/s) you have to be going
# on the first fare for the clock to stand still; it goes up with each one. `hot`: where most of them are waiting.
# `targets`: bronze, silver and gold, in dollars. The robot driver makes about bronze at skill 0.65 and silver at 0.95.
SHIFTS = [
    {"id": "first_fare", "targets": [35, 60, 100], "name": "First Fare", "time": 0, "start": "Waterfront Station", "zones": ["core", "gastown", "strip"],
     "clock": 60, "pace": 14.5, "least": 350, "most": 1700, "hot": ["Waterfront Station", "Canada Place"],
     "blurb": "Your first day in the cab. Short hops around downtown and Gastown, with cruise passengers at the port."},
    {"id": "beach_day", "targets": [25, 50, 85], "name": "Beach Day", "time": 0, "start": "English Bay", "zones": ["west_end", "park", "core"],
     "clock": 60, "pace": 16.5, "least": 500, "most": 4500, "hot": ["English Bay", "Second Beach", "Third Beach", "Aquarium"],
     "blurb": "A hot afternoon in the West End. Sandy feet, wet dogs, and long runs around Stanley Park."},
    {"id": "campus_cab", "targets": [20, 40, 70], "name": "Campus Cab", "time": 3, "start": "Chaucer Hall", "zones": ["ubc"],
     "clock": 60, "pace": 16.0, "least": 400, "most": 3200, "hot": ["Chaucer Hall", "Marine Drive Residence", "Totem Park", "Wesbrook Village"],
     "blurb": "Exam morning at UBC, and half of residence has slept through the alarm."},
    {"id": "game_night", "targets": [30, 55, 95], "name": "Game Night", "time": 1, "start": "BC Place", "zones": TOWN + ["creek"],
     "clock": 60, "pace": 15.5, "least": 600, "most": 3500, "hot": ["BC Place", "Hockey Arena", "Yaletown Station", "Queen Elizabeth Theatre"],
     "blurb": "Final whistle. Fifty thousand people want to be anywhere but the stadium."},
    {"id": "last_call", "targets": [60, 110, 170], "name": "Last Call", "time": 2, "start": "Granville Strip", "zones": TOWN + ["creek", "kits"],
     "clock": 60, "pace": 17.5, "least": 900, "most": 5000, "hot": ["The Roxie", "Granville Strip", "The Orpheon", "Davie Village"],
     "blurb": "Two in the morning on the Granville Strip. Get everyone home, bridges and all."},
    {"id": "long_haul", "targets": [35, 70, 120], "name": "The Long Haul", "time": 0, "start": "Kits Beach", "zones": TOWN + ["creek", "kits", "park", "ubc"],
     "clock": 75, "pace": 18.5, "least": 1800, "most": 7500, "hot": ["Kits Beach", "The Nest", "Waterfront Station", "Science World"],
     "blurb": "The whole city is yours, from Gastown to the far end of campus. Long runs, big fares."},
]


# Landmarks that stand on the road (metres to keep clear of), and corners with no room to wait.
KEEP_OUT = {"millennium_gate": 20.0}
NO_ROOM = {"Wesbrook Mall & Binning"}


def shorten(name):
    """'West Broadway' -> 'W Broadway', 'Robson Street' -> 'Robson'."""
    name = re.sub(r"\b(West|East|North|South|Northwest|Southwest) ", lambda m: {"Northwest": "NW", "Southwest": "SW"}.get(m[1], m[1][0]) + " ", name)
    return re.sub(r" (Street|Avenue|Boulevard|Road|Crescent|Drive|Place|Lane|Way|Mall)$", lambda m: " Mall" if m[1] == "Mall" else "", name)


def taxi(net, raws):
    info = [json.load(open(os.path.join(MAP, f))) for f in ("vancouver.json", "west.json")]
    marks = info[0]["landmarks"] + info[1]["landmarks"]

    def find(kind, key):
        if kind in ("landmark", "venue"):
            return next(m["pos"] for m in marks if m["key" if kind == "landmark" else "name"] == key)
        for raw in raws:
            for t, lon, lat in raw["pois"] if kind == "poi" else []:
                if t.get("name") == key:
                    return xz(lon, lat)
            for a in raw["areas"] if kind == "area" else []:
                if a["tags"].get("name") == key:
                    o = a["polys"][0][0]
                    return xz(sum(p[0] for p in o) / len(o), sum(p[1] for p in o) / len(o))
        raise KeyError(key)

    blocked = [(m["pos"], KEEP_OUT[m["key"]]) for m in marks if m["key"] in KEEP_OUT]

    def kerb(x, z, reach=260.0):
        """The best bit of kerb to pull up at near a place."""
        best = None
        for i in net.tree.query(Point(x, z).buffer(reach)):
            e = net.e[i]
            if e[2] not in STREETS or (len(e) > 8 and e[8] < 4.5) or max(q[1] for q in net.pts[i]) > 0.3:
                continue
            for d in (1, -1):
                if (i, d) not in net.out[net.ends(i, d)[0]] or not set(net.ends(i, d)) <= net.main:
                    continue
                a, b = net.span(i, d)
                if b - a < 16.0:
                    continue
                for k in range(int((b - a - 14.0) / 3.0) + 1):
                    s = a + 9.0 + k * 3.0
                    p, t, right = net.pose(i, d, s)
                    if any(math.dist(c, (p[0], p[2])) < r for c, r in blocked):
                        continue
                    side = (x - p[0]) * -t[1] + (z - p[2]) * t[0]  # > 0: on our right
                    cost = math.dist((x, z), (p[0], p[2])) + (18.0 if side < 0 else 0.0) + (8.0 if e[2] == "living_street" else 0.0)
                    if best is None or cost < best[0]:
                        best = (cost, i, d, s, p, t, right)
        return best

    spots = []

    def add(name, zone, k, corner=False):
        _, i, d, s, p, t, right = k
        p, t, right = net.kerbside(p, t, right, 0.95)
        out = right + SIDEWALK
        spots.append({"name": name, "zone": zone, "arc": (int(i), d, s), "pos": [round(p[0], 1), round(p[2], 1)], "dir": [round(t[0], 4), round(t[1], 4)],
                      "kerb": [round(p[0] - t[1] * out, 1), round(p[2] + t[0] * out, 1)], "corner": corner})

    for name, zone, kind, key in PLACES:
        x, z = find(kind, key)
        k = kerb(x, z)
        if k is None:
            raise SystemExit(f"nowhere to stop for {name}")
        add(name, zone, k)
        if k[0] > 120:
            print(f"  {name}: {k[0]:.0f} m from the kerb")
    named = len(spots)

    # Street corners: people hail a cab there, too.
    streets = [(LineString(s["pts"]), s["name"]) for m in info for s in m["streets"] if len(s["pts"]) > 1 and s["name"]]
    tree = STRtree([s[0] for s in streets])

    def street(i):
        mid = net.lines[i].interpolate(0.5, normalized=True)
        j = tree.nearest(mid)
        return shorten(streets[j][1]) if streets[j][0].distance(mid) < 3.0 else ""

    rank = {"primary": 0, "secondary": 0, "tertiary": 1, "residential": 2, "unclassified": 2}
    order = []
    for n in range(len(net.nodes)):
        if n not in net.main or net.touch[n] < 3 or net.nodes[n][1] > 0.3:
            continue
        arcs = [a for a in net.out[n] if net.e[a[0]][2] in rank and net.span(*a)[1] - net.span(*a)[0] > 30.0
                and max(q[1] for q in net.pts[a[0]]) < 0.3 and net.ends(*a)[1] in net.main and (len(net.e[a[0]]) < 9 or net.e[a[0]][8] > 4.5)]
        names = {street(i) for i, d in net.out[n] + net.into[n]} - {""}
        if arcs and len(names) >= 2:
            order.append((sum(sorted(rank[net.e[a[0]][2]] for a in arcs)[:2]), n, arcs, names))
    random.Random(12).shuffle(order)
    order.sort(key=lambda o: o[0])
    for _, n, arcs, names in order:
        x, z = net.nodes[n][0], net.nodes[n][2]
        near = min(spots, key=lambda s: math.dist(s["pos"], (x, z)))
        if math.dist(near["pos"], (x, z)) < 230.0:
            continue
        i, d = arcs[0]
        own = street(i)
        cross = sorted(names - {own})
        if not own or not cross or f"{own} & {cross[0]}" in NO_ROOM:
            continue
        home = min(spots[:named], key=lambda s: math.dist(s["pos"], (x, z)))
        if math.dist(home["pos"], (x, z)) > 900.0:
            continue
        s = net.span(i, d)[0] + 13.0
        add(f"{own} & {cross[0]}", home["zone"], (0, i, d, s, *net.pose(i, d, s)), True)

    # How far it is by road from every one to every place with a name.
    far = []
    for a in spots:
        i, d, s = a["arc"]
        dist = net.ways_from(i, d)
        row = []
        for b in spots[:named]:
            j, dd, t = b["arc"]
            if (i, d) == (j, dd) and t >= s:
                row.append(round(t - s))
            else:
                row.append(round(net.len[i] - s + dist[net.ends(j, dd)[0]] + t))
        far.append(row)
    for s in spots:
        del s["arc"]
    shifts = []
    path = os.path.join(RACES, "taxi.json")
    for sh in SHIFTS:
        at = next(s for s in spots if s["name"] == sh["start"])
        shifts.append({"id": sh["id"], "name": sh["name"], "blurb": sh["blurb"], "time_of_day": sh["time"], "start": {"pos": at["pos"], "dir": at["dir"]},
                       "clock": sh["clock"], "pace": sh["pace"], "least": sh["least"], "most": sh["most"], "zones": sh["zones"], "hot": sh["hot"],
                       "targets": sh["targets"]})
        inside = [j for j, s in enumerate(spots) if s["zone"] in sh["zones"]]
        trips = [far[a][b] for a in inside for b in inside if b < named and sh["least"] <= far[a][b] <= sh["most"]]
        print(f"{sh['name']:<16} {len(inside)} places, {len(trips)} trips, {sum(trips) / len(trips) / 1000:.1f} km on average")
    with open(path, "w") as f:
        json.dump({"shifts": shifts, "named": named, "spots": spots, "far": far}, f, separators=(",", ":"))
    print(f"{named} places and {len(spots) - named} street corners")


# --- Buses ---------------------------------------------------------------------------------------

# Real routes, the way the buses go. `from` and `to` are the stops (by the start of their names) we begin and end at;
# `apart`: leave out stops closer together than this. `secs`: how long the whole
# run should take, stops and all: what the robot driver (job_driver.gd) takes in normal traffic.
BUS_MEDALS = [60, 78, 90]  # per cent, on every route
ROUTES = [
    {"id": "bus_5", "ref": "5", "osm": "5 Robson", "name": "5  Robson", "time": 0, "secs": 400, "apart": 240,
     "blurb": "Up Pender, along Robson, down Denman to the beach. Short and busy: learn to stop a bus here."},
    {"id": "bus_42", "ref": "42", "osm": "42 Spanish Banks", "name": "42  Spanish Banks", "time": 0, "secs": 310, "apart": 200, "to": "Northwest Marine Drive (WB) at Tolmie",
     "blurb": "The beach bus. Quiet streets, then Jericho, Locarno and the ocean all the way."},
    {"id": "bus_68", "ref": "68", "osm": "68 UBC Exchange", "name": "68  UBC Campus", "time": 3, "secs": 640, "apart": 200, "skip": ["Lower Mal"],
     "blurb": "The campus shuttle: Wesbrook Village, Totem Park, the museum and round to the Exchange before class."},
    {"id": "bus_23", "ref": "23", "osm": "23 Main Street Station", "name": "23  Beach", "time": 1, "secs": 515, "apart": 260,
     "blurb": "English Bay to Main Street at sunset: the seawall, Yaletown, both stadiums and the train station."},
    {"id": "bus_50", "ref": "50", "osm": "50 S False Creek via Granville Isl", "name": "50  False Creek South", "time": 0, "secs": 620, "apart": 260, "skip": ["Heather Square"],
     "blurb": "Gastown to Olympic Village the long way: down Granville, over the bridge and past Granville Island."},
    {"id": "bus_19", "ref": "19", "osm": "19 Stanley Park", "name": "19  Stanley Park", "time": 0, "secs": 560, "apart": 300, "from": "Kingsway (WB) at East Broadway",
     "to": "Stanley Park Dr (NB)",
     "blurb": "Main Street, Chinatown, Pender, Georgia, and into the park. A bit of everything."},
    {"id": "bus_99", "ref": "99", "osm": "99 UBC", "name": "99  UBC Express", "time": 3, "secs": 730, "apart": 300, "from": "West Broadway (WB) at Granville",
     "blurb": "The busiest bus in the city. Broadway to campus, packed to the doors, and everyone's late for class."},
    {"id": "bus_44", "ref": "44", "osm": "44 UBC", "name": "44  UBC via 4th", "time": 2, "secs": 1020, "apart": 300,
     "blurb": "The long night run: Waterfront to campus over the Burrard Bridge, twelve kilometres and home."},
]
NAMES = {"UBC Exchange - Unloading Only": "UBC Exchange", "Waterfront Station Bay 1": "Waterfront Station", "Waterfront Station Bay 3": "Waterfront Station"}


def say(name):
    """'West 4th Ave (WB) at Alma St' -> 'W 4th at Alma'."""
    name = NAMES.get(name, name)
    name = re.sub(r" ?\((?:NB|SB|EB|WB)\)| Bay \d+| - Unloading Only", "", name)
    name = re.sub(r"\b(West|East|Northwest) (?=[A-Z0-9])(?!Mall)", lambda m: {"Northwest": "NW"}.get(m[1], m[1][0]) + " ", name)
    name = re.sub(r" (Street|St|Avenue|Ave|Av|Boulevard|Blvd|Road|Rd|Crescent|Cres|Drive|Dr|Lane|Pkwy|Parkway|Offramp|Court)\b(?!\.)", "", name)
    return name.replace("Malll", "Mall").replace(" FS ", " at ").replace(" At ", " at ").strip()


def buses(net, raw):
    stops, ways = raw["stops"], raw["ways"]
    out = []
    path = os.path.join(RACES, "bus.json")
    for r in ROUTES:
        rel = next(q for q in raw["routes"] if q["name"] == r["osm"] and sum(m[1] in stops for m in q["members"]) > 5)
        # The route as one line, each piece turned to follow on from the last.
        line = []
        pieces = [[xz(*q) for q in ways[ref]] for kind, ref in rel["members"] if kind == "w" and len(ways.get(ref, [])) > 1]
        for k, p in enumerate(pieces):
            if line:
                if math.dist(line[-1], p[-1]) < math.dist(line[-1], p[0]):
                    p = p[::-1]
            elif k + 1 < len(pieces):
                n = pieces[k + 1]
                if min(math.dist(p[0], n[0]), math.dist(p[0], n[-1])) < min(math.dist(p[-1], n[0]), math.dist(p[-1], n[-1])):
                    p = p[::-1]
            line += p
        way = LineString(line)
        calls = []
        for kind, ref in rel["members"]:
            if ref in stops and not any(c[2] == stops[ref][2] for c in calls):
                p = xz(*stops[ref][:2])
                if way.distance(Point(p)) < 45.0:
                    calls.append((way.project(Point(p)), p, stops[ref][2]))
        calls.sort()
        names = [c[2] for c in calls]
        # (Some of the streets they use aren't on our map: `skip` stops you'd need them for.)
        calls = [c for c in calls if not any(c[2].startswith(n) for n in r.get("skip", []))]
        names = [c[2] for c in calls]
        if "to" in r:
            calls = calls[:next(i for i, n in enumerate(names) if n.startswith(r["to"])) + 1]
        if "from" in r:
            calls = calls[next(i for i, n in enumerate(names) if n.startswith(r["from"])):]
        # Each stop at the kerb of the arc that goes the right way beside it.
        placed = []
        for at, p, name in calls:
            ahead, behind = way.interpolate(min(at + 12, way.length)), way.interpolate(max(at - 12, 0))
            go = (ahead.x - behind.x, ahead.y - behind.y)
            m = math.hypot(*go) or 1.0
            best = None
            reach = 140.0 if "UBC Exchange" in name else 42.0  # it's off the street: finish on the nearest one
            for i in net.tree.query(Point(p).buffer(reach + 3.0)):
                if net.e[i][2] not in STREETS | {"trunk"}:
                    continue
                for d in (1, -1):
                    if (i, d) not in net.out[net.ends(i, d)[0]] or not set(net.ends(i, d)) <= net.main:
                        continue
                    a, b = net.span(i, d)
                    # Room for the bus behind the stop, and to pull away.
                    lo, hi = min(a + 8.0, (a + b) / 2), max(b - 4.0, (a + b) / 2)
                    s = net.lines[i].project(Point(p))
                    s = min(max(s if d > 0 else net.len[i] - s, lo), hi)
                    q, t, right = net.pose(i, d, s)
                    if (reach < 50.0 and (t[0] * go[0] + t[1] * go[1]) / m < 0.6) or q[1] > 0.3 or b - a < 12.0:
                        continue
                    cost = math.dist(p, (q[0], q[2])) + (15.0 if b - a < 14.0 else 0.0)
                    if best is None or cost < best[0]:
                        best = (cost, i, d, s, at, name)
            if best and best[0] < reach:
                placed.append(best)
            else:
                print(f"    {r['ref']}: no kerb for {name}")
        kept = [placed[0]]
        for c in placed[1:-1]:
            if c[4] - kept[-1][4] >= r["apart"] and placed[-1][4] - c[4] >= r["apart"]:
                kept.append(c)
        kept.append(placed[-1])
        # From stop to stop by the streets nearest the real line.
        off = {}

        def cost_of(i):
            if i not in off:
                off[i] = max(way.distance(net.lines[i].interpolate(f, normalized=True)) for f in (0.25, 0.5, 0.75))
            return net.len[i] * (1.0 if off[i] < 9.0 else 12.0)

        arcs, cuts = [(kept[0][1], kept[0][2])], [0]
        for a, b in zip(kept, kept[1:]):
            if a[1:3] == b[1:3] and b[3] > a[3]:
                cuts.append(len(arcs) - 1)
                continue
            start, goal = net.ends(a[1], a[2])[1], net.ends(b[1], b[2])[0]
            dist, prev, heap = {start: 0.0}, {}, [(0.0, start)]
            while heap:
                m, n = heapq.heappop(heap)
                if n == goal:
                    break
                if m > dist[n]:
                    continue
                for j, d in net.out[n]:
                    t = net.ends(j, d)[1]
                    if (j, -d) == (arcs[-1] if n == start else prev.get(n)):
                        continue
                    if m + cost_of(j) < dist.get(t, 1e18):
                        dist[t] = m + cost_of(j)
                        prev[t] = (j, d)
                        heapq.heappush(heap, (dist[t], t))
            leg, n = [], goal
            while n != start:
                leg.append(prev[n])
                n = net.ends(*prev[n])[0]
            arcs += leg[::-1] + [(b[1], b[2])]
            cuts.append(len(arcs) - 1)
        strayed = [round(net.len[i]) for i, d in arcs if cost_of(i) > net.len[i] * 2]
        # The line down the kerb lane, every 4 m, corners rounded.
        rough, marks = [], []
        for k, (i, d) in enumerate(arcs):
            a, b = net.span(i, d)
            here = [kept[c][3] for c in range(len(kept)) if cuts[c] == k]
            if k == 0:
                a = max(a, here[0] - 45.0)
            if k == len(arcs) - 1:
                b = min(b, here[-1] + 24.0)
            steps = max(int((b - a) / 4.0), 1)
            at = sorted({a + (b - a) * j / steps for j in range(steps + 1)} | set(here))
            for s in at:
                p, t, right = net.pose(i, d, s)
                if s in here:
                    marks.append((p, t, right))
                rough.append((*p, net.e[i][6] - right, right))
        even = resample(rough, 4.0)
        run, legs = [0.0], []
        for a, b in zip(even, even[1:]):
            run.append(run[-1] + math.dist(a[:3], b[:3]))
        done, calls = 0, []
        due = 0.0
        # The timetable: ten seconds at each stop, and the rest of the time shared out by distance.
        whole = run[-1] - 24.0 - 45.0
        pace = whole / max(r["secs"] - 10.0 * (len(marks) - 1) - 10.0, whole / 20.0)
        for k, (p, t, right) in enumerate(marks):
            p, t, right = net.kerbside(p, t, right, 1.35)
            j = min(range(done, min(done + 900, len(even))), key=lambda q: math.dist(even[q][:3:2], (p[0], p[2])))
            leg = run[j] - (run[done] if calls else run[j])
            due += leg / pace + (10.0 if calls else 10.0)
            out_by = right + SIDEWALK
            calls.append({"label": say(kept[k][5]), "pos": [round(p[0], 1), round(p[2], 1)], "dir": [round(t[0], 4), round(t[1], 4)],
                          "kerb": [round(p[0] - t[1] * out_by, 1), round(p[2] + t[0] * out_by, 1)], "at": j, "due": round(due)})
            done = j
        t0 = even[0]
        d0 = even[2][0] - t0[0], even[2][2] - t0[2]
        m = math.hypot(*d0) or 1.0
        out.append({"id": r["id"], "number": r["ref"], "name": r["name"], "blurb": r["blurb"], "time_of_day": r["time"],
                    "start": {"pos": [round(t0[0], 1), round(t0[2], 1)], "dir": [round(d0[0] / m, 4), round(d0[1] / m, 4)]},
                    "stops": calls, "route_m": round(run[-1]), "targets": BUS_MEDALS,
                    "line": [[round(v, 1) for v in q] for q in even]})
        print(f"{r['name']:<22} {len(calls)} stops of {len(names)}, {run[-1] / 1000:.1f} km, {due / 60:.1f} min" + (f", off the real line for {strayed}" if strayed else ""))
        print("     " + " | ".join(c["label"] for c in calls))
    with open(path, "w") as f:
        json.dump(out, f, separators=(",", ":"))

    # And every stop there is, for the traffic's buses: [edge, direction, metres along], then where
    # its sign stands and which way that faces: x, z, angle.
    every, taken = [], set()
    for lon, lat, name in stops.values():
        p = xz(lon, lat)
        best = None
        for i in net.tree.query(Point(p).buffer(24.0)):
            if net.e[i][2] not in {"primary", "secondary", "tertiary", "trunk"} or max(q[1] for q in net.pts[i]) > 0.3:
                continue
            for d in (1, -1):
                if (i, d) not in net.out[net.ends(i, d)[0]]:
                    continue
                a, b = net.span(i, d)
                if b - a < 26.0:
                    continue
                s = net.lines[i].project(Point(p))
                s = min(max(s if d > 0 else net.len[i] - s, a + 14.0), b - 9.0)
                q, t, right = net.pose(i, d, s)
                side = (p[0] - q[0]) * -t[1] + (p[1] - q[2]) * t[0]
                if side > 0 and (best is None or math.dist(p, (q[0], q[2])) < best[0]):
                    best = (math.dist(p, (q[0], q[2])), int(i), d, round(s, 1))
        if best and (best[1], best[2], round(best[3] / 40)) not in taken:
            taken.add((best[1], best[2], round(best[3] / 40)))
            _, i, d, s = best
            q, t, right = net.pose(i, d, s)
            post = (q[0] - t[1] * (right + 0.7), q[2] + t[0] * (right + 0.7))
            crowded = any(j != i and net.lines[j].distance(Point(post)) < net.e[j][6] * 0.5 + 0.4 for j in net.tree.query(Point(post).buffer(14.0)))
            every.append((i, d, s, *([] if crowded else [round(post[0], 2), round(post[1], 2), round(math.atan2(t[0], t[1]), 3)])))
    with open(os.path.join(RACES, "bus_stops.json"), "w") as f:
        json.dump({"edges": len(net.e), "stops": sorted(every)}, f, separators=(",", ":"))
    print(f"{len(every)} bus stops for the traffic")


def resample(pts, step):
    """Evenly spaced along a line, corners rounded. pts: (x, y, z, room left, room right)."""
    out, carry = [pts[0]], 0.0
    for a, b in zip(pts, pts[1:]):
        m = math.dist(a[:3], b[:3])
        s = step - carry
        while s <= m:
            out.append(tuple(a[j] + (b[j] - a[j]) * s / m for j in range(5)))
            s += step
        carry = m - (s - step)
    for _ in range(2):
        out = [out[0]] + [tuple((out[i - 1][j] + 2 * out[i][j] + out[i + 1][j]) / 4 for j in range(5)) for i in range(1, len(out) - 1)] + [out[-1]]
    return out


if __name__ == "__main__":
    the_net = Net()
    print(f"{len(the_net.main)} of {len(the_net.nodes)} junctions can be reached and left")
    taxi(the_net, [pickle.load(open(p, "rb")) for p in sys.argv[1:3]])
    buses(the_net, pickle.load(open(sys.argv[3], "rb")))
