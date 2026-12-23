#!/usr/bin/env python3
"""Makes every engine, motor, tyre, wind and crash sound in sounds/. Nothing is sampled from
real cars: engines come from tools/sound/engine_synth.c, which simulates each cylinder firing
into its own exhaust pipe; the rest is built here.

    python3 tools/make_sounds.py            all of it (needs gcc, numpy, scipy)
    python3 tools/make_sounds.py fiamma     one engine

Each engine is a set of seamless loops at a few speeds, on and off the throttle.
scripts/engine_voice.gd blends between them. sounds/engines.json says what speed each is.
"""
import json, os, subprocess, sys, wave
import numpy as np
from scipy.signal import resample_poly, butter, sosfilt, lfilter

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "sounds")
RATE = 32000
SYNTH = "/tmp/engine_synth"


def order(*cyl):
    """Firing angles from a firing order, evenly spaced."""
    a = [0.0] * len(cyl)
    for i, c in enumerate(cyl):
        a[c - 1] = i * 720.0 / len(cyl)
    return a


ODD = [0, 1] * 4
# speeds: where the loops are made, idle first, red line last. The rest are engine_synth.c's settings.
ENGINES = {
    # Everyday 2.5 litre four: quiet, a bit buzzy.
    "cascade": dict(speeds=[750, 1700, 2900, 4300, 6300], cyl=4, fire=order(1, 3, 4, 2), bank=[0] * 4, head=[.42, .5, .5, .42],
                    pipes=[3.3, 3.3], muffle=1500, boom=88, boom_db=4, drive=1.0, rough=.18, intake=.3, valves=.05, ring=0.2, bright=420, flow=0.35, edge=5),
    # Small turbo four with a sports exhaust: raspy.
    "kits": dict(speeds=[850, 1900, 3200, 4700, 6500], cyl=4, fire=order(1, 3, 4, 2), bank=[0] * 4, head=[.35, .46, .52, .38],
                 pipes=[2.3, 2.3], muffle=3200, boom=125, boom_db=5, drive=1.8, rough=.32, intake=.22, valves=.04, ring=0.28, vary=.1, extras=["turbo", "pops"], bright=240, flow=0.55, edge=9),
    # Big American V8. The crank makes each bank fire unevenly, and two separate exhausts let
    # you hear it: that's the rumble.
    "cruiser": dict(speeds=[650, 1400, 2400, 3700, 5900], cyl=8, fire=order(1, 8, 4, 3, 6, 5, 7, 2), bank=ODD,
                    head=[.62, .55, .74, .68, .9, .82, 1.05, .98], pipes=[2.7, 3.15], muffle=2300, boom=72, boom_db=5, drive=1.7,
                    rough=.28, intake=.2, valves=.03, ring=0.3, vary=.12, split=0.5, extras=["pops"], bright=260, flow=0.45, edge=9),
    # Twin-turbo V8 in a heavy SUV: the same uneven beat, softer and lower.
    "cypress": dict(speeds=[600, 1400, 2400, 3800, 6600], cyl=8, fire=order(1, 8, 4, 3, 6, 5, 7, 2), bank=ODD,
                    head=[.5, .46, .55, .52, .62, .6, .7, .68], pipes=[2.9, 3.05], muffle=1900, boom=80, boom_db=4, drive=1.4,
                    rough=.24, intake=.18, valves=.02, ring=0.25, vary=.08, split=0.35, extras=["turbo", "pops"], bright=320, flow=0.4, edge=7),
    # Turbo straight six: smooth, with a metallic edge as it climbs.
    "tantalus": dict(speeds=[750, 1700, 3000, 4600, 6900], cyl=6, fire=order(1, 5, 3, 6, 2, 4), bank=[0, 0, 0, 1, 1, 1],
                     head=[.45, .5, .55, .45, .5, .55], pipes=[2.5, 2.62], muffle=2900, boom=105, boom_db=5, drive=1.7,
                     rough=.24, intake=.24, valves=.03, ring=0.28, extras=["turbo", "pops"], bright=230, flow=0.5, edge=9),
    # Flat-plane V8 to 8,500: both banks fire evenly, hardly a muffler. It howls. Keep the pipes a
    # little unequal: all the same, it sings pure notes like a piano; too different, it growls.
    "fiamma": dict(speeds=[1000, 2200, 3700, 5600, 8500], cyl=8, fire=order(1, 5, 3, 7, 4, 8, 2, 6), bank=[0, 0, 0, 0, 1, 1, 1, 1],
                   head=[.41, .45, .42, .47, .40, .46, .43, .48], pipes=[2.2, 2.3], muffle=3900, boom=150, boom_db=3, drive=2.0,
                   rough=.3, intake=.3, valves=.035, ring=.26, sharp=1.2, vary=.12, split=.1, edge=10, bright=235, flow=.27, extras=["pops"]),
    # Sixteen cylinders and four turbos: a deep, dense roar and a lot of air.
    "velox": dict(speeds=[800, 1800, 3000, 4500, 6800], cyl=16,
                  fire=order(1, 14, 9, 4, 7, 12, 15, 6, 13, 8, 3, 16, 11, 2, 5, 10), bank=[0] * 8 + [1] * 8,
                  head=[.4, .48, .56, .64, .4, .48, .56, .64] * 2, pipes=[2.0, 2.2], muffle=2600, boom=85, boom_db=4, drive=1.2,
                  rough=.36, intake=0.35, valves=.03, ring=0.25, vary=.08, split=0.25, extras=["turbo", "pops"], bright=260, flow=0.8, edge=8),
    # Bus: a slow six-cylinder diesel with its clatter.
    "metro_bus": dict(speeds=[600, 950, 1350, 1750, 2300], cyl=6, fire=order(1, 5, 3, 6, 2, 4), bank=[0] * 6,
                      head=[.6, .7, .8, .8, .7, .6], pipes=[4.2, 4.2], muffle=1300, boom=62, boom_db=4, drive=1.6, rough=.3,
                      intake=.3, valves=.05, ring=0.25, knock=.5, vary=.09, extras=["turbo"], bright=300, flow=0.5, edge=5),
}
# Electric: loops at motor-tone frequencies (Hz). parts: [multiple, level on, level off].
MOTORS = {
    "galvani": dict(speeds=[70, 150, 300, 560, 950], hum=.5, whine=[[1, 1, .5], [1.5, .55, .1], [2, .5, .35], [3, .3, .1], [4.02, .1, .08], [6, .1, .1], [12, .03, .04]], air=.12, growl=.45),
    "blackcomb": dict(speeds=[50, 100, 190, 340, 560], hum=.7, whine=[[1, 1, .5], [2, .6, .4], [2.5, .25, .05], [3, .2, .15], [5, .1, .1], [8, .1, .12], [16, .025, .03]], air=.2, growl=.7),
}


