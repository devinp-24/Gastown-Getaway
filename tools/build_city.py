"""Step 2 of the map import: turn the extracted OpenStreetMap data into game files.

Usage:  python3 tools/build_city.py build/osm_raw.pkl map/

Writes:
  map/vancouver.glb    city geometry in 400 m chunks. Nodes ending in "-col" get
                       collision from Godot's importer.
  map/vancouver.json   trees, landmarks, street names, neighbourhoods, spawn point.

Coordinates: metres, x = east, y = up, z = south (so north is -Z, like the game).
Map data (c) OpenStreetMap contributors, ODbL.
"""
import json
import math
import os
import pickle
import random
import re
import sys
from collections import defaultdict

import mapbox_earcut as earcut
import numpy as np
import pygltflib
from shapely import STRtree
from shapely.geometry import LineString, MultiPolygon, Point, Polygon, box
from shapely.geometry.polygon import orient
from shapely import affinity
from shapely.ops import linemerge, polygonize, unary_union

CHUNK = 400.0
ORIGIN = (49.289, -123.1265)  # lat, lon of game coordinate (0, 0)
FLOOR = 3.2
SEAWALL_DEPTH = 3.5
BRIDGE_SLOPE = 0.085
CLIMB_FOOT = 32.0
CLIMB_LOOK = 150.0    # a street crossed this soon after the foot of a bridge needs a longer climb
CLIMB_MOST = 110.0
HEADROOM = 4.3        # how high a deck should be where it crosses a street
STEEPEST = 1.6        # times BRIDGE_SLOPE, for approaches with no room for a longer climb
CLIMB_FLAT = 10.0     # level road left before the junction
BRIDGE_CAP_WATER = 16.0
BRIDGE_CAP_LAND = 8.0
DECK_THICK = 0.9
DECK_SINK = 0.03      # how far under the street a deck's first edge is...
DECK_EASE = 10.0      # ...and how many metres it takes to come up to DECK_LIFT
DECK_LIFT = 0.04      # keeps bridge decks off the plane of the street they start from
MARK_HEIGHT = 0.05    # lane lines float this far above the asphalt
random.seed(1999)

ROAD_WIDTH = {
    "motorway": 16, "trunk": 16, "primary": 14, "secondary": 12, "tertiary": 10,
    "motorway_link": 7, "trunk_link": 7, "primary_link": 7, "secondary_link": 7,
    "tertiary_link": 7, "residential": 8.5, "unclassified": 8, "living_street": 6,
    "service": 5, "pedestrian": 6, "busway": 7, "track": 4,
}
MAJOR = {"trunk", "primary", "secondary", "motorway"}
# Roads races may route along (tools/make_races.py).
DRIVABLE_FOR_RACES = set(ROAD_WIDTH) - {"track", "pedestrian"}
PATH_TYPES = {"footway", "cycleway", "path", "bridleway"}

# Landmarks: matched by OSM name. "replace" hides the plain extruded building so
# the game can draw its own model there; "material" re-skins the plain one.
LANDMARK_BUILDINGS = {
    "Science World": {"key": "science_world", "replace": True},
    "BC Place": {"key": "bc_place", "replace": True},
    "Rogers Arena": {"key": "arena", "replace": True},
    "Canada Place": {"key": "canada_place", "replace": False, "material": "office_white", "roof": "white"},
    "Harbour Centre": {"key": "harbour_centre", "replace": False, "material": "grid_concrete"},
    "VPL: Central Library": {"key": "library", "replace": False, "material": "arches_sand"},
    "Marine Building": {"key": "marine_building", "replace": False, "material": "office_deco"},
    "Fairmont Hotel Vancouver": {"key": "hotel_vancouver", "replace": False, "material": "office_deco",
                                  "roof": "copper"},
    "Waterfront Station": {"key": "waterfront_station", "replace": False, "material": "brick_heritage"},
    "Vancouver Convention Centre West": {"key": "convention_west", "replace": False,
                                         "material": "curtain_green", "roof": "grass"},
    "Sun Tower": {"key": "sun_tower", "replace": False, "material": "brick_heritage", "roof": "copper"},
    "Vancouver House": {"key": "vancouver_house", "replace": True},
}
LANDMARK_POINTS = {
    "Gastown Steam Clock": "steam_clock",
    "Captain John Deighton (Gassy Jack)": "gassy_jack",
    "Digital Orca": "digital_orca",
    "2010 Olympic Cauldron": "olympic_cauldron",
    "Inukshuk": "inukshuk",
    "Brockton Point Lighthouse": "lighthouse",
    "Nine O'Clock Gun": "nine_oclock_gun",
    "Vancouver Art Gallery": "art_gallery",
}
LANDMARK_AREAS = {
    "Brockton Point Totem Poles": "totems",
    "Chinatown Millennium Gate": "millennium_gate",
}
HERITAGE_PLACES = ("Gastown", "Chinatown", "Japantown", "Downtown Eastside")
STOREFRONT_HEIGHT = 4.5
# Streets lined with shops: buildings fronting them get a ground floor of shopfronts.
SHOP_STREETS = {
    "Granville Street", "Robson Street", "Davie Street", "Denman Street", "Water Street",
    "West Hastings Street", "East Hastings Street", "West Pender Street", "East Pender Street",
    "Main Street", "West Cordova Street", "Carrall Street", "Hamilton Street", "Mainland Street",
    "Burrard Street", "Seymour Street", "Howe Street", "Hornby Street", "Thurlow Street",
    "West Broadway", "West 4th Avenue", "Johnston Street", "Cambie Street", "Richards Street",
    "Abbott Street", "Bute Street", "Jervis Street", "Nelson Street", "Smithe Street",
    "West Georgia Street", "Alberni Street", "Keefer Street", "Columbia Street",
}
# Granville Street's entertainment strip runs from Davie (south) to Robson (north).
GRANVILLE_STRIP = (49.2768, 49.2832)
# Famous venues on and around the strip: OSM name -> (style, sign text).
# Sign names are affectionate parodies, GTA-style, so the game stays free to share.
VENUES = {
    "The Roxy Cabaret": ("marquee", "THE ROXIE"),
    "Commodore": ("blade", "ADMIRAL"),
    "Orpheum": ("blade_tall", "ORPHEON"),
    "Vogue Theatre": ("blade_tall", "ROGUE"),
    "Celebrities": ("marquee", "CELEBS"),
    "Studio Lounge & Nightclub": ("blade", "STUDIO"),
    "Club Mumbai": ("blade", "CLUB"),
    "Scotiabank Theatre Vancouver": ("marquee", "CINEMA 9"),
}
SENAKW = (-123.1430, 49.2738)


# --- projection ---------------------------------------------------------------

class Proj:
    def __init__(self, bbox):
        s, n, w, e = bbox
        # Fixed origin (not the box centre), so widening the map never moves anything.
        self.lat0, self.lon0 = ORIGIN
        self.kx = 111320.0 * math.cos(math.radians(self.lat0))
        self.ky = 110574.0
        x0, y0 = self.xy(w, s)
        x1, y1 = self.xy(e, n)
        self.box = box(x0, y0, x1, y1)

    def xy(self, lon, lat):
        return ((lon - self.lon0) * self.kx, (lat - self.lat0) * self.ky)

    def pts(self, coords):
        return [self.xy(lon, lat) for lon, lat in coords]


def g3(x, y, h=0.0):
    """2D map point (x east, y north) + height -> game (x, y up, z south)."""
    return (x, h, -y)


# --- mesh accumulation ----------------------------------------------------------

class Mesh:
    """Triangles grouped by chunk, layer and material."""

    def __init__(self):
        self.data = defaultdict(lambda: {"p": [], "n": [], "u": []})

    def chunk_of(self, x, y):
        return (int(math.floor(x / CHUNK)), int(math.floor(-y / CHUNK)))

    def tri(self, layer, mat, a, b, c, n, uv=None, chunk=None):
        """a, b, c are game-space points, counter-clockwise seen from the front."""
        if chunk is None:
            cx = (a[0] + b[0] + c[0]) / 3
            cz = (a[2] + b[2] + c[2]) / 3
            chunk = (int(math.floor(cx / CHUNK)), int(math.floor(cz / CHUNK)))
        d = self.data[(chunk, layer, mat)]
        d["p"].extend((a, b, c))
        d["n"].extend((n, n, n))
        d["u"].extend(uv if uv else ((a[0], a[2]), (b[0], b[2]), (c[0], c[2])))

    def quad(self, layer, mat, a, b, c, d, n, uv=None, chunk=None):
        u = uv or ((a[0], a[2]), (b[0], b[2]), (c[0], c[2]), (d[0], d[2]))
        self.tri(layer, mat, a, b, c, n, (u[0], u[1], u[2]), chunk)
        self.tri(layer, mat, a, c, d, n, (u[0], u[2], u[3]), chunk)


def quad_auto(mesh, layer, mat, a, b, c, d, n, uv=None, chunk=None):
    """Quad that faces along n, whatever order the corners were given in."""
    ab = np.subtract(b, a)
    ac = np.subtract(c, a)
    if np.dot(np.cross(ab, ac), n) < 0:
        a, b, c, d = d, c, b, a
        if uv:
            uv = (uv[3], uv[2], uv[1], uv[0])
    mesh.quad(layer, mat, a, b, c, d, n, uv, chunk)


def flat_polygon(mesh, layer, mat, poly, h=0.0, chunk=None):
    """Triangulate a shapely Polygon (holes allowed) into an upward-facing surface.
    `h` is its height, or a function of (x, y) for one that slopes."""
    if poly.is_empty or poly.area < 0.05:
        return
    poly = orient(poly, 1.0)
    rings = [np.asarray(poly.exterior.coords)[:-1]]
    rings += [np.asarray(r.coords)[:-1] for r in poly.interiors]
    verts = np.concatenate(rings).astype(np.float64)
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    idx = earcut.triangulate_float64(verts, ends)
    for i in range(0, len(idx), 3):
        p = [verts[idx[i + k]] for k in range(3)]
        area = (p[1][0] - p[0][0]) * (p[2][1] - p[0][1]) - (p[2][0] - p[0][0]) * (p[1][1] - p[0][1])
        if abs(area) < 1e-6:
            continue
        if area < 0:
            p[1], p[2] = p[2], p[1]
        a, b, c = (g3(q[0], q[1], h(q[0], q[1]) if callable(h) else h) for q in p)
        mesh.tri(layer, mat, a, b, c, (0.0, 1.0, 0.0), chunk=chunk)


def polygons(geom):
    if geom.is_empty:
        return []
    if isinstance(geom, Polygon):
        return [geom]
    if isinstance(geom, MultiPolygon):
        return list(geom.geoms)
    return [g for g in getattr(geom, "geoms", []) if isinstance(g, Polygon)]


def walls(mesh, layer, mat, ring, base, top, chunk=None, outward_right=True):
    """Vertical walls along a ring whose solid side is on the left of travel."""
    pts = list(ring.coords)
    for i in range(len(pts) - 1):
        (x0, y0), (x1, y1) = pts[i][:2], pts[i + 1][:2]
        dx, dy = x1 - x0, y1 - y0
        L = math.hypot(dx, dy)
        if L < 0.05:
            continue
        nx, ny = dy / L, -dx / L  # right-hand side = outside
        n = (nx, 0.0, -ny)
        a0, b0 = g3(x0, y0, base), g3(x1, y1, base)
        b1, a1 = g3(x1, y1, top), g3(x0, y0, top)
        u0 = (x0 * -ny + y0 * nx)  # distance along the wall, in metres
        uv = ((u0, -base), (u0 + L, -base), (u0 + L, -top), (u0, -top))
        mesh.quad(layer, mat, a0, b0, b1, a1, n, uv, chunk)


# --- build steps ------------------------------------------------------------------

def parse_float(s):
    if s is None:
        return None
    m = re.match(r"\s*([0-9.]+)", str(s))
    return float(m.group(1)) if m else None


def road_width(tags):
    hw = tags.get("highway")
    w = ROAD_WIDTH.get(hw, 6)
    lanes = parse_float(tags.get("lanes"))
    if lanes:
        w = max(w * 0.7, lanes * 3.4 + 1.0)
    return w


def build_land(raw, P):
    lines = []
    for coords in raw["coast"]:
        ls = LineString(P.pts(coords))
        clipped = ls.intersection(P.box)
        if clipped.is_empty:
            continue
        lines.append(clipped)
    merged = unary_union(lines + [P.box.boundary])
    faces = list(polygonize(merged))
    # Coastline segments, to tell which side of each face is land (OSM: land on the left).
    segs = []
    for coords in raw["coast"]:
        pts = P.pts(coords)
        segs.extend(zip(pts[:-1], pts[1:]))
    segs = np.array(segs)  # (n, 2, 2)
    land = []
    for f in faces:
        rp = f.representative_point()
        p = np.array([rp.x, rp.y])
        a, b = segs[:, 0], segs[:, 1]
        ab = b - a
        t = np.clip(((p - a) * ab).sum(1) / np.maximum((ab * ab).sum(1), 1e-9), 0, 1)
        proj = a + ab * t[:, None]
        d = np.hypot(*(proj - p).T)
        i = int(np.argmin(d))
        cross = ab[i, 0] * (p[1] - a[i, 1]) - ab[i, 1] * (p[0] - a[i, 0])
        if cross > 0:
            land.append(f)
    land = unary_union(land)
    water = [Polygon(P.pts(o), [P.pts(h) for h in holes])
             for ar in raw["areas"] if ar["kind"] == "water" for o, holes in ar["polys"]]
    water = unary_union([w.buffer(0) for w in water if len(w.exterior.coords) > 3])
    land = land.difference(water).buffer(0)
    return land


def area_union(raw, P, kind):
    polys = []
    for ar in raw["areas"]:
        if ar["kind"] != kind:
            continue
        for o, holes in ar["polys"]:
            if len(o) < 4:
                continue
            p = Polygon(P.pts(o), [P.pts(h) for h in holes if len(h) >= 4]).buffer(0)
            polys.append(p)
    return unary_union(polys) if polys else Polygon()


