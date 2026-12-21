"""Generates the building facade textures in textures/ (run once; output is committed).

Each facade is an atlas of 8 window bays x 8 floors (64 px per bay), so walls don't
repeat every window. Every albedo texture has a matching *_night.png emission map with
some windows lit, used after dark.

Usage: python3 tools/make_textures.py textures/
"""
import os
import sys

import numpy as np
from PIL import Image

CELL = 64
N = 8
rng = np.random.default_rng(1999)


def canvas(color, h=N * CELL, w=N * CELL):
    a = np.zeros((h, w, 3), np.float32)
    a[:] = color
    return a


def rect(a, x, y, w, h, color):
    a[max(0, y):y + h, max(0, x):x + w] = color


def noise(a, amount):
    a += rng.normal(0, amount, a.shape[:2])[..., None]


def lit_color():
    warm = rng.random() < 0.75
    base = np.array([1.0, 0.82, 0.55]) if warm else np.array([0.75, 0.85, 1.0])
    return base * rng.uniform(0.55, 1.0)


def save(a, path):
    img = Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8), "RGB")
    img.save(path)


def windows(name, wall, frame, glass, win, lit_ratio, sill=None):
    """Punched windows in a wall. win = (x, y, w, h) inside a 64 px cell, y from top."""
    alb = canvas(wall)
    noise(alb, 0.015)
    emi = canvas((0, 0, 0))
    for fy in range(N):
        for bx in range(N):
            x0, y0 = bx * CELL, fy * CELL
            x, y, w, h = win
            g = np.array(glass) * rng.uniform(0.75, 1.2)
            rect(alb, x0 + x - 2, y0 + y - 2, w + 4, h + 4, frame)
            rect(alb, x0 + x, y0 + y, w, h, g)
            # Blinds or curtains in some windows.
            if rng.random() < 0.35:
                drop = int(h * rng.uniform(0.2, 0.7))
                rect(alb, x0 + x, y0 + y, w, drop, np.array(wall) * 0.9 + 0.08)
            if sill:
                rect(alb, x0 + x - 3, y0 + y + h + 2, w + 6, 3, sill)
            if rng.random() < lit_ratio:
                rect(emi, x0 + x, y0 + y, w, h, lit_color())
    return alb, emi


def curtain(name, glass, mullion, spandrel, lit_ratio):
    """Floor-to-ceiling glass with slab edges and mullions."""
    alb = canvas(glass)
    emi = canvas((0, 0, 0))
    for fy in range(N):
        y0 = fy * CELL
        shade = rng.uniform(0.85, 1.12)
        alb[y0:y0 + CELL] *= shade
        rect(alb, 0, y0, N * CELL, 8, spandrel)
        for bx in range(N):
            x0 = bx * CELL
            rect(alb, x0, y0, 2, CELL, mullion)
            rect(alb, x0 + 31, y0 + 8, 2, CELL - 8, mullion)
            if rng.random() < lit_ratio:
                rect(emi, x0 + 2, y0 + 8, 29 if rng.random() < 0.5 else 61, CELL - 8, lit_color())
    return alb, emi


def condo(name, glass, slab, rail, lit_ratio):
    """Vancouver condo tower: glass with white balcony slabs and glass railings."""
    alb, emi = curtain(name, glass, np.array(glass) * 0.7, glass, lit_ratio)
    for fy in range(N):
        y0 = fy * CELL
        rect(alb, 0, y0 + 50, N * CELL, 6, slab)
        rect(alb, 0, y0 + 36, N * CELL, 14, np.array(rail))
        rect(alb, 0, y0 + 36, N * CELL, 2, slab)
    return alb, emi


