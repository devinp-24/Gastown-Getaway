"""Builds races/blitz.json: the Blitz races, with every checkpoint snapped onto a real road.

For each race, checkpoints are named by landmark key (from map/vancouver.json) or by
OpenStreetMap place name. Each one is moved to the nearest drivable road node. Then the
shortest road route between consecutive checkpoints is measured to set a fair time limit.

Usage:  python3 tools/make_races.py build/osm_raw.pkl map/vancouver.json races/blitz.json
"""
import heapq
import json
import math
import os
import pickle
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_city import DRIVABLE_FOR_RACES, Proj  # noqa: E402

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


def main(raw_path, map_json, out_path):
    raw = pickle.load(open(raw_path, "rb"))
    info = json.load(open(map_json))
    P = Proj(raw["bbox"])

    # Road graph in game coordinates (x, z).
    pos, adj, names, bridge_nodes = {}, {}, {}, set()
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

    def nearest(x, z, pool=None):
        pool = pool or network
        return min((n for n in pool if n in network), key=lambda n: (pos[n][0] - x) ** 2 + (pos[n][1] - z) ** 2)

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
            return nearest(cx, cz, street), label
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
            start = nearest(sx, sz)
        else:
            start, _ = resolve(r["start"])
        nodes = [start]
        labels = []
        for spec in r["checkpoints"]:
            n, label = resolve(spec)
            nodes.append(n)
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


if __name__ == "__main__":
    main(*sys.argv[1:4])