def build(raw_path, out_dir, west=None):
    """`west`: the hooks of tools/build_west.py, which builds the west side (UBC) with all
    this as a second map piece. None: the city itself."""
    raw = pickle.load(open(raw_path, "rb"))
    P = Proj(raw["bbox"])
    if west:
        raw = west.trim(raw, P)
    mesh = Mesh()
    info = {"landmarks": [], "streets": [], "places": [], "trees": []}
    bx0, by0, bx1, by1 = P.box.bounds
    info["bounds"] = [bx0, -by1, bx1, -by0]  # game x0, z0, x1, z1

    print("land and water...")
    land = build_land(raw, P)

    print("roads...")
    drivable, bridges, paths = [], [], []
    for h in raw["highways"]:
        t = h["tags"]
        hw = t.get("highway")
        layer = t.get("layer", "0")
        try:
            layer = int(float(layer))
        except ValueError:
            layer = 0
        if layer < 0 or t.get("tunnel") == "yes":
            continue
        if hw in PATH_TYPES:
            if t.get("bridge"):
                continue
            paths.append(h)
        elif t.get("bridge") and t.get("bridge") != "no" and layer >= 1:
            bridges.append(h)
        else:
            drivable.append(h)
    drivable, bridges = climb_sooner(drivable, bridges, P)
    road_polys = [LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2, quad_segs=3)
                  for h in drivable if len(h["coords"]) >= 2]
    R = unary_union(road_polys).intersection(land).buffer(0)
    # Gastown's Water Street is paved with red brick cobbles.
    cobble = unary_union([LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2, quad_segs=3)
                          for h in drivable if h["tags"].get("name") == "Water Street"
                          and len(h["coords"]) >= 2]).intersection(R).buffer(0)
    R = R.difference(cobble).buffer(0)
    path_polys = []
    for h in paths:
        if len(h["coords"]) < 2:
            continue
        name = h["tags"].get("name", "")
        w = 4.0 if "seawall" in name.lower() else 2.6
        path_polys.append(LineString(P.pts(h["coords"])).buffer(w / 2, quad_segs=2))
    PTH = unary_union(path_polys).intersection(land).difference(R).difference(cobble).buffer(0)

    print("surfaces...")
    beach = area_union(raw, P, "beach").intersection(land).difference(R).difference(cobble).difference(PTH).buffer(0)
    wood = area_union(raw, P, "wood").intersection(land).difference(R).difference(cobble).difference(PTH)
    wood = wood.difference(beach).buffer(0)
    green = area_union(raw, P, "green").intersection(land).difference(R).difference(cobble).difference(PTH)
    green = green.difference(beach).difference(wood).buffer(0)
    base = land.difference(R).difference(cobble).difference(PTH).difference(beach).difference(wood).difference(green).buffer(0)
    # Every spot of ground must be drawn exactly once: overlapping surfaces flicker.
    parts_area = sum(g.area for g in (R, cobble, PTH, beach, wood, green, base))
    overlap = parts_area - land.area
    print(f"  ground surfaces: {parts_area:.0f} m2 for {land.area:.0f} m2 of land (overlap {overlap:.1f} m2)")
    assert abs(overlap) < 50.0, "ground surfaces overlap - this would flicker"
    lawn = west.lawn(base) if west else Polygon()
    if west:
        base = base.difference(lawn).buffer(0)

    def chunked_flat(geom, mat):
        # Split big polygons on the chunk grid so frustum culling works.
        for poly in polygons(geom):
            x0, y0, x1, y1 = poly.bounds
            if x1 - x0 <= CHUNK and y1 - y0 <= CHUNK:
                flat_polygon(mesh, "ground", mat, poly)
                continue
            for cx in range(int(math.floor(x0 / CHUNK)), int(math.floor(x1 / CHUNK)) + 1):
                for cy in range(int(math.floor(y0 / CHUNK)), int(math.floor(y1 / CHUNK)) + 1):
                    cell = box(cx * CHUNK, cy * CHUNK, (cx + 1) * CHUNK, (cy + 1) * CHUNK)
                    for piece in polygons(poly.intersection(cell)):
                        flat_polygon(mesh, "ground", mat, piece)

    print("ground collision...")
    # One continuous collision surface for all land: separate pieces leave seams
    # that kick the car into the air. Split into cells only to keep triangles small.
    for poly in polygons(land):
        x0, y0, x1, y1 = poly.bounds
        for cx in range(int(math.floor(x0 / CHUNK)), int(math.floor(x1 / CHUNK)) + 1):
            for cy in range(int(math.floor(y0 / CHUNK)), int(math.floor(y1 / CHUNK)) + 1):
                cell = box(cx * CHUNK, cy * CHUNK, (cx + 1) * CHUNK, (cy + 1) * CHUNK)
                for piece in polygons(poly.intersection(cell)):
                    flat_polygon(mesh, "world", "collision", piece.simplify(0.05), 0.0, chunk=(0, 0))

    for geom, mat in ((R, "asphalt"), (cobble, "cobble"), (PTH, "path"), (beach, "sand"), (wood, "forest"),
                      (green, "grass"), (base, "pavement"), (lawn, "grass")):
        chunked_flat(geom, mat)
    if west:
        west.floor(mesh, land)

    print("seawall...")
    edge = P.box.exterior.buffer(0.5)
    for poly in polygons(land):
        poly = orient(poly, 1.0)
        for ring in [poly.exterior] + list(poly.interiors):
            seg = ring.difference(edge)
            for part in getattr(seg, "geoms", [seg]):
                if part.is_empty or part.geom_type != "LineString":
                    continue
                walls(mesh, "ground", "seawall", part, -SEAWALL_DEPTH, 0.0)

    print("bridges...")
    build_bridges(mesh, P, bridges, drivable, land, R, info)

    print("buildings...")
    places = [(n, k, *P.xy(lon, lat)) for n, k, lon, lat in raw["places"]]
    heritage_pts = [(x, y) for n, k, x, y in places if n in HERITAGE_PLACES]
    shop_zone = unary_union([LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2 + 9.0)
                             for h in drivable if h["tags"].get("name") in SHOP_STREETS
                             and len(h["coords"]) >= 2]).buffer(0)
    set_street_room(drivable + [h for h in bridges if h["tags"].get("climb")], P)
    build_buildings(mesh, P, raw, land, heritage_pts, info, shop_zone)
    print(f"  {len(CUT_BACK)} buildings cut back from a street ({sum(CUT_BACK):.0f} m2)")
    if not west:
        fit_arena(info)
        build_strip(P, raw, drivable, info)
    build_lamps(P, drivable, land, info, R)

    print("landmarks, trees, names...")
    for t, lon, lat in raw["pois"]:
        name = t.get("name")
        if name in LANDMARK_POINTS:
            x, y = P.xy(lon, lat)
            info["landmarks"].append({"key": LANDMARK_POINTS[name], "name": name, "pos": [x, -y]})
    for ar in raw["areas"]:
        name = ar["tags"].get("name")
        if name in LANDMARK_AREAS:
            poly = Polygon(P.pts(ar["polys"][0][0])).buffer(0)
            c = poly.centroid
            info["landmarks"].append({"key": LANDMARK_AREAS[name], "name": name, "pos": [c.x, -c.y],
                                      "footprint": [[x, -y] for x, y in orient(poly, 1.0).exterior.coords]})
    for n, k, x, y in places:
        if P.box.contains(Point(x, y)):
            info["places"].append({"name": n, "kind": k, "pos": [x, -y]})
    sx, sy = P.xy(*SENAKW)
    if west:
        west.places(info)
    else:
        info["places"].append({"name": "Senakw", "kind": "park", "pos": [sx, -sy], "radius": 170.0})
    # Parks and beaches you'd call by name, with how far their name reaches.
    for ar in raw["areas"]:
        name = ar["tags"].get("name")
        if name in ("Stanley Park", "English Bay Beach", "Vanier Park", "David Lam Park"):
            poly = Polygon(P.pts(ar["polys"][0][0])).buffer(0)
            c = poly.representative_point()
            r = math.sqrt(poly.area / math.pi)
            label = "English Bay" if name == "English Bay Beach" else name
            info["places"].append({"name": label, "kind": "park", "pos": [c.x, -c.y], "radius": max(r, 150)})

    # Direction of the nearest street, so gates and statues can line up with it.
    road_lines = [LineString(P.pts(h["coords"])) for h in drivable if len(h["coords"]) >= 2]
    road_tree = STRtree(road_lines)
    for lm in info["landmarks"]:
        x, y = lm["pos"][0], -lm["pos"][1]
        pt = Point(x, y)
        line = road_lines[road_tree.nearest(pt)]
        d = line.project(pt)
        a, b = line.interpolate(max(0.0, d - 3)), line.interpolate(min(line.length, d + 3))
        L = math.hypot(b.x - a.x, b.y - a.y) or 1.0
        lm["road_dir"] = [(b.x - a.x) / L, -(b.y - a.y) / L]

    build_trees(P, raw, land, R, west.near_woods(wood) if west else wood, info, green)
    if west:
        west.more_trees(info, land, R, wood, green, drivable)
    for h in drivable + bridges:
        name = h["tags"].get("name")
        if not name:
            continue
        ls = LineString(P.pts(h["coords"])).simplify(2.0)
        for part in west.here(ls) if west else [ls]:
            info["streets"].append({"name": name, "pts": [[round(x, 1), round(-y, 1)] for x, y in part.coords]})
    if not west:
        info["spawn"] = spawn_point(P, raw, drivable)
        info["landmarks"].append({"key": "rainbow_crosswalk", "name": "Davie & Bute",
                                  **rainbow_crosswalk(P, drivable)})

    print("map viewpoints...")
    compute_views(info, drivable, P)
    print("traffic road network...")
    roads, first = west.graph(raw, drivable, P) if west else (build_road_graph(raw, drivable, P), 0)
    clear_lamps_off_roads(info, roads)
    clear_trees_off_roads(info, roads)
    print("markings...")
    build_markings(mesh, roads, first)

    os.makedirs(out_dir, exist_ok=True)
    if west:
        west.save(mesh, info, roads, out_dir)
        return
    with open(os.path.join(out_dir, "roads.json"), "w") as f:
        json.dump(roads, f, separators=(",", ":"))
    write_glb(mesh, os.path.join(out_dir, "vancouver.glb"))
    with open(os.path.join(out_dir, "vancouver.json"), "w") as f:
        json.dump(info, f, separators=(",", ":"))
    print("done:", len(info["landmarks"]), "landmarks,", len(info["trees"]), "trees,",
          len(info["streets"]), "streets")


def dashed(mesh, line, mat, dash=3.0, gap=6.0):
    for part in getattr(line, "geoms", [line]):
        if part.is_empty:
            continue
        d = gap * 0.5
        L = part.length
        while d + dash < L:
            seg = LineString([part.interpolate(d), part.interpolate(d + dash)])
            strip(mesh, seg, mat, 0.15)
            d += dash + gap


def solid(mesh, line, mat):
    for part in getattr(line, "geoms", [line]):
        if not part.is_empty:
            strip(mesh, part, mat, 0.12)


def strip(mesh, line, mat, width, h=MARK_HEIGHT):
    pts = list(line.coords)
    for (x0, y0), (x1, y1) in zip(pts[:-1], pts[1:]):
        dx, dy = x1 - x0, y1 - y0
        L = math.hypot(dx, dy)
        if L < 0.01:
            continue
        nx, ny = -dy / L * width / 2, dx / L * width / 2  # left normal
        a = g3(x0 - nx, y0 - ny, h)
        b = g3(x1 - nx, y1 - ny, h)
        c = g3(x1 + nx, y1 + ny, h)
        d = g3(x0 + nx, y0 + ny, h)
        mesh.quad("marks", mat, a, b, c, d, (0.0, 1.0, 0.0))


# --- traffic road network ------------------------------------------------------------

# Roads traffic drives on (no service lanes, parking aisles, tracks or paths).
TRAFFIC_ROADS = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
                 "residential", "living_street", "motorway_link", "trunk_link", "primary_link",
                 "secondary_link", "tertiary_link"}


