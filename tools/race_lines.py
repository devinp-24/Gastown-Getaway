"""Racing lines for the AI opponents (races/lines/<race id>.json), worked out ahead of time
so the game only has to follow them.

For a race, given its start place and checkpoint positions:
  1. choose_start: a straight, wide enough piece of street for the starting grid.
  2. route: the quickest way through the checkpoints, in order, on the traffic road graph
     (map/roads.json), obeying one-way streets and never turning round. Doing it again
     with the street costs shuffled gives other sensible routes, so opponents split up.
  3. racing_line: smooth that route within the road's width, out-in-out through corners.

Each line is a list of points about STEP metres apart: [x, y, z, room left, room right],
the room being how far a car can move aside there and stay on the road.
"""
import heapq
import math
import random

import numpy as np

STEP = 4.0
EDGE_GAP = 1.5           # keep the car's middle this far inside the road's edge
CENTRE_BORROW = 1.0      # on two-way streets lines may lean this far over the middle
GATE_NEAR = 8.0          # a street this close to a checkpoint goes through it
RUN_OFF = 170.0          # keep going this far past the finish
GRID_BACK = 38.0         # room for the starting grid behind the line
GRID_ROW = 8.0
PACE = {"trunk": 24.0, "primary": 22.0, "secondary": 21.0, "tertiary": 19.0,
        "unclassified": 17.0, "residential": 16.0, "living_street": 9.0}
TURN_COST = 3.5          # seconds lost in a right-angle turn


class Graph:
    def __init__(self, roads):
        self.nodes = roads["nodes"]
        self.e = []
        self.leaving = {}
        for i, (a, b, hw, oneway, nf, nb, w, flat) in enumerate(roads["edges"]):
            pts = np.array(flat, float).reshape(-1, 3)
            seg = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 2]))
            cum = np.concatenate([[0.0], np.cumsum(seg)])
            self.e.append({"a": a, "b": b, "hw": hw, "nf": nf, "nb": nb, "w": w,
                           "pts": pts, "cum": cum, "len": float(cum[-1])})
            if nf > 0 and oneway != -1:
                self.leaving.setdefault(a, []).append((i, 1))
            if nb > 0 and oneway != 1:
                self.leaving.setdefault(b, []).append((i, -1))

        self.main = self._main_part()

    def _main_part(self):
        """Directed edges you can both get to and get away from (the biggest such set):
        a few mapped streets are cut off by bus-only or pedestrian blocks. Dead ends
        don't count either: nobody wants a three-point turn in a race."""
        ahead = {s: [o for o in self.leaving.get(self.end(s), []) if o[0] != s[0]]
                 for ss in self.leaving.values() for s in ss}
        back = {}
        for s, os_ in ahead.items():
            for o in os_:
                back.setdefault(o, []).append(s)

        def reach(s, step):
            seen, todo = {s}, [s]
            while todo:
                for o in step.get(todo.pop(), []):
                    if o not in seen:
                        seen.add(o)
                        todo.append(o)
            return seen
        best = set()
        for s in sorted(ahead, key=lambda s: -self.e[s[0]]["len"])[:12]:
            if s not in best:
                part = reach(s, ahead) & reach(s, back)
                best = part if len(part) > len(best) else best
        return best

    def on_main(self, i):
        return (i, 1) in self.main or (i, -1) in self.main

    def pts(self, s):
        p = self.e[s[0]]["pts"]
        return p if s[1] > 0 else p[::-1]

    def end(self, s):
        return self.e[s[0]]["b" if s[1] > 0 else "a"]

    def heading(self, s, at_end):
        p = self.pts(s)
        k = 0
        if at_end:
            p = p[::-1]
        while k + 1 < len(p) - 1 and math.dist(p[0][[0, 2]], p[k + 1][[0, 2]]) < 4.0:
            k += 1
        d = p[k + 1] - p[0] if not at_end else p[0] - p[k + 1]
        return math.atan2(d[2], d[0])

    def time(self, s):
        e = self.e[s[0]]
        v = PACE.get(e["hw"].replace("_link", ""), 16.0) * (0.8 if e["hw"].endswith("_link") else 1.0)
        return e["len"] / v

    def next(self, s):
        """(state, seconds lost turning) for each way on. No U-turns."""
        fwd = [o for o in self.leaving.get(self.end(s), []) if o[0] != s[0]]
        h0 = self.heading(s, True)
        out = []
        for o in fwd:
            d = abs((self.heading(o, False) - h0 + math.pi) % (2 * math.pi) - math.pi)
            out.append((o, TURN_COST * (d / (math.pi / 2)) ** 1.5 + (25.0 if d > 2.3 else 0.0)))
        return out


