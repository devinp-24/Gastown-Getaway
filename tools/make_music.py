#!/usr/bin/env python3
"""Composes and plays the game's music: four original tracks, written as notes below and
performed by the little band of synthesised instruments in this file. No samples.

    python3 tools/make_music.py [track...]      (needs numpy, scipy, ffmpeg) -> music/*.ogg
"""
import os, subprocess, sys
import numpy as np
from scipy.signal import butter, sosfilt, lfilter, fftconvolve

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "music")
rng = np.random.default_rng(1886)
hz = lambda m: 440.0 * 2 ** ((m - 69) / 12)


def filt(x, kind, f, order=2):
    return sosfilt(butter(order, np.array(f) / (SR / 2), kind, output="sos"), x)


def env(n, a, d, s, r, hold):
    """Attack, decay, sustain level, release; `hold` seconds held."""
    t = np.arange(n) / SR
    e = np.where(t < a, t / max(a, 1e-4), s + (1 - s) * np.exp(-(t - a) / max(d, 1e-3)))
    off = t > hold
    e[off] *= np.exp(-(t[off] - hold) / max(r, 1e-3))
    return e


# --- Drums ---------------------------------------------------------------------------------

def kick(punch=1.0, deep=48):
    n = int(.42 * SR); t = np.arange(n) / SR
    f = deep + 150 * np.exp(-t * 38) + 30 * np.exp(-t * 9)
    x = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 8.5)
    x += .5 * punch * filt(rng.standard_normal(n), "low", 5000) * np.exp(-t * 260)
    return np.tanh(x * 1.9) * .9


def snare(tone=195, crack=1.0, length=.24):
    n = int(length * 1.8 * SR); t = np.arange(n) / SR
    body = np.sin(2 * np.pi * tone * t * (1 + .25 * np.exp(-t * 50))) + .6 * np.sin(2 * np.pi * tone * 1.72 * t)
    wires = filt(rng.standard_normal(n), "band", [1400, 9500])
    x = body * np.exp(-t * 24) * .8 + crack * wires * (np.exp(-t / length * 3.2) * .75 + np.exp(-t * 130) * .9)
    return np.tanh(x * 1.5) * .7


def hat(open_=0.0):
    n = int((.06 + .34 * open_) * SR); t = np.arange(n) / SR
    m = sum(np.sign(np.sin(2 * np.pi * f * t + p)) for f, p in ((3170, 0), (4247, 1), (5311, 2), (6313, 3), (7411, 4), (8923, 5)))
    x = filt(m * .2 + rng.standard_normal(n) * .7, "high", 7200, 3)
    return x * np.exp(-t * (75 - 64 * open_)) * .42


def crash(length=1.9):
    n = int(length * SR); t = np.arange(n) / SR
    x = filt(rng.standard_normal(n), "high", 3200) + .5 * filt(rng.standard_normal(n), "band", [900, 6000])
    return x * np.exp(-t * 2.4) * (1 + .6 * np.exp(-t * 30)) * .4


def ride():
    n = int(.6 * SR); t = np.arange(n) / SR
    x = sum(np.sin(2 * np.pi * f * t) for f in (3120, 4381, 5247, 6911, 8330)) * .16 + filt(rng.standard_normal(n), "high", 8000) * .3
    return x * np.exp(-t * 7) * .35 + np.sin(2 * np.pi * 830 * t) * np.exp(-t * 28) * .12


def tom(f):
    n = int(.4 * SR); t = np.arange(n) / SR
    return np.sin(2 * np.pi * np.cumsum(f * (1 + .5 * np.exp(-t * 22))) / SR) * np.exp(-t * 9) * .8


def clap():
    n = int(.25 * SR); t = np.arange(n) / SR
    e = sum(np.where(t > d, np.exp(-(t - d) * k), 0) for d, k in ((0, 180), (.011, 180), (.023, 22)))
    return filt(rng.standard_normal(n), "band", [900, 5200]) * e * .8


def shaker():
    n = int(.07 * SR); t = np.arange(n) / SR
    return filt(rng.standard_normal(n), "high", 5500) * np.sin(np.pi * np.minimum(t / .07, 1)) ** 1.5 * .3


def cowbell():
    n = int(.22 * SR); t = np.arange(n) / SR
    x = np.sign(np.sin(2 * np.pi * 562 * t)) + np.sign(np.sin(2 * np.pi * 845 * t))
    return filt(x, "band", [500, 3800]) * np.exp(-t * 19) * .3


# --- Tuned instruments -----------------------------------------------------------------------

