"""Step 1 of the map import: pull everything the game needs for downtown
Vancouver out of an OpenStreetMap extract and save it as a compact pickle.

Usage:  python3 tools/osm_extract.py Vancouver.osm.pbf build/osm_raw.pkl

Get the extract from https://download.bbbike.org/osm/bbbike/Vancouver/
(map data (c) OpenStreetMap contributors, ODbL).
"""
import pickle
import sys

import osmium

# Downtown peninsula, Stanley Park, False Creek and its south shore.
# West edge reaches past Siwash Rock so all of Stanley Park Drive is on the map.
SOUTH, NORTH, WEST, EAST = 49.262, 49.317, -123.1655, -123.095
MARGIN = 0.004  # keep ways that start just outside, so roads reach the edge

DRIVABLE = {
    "motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
    "secondary", "secondary_link", "tertiary", "tertiary_link", "residential",
    "unclassified", "living_street", "service", "pedestrian", "busway", "track",
}
PATHS = {"footway", "cycleway", "path", "bridleway"}
GREEN = {
    ("leisure", "park"), ("leisure", "garden"), ("leisure", "pitch"), ("leisure", "golf_course"),
    ("leisure", "playground"), ("landuse", "grass"), ("landuse", "recreation_ground"),
    ("landuse", "cemetery"), ("landuse", "meadow"), ("natural", "grassland"),
    ("natural", "scrub"), ("landuse", "village_green"), ("landuse", "flowerbed"),
}
KEEP_TAGS = (
    "name", "highway", "bridge", "tunnel", "layer", "lanes", "oneway", "building",
    "height", "building:levels", "min_height", "building:min_level", "roof:shape",
    "amenity", "tourism", "historic", "man_made", "leisure", "natural", "landuse",
    "place", "railway", "public_transport", "area", "covered", "location", "level",
)


def inside(lat, lon, m=MARGIN):
    return SOUTH - m <= lat <= NORTH + m and WEST - m <= lon <= EAST + m


def tags_of(t):
    return {k: t.get(k) for k in KEEP_TAGS if k in t}


def ring_coords(ring):
    return [(n.location.lon, n.location.lat) for n in ring]


class Extract(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.highways = []   # drivable roads and paths (lines)
        self.coast = []      # natural=coastline lines
        self.areas = []      # buildings, parts, green, wood, water, beach
        self.trees = []      # (lon, lat)
        self.places = []     # (name, kind, lon, lat)
        self.pois = []       # named points: (tags, lon, lat)
        self.signals = {}    # node id -> "traffic_signals" | "stop" | "give_way"

    def node(self, n):
        if not n.location.valid() or not inside(n.location.lat, n.location.lon, 0.0):
            return
        t = n.tags
        if t.get("highway") in ("traffic_signals", "stop", "give_way"):
            self.signals[n.id] = t.get("highway")
        if t.get("natural") == "tree":
            self.trees.append((n.location.lon, n.location.lat))
        if "place" in t and "name" in t:
            self.places.append((t["name"], t["place"], n.location.lon, n.location.lat))
        if "name" in t or t.get("man_made") == "clock":
            self.pois.append((tags_of(t), n.location.lon, n.location.lat))

    def way(self, w):
        t = w.tags
        hw = t.get("highway")
        coast = t.get("natural") == "coastline"
        if not (hw in DRIVABLE or hw in PATHS or coast):
            return
        try:
            coords = [(n.location.lon, n.location.lat) for n in w.nodes]
            ids = [n.ref for n in w.nodes]
        except osmium.InvalidLocationError:
            return
        if not any(inside(lat, lon) for lon, lat in coords):
            return
        if coast:
            self.coast.append(coords)
        else:
            self.highways.append({"id": w.id, "tags": tags_of(t), "coords": coords, "nodes": ids})

    def area(self, a):
        t = a.tags
        kind = None
        if "building" in t and t.get("building") != "no":
            kind = "building"
        elif "building:part" in t:
            kind = "part"
        elif t.get("natural") == "water" or t.get("water") or t.get("landuse") == "basin":
            kind = "water"
        elif t.get("natural") in ("wood",) or t.get("landuse") == "forest":
            kind = "wood"
        elif t.get("natural") in ("beach", "sand"):
            kind = "beach"
        elif any((k, t.get(k)) in GREEN for k in ("leisure", "landuse", "natural")):
            kind = "green"
        elif "name" in t and ("tourism" in t or "historic" in t or "amenity" in t):
            kind = "poi_area"
        if kind is None:
            return
        try:
            polys = []
            for outer in a.outer_rings():
                o = ring_coords(outer)
                holes = [ring_coords(i) for i in a.inner_rings(outer)]
                polys.append((o, holes))
        except osmium.InvalidLocationError:
            return
        if not polys or not any(inside(lat, lon) for lon, lat in polys[0][0]):
            return
        tags = tags_of(t)
        if kind == "part":
            tags["building:part"] = t.get("building:part")
        self.areas.append({
            "id": a.orig_id(), "from_way": a.from_way(), "kind": kind,
            "tags": tags, "polys": polys,
        })


def main():
    src, dst = sys.argv[1], sys.argv[2]
    if len(sys.argv) > 3:  # another area: south north west east
        global SOUTH, NORTH, WEST, EAST
        SOUTH, NORTH, WEST, EAST = map(float, sys.argv[3:7])
    h = Extract()
    h.apply_file(src, locations=True)
    data = {
        "bbox": (SOUTH, NORTH, WEST, EAST),
        "highways": h.highways, "coast": h.coast, "areas": h.areas,
        "trees": h.trees, "places": h.places, "pois": h.pois, "signals": h.signals,
    }
    with open(dst, "wb") as f:
        pickle.dump(data, f)
    kinds = {}
    for a in h.areas:
        kinds[a["kind"]] = kinds.get(a["kind"], 0) + 1
    print(f"highways {len(h.highways)}  coast {len(h.coast)}  trees {len(h.trees)}  "
          f"places {len(h.places)}  pois {len(h.pois)}  signals {len(h.signals)}  areas {kinds}")


if __name__ == "__main__":
    main()