def gate_hits(g, gates):
    """edge -> [(gate index, distance along the edge)] for streets through each gate."""
    hits = {}
    for gi, (x, z, high) in enumerate(gates):
        for i, e in enumerate(g.e):
            if not g.on_main(i):
                continue
            p = e["pts"]
            a, b = p[:-1], p[1:]
            ab = b[:, [0, 2]] - a[:, [0, 2]]
            L2 = np.maximum((ab ** 2).sum(1), 1e-9)
            t = np.clip(((x - a[:, 0]) * ab[:, 0] + (z - a[:, 2]) * ab[:, 1]) / L2, 0, 1)
            d = np.hypot(a[:, 0] + ab[:, 0] * t - x, a[:, 2] + ab[:, 1] * t - z)
            k = int(d.argmin())
            y = a[k, 1] + (b[k, 1] - a[k, 1]) * t[k]
            if d[k] < GATE_NEAR and (y > 1.5) == high:
                hits.setdefault(i, []).append((gi, e["cum"][k] + math.sqrt(L2[k]) * t[k], float(d[k])))
    return hits


def route(g, start, s0, hits, n_gates, noise=0.0, seed=0):
    """Quickest list of directed edges from `start` (s0 metres along it) through every gate."""
    rng = random.Random(seed)
    mult = [1.0 + rng.uniform(0.0, noise) for _ in g.e] if noise else [1.0] * len(g.e)

    def passed(s, k, frm=-1.0):
        """Gates collected driving the whole of directed edge s with k already done."""
        here = [(gi, d if s[1] > 0 else g.e[s[0]]["len"] - d) for gi, d, _ in hits.get(s[0], [])]
        here.sort(key=lambda h: h[1])
        at = frm
        for gi, d in here:
            if gi == k and d > at:
                k += 1
                at = d
        return k

    first = (start, passed(start, 0, s0))
    dist, prev = {first: 0.0}, {}
    pq = [(0.0, 0, first)]
    n = 0
    while pq:
        d, _, st = heapq.heappop(pq)
        if d > dist[st]:
            continue
        if st[1] >= n_gates:
            path = [st[0]]
            while st in prev:
                st = prev[st]
                path.append(st[0])
            return d, path[::-1]
        for o, turn in g.next(st[0]):
            nst = (o, passed(o, st[1]))
            nd = d + turn + g.time(o) * mult[o[0]]
            if nd < dist.get(nst, 1e18):
                dist[nst] = nd
                prev[nst] = st
                n += 1
                heapq.heappush(pq, (nd, n, nst))
    return None, None


def run_off(g, path, metres):
    """Carry straight on past the last edge so finishers have somewhere to go."""
    s, run = path[-1], 0.0
    out = list(path)
    while run < metres:
        opts = g.next(s)
        if not opts:
            break
        s = min(opts, key=lambda o: o[1])[0]
        out.append(s)
        run += g.e[s[0]]["len"]
    return out


def centreline(g, path, s0, narrow=()):
    """Points of the route every STEP metres: x, y, z, low, high (where the middle of a car
    may go, metres right of the centreline), full low, full high (road edge to edge).
    `narrow`: [(x, z, radius)] where something stands in the road (Chinatown's gate) and
    cars must keep to the middle of their lane."""
    P, rows = [], []
    for k, s in enumerate(path):
        e = g.e[s[0]]
        p = g.pts(s)
        cum = e["cum"] if s[1] > 0 else e["len"] - e["cum"][::-1]
        lo_s = s0 if k == 0 else 0.0
        n = max(int(math.ceil((e["len"] - lo_s) / STEP)), 1)
        at = np.linspace(lo_s, e["len"], n + 1)[(0 if k == 0 else 1):]
        w = e["w"]
        mine, other = (e["nf"], e["nb"]) if s[1] > 0 else (e["nb"], e["nf"])
        full = max(w / 2 - EDGE_GAP, 0.3)
        split = -w / 2 + other * w / max(mine + other, 1)
        low = max(-full, split - CENTRE_BORROW) if other else -full
        low = min(low, full - 0.5)
        lane = split + w / max(mine + other, 1) / 2
        for a in at:
            P.append([np.interp(a, cum, p[:, i]) for i in range(3)])
            if any(math.hypot(P[-1][0] - nx, P[-1][2] - nz) < r for nx, nz, r in narrow):
                rows.append([lane - 0.1, lane + 0.1, lane - 0.2, lane + 0.2])
            else:
                rows.append([low, full, -full, full])
    return np.array(P), np.array(rows)