def _lanes(tags, oneway):
    """Lanes (forward, backward) along the way's node order."""
    def num(v):
        try:
            return max(1, min(3, int(float(str(v).split(";")[0]))))
        except (TypeError, ValueError):
            return None
    total = num(tags.get("lanes"))
    fwd, bwd = num(tags.get("lanes:forward")), num(tags.get("lanes:backward"))
    if oneway:
        n = total or (2 if tags.get("highway") in MAJOR else 1)
        return (n, 0) if oneway > 0 else (0, n)
    if fwd and bwd:
        return fwd, bwd
    if total and total >= 4:
        return min(3, total // 2), min(3, total - total // 2)
    return 1, 1


def add_headroom(edges):
    """Appends to each edge the metres of headroom under the lowest deck over it (99 if
    none), so tall traffic can keep off. Returns how many have less than a bus needs."""
    segs, own = [], []
    for i, e in enumerate(edges):
        q = _polyline(e)
        for a, b in zip(q[:-1], q[1:]):
            segs.append(LineString([(a[0], a[2]), (b[0], b[2])]))
            own.append((i, a, b, e[6]))
    tree = STRtree(segs)
    room = [99.0] * len(edges)
    for k, (i, a, b, _) in enumerate(own):
        for t in range(int(segs[k].length // 2) + 1):
            u = min(t * 2.0 / max(segs[k].length, 1e-6), 1.0)
            c, y = segs[k].interpolate(u, normalized=True), a[1] + (b[1] - a[1]) * u
            for j in tree.query(c.buffer(10.0)):
                o, oa, ob, w = own[j]
                if o == i or segs[j].distance(c) > w / 2 + 1.0:
                    continue
                v = segs[j].project(c) / max(segs[j].length, 1e-6)
                over = oa[1] + (ob[1] - oa[1]) * v - y
                joined = {edges[i][0], edges[i][1]} & {edges[o][0], edges[o][1]}
                if over > (1.0 if not joined else 2.0):
                    room[i] = min(room[i], over - DECK_THICK)
    for e, m in zip(edges, room):
        e.append(round(max(m, 0.0), 1))
    return sum(m < 3.4 for m in room)


def build_road_graph(raw, drivable, P):
    """The network traffic drives on, for the game (map/roads.json):
    nodes: [x, y, z, flags] at junctions and road ends (flags: 1 traffic lights, 2 stop)
    edges: [from, to, type, oneway (1 / -1 / 0), lanes forward, lanes back, width,
            flat list of x, y, z points from `from` to `to`]
    Bridges use their smoothed deck heights; everything else is at ground level."""
    box = P.box.buffer(-15)
    bpos, bheight = BRIDGE_DATA.get("pos", {}), BRIDGE_DATA.get("height", {})
    ways = []
    for h in drivable:
        if h["tags"].get("highway") in TRAFFIC_ROADS and h["tags"].get("covered", "no") == "no":
            ways.append((h, [P.xy(*c) for c in h["coords"]], [0.0] * len(h["nodes"]), h["nodes"]))
    for h in BRIDGE_DATA.get("ways", []):
        if h["tags"].get("highway") in TRAFFIC_ROADS:
            ids = h["nodes"]
            ways.append((h, [bpos[n] for n in ids], [bheight.get(n, 0.0) for n in ids], ids))
    # A ground node shared with a bridge takes the bridge's height there.
    use = defaultdict(int)
    ends = set()
    for h, pts, hs, ids in ways:
        for n in ids:
            use[n] += 1
        ends.add(ids[0])
        ends.add(ids[-1])
    signals = raw.get("signals", {})
    node_index, nodes = {}, []
    # Pieces split only where roads meet or end. (Not at signal-tagged nodes: OSM often
    # tags those a few metres before the junction, which left tiny stub pieces with no
    # room for a stop line. Signals are attached to the nearest junction below.)
    junction = lambda n: use[n] > 1 or n in ends

    def node_of(n, xy, y):
        if n not in node_index:
            node_index[n] = len(nodes)
            nodes.append([round(xy[0], 1), round(y, 2), round(-xy[1], 1), 0])
        return node_index[n]

    edges = []
    for h, pts, hs, ids in ways:
        t = h["tags"]
        ow = t.get("oneway", "no")
        oneway = 1 if ow in ("yes", "1", "true") or t.get("junction") == "roundabout" \
            or t.get("highway") in ("motorway", "motorway_link") else (-1 if ow == "-1" else 0)
        lf, lb = _lanes(t, oneway)
        w = road_width(t)
        start = 0
        for k in range(1, len(ids)):
            if k < len(ids) - 1 and not junction(ids[k]):
                continue
            seg = list(range(start, k + 1))
            start = k
            if any(not box.contains(Point(pts[i])) for i in seg):
                continue
            flat = []
            for i in seg:
                y = hs[i] if hs[i] > 0 else bheight.get(ids[i], 0.0)
                flat += [round(pts[i][0], 1), round(y, 2), round(-pts[i][1], 1)]
            if len(seg) < 2 or math.dist(pts[seg[0]], pts[seg[-1]]) < 0.5 and len(seg) == 2:
                continue
            a = node_of(ids[seg[0]], pts[seg[0]], flat[1])
            b = node_of(ids[seg[-1]], pts[seg[-1]], flat[-2])
            if a == b:
                continue
            edges.append([a, b, t.get("highway"), oneway, lf, lb, round(w, 1), flat])
    # Traffic lights: on the junction node itself, or on a node just before it (common on
    # wide roads): then the nearest junction within 30 m gets them.
    by_id = {}
    for h in raw["highways"]:
        for n, c in zip(h["nodes"], h["coords"]):
            if n in signals:
                by_id[n] = P.xy(*c)
    # Only real junctions (3+ road pieces) get lights or stop signs: a signal tagged on a
    # plain join or just before a junction goes to the nearest junction within 30 m.
    degree = defaultdict(int)
    for e in edges:
        degree[e[0]] += 1
        degree[e[1]] += 1
    # Ground level only: a signal must never land on a junction up on a bridge deck.
    real = [i for i in range(len(nodes)) if degree[i] >= 3 and nodes[i][1] < 0.5]
    jtree = STRtree([Point(nodes[i][0], -nodes[i][2]) for i in real]) if real else None
    for n, kind in signals.items():
        flag = 1 if kind == "traffic_signals" else 2
        if n in node_index and degree[node_index[n]] >= 3 and nodes[node_index[n]][1] < 0.5:
            nodes[node_index[n]][3] |= flag
            continue
        xy = by_id.get(n)
        if xy is None and n in node_index:
            xy = (nodes[node_index[n]][0], -nodes[node_index[n]][2])
        if xy is not None and jtree is not None:
            p = Point(xy)
            j = real[jtree.nearest(p)]
            if Point(nodes[j][0], -nodes[j][2]).distance(p) < 30.0:
                nodes[j][3] |= flag
    low = add_headroom(edges)
    print(f"  {low} road pieces too low for a bus (under a deck)")
    lit = sum(1 for n in nodes if n[3] & 1)
    print(f"  {len(nodes)} junctions ({lit} with traffic lights), {len(edges)} road pieces")
    return {"nodes": nodes, "edges": edges}


# --- lane markings ---------------------------------------------------------------------
# Painted from the traffic road graph with the same lane maths as scripts/traffic/road_net.gd
# (lane_offset, node_trim), so traffic drives exactly between the lines.
MARKED_ROADS = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
                "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"}
DOUBLE_YELLOW = {"motorway", "trunk", "primary", "secondary"}
STOP_LINE_BACK = 4.0           # stop line this far before the end of the lanes (game: STOP_BACK)
CROSSWALK = (3.5, 0.5)         # zebra between these distances before the end of the lanes
DASH, GAP = 3.0, 6.0


def node_trims(roads):
    """Same as RoadNet.node_trim: lanes end this far from a junction (3+ pieces)."""
    touching = defaultdict(list)
    for e in roads["edges"]:
        touching[e[0]].append(e[6])
        touching[e[1]].append(e[6])
    return {n: (max(ws) / 2 + 2.0 if len(ws) >= 3 else 0.0) for n, ws in touching.items()}, touching


def _polyline(e):
    f = e[7]
    return [(f[i], f[i + 1], f[i + 2]) for i in range(0, len(f), 3)]


def _offset_line(pts, off):
    """Points `off` metres to the right of travel (game coords: right = (-tz, tx))."""
    out = []
    n = len(pts)
    for i in range(n):
        normals = []
        for a, b in ((i - 1, i), (i, i + 1)):
            if 0 <= a and b < n:
                tx, tz = pts[b][0] - pts[a][0], pts[b][2] - pts[a][2]
                L = math.hypot(tx, tz)
                if L > 1e-3:
                    normals.append((-tz / L, tx / L))
        if not normals:
            out.append(pts[i])
            continue
        mx, mz = sum(v[0] for v in normals), sum(v[1] for v in normals)
        L = math.hypot(mx, mz) or 1.0
        mx, mz = mx / L, mz / L
        k = 1.0 / max(0.5, mx * normals[0][0] + mz * normals[0][1])
        out.append((pts[i][0] + mx * off * k, pts[i][1], pts[i][2] + mz * off * k))
    return out


def _cut(pts, s0, s1):
    """The part of a polyline between distances s0 and s1 from its start."""
    out, run = [], 0.0
    for a, b in zip(pts[:-1], pts[1:]):
        L = math.dist((a[0], a[2]), (b[0], b[2]))
        if L < 1e-6:
            continue
        lo, hi = max(s0, run), min(s1, run + L)
        if hi > lo:
            t0, t1 = (lo - run) / L, (hi - run) / L
            p0 = tuple(a[k] + (b[k] - a[k]) * t0 for k in range(3))
            p1 = tuple(a[k] + (b[k] - a[k]) * t1 for k in range(3))
            if not out:
                out.append(p0)
            out.append(p1)
        run += L
    return out


def _length(pts):
    return sum(math.dist((a[0], a[2]), (b[0], b[2])) for a, b in zip(pts[:-1], pts[1:]))


def _paint(mesh, pts, mat, width):
    """A flat strip along a (3D) polyline, just above the road."""
    for a, b in zip(pts[:-1], pts[1:]):
        tx, tz = b[0] - a[0], b[2] - a[2]
        L = math.hypot(tx, tz)
        if L < 0.02:
            continue
        rx, rz = -tz / L * width / 2, tx / L * width / 2
        ya, yb = a[1] + MARK_HEIGHT, b[1] + MARK_HEIGHT
        quad_auto(mesh, "marks", mat, (a[0] - rx, ya, a[2] - rz), (b[0] - rx, yb, b[2] - rz),
                  (b[0] + rx, yb, b[2] + rz), (a[0] + rx, ya, a[2] + rz), (0.0, 1.0, 0.0))


def _dashes(mesh, pts, mat, width, phase=0.0):
    L = _length(pts)
    d = GAP * 0.5 + phase
    while d + DASH < L:
        _paint(mesh, _cut(pts, d, d + DASH), mat, width)
        d += DASH + GAP


def build_markings(mesh, roads, first=0):
    nodes, edges = roads["nodes"], roads["edges"]
    trims, touching = node_trims(roads)
    lines = stops = zebras = 0
    for e in edges[first:]:
        a, b, hw, oneway, nf, nb, w = e[:7]
        pts = _polyline(e)
        L = _length(pts)
        s0, s1 = trims.get(a, 0.0), L - trims.get(b, 0.0)
        if s1 - s0 < 2.0:
            continue
        on_bridge = max(p[1] for p in pts) > 1.0
        marked = hw in MARKED_ROADS or nb + nf >= 3 or (on_bridge and hw not in ("service", "pedestrian"))
        lw = w / max(nf + nb, 1)
        body = _cut(pts, s0, s1)
        if marked and len(body) >= 2:
            # Centre: where the two directions meet (forward-right coordinates).
            if nf and nb:
                d = -w / 2 + nb * lw
                if hw in DOUBLE_YELLOW or on_bridge:
                    for o in (-0.13, 0.13):
                        _paint(mesh, _offset_line(body, d + o), "line_yellow", 0.12)
                else:
                    _dashes(mesh, _offset_line(body, d), "line_yellow", 0.13)
                lines += 1
            # Between lanes going the same way.
            for k in range(1, nf):
                _dashes(mesh, _offset_line(body, -w / 2 + nb * lw + k * lw), "line_white", 0.13)
                lines += 1
            for k in range(1, nb):
                _dashes(mesh, _offset_line(body, -w / 2 + k * lw), "line_white", 0.13)
                lines += 1
            if on_bridge:
                for o in (-w / 2 + 0.35, w / 2 - 0.35):
                    _paint(mesh, _offset_line(body, o), "line_white", 0.15)
        # Stop lines (lights and stop signs) and crosswalks (lights), per approach.
        for dirn, end in ((1, b), (-1, a)):
            n_my = nf if dirn > 0 else nb
            if n_my == 0 or not (nodes[end][3] & 3) or len(touching[end]) < 3:
                continue
            along = pts if dirn > 0 else list(reversed(pts))
            span_end = L - trims.get(end, 0.0)
            start_trim = trims.get(a if dirn > 0 else b, 0.0)
            if span_end - start_trim < STOP_LINE_BACK + 6.0:
                continue
            # In this direction's right-hand coordinates my lanes are on the right.
            n_other = nb if dirn > 0 else nf
            inner = -w / 2 + n_other * lw
            sl = _cut(along, span_end - STOP_LINE_BACK - 0.25, span_end - STOP_LINE_BACK + 0.25)
            if len(sl) >= 2:
                mid = sl[0]
                tx, tz = sl[-1][0] - sl[0][0], sl[-1][2] - sl[0][2]
                T = math.hypot(tx, tz) or 1.0
                tx, tz = tx / T, tz / T
                rx, rz = -tz, tx
                y = mid[1] + MARK_HEIGHT
                p0 = (mid[0] + rx * inner, y, mid[2] + rz * inner)
                p1 = (mid[0] + rx * (w / 2 - 0.3), y, mid[2] + rz * (w / 2 - 0.3))
                quad_auto(mesh, "marks", "line_white", p0, p1,
                          (p1[0] + tx * 0.45, y, p1[2] + tz * 0.45), (p0[0] + tx * 0.45, y, p0[2] + tz * 0.45),
                          (0.0, 1.0, 0.0))
                stops += 1
            if nodes[end][3] & 1:
                cw = _cut(along, span_end - CROSSWALK[0], span_end - CROSSWALK[1])
                if len(cw) >= 2:
                    c0, c1 = cw[0], cw[-1]
                    tx, tz = c1[0] - c0[0], c1[2] - c0[2]
                    T = math.hypot(tx, tz) or 1.0
                    rx, rz = -tz / T, tx / T
                    o = -w / 2 + 0.6
                    while o + 0.6 <= w / 2 - 0.4:
                        y0, y1 = c0[1] + MARK_HEIGHT, c1[1] + MARK_HEIGHT
                        quad_auto(mesh, "marks", "line_white",
                                  (c0[0] + rx * o, y0, c0[2] + rz * o), (c1[0] + rx * o, y1, c1[2] + rz * o),
                                  (c1[0] + rx * (o + 0.6), y1, c1[2] + rz * (o + 0.6)),
                                  (c0[0] + rx * (o + 0.6), y0, c0[2] + rz * (o + 0.6)), (0.0, 1.0, 0.0))
                        o += 1.2
                    zebras += 1
    print(f"  {lines} lane lines, {stops} stop lines, {zebras} crosswalks")


# --- map viewpoints ----------------------------------------------------------------

# Landmarks you can travel to from the city map (scripts/vancouver.gd map_points), with
# a size for the ones that are only a point in the data: (height, radius) in metres.
VIEW_SIZES = {
    "steam_clock": (5.5, 2), "gassy_jack": (4, 2), "digital_orca": (8, 5), "olympic_cauldron": (10, 6),
    "inukshuk": (7, 3), "lighthouse": (12, 4), "nine_oclock_gun": (3, 3), "totems": (10, 12),
    "rainbow_crosswalk": (1.0, 8), "strip_banner": (9, 12), "millennium_gate": (12, 8),
    "art_gallery": (22, 45), "burrard_tower": (31, 10),
}
VIEW_KEYS = {"steam_clock", "gassy_jack", "canada_place", "harbour_centre", "waterfront_station",
             "digital_orca", "olympic_cauldron", "science_world", "bc_place", "arena", "library",
             "vancouver_house", "hotel_vancouver", "marine_building", "art_gallery", "millennium_gate",
             "totems", "lighthouse", "nine_oclock_gun", "inukshuk", "rainbow_crosswalk", "strip_banner",
             "senakw_tower", "burrard_tower"}
VIEW_CLOSER = {}  # landmark key -> look from this much closer than its size suggests
VIEW_ROADS = {"trunk", "primary", "secondary", "tertiary", "residential", "unclassified", "living_street"}
EYE = 3.0  # metres above the road: about where the chase camera sits


def compute_views(info, drivable, P):
    """For each landmark on the city map, find where map travel should put the car: on a
    proper street (or bridge deck) in the open, at a distance that suits its size, with a
    clear line of sight over buildings and trees, facing it. Stored as lm["view"]."""
    # Obstacles: every extruded building, plus the landmarks the game models itself
    # (their models fill out to about the footprint's bounding rectangle).
    obstacles = list(BUILT)
    for lm in info["landmarks"]:
        if len(lm.get("footprint", [])) >= 3 and lm.get("height"):
            rect = Polygon([(q[0], -q[1]) for q in lm["footprint"]]).buffer(0).minimum_rotated_rectangle
            obstacles.append((rect, 0.0, float(lm["height"])))
    built_tree = STRtree([b[0] for b in obstacles])
    deck_tree = STRtree([d for d, _ in DECKS]) if DECKS else None
    trees = [(t[0], -t[1], t[2], t[3]) for t in info["trees"]]
    tree_tree = STRtree([Point(t[0], t[1]) for t in trees])
    lm_polys = [Polygon([(q[0], -q[1]) for q in lm["footprint"]]).buffer(0).minimum_rotated_rectangle.buffer(6.0)
                for lm in info["landmarks"] if len(lm.get("footprint", [])) >= 3]
    lm_tree = STRtree(lm_polys) if lm_polys else None

    # Candidate spots: every 6 m along proper streets at ground level, and bridge decks.
    cands = []  # (x, y, ground height, dir x, dir y)
    for h in drivable:
        t = h["tags"]
        if t.get("highway") not in VIEW_ROADS or t.get("covered", "no") != "no" or t.get("bridge", "no") != "no":
            continue
        ls = LineString(P.pts(h["coords"]))
        half = road_width(t) / 2
        n = int(ls.length // 6.0)
        for k in range(n + 1):
            d = min(ls.length, k * 6.0 + 3.0)
            a, b = ls.interpolate(max(0.0, d - 2.0)), ls.interpolate(min(ls.length, d + 2.0))
            L = math.hypot(b.x - a.x, b.y - a.y)
            if L < 0.5:
                continue
            p = ls.interpolate(d)
            if not P.box.buffer(-40).contains(p):
                continue
            room = p.buffer(half + 1.0)
            if any(obstacles[j][0].intersects(room) for j in built_tree.query(room)):
                continue
            if deck_tree is not None and len(deck_tree.query(p, predicate="intersects")):
                continue  # under a bridge
            if lm_tree is not None and len(lm_tree.query(p, predicate="intersects")):
                continue  # inside a landmark we model ourselves
            cands.append((p.x, p.y, 0.0, (b.x - a.x) / L, (b.y - a.y) / L))
    for x, y, h, dx, dy, w in BRIDGE_SAMPLES:
        if h > 4.0 and P.box.buffer(-40).contains(Point(x, y)):
            cands.append((x, y, h, dx, dy))
    cand_tree = STRtree([Point(c[0], c[1]) for c in cands])
    print(f"  {len(cands)} candidate spots")

    def blocked(ex, ey, eh, tx, ty, th, own):
        line = LineString([(ex, ey), (tx, ty)])
        L = line.length or 1.0
        for j in built_tree.query(line):
            poly, base, top = obstacles[j]
            if own is not None and poly.intersects(own):
                continue
            inter = line.intersection(poly)
            if inter.is_empty:
                continue
            ts = [line.project(Point(c)) / L for g in getattr(inter, "geoms", [inter]) for c in g.coords]
            h1, h2 = eh + (th - eh) * min(ts), eh + (th - eh) * max(ts)
            if max(h1, h2) > base and min(h1, h2) < top:
                return True
        return False

    def tree_hits(ex, ey, eh, tx, ty, th):
        line = LineString([(ex, ey), (tx, ty)])
        L = line.length or 1.0
        hits = 0
        for j in tree_tree.query(line.buffer(5.0)):
            x, y, sc, kind = trees[j]
            pt = Point(x, y)
            if line.distance(pt) > 2.4 * sc:
                continue
            hl = eh + (th - eh) * line.project(pt) / L
            if hl < (13.0 if kind else 7.5) * sc:
                hits += 1
        return hits

    def best_view(cx, cy, own, foot, lo, hi, D, aims, R):
        best = None
        for j in cand_tree.query(Point(cx, cy).buffer(hi)):
            x, y, gh, dx, dy = cands[j]
            d = math.dist((x, y), (cx, cy))
            if d < lo or d > hi or (foot and own.distance(Point(x, y)) < 8.0):
                continue
            eh = gh + EYE
            seen = [not blocked(x, y, eh, cx, cy, a, own) for a in aims]
            if not any(seen):
                continue
            tx, ty = (cx - x) / d, (cy - y) / d
            # How much of its width shows: its left and right sides, not just a sliver
            # down a narrow street.
            side = min(0.6 * R, 60.0)
            wide = sum(not blocked(x, y, eh, cx - ty * k * side, cy + tx * k * side, aims[0], own)
                       for k in (-1.0, 1.0))
            align = abs(tx * dx + ty * dy)
            th = aims[0] if seen[0] else aims[1]
            score = ((1.0 - align) * 1.2 + abs(d - D) / D * 0.8 + tree_hits(x, y, eh, cx, cy, th) * 0.25
                     + (0.0 if all(seen) else 0.3) + (2 - wide) * 0.45 + (0.25 if gh > 0.0 else 0.0))
            if best is None or score < best[0]:
                if align > 0.85:
                    # The road points at it: face along the road, towards it.
                    fx, fy = (dx, dy) if tx * dx + ty * dy > 0 else (-dx, -dy)
                else:
                    fx, fy = tx, ty
                best = (score, x, y, gh, fx, fy, th)
        return best

    groups = {}
    for lm in info["landmarks"]:
        if lm["key"] in VIEW_KEYS:
            groups.setdefault(lm["key"], []).append(lm)
    for key, lms in groups.items():
        cx = sum(l["pos"][0] for l in lms) / len(lms)
        cy = -sum(l["pos"][1] for l in lms) / len(lms)
        foot = [Polygon([(q[0], -q[1]) for q in l["footprint"]]).buffer(0)
                for l in lms if len(l.get("footprint", [])) >= 3]
        H0, R0 = VIEW_SIZES.get(key, (20.0, 10.0))
        H = max([float(l.get("height", 0) or 0) for l in lms] + [0.0]) or H0
        if key == "burrard_tower":
            H = H0
        if foot:
            own = unary_union(foot).buffer(1.0)
            R = max(math.dist((cx, cy), c) for f in foot for c in f.exterior.coords)
        else:
            own = Point(cx, cy).buffer(max(R0 * 0.7, 4.0))
            R = max(R0, max(math.dist((cx, cy), (l["pos"][0], -l["pos"][1])) for l in lms) + R0)
        D = min(max(1.6 * R * VIEW_CLOSER.get(key, 1.0) + 1.2 * H, 30.0), 210.0)
        aims = [min(0.5 * H, 45.0), min(0.9 * H, 90.0)]
        best = best_view(cx, cy, own, foot, max(18.0, 0.45 * D), 1.7 * D, D, aims, R)
        if best is None:
            # Small things in a plaza or on a beach: look further out.
            best = best_view(cx, cy, own, foot, 18.0, 220.0, D, aims, R)
        if best is None:
            print(f"  ! no clear viewpoint for {key}")
            continue
        _, x, y, gh, fx, fy, th = best
        # Game coordinates: z = -y; heading 0 faces -z, forward = (-sin h, -cos h).
        view = {"pos": [round(x, 1), round(-y, 1)], "heading": round(math.atan2(-fx, fy), 4),
                "deck": round(gh, 2), "aim": [round(cx, 1), round(th, 1), round(-cy, 1)], "radius": round(R, 1)}
        for l in lms:
            l["view"] = view
        print(f"  {key:<20} {math.dist((x, y), (cx, cy)):5.0f} m away (ideal {D:3.0f})"
              f"{'  on a bridge' if gh > 0 else ''}")


# --- bridges ----------------------------------------------------------------------

def densify(h, P, pos, step=5.0):
    """Split bridge segments into short pieces so the deck can follow a smooth curve."""
    ids, out = h["nodes"], []
    for a, b in zip(ids[:-1], ids[1:]):
        out.append(a)
        (x0, y0), (x1, y1) = pos[a], pos[b]
        n = int(math.dist((x0, y0), (x1, y1)) // step)
        for k in range(1, n + 1):
            t = k / (n + 1)
            nid = f"{a}:{b}:{k}"
            pos[nid] = (x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
            out.append(nid)
    out.append(ids[-1])
    return dict(h, nodes=out)


def climb_sooner(drivable, bridges, P):
    """OSM starts a bridge where the structure does, right before the street it crosses; the
    real road has been climbing an embankment for a block by then. So where a bridge soon
    crosses a street, the plain road leading up to it becomes part of the climb, back to
    just short of the previous junction (at most CLIMB_MOST metres). Without this, decks
    cross streets a metre up and traffic drives through them."""
    seg_at = defaultdict(list)   # node -> [(way index, segment index)] of ground roads
    deck_at = defaultdict(list)
    pos = {}
    for ways, at in ((drivable, seg_at), (bridges, deck_at)):
        for wi, h in enumerate(ways):
            for nid, c in zip(h["nodes"], h["coords"]):
                pos[nid] = P.xy(*c)
            for k in range(len(h["nodes"]) - 1):
                at[h["nodes"][k]].append((wi, k))
                at[h["nodes"][k + 1]].append((wi, k))
    lines = [LineString(P.pts(h["coords"])) for h in drivable]
    tree = STRtree(lines)
    deck_lines = [LineString(P.pts(h["coords"])) for h in bridges]
    deck_tree = STRtree(deck_lines)

    def far(ways, wi, k, n):
        a, b = ways[wi]["nodes"][k], ways[wi]["nodes"][k + 1]
        return b if a == n else a

    def crosses(foot):
        """Whether the deck passes over a street within CLIMB_LOOK metres of its foot."""
        todo, seen = [(foot, 0.0)], {foot}
        while todo:
            n, d = todo.pop()
            if d > CLIMB_LOOK:
                continue
            for wi, k in deck_at[n]:
                m = far(bridges, wi, k, n)
                if m in seen:
                    continue
                seen.add(m)
                line = LineString([pos[n], pos[m]])
                for j in tree.query(line):
                    if foot not in drivable[j]["nodes"] and m not in drivable[j]["nodes"] \
                            and n not in drivable[j]["nodes"] and lines[j].crosses(line):
                        return True
                todo.append((m, d + line.length))
        return False

    room = {}  # foot -> (metres available, [(way, segment, from node, to node)])
    for foot in [n for n in deck_at if n in seg_at]:
        if len(deck_at[foot]) != 1 or len(seg_at[foot]) != 1 or not crosses(foot):
            continue
        n, came, total, path = foot, None, 0.0, []
        while total < CLIMB_MOST + CLIMB_FLAT:
            on = [q for q in seg_at[n] if q != came]
            if len(on) != 1 or (n != foot and (len(seg_at[n]) != 2 or n in deck_at)):
                break
            came = on[0]
            m = far(drivable, *came, n)
            if any(deck_lines[j].crosses(LineString([pos[n], pos[m]])) for j in deck_tree.query(LineString([pos[n], pos[m]]))):
                break          # a deck passes over here: stay down
            path.append((*came, n, m))
            total += math.dist(pos[n], pos[m])
            n = m
        if total > CLIMB_FLAT + 5.0:
            room[foot] = (min(total - CLIMB_FLAT, CLIMB_MOST), path)
    # A climb stops where another street runs right beside it on the ground.
    raised = {(wi, k) for _, path in room.values() for wi, k, *_ in path}
    for f, (_, path) in list(room.items()):
        run, stop = 0.0, None
        for wi, k, n, m in path:
            L = math.dist(pos[n], pos[m])
            for t in range(int(L // 3) + 1):
                c = Point(pos[n][0] + (pos[m][0] - pos[n][0]) * t * 3 / L, pos[n][1] + (pos[m][1] - pos[n][1]) * t * 3 / L)
                for j in tree.query(c.buffer(16.0)):
                    if drivable[j]["tags"].get("highway") not in TRAFFIC_ROADS:
                        continue
                    ids, cs = drivable[j]["nodes"], lines[j].coords
                    near = (road_width(drivable[j]["tags"]) + road_width(drivable[wi]["tags"])) / 2 - 1.0
                    if any((j, q) not in raised and LineString(cs[q:q + 2]).distance(c) < near for q in range(len(ids) - 1)):
                        stop = run + t * 3
                        break
                if stop is not None:
                    break
            if stop is not None:
                break
            run += L
        if stop is not None and stop < room[f][0]:
            if stop < 6.0:
                del room[f]
            else:
                room[f] = (stop - 3.0, path)
    # Two halves of the same road side by side climb together.
    take = {f: min(room[g][0] for g in room if math.dist(pos[f], pos[g]) < 16.0) for f in room}
    cut = defaultdict(dict)    # way -> {segment: None (all of it) or (which end is raised, new node)}
    for f, (_, path) in room.items():
        left = take[f]
        for wi, k, n, m in path:
            L = math.dist(pos[n], pos[m])
            if L <= left:
                cut[wi][k] = None
                left -= L
                continue
            if left > 1.0:
                cut[wi][k] = (n, -1000 - len(cut[wi]) - 1000 * wi, left / L)  # a made-up node id
            break
    out = []
    for wi, h in enumerate(drivable):
        if wi not in cut:
            out.append(h)
            continue
        pieces = []            # [raised?, nodes, coords]
        ids, cs = h["nodes"], h["coords"]

        def add(up, a, ca, b, cb):
            if pieces and pieces[-1][0] == up:
                pieces[-1][1].append(b)
                pieces[-1][2].append(cb)
            else:
                pieces.append([up, [a, b], [ca, cb]])
        for k in range(len(ids) - 1):
            c = cut[wi].get(k, False)
            if c is None or c is False:
                add(c is None, ids[k], cs[k], ids[k + 1], cs[k + 1])
                continue
            n, new, t = c
            first = n == ids[k]
            if not first:
                t = 1.0 - t
            mid = (cs[k][0] + (cs[k + 1][0] - cs[k][0]) * t, cs[k][1] + (cs[k + 1][1] - cs[k][1]) * t)
            add(first, ids[k], cs[k], new, mid)
            add(not first, new, mid, ids[k + 1], cs[k + 1])
        for up, nodes, coords in pieces:
            piece = dict(h, nodes=nodes, coords=coords)
            if up:
                piece["tags"] = dict(h["tags"], bridge="yes", climb="yes")
                bridges.append(piece)
            else:
                out.append(piece)
    print(f"  {len(room)} bridge approaches start climbing sooner ({sum(take.values()):.0f} m in all)")
    return out, bridges


def deck_height(d, cap):
    """Deck height d metres (along the road) from where a bridge leaves the ground.
    Climbs at BRIDGE_SLOPE with smooth vertical curves at the foot and the crest, like a
    real bridge, so cars aren't thrown up or launched at speed."""
    if d >= 1e8:
        return cap
    foot = CLIMB_FOOT  # metres to ease into the full slope
    if d < foot:
        r = BRIDGE_SLOPE * d * d / (2.0 * foot)
    else:
        r = BRIDGE_SLOPE * (d - foot / 2.0)
    k = 6.0  # smooth crest: blend into the flat top over about 2k / slope metres
    blend = max(k - abs(r - cap), 0.0) / k
    return min(r, cap) - blend * blend * k / 4.0


def build_bridges(mesh, P, bridges, drivable, land, R, info):
    import heapq
    pos = {}
    for h in bridges + drivable:
        for nid, c in zip(h["nodes"], h["coords"]):
            pos[nid] = P.xy(*c)
    bridges = [densify(h, P, pos) for h in bridges]
    ground_nodes = {nid for h in drivable for nid in h["nodes"]}
    adj = defaultdict(list)
    width_of = {}
    for h in bridges:
        ids = h["nodes"]
        w = road_width(h["tags"])
        for a, b in zip(ids[:-1], ids[1:]):
            L = math.dist(pos[a], pos[b])
            adj[a].append((b, L))
            adj[b].append((a, L))
            width_of[(a, b)] = width_of[(b, a)] = w
    # Connected components, and whether each crosses water.
    comp = {}
    for start in adj:
        if start in comp:
            continue
        stack, members = [start], []
        comp[start] = start
        while stack:
            n = stack.pop()
            members.append(n)
            for m, _ in adj[n]:
                if m not in comp:
                    comp[m] = start
                    stack.append(m)
        over_water = any(not land.contains(Point(pos[n])) for n in members)
        for n in members:
            comp[n] = (start, BRIDGE_CAP_WATER if over_water else BRIDGE_CAP_LAND)
    # Height = climb at a steady slope from wherever the bridge meets the ground.
    def distances(steep):
        """Metres from the nearest foot (and which); a steep foot counts them as more."""
        dist = {n: 0.0 for n in adj if n in ground_nodes}
        foot = {n: n for n in dist}
        pq = [(0.0, k, n) for k, n in enumerate(dist)]
        heapq.heapify(pq)
        tick = len(pq)
        while pq:
            d, _, n = heapq.heappop(pq)
            if d > dist.get(n, 1e18):
                continue
            for m, L in adj[n]:
                nd = d + L * steep.get(foot[n], 1.0)
                if nd < dist.get(m, 1e18):
                    dist[m], foot[m] = nd, foot[n]
                    tick += 1
                    heapq.heappush(pq, (nd, tick, m))
        return dist, foot
    # A foot boxed in too close to a street the deck crosses climbs more steeply.
    streets = [(LineString(P.pts(h["coords"])), h["nodes"]) for h in drivable
               if h["tags"].get("highway") in TRAFFIC_ROADS and len(h["coords"]) > 1]
    street_tree = STRtree([l for l, _ in streets])
    need = HEADROOM / BRIDGE_SLOPE + CLIMB_FOOT / 2
    steep = {}
    for _ in range(3):
        dist, foot = distances(steep)
        for h in bridges:
            half = road_width(h["tags"]) / 2 + 3.0
            for a, b in zip(h["nodes"][:-1], h["nodes"][1:]):
                piece = LineString([pos[a], pos[b]])
                d = min(dist.get(a, 1e9), dist.get(b, 1e9))
                if 1.0 < d < need and any(streets[j][0].crosses(piece) and foot[a] not in streets[j][1]
                                          for j in street_tree.query(piece)):
                    f = foot[a] if dist[a] <= dist[b] else foot[b]
                    real = max(d / steep.get(f, 1.0) - half, 10.0)
                    steep[f] = min(max(steep.get(f, 1.0), need / real), STEEPEST)
    dist, foot = distances(steep)
    print(f"  {sum(1 for k in steep.values() if k > 1.02)} short approaches climb more steeply "
          f"(up to {100 * BRIDGE_SLOPE * max(steep.values(), default=1.0):.0f}%)")
    height = {n: deck_height(dist.get(n, 1e9), comp[n][1]) for n in adj}
    # Round off crests where climbs from two ends meet, and any other kinks: relax each
    # node towards its neighbours (nodes are ~5 m apart). Ends on the ground stay put.
    free = [n for n in adj if n not in ground_nodes and len(adj[n]) > 0]
    for _ in range(150):
        new = {}
        for n in free:
            # (Nearer neighbours count for more, or short pieces end up steep.)
            nb = [(m, 1.0 / max(L, 0.3)) for m, L in adj[n]]
            new[n] = 0.5 * height[n] + 0.5 * sum(height[m] * k for m, k in nb) / sum(k for _, k in nb)
        height.update(new)
    # Averaging pulls a node right next to the ground up too far: keep the foot gentle.
    for n in free:
        d = dist.get(n, 1e9)
        height[n] = min(height[n], BRIDGE_SLOPE * 1.1 * d * min(1.0, 0.15 + d / 25.0))
    # Where a ramp's deck overlaps a wider one alongside (merging), bring it level with it,
    # then ease the rest of the ramp to match: otherwise there's a ledge across the lane.
    way_w = [road_width(h["tags"]) for h in bridges]
    segs, seg_of = [], []
    for wi, h in enumerate(bridges):
        for a, b in zip(h["nodes"][:-1], h["nodes"][1:]):
            segs.append(LineString([pos[a], pos[b]]))
            seg_of.append((wi, a, b))
    seg_tree = STRtree(segs)
    main_at = defaultdict(list)  # node -> widths of the ways through it
    for wi, h in enumerate(bridges):
        for n in h["nodes"]:
            main_at[n].append(way_w[wi])

    def leads(wj, wi):
        """Whether way wj's deck is the one to match: the wider, or of two the same, the first."""
        return (way_w[wj], -wj) > (way_w[wi], -wi)

    def level_with(n, m, wi):
        """Where on the deck alongside (going much the same way) node n is, or None."""
        pt = Point(pos[n])
        ux, uy = pos[m][0] - pos[n][0], pos[m][1] - pos[n][1]
        best = None
        for j in seg_tree.query(pt.buffer(way_w[wi] / 2 + 9.0)):
            wj, a, b = seg_of[j]
            if wj == wi or not leads(wj, wi) or a in pinned or b in pinned:
                continue
            vx, vy = pos[b][0] - pos[a][0], pos[b][1] - pos[a][1]
            if abs(ux * vx + uy * vy) < 0.6 * math.hypot(ux, uy) * math.hypot(vx, vy):
                continue
            d = segs[j].distance(pt)
            if d < (way_w[wi] + way_w[wj]) / 2 - 0.2 and (best is None or d < best[0]):
                t = segs[j].project(pt) / max(segs[j].length, 1e-6)
                # (Beside the piece, not past its end: that's the same road carrying on.)
                if 0.001 < t < 0.999 and abs(height[a] + (height[b] - height[a]) * t - height[n]) < 3.0:
                    best = (d, a, b, t)
        return best[1:] if best else None

    # Only from where a ramp meets the wider road, outwards for as long as they overlap.
    pinned, runs = {}, []
    for wi, h in sorted(enumerate(bridges), key=lambda q: -way_w[q[0]]):
        ids = h["nodes"]
        for run in (ids, ids[::-1]):
            if not any(w > way_w[wi] for w in main_at[run[0]]):
                continue
            runs.append({})
            for k in range(1, len(run) - 1):
                n = run[k]
                spot = None if n in ground_nodes or len(adj[n]) != 2 else level_with(n, run[k - 1], wi)
                if spot is None:
                    break
                pinned[n] = runs[-1][n] = spot
    main_deck = {q for r in runs for spot in r.values() for q in spot[:2]}
    # Keep only the runs that end up as gentle as the rest of the bridge.
    before = dict(height)
    runs = [r for r in runs if r]
    while True:
        pinned = {n: spot for r in runs for n, spot in r.items()}
        height = dict(before)
        # Ease only what's beyond the ramps' far ends: the main decks stay as they are.
        easing, edge = set(), {m for n in pinned for m, _ in adj[n]}
        for _ in range(45):
            edge = {n for n in edge if n not in pinned and n not in easing and n not in ground_nodes
                    and n not in main_deck}
            easing |= edge
            edge = {m for n in edge for m, _ in adj[n]}
        for _ in range(200):
            for n, (a, b, t) in pinned.items():
                height[n] = height[a] + (height[b] - height[a]) * t
            new = {}
            for n in easing:
                nb = adj[n]
                far = [(m, 1.0 / max(L, 0.3)) for m, L in nb]
                new[n] = 0.5 * height[n] + 0.5 * sum(height[m] * k for m, k in far) / sum(k for _, k in far)
            height.update(new)

        def steep(n):
            return any(L > 0.3 and abs(height[m] - height[n]) > max(0.15 * L, 0.15) for m, L in adj[n])
        bad = [r for r in runs if any(steep(n) or any(steep(m) for m, _ in adj[n]) for n in r)]
        if not bad:
            break
        for r in bad:      # let go of the far end and try again
            r.pop(list(r)[-1])
        runs = [r for r in runs if r]
    print(f"  {len(pinned)} ramp points brought level with the deck they join")
    # Decks start a little *below* the street and come up through it: even a 4 cm edge
    # throws a car (a 0.6 m ball at speed) metres into the air.
    height = {n: v - DECK_SINK + (DECK_LIFT + DECK_SINK) * min(dist.get(n, 1e9) / DECK_EASE, 1.0)
              for n, v in height.items()}
    BRIDGE_DATA.update(pos=pos, height=height, ways=bridges)

    if os.environ.get("BRIDGE_DEBUG"):
        dump = [{"name": h["tags"].get("name"), "hw": h["tags"].get("highway"), "w": road_width(h["tags"]),
                 "pts": [[pos[n][0], -pos[n][1], height[n]] for n in h["nodes"]]} for h in bridges]
        json.dump(dump, open(os.environ["BRIDGE_DEBUG"], "w"))
    thick = DECK_THICK

    def miter(nid, prev, nxt, w):
        """Offset from the centreline to the deck's left edge at a node. Both deck pieces
        meeting here use the same edge points, so the deck is one gap-free strip."""
        x, y = pos[nid]
        normals = []
        for a, b in ((prev, nid), (nid, nxt)):
            if a is None or b is None:
                continue
            (ax, ay), (bx, by) = pos[a], pos[b]
            L = math.hypot(bx - ax, by - ay)
            if L > 0.01:
                normals.append((-(by - ay) / L, (bx - ax) / L))
        if not normals:
            return (0.0, w / 2)
        mx = sum(n[0] for n in normals)
        my = sum(n[1] for n in normals)
        L = math.hypot(mx, my) or 1.0
        mx, my = mx / L, my / L
        scale = 1.0 / max(0.6, mx * normals[0][0] + my * normals[0][1])
        return (mx * w / 2 * scale, my * w / 2 * scale)

    # Edge offsets per node for every way. Where exactly two pieces of the same width
    # meet (even from two different ways), use both neighbours so their edges match.
    way_offs = []
    deck_way = []   # for each of deck_polys, its (way, piece)
    piece_no = {}   # (way, piece) -> its place in deck_polys
    deck_polys = []  # (polygon, way index): to keep sidewalks off other ways' decks
    for wi, h in enumerate(bridges):
        ids = h["nodes"]
        w = road_width(h["tags"])
        offs = []
        for k, nid in enumerate(ids):
            prev = ids[k - 1] if k > 0 else None
            nxt = ids[k + 1] if k < len(ids) - 1 else None
            if len(adj[nid]) == 2:
                others = [m for m, _ in adj[nid]]
                if all(width_of.get((nid, m)) == w for m in others):
                    if prev is None:
                        prev = next(m for m in others if m != nxt)
                    elif nxt is None:
                        nxt = next(m for m in others if m != prev)
            offs.append(miter(nid, prev, nxt, w))
        way_offs.append(offs)
        for k in range(len(ids) - 1):
            (x0, y0), (x1, y1) = pos[ids[k]], pos[ids[k + 1]]
            (ox0, oy0), (ox1, oy1) = offs[k], offs[k + 1]
            poly = Polygon([(x0 + ox0, y0 + oy0), (x1 + ox1, y1 + oy1),
                            (x1 - ox1, y1 - oy1), (x0 - ox0, y0 - oy0)]).buffer(0)
            if not poly.is_empty:
                piece_no[(wi, k)] = len(deck_polys)
                deck_way.append((wi, k))
                deck_polys.append((poly, wi))
                DECK_PIECES.append((poly, min(height[ids[k]], height[ids[k + 1]])))
    deck_tree = STRtree([d for d, _ in deck_polys])
    _ROAD_INDEX["polys"] = polygons(R)
    _ROAD_INDEX["tree"] = STRtree(_ROAD_INDEX["polys"])
    merge_pts = [pos[n] for n in adj if len(adj[n]) >= 3]
    merge_tree = STRtree([Point(p) for p in merge_pts]) if merge_pts else None
    road_polys = polygons(R)
    road_tree = STRtree(road_polys) if road_polys else None

    def dress_ok(wi, h0, h1, x0, y0, x1, y1, side_poly):
        """Sidewalk and parapet on this side of this piece? Not near merges, not over
        another deck, not hanging low over a road."""
        if min(h0, h1) < 1.2 or side_poly.is_empty:
            return False
        mid = Point((x0 + x1) / 2, (y0 + y1) / 2)
        if merge_tree is not None and any(Point(merge_pts[j]).distance(mid) < NO_DRESS_NEAR
                                          for j in merge_tree.query(mid.buffer(NO_DRESS_NEAR))):
            return False
        shrunk = side_poly.buffer(-0.05)
        for j in deck_tree.query(shrunk):
            if deck_polys[j][1] != wi and deck_polys[j][0].intersects(shrunk):
                return False
        if min(h0, h1) - thick < 4.8 and road_tree is not None:
            if any(road_polys[j].intersects(shrunk) for j in road_tree.query(shrunk)):
                return False
        return True

    street_polys = [LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2 + 0.5, quad_segs=2, cap_style=2)
                    for h in drivable if len(h["coords"]) >= 2 and h["tags"].get("highway") in TRAFFIC_ROADS]
    street_poly_tree = STRtree(street_polys)

    # Junctions (and width changes) get a round patch of road under them: road too, as far
    # as the walls are concerned.
    patches = []
    for nid in adj:
        if len(adj[nid]) >= 3 or len(adj[nid]) == 2 and len({width_of[(nid, m)] for m, _ in adj[nid]}) > 1:
            patches.append((Point(pos[nid]).buffer(max(main_at[nid]) / 2, quad_segs=4), height[nid], nid))
    patch_tree = STRtree([c for c, *_ in patches])

    def open_to(line, wi, hh, own=None):
        """The decks this edge runs into, level with it: no wall across those."""
        near = line.buffer(0.2)
        return unary_union([deck_polys[j][0].buffer(0.05) for j in deck_tree.query(near)
                            if deck_polys[j][1] != wi and abs(DECK_PIECES[j][1] - hh) < 0.8]
                           + [patches[j][0].buffer(-0.1) for j in patch_tree.query(near)
                              if patches[j][2] != own and abs(patches[j][1] - hh) < 0.8])

    def road_at(line, hh, shrink):
        """Road under a would-be wall, level with it."""
        return unary_union([deck_polys[j][0].buffer(-shrink) for j in deck_tree.query(line) if abs(DECK_PIECES[j][1] - hh) < 1.6]
                           + [patches[j][0].buffer(-shrink) for j in patch_tree.query(line) if abs(patches[j][1] - hh) < 1.6])

    walk_ends = []
    edge_ends = defaultdict(list)   # node -> where the walls of its pieces end
    done_nodes = set()
    for wi, h in enumerate(bridges):
        ids = h["nodes"]
        w = road_width(h["tags"])
        offs = way_offs[wi]
        dress = h["tags"].get("highway") in DRESS_TYPES
        lamp_run = 12.0
        run = 0.0
        next_pier = 30.0
        for k in range(len(ids) - 1):
            a, b = ids[k], ids[k + 1]
            (x0, y0), (x1, y1) = pos[a], pos[b]
            if not (P.box.contains(Point(x0, y0)) or P.box.contains(Point(x1, y1))):
                continue
            h0, h1 = height[a], height[b]
            dx, dy = x1 - x0, y1 - y0
            L = math.hypot(dx, dy)
            if L < 0.1:
                continue
            (ox0, oy0), (ox1, oy1) = offs[k], offs[k + 1]
            # Deck: top, both sides, underside.
            tl0, tr0 = g3(x0 + ox0, y0 + oy0, h0), g3(x0 - ox0, y0 - oy0, h0)
            tl1, tr1 = g3(x1 + ox1, y1 + oy1, h1), g3(x1 - ox1, y1 - oy1, h1)
            bl0, br0 = g3(x0 + ox0, y0 + oy0, h0 - thick), g3(x0 - ox0, y0 - oy0, h0 - thick)
            bl1, br1 = g3(x1 + ox1, y1 + oy1, h1 - thick), g3(x1 - ox1, y1 - oy1, h1 - thick)
            left = (-dy / L, 0.0, -dx / L)
            right = (-left[0], 0.0, -left[2])
            if a in pinned or b in pinned:
                # Level with a wider deck alongside: only lay what sticks out beyond it, so
                # the two surfaces meet edge to edge (overlaps flicker and bump).
                piece = Polygon([(x0 + ox0, y0 + oy0), (x1 + ox1, y1 + oy1),
                                 (x1 - ox1, y1 - oy1), (x0 - ox0, y0 - oy0)]).buffer(0)
                wider = [deck_polys[j][0] for j in deck_tree.query(piece)
                         if leads(deck_polys[j][1], wi) and abs(DECK_PIECES[j][1] - min(h0, h1)) < 1.0]
                for part in polygons(piece.difference(unary_union(wider)) if wider else piece):
                    def slope(px, py):
                        t = ((px - x0) * dx + (py - y0) * dy) / (L * L)
                        return h0 + (h1 - h0) * max(0.0, min(1.0, t))
                    flat_polygon(mesh, "bridge", "asphalt", part, slope)
                    flat_polygon(mesh, "world", "collision", part, slope, chunk=(0, 0))
            else:
                quad_auto(mesh, "bridge", "asphalt", tr0, tr1, tl1, tl0, (0.0, 1.0, 0.0))
                quad_auto(mesh, "world", "collision", tr0, tr1, tl1, tl0, (0.0, 1.0, 0.0), chunk=(0, 0))
            if L > 0:
                BRIDGE_SAMPLES.append(((x0 + x1) / 2, (y0 + y1) / 2, (h0 + h1) / 2, dx / L, dy / L, w))
            if min(h0, h1) > 2.0:
                DECKS.append((Polygon([(x0 + ox0, y0 + oy0), (x1 + ox1, y1 + oy1),
                                       (x1 - ox1, y1 - oy1), (x0 - ox0, y0 - oy0)]).buffer(0), min(h0, h1) - thick))
            quad_auto(mesh, "bridge", "bridge_concrete", tl0, tl1, bl1, bl0, left)
            quad_auto(mesh, "bridge", "bridge_concrete", tr0, tr1, br1, br0, right)
            quad_auto(mesh, "bridge", "bridge_concrete", bl0, bl1, br1, br0, (0.0, -1.0, 0.0))
            mid = Point((x0 + x1) / 2, (y0 + y1) / 2)
            over_water = not land.contains(mid)
            dressed = set()
            if dress:
                for side in (1, -1):
                    f_out = (w / 2 + SIDEWALK) / (w / 2)
                    p_in0, p_in1 = (x0 + side * ox0, y0 + side * oy0), (x1 + side * ox1, y1 + side * oy1)
                    p_out0 = (x0 + side * ox0 * f_out, y0 + side * oy0 * f_out)
                    p_out1 = (x1 + side * ox1 * f_out, y1 + side * oy1 * f_out)
                    side_poly = Polygon([p_in0, p_in1, p_out1, p_out0]).buffer(0)
                    if dress_ok(wi, h0, h1, x0, y0, x1, y1, side_poly):
                        bridge_side(mesh, x0, y0, x1, y1, ox0, oy0, ox1, oy1, w, h0, h1, thick, side,
                                    left if side > 0 else right)
                        DECKS.append((side_poly, min(h0, h1) - thick))
                        dressed.add(side)
                # Lamps on the dressed sidewalks, every ~35 m, arms over the road.
                while lamp_run <= L and dressed:
                    t = lamp_run / L
                    for side in dressed:
                        f_l = (w / 2 + SIDEWALK - 0.55) / (w / 2)
                        lx = x0 + (x1 - x0) * t + side * (ox0 + (ox1 - ox0) * t) * f_l
                        ly = y0 + (y1 - y0) * t + side * (oy0 + (oy1 - oy0) * t) * f_l
                        nx, ny = side * (-dy / L), side * (dx / L)
                        BRIDGE_LAMPS.append([round(lx, 1), round(-ly, 1), round(math.atan2(-nx, ny), 2),
                                             round(h0 + (h1 - h0) * t + KERB, 2)])
                    lamp_run += 35.0
                lamp_run = lamp_run - L if dressed else 12.0  # restart after a plain stretch
            for side, out in ((1, left), (-1, right)):
                p0, p1 = (x0 + side * ox0, y0 + side * oy0), (x1 + side * ox1, y1 + side * oy1)
                if side in dressed:
                    f_out = (w / 2 + SIDEWALK) / (w / 2)
                    walk_ends.append(((p0, (x0 + side * ox0 * f_out, y0 + side * oy0 * f_out)), h0, (dx / L, dy / L), wi))
                    walk_ends.append(((p1, (x1 + side * ox1 * f_out, y1 + side * oy1 * f_out)), h1, (dx / L, dy / L), wi))
                elif max(h0, h1) > RAIL_FROM:
                    edge_ends[a].append((p0, h0, out))
                    edge_ends[b].append((p1, h1, out))
                    # A wall along every other edge you could drop off, right up to where
                    # another deck joins on.
                    edge_line = LineString([p0, p1])
                    rail_along(mesh, edge_line, lambda q: h0 + (h1 - h0) * edge_line.project(Point(q)) / max(edge_line.length, 1e-6),
                               open_to(edge_line, wi, min(h0, h1)), (out[0], -out[2]))
            # Low ends stand on solid ground: nothing should drive in under a deck it can't
            # fit beneath.
            if not over_water and min(h0, h1) - thick < SOLID_BELOW and max(h0, h1) > 0.3 \
                    and (wi, k) in piece_no and not any(street_polys[j].intersects(DECK_PIECES[piece_no[(wi, k)]][0])
                                for j in street_poly_tree.query(DECK_PIECES[piece_no[(wi, k)]][0])):
                for side, out in ((1, left), (-1, right)):
                    q0, q1 = (x0 + side * ox0, y0 + side * oy0), (x1 + side * ox1, y1 + side * oy1)
                    face = (g3(*q0, h0), g3(*q1, h1), g3(*q1, -0.2), g3(*q0, -0.2))
                    quad_auto(mesh, "bridge", "bridge_concrete", *face, out)
                    quad_auto(mesh, "world", "collision", *face, out, chunk=(0, 0))
                far_end = max(((h0, x0, y0, ox0, oy0, -1), (h1, x1, y1, ox1, oy1, 1)))
                hh, xx, yy, ox, oy, way = far_end
                face = (g3(xx + ox, yy + oy, hh - thick), g3(xx - ox, yy - oy, hh - thick),
                        g3(xx - ox, yy - oy, -0.2), g3(xx + ox, yy + oy, -0.2))
                n_end = (way * dx / L, 0.0, -way * dy / L)
                quad_auto(mesh, "bridge", "bridge_concrete", *face, n_end)
                if hh - thick < 2.3:
                    quad_auto(mesh, "world", "collision", *face, n_end, chunk=(0, 0))
            # Piers every ~45 m along the bridge, except where they'd stand in a road below.
            while run + L >= next_pier:
                t = (next_pier - run) / L
                next_pier += 45.0
                px, py = x0 + dx * t, y0 + dy * t
                ph = h0 + (h1 - h0) * t - thick
                if ph < 3.0:
                    continue
                bent_pier(mesh, R, px, py, w, ph, dx / L, dy / L)
            run += L
        for nid in ids:
            if nid in done_nodes:
                continue
            done_nodes.add(nid)
            deg = len(adj[nid])
            if deg == 2 and all(width_of.get((nid, m)) == w for m, _ in adj[nid]):
                continue  # the strip is continuous here
            if deg < 2:
                continue
            # Junctions (and width changes): a flat patch just below the sloping deck
            # fills the gap between the pieces without ever sticking up as a bump.
            x, y = pos[nid]
            slope = max(abs(height[m] - height[nid]) / max(L, 0.1) for m, L in adj[nid])
            wide = max(main_at[nid])
            cap = Point(x, y).buffer(wide / 2, quad_segs=4)
            top = height[nid] - 0.03 - slope * wide / 2
            # ...and below every other deck it reaches under.
            for j in deck_tree.query(cap):
                wj, kj = deck_way[j]
                a, b = bridges[wj]["nodes"][kj], bridges[wj]["nodes"][kj + 1]
                if abs(height[a] - height[nid]) > 1.5 and abs(height[b] - height[nid]) > 1.5:
                    continue
                part = deck_polys[j][0].intersection(cap)
                if part.is_empty or part.area < 0.05:
                    continue
                L2 = max(math.dist(pos[a], pos[b]) ** 2, 1e-6)
                for poly in polygons(part):
                    for px, py in poly.exterior.coords:
                        u = ((px - pos[a][0]) * (pos[b][0] - pos[a][0]) + (py - pos[a][1]) * (pos[b][1] - pos[a][1])) / L2
                        top = min(top, height[a] + (height[b] - height[a]) * max(0.0, min(1.0, u)) - 0.03)
            flat_polygon(mesh, "bridge", "asphalt", cap, top)
            flat_polygon(mesh, "world", "collision", cap, top, chunk=(0, 0))
            if height[nid] > RAIL_FROM:
                ring = cap.exterior
                near = unary_union([deck_polys[j][0] for j in deck_tree.query(cap.buffer(3.0))
                                    if abs(DECK_PIECES[j][1] - height[nid]) < 1.6]
                                   + [patches[j][0].buffer(-0.1) for j in patch_tree.query(cap.buffer(3.0))
                                      if patches[j][2] != nid and abs(patches[j][1] - height[nid]) < 1.6])
                # Not in the notch between two decks, where it would stick out into the road.
                rail_along(mesh, ring, lambda q: top, near.buffer(0.7).buffer(-0.65), None)
    # Where the road changes width, walls on the same side end apart: join them up.
    for nid, ends in edge_ends.items():
        for i in range(len(ends)):
            for j in range(i):
                (p, hp, out), (q, hq, _) = ends[i], ends[j]
                if not 0.15 < math.dist(p, q) < 2.6:
                    continue
                line = LineString([p, q])
                on_road = road_at(line, hp, 0.3)
                if on_road.intersection(line).length < 0.5 * line.length:
                    rail_quads(mesh, p, q, hp, hq, (q[1] - p[1], p[0] - q[0]))
    # Any wall end still standing loose next to another gets joined to it.
    lines = [LineString([p, q]) for p, q, *_ in RAILS]
    tree = STRtree(lines)
    loose = []
    for i, (p, q, hp, hq) in enumerate(RAILS):
        for e, he in ((p, hp), (q, hq)):
            if not any(j != i and lines[j].distance(Point(e)) < 0.25 and abs(RAILS[j][2] - he) < 1.5 for j in tree.query(Point(e).buffer(0.3))):
                loose.append((e, he))
    loose_tree = STRtree([Point(e) for e, _ in loose])
    sealed = 0
    for i, (e, he) in enumerate(loose):
        for j in sorted(loose_tree.query(Point(e).buffer(2.4)), key=lambda j: math.dist(e, loose[j][0])):
            f, hf = loose[j]
            if j <= i or abs(hf - he) > 1.0 or math.dist(e, f) < 0.2:
                continue
            line = LineString([e, f])
            on_road = road_at(line, he, 0.5)
            if on_road.intersection(line).length < 0.3 * line.length:
                rail_quads(mesh, e, f, he, hf, (f[1] - e[1], e[0] - f[0]))
                sealed += 1
                break
    print(f"  {len(RAILS)} pieces of bridge wall, {sealed} loose ends joined")
    # Where a sidewalk ends, close it off from its kerb to its parapet.
    mids = [Point((e[0][0] + e[1][0]) / 2, (e[0][1] + e[1][1]) / 2) for e, *_ in walk_ends]
    mid_tree = STRtree(mids)
    for i, (ends, hh, along, wi) in enumerate(walk_ends):
        if any(j != i and mids[j].distance(mids[i]) < 0.6 and abs(walk_ends[j][1] - hh) < 0.5
               for j in mid_tree.query(mids[i].buffer(0.7))):
            continue
        line = LineString(ends)
        on_road = unary_union([deck_polys[j][0] for j in deck_tree.query(line)
                               if deck_way[j][0] != wi and abs(DECK_PIECES[j][1] - hh) < 1.6])
        if on_road.intersection(line).length < 0.4:      # not across a ramp that joins here
            rail_quads(mesh, ends[0], ends[1], hh, hh, along, base=0.0)
    # Burrard Bridge's art-deco towers sit at the middle of the main span.
    for h in bridges:
        if h["tags"].get("name") == "Burrard Street Bridge":
            pts = [pos[n] for n in h["nodes"]]
            ls = LineString(pts)
            if ls.length < 200:
                continue
            for frac in (0.4, 0.6):
                p = ls.interpolate(frac, normalized=True)
                q = ls.interpolate(min(1.0, frac + 0.01), normalized=True)
                dx, dy = q.x - p.x, q.y - p.y
                L = math.hypot(dx, dy) or 1
                info["landmarks"].append({"key": "burrard_tower", "name": "Burrard Bridge",
                                          "pos": [p.x, -p.y], "dir": [dx / L, -dy / L],
                                          "deck": BRIDGE_CAP_WATER, "width": road_width(h["tags"])})
            break


RAILS = []  # every plain wall built: (from, to, deck height at each)


def rail_quads(mesh, p, q, hp, hq, out, base=-0.02):
    """A concrete wall from p to q standing on the deck: both faces and the top. `out` is the
    (x, y) direction off the deck."""
    RAILS.append((tuple(p), tuple(q), hp, hq))
    m = math.hypot(*out) or 1.0
    ox, oy = out[0] / m * RAIL[0], out[1] / m * RAIL[0]
    a0, a1 = (p[0] - ox, p[1] - oy), (q[0] - ox, q[1] - oy)
    for (c0, c1), n in (((p, q), (ox, 0.0, -oy)), ((a0, a1), (-ox, 0.0, oy))):
        face = (g3(*c0, hp + base), g3(*c1, hq + base), g3(*c1, hq + RAIL[1]), g3(*c0, hp + RAIL[1]))
        n = tuple(v / RAIL[0] for v in n)
        quad_auto(mesh, "bridge", "bridge_concrete", *face, n)
        quad_auto(mesh, "world", "collision", *face, n, chunk=(0, 0))
    quad_auto(mesh, "bridge", "railing", g3(*p, hp + RAIL[1]), g3(*q, hq + RAIL[1]),
              g3(*a1, hq + RAIL[1]), g3(*a0, hp + RAIL[1]), (0.0, 1.0, 0.0))
    # Closed ends: a wall is solid, not two sheets with a slot between them.
    L = math.dist(p, q) or 1.0
    ax, ay = (q[0] - p[0]) / L, (q[1] - p[1]) / L
    for c0, c1, h, k in ((p, a0, hp, -1.0), (q, a1, hq, 1.0)):
        face = (g3(*c0, h + base), g3(*c1, h + base), g3(*c1, h + RAIL[1]), g3(*c0, h + RAIL[1]))
        quad_auto(mesh, "bridge", "bridge_concrete", *face, (ax * k, 0.0, -ay * k))
        quad_auto(mesh, "world", "collision", *face, (ax * k, 0.0, -ay * k), chunk=(0, 0))


def rail_along(mesh, line, height_at, opening, out):
    """Walls along a deck edge, except inside `opening`. Without `out`, away from the
    middle of a ring (a junction's round patch)."""
    rest = line
    if not opening.is_empty:
        # Another deck only brushing this edge is no reason for a slit in the wall.
        inside, deep = line.intersection(opening), opening.buffer(-0.4)
        gone = [g for g in getattr(inside, "geoms", [inside])
                if g.geom_type == "LineString" and (g.length > min(0.9, line.length * 0.6) or g.intersects(deep))]
        if gone:
            rest = line.difference(unary_union(gone).buffer(0.01))
    if rest.geom_type == "MultiLineString":
        rest = linemerge(rest)
    for part in getattr(rest, "geoms", [rest]):
        if part.is_empty or part.length < 0.1:
            continue
        if part.length < 1.4 and part.length < 0.5 * line.length and out is not None:
            m, k = part.interpolate(0.5, normalized=True), 1.0 / (math.hypot(*out) or 1.0)
            if opening.buffer(0.3).contains(Point(m.x + out[0] * k * 1.2, m.y + out[1] * k * 1.2)):
                continue  # a crumb left where decks join, with road beyond it: in the way
        c = list(part.coords)
        for p, q in zip(c[:-1], c[1:]):
            if math.dist(p, q) < 0.02:
                continue
            hp, hq = height_at(p), height_at(q)
            # A little overlap, so there's no pinhole where two pieces meet at an angle.
            e = 0.35 / math.dist(p, q)
            p, q = ((p[0] - (q[0] - p[0]) * e, p[1] - (q[1] - p[1]) * e), (q[0] + (q[0] - p[0]) * e, q[1] + (q[1] - p[1]) * e))
            if max(hp, hq) < RAIL_FROM:
                continue
            o = out
            if o is None:
                m = line.centroid
                o = ((p[0] + q[0]) / 2 - m.x, (p[1] + q[1]) / 2 - m.y)
            rail_quads(mesh, p, q, hp, hq, o)


def bridge_side(mesh, x0, y0, x1, y1, ox0, oy0, ox1, oy1, w, h0, h1, thick, side, out):
    """A raised sidewalk and a concrete parapet along one side of a bridge piece.
    (ox, oy) is the offset from the centreline to the left deck edge at each end."""
    inward = (-out[0], 0.0, -out[2])

    def at(f, k):
        if k == 0:
            return x0 + side * ox0 * f, y0 + side * oy0 * f
        return x1 + side * ox1 * f, y1 + side * oy1 * f

    half = w / 2
    f_in = 1.0
    f_par = (half + SIDEWALK - PARAPET[0]) / half
    f_out = (half + SIDEWALK) / half
    top0, top1 = h0 + KERB, h1 + KERB
    cap0, cap1 = top0 + PARAPET[1], top1 + PARAPET[1]
    # Kerb face (solid), sidewalk, parapet inside face (solid), parapet top, outside face.
    kerb = (g3(*at(f_in, 0), h0), g3(*at(f_in, 1), h1), g3(*at(f_in, 1), top1), g3(*at(f_in, 0), top0))
    quad_auto(mesh, "bridge", "bridge_concrete", *kerb, inward)
    quad_auto(mesh, "world", "collision", *kerb, inward, chunk=(0, 0))
    walk = (g3(*at(f_in, 0), top0), g3(*at(f_in, 1), top1), g3(*at(f_par, 1), top1), g3(*at(f_par, 0), top0))
    quad_auto(mesh, "bridge", "pavement", *walk, (0.0, 1.0, 0.0))
    quad_auto(mesh, "world", "collision", *walk, (0.0, 1.0, 0.0), chunk=(0, 0))
    wall = (g3(*at(f_par, 0), top0), g3(*at(f_par, 1), top1), g3(*at(f_par, 1), cap1), g3(*at(f_par, 0), cap0))
    quad_auto(mesh, "bridge", "bridge_concrete", *wall, inward)
    quad_auto(mesh, "world", "collision", *wall, inward, chunk=(0, 0))
    quad_auto(mesh, "bridge", "railing", g3(*at(f_par, 0), cap0), g3(*at(f_par, 1), cap1),
              g3(*at(f_out, 1), cap1), g3(*at(f_out, 0), cap0), (0.0, 1.0, 0.0))
    quad_auto(mesh, "bridge", "bridge_concrete", g3(*at(f_out, 0), h0 - thick), g3(*at(f_out, 1), h1 - thick),
              g3(*at(f_out, 1), cap1), g3(*at(f_out, 0), cap0), out)
    quad_auto(mesh, "bridge", "bridge_concrete", g3(*at(f_in, 0), h0 - thick), g3(*at(f_in, 1), h1 - thick),
              g3(*at(f_out, 1), h1 - thick), g3(*at(f_out, 0), h0 - thick), (0.0, -1.0, 0.0))


_ROAD_INDEX = {}


def near_road(pt, gap):
    """Whether a ground point is within `gap` metres of a road (index built once)."""
    polys, tree = _ROAD_INDEX["polys"], _ROAD_INDEX["tree"]
    return any(polys[j].distance(pt) < gap for j in tree.query(pt.buffer(gap)))


# Every piece of bridge deck [(polygon, height)].
DECK_PIECES = []


def lower_deck(shape, top, clear=None):
    """Whether another deck passes under `shape` below a pier whose top is at `top`
    (with `clear`: only if it's within that many metres of the top)."""
    if "decks" not in _ROAD_INDEX:
        _ROAD_INDEX["decks"] = STRtree([d for d, _ in DECK_PIECES])
    for j in _ROAD_INDEX["decks"].query(shape):
        d, h = DECK_PIECES[j]
        if h < top - 0.6 and (clear is None or h > top - clear) and d.intersects(shape):
            return True
    return False


def bent_pier(mesh, R, x, y, w, top, fx, fy):
    """A bridge pier like the real concrete ones: a cap beam across under the deck on two
    columns (one, for narrow decks). Columns that would stand in a road below are left
    out; if none can stand, there's no pier."""
    rx, ry = -fy, fx  # across the bridge
    cap = 1.3
    offs = [0.0] if w < 11 else [-(w / 2 - 2.2), w / 2 - 2.2]
    cols = [(x + rx * o, y + ry * o) for o in offs]
    cols = [c for c in cols if not near_road(Point(c), 1.2) and not lower_deck(Point(c).buffer(1.4), top)]
    if not cols or top - cap < 2.0:
        return
    beam = LineString([(x - rx * (w / 2 + 0.5), y - ry * (w / 2 + 0.5)), (x + rx * (w / 2 + 0.5), y + ry * (w / 2 + 0.5))])
    if lower_deck(beam.buffer(0.9), top, clear=cap + 4.5):
        return  # the beam would hang too low over a road passing underneath
    pier_box(mesh, x, y, w + 1.0, 1.8, top - cap, top, fx, fy)
    for cx, cy in cols:
        pier_box(mesh, cx, cy, 1.7, 1.7, -SEAWALL_DEPTH, top - cap + 0.05, fx, fy, solid=True)


def pier_box(mesh, x, y, along_w, across_w, y0, y1, fx, fy, solid=False):
    # A box whose long side runs across the bridge. Solid ones get collision walls.
    rx, ry = -fy, fx
    hw, hl = across_w / 2, along_w / 2
    corners = [(x - fx * hw - rx * hl, y - fy * hw - ry * hl), (x + fx * hw - rx * hl, y + fy * hw - ry * hl),
               (x + fx * hw + rx * hl, y + fy * hw + ry * hl), (x - fx * hw + rx * hl, y - fy * hw + ry * hl)]
    ring = Polygon(corners)
    ring = orient(ring, 1.0)
    walls(mesh, "bridge", "bridge_concrete", ring.exterior, y0, y1)
    if solid:
        walls(mesh, "world", "collision", ring.exterior, max(y0, -1.0), y1, chunk=(0, 0))
        BUILT.append((Polygon(corners).buffer(0), 0.0, y1))  # viewpoints must see past it


# --- buildings ----------------------------------------------------------------

def default_height(tags, area, downtown):
    b = tags.get("building", "yes")
    if b in ("house", "detached", "semidetached_house", "terrace", "bungalow"):
        return 8.0
    if b in ("garage", "garages", "shed", "kiosk", "hut", "cabin", "toilets"):
        return 3.5
    if b in ("church", "cathedral"):
        return 16.0
    if b in ("industrial", "warehouse", "service"):
        return 9.0
    if b in ("stadium",):
        return 30.0
    if b in ("hotel",):
        return 30.0 if downtown else 16.0
    if b in ("office",):
        return 32.0 if downtown else 14.0
    if b in ("apartments", "residential"):
        return 24.0 if downtown and area > 500 else 13.0
    if area < 200:
        return 7.0
    if area < 800:
        return 12.0
    return 26.0 if downtown else 15.0


def wall_material(tags, height, cx, cy, heritage_pts, rng):
    """Facade texture + tint, named "<texture>_<tint>" (see scripts/vancouver.gd)."""
    b = tags.get("building", "yes")
    pick = rng.choice
    if b in ("house", "detached", "semidetached_house", "terrace", "bungalow"):
        return pick(["siding_blue", "siding_yellow", "siding_grey", "siding_green", "siding_white"])
    if b in ("industrial", "warehouse", "service", "garage", "garages", "shed"):
        return "metal"
    near_heritage = any(math.hypot(cx - x, cy - y) < 520 for x, y in heritage_pts)
    if near_heritage and height < 32:
        return pick(["brick_red", "brick_red", "brick_dark", "brick_heritage", "office_sand"])
    residential = b in ("apartments", "residential", "dormitory")
    if height >= 40:
        if residential:
            return pick(["condo_teal", "condo_teal", "condo_blue", "condo_white"])
        return pick(["curtain_teal", "curtain_blue", "curtain_dark", "condo_teal", "curtain_teal"])
    if height >= 18:
        if residential:
            return pick(["condo_teal", "grid_concrete", "walkup_cream", "condo_white", "office_white"])
        return pick(["office_white", "office_sand", "ribbon_grey", "grid_concrete", "curtain_blue"])
    if residential:
        return pick(["walkup_cream", "walkup_pink", "walkup_mint", "walkup_grey", "brick_red"])
    return pick(["office_sand", "walkup_cream", "brick_red", "ribbon_grey", "office_white"])


def building_height(tags, area, downtown):
    h = parse_float(tags.get("height"))
    lv = parse_float(tags.get("building:levels"))
    if h is None and lv is not None:
        h = lv * FLOOR + (1.0 if lv > 2 else 0.5)
    if h is None:
        h = default_height(tags, area, downtown)
    mh = parse_float(tags.get("min_height"))
    ml = parse_float(tags.get("building:min_level"))
    if mh is None and ml is not None:
        mh = ml * FLOOR
    return max(h, 2.5), (mh or 0.0)


def build_buildings(mesh, P, raw, land, heritage_pts, info, shop_zone):
    rng = random.Random(1999)
    shop_tree = STRtree(polygons(shop_zone)) if not shop_zone.is_empty else None
    shop_polys = polygons(shop_zone)

    def on_shop_street(poly):
        if shop_tree is None:
            return False
        return any(shop_polys[j].intersects(poly) for j in shop_tree.query(poly))

    senakw_pt = P.xy(*SENAKW)
    downtown_pt = P.xy(-123.1190, 49.2840)
    outlines, parts = [], []
    for ar in raw["areas"]:
        if ar["kind"] not in ("building", "part"):
            continue
        t = ar["tags"]
        if t.get("building") in ("roof", "carport") or t.get("building:part") == "roof":
            continue
        if t.get("building") == "construction" and not ("height" in t or "building:levels" in t):
            continue  # unfinished, and we wouldn't know how tall to draw it
        if t.get("location") == "underground":
            continue
        try:
            layer = int(float(t.get("layer", "0")))
        except ValueError:
            layer = 0
        if layer < 0:
            continue
        for o, holes in ar["polys"]:
            if len(o) < 4:
                continue
            poly = Polygon(P.pts(o), [P.pts(hh) for hh in holes if len(hh) >= 4]).buffer(0)
            if poly.is_empty or not P.box.contains(poly.representative_point()):
                continue
            poly = poly.simplify(0.3, preserve_topology=True)
            (outlines if ar["kind"] == "building" else parts).append((poly, t))

    part_tree = STRtree([p for p, _ in parts]) if parts else None
    used_parts = set()
    hidden = []
    landmark_by_poly = {}
    for i, (poly, t) in enumerate(outlines):
        name = t.get("name")
        if name in LANDMARK_BUILDINGS:
            landmark_by_poly[i] = LANDMARK_BUILDINGS[name]
            c = poly.centroid
            h, _ = building_height(t, poly.area, True)
            info["landmarks"].append({
                "key": LANDMARK_BUILDINGS[name]["key"], "name": name, "pos": [c.x, -c.y],
                "height": h, "footprint": [[x, -y] for x, y in orient(polygons(poly)[0], 1.0).exterior.coords]
                if polygons(poly) else [],
            })

    count = 0
    outline_tree = STRtree([p for p, _ in outlines])
    skip = set()
    for i, (poly, t) in enumerate(outlines):
        if i in skip:
            continue
        for j in outline_tree.query(poly):
            if j <= i or j in skip:
                continue
            other = outlines[j][0]
            inter = poly.intersection(other).area
            if inter > 0.8 * min(poly.area, other.area):
                # Keep the one with more information (a name or a height).
                tj = outlines[j][1]
                if ("height" in tj or "building:levels" in tj or "name" in tj) and not (
                        "height" in t or "building:levels" in t or "name" in t):
                    skip.add(i)
                    break
                skip.add(j)
    print("  duplicate outlines dropped:", len(skip))

    for i, (poly, t) in enumerate(outlines):
        if i in skip:
            continue
        lm = landmark_by_poly.get(i)
        inside_parts = []
        if part_tree is not None:
            for j in part_tree.query(poly):
                if poly.contains(parts[j][0].representative_point()):
                    inside_parts.append(j)
        if lm and lm["replace"]:
            used_parts.update(inside_parts)
            hidden.append(poly)
            continue
        c = poly.centroid
        downtown = math.dist((c.x, c.y), downtown_pt) < 900
        shops = on_shop_street(poly) and t.get("building") not in (
            "house", "detached", "industrial", "warehouse", "garage", "garages", "shed")
        name = t.get("name") or ""
        if name.startswith("Tower ") and math.dist((c.x, c.y), senakw_pt) < 300:
            # Senakw: the Squamish Nation towers at the south end of the Burrard Bridge.
            # The game models these itself (scripts/landmarks.gd _senakw_tower), with
            # their faceted glass, orange balconies and trigons, from this footprint.
            h, _ = building_height(t, poly.area, True)
            try:
                levels = int(float(t.get("building:levels", "0")))
            except ValueError:
                levels = 0
            fp = polygons(poly)[0]
            info["landmarks"].append({
                "key": "senakw_tower", "name": name, "pos": [c.x, -c.y], "height": h,
                "levels": levels or round(h / 3.0),
                "footprint": [[x, -y] for x, y in orient(fp, 1.0).exterior.coords][:-1],
            })
            hidden.append(poly)
            count += 1
            continue
        if inside_parts:
            # Detailed 3D-building data exists: draw the parts instead of the outline.
            used_parts.update(inside_parts)
            bh, _ = building_height(t, poly.area, downtown)
            tallest = max(building_height(parts[j][1], parts[j][0].area, downtown)[0] for j in inside_parts)
            mat = wall_material(t, max(bh, tallest), c.x, c.y, heritage_pts, rng)
            if lm and lm.get("material"):
                mat = lm["material"]
            ground_cover = unary_union([parts[j][0] for j in inside_parts
                                        if building_height(parts[j][1], parts[j][0].area, downtown)[1] < 1.5])
            if ground_cover.is_empty or ground_cover.area < 0.6 * poly.area:
                # The 3D parts don't reach the ground (only upper floors were mapped):
                # draw the building's outline underneath so nothing floats.
                lowest = min(building_height(parts[j][1], parts[j][0].area, downtown)[1] for j in inside_parts)
                under = lowest if lowest >= 3.0 else bh
                extrude(mesh, poly, 0.0, max(under, 3.0), mat, "roof", shops=shops)
                count += 1
            for j in inside_parts:
                pp, pt = parts[j]
                ph, pmin = building_height(pt, pp.area, downtown)
                extrude(mesh, pp, pmin, ph, mat, (lm or {}).get("roof", "roof"), shops=shops and pmin < 0.5)
                count += 1
            continue
        h, mh = building_height(t, poly.area, downtown)
        mat = wall_material(t, h, c.x, c.y, heritage_pts, rng)
        roof = "roof"
        if lm:
            mat = lm.get("material", mat)
            roof = lm.get("roof", roof)
        flat = t.get("roof:shape", "flat") == "flat"
        extrude(mesh, poly, mh, h, mat, roof, shops=shops and not lm, rooftop=flat and h >= 20 and not lm)
        count += 1
    for j, (pp, pt) in enumerate(parts):
        if j in used_parts:
            continue
        if any(hp.contains(pp.representative_point()) for hp in hidden):
            continue
        c = pp.centroid
        ph, pmin = building_height(pt, pp.area, True)
        extrude(mesh, pp, pmin, ph, wall_material(pt, ph, c.x, c.y, heritage_pts, rng), "roof")
        count += 1
    print("  buildings drawn:", count)


# Bridge ways (densified), node positions and deck heights, for the traffic road graph.
BRIDGE_DATA = {}
BRIDGE_LAMPS = []          # [x, z, yaw, height] lamps standing on bridge sidewalks
SIDEWALK = 2.0             # bridge sidewalks: width, kerb height, parapet
KERB = 0.18
RAIL = (0.3, 1.1)           # plain walls on the other deck edges: thickness, height
RAIL_FROM = 0.7             # decks lower than this need none
SOLID_BELOW = 2.6           # decks with less room than this underneath stand on solid ground
PARAPET = (0.3, 1.0)       # thickness, height above the sidewalk
NO_DRESS_NEAR = 20.0       # metres around ramp junctions left plain (things merge there)
DRESS_TYPES = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
               "residential", "motorway_link", "trunk_link", "primary_link", "secondary_link",
               "tertiary_link"}
# Bridge deck pieces [(x, y, height, dir x, dir y, width)], for map viewpoints.
BRIDGE_SAMPLES = []
# Bridge deck footprints [(polygon, lowest deck height)], filled by build_bridges, so
# buildings under a bridge (pump stations, sheds) stop below the deck.
DECKS = []
_deck_tree = None


def under_deck_limit(poly):
    """Highest a building under a bridge may reach, or None if it isn't under one."""
    global _deck_tree
    if not DECKS:
        return None
    if _deck_tree is None:
        _deck_tree = STRtree([d for d, _ in DECKS])
    lim = None
    for j in _deck_tree.query(poly):
        d, low = DECKS[j]
        overlap = d.intersection(poly).area
        if overlap > 0.25 * poly.area or overlap > 40.0:
            lim = low if lim is None else min(lim, low)
    return None if lim is None else lim - 1.6


# Every extruded building [(polygon, base, top)], for sight lines (compute_views).
BUILT = []
CUT_BACK = []  # areas taken off buildings to clear a street


# Streets traffic drives on, with a little room each side: buildings are cut back from them.
_STREET_ROOM = {}


def set_street_room(drivable, P):
    polys = [LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2 + 0.6, quad_segs=3, cap_style=2)
             for h in drivable if h["tags"].get("highway") in TRAFFIC_ROADS
             and h["tags"].get("covered", "no") == "no" and len(h["coords"]) >= 2]
    _STREET_ROOM["polys"], _STREET_ROOM["tree"] = polys, STRtree(polys)


def clear_of_streets(poly, base, top):
    """The part of a building that doesn't stand in a street (some mapped buildings span
    one, or overlap it a little), or in a bridge deck passing at its height."""
    cut = []
    if base < 5.0 and _STREET_ROOM:
        cut += [_STREET_ROOM["polys"][j] for j in _STREET_ROOM["tree"].query(poly)]
    if DECK_PIECES:
        lower_deck(poly, 0.0)  # makes sure the index exists
        for j in _ROAD_INDEX["decks"].query(poly):
            d, h = DECK_PIECES[j]
            if base < h + 5.0 and top > h - 1.6:
                cut.append(d.buffer(0.8))
    cut = [c for c in cut if c.intersects(poly)]
    if not cut:
        return poly
    out = poly.difference(unary_union(cut)).buffer(-0.4).buffer(0.4, join_style=2)
    return unary_union([g for g in polygons(out) if g.area > 12.0]) if not out.is_empty else out


def fit_arena(info):
    """How far the arena's oval model has to shrink to stand clear of the viaducts and
    streets that hug the real building (scripts/landmarks.gd _arena uses "fit")."""
    for lm in info["landmarks"]:
        if lm["key"] != "arena" or len(lm.get("footprint", [])) < 3:
            continue
        fp = np.array(lm["footprint"], float)
        seg = np.diff(fp, axis=0)
        k = int(np.hypot(seg[:, 0], seg[:, 1]).argmax())
        axis = seg[k] / np.hypot(*seg[k])
        across = np.array([-axis[1], axis[0]])
        c = np.array(lm["pos"])
        rx, ry = np.abs((fp - c) @ axis).max(), np.abs((fp - c) @ across).max()
        t = np.linspace(0, 2 * math.pi, 73)[:-1]
        blocks = [q for q in _STREET_ROOM["polys"] if q.distance(Point(c[0], -c[1])) < 130] \
            + [d.buffer(1.0) for d, _ in DECK_PIECES if d.distance(Point(c[0], -c[1])) < 130]
        blocks = unary_union(blocks)
        best = (0.0,)
        for fx in np.arange(1.0, 0.58, -0.04):
            for fy in np.arange(1.0, 0.58, -0.04):
                if fx * fy <= best[0]:
                    continue
                for sx in range(-20, 21, 4):
                    for sy in range(-20, 21, 4):
                        pts = c + axis * sx + across * sy + np.outer(np.cos(t) * rx * fx, axis) + np.outer(np.sin(t) * ry * fy, across)
                        if fx * fy > best[0] and not blocks.intersects(Polygon([(p[0], -p[1]) for p in pts])):
                            best = (fx * fy, fx, fy, sx, sy)
        if best[0]:
            lm["fit"] = [round(float(best[1]), 2), round(float(best[2]), 2)]
            lm["shift"] = [round(float(v), 1) for v in axis * best[3] + across * best[4]]
            print(f"  arena fitted between the streets: {lm['fit']} of its size, moved {lm['shift']} m")


def extrude(mesh, poly, base, top, wall_mat, roof_mat, shops=False, rooftop=False):
    before = poly.area
    lim0 = under_deck_limit(poly)
    poly = clear_of_streets(poly, base, top if lim0 is None else min(top, lim0))
    if poly.is_empty:
        return
    if before - poly.area > 1.0:
        CUT_BACK.append(before - poly.area)
    lim = under_deck_limit(poly)
    if lim is not None and top > lim:
        if lim - base < 2.5:
            return  # no room under the deck: leave it out rather than block the road
        top = lim
        rooftop = False
    if top - base < 0.5:
        return
    BUILT.append((poly, base, top))
    for p in polygons(poly):
        p = orient(p, 1.0)
        c = p.centroid
        chunk = (int(math.floor(c.x / CHUNK)), int(math.floor(-c.y / CHUNK)))
        layer = "bld"
        split = base
        if shops and base < 0.5 and top > STOREFRONT_HEIGHT + 2.0:
            # Ground floor of shopfronts, then the building's own facade above.
            split = STOREFRONT_HEIGHT
            for ring in [p.exterior] + list(p.interiors):
                walls(mesh, layer, "storefront", ring, base, split, chunk)
        for ring in [p.exterior] + list(p.interiors):
            walls(mesh, layer, wall_mat, ring, split, top, chunk)
        flat_polygon(mesh, layer, roof_mat, p, top, chunk)
        if rooftop and p.area > 250:
            # Mechanical penthouse on flat roofs: breaks up the skyline.
            box_poly = affinity.scale(p.minimum_rotated_rectangle, 0.34, 0.34, origin=c)
            if p.contains(box_poly):
                box_poly = orient(box_poly, 1.0)
                walls(mesh, layer, "roof_box", box_poly.exterior, top, top + 4.5, chunk)
                flat_polygon(mesh, layer, "roof", box_poly, top + 4.5, chunk)


# --- Granville strip and street lamps --------------------------------------------------

def granville_lines(P, drivable):
    lo, hi = GRANVILLE_STRIP
    lines = []
    for h in drivable:
        if h["tags"].get("name") != "Granville Street":
            continue
        pts = [P.xy(lon, lat) for lon, lat in h["coords"] if lo <= lat <= hi]
        if len(pts) >= 2:
            lines.append(LineString(pts))
    return lines


def facade_point(line, pt, setback):
    """Point on the building line beside a street, facing it, nearest to `pt`."""
    d = line.project(pt)
    on = line.interpolate(d)
    a, b = line.interpolate(max(0.0, d - 2)), line.interpolate(min(line.length, d + 2))
    tx, ty = b.x - a.x, b.y - a.y
    L = math.hypot(tx, ty) or 1.0
    tx, ty = tx / L, ty / L
    nx, ny = -ty, tx
    if (pt.x - on.x) * nx + (pt.y - on.y) * ny < 0:
        nx, ny = -nx, -ny
    return (on.x + nx * setback, on.y + ny * setback), (tx, ty), (-nx, -ny)


def build_strip(P, raw, drivable, info):
    """Neon signs and venue fronts on the Granville strip."""
    lines = granville_lines(P, drivable)
    if not lines:
        return
    strip = unary_union(lines)
    all_streets = [LineString(P.pts(h["coords"])) for h in drivable if len(h["coords"]) >= 2]
    street_tree = STRtree(all_streets)
    found = set()
    for t, lon, lat in raw["pois"]:
        name = t.get("name")
        if name in VENUES and name not in found:
            found.add(name)
            add_venue(P, info, name, Point(P.xy(lon, lat)), all_streets, street_tree)
    for ar in raw["areas"]:
        name = ar["tags"].get("name")
        if name in VENUES and name not in found:
            found.add(name)
            poly = Polygon(P.pts(ar["polys"][0][0])).buffer(0)
            add_venue(P, info, name, poly.representative_point(), all_streets, street_tree)
    # Generic neon blade signs every ~20 m down both sides of the strip.
    rng = random.Random(7)
    words = ["BAR", "HOTEL", "PIZZA", "LIQUOR", "TATTOO", "LOUNGE", "DINER", "CAFE", "PUB",
             "COCKTAILS", "LIVE", "KARAOKE", "SUSHI", "SHOES", "PAWN", "DONAIR", "NOODLES", "BILLIARDS"]
    for line in lines:
        d = 8.0
        while d < line.length - 8:
            for side in (1, -1):
                p = line.interpolate(d + rng.uniform(-4, 4))
                q = line.interpolate(min(line.length, d + 3))
                tx, ty = q.x - p.x, q.y - p.y
                L = math.hypot(tx, ty) or 1.0
                tx, ty = tx / L, ty / L
                nx, ny = -ty * side, tx * side
                fx, fy = p.x + nx * 11.0, p.y + ny * 11.0
                info["landmarks"].append({
                    "key": "neon", "name": "Granville neon", "pos": [fx, -fy],
                    "along": [tx, -ty], "out": [-nx, ny], "text": rng.choice(words),
                    "colour": rng.randrange(6), "height": rng.uniform(4.5, 9.0)})
            d += rng.uniform(16, 26)
    info["landmarks"].append({"key": "strip_banner", "name": "Granville Strip",
                              "pos": list(_mid(lines))})


def _mid(lines):
    longest = max(lines, key=lambda l: l.length)
    m = longest.interpolate(0.5, normalized=True)
    return (m.x, -m.y)


def add_venue(P, info, name, pt, streets, tree):
    line = streets[tree.nearest(pt)]
    style, text = VENUES[name]
    (fx, fy), (tx, ty), (ox, oy) = facade_point(line, pt, 11.0)
    info["landmarks"].append({"key": "venue", "name": name, "pos": [fx, -fy], "along": [tx, -ty],
                              "out": [ox, -oy], "style": style, "text": text})


TREE_GAP = 0.95           # metres between a trunk and the edge of the nearest lane


def clear_trees_off_roads(info, roads):
    """Drops the few street trees that stand on or against a lane (circuit barriers go along
    the lane edge, and a trunk inside them would be a nasty surprise)."""
    strips = []
    for a, b, hw, oneway, nf, nb, w, flat, *_ in roads["edges"]:
        pts = [(flat[i], flat[i + 2]) for i in range(0, len(flat), 3)]
        if max(flat[1::3]) < 1.5 and len(pts) > 1:
            strips.append(LineString(pts).buffer(w / 2 + TREE_GAP, cap_style=2))
    tree = STRtree(strips)
    before = len(info["trees"])
    info["trees"] = [t for t in info["trees"]
                     if not any(strips[j].contains(Point(t[0], t[1])) for j in tree.query(Point(t[0], t[1])))]
    print(f"  {before - len(info['trees'])} trees taken off the kerb")


def clear_lamps_off_roads(info, roads):
    """No lamp may stand in a road of the traffic graph at its own height, or have a
    road deck over it lower than its top (the game's road furniture test checks this)."""
    segs, lows, highs = [], [], []
    for e in roads["edges"]:
        pts = _polyline(e)
        for a, b in zip(pts[:-1], pts[1:]):
            segs.append(LineString([(a[0], a[2]), (b[0], b[2])]).buffer(e[6] / 2 + 0.3, quad_segs=2))
            lows.append(min(a[1], b[1]))
            highs.append(max(a[1], b[1]))
    tree = STRtree(segs)
    keep = []
    for l in info["lamps"]:
        y = l[3] if len(l) > 3 else 0.0
        pt = Point(l[0], l[1])
        bad = any(segs[j].contains(pt) and lows[j] - 2.5 < y + 8.0 and highs[j] + 2.5 > y
                  for j in tree.query(pt))
        if not bad:
            keep.append(l)
    print(f"  lamps: {len(info['lamps']) - len(keep)} left out (in a road or under a deck)")
    info["lamps"] = keep


def build_lamps(P, drivable, land, info, R=None):
    """Street lamps along the main roads, both sides, every ~32 m, never standing in a
    road (near junctions the spot beside one street can be in another)."""
    lamps = []
    r_polys = polygons(R.buffer(0.4)) if R is not None else []
    r_tree = STRtree(r_polys) if r_polys else None
    for h in drivable:
        if h["tags"].get("highway") not in ("primary", "secondary", "tertiary", "trunk"):
            continue
        line = LineString(P.pts(h["coords"]))
        w = road_width(h["tags"]) / 2 + 1.2
        d = 10.0
        while d < line.length - 5:
            p = line.interpolate(d)
            q = line.interpolate(min(line.length, d + 2))
            tx, ty = q.x - p.x, q.y - p.y
            L = math.hypot(tx, ty) or 1.0
            for side in (1, -1):
                nx, ny = -ty / L * side, tx / L * side
                x, y = p.x + nx * w, p.y + ny * w
                if P.box.contains(Point(x, y)) and not (r_tree is not None and any(
                        r_polys[j].contains(Point(x, y)) for j in r_tree.query(Point(x, y)))):
                    # yaw so the lamp arm reaches over the road
                    lamps.append([round(x, 1), round(-y, 1), round(math.atan2(-nx, ny), 2)])
            d += 32.0
    land_tree = STRtree(polygons(land))
    pl = polygons(land)
    info["lamps"] = [l for l in lamps if any(pl[j].contains(Point(l[0], -l[1])) for j in land_tree.query(Point(l[0], -l[1])))]
    info["lamps"] += BRIDGE_LAMPS
    print("  street lamps:", len(info["lamps"]), f"({len(BRIDGE_LAMPS)} on bridges)")


# --- trees, names, spawn ------------------------------------------------------------

# City street trees (outside parks and woods): OSM maps nearly every one of Vancouver's
# street trees, which crowds downtown with far more than you notice there. Keep one per
# CITY_TREE_SPACING metres, none right at the kerb; parks and woods keep every tree.
CITY_TREE_SPACING = 28.0
CITY_TREE_KERB = 1.6      # metres clear of the road surface
PARK_MARGIN = 6.0         # trees this close to a park count as park trees


def build_trees(P, raw, land, R, wood, info, green=None):
    blocked = unary_union([R.buffer(0.5)])
    kerb = unary_union([R.buffer(CITY_TREE_KERB)])
    kerb_tree = STRtree(polygons(kerb)) if not kerb.is_empty else None
    parks = unary_union([g for g in (wood, green) if g is not None and not g.is_empty]).buffer(PARK_MARGIN)
    park_polys = polygons(parks)
    park_tree = STRtree(park_polys) if park_polys else None

    def in_park(pt):
        return park_tree is not None and any(park_polys[j].contains(pt) for j in park_tree.query(pt))

    def at_kerb(pt):
        return kerb_tree is not None and any(kerb_tree.geometries[j].contains(pt) for j in kerb_tree.query(pt))
    tree = STRtree(polygons(blocked)) if not blocked.is_empty else None
    land_tree = STRtree(polygons(land))
    pl = polygons(land)

    def ok(x, y):
        pt = Point(x, y)
        if not any(pl[j].contains(pt) for j in land_tree.query(pt)):
            return False
        if tree is not None:
            for j in tree.query(pt):
                if tree.geometries[j].contains(pt):
                    return False
        return True

    kept_city = {}  # grid cell -> [(x, y)] of kept city trees, for the spacing rule
    cell = CITY_TREE_SPACING
    park_n = city_n = dropped = 0
    for lon, lat in raw["trees"]:
        x, y = P.xy(lon, lat)
        if not ok(x, y):
            continue
        pt = Point(x, y)
        if not in_park(pt):
            if at_kerb(pt):
                dropped += 1
                continue
            cx, cy = int(x // cell), int(y // cell)
            near = any(math.dist((x, y), q) < CITY_TREE_SPACING
                       for i in (-1, 0, 1) for j in (-1, 0, 1) for q in kept_city.get((cx + i, cy + j), []))
            if near:
                dropped += 1
                continue
            kept_city.setdefault((cx, cy), []).append((x, y))
            city_n += 1
        else:
            park_n += 1
        info["trees"].append([round(x, 1), round(-y, 1), round(random.uniform(0.8, 1.2), 2), 0])
    print(f"  trees: {park_n} in parks, {city_n} on city streets ({dropped} street trees left out)")
    # Forest: jittered grid inside woods (most of Stanley Park).
    step = 13.0
    for poly in polygons(wood):
        x0, y0, x1, y1 = poly.bounds
        y = y0
        while y < y1:
            x = x0
            while x < x1:
                px, py = x + random.uniform(0, step), y + random.uniform(0, step)
                if poly.contains(Point(px, py)) and ok(px, py):
                    info["trees"].append([round(px, 1), round(-py, 1), round(random.uniform(1.2, 2.0), 2), 1])
                x += step
            y += step


def spawn_point(P, raw, drivable):
    # On Water Street in Gastown, a block east of the Steam Clock, facing it.
    clock = next(((lon, lat) for t, lon, lat in raw["pois"] if t.get("name") == "Gastown Steam Clock"), None)
    cx, cy = P.xy(*clock)
    best = None
    for h in drivable:
        if h["tags"].get("name") != "Water Street":
            continue
        ls = LineString(P.pts(h["coords"]))
        d = ls.project(Point(cx, cy))
        for off in (70.0, -70.0):
            q = ls.interpolate(d + off)
            if math.dist((q.x, q.y), (cx, cy)) > 55 and (best is None or q.x > best[0][0]):
                best = ((q.x, q.y), ls)
    (sx, sy), ls = best
    fx, fy = cx - sx, cy - sy
    L = math.hypot(fx, fy)
    return {"pos": [sx, -sy], "dir": [fx / L, -fy / L]}


def rainbow_crosswalk(P, drivable):
    davie = [h for h in drivable if h["tags"].get("name") == "Davie Street"]
    bute = [h for h in drivable if h["tags"].get("name") == "Bute Street"]
    dn = {n for h in davie for n in h["nodes"]}
    for h in bute:
        for nid, c in zip(h["nodes"], h["coords"]):
            if nid in dn:
                x, y = P.xy(*c)
                arms = []
                for hh in davie + bute:
                    ids = hh["nodes"]
                    if nid not in ids:
                        continue
                    k = ids.index(nid)
                    for j in (k - 1, k + 1):
                        if 0 <= j < len(ids):
                            ox, oy = P.xy(*hh["coords"][j])
                            L = math.hypot(ox - x, oy - y) or 1
                            arms.append([(ox - x) / L, -(oy - y) / L, road_width(hh["tags"])])
                return {"pos": [x, -y], "arms": arms}
    return {"pos": [0, 0], "arms": []}


# --- glTF writing -------------------------------------------------------------

MAT_COLORS = {
    "asphalt": (0.16, 0.16, 0.17), "cobble": (0.45, 0.3, 0.24), "path": (0.62, 0.6, 0.56), "sand": (0.86, 0.78, 0.6),
    "forest": (0.2, 0.3, 0.14), "grass": (0.3, 0.5, 0.22), "pavement": (0.5, 0.5, 0.48),
    "seawall": (0.45, 0.44, 0.42), "concrete": (0.6, 0.6, 0.58), "bridge_concrete": (0.6, 0.6, 0.58), "railing": (0.4, 0.42, 0.44),
    "roof": (0.3, 0.3, 0.32), "white": (0.92, 0.92, 0.9), "copper": (0.35, 0.6, 0.5),
    "roof_box": (0.55, 0.55, 0.55), "storefront": (0.35, 0.33, 0.32),
    "line_yellow": (0.95, 0.75, 0.1), "line_white": (0.9, 0.9, 0.9),
}


def write_glb(mesh, path):
    gltf = pygltflib.GLTF2(scene=0, scenes=[pygltflib.Scene(nodes=[])])
    blob = bytearray()
    materials = {}

    def mat_index(name):
        if name not in materials:
            col = MAT_COLORS.get(name, (0.7, 0.7, 0.7))
            gltf.materials.append(pygltflib.Material(
                name=name, pbrMetallicRoughness=pygltflib.PbrMetallicRoughness(
                    baseColorFactor=[*col, 1.0], metallicFactor=0.0, roughnessFactor=0.9)))
            materials[name] = len(gltf.materials) - 1
        return materials[name]

    def add_view(arr, target):
        nonlocal blob
        while len(blob) % 4:
            blob.append(0)
        off = len(blob)
        b = arr.tobytes()
        blob.extend(b)
        gltf.bufferViews.append(pygltflib.BufferView(buffer=0, byteOffset=off, byteLength=len(b), target=target))
        return len(gltf.bufferViews) - 1

    def accessor(arr, ctype, typ, target, minmax=False):
        view = add_view(arr, target)
        acc = pygltflib.Accessor(bufferView=view, componentType=ctype, count=len(arr), type=typ)
        if minmax:
            acc.min = arr.min(axis=0).tolist()
            acc.max = arr.max(axis=0).tolist()
        gltf.accessors.append(acc)
        return len(gltf.accessors) - 1

    groups = defaultdict(list)
    for (chunk, layer, mat), d in mesh.data.items():
        groups[(chunk, layer)].append((mat, d))
    total_tris = 0
    for (chunk, layer), mats in sorted(groups.items()):
        prims = []
        for mat, d in sorted(mats, key=lambda m: m[0]):
            p = np.asarray(d["p"], dtype=np.float32)
            n = np.asarray(d["n"], dtype=np.float32)
            u = np.asarray(d["u"], dtype=np.float32)
            # Merge identical vertices so the file stays small.
            key = np.concatenate([p, n, u], axis=1)
            uniq, inv = np.unique(key, axis=0, return_inverse=True)
            inv = inv.reshape(-1).astype(np.uint32)
            total_tris += len(inv) // 3
            prims.append(pygltflib.Primitive(
                attributes=pygltflib.Attributes(
                    POSITION=accessor(np.ascontiguousarray(uniq[:, 0:3]), pygltflib.FLOAT, "VEC3",
                                      pygltflib.ARRAY_BUFFER, True),
                    NORMAL=accessor(np.ascontiguousarray(uniq[:, 3:6]), pygltflib.FLOAT, "VEC3",
                                    pygltflib.ARRAY_BUFFER),
                    TEXCOORD_0=accessor(np.ascontiguousarray(uniq[:, 6:8]), pygltflib.FLOAT, "VEC2",
                                        pygltflib.ARRAY_BUFFER)),
                indices=accessor(inv, pygltflib.UNSIGNED_INT, "SCALAR", pygltflib.ELEMENT_ARRAY_BUFFER),
                material=mat_index(mat)))
        if layer == "world":
            name = "world_collision-colonly"
        else:
            suffix = "-col" if layer == "bld" else ""
            name = f"{layer}_{chunk[0]}_{chunk[1]}{suffix}"
        gltf.meshes.append(pygltflib.Mesh(name=name.split("-")[0], primitives=prims))
        gltf.nodes.append(pygltflib.Node(name=name, mesh=len(gltf.meshes) - 1))
        gltf.scenes[0].nodes.append(len(gltf.nodes) - 1)
    gltf.buffers.append(pygltflib.Buffer(byteLength=len(blob)))
    gltf.set_binary_blob(bytes(blob))
    gltf.save_binary(path)
    print(f"  {path}: {len(gltf.nodes)} nodes, {total_tris} triangles, {len(blob) / 1e6:.1f} MB")


if __name__ == "__main__":
    build(sys.argv[1], sys.argv[2])