def string(m, secs, bright=.5, damp=.996, pick=.13):
    """A plucked string (Karplus-Strong)."""
    f = hz(m); n = int((secs + .25) * SR)
    period = SR / f - .5
    N = int(period); frac = period - N
    burst = np.zeros(n); b = rng.standard_normal(N)
    b = filt(np.concatenate([b, b]), "low", min(1500 + 11000 * bright, 18000), 1)[N:]
    p = max(1, int(N * pick)); b = b - np.roll(b, p)      # where it's picked
    burst[:N] = b
    g = damp ** (110 / f * 1.0) if f > 110 else damp
    a = np.zeros(N + 3); a[0] = 1
    for k, w in ((0, (1 - frac) * .5), (1, .5), (2, frac * .5)):
        a[N + k] -= g * w
    y = lfilter([1], a, burst)
    y /= np.abs(y).max() + 1e-9
    t = np.arange(n) / SR
    y[t > secs] *= np.exp(-(t[t > secs] - secs) * 45)
    return y


def bass_finger(m, secs):
    y = string(m, secs, .22, .9985, .22)
    n = len(y); t = np.arange(n) / SR
    y = y * .8 + .55 * np.sin(2 * np.pi * hz(m) * t) * env(n, .004, .5, .35, .03, secs)
    return np.tanh(filt(y, "low", 2600) * 1.8) * .75


def saw(f, t, voices=1, spread=.0):
    x = np.zeros(len(t))
    for v in range(voices):
        d = 1 + spread * (v - (voices - 1) / 2)
        ph = np.cumsum(np.broadcast_to(f * d, t.shape)) / SR + rng.random()
        x += 2 * (ph % 1) - 1
    return x / voices ** .6


def sweep(x, start, end, fall, q=.6):
    """A resonant low-pass that closes, in short overlapping steps."""
    n = len(x); y = np.zeros(n); step = 1024
    win = np.hanning(2 * step)
    for i in range(-step, n, step):
        a, b = max(i, 0), min(i + 2 * step, n)
        if b - a < 64:
            continue
        fc = end + (start - end) * np.exp(-max(i, 0) / SR / fall)
        w = 2 * np.pi * min(fc, 16000) / SR; al = np.sin(w) / (2 * (1 + q * 7)); c = np.cos(w)
        pre = max(0, a - 1500)
        s = lfilter([(1 - c) / 2, 1 - c, (1 - c) / 2], [1 + al, -2 * c, 1 - al], x[pre:b])[a - pre:]
        y[a:b] += s * win[a - i:a - i + (b - a)]
    return y


def bass_acid(m, secs, open_=1.0):
    n = int((secs + .08) * SR); t = np.arange(n) / SR
    x = saw(hz(m), t) + .5 * np.sign(np.sin(2 * np.pi * hz(m - 12) * t))
    return np.tanh(sweep(x, 350 + 3200 * open_, 170, .11, .9) * 1.4) * env(n, .003, .3, .7, .02, secs) * .6


def bass_reese(m, secs):
    n = int((secs + .12) * SR); t = np.arange(n) / SR
    x = saw(hz(m), t, 3, .011)
    x = filt(x, "low", 620) * .9 + .8 * np.sin(2 * np.pi * hz(m) * t)
    return np.tanh(x * 1.3) * env(n, .012, 1, .9, .05, secs) * .62


def guitar(notes, secs, gain=9.0, mute=False):
    """Strings together, then amp and speaker."""
    x = 0
    for i, m in enumerate(notes):
        y = string(m, secs, .75, .9965 if not mute else .972, .1)
        y = np.concatenate([np.zeros(int(i * .004 * SR)), y])[:int((secs + .25) * SR)]
        x = x + np.pad(y, (0, int((secs + .25) * SR) - len(y)))
    x = filt(x, "high", 110, 1)
    x = np.tanh(x * gain) + .25 * np.tanh(x * gain * 3)
    return filt(filt(x, "low", 4300, 3), "high", 95) * .42


def surf(m, secs):
    """Clean, bright guitar for wet reverb."""
    y = string(m, secs, .95, .9975, .07)
    return np.tanh(filt(y, "high", 160, 1) * 2.4) * .55


def clav(notes, secs):
    n = int((secs + .06) * SR); t = np.arange(n) / SR
    x = 0
    for m in notes:
        ph = (hz(m) * t + rng.random()) % 1
        x = x + np.where(ph < .22, 1.0, -.28)
    x = filt(filt(x, "high", 260), "low", 4200)
    return np.tanh(x * .8) * env(n, .002, .09, .25, .015, secs) * .34


def organ(notes, secs):
    n = int((secs + .08) * SR); t = np.arange(n) / SR
    wob = 1 + .0035 * np.sin(2 * np.pi * 6.3 * t)
    x = 0
    for m in notes:
        ph = 2 * np.pi * np.cumsum(hz(m) * wob) / SR
        for h, a in ((.5, .5), (1, 1), (1.5, .35), (2, .5), (3, .3), (4, .2)):
            x = x + a * np.sin(ph * h)
    return np.tanh(x * .28) * env(n, .008, 1, 1, .03, secs) * .5