def _project(P, tang, Q, rows, win=9):
    """Signed distance right of the centreline for each point (nearest nearby segment)."""
    n = len(P)
    idx = np.arange(n)[:, None] + np.arange(-win, win)[None, :]
    idx = np.clip(idx, 0, n - 2)
    a, b = P[idx][:, :, [0, 2]], P[idx + 1][:, :, [0, 2]]
    ab = b - a
    L2 = np.maximum((ab ** 2).sum(2), 1e-9)
    q = Q[:, None, :]
    t = np.clip(((q - a) * ab).sum(2) / L2, 0, 1)
    c = a + ab * t[..., None]
    d = np.hypot(*(np.moveaxis(q - c, 2, 0)))
    k = d.argmin(1)
    r = np.arange(n)
    seg = idx[r, k]
    foot = c[r, k]
    v = ab[r, k] / np.sqrt(L2[r, k])[:, None]
    right = np.stack([-v[:, 1], v[:, 0]], 1)
    off = ((Q - foot) * right).sum(1)
    beyond = np.abs(off) < d[r, k] - 1e-6   # past a corner: use the plain distance
    off = np.where(beyond, np.sign(off + 1e-12) * d[r, k], off)
    y = P[seg, 1] + (P[np.minimum(seg + 1, n - 1), 1] - P[seg, 1]) * t[r, k]
    return off, foot, right, y, rows[seg]


def racing_line(P, rows, bias=0.35, iters=700):
    """Smooths a line within the road. `bias`: 0 hugs the left limit, 1 the right."""
    n = len(P)
    t = np.gradient(P[:, [0, 2]], axis=0)
    t /= np.maximum(np.hypot(t[:, 0], t[:, 1]), 1e-6)[:, None]
    right = np.stack([-t[:, 1], t[:, 0]], 1)
    o = rows[:, 0] + (rows[:, 1] - rows[:, 0]) * bias
    Q = P[:, [0, 2]] + right * o[:, None]
    home = Q[:3].copy()
    for it in range(iters):
        if it < iters * 0.3:       # first pull it tight...
            Q[1:-1] += 0.45 * ((Q[:-2] + Q[2:]) / 2 - Q[1:-1])
        else:                      # ...then spread each bend out as far as the road allows
            Q[2:-2] -= 0.055 * (Q[:-4] - 4 * Q[1:-3] + 6 * Q[2:-2] - 4 * Q[3:-1] + Q[4:])
            Q[1:-1] += 0.03 * ((Q[:-2] + Q[2:]) / 2 - Q[1:-1])
        Q[:3] = home
        if it % 5 == 4 or it == iters - 1:
            off, foot, rt, y, lim = _project(P, t, Q, rows)
            c = np.clip(off, lim[:, 0], lim[:, 1])
            m = np.abs(c - off) > 1e-6
            v = Q[m] - foot[m]
            L = np.maximum(np.hypot(v[:, 0], v[:, 1]), 1e-6)
            Q[m] = foot[m] + v / L[:, None] * np.abs(c[m])[:, None] * np.where(np.sign(c[m]) == np.sign(off[m]), 1, -1)[:, None]
    off, foot, rt, y, lim = _project(P, t, Q, rows)
    # Even spacing again.
    d = np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(Q, axis=0).T))])
    keep = np.concatenate([[True], np.diff(d) > 1e-3])
    d, Q, y, off, lim = d[keep], Q[keep], y[keep], off[keep], lim[keep]
    at = np.linspace(0, d[-1], int(round(d[-1] / STEP)) + 1)
    col = lambda v: np.interp(at, d, v)  # noqa: E731
    left = np.maximum(off - lim[:, 2], 0.0)
    rgt = np.maximum(lim[:, 3] - off, 0.0)
    return np.stack([col(Q[:, 0]), col(y), col(Q[:, 1]), col(left), col(rgt)], 1)


def curvature(L):
    a, b, c = L[:-4, [0, 2]], L[2:-2, [0, 2]], L[4:, [0, 2]]
    ab, bc, ac = (np.hypot(*(v - u).T) for u, v in ((a, b), (b, c), (a, c)))
    area = np.abs((b - a)[:, 0] * (c - a)[:, 1] - (b - a)[:, 1] * (c - a)[:, 0])
    k = np.zeros(len(L))
    k[2:-2] = 2 * area / np.maximum(ab * bc * ac, 1e-6)
    return k