def norm(x, peak=0.89, rms=None):
    x = x - x.mean()
    if rms:
        x = x * rms / (np.sqrt((x ** 2).mean()) + 1e-9)
        return peak * np.tanh(x / peak) if np.abs(x).max() > peak * .7 else x
    return x * peak / (np.abs(x).max() + 1e-9)


def save(name, x, loop=False):
    path = os.path.join(OUT, name + ".wav")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
    # Godot's import settings: compressed, and looping if it's a loop.
    imp = path + ".import"
    if not os.path.exists(imp):
        with open(imp, "w") as f:
            f.write('[remap]\n\nimporter="wav"\ntype="AudioStreamWAV"\n\n[params]\n\nforce/8_bit=false\nforce/mono=false\n'
                    'force/max_rate=false\nforce/max_rate_hz=44100\nedit/trim=false\nedit/normalize=false\n'
                    f'edit/loop_mode={2 if loop else 1}\nedit/loop_begin=0\nedit/loop_end=-1\ncompress/mode=2\n')


def halve(x):
    """64 kHz loop to 32 kHz, still seamless."""
    n = len(x)
    pad = 400
    y = resample_poly(np.concatenate([x[-pad:], x, x[:pad]]), 1, 2)
    return y[pad // 2: pad // 2 + n // 2]


def engine(name, spec):
    spec = dict(spec)
    speeds, extras = spec.pop("speeds"), spec.pop("extras", [])
    info = {"speeds": [], "extras": extras}
    for i, rpm in enumerate(speeds):
        for load in (1.0, 0.0):
            cycles = max(6, int(np.ceil(1.25 * rpm / 120)))
            args = {"cyl": spec["cyl"], "cycles": cycles, "rpm": rpm, "load": load, "seed": i * 2 + load + 1, **{k: v for k, v in spec.items() if k != "cyl"}}
            text = "".join(f"{k} {' '.join(map(str, v)) if isinstance(v, list) else v}\n" for k, v in args.items())
            r = subprocess.run([SYNTH], input=text.encode(), capture_output=True, check=True)
            x = halve(np.frombuffer(r.stdout, "<f4").astype(float))
            save(f"engines/{name}_{i}_{'on' if load else 'off'}", norm(x, 0.95, rms=0.2), True)
        info["speeds"].append(round(cycles * 120.0 / (len(x) / RATE), 3))
    return info


def motor(name, spec):
    info = {"speeds": [], "extras": [], "electric": True}
    rng = np.random.default_rng(len(name))
    for i, f in enumerate(spec["speeds"]):
        n = int(RATE * 1.5)
        t = np.arange(n) / n
        whole = lambda hz: max(1, round(hz * 1.5))  # cycles in the loop, so it's seamless
        for load in (1, 0):
            x = np.zeros(n)
            for mult, on, off in spec["whine"]:
                hz = f * mult
                if hz > 9000:
                    continue
                if mult in (4.02, 5, 6, 8):  # carry the low speeds, where the main tone is too deep for small speakers
                    on, off = on + .35 * min(1, 110 / f) ** .7, off + .2 * min(1, 110 / f) ** .7
                lev = (on if load else off) * min(1.0, (hz / 120) ** .3) * (1 if hz < 2500 else 2500 / hz)
                if i == 2 and mult % 1 > .1:  # no in-between tones yet: with the main one they make a chord
                    lev = 0
                k = whole(hz)
                wob = 0.25 * np.sin(2 * np.pi * (3 * t + rng.random()))
                for det, a in ((0, 1.0), (1, .35), (-1, .3)):   # a slow shimmer between close tones
                    x += lev * a * np.sin(2 * np.pi * ((k + det) * t + rng.random()) + wob)
            # Under power there's a growl below the whine: a low saw through a soft filter.
            low = whole(f / 2)
            saw = sum(np.sin(2 * np.pi * low * h * t + h) / h * np.exp(-(low * h / 1.5) / 1300) for h in range(1, 40))
            x += spec["growl"] * (1.0 if load else .25) * np.tanh(1.6 * saw)
            sub = whole(max(f / 4, 32))
            x += spec["hum"] * (1.0 if load else .5) * np.sin(2 * np.pi * sub * t)
            hiss = np.fft.rfft(rng.standard_normal(n))
            fr = np.fft.rfftfreq(n, 1 / RATE)
            hiss *= np.exp(-((np.log(np.maximum(fr, 1) / (f * 5 + 300))) ** 2) / .5)
            air = np.fft.irfft(hiss, n)
            x += spec["air"] * air / air.std()
            if i < 3:  # pulling away: see pull_away()
                x = pull_away(name, i, f, load, x)
            save(f"engines/{name}_{i}_{'on' if load else 'off'}", norm(np.tanh(x * .5), 0.95, rms=0.2), True)
        info["speeds"].append(f)
    return info


def pull_away(name, i, f, load, chord):
    """The three slowest loops. Several clean tones at once sound like a chord on an instrument
    there, so instead: one motor tone with soft overtones, inside a hush of gear and road noise.
    The third loop starts to let in the full sound of the two fastest."""
    n = len(chord)
    t = np.arange(n) / n
    rng = np.random.default_rng(100 + 10 * len(name) + 2 * i + load)
    k = max(1, round(f * 1.5))
    # The tone wavers a little, as gears and load do: never the clean line of an organ pipe.
    drift = shaped(n, lambda hz: np.exp(-(hz / 9) ** 2) * (hz > .9), rng)
    phase = 2 * np.pi * k * t + .5 * drift
    swell = 1 + .16 * shaped(n, lambda hz: np.exp(-(hz / 14) ** 2) * (hz > .9), rng)
    tone = sum(a * np.sin(h * phase + h) for h, a in ((1, 1.0), (2, .32), (3, .12), (4, .07), (5, .04)))
    tone *= swell * (1.0 if load else .55)
    # Noise that rises with the motor and is shaped by its turning.
    hush = shaped(n, lambda hz: (bump(hz, 260 + 1.6 * f, .75) + .35 * bump(hz, 900 + 4 * f, .6)) / np.sqrt(hz), rng)
    hush *= 1 + .3 * np.sin(phase)
    x = [.5, .7, .85][i] * tone + [.75, .6, .5][i] * hush
    if i == 2:
        x = .85 * x / x.std() + .35 * chord / chord.std()
        x *= chord.std() / x.std()
    return x


# --- Everything else -------------------------------------------------------------------------

def shaped(n, curve, rng):
    """Seamless noise with this spectrum."""
    s = np.fft.rfft(rng.standard_normal(n))
    f = np.maximum(np.fft.rfftfreq(n, 1 / RATE), 1)
    x = np.fft.irfft(s * curve(f), n)
    return x / x.std()


def bump(f, at, width):
    return np.exp(-(np.log(f / at) ** 2) / (2 * width ** 2))


def loops(rng):
    n = 2 * RATE
    t = np.arange(n) / n
    # Tyres sliding on dry road: rubber sticking and slipping several hundred times a second,
    # never quite the same pitch, over a rush of noise.
    wander = np.cumsum(shaped(n, lambda f: bump(f, 4, .6), rng))
    wander = wander - np.linspace(wander[0], wander[-1], n)
    wander = wander / np.abs(wander).max()
    sq = np.zeros(n)
    for hz, a in ((690, 1.0), (735, .7), (1130, .45), (1395, .5), (2070, .22)):
        k = round(hz * 2)
        env = 1 + .5 * shaped(n, lambda f: bump(f, 11, .7), rng)
        sq += a * env * np.sin(2 * np.pi * (k * t + rng.random()) + wander * 9)
    sq = np.tanh(sq * .9) + .22 * shaped(n, lambda f: bump(f, 1500, .7), rng)
    save("squeal", norm(sq, rms=.2), True)
    # On snow or in the wet they hiss instead.
    save("slush", norm(shaped(n, lambda f: bump(f, 2300, .9), rng) * (1 + .25 * shaped(n, lambda f: bump(f, 7, .8), rng)), rms=.16), True)
    # Wind and tyre roar at speed.
    save("wind", norm(shaped(n, lambda f: bump(f, 420, 1.0) + .5 * bump(f, 110, .5), rng) * (1 + .16 * shaped(n, lambda f: bump(f, 1.4, .7), rng)), rms=.17), True)
    # Turbo: a thin whistle and rushing air (played faster as it spins up).
    w = sum(a * np.sin(2 * np.pi * (round(hz * 2) * t + rng.random())) for hz, a in ((3000, 1), (3010, .5), (6000, .12)))
    save("turbo", norm(w * .5 + .9 * shaped(n, lambda f: bump(f, 3300, .35), rng), rms=.12), True)
    # Horn: two electric horns a third apart, each a buzzing diaphragm.
    h = sum(np.tanh(2.2 * np.sin(2 * np.pi * round(hz * 2) * t) + .8 * np.sin(4 * np.pi * round(hz * 2) * t + .7)) for hz in (415, 523))
    s = np.fft.rfft(h)
    f = np.fft.rfftfreq(n, 1 / RATE)
    save("horn", norm(np.fft.irfft(s * (1 / (1 + (f / 3800) ** 4)) * (f / (f + 250)), n), rms=.2), True)
    # The bus's air horn is lower and rounder.
    h = sum(np.tanh(1.8 * np.sin(2 * np.pi * round(hz * 2) * t)) for hz in (233, 294, 349))
    s = np.fft.rfft(h)
    save("horn_bus", norm(np.fft.irfft(s * (1 / (1 + (f / 2600) ** 4)), n), rms=.2), True)
    # Along a wall: metal dragging, with chatter.
    g = shaped(n, lambda f: bump(f, 2600, .7) + .5 * bump(f, 700, .4), rng)
    chat = np.abs(shaped(n, lambda f: bump(f, 38, .5), rng))
    g = g * (.35 + .5 * chat)
    for hz in (1180, 1730, 2590, 3320):
        g += .28 * np.sin(2 * np.pi * (round(hz * 2) * t) + rng.random() * 6) * (1 + shaped(n, lambda f: bump(f, 25, .6), rng)) * chat
    save("scrape", norm(g, rms=.2), True)


def modes(n, freqs, rng, slow, spread=1.0):
    """Sheet metal: a crowd of ringing tones, the high ones dying first."""
    t = np.arange(n) / RATE
    x = np.zeros(n)
    for hz in freqs:
        x += rng.uniform(.4, 1) * (300 / hz) ** .35 * np.sin(2 * np.pi * hz * t * (1 - .01 * t) + rng.random() * 6) * np.exp(-t * slow * (hz / 700) ** .6 * rng.uniform(.6, 1.6))
    return x


def hits(rng):
    def at(x, start, y):
        i = int(start * RATE)
        m = min(len(y), len(x) - i)
        if m > 0:
            x[i:i + m] += y[:m]

    def burst(n, lo, hi, fall):
        t = np.arange(n) / RATE
        return sosfilt(butter(2, [lo, hi], "band", fs=RATE, output="sos"), rng.standard_normal(n)) * np.exp(-t * fall)

    for size, secs in enumerate((.45, .95, 1.9)):
        for take in range(2):
            n = int(secs * RATE)
            t = np.arange(n) / RATE
            x = np.zeros(n)
            # The thump through the whole car.
            f0 = (120, 88, 62)[size]
            x += (.8, 1.1, 1.5)[size] * np.sin(2 * np.pi * f0 * (t - .35 * t * np.exp(-t * 9))) * np.exp(-t * (24, 15, 10)[size])
            # Panels crumpling: many small sharp folds, thick at first.
            for _ in range((9, 34, 85)[size]):
                s = abs(rng.exponential((.03, .085, .16)[size]))
                m = int(.12 * RATE)
                y = burst(m, 350, rng.uniform(2200, 7000), rng.uniform(40, 130)) * rng.uniform(.3, 1.2) * np.exp(-s * 5)
                y += .35 * modes(m, rng.uniform(300, 3600, 4), rng, 22) * np.exp(-s * 5)
                at(x, s, y)
            x += (.12, .24, .3)[size] * modes(n, np.exp(rng.uniform(np.log(180), np.log(4200), (8, 18, 30)[size])), rng, (22, 11, 7)[size])
            if size == 2:   # glass, then bits landing
                for _ in range(70):
                    s = .06 + abs(rng.exponential(.28))
                    m = int(.16 * RATE)
                    at(x, s, .16 * modes(m, rng.uniform(3200, 11000, 3), rng, 26) * rng.uniform(.3, 1))
                for _ in range(7):
                    at(x, rng.uniform(.5, 1.5), .3 * modes(int(.3 * RATE), rng.uniform(500, 3000, 6), rng, 18) * rng.uniform(.3, 1))
            x *= np.minimum(1, t * 1500)
            x[-600:] *= np.linspace(1, 0, 600)
            save(f"crash_{size}_{take}", norm(np.tanh(norm(x, 1.9)), .95))
    # Unburnt fuel going off in the exhaust when you lift, and the harder crack of a gearshift.
    for take in range(3):
        n = int(.16 * RATE)
        t = np.arange(n) / RATE
        x = burst(n, 90, 1100, 45) * 1.6 + np.sin(2 * np.pi * (105 + take * 14) * t) * np.exp(-t * 40) + .4 * burst(n, 900, 5000, 110)
        save(f"pop_{take}", norm(np.tanh(norm(x * np.minimum(1, t * 4000), 2.2)), .9))
    # Turbo pressure let go.
    n = int(.42 * RATE)
    t = np.arange(n) / RATE
    x = burst(n, 1600, 7500, 9) * (1 - np.exp(-t * 90)) * (1 + .5 * np.sin(2 * np.pi * (34 - 30 * t) * t))
    x[-500:] *= np.linspace(1, 0, 500)
    save("blowoff", norm(x, .8))


def main():
    subprocess.run(["gcc", "-O3", "-ffast-math", "-o", SYNTH, os.path.join(HERE, "sound", "engine_synth.c"), "-lm"], check=True)
    want = sys.argv[1:]
    path = os.path.join(OUT, "engines.json")
    info = json.load(open(path)) if want and os.path.exists(path) else {}
    for name, spec in ENGINES.items():
        if not want or name in want:
            info[name] = engine(name, spec)
    for name, spec in MOTORS.items():
        if not want or name in want:
            info[name] = motor(name, spec)
    if not want or "other" in want:
        rng = np.random.default_rng(604)
        loops(rng)
        hits(rng)
    json.dump(info, open(path, "w"), indent="\t")
    print("made", ", ".join(info), "| %.1f MB" % (sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(OUT) for f in fs) / 1e6))


if __name__ == "__main__":
    main()
