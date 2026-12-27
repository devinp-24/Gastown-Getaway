"""The west side of the map: UBC, and the real roads out to it from Kitsilano.

Usage:  python3 tools/osm_extract.py Vancouver.osm.pbf build/west_raw.pkl 49.2425 49.288 -123.264 -123.1655
        python3 tools/build_west.py build/west_raw.pkl map/
(after tools/build_city.py: it joins on to map/roads.json)

A second map piece, so the city itself (and every race in it) stays exactly as it was. It uses
everything in build_city.py, with hooks for what's different out here:
  - The whole campus, and the main roads there (CORRIDORS). Between them, only the houses along
    those roads are built, side streets stop after half a block, and trees fill in behind.
  - Woods (Pacific Spirit Park) have trees only where you can see them from a road.

Writes map/west.glb, map/west.json (same as vancouver.json, minus the spawn) and
map/west_roads.json: more junctions and road pieces, numbered on from those in roads.json.
Map data (c) OpenStreetMap contributors, ODbL.
"""
import json
import math
import os
import random
import sys

from shapely import STRtree
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import unary_union
from shapely.prepared import prep

import build_city as B

CORE = (49.262, 49.317, -123.1655, -123.095)  # what build_city.py covers: south, north, west, east
CAMPUS_X = -7150.0          # everything west of here is built in full
HOUSES = 44.0               # houses this close to a main road are built...
SIDE_STREETS = 78.0         # ...and side streets run this far off it
BACKDROP = (46.0, 150.0)    # trees stand in for the rest of the neighbourhood
WOODS_NEAR, WOODS_FAR = 85.0, 190.0
GATE_X = -8290.0
COURT = (-8624.0, -3126.0)
SMALL = {"garage", "garages", "shed", "carport", "roof", "hut", "greenhouse"}

# The ways there: OSM street name -> which part (game x), or None for all of it.
CORRIDORS = {
    "West 4th Avenue": None, "Northwest Marine Drive": None, "Southwest Marine Drive": None,
    "Chancellor Boulevard": None, "University Boulevard": None, "West 10th Avenue": (-7000.0, -4290.0),
    "West Broadway": None, "Alma Street": None, "Blanca Street": None, "Macdonald Street": None,
    "Dunbar Diversion": None, "West 16th Avenue": None, "Dunbar Street": None, "Wesbrook Mall": None,
}
# (Only as far south as the loop these make: the rest leads nowhere on this map.)
SOUTH_END = -3400.0

LANDMARKS = {
    "Ladner Clock Tower": {"key": "clock_tower", "replace": True},
    "AMS Nest (Student Union Building)": {"key": "ubc_nest", "replace": False, "material": "curtain_teal"},
    "Walter C. Koerner Library": {"key": "koerner_library", "replace": False, "material": "curtain_green"},
    "Irving K. Barber Learning Centre": {"key": "barber_centre", "replace": False, "material": "curtain_blue"},
    "Museum of Anthropology": {"key": "moa", "replace": True},
    "Chan Centre for the Performing Arts": {"key": "chan_centre", "replace": True},
    "Institute For Computing, Information And Cognitive Systems / Computer Science":
        {"key": "ubc_cs", "replace": True},
    "Hugh Dempster Pavillion": {"key": "dempster", "replace": True},
    "Recreation Centre North": {"key": "rec_north", "replace": True},
    "Chaucer Hall": {"key": "chaucer_hall", "replace": True},
    # Marine Drive: three towers in a row (the first is mapped as HKU-UBC House) and the low blocks.
    "Marine Drive Residence - 4": {"key": "marine_drive", "replace": True},
    "Marine Drive Residence - 5": {"key": "marine_5", "replace": True},
    "Simon K.Y. Lee Hku-Ubc House": {"key": "marine_1", "replace": True},
    "Marine Drive Residence - 2": {"key": "marine_low", "replace": True},
    "Marine Drive Residence - 6": {"key": "marine_low", "replace": True},
    "Marine Drive Commonsblock": {"key": "marine_commons", "replace": True},
    "Exchange Residence": {"key": "exchange", "replace": True},
    "War Memorial Gym": {"key": "memorial_gym", "replace": False, "material": "office_white"},
    "Doug Mitchell Thunderbird Winter Sports Centre": {"key": "thunderbird_arena", "replace": False, "material": "metal"},
}
POINTS = {"Engineering Cairn": "engineering_cairn", "Reconciliation Pole": "reconciliation_pole"}
AREAS = {"Martha Piper Fountain": "piper_fountain", "Rose Garden": "rose_garden", "Nitobe Memorial Garden": "nitobe_garden"}
VIEWS = {"clock_tower": (38, 6), "engineering_cairn": (3.5, 3), "reconciliation_pole": (17, 3), "piper_fountain": (4, 14),
         "rose_garden": (4, 26), "tbird_court": (3, 14), "nitobe_garden": (5, 40), "ubc_gate": (4, 8), "spanish_banks": (4, 30), "locarno_beach": (4, 30), "chan_centre": (24, 32), "moa": (15, 48)}
