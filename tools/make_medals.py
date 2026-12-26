"""Builds races/medals.json: bronze, silver and gold times for every race (for circuits, a lap).

They come from an AI driving each race alone, on empty streets, in three cars. It's the same
driver as the opponents, so rebuild these after changing the races, the cars or the driving:

        python3 tools/make_medals.py lines /tmp/medals            (racing lines for Blitz)
        run() { godot --headless --fixed-fps 60 --path . -- --autotest --only=medal_time \\
                --folder=/tmp/medals --car=$1 --level=$2 --races=$3; }
        run 3 2 blitz; run 3 2 checkpoint; run 3 2 circuit    (car 3: Cypress, on Legendary)
        run 8 2 circuit; run 0 1 circuit                      (Fiamma; Cascade, Professional)
        python3 tools/make_medals.py times /tmp/medals

Then check that they still make sense: --only=medal.
"""
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import race_lines  # noqa: E402

RACES = os.path.join(HERE, "..", "races")
MODES = ("blitz", "checkpoint", "circuit")


def load(mode):
    return json.load(open(os.path.join(RACES, mode + ".json")))


def lines(folder):
    """Racing lines for the Blitz races, which don't have any opponents to need them."""
    # You may go either way up any street, so the driver does too.
    g = race_lines.OpenGraph(json.load(open(os.path.join(HERE, "..", "map", "roads.json"))))
    race_lines.GATE_NEAR = 13.0  # as near as you have to pass them
    os.makedirs(folder, exist_ok=True)
    for r in load("blitz"):
        gates = [(*c["pos"], True if c["on_bridge"] else None) for c in r["checkpoints"]]
        (x, z), (dx, dz) = r["start"]["pos"], r["start"]["dir"]
        best = None
        for s in g.main:
            p = g.pts(s)
            e = g.e[s[0]]
            cum = e["cum"] if s[1] > 0 else e["len"] - e["cum"][::-1]
            for at in np.arange(1.0, max(e["len"] - 1.0, 1.1), 3.0):
                a, b = (np.array([np.interp(at + k, cum, p[:, i]) for i in (0, 2)]) for k in (-1, 1))
                m = math.dist(a, b) or 1.0
                off = math.dist((a + b) / 2, (x, z)) + 15.0 * (1.0 - ((b - a) / m) @ (dx, dz))
                if best is None or off < best[0]:
                    best = (off, s, float(at))
        made = race_lines.build(g, best[1], best[2], gates)
        json.dump([{"gates": ln["gates"], "points": [[round(float(v), 2) for v in p] for p in ln["points"]]}
                   for ln in made], open(os.path.join(folder, r["id"] + ".json"), "w"))
        print(f"{r['name']:<18} start {best[0]:.0f} m off, " + ", ".join(f"{ln['metres'] / 1000:.1f} km" for ln in made))


# What the solo times are multiplied by for bronze, silver and gold.
#
# Circuits have no traffic, so the drivers' laps are what you're up against: gold is a little
# off a Legendary Fiamma, silver a little off a Legendary Cypress, bronze a Professional Cascade.
CIRCUIT = [("Cascade_Professional", 1.03), ("Cypress_Legendary", 1.05), ("Fiamma_Legendary", 1.05)]
# Out in the traffic the same drivers take 14 to 25% longer (--only=pace --checkpoint), so
# gold is about what the quickest car on a Legendary grid manages. Blitz has no racing line to
# learn from and a choice of routes, so there's more room.
CHECKPOINT = (1.6, 1.32, 1.15)
BLITZ = (2.1, 1.6, 1.3)
# Two of the Blitz races have a checkpoint off the traffic streets, so nobody can drive them for us:
# they're timed at the speed of a race through the same kind of streets.
LIKE = {"gastown_getaway": ("strip_night", 0.9), "bridge_run": ("false_creek_loop", 1.0),
        "senakw_commute": ("senakw_commute", 0.92)}  # it set off from the next street, a bit nearer


def times(folder):
    def got(who, mode):
        return json.load(open(os.path.join(folder, f"times_{who}_{mode}.json")))
    out = {}
    laps = [(got(who, "circuit"), k) for who, k in CIRCUIT]
    for r in load("circuit"):
        out[r["id"]] = [round(t[r["id"]] * k) for t, k in laps]
    solo = got("Cypress_Legendary", "checkpoint")
    for r in load("checkpoint"):
        out[r["id"]] = [round(solo[r["id"]] * k) for k in CHECKPOINT]
    solo = got("Cypress_Legendary", "blitz")
    metres = {r["id"]: r["route_m"] for r in load("blitz")}
    for r in load("blitz"):
        t = solo[r["id"]]
        if r["id"] in LIKE:
            other, pace = LIKE[r["id"]]
            t = solo[other] * metres[r["id"]] / metres[other] / pace
        out[r["id"]] = [min(round(t * k), r["time_limit"] - 5) for k in BLITZ]
    with open(os.path.join(RACES, "medals.json"), "w") as f:
        json.dump(out, f, indent=1)
    for mode in MODES:
        for r in load(mode):
            m = r.get("lap_m", r.get("route_m"))
            print(f"{mode:<11}{r['name']:<22}" + "   ".join(f"{t // 60}:{t % 60:02d}" for t in out[r["id"]])
                  + f"   gold at {m / out[r['id']][2] * 2.237:.0f} mph"
                  + (f", limit {r['time_limit'] // 60}:{r['time_limit'] % 60:02d}" if mode == "blitz" else ""))


if __name__ == "__main__":
    {"lines": lines, "times": times}[sys.argv[1]](sys.argv[2])
