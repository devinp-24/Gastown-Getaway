"""Pulls Vancouver's bus stops and bus routes out of an OpenStreetMap extract, for tools/make_jobs.py.

Usage:  python3 tools/osm_buses.py Vancouver.osm.pbf build/buses.pkl
(map data (c) OpenStreetMap contributors, ODbL)
"""
import pickle
import sys

import osmium

SOUTH, NORTH, WEST, EAST = 49.24, 49.32, -123.27, -123.09


class Stops(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.stops, self.routes = {}, []

    def node(self, n):
        t = n.tags
        if (t.get("highway") == "bus_stop" or t.get("public_transport") == "platform") and n.location.valid() \
                and SOUTH < n.location.lat < NORTH and WEST < n.location.lon < EAST:
            self.stops[n.id] = (n.location.lon, n.location.lat, t.get("name", ""))

    def relation(self, r):
        if r.tags.get("route") in ("bus", "trolleybus"):
            self.routes.append({"ref": r.tags.get("ref", ""), "name": r.tags.get("name", ""),
                                "members": [(m.type, m.ref) for m in r.members]})


class Ways(osmium.SimpleHandler):
    def __init__(self, need):
        super().__init__()
        self.need, self.ways = need, {}

    def way(self, w):
        if w.id in self.need:
            self.ways[w.id] = [(n.location.lon, n.location.lat) for n in w.nodes if n.location.valid()]


if __name__ == "__main__":
    a = Stops()
    a.apply_file(sys.argv[1])
    b = Ways({ref for r in a.routes for kind, ref in r["members"] if kind == "w"})
    b.apply_file(sys.argv[1], locations=True)
    pickle.dump({"stops": a.stops, "routes": a.routes, "ways": b.ways}, open(sys.argv[2], "wb"))
    print(f"{len(a.stops)} stops, {len(a.routes)} routes")