def brick():
    base = canvas((0.6, 0.3, 0.22))
    for y in range(0, N * CELL):
        row = y // 5
        if y % 5 == 0:
            base[y] = (0.68, 0.66, 0.62)
    for x in range(0, N * CELL):
        for row in range(N * CELL // 5):
            if (x + (row % 2) * 6) % 12 == 0:
                base[row * 5:row * 5 + 5, x] = (0.68, 0.66, 0.62)
    base *= rng.uniform(0.88, 1.06, (N * CELL // 5 + 1, N * CELL // 12 + 2)).repeat(5, 0).repeat(12, 1)[
        :N * CELL, :N * CELL, None]
    emi = canvas((0, 0, 0))
    for fy in range(N):
        for bx in range(N):
            x0, y0 = bx * CELL, fy * CELL
            rect(base, x0 + 18, y0 + 8, 28, 4, (0.82, 0.78, 0.7))
            rect(base, x0 + 20, y0 + 12, 24, 40, np.array((0.14, 0.17, 0.22)) * rng.uniform(0.8, 1.3))
            rect(base, x0 + 31, y0 + 12, 2, 40, (0.75, 0.72, 0.66))
            rect(base, x0 + 20, y0 + 30, 24, 2, (0.75, 0.72, 0.66))
            rect(base, x0 + 18, y0 + 52, 28, 3, (0.82, 0.78, 0.7))
            if rng.random() < 0.3:
                rect(emi, x0 + 20, y0 + 12, 24, 40, lit_color())
    return base, emi


def storefront():
    """Ground-floor shops: 8 shopfronts across, one storey (4.5 m) tall, street at the bottom."""
    h = 128
    alb = canvas((0.3, 0.3, 0.32), h=h)
    emi = canvas((0, 0, 0), h=h)
    awnings = [(0.65, 0.1, 0.1), (0.1, 0.35, 0.2), (0.12, 0.2, 0.5), (0.8, 0.55, 0.1), (0.2, 0.2, 0.22),
               (0.5, 0.12, 0.35), (0.85, 0.85, 0.82)]
    for bx in range(N):
        x0 = bx * CELL
        wall = np.array([0.35, 0.33, 0.32]) * rng.uniform(0.7, 1.5)
        rect(alb, x0, 0, CELL, h, wall)
        # Sign band, awning, big window, door.
        sign = np.array(awnings[rng.integers(len(awnings))])
        rect(alb, x0 + 4, 8, CELL - 8, 18, sign * 0.8)
        rect(alb, x0 + 10, 14, CELL - 20, 5, (0.9, 0.9, 0.85))
        if rng.random() < 0.6:
            aw = awnings[rng.integers(len(awnings))]
            rect(alb, x0 + 2, 30, CELL - 4, 12, aw)
            for s in range(x0 + 2, x0 + CELL - 4, 8):
                rect(alb, s, 30, 4, 12, np.array(aw) * 0.75)
        glass = np.array((0.16, 0.2, 0.24)) * rng.uniform(0.8, 1.3)
        rect(alb, x0 + 4, 46, 38, 74, glass)
        rect(alb, x0 + 46, 56, 14, 64, (0.12, 0.12, 0.13))
        # Displays: a few coloured shapes behind the glass.
        for _ in range(3):
            c = np.array(awnings[rng.integers(len(awnings))]) * 0.8
            rect(alb, x0 + 6 + int(rng.integers(0, 28)), 90 + int(rng.integers(0, 20)), 6, 10, c)
        lit = np.array([1.0, 0.88, 0.65]) * rng.uniform(0.6, 1.0)
        rect(emi, x0 + 4, 46, 38, 74, lit)
        rect(emi, x0 + 10, 14, CELL - 20, 5, (1.0, 1.0, 0.9))
    return alb, emi


def arches():
    alb = canvas((0.82, 0.72, 0.58))
    noise(alb, 0.02)
    emi = canvas((0, 0, 0))
    yy, xx = np.mgrid[0:CELL, 0:CELL]
    mask = ((xx >= 14) & (xx < 50) & (yy >= 12) & (yy < 58)) & ~((yy < 24) & (np.hypot(xx - 32, yy - 24) > 18))
    for fy in range(N):
        for bx in range(N):
            cell = alb[fy * CELL:(fy + 1) * CELL, bx * CELL:(bx + 1) * CELL]
            cell[mask] = (0.2, 0.22, 0.26)
            if rng.random() < 0.4:
                emi[fy * CELL:(fy + 1) * CELL, bx * CELL:(bx + 1) * CELL][mask] = lit_color()
    return alb, emi


def siding():
    alb = canvas((1.0, 1.0, 1.0))
    for y in range(0, N * CELL, 6):
        rect(alb, 0, y, N * CELL, 1, (0.8, 0.8, 0.8))
    emi = canvas((0, 0, 0))
    for fy in range(N):
        for bx in range(N):
            if (bx + fy) % 3 == 0:
                continue
            x0, y0 = bx * CELL, fy * CELL
            rect(alb, x0 + 16, y0 + 14, 32, 30, (0.95, 0.95, 0.95))
            rect(alb, x0 + 19, y0 + 17, 26, 24, (0.18, 0.22, 0.28))
            rect(alb, x0 + 31, y0 + 17, 2, 24, (0.95, 0.95, 0.95))
            if rng.random() < 0.35:
                rect(emi, x0 + 19, y0 + 17, 26, 24, lit_color())
    return alb, emi


def senakw(name, band_px, lit_ratio):
    """Senakw's glass: deep blue reflective panels (about 1.2 m wide) with dark mullions,
    a sky-glow gradient in each floor, and an orange slab edge (band_px tall) per floor."""
    glass = np.array((0.16, 0.24, 0.42))
    alb = canvas(glass)
    emi = canvas((0, 0, 0))
    orange = np.array((0.80, 0.36, 0.18))
    grad = np.linspace(1.25, 0.8, CELL)[:, None, None]
    for fy in range(N):
        y0 = fy * CELL
        alb[y0:y0 + CELL] = glass * grad * rng.uniform(0.9, 1.1)
        for bx in range(N):
            x0 = bx * CELL
            for k in range(3):
                rect(alb, x0 + k * 21, y0, 2, CELL, (0.07, 0.08, 0.11))
            if rng.random() < lit_ratio:
                k = int(rng.integers(0, 3))
                rect(emi, x0 + k * 21 + 2, y0 + band_px, 19, CELL - band_px, lit_color())
        rect(alb, 0, y0, N * CELL, band_px, orange * rng.uniform(0.92, 1.05))
        rect(alb, 0, y0 + band_px, N * CELL, 2, (0.07, 0.08, 0.11))
    noise(alb, 0.01)
    return alb, emi


def main(out):
    os.makedirs(out, exist_ok=True)
    sets = {
        "office": windows("office", (1.0, 1.0, 1.0), (0.8, 0.8, 0.8), (0.17, 0.21, 0.27), (6, 14, 52, 36), 0.3),
        "ribbon": windows("ribbon", (1.0, 1.0, 1.0), (0.85, 0.85, 0.85), (0.16, 0.2, 0.26), (0, 18, 64, 26), 0.3),
        "walkup": windows("walkup", (1.0, 1.0, 1.0), (0.9, 0.9, 0.88), (0.18, 0.2, 0.24), (18, 16, 28, 30), 0.35,
                          sill=(0.75, 0.75, 0.72)),
        "grid": windows("grid", (1.0, 1.0, 1.0), (0.7, 0.7, 0.7), (0.13, 0.15, 0.18), (10, 10, 44, 44), 0.25),
        "curtain": curtain("curtain", (0.42, 0.5, 0.56), (0.75, 0.78, 0.8), (0.85, 0.87, 0.88), 0.35),
        "curtain_dark": curtain("curtain_dark", (0.22, 0.26, 0.3), (0.35, 0.37, 0.4), (0.3, 0.32, 0.35), 0.3),
        "condo": condo("condo", (0.4, 0.55, 0.58), (0.95, 0.95, 0.94), (0.55, 0.68, 0.7), 0.4),
        "brick": brick(),
        "storefront": storefront(),
        "arches": arches(),
        "siding": siding(),
        # Added last so the textures above keep their random patterns.
        "senakw": senakw("senakw", 5, 0.35),
        "senakw_band": senakw("senakw_band", 22, 0.3),
    }
    for name, (alb, emi) in sets.items():
        save(alb, os.path.join(out, f"{name}.png"))
        save(emi, os.path.join(out, f"{name}_night.png"))
    print("wrote", len(sets) * 2, "textures to", out)


if __name__ == "__main__":
    main(sys.argv[1])