def keys(notes, secs):
    """Electric piano."""
    n = int((secs + .5) * SR); t = np.arange(n) / SR
    x = 0
    for m in notes:
        f = hz(m)
        x = x + np.sin(2 * np.pi * f * t + 1.5 * np.exp(-t * 3.5) * np.sin(2 * np.pi * f * t) + .35 * np.exp(-t * 14) * np.sin(2 * np.pi * f * 14 * t))
    return x / len(notes) ** .7 * env(n, .003, 1.1, .25, .16, secs) * .5


def pad(notes, secs, cut=1500):
    n = int((secs + .7) * SR); t = np.arange(n) / SR
    x = sum(saw(hz(m), t, 3, .009) for m in notes)
    return filt(x, "low", cut) / len(notes) ** .6 * env(n, .35, 1, 1, .3, secs) * .32


def brass(notes, secs):
    n = int((secs + .1) * SR); t = np.arange(n) / SR
    x = sum(saw(hz(m) * (1 - .02 * np.exp(-t * 40)), t, 2, .006) for m in notes)
    x = sweep(x, 700, 700, .1, .1) * .4 + sweep(x, 4200, 1500, .16, .15) * .8
    return np.tanh(x / len(notes) ** .7) * env(n, .018, .3, .7, .05, secs) * .5


def lead(m, secs, glide=None):
    n = int((secs + .15) * SR); t = np.arange(n) / SR
    f = np.full(n, hz(m))
    if glide is not None:
        f = hz(m) + (hz(glide) - hz(m)) * np.exp(-t * 28)
    f = f * (1 + .006 * np.sin(2 * np.pi * 5.6 * t) * np.clip(t * 4 - .6, 0, 1))
    x = saw(f, t, 2, .007) + .6 * np.sign(np.sin(2 * np.pi * np.cumsum(f) / SR))
    return np.tanh(filt(x, "low", 3400) * .9) * env(n, .008, .4, .75, .06, secs) * .42


def pluck(m, secs):
    n = int((secs + .3) * SR); t = np.arange(n) / SR
    x = saw(hz(m), t, 2, .006)
    return sweep(x, 5200, 500, .07, .35) * env(n, .002, .16, .12, .1, secs) * .42


# --- The desk ----------------------------------------------------------------------------------

class Song:
    def __init__(self, bpm, bars, swing=0.0):
        self.step = 60 / bpm / 4
        self.swing = swing
        self.len = int(round(bars * 16 * self.step * SR))
        self.bars = bars
        self.tracks = {}

    def at(self, bar, step):
        s = bar * 16 + step
        if self.swing and int(step) % 2 == 1:
            s += self.swing
        return s * self.step

    def put(self, track, bar, step, sound, vol=1.0, human=.004):
        buf = self.tracks.setdefault(track, np.zeros(self.len + 4 * SR))
        i = max(0, int((self.at(bar, step) + rng.normal(0, human)) * SR))
        n = min(len(sound), len(buf) - i)
        if n > 0:
            buf[i:i + n] += sound[:n] * vol

    def mix(self, name, desk, duck=(), title=""):
        """desk: track -> (volume, pan -1..1, reverb, delay)."""
        size = self.len + 4 * SR
        L, R, wet, echo = (np.zeros(size) for _ in range(4))
        pump = np.ones(size)
        if duck and "kick" in self.tracks:
            k = np.abs(self.tracks["kick"])
            e = lfilter([.0009], [1, -.9991], np.minimum(k, .6))
            pump = 1 - .5 * np.clip(e / (e.max() + 1e-9), 0, 1)
        for tr, buf in self.tracks.items():
            v, p, rv, dl = desk[tr]
            x = buf * v * (pump if tr in duck else 1)
            a = (p + 1) * np.pi / 4
            L += x * np.cos(a) * 1.414
            R += x * np.sin(a) * 1.414
            wet += x * rv
            echo += x * dl
        # Delay: dotted eighths, side to side.
        d = int(3 * self.step * 2 * SR / 2)
        for k in range(1, 6):
            tap = np.zeros(size); tap[k * d:] = filt(echo, "low", 3500, 1)[:size - k * d] * .5 ** k
            if k % 2: L += tap
            else: R += tap
        # Reverb: a room with two different sets of walls.
        n = int(1.7 * SR); t = np.arange(n) / SR
        for ch, seed in ((L, 1), (R, 2)):
            r2 = np.random.default_rng(seed)
            ir = filt(r2.standard_normal(n), "band", [250, 6500], 1) * np.exp(-t * 4.2) * np.minimum(1, t * 90)
            ch += fftconvolve(wet, ir / np.sqrt((ir ** 2).sum()))[:size] * .8
        out = np.stack([L, R])
        out[:, :size - self.len] += out[:, self.len:]   # what rings on past the end comes round again
        out = out[:, :self.len]
        out = np.stack([filt(np.concatenate([c[-SR:], c]), "high", 32)[SR:] for c in out])
        # Less boom, more middle: it has to sit over an engine, often on laptop speakers.
        out = np.stack([c - .5 * filt(c, "low", 230, 1) + .55 * filt(c, "band", [450, 4200], 1) for c in out])
        out /= np.sqrt((out ** 2).mean()) / .17
        out = np.tanh(out * 1.05)
        out *= .89 / np.abs(out).max()
        os.makedirs(OUT, exist_ok=True)
        raw = (out.T * 32767).astype("<i2").tobytes()
        path = os.path.join(OUT, name + ".ogg")
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(SR), "-ac", "2", "-i", "-",
                        "-metadata", f"title={title}", "-c:a", "libvorbis", "-q:a", "3.5", path], input=raw, check=True)
        imp = path + ".import"
        if not os.path.exists(imp):
            open(imp, "w").write('[remap]\n\nimporter="oggvorbisstr"\ntype="AudioStreamOggVorbis"\n\n[params]\n\nloop=true\nloop_offset=0\nbpm=0\nbeat_count=0\nbar_beats=4\n')
        print(f"{name}: {self.len / SR:.0f} s, {os.path.getsize(path) / 1e6:.1f} MB")