def choose_start(g, x, z, hits, n_gates, clear):
    """(directed edge, metres along it) of the start line: near (x, z), with a straight,
    wide, unobstructed grid behind it, and a sensible way on to the first checkpoint."""
    best, best_cost = None, 1e18
    for i, e in enumerate(g.e):
        if e["pts"][:, 1].max() > 0.5 or e["w"] < 7.0 or e["hw"].endswith("_link"):
            continue
        near = np.hypot(e["pts"][:, 0] - x, e["pts"][:, 2] - z).min()
        if near > 450.0 or e["len"] < GRID_BACK + 16.0:
            continue
        for d in (1, -1):
            s = (i, d)
            if s not in g.main:
                continue
            p = g.pts(s)
            cum = e["cum"] if d > 0 else e["len"] - e["cum"][::-1]
            for line in np.arange(GRID_BACK + 8.0, e["len"] - 7.0, 6.0):
                a = np.array([np.interp(line - GRID_BACK, cum, p[:, 0]), np.interp(line - GRID_BACK, cum, p[:, 2])])
                b = np.array([np.interp(line, cum, p[:, 0]), np.interp(line, cum, p[:, 2])])
                if math.dist(a, b) < GRID_BACK * 0.985:
                    continue  # bent
                if not clear(a, b, e["w"] / 2 - 0.5):
                    continue
                away = math.dist(b, (x, z))
                if away > 450.0 or away > best_cost:
                    continue
                t, path = route(g, s, line, hits, n_gates)
                if t is None:
                    continue
                cost = away + 1.2 * t
                if cost < best_cost:
                    best, best_cost = (s, float(line)), cost
                break
    return best


def grid(g, s, line, n):
    """n grid places [x, z, heading], front to back, two abreast, behind the start line."""
    e = g.e[s[0]]
    p = g.pts(s)
    cum = e["cum"] if s[1] > 0 else e["len"] - e["cum"][::-1]
    out = []
    side = min(2.6, e["w"] / 2 - 1.6)
    for k in range(n):
        at = line - 5.0 - (k // 2) * GRID_ROW - (k % 2) * 2.5
        q0 = np.array([np.interp(at - 2, cum, p[:, i]) for i in (0, 2)])
        q1 = np.array([np.interp(at + 2, cum, p[:, i]) for i in (0, 2)])
        t = (q1 - q0) / math.dist(q0, q1)
        right = np.array([-t[1], t[0]])
        c = (q0 + q1) / 2 + right * side * (-1 if k % 2 == 0 else 1)
        out.append([round(float(c[0]), 2), round(float(c[1]), 2), round(math.atan2(-t[0], -t[1]), 4)])
    return out


def build(g, start, line, gates, variants=4, narrow=()):
    """Racing lines for `variants` routes. Returns [{points, gates, metres, finish}], best first."""
    hits = gate_hits(g, gates)
    lines, seen = [], []
    base, _ = route(g, start, line, hits, len(gates))
    for v in range(variants * 10):
        noise = 0.0 if v == 0 else 0.5 + 0.12 * (v % 6)
        _, path = route(g, start, line, hits, len(gates), noise, 100 + v)
        if path is None:
            return []
        cost = sum(g.time(s) for s in path)
        used = sum(g.e[s[0]]["len"] for s in path)
        shared = max((sum(g.e[s[0]]["len"] for s in set(path) & set(o)) / used for o in seen), default=0.0)
        # A new route has to differ from the others, without being a silly detour.
        if v and (cost > sum(g.time(s) for s in seen[0]) * 1.12
                  or shared > (0.8 if v < variants * 5 else 0.93)):
            continue
        seen.append(path)
        P, rows = centreline(g, run_off(g, path, RUN_OFF), line, narrow)
        for bias in ((0.35,) if v else (0.3, 0.6)):
            L = racing_line(P, rows, bias)
            at, idx = 0, []
            for gx, gz, _ in gates:      # where the line passes each gate, in order
                d = np.hypot(L[at:, 0] - gx, L[at:, 2] - gz)
                near = np.nonzero(d < 14.0)[0]
                if len(near) == 0:
                    raise ValueError(f"line misses the gate at {gx}, {gz} (closest {d.min():.1f} m)")
                k = near[0]
                while k + 1 < len(d) and d[k + 1] < d[k]:
                    k += 1
                at += int(k)
                idx.append(at)
            d = np.hypot(*np.diff(L[:, [0, 2]], axis=0).T)
            lines.append({"points": L, "gates": idx, "metres": float(d[:idx[-1]].sum())})
        if len(lines) >= variants:
            break
    return lines
