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
BRIDGE_SLOPE = 0.075
BRIDGE_CAP_WATER = 16.0
BRIDGE_CAP_LAND = 8.0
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
    """Triangulate a shapely Polygon (holes allowed) into an upward-facing surface."""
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
        a, b, c = (g3(q[0], q[1], h) for q in p)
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


def build(raw_path, out_dir):
    raw = pickle.load(open(raw_path, "rb"))
    P = Proj(raw["bbox"])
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
                      (green, "grass"), (base, "pavement")):
        chunked_flat(geom, mat)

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

    print("markings...")
    node_degree = defaultdict(int)
    for h in drivable + bridges:
        ids = h["nodes"]
        for i, nid in enumerate(ids):
            node_degree[nid] += 1 if i in (0, len(ids) - 1) else 2
    for h in drivable:
        t = h["tags"]
        hw = t.get("highway")
        if hw not in MAJOR and hw != "tertiary":
            continue
        pts = P.pts(h["coords"])
        ids = h["nodes"]
        oneway = t.get("oneway") in ("yes", "1", "-1")
        trims = [Point(pts[i]).buffer(11.0) for i, nid in enumerate(ids) if node_degree[nid] >= 3]
        line = LineString(pts)
        if trims:
            line = line.difference(unary_union(trims))
        w = road_width(t)
        for part in getattr(line, "geoms", [line]):
            if part.is_empty or part.length < 4:
                continue
            if oneway:
                lanes = max(2, int(round((w - 1) / 3.4)))
                for k in range(1, lanes):
                    off = -w / 2 + 0.5 + k * (w - 1) / lanes
                    dashed(mesh, part.offset_curve(off), "line_white")
            elif hw in MAJOR:
                for off in (-0.18, 0.18):
                    solid(mesh, part.offset_curve(off), "line_yellow")
            else:
                dashed(mesh, part, "line_yellow")

    print("bridges...")
    build_bridges(mesh, P, bridges, drivable, land, R, info)

    print("buildings...")
    places = [(n, k, *P.xy(lon, lat)) for n, k, lon, lat in raw["places"]]
    heritage_pts = [(x, y) for n, k, x, y in places if n in HERITAGE_PLACES]
    shop_zone = unary_union([LineString(P.pts(h["coords"])).buffer(road_width(h["tags"]) / 2 + 9.0)
                             for h in drivable if h["tags"].get("name") in SHOP_STREETS
                             and len(h["coords"]) >= 2]).buffer(0)
    build_buildings(mesh, P, raw, land, heritage_pts, info, shop_zone)
    build_strip(P, raw, drivable, info)
    build_lamps(P, drivable, land, info)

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

    build_trees(P, raw, land, R, wood, info)
    for h in drivable + bridges:
        name = h["tags"].get("name")
        if not name:
            continue
        ls = LineString(P.pts(h["coords"])).simplify(2.0)
        info["streets"].append({"name": name, "pts": [[round(x, 1), round(-y, 1)] for x, y in ls.coords]})
    info["spawn"] = spawn_point(P, raw, drivable)
    info["landmarks"].append({"key": "rainbow_crosswalk", "name": "Davie & Bute",
                              **rainbow_crosswalk(P, drivable)})

    os.makedirs(out_dir, exist_ok=True)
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


# --- bridges ----------------------------------------------------------------------