# Where map travel puts you when the best view isn't the obvious one: places seen from their
# front door. Metres on the campus grid from the middle of the outline (scripts/campus.gd):
# where you stand, and what you look at.
ARRIVE = {"chaucer_hall": ((-40, 6), (-22, -24)), "tbird_court": ((9, 40.5), (0, 0)),
          "exchange": ((41, 14), (24, -14))}
ACROSS, DOWN = (0.885, -0.4656), (0.4656, 0.885)
# Real heights where the map has none (metres).
HEIGHTS = {"AMS Nest (Student Union Building)": 20, "Walter C. Koerner Library": 25, "Irving K. Barber Learning Centre": 18,
           "Institute For Computing, Information And Cognitive Systems / Computer Science": 28, "Hugh Dempster Pavillion": 12,
           "Recreation Centre North": 17, "Chaucer Hall": 13, "Marine Drive Residence - 4": 52, "Marine Drive Residence - 5": 49,
           "Simon K.Y. Lee Hku-Ubc House": 52, "Marine Drive Residence - 2": 15, "Marine Drive Residence - 6": 15,
           "Marine Drive Commonsblock": 6, "Exchange Residence": 42, "War Memorial Gym": 15,
           "Doug Mitchell Thunderbird Winter Sports Centre": 15, "Museum of Anthropology": 12,
           "Chan Centre for the Performing Arts": 23, "Ladner Clock Tower": 37}
# Places on the city map with nothing of their own to build: beaches.
SIGHTS = [("spanish_banks", "Spanish Banks", -6752, 1262), ("locarno_beach", "Locarno Beach", -5960, 1430)]
# Names for the HUD: (name, kind, x, z, how far it reaches).
PLACES = [
    ("UBC", "neighbourhood", -9050, 2560, 1000), ("Wesbrook Village", "neighbourhood", -7930, 3800, 560),
    ("West Point Grey", "neighbourhood", -5600, 2500, 900), ("Kitsilano", "neighbourhood", -3600, 2350, 1000),
    ("Pacific Spirit Park", "park", -7350, 3000, 620), ("Pacific Spirit Park", "park", -7700, 2000, 520),
    ("Dunbar", "neighbourhood", -4900, 3500, 800), ("University Hill", "neighbourhood", -8000, 2500, 420),
    ("Spanish Banks", "park", -6900, 1300, 620), ("Locarno Beach", "park", -5950, 1480, 380),
    ("Jericho Beach", "park", -5100, 1800, 480), ("Wreck Beach", "park", -9850, 2900, 420),
    ("University Endowment Lands", "park", -7900, 3300, 420),
]


