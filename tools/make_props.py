#!/usr/bin/env python3
"""Street furniture you can knock over: newspaper boxes, mailboxes, bins, hydrants, parking
meters and signs. Writes map/props.json.

    python3 tools/make_props.py            (after tools/build_city.py)

Everything goes at the kerb of a street that already has lamps, in line with them, so it's on
a sidewalk that's known to be there and clear of buildings. Nothing stands in a road, near a
junction (traffic light poles, turning cars), on a bridge, or against a tree or a lamp.
"""
import json, math, random, sys
from collections import defaultdict

KINDS = ["news", "mail", "bin", "hydrant", "meter", "sign"]
# Inside a landmark or a wall: what `--autotest --only=prop` reports.
BLOCKED = [(-886.0, 2728.9), (952.0, 315.1), (835.0, 2629.2), (834.8, 2634.7), (1923.2, 2876.9),
           (-1326.5, 2332.8), (1934.3, 1761.3), (1934.5, 1755.8), (918.2, 138.6), (1403.0, 2879.7),
           (1403.6, 2879.7), (1399.0, 2879.5)]
JUNCTION = 17.0   # keep this far from the ends of a street
CELL = 40.0

# `python3 tools/make_props.py west`: the same for the west side, into map/west_props.json.
WEST = sys.argv[1:] == ["west"]
city = json.load(open("map/west.json" if WEST else "map/vancouver.json"))
roads = json.load(open("map/west_roads.json" if WEST else "map/roads.json"))
rng = random.Random(1886)  # the year the city was founded (and burned down)

edges = []
for e in roads["edges"]:
    p = e[7]
    pts = [(p[i], p[i + 1], p[i + 2]) for i in range(0, len(p), 3)]
    cum = [0.0]
    for a, b in zip(pts, pts[1:]):
        cum.append(cum[-1] + math.hypot(b[0] - a[0], b[2] - a[2]))
    edges.append({"type": e[2], "w": e[6], "pts": pts, "cum": cum})

grid = defaultdict(set)
for i, e in enumerate(edges):
    for a, b in zip(e["pts"], e["pts"][1:]):
        n = max(1, int(math.hypot(b[0] - a[0], b[2] - a[2]) / 15))
        for k in range(n + 1):
            x, z = a[0] + (b[0] - a[0]) * k / n, a[2] + (b[2] - a[2]) * k / n
            grid[(int(x // CELL), int(z // CELL))].add(i)


def near_edges(x, z):
    cx, cz = int(x // CELL), int(z // CELL)
    return {i for dx in (-1, 0, 1) for dz in (-1, 0, 1) for i in grid.get((cx + dx, cz + dz), ())}


def project(e, x, z):
    """(distance, metres along, side: +1 right of travel, height) of the closest point."""
    best = None
    for (a, b, s) in zip(e["pts"], e["pts"][1:], e["cum"]):
        dx, dz = b[0] - a[0], b[2] - a[2]
        L2 = dx * dx + dz * dz
        if L2 < 1e-6:
            continue
        k = max(0.0, min(1.0, ((x - a[0]) * dx + (z - a[2]) * dz) / L2))
        qx, qz = a[0] + dx * k, a[2] + dz * k
        d = math.hypot(x - qx, z - qz)
        if best is None or d < best[0]:
            side = 1 if (x - a[0]) * -dz + (z - a[2]) * dx > 0 else -1
            best = (d, s + math.sqrt(L2) * k, side, a[1] + (b[1] - a[1]) * k)
    return best


def pose(e, s):
    """Point and direction `s` metres along."""
    for (a, b, c0, c1) in zip(e["pts"], e["pts"][1:], e["cum"], e["cum"][1:]):
        if s <= c1 or c1 == e["cum"][-1]:
            L = max(c1 - c0, 1e-6)
            k = (s - c0) / L
            return (a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k,
                    (b[0] - a[0]) / L, (b[2] - a[2]) / L)


taken = defaultdict(list)  # cell -> (x, z, clearance)


def claim(x, z, r):
    taken[(int(x // 10), int(z // 10))].append((x, z, r))


def free(x, z, r):
    cx, cz = int(x // 10), int(z // 10)
    return all(math.hypot(x - a, z - b) > r + q for dx in (-1, 0, 1) for dz in (-1, 0, 1)
               for a, b, q in taken.get((cx + dx, cz + dz), ()))


def clear_of_roads(x, z):
    for i in near_edges(x, z):
        d = project(edges[i], x, z)
        if d and d[0] < edges[i]["w"] / 2 + 0.35:
            return False
    return True


for t in city["trees"]:
    claim(t[0], t[1], 0.9)
for l in city["lamps"]:
    claim(l[0], l[1], 0.7)

out, counts, tried = [], defaultdict(int), 0


def put(kind, e, s, side, lat, spin=0.0, colour=0):
    """One thing at the kerb; False if there's no room."""
    global tried
    tried += 1
    if s < JUNCTION or s > e["cum"][-1] - JUNCTION:
        return False
    x, y, z, tx, tz = pose(e, s)
    if y > 0.2:
        return False
    px, pz = x + -tz * side * lat, z + tx * side * lat
    if not free(px, pz, 0.28) or not clear_of_roads(px, pz):
        return False
    # Facing the sidewalk, back to the traffic.
    yaw = math.atan2(-(-tz * side), -(tx * side)) + spin
    claim(px, pz, 0.28)
    out.append([KINDS.index(kind), round(px, 2), round(pz, 2), round(yaw, 2), colour])
    counts[kind] += 1
    return True


lamps = [l for l in city["lamps"] if len(l) < 4 or l[3] < 0.2]
if WEST:  # not in the woods
    lamps = [city["lamps"][i] for i in city["busy_lamps"]]
for l in lamps:
    best = None
    for i in near_edges(l[0], l[1]):
        d = project(edges[i], l[0], l[1])
        if d and d[0] < edges[i]["w"] / 2 + 6.0 and (best is None or d[0] - edges[i]["w"] / 2 < best[1][0] - edges[best[0]]["w"] / 2):
            best = (i, d)
    if best is None:
        continue
    e, (dist, s, side, h) = edges[best[0]], best[1]
    if h > 0.2:
        continue
    lat = min(dist, e["w"] / 2 + 0.85)
    busy = e["type"] in ("primary", "secondary", "tertiary")
    # What stands along this stretch: one or two groups between this lamp and the next.
    for ds in rng.sample([5.0, 9.0, 13.0, 17.0, 21.0, 25.0], 2 if busy else 1):
        at = s + ds
        r = rng.random()
        if r < 0.24:  # a row of newspaper boxes
            for k in range(rng.choice([2, 3, 4])):
                put("news", e, at + k * 0.62, side, lat, colour=rng.randrange(5))
        elif r < 0.36:
            put("mail", e, at, side, lat)
        elif r < 0.56:
            put("bin", e, at, side, lat)
        elif r < 0.68:
            put("hydrant", e, at, side, lat)
        elif r < 0.86:  # metered parking
            for k in range(rng.choice([2, 3])):
                put("meter", e, at + k * 5.5, side, e["w"] / 2 + 0.5)
        else:
            put("sign", e, at, side, lat, spin=math.pi / 2)

out = [p for p in out if all(math.hypot(p[1] - x, p[2] - z) > 0.5 for x, z in BLOCKED)]
json.dump({"kinds": KINDS, "props": out}, open("map/west_props.json" if WEST else "map/props.json", "w"), separators=(",", ":"))
print(f"  {len(out)} props from {len(lamps)} lamps ({tried} tried):", dict(counts))