def densify(h, P, pos, step=20.0):
    """Split long bridge segments so the deck can ramp up and then run flat."""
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
    dist = {n: 0.0 for n in adj if n in ground_nodes}
    pq = [(0.0, n) for n in dist]
    heapq.heapify(pq)
    while pq:
        d, n = heapq.heappop(pq)
        if d > dist.get(n, 1e18):
            continue
        for m, L in adj[n]:
            nd = d + L
            if nd < dist.get(m, 1e18):
                dist[m] = nd
                heapq.heappush(pq, (nd, m))
    height = {n: min(comp[n][1], BRIDGE_SLOPE * dist.get(n, 1e9)) + DECK_LIFT for n in adj}

    thick = 1.1
    done_nodes = set()
    for h in bridges:
        ids = h["nodes"]
        w = road_width(h["tags"])
        for a, b in zip(ids[:-1], ids[1:]):
            (x0, y0), (x1, y1) = pos[a], pos[b]
            if not (P.box.contains(Point(x0, y0)) or P.box.contains(Point(x1, y1))):
                continue
            h0, h1 = height[a], height[b]
            dx, dy = x1 - x0, y1 - y0
            L = math.hypot(dx, dy)
            if L < 0.1:
                continue
            nx, ny = -dy / L * w / 2, dx / L * w / 2
            # Deck: top, both sides, underside.
            tl0, tr0 = g3(x0 + nx, y0 + ny, h0), g3(x0 - nx, y0 - ny, h0)
            tl1, tr1 = g3(x1 + nx, y1 + ny, h1), g3(x1 - nx, y1 - ny, h1)
            bl0, br0 = g3(x0 + nx, y0 + ny, h0 - thick), g3(x0 - nx, y0 - ny, h0 - thick)
            bl1, br1 = g3(x1 + nx, y1 + ny, h1 - thick), g3(x1 - nx, y1 - ny, h1 - thick)
            left = (nx / (w / 2), 0.0, -ny / (w / 2))
            right = (-left[0], 0.0, -left[2])
            quad_auto(mesh, "bridge", "asphalt", tr0, tr1, tl1, tl0, (0.0, 1.0, 0.0))
            quad_auto(mesh, "world", "collision", tr0, tr1, tl1, tl0, (0.0, 1.0, 0.0), chunk=(0, 0))
            quad_auto(mesh, "bridge", "bridge_concrete", tl0, tl1, bl1, bl0, left)
            quad_auto(mesh, "bridge", "bridge_concrete", tr0, tr1, br1, br0, right)
            quad_auto(mesh, "bridge", "bridge_concrete", bl0, bl1, br1, br0, (0.0, -1.0, 0.0))
            mid = Point((x0 + x1) / 2, (y0 + y1) / 2)
            over_water = not land.contains(mid)
            if over_water and min(h0, h1) > 2.0:
                # Railings so you don't fly off into False Creek too easily.
                for side, out in ((1, left), (-1, right)):
                    for inset, face in ((0.0, out), (0.3, (-out[0], 0.0, -out[2]))):
                        k = side * (1.0 - inset / (w / 2))
                        p0 = (x0 + nx * k, y0 + ny * k)
                        p1 = (x1 + nx * k, y1 + ny * k)
                        corners = (g3(*p0, h0), g3(*p1, h1), g3(*p1, h1 + 1.1), g3(*p0, h0 + 1.1))
                        quad_auto(mesh, "bridge", "railing", *corners, face)
                        quad_auto(mesh, "world", "collision", *corners, face, chunk=(0, 0))
            # Piers every ~45 m, except where they'd stand in a road below.
            n_piers = int(L // 45)
            for k in range(1, n_piers + 1):
                t = k / (n_piers + 1)
                px, py = x0 + dx * t, y0 + dy * t
                ph = h0 + (h1 - h0) * t - thick
                if ph < 3.0 or R.contains(Point(px, py)):
                    continue
                pier_box(mesh, px, py, min(w * 0.7, 6.0), 2.0, -SEAWALL_DEPTH, ph, dx / L, dy / L)
        for nid in ids:
            if nid in done_nodes or len(adj[nid]) < 2:
                continue
            done_nodes.add(nid)
            # Fill the gap where two deck pieces meet at an angle.
            x, y = pos[nid]
            cap = Point(x, y).buffer(w / 2, quad_segs=4)
            flat_polygon(mesh, "bridge", "asphalt", cap, height[nid] - 0.03)
            flat_polygon(mesh, "world", "collision", cap, height[nid] - 0.03, chunk=(0, 0))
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


def pier_box(mesh, x, y, along_w, across_w, y0, y1, fx, fy):
    # A box whose long side runs across the bridge.
    rx, ry = -fy, fx
    hw, hl = across_w / 2, along_w / 2
    corners = [(x - fx * hw - rx * hl, y - fy * hw - ry * hl), (x + fx * hw - rx * hl, y + fy * hw - ry * hl),
               (x + fx * hw + rx * hl, y + fy * hw + ry * hl), (x - fx * hw + rx * hl, y - fy * hw + ry * hl)]
    ring = Polygon(corners)
    ring = orient(ring, 1.0)
    walls(mesh, "bridge", "bridge_concrete", ring.exterior, y0, y1)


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
            h, _ = building_height(t, poly.area, True)
            extrude(mesh, poly, 0.0, h, "condo_senakw", "roof", rooftop=True)
            info["landmarks"].append({"key": "senakw_tower", "name": name, "pos": [c.x, -c.y], "height": h})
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


def extrude(mesh, poly, base, top, wall_mat, roof_mat, shops=False, rooftop=False):
    if top - base < 0.5:
        return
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


def build_lamps(P, drivable, land, info):
    """Street lamps along the main roads, both sides, every ~32 m."""
    lamps = []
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
                if P.box.contains(Point(x, y)):
                    # yaw so the lamp arm reaches over the road
                    lamps.append([round(x, 1), round(-y, 1), round(math.atan2(-nx, ny), 2)])
            d += 32.0
    land_tree = STRtree(polygons(land))
    pl = polygons(land)
    info["lamps"] = [l for l in lamps if any(pl[j].contains(Point(l[0], -l[1])) for j in land_tree.query(Point(l[0], -l[1])))]
    print("  street lamps:", len(info["lamps"]))


# --- trees, names, spawn ------------------------------------------------------------

def build_trees(P, raw, land, R, wood, info):
    blocked = unary_union([R.buffer(0.5)])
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

    for lon, lat in raw["trees"]:
        x, y = P.xy(lon, lat)
        if ok(x, y):
            info["trees"].append([round(x, 1), round(-y, 1), round(random.uniform(0.8, 1.2), 2), 0])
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