# The bus loop under the Exchange residence, on the campus grid from the middle of the building:
# the game builds what stands here (scripts/campus.gd), so the map's own bits and pieces go.
EXCHANGE = (-8801.1, 2275.3)
BUS_LOOP = [(-46, -72), (-46, 84), (-4, 84), (4, 97), (16.5, 97), (20, 72), (14, 0), (30, -50), (36, -72)]


def on_loop(x, z):
    """Is this spot (game coordinates) in the bus loop or the garden above it?"""
    dx, dz = x - EXCHANGE[0], z - EXCHANGE[1]
    return Polygon(BUS_LOOP).contains(Point(dx * ACROSS[0] + dz * ACROSS[1], dx * DOWN[0] + dz * DOWN[1]))


class West:
    def trim(self, raw, P):
        """Keeps only what's built out here (see the top)."""
        self.P = P
        self.rng = random.Random(1915)  # the year UBC opened
        x0, y0, x1, y1 = P.box.bounds
        self.x1 = x1
        self.ponds = []
        # The outdoor basketball court by the skatepark: an unnamed pitch.
        self.court = None
        for a in raw["areas"]:
            q = P.pts(a["polys"][0][0])
            if a["tags"].get("leisure") == "pitch" and len(q) > 3 and Polygon(q).buffer(0).contains(Point(COURT)):
                self.court = [[x, -y] for x, y in q[:-1]]
        self.campus = box(x0, y0, CAMPUS_X, y1)
        join = box(x1 - 110.0, y0, x1 + 400.0, y1)   # the first block past the city's edge
        join = join.intersection(box(x0, SOUTH_END + 100.0, x1 + 400.0, y1))
        lines = []
        for h in raw["highways"]:
            t = h["tags"]
            if t.get("name") not in CORRIDORS or len(h["coords"]) < 2 or t.get("highway") not in B.TRAFFIC_ROADS:
                continue
            line = LineString(P.pts(h["coords"]))
            part = CORRIDORS[t["name"]]
            c = line.interpolate(0.5, normalized=True)
            if part and not part[0] <= c.x <= part[1] or c.x > CAMPUS_X and c.y < SOUTH_END - 60.0 or line.bounds[0] > x1:
                continue
            if t["name"] == "West 16th Avenue" and c.x > -4250.0:
                continue
            if t["name"] == "Alma Street" and c.y < -3080.0:
                continue
            h["corridor"] = True
            lines.append(line)
        self.lines = unary_union(lines)
        best = None
        houses = [Polygon(P.pts(a["polys"][0][0])).buffer(0) for a in raw["areas"]
                  if a["kind"] == "building" and len(a["polys"][0][0]) >= 4]
        near_gate = [h for h in raw["highways"] if h["tags"].get("highway") not in B.PATH_TYPES and len(h["coords"]) > 1
                     and abs(P.xy(*h["coords"][0])[0] - GATE_X) < 500.0 and abs(P.xy(*h["coords"][0])[1] + 2430.0) < 300.0]
        houses = STRtree([q for q in houses if abs(q.centroid.x - GATE_X) < 400.0])
        for h in raw["highways"]:
            if h.get("corridor") and h["tags"]["name"] == "University Boulevard":
                line = LineString(P.pts(h["coords"]))
                for s in range(0, int(line.length), 5):
                    p = line.interpolate(s)
                    # (The northern of its two carriageways: the sign stands beyond it.)
                    if abs(p.x - GATE_X) < 260.0:
                        q = line.interpolate(min(line.length, s + 2.0)) if s + 2.0 < line.length else line.interpolate(s - 2.0)
                        side = 1.0 if (q.x - p.x) > 0 else -1.0
                        L = math.hypot(q.x - p.x, q.y - p.y)
                        w = B.road_width(h["tags"]) / 2 + 9.5
                        spot = Point(p.x - (q.y - p.y) / L * side * w, p.y + (q.x - p.x) / L * side * w)
                        clear = houses.query(spot.buffer(14.0), predicate="intersects").size == 0 \
                            and all(o is h or LineString(P.pts(o["coords"])).distance(spot) > 13.0 for o in near_gate)
                        score = abs(p.x - GATE_X) + (0.0 if clear else 1000.0)
                        if best is None or score < best[0]:
                            best = (score, (spot.x, spot.y))
        self.gate = [round(best[1][0], 1), round(-best[1][1], 1)]
        print(f"  {self.lines.length / 1000:.1f} km of main roads")
        roads_in = unary_union([self.lines.buffer(SIDE_STREETS), self.campus, join])
        self.yards = unary_union([self.lines.buffer(HOUSES + 8.0), self.campus, join])
        near = prep(self.lines.buffer(HOUSES))
        joined, campus, inside = prep(join), prep(self.campus), prep(roads_in)

        ways = []
        for h in raw["highways"]:
            pts = P.pts(h["coords"])
            if len(pts) < 2:
                continue
            line = LineString(pts)
            if h.get("corridor") or campus.contains(line) or joined.contains(line):
                ways.append(h)
                continue
            if h["tags"].get("highway") in ("service", "track") and not campus.intersects(line):
                continue
            if not inside.intersects(line):
                continue
            ways += self.cut(h, pts, inside, roads_in, campus, joined)
        out = dict(raw, highways=ways)
        areas = []
        for ar in raw["areas"]:
            if ar["kind"] == "water":
                # Garden ponds and fountains are water you can splash through, not holes.
                o = Polygon(P.pts(ar["polys"][0][0])).buffer(0) if len(ar["polys"][0][0]) >= 4 else Polygon()
                if o.area < 6000.0:
                    if o.area > 15.0 and P.box.contains(o.centroid) and o.geom_type == "Polygon":
                        o = o.simplify(0.5)
                        self.ponds.append({"key": "pond", "name": "", "pos": [round(o.centroid.x, 1), round(-o.centroid.y, 1)],
                                           "footprint": [[round(x, 1), round(-y, 1)] for x, y in o.exterior.coords][:-1]})
                    continue
            if not ar["tags"].get("name") and len(ar["polys"][0][0]) >= 4 and ar["kind"] in ("building", "part", "green"):
                c = Polygon(P.pts(ar["polys"][0][0])).centroid
                if on_loop(c.x, -c.y):
                    continue
            if ar["tags"].get("name") in HEIGHTS:
                ar["tags"]["height"] = str(HEIGHTS[ar["tags"]["name"]])
            if ar["kind"] in ("building", "part"):
                o = ar["polys"][0][0]
                if len(o) < 4:
                    continue
                c = Polygon(P.pts(o)).centroid
                if not campus.contains(c) and not (joined.contains(c) and ar["tags"].get("building") not in SMALL):
                    if ar["tags"].get("building") in SMALL or not near.contains(c):
                        continue
            areas.append(ar)
        out["areas"] = areas
        print(f"  {sum(a['kind'] == 'building' for a in areas)} buildings, {len(ways)} streets and paths")
        return out

    def cut(self, h, pts, inside, region, campus, joined):
        """The parts of a way inside the built-up strips, ending where the strip does. Marked
        "covered" (what keeps traffic off them): they're only the mouths of side streets."""
        out, ids, cs = [], h["nodes"], h["coords"]
        run = None
        edge = region.boundary

        def close():
            if run and len(run[0]) >= 2:
                stub = not all(campus.contains(Point(p)) or joined.contains(Point(p)) for p in run[2])
                out.append(dict(h, nodes=run[0], coords=run[1], tags=dict(h["tags"], covered="yes") if stub else h["tags"]))

        def lonlat(p):
            return (p[0] / self.P.kx + self.P.lon0, p[1] / self.P.ky + self.P.lat0)
        for k in range(len(pts)):
            here = inside.contains(Point(pts[k]))
            if k > 0:
                was = inside.contains(Point(pts[k - 1]))
                if here != was:
                    hit = LineString([pts[k - 1], pts[k]]).intersection(edge)
                    if not hit.is_empty:
                        c = getattr(hit, "geoms", [hit])[0].coords[0]
                        self.made = getattr(self, "made", 0) - 1
                        n = -5_000_000 + self.made
                        if here:
                            run = [[n], [lonlat(c)], [c]]
                        elif run:
                            run[0].append(n)
                            run[1].append(lonlat(c))
                            run[2].append(c)
                if was and not here:
                    close()
                    run = None
            if here:
                if run is None:
                    run = [[], [], []]
                run[0].append(ids[k])
                run[1].append(cs[k])
                run[2].append(pts[k])
        close()
        return out

    def lawn(self, base):
        """Past the built-up strips the ground is grass, not pavement."""
        return base.difference(self.yards).buffer(0)

    def floor(self, mesh, land):
        """The two maps' ground meets edge to edge. Let this one's collision run on under the
        city's for a few metres, so there's never an edge to catch a wheel."""
        cut = LineString([(self.x1 - 0.5, -9000.0), (self.x1 - 0.5, 9000.0)]).intersection(land)
        for seg in getattr(cut, "geoms", [cut]):
            if seg.length > 8.0:
                y0, y1 = sorted(c[1] for c in (seg.coords[0], seg.coords[-1]))
                B.flat_polygon(mesh, "world", "collision", box(self.x1 - 1.0, y0 + 3.0, self.x1 + 12.0, y1 - 3.0), 0.0, chunk=(0, 0))

    def places(self, info):
        for key, name, x, z in SIGHTS:
            info["landmarks"].append({"key": key, "name": name, "pos": [x, z]})
        info["landmarks"] += self.ponds
        if self.court:
            cx, cz = (sum(q[i] for q in self.court) / len(self.court) for i in (0, 1))
            info["landmarks"].append({"key": "tbird_court", "name": "Outdoor basketball court", "pos": [cx, cz], "footprint": self.court})
        # The gate: beside University Boulevard, where the campus begins.
        info["landmarks"].append({"key": "ubc_gate", "name": "UBC", "pos": self.gate})
        info["places"] = [{"name": n, "kind": k, "pos": [x, z], "radius": r} for n, k, x, z, r in PLACES]

    def near_woods(self, wood):
        self.wood = wood
        return wood.intersection(self.lines.buffer(WOODS_NEAR))

    def here(self, line):
        part = line.intersection(self.P.box)
        return [g for g in getattr(part, "geoms", [part]) if g.geom_type == "LineString" and g.length > 1.0]

    def more_trees(self, info, land, R, wood, green, drivable):
        """Thinner woods further back, the leafy streets behind the first row of houses, and the
        oaks along Main Mall and in the campus lawns."""
        P, rng, n0 = self.P, self.rng, len(info["trees"])
        taken = {}
        for t in info["trees"]:
            taken.setdefault((int(t[0] // 8), int(t[1] // 8)), []).append((t[0], -t[1]))
        solid = STRtree([b[0] for b in B.BUILT])
        road = prep(R.buffer(1.8))
        ground = prep(land.buffer(-3.0))

        def put(x, y, size, kind, gap):
            p = Point(x, y)
            if road.contains(p) or not ground.contains(p) or not P.box.contains(p):
                return False
            k = (int(x // 8), int(-y // 8))
            if any(math.dist((x, y), q) < gap for i in (-1, 0, 1) for j in (-1, 0, 1) for q in taken.get((k[0] + i, k[1] + j), ())):
                return False
            if len(solid.query(p.buffer(2.2), predicate="intersects")):
                return False
            taken.setdefault(k, []).append((x, y))
            info["trees"].append([round(x, 1), round(-y, 1), round(size, 2), kind])
            return True

        def scatter(region, step, kind, sizes, chance=1.0, gap=5.0):
            count = 0
            for poly in B.polygons(region):
                x0, y0, x1, y1 = poly.bounds
                inside = prep(poly)
                y = y0
                while y < y1:
                    x = x0
                    while x < x1:
                        px, py = x + rng.uniform(0, step), y + rng.uniform(0, step)
                        if rng.random() < chance and inside.contains(Point(px, py)):
                            count += put(px, py, rng.uniform(*sizes), kind, gap)
                        x += step
                    y += step
            return count
        far = self.wood.intersection(self.lines.buffer(WOODS_FAR)).difference(self.lines.buffer(WOODS_NEAR))
        a = scatter(far, 21.0, 1, (1.4, 2.1))
        parks = B.unary_union([self.wood, green]) if not green.is_empty else self.wood
        back = self.lines.buffer(BACKDROP[1]).difference(self.lines.buffer(BACKDROP[0])).difference(self.campus)
        b = scatter(back.difference(parks.buffer(4.0)), 18.0, 0, (1.0, 1.7))
        lawns = green.intersection(self.campus)
        c = scatter(unary_union([g for g in B.polygons(lawns) if 150.0 < g.area < 9000.0]), 17.0, 0, (0.9, 1.5), 0.5, 7.0)
        d = 0
        for h in drivable:
            if h["tags"].get("name") != "Main Mall" or len(h["coords"]) < 2:
                continue
            line = LineString(P.pts(h["coords"]))
            s = 6.0
            while s < line.length:
                p, q = line.interpolate(s), line.interpolate(min(line.length, s + 1.0))
                L = math.hypot(q.x - p.x, q.y - p.y) or 1.0
                nx, ny = -(q.y - p.y) / L, (q.x - p.x) / L
                for side in (-1, 1):
                    d += put(p.x + nx * 7.5 * side, p.y + ny * 7.5 * side, rng.uniform(1.2, 1.5), 0, 8.0)
                s += 13.0
        print(f"  more trees: {a} deeper in the woods, {b} behind the houses, {c} on campus lawns, {d} along Main Mall "
              f"({n0} mapped or in roadside woods)")

    def graph(self, raw, drivable, P):
        """Junctions and road pieces that aren't in the city's roads.json, joined on to it."""
        core = json.load(open(os.path.join(self.out, "roads.json")))
        s, n, w, e = CORE
        (cx0, cy0), (cx1, cy1) = P.xy(w, s), P.xy(e, n)
        city = box(cx0, cy0, cx1, cy1).buffer(-15)  # what the city's own graph covers

        class Both:
            box = unary_union([P.box, box(cx0 - 1.0, cy0, cx1, cy1)])
            xy, pts = P.xy, P.pts
        new = B.build_road_graph(raw, drivable, Both)
        known = {(q[0], q[2]): i for i, q in enumerate(core["nodes"])}
        first_node, ids = len(core["nodes"]), {}
        nodes, edges = list(core["nodes"]), list(core["edges"])

        def number(i):
            q = new["nodes"][i]
            if (q[0], q[2]) in known:
                return known[(q[0], q[2])]
            if i not in ids:
                ids[i] = len(nodes)
                nodes.append(q)
            return ids[i]
        for ed in new["edges"]:
            f = ed[7]
            if all(city.contains(Point(f[k], -f[k + 2])) for k in range(0, len(f), 3)):
                continue  # the city has it
            edges.append([number(ed[0]), number(ed[1])] + ed[2:])
        self.first = (first_node, len(core["edges"]))
        joins = sum((ed[0] < first_node) != (ed[1] < first_node) for ed in edges[self.first[1]:])
        print(f"  {len(nodes) - first_node} new junctions, {len(edges) - self.first[1]} new road pieces, {joins} of them joined to the city's")
        return {"nodes": nodes, "edges": edges}, self.first[1]

    def save(self, mesh, info, roads, out):
        # No trees in front of the Nest's sign.
        for lm in info["landmarks"]:
            if lm["key"] == "ubc_nest":
                (ax, az), (bx, _y, bz) = lm["view"]["pos"], lm["view"]["aim"]
                d = math.hypot(bx - ax, bz - az)
                nx, nz = (az - bz) / d * 30.0, (bx - ax) / d * 30.0
                fan = Polygon([(ax, az), (bx + nx, bz + nz), (bx - nx, bz - nz)]).buffer(3.0)
                info["trees"] = [t for t in info["trees"] if not fan.contains(Point(t[0], t[1]))]
        for lm in info["landmarks"]:
            if lm["key"] in ARRIVE and "view" in lm:
                on = [[q[0] * a[0] + q[1] * a[1] for q in lm["footprint"]] for a in (ACROSS, DOWN)]
                mid = [(min(v) + max(v)) / 2 for v in on]
                (sx, sz), (tx, tz) = ([[ACROSS[i] * (mid[0] + p[0]) + DOWN[i] * (mid[1] + p[1]) for i in (0, 1)] for p in ARRIVE[lm["key"]]])
                lm["view"].update(pos=[round(sx, 1), round(sz, 1)], heading=round(math.atan2(sx - tx, sz - tz), 4),
                                  aim=[round(tx, 1), lm["view"]["aim"][1], round(tz, 1)])
        # Nothing grows, and no lamp stands, where the game lays things out itself.
        laid = [Polygon([(q[0], q[1]) for q in lm["footprint"]]).buffer(0).buffer(1.0) for lm in info["landmarks"]
                if lm["key"] in ("tbird_court", "rose_garden", "chaucer_hall", "rec_north", "ubc_cs", "dempster", "exchange") or lm["key"].startswith("marine")]
        laid = unary_union(laid)
        for what in ("trees", "lamps"):
            info[what] = [t for t in info[what] if not laid.contains(Point(t[0], t[1])) and not on_loop(t[0], t[1])]
        with open(os.path.join(out, "west_roads.json"), "w") as f:
            json.dump({"after": self.first[0], "nodes": roads["nodes"][self.first[0]:], "edges": roads["edges"][self.first[1]:]},
                      f, separators=(",", ":"))
        B.write_glb(mesh, os.path.join(out, "west.glb"))
        # Lamps with buildings around: where street furniture belongs (tools/make_props.py).
        solid = STRtree([b[0] for b in B.BUILT])
        info["busy_lamps"] = [i for i, l in enumerate(info["lamps"]) if len(solid.query(Point(l[0], -l[1]).buffer(32.0), predicate="intersects")) >= 2]
        with open(os.path.join(out, "west.json"), "w") as f:
            json.dump(info, f, separators=(",", ":"))
        print("done:", len(info["landmarks"]), "landmarks,", len(info["trees"]), "trees,", len(info["lamps"]), "lamps")


if __name__ == "__main__":
    west = West()
    west.out = sys.argv[2]
    B.LANDMARK_BUILDINGS = LANDMARKS
    B.LANDMARK_POINTS = POINTS
    B.LANDMARK_AREAS = AREAS
    B.VIEW_SIZES = VIEWS
    B.VIEW_KEYS = {v["key"] for v in LANDMARKS.values()} | set(POINTS.values()) | set(AREAS.values()) \
        | {k for k, *_ in SIGHTS} | {"ubc_gate", "tbird_court"} - {"dempster", "marine_1", "marine_5", "marine_low", "marine_commons"}
    B.VIEW_CLOSER = {"moa": 0.6, "thunderbird_arena": 0.75, "nitobe_garden": 0.35, "ubc_nest": 0.7}
    B.VIEW_ROADS = B.VIEW_ROADS | {"pedestrian", "service"}
    B.random.seed(1915)
    B.build(sys.argv[1], sys.argv[2], west)