def drums(song, bar, lines, vol=1.0):
    """lines: {track: (sound, "x...o..." )}: x loud, o soft, - ghost."""
    for tr, (sound, pattern) in lines.items():
        for i, c in enumerate(pattern):
            if c in "xo-":
                song.put(tr, bar, i, sound() if callable(sound) else sound, vol * {"x": 1, "o": .62, "-": .28}[c] * rng.uniform(.92, 1.06))


# --- 1. Menus: "Water Street Shuffle" ---------------------------------------------------------------

def water_street():
    s = Song(102, 40, swing=.16)
    K, S, G, H, O = kick(.7, 50), snare(205, .9), snare(230, .5, .12), hat(), hat(.7)
    E, A = [52, 55, 62, 66], [55, 61, 64, 66]                 # Em9, A13
    C, B = [55, 59, 60, 64], [57, 59, 63, 66]                 # Cmaj7, B7
    riffs = {   # (step, note, length in steps)
        "E": [(0, 28, 2.4), (3, 40, .8), (4, 38, 1), (6, 40, 1), (7, 28, 1), (10, 31, 1.6), (12, 33, 1), (14, 34, .8), (15, 35, .9)],
        "A": [(0, 33, 2.4), (3, 45, .8), (5, 43, 1), (6, 45, 1), (8, 33, 1), (10, 37, 1.6), (12, 40, 1), (14, 43, .8), (15, 30, .9)],
        "C": [(0, 36, 2.6), (3, 36, .8), (6, 43, 1), (7, 48, 1), (10, 47, 1.4), (12, 43, 1.2), (14, 40, 1)],
        "B": [(0, 35, 2.6), (3, 35, .8), (6, 42, 1), (8, 45, 1), (10, 47, 1.4), (12, 39, 1.2), (14, 33, .9), (15, 30, .9)]}
    tune = [   # two four-bar answers, for the horns
        [(0, 2, 71, 2), (0, 4, 74, 1), (0, 6, 76, 3), (0, 11, 74, 1), (0, 12, 71, 3), (1, 2, 69, 1), (1, 4, 71, 1), (1, 6, 73, 5),
         (2, 2, 71, 2), (2, 4, 74, 1), (2, 6, 79, 3), (2, 11, 78, 1), (2, 12, 76, 3), (3, 4, 74, 1), (3, 6, 73, 1), (3, 8, 71, 1), (3, 10, 69, 5)],
        [(0, 0, 76, 1), (0, 3, 76, 1), (0, 6, 78, 1), (0, 8, 79, 4), (1, 2, 78, 1), (1, 4, 76, 1), (1, 6, 73, 6),
         (2, 0, 74, 1), (2, 3, 74, 1), (2, 6, 76, 1), (2, 8, 78, 2), (2, 12, 76, 2), (3, 0, 74, 1), (3, 2, 73, 1), (3, 4, 71, 9)]]
    for bar in range(40):
        part = bar // 8
        ch = "EEAAEEAA"[bar % 8] if part != 3 else "CCBBCCBB"[bar % 8]
        chord = {"E": E, "A": A, "C": C, "B": B}[ch]
        fill = bar % 8 == 7
        drums(s, bar, {"kick": (K, "x..o..o...x..o.." if bar % 2 else "x.....x...xo...."), "snare": (S, "....x.......x..." if not fill else "....x..o..x.xoxx"),
                       "ghost": (G, ".......-.-.....-"), "hat": (H, "x-o-x-o-x-o-x-.." if part else "x...x...x...x..."), "open": (O, "..............o.")})
        if part >= 1:
            drums(s, bar, {"shaker": (shaker, "xoxoxoxoxoxoxoxo")})
        if bar % 8 == 0 and part:
            s.put("crash", bar, 0, crash(), .6)
        for st, m, ln in riffs[ch]:
            s.put("bass", bar, st, bass_finger(m, ln * s.step), rng.uniform(.85, 1))
        for st in ((2, 5, 7, 11, 14) if bar % 2 else (2, 6, 7, 13)):
            if part != 0 or bar >= 4:
                s.put("clav", bar, st, clav([m + 12 for m in chord[1:]], s.step * .7), rng.uniform(.7, 1))
        if part in (0, 2, 3):
            s.put("keys", bar, 0, keys([m + 12 for m in chord], s.step * 9), .9)
            s.put("keys", bar, 10, keys([m + 12 for m in chord], s.step * 4), .6)
        if part in (3, 4) and bar % 2 == 0:
            s.put("organ", bar, 0, organ([m + 12 for m in chord], s.step * 30), .7)
        if part in (1, 2, 4):
            for b, st, m, ln in tune[(bar // 4) % 2 if part != 2 else 1]:
                if b == bar % 4:
                    s.put("brass", bar, st, brass([m, m - (5 if part == 4 else 12)], ln * s.step), .9)
        if part == 3 and bar % 4 == 3:
            for i, m in enumerate((71, 74, 76, 78, 81, 83)):
                s.put("brass", bar, 8 + i, brass([m], s.step * .8), .6)
    s.mix("water_street_shuffle", {"kick": (1, 0, .02, 0), "snare": (.8, .05, .14, 0), "ghost": (.7, .05, .1, 0), "hat": (.55, .3, .03, 0),
          "open": (.5, .3, .05, 0), "shaker": (.5, -.45, .04, 0), "crash": (.55, -.2, .2, 0), "bass": (.95, 0, 0, 0), "clav": (.62, -.5, .1, .12),
          "keys": (.6, .35, .22, 0), "organ": (.34, -.25, .25, 0), "brass": (.5, .12, .25, .1)}, title="Water Street Shuffle")


# --- 2. Driving: "Lions Gate" (big beat) --------------------------------------------------------------

def lions_gate():
    s = Song(132, 48)
    K, S, H, O = kick(1.2, 46), snare(185, 1.1, .3), hat(), hat(.8)
    roots = [33, 33, 36, 38, 33, 33, 31, 36]                  # A A C D A A G C
    acid = [(0, 0), (2, 0), (3, 12), (5, 0), (6, 10), (8, 0), (9, 0), (11, 12), (12, 15), (14, 10), (15, 12)]
    hook = [(0, 0, 69, 3), (0, 3, 72, 3), (0, 6, 74, 2), (0, 10, 72, 2), (0, 12, 76, 4), (1, 2, 74, 2), (1, 4, 72, 2), (1, 6, 69, 6),
            (2, 0, 69, 3), (2, 3, 72, 3), (2, 6, 74, 2), (2, 10, 76, 2), (2, 12, 79, 4), (3, 2, 81, 6), (3, 10, 79, 2), (3, 12, 76, 4)]
    for bar in range(48):
        part = bar // 8           # 0 build, 1 groove, 2 hook, 3 break, 4 hook, 5 groove out
        root = roots[bar % 8]
        fill = bar % 8 == 7
        quiet = part == 3 and bar % 8 < 6
        if not quiet:
            drums(s, bar, {"kick": (K, "x.....x...x....." if bar % 2 else "x..x....x.x....."), "snare": (S, "....x.......x..o" if not fill else "x.x.x.x.xxxxxxxx"),
                           "hat": (H, "x.o.x.o.x.o.x.o."), "open": (O, "..o...o...o...o." if part in (2, 4) else "..............o.")})
            drums(s, bar, {"clap": (clap, "....x.......x...")} if part >= 1 else {})
        else:
            drums(s, bar, {"hat": (H, "x.oox.oox.oox.oo"), "clap": (clap, "............x...")})
        if part in (1, 2, 4, 5):
            drums(s, bar, {"cow": (cowbell, "x..x..x...x.x..." if bar % 4 > 1 else "................"), "shaker": (shaker, "oxoxoxoxoxoxoxox")})
        if bar % 8 == 0:
            s.put("crash", bar, 0, crash(), .8)
        for st, up in acid:
            up = {15: 16, 10: 9}.get(up, up) if root == 36 else (16 if up == 15 and root == 31 else up)
            open_ = {0: .1 + .1 * (bar % 8), 1: .5, 2: .7, 3: .05 + .13 * (bar % 8), 4: .85, 5: .6 - .05 * (bar % 8)}[part]
            s.put("acid", bar, st, bass_acid(root + up, s.step * (.8 if up else 1.4), open_), 1 if up == 0 else .8)
        if part in (1, 2, 4):
            for st, ln in (((0, 3), (3, 2), (6, 1.4), (10, 2), (14, 1.6)) if bar % 2 == 0 else ((0, 5), (8, 1.4), (11, 1.4), (12, 3))):
                s.put("gtrL", bar, st, guitar([root + 12, root + 19, root + 24], ln * s.step), .9)
                s.put("gtrR", bar, st, guitar([root + 12, root + 19, root + 24], ln * s.step, 7), .9)
        if part in (2, 4):
            prev = None
            for b, st, m, ln in hook:
                if b == bar % 4:
                    s.put("lead", bar, st, lead(m, ln * s.step, prev), .9)
                    if part == 4:
                        s.put("lead", bar, st, lead(m - 5 if m not in (74,) else m - 7, ln * s.step), .45)
                prev = m
        if part == 3:
            if bar % 2 == 0:
                s.put("pad", bar, 0, pad([root + 24, root + 31, root + 36, root + 39 if root in (33, 38) else root + 40], s.step * 31, 700 + 260 * (bar % 8)), 1)
            for st in (0, 3, 6, 10, 12):
                s.put("pluck", bar, st, pluck([69, 72, 76, 79, 81][(st // 3 + bar) % 5], s.step * 1.5), .8)
    s.mix("lions_gate", {"kick": (1.05, 0, .01, 0), "snare": (.85, 0, .12, 0), "clap": (.42, -.1, .18, 0), "hat": (.5, .25, .02, 0), "open": (.42, -.25, .03, 0),
          "shaker": (.4, .5, .03, 0), "cow": (.5, -.4, .08, .1), "crash": (.55, .2, .2, 0), "acid": (.8, 0, .02, .06), "gtrL": (.4, -.75, .08, 0),
          "gtrR": (.4, .75, .08, 0), "lead": (.46, .05, .2, .25), "pad": (.6, 0, .35, 0), "pluck": (.5, .3, .25, .4)}, duck=("acid", "pad", "gtrL", "gtrR"), title="Lions Gate")


# --- 3. Driving: "Kits Beach Breakaway" (surf rock) ------------------------------------------------------

def kits_beach():
    s = Song(158, 56)
    K, S, H, O, RD = kick(.9, 52), snare(210, 1.0, .2), hat(), hat(.6), ride()
    prog = {"a": [40, 40, 43, 45, 40, 40, 36, 35], "b": [45, 45, 40, 40, 36, 38, 40, 40], "c": [33, 33, 36, 36, 38, 38, 35, 35]}
    form = "aabacba"[:7]
    tune = {   # the lead guitar, eight bars: (bar, step, note, length)
        "a": [(0, 0, 64, 2), (0, 2, 67, 2), (0, 4, 71, 4), (0, 8, 69, 2), (0, 10, 67, 2), (0, 12, 69, 4), (1, 0, 71, 6), (1, 8, 67, 2), (1, 10, 64, 6),
              (2, 0, 67, 2), (2, 2, 71, 2), (2, 4, 74, 4), (2, 8, 72, 2), (2, 10, 71, 2), (2, 12, 67, 4), (3, 0, 69, 2), (3, 2, 71, 2), (3, 4, 69, 2), (3, 6, 67, 2), (3, 8, 64, 8),
              (4, 0, 64, 2), (4, 2, 67, 2), (4, 4, 71, 4), (4, 8, 74, 2), (4, 10, 71, 2), (4, 12, 74, 4), (5, 0, 76, 10), (5, 12, 74, 2), (5, 14, 71, 2),
              (6, 0, 72, 4), (6, 4, 71, 4), (6, 8, 67, 4), (6, 12, 64, 4), (7, 0, 66, 4), (7, 4, 71, 4), (7, 8, 75, 8)],
        "b": [(0, 0, 76, 6), (0, 6, 72, 6), (0, 12, 69, 4), (1, 0, 72, 10), (1, 12, 74, 4), (2, 0, 71, 6), (2, 6, 67, 6), (2, 12, 64, 4), (3, 0, 67, 14),
              (4, 0, 72, 6), (4, 6, 76, 6), (4, 12, 79, 4), (5, 0, 78, 6), (5, 6, 74, 6), (5, 12, 69, 4), (6, 0, 71, 4), (6, 4, 76, 4), (6, 8, 79, 8), (7, 0, 76, 14)]}
    for bar in range(56):
        part = form[bar // 8]; i = bar % 8; root = prog[part][i]; sec = bar // 8
        fill = i == 7
        beat = {"kick": (K, "x..x..x.x..x...." if bar % 2 else "x..x....x.x....."), "snare": (S, "....x..x....x..." if not fill else "x.xxx.xxx.xxxxxx")}
        if part == "c":
            beat = {"kick": (K, "x.......x......."), "tomL": (tom(98), "x..x..x..x..x.x."), "tomH": (tom(146), "..x..x..x..x...x"), "snare": (S, "............x..." if not fill else "x.x.x.x.xxxxxxxx")}
        drums(s, bar, beat)
        drums(s, bar, {"ride": (RD, "x.x.x.x.x.x.x.x.")} if part == "b" else {"hat": (H, "x.o.x.o.x.o.x.o."), "open": (O, "..............o.")})
        if i == 0:
            s.put("crash", bar, 0, crash(), .8)
        walk = [0, 0, 7, 7, 12, 12, 7, 4 if root in (36, 43, 38) else 3]
        for e, up in enumerate(walk):
            m = root + up - (12 if root + up > 48 else 0)
            s.put("bass", bar, e * 2, bass_finger(m, s.step * 1.7), rng.uniform(.85, 1))
        third = {36: 4, 38: 4, 43: 4, 45: 3, 33: 3}.get(root, 7) if part != "a" else 7
        for st in (2, 6, 10, 14) if part != "c" else (0, 8):
            s.put("rhythm", bar, st, surf(root + 24, s.step * (1.1 if part != "c" else 6)), .55)
            s.put("rhythm", bar, st, surf(root + 24 + third, s.step * (1.1 if part != "c" else 6)), .5)
            s.put("rhythm", bar, st, surf(root + 31, s.step * (1.1 if part != "c" else 6)), .45)
        if sec >= 1 and part in tune:
            for b, st, m, ln in tune[part]:
                if b == i:
                    if ln >= 6 and part == "a":       # held notes picked fast, the surf way
                        for k in range(int(ln)):
                            s.put("lead", bar, st + k, surf(m, s.step * .9), .95 if k % 2 == 0 else .7, .002)
                    else:
                        s.put("lead", bar, st, surf(m, s.step * ln * .95), 1)
                    if sec >= 5:
                        s.put("lead2", bar, st, surf(m - 12, s.step * ln * .95), .8)
        if part == "c":
            for k in range(16):                         # a rising run over the toms
                scale = [n for n in range(root + 24, root + 37) if n % 12 in (4, 6, 7, 9, 11, 0, 2)]   # E minor
                s.put("lead", bar, k, surf(scale[(k // 2 + i) % 8] + (12 if i > 4 else 0), s.step * .9), .75, .002)
        if part in "bc" or sec >= 6:
            if i % 2 == 0:
                s.put("organ", bar, 0, organ([root + 24, root + 31, root + 36], s.step * 30), .7)
        if part == "a" and sec >= 3:
            for st, ln in ((0, 5), (6, 1.5), (8, 5), (14, 1.5)):
                s.put("gtr", bar, st, guitar([root + 12, root + 19], s.step * ln, 8), .9)
    s.mix("kits_beach_breakaway", {"kick": (1, 0, .02, 0), "snare": (.85, 0, .16, 0), "hat": (.5, .3, .02, 0), "open": (.45, .3, .03, 0), "ride": (.6, .35, .05, 0),
          "tomL": (.8, -.3, .15, 0), "tomH": (.7, .3, .15, 0), "crash": (.55, -.2, .2, 0), "bass": (.95, 0, 0, 0), "rhythm": (.5, .5, .3, 0),
          "lead": (.78, -.08, .5, .1), "lead2": (.5, -.35, .4, 0), "organ": (.32, .2, .25, 0), "gtr": (.33, -.6, .06, 0)}, title="Kits Beach Breakaway")


# --- 4. Driving: "Seawall After Dark" (drum & bass) --------------------------------------------------------

def seawall():
    s = Song(172, 64)
    K, S, G, H, RD, O = kick(1.1, 47), snare(200, 1.1, .2), snare(240, .5, .1), hat(), ride(), hat(.5)
    chords = [[50, 57, 60, 64, 65], [46, 53, 57, 60, 62], [43, 50, 58, 62, 65], [45, 52, 55, 61, 64]]     # Dm9 Bbmaj9 Gm9 A7
    roots = [38, 34, 31, 33]
    breaks = ["x.........x.....", "x..x......x...x.", "x.........x..x..", "x.....x...x....."]
    line = [(0, 0, 74, 6), (0, 6, 77, 4), (0, 12, 76, 4), (1, 0, 72, 8), (1, 10, 74, 6), (2, 0, 70, 6), (2, 6, 74, 4), (2, 12, 77, 4), (3, 0, 76, 6), (3, 8, 73, 8),
            (4, 0, 74, 6), (4, 6, 77, 4), (4, 12, 81, 4), (5, 0, 79, 8), (5, 10, 77, 6), (6, 0, 74, 6), (6, 6, 70, 4), (6, 12, 74, 4), (7, 0, 73, 12)]
    for bar in range(64):
        part = bar // 8            # 0 intro, 1-2 drop, 3 tune, 4 breathe, 5-6 tune, 7 out
        c = (bar // 2) % 4
        chord, root = chords[c], roots[c]
        fill = bar % 8 == 7
        if part == 0:
            drums(s, bar, {"hat": (H, "x.-.x.-.x.-.x.-."), "shaker": (shaker, "xoxoxoxoxoxoxoxo")})
            if bar >= 4:
                drums(s, bar, {"kick": (K, "x.........x....."), "snare": (S, "....o.......o..." if not fill else "....x...x.x.xxxx")})
        elif part == 4:
            drums(s, bar, {"kick": (K, "x..............." if not fill else "x...x...x.x.xxxx"), "hat": (H, "x.-.o.-.x.-.o.-."), "snare": (S, "................" if not fill else "........x.x.xxxx")})
        else:
            drums(s, bar, {"kick": (K, breaks[bar % 4]), "snare": (S, "....x.......x..." if not fill else "....x..x..x.xoxx"), "ghost": (G, ".......-.-.....-"),
                           "ride": (RD, "x.x.x.x.x.x.x.x." if part in (3, 5, 6) else "................"), "hat": (H, "x-o-x-o-x-o-x-o-"), "shaker": (shaker, "oxoxoxoxoxoxoxox")})
        if bar % 8 == 0 and part not in (0,):
            s.put("crash", bar, 0, crash(), .7)
        if bar % 2 == 0:
            s.put("pad", bar, 0, pad([m + 12 for m in chord], s.step * 31, 900 if part in (0, 4) else 1500), 1)
        if part not in (0, 4):
            pat = ((0, 0, 5), (6, 0, 2), (10, 12, 1.4), (12, 0, 3.6)) if bar % 2 == 0 else ((0, 0, 7), (8, 7, 2), (11, 10, 1.4), (13, 12, 2.5))
            for st, up, ln in pat:
                up = 9 if up == 10 and c == 1 else up
                s.put("bass", bar, st, bass_reese(root + up - (12 if root + up > 44 else 0), s.step * ln), 1)
        elif part == 4 or bar >= 4:
            s.put("sub", bar, 0, bass_finger(root, s.step * 12), .7)
        for k in range(16):                              # the arpeggio that never stops
            if part in (1,) and k % 2:
                continue
            m = chord[[0, 2, 3, 4, 2, 4, 3, 1][k % 8]] + (24 if k % 8 in (3, 5) else 12)
            s.put("arp", bar, k, pluck(m, s.step * .9), (.9 if k % 4 == 0 else .55) * (.7 if part in (1, 2) else 1), .002)
        if part in (3, 5, 6):
            for b, st, m, ln in line:
                if b == bar % 8:
                    s.put("lead", bar, st, lead(m, s.step * ln), .9)
                    if part == 6:
                        s.put("lead", bar, st, lead(m + 12, s.step * ln), .35)
        if part in (4, 7) and bar % 2 == 0:
            for st, n in ((0, 4), (6, 3), (12, 2), (20, 4)):
                s.put("keys", bar + st // 16, st % 16, keys([chord[n] + 24], s.step * 8), .8)
    s.mix("seawall_after_dark", {"kick": (1.05, 0, .01, 0), "snare": (.85, 0, .14, 0), "ghost": (.6, .1, .1, 0), "hat": (.42, .3, .02, 0), "ride": (.5, -.35, .05, 0),
          "shaker": (.34, -.5, .03, 0), "crash": (.5, .2, .25, 0), "pad": (.5, 0, .3, 0), "bass": (.95, 0, 0, 0), "sub": (.8, 0, .05, 0), "arp": (.34, .25, .22, .3),
          "lead": (.4, -.05, .3, .3), "keys": (.6, -.2, .4, .3)}, duck=("pad", "bass", "arp"), title="Seawall After Dark")


TRACKS = {"water_street": water_street, "lions_gate": lions_gate, "kits_beach": kits_beach, "seawall": seawall}
if __name__ == "__main__":
    for name in sys.argv[1:] or TRACKS:
        TRACKS[name]()
