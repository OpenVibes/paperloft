"""Draws Paperloft's artwork covers: six geometric, six nature, six space. Everything is made here, from
numbers; no outside pictures.

    python3 brand/make-covers.py [name …]      needs numpy, scipy and Pillow

Writes brand/covers/<name>.webp (2400 x 900) and <name>-thumb.webp, and copies both into the Android
app's resources. The Mac build copies the folder into the app. Banners crop these a lot (a wide Mac
window shows about the middle half of the height, a phone nearly all of it), so what matters sits
around FOCUS, the height kept in view. The names, labels and focus values are also in `Cover.swift`,
`Cover.kt` and docs/CONTRACT.md §2.1.
"""
import os
import sys
from multiprocessing import Pool

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates, shift, zoom
from scipy.spatial import Delaunay

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "covers")
ANDROID = os.path.join(HERE, "../apps/android/app/src/main/res/drawable-nodpi")
FW, FH = 2400, 900
SS = int(os.environ.get("COVER_SS", "2"))
W, H = FW * SS, FH * SS
ASPECT = FW / FH


# ---- Tools. Lengths are in picture heights: x runs 0..2.667, y runs 0..1 from the top.

def rgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float32) / 255


def tup(c):
    return tuple(int(round(float(v) * 255)) for v in np.clip(c, 0, 1))


def grid():
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    return (x + .5) / H, (y + .5) / H


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def ramp(t, stops):
    """Colour along `stops` = [(position, hex), …]."""
    ps = [p for p, _ in stops]
    cs = np.array([rgb(c) for _, c in stops])
    return np.stack([np.interp(t, ps, cs[:, i]) for i in range(3)], -1).astype(np.float32)


def over(img, color, a):
    """Paints `color` (one, or one per pixel) over the picture with opacity `a`."""
    a = np.asarray(a, np.float32)[..., None]
    img *= 1 - a
    img += a * color
    return img


def aa(d):
    """Coverage of a shape from its signed distance (negative inside)."""
    return np.clip(.5 - d * H / SS * 1.0, 0, 1)


def noise(rng, cells, octaves=5, gain=.5, shape=None):
    """Smooth noise around 0, about -1..1. `cells` = bumps per picture height."""
    h, w = shape or (H, W)
    out = np.zeros((h, w), np.float32)
    amp, total = 1.0, 0.0
    for _ in range(octaves):
        gh, gw = int(np.ceil(cells)) + 4, int(np.ceil(cells * w / h)) + 4
        g = rng.standard_normal((gh, gw)).astype(np.float32)
        ys = np.linspace(1, 1 + cells, h, dtype=np.float32)
        xs = np.linspace(1, 1 + cells * w / h, w, dtype=np.float32)
        small = map_coordinates(g, np.meshgrid(ys[::4], xs[::4], indexing="ij"), order=3, mode="reflect")
        big = zoom(small, 4, order=1)[:h, :w]
        out += amp * big[:h, :w]
        total += amp * amp
        amp *= gain
        cells *= 2
    return out / np.sqrt(total) / 1.6


def line(rng, cells, octaves=5, gain=.5, n=None):
    """The same in one direction: a ridge line."""
    n = n or W
    x = np.linspace(0, ASPECT, n)
    out, amp = np.zeros(n), 1.0
    for _ in range(octaves):
        k = int(cells * ASPECT) + 5
        g = rng.standard_normal(k)
        out += amp * map_coordinates(g, [x * cells + 1], order=3, mode="reflect")
        amp *= gain
        cells *= 2.03
    return out.astype(np.float32)


class Ink:
    """A mask drawn with polygons, circles and lines (in picture heights)."""

    def __init__(self):
        self.im = Image.new("L", (W, H), 0)
        self.d = ImageDraw.Draw(self.im)

    def poly(self, pts, v=255):
        self.d.polygon([(float(x) * H, float(y) * H) for x, y in pts], fill=v)
        return self

    def disc(self, x, y, r, v=255, ry=None):
        ry = ry or r
        self.d.ellipse([(x - r) * H, (y - ry) * H, (x + r) * H, (y + ry) * H], fill=v)
        return self

    def path(self, pts, w, v=255):
        self.d.line([(float(x) * H, float(y) * H) for x, y in pts], fill=v, width=max(1, int(round(w * H))), joint="curve")
        return self

    def mask(self, blur=0):
        a = np.asarray(self.im, np.float32) / 255
        return gaussian_filter(a, blur * H) if blur else a


def flat(c):
    return np.ones((H, W, 3), np.float32) * rgb(c)


def moved(a, dy, dx):
    """The mask shifted by (dy, dx) picture heights; edges repeat."""
    return shift(a, (dy * H, dx * H), order=1, mode="nearest")


def stars(img, rng, n, where=None, color="F4EFE4", biggest=.0016, power=3.2, floor=.25):
    """Round stars, most of them tiny. `where` = how likely / bright they are at each pixel."""
    layer = np.zeros((H, W), np.float32)
    xs, ys = rng.random(n) * (W - 1), rng.random(n) * (H - 1)
    for x, y, s in zip(xs, ys, rng.random(n) ** power):
        k = 1.0 if where is None else float(where[int(y), int(x)])
        if k <= .02:
            continue
        r = max(.55 * SS, s * biggest * H)
        b = (floor + (1 - floor) * s) * k
        x0, x1, y0, y1 = int(max(0, x - r * 3)), int(min(W, x + r * 3 + 2)), int(max(0, y - r * 3)), int(min(H, y + r * 3 + 2))
        yy, xx = np.mgrid[y0:y1, x0:x1]
        d = np.hypot(xx - x, yy - y) / r
        layer[y0:y1, x0:x1] = np.maximum(layer[y0:y1, x0:x1], b * np.exp(-d * d * 1.1))
    return over(img, rgb(color), np.clip(layer, 0, 1))


# ---- Geometric

def tiles(rng):
    """Quarter circles, leaves and rings on a square grid."""
    inks = ["F3E9D7", "D8432B", "24389C", "E9AE2C", "1B1B26", "8FB0A0"]
    weight = np.array([.30, .17, .17, .15, .10, .11])
    X, Y = grid()
    n = 5
    cx, cy = np.floor(X * n).astype(int), np.floor(Y * n).astype(int)
    u, v = X * n - cx, Y * n - cy
    img = np.zeros((H, W, 3), np.float32)
    cols, last = cx.max() + 1, None
    up = [None] * cols
    for j in range(n):
        last = None
        for i in range(cols):
            m = np.s_[int(j * H / n):int((j + 1) * H / n), int(i * H / n):min(W, int((i + 1) * H / n))]
            a, b = u[m], v[m]
            for _ in range(rng.integers(4)):
                a, b = b, 1 - a
            while True:
                bg, fg, x3 = rng.choice(6, 3, replace=False, p=weight)
                kind = rng.choice(["quarter", "leaf", "rings", "half", "dot", "arch"], p=[.27, .23, .15, .15, .08, .12])
                if (kind, bg) not in (last, up[i]) and bg not in (last or (0, -1))[1:]:
                    break
            last = up[i] = (kind, bg)
            px = n / H * SS  # one final pixel, in cells
            cov = lambda d: np.clip(.5 - d / px, 0, 1)
            r0 = np.hypot(a, b)
            r1 = np.hypot(1 - a, 1 - b)
            cell = np.ones(a.shape + (3,), np.float32) * rgb(inks[bg])
            if kind == "quarter":
                over(cell, rgb(inks[fg]), cov(r0 - 1))
            elif kind == "leaf":
                over(cell, rgb(inks[fg]), cov(np.maximum(r0, r1) - 1))
            elif kind == "rings":
                for k, r in enumerate((1, .75, .5, .25)):
                    over(cell, rgb(inks[fg if k % 2 == 0 else bg]), cov(r0 - r))
            elif kind == "half":
                over(cell, rgb(inks[fg]), cov(np.hypot(a, b - .5) - .5))
                over(cell, rgb(inks[x3]), cov(np.hypot(a - 1, b - .5) - .5))
            elif kind == "dot":
                over(cell, rgb(inks[fg]), cov(np.hypot(a - .5, b - .5) - .5))
                over(cell, rgb(inks[x3]), cov(np.hypot(a - .5, b - .5) - .2))
            else:
                over(cell, rgb(inks[fg]), cov(np.maximum(np.hypot(a - .5, np.minimum(b - .5, 0)) - .5, -b)))
                over(cell, rgb(inks[bg]), cov(np.hypot(a - .5, np.minimum(b - .5, 0)) - .22))
            img[m] = cell
    return img


def ribbons(rng):
    """Striped ribbons that wander over and under each other (Truchet tiles)."""
    X, Y = grid()
    n = 3.6
    gx, gy = X * n + .3, Y * n + .4
    i, j = np.floor(gx).astype(int), np.floor(gy).astype(int)
    u, v = gx - i, gy - j
    flip = rng.integers(0, 2, (j.max() + 1, i.max() + 1)).astype(bool)[j, i]
    u = np.where(flip, 1 - u, u)
    img = flat("0F3B2E")
    px = n / H * SS
    # Two arcs per tile, around opposite corners: the second one is laid over the first.
    for d in (np.hypot(u, v) - .5, np.hypot(1 - u, 1 - v) - .5):
        a = np.abs(d)
        shade = np.exp(-np.clip(a - .34, 0, 1) ** 2 / .0032) * .5
        over(img, rgb("06201A"), shade * (a > .34))
        for r, c in ((.34, "F2E8D5"), (.265, "0F3B2E"), (.215, "E4694A"), (.14, "F2E8D5"), (.10, "E8B44C"), (.035, "0F3B2E")):
            over(img, rgb(c), np.clip(.5 - (a - r) / px, 0, 1))
    return img


def facets(rng):
    """A folded sheet of terracotta, lit from the upper left."""
    step = .115
    pts = []
    for r, y in enumerate(np.arange(-step, 1 + 2 * step, step * .87)):
        for x in np.arange(-step, ASPECT + 2 * step, step):
            pts.append((x + (r % 2) * step / 2 + rng.normal(0, .021), y + rng.normal(0, .021)))
    pts = np.array(pts)
    k = pts * np.array([1.0, 1.0])
    z = .10 * np.sin(k[:, 0] * 3.1 + k[:, 1] * 2.2) + .08 * np.sin(k[:, 0] * 1.3 - k[:, 1] * 4.6 + 1) + rng.normal(0, .017, len(pts))
    light = np.array([-.62, -.58, .53])
    img = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(img)
    for t in Delaunay(pts).simplices:
        p = np.c_[pts[t], z[t]]
        nrm = np.cross(p[1] - p[0], p[2] - p[0])
        nrm = nrm / np.linalg.norm(nrm) * np.sign(nrm[2])
        lit = float(np.clip(nrm @ light, 0, 1))
        c = ramp(np.array([(lit - .12) / .85]), [(0, "3E1420"), (.28, "8E2F28"), (.52, "CC5B34"), (.74, "EFA269"), (1, "FBE6C8")])[0]
        d.polygon([(a * H, b * H) for a, b in pts[t]], fill=tup(c), outline=tup(c))
    return np.asarray(img, np.float32) / 255


def blocks(rng):
    """A city of plain blocks, seen from above, a few of them marigold."""
    img = Image.new("RGB", (W, H), tup(rgb("1D2A4D")))
    d = ImageDraw.Draw(img)
    s = .062
    dx, dy = s * .866, s * .5
    hill = noise(np.random.default_rng(4), 2.2, 3, shape=(300, 800))
    n = int(ASPECT / dx) + 24
    for q in range(-6, int(1.9 / dy) + 14):
        for r in range(-(n // 2) - 2, n // 2 + 3):
            if (q + r) % 2:
                continue
            x, y = ASPECT / 2 + r * dx, q * dy - .1
            hv = hill[int(np.clip(y, 0, .999) * 300), int(np.clip(x / ASPECT, 0, .999) * 800)]
            h = round(float(np.clip(.5 + hv * .9 + rng.normal(0, .20), 0, 1.6)) * 5) / 5 * .16
            y -= h - .06
            gold = rng.random() < .055
            t = float(np.clip(h / .22, 0, 1))
            top = rgb("F2B233") if gold else ramp(np.array([t]), [(0, "8FA6C6"), (.5, "C6D3E3"), (1, "F3F1EA")])[0]
            left = rgb("C9812A") if gold else ramp(np.array([t]), [(0, "48618F"), (1, "7D97BD")])[0]
            right = rgb("7E4A22") if gold else ramp(np.array([t]), [(0, "22335E"), (1, "34497A")])[0]
            P = lambda *p: [(a * H, b * H) for a, b in p]
            low = y + h + .30
            d.polygon(P((x - dx, y), (x, y + dy), (x, low + dy), (x - dx, low)), fill=tup(left))
            d.polygon(P((x + dx, y), (x, y + dy), (x, low + dy), (x + dx, low)), fill=tup(right))
            d.polygon(P((x, y - dy), (x + dx, y), (x, y + dy), (x - dx, y)), fill=tup(top))
    return np.asarray(img, np.float32) / 255


def overprint(rng):
    """Discs printed in three inks; where they overlap the inks mix."""
    X, Y = grid()
    paper = rgb("F5EFE3")
    img = np.ones((H, W, 3), np.float32) * paper
    red, blue, yellow = rgb("EE5A36"), rgb("2A5BB0"), rgb("F6C445")

    def ink(c, a):
        img[...] = img * (1 - a[..., None] * (1 - c))

    def disc(x, y, r, c, fill):
        d = np.hypot(X - x, Y - y)
        a = aa(d - r)
        if fill == "rings":
            p = .021
            a = a * np.clip(.5 + (np.abs(((d / p) % 1) - .5) - .24) * p * H / SS, 0, 1)
        elif fill == "lines":
            p, t = .0165, (X * .5 + Y * .866)
            a = a * np.clip(.5 + (np.abs(((t / p) % 1) - .5) - .23) * p * H / SS, 0, 1)
        elif fill == "dots":
            p = .024
            ux, uy = (X * .9239 + Y * .3827) / p, (-X * .3827 + Y * .9239) / p
            rr = p * .62 * np.sqrt(np.clip(.12 + .9 * (X - (x - r)) / (2 * r), 0, 1))
            a = a * aa(np.hypot(ux - np.round(ux), uy - np.round(uy)) * p - rr)
        ink(c, a)

    disc(.30, .56, .40, yellow, "flat")
    disc(.72, .44, .34, red, "dots")
    disc(1.02, .60, .27, blue, "lines")
    disc(1.42, .47, .42, red, "flat")
    disc(1.80, .55, .33, blue, "rings")
    disc(1.62, .80, .17, yellow, "flat")
    disc(2.23, .46, .37, yellow, "flat")
    disc(2.44, .60, .26, red, "lines")
    disc(2.10, .28, .10, blue, "flat")
    disc(.10, .30, .15, blue, "flat")
    return img


def arches(rng):
    """Rows of nested arches, each row standing in front of the last."""
    X, Y = grid()
    img = flat("4B1F35")
    sets = [["FBEBD5", "C8506A", "F2A587", "4B1F35", "E9B44C"], ["1F6F6B", "FBEBD5", "4B1F35", "F2A587", "C8506A"],
            ["F2A587", "4B1F35", "FBEBD5", "1F6F6B", "FBEBD5"], ["C8506A", "FBEBD5", "1F6F6B", "E9B44C", "4B1F35"]]
    w = ASPECT / 7
    rows = int(1.3 / (w * .5)) + 2
    for r in range(rows):
        base = r * w * .5 + w * .12
        off = (r % 2) * w / 2
        i = np.floor((X + off) / w)
        cx = (i + .5) * w - off
        pick = (i.astype(int) * 3 + r * 5 + (i.astype(int) * r) % 3) % 4
        d = np.hypot(X - cx, np.minimum(Y - base, 0))
        below = Y > base - w
        for k, f in enumerate((1.0, .80, .60, .40, .20)):
            c = np.array([rgb(s[k]) for s in sets])[pick]
            over(img, c, aa(d - w * .5 * f) * below)
    return img


# ---- Nature

def ridge_layer(img, y, color, foot, mist=.30, power=1.0):
    """Everything below the line `y` (one height per column): `color` at the top fading to `foot`."""
    _, Y = GRID()
    a = aa(y[None, :] - Y)
    soft = gaussian_filter1d(y, .09 * H, mode="nearest")  # fog lies level; it doesn't copy every notch
    t = np.clip((Y - soft[None, :]) / mist, 0, 1) ** power
    c = rgb(color) * (1 - t[..., None]) + rgb(foot) * t[..., None]
    return over(img, c, a)


_grid = None


def GRID():
    global _grid
    if _grid is None:
        _grid = grid()
    return _grid


def ridges(rng):
    """Mountains at first light, one tree on the nearest shoulder."""
    X, Y = GRID()
    img = ramp(Y + noise(rng, 1.2, 3) * .02, [(0, "6F98AC"), (.22, "A9BFC0"), (.42, "F1D3AE"), (.56, "F7E3C6"), (1, "F7E3C6")])
    sun = np.hypot(X - 1.86, Y - .355)
    over(img, rgb("FBE9CB"), .75 * np.exp(-(sun / .30) ** 2))
    over(img, rgb("FFF8E6"), aa(sun - .058))
    cols = [("D6C3B4", "F0DCC5"), ("B9B5B0", "E9D6C3"), ("8FA3A8", "D9CDC1"), ("64868F", "BCC3BF"), ("3F6771", "94AAAB"), ("234A56", "5E8089"), ("12303B", "1C424E")]
    x = np.linspace(0, ASPECT, W)
    for k, (c, foot) in enumerate(cols):
        t = k / (len(cols) - 1)
        l = line(rng, 1.5 + 1.6 * t, 7, .47)
        sharp = -np.abs(line(rng, 1.3 + 1.1 * t, 5, .5)) if k < 5 else 0
        y = .43 + .47 * t ** 1.12 - (.050 + .02 * t) * l - .055 * sharp * (1 - t)
        if k == 6:
            y = .90 - .20 * smooth(.95, .10, x) - .012 * l - .10 * smooth(2.2, 2.67, x)
        ridge_layer(img, y.astype(np.float32), c, foot, mist=.10 + .10 * t)
    ink, tx = Ink(), .47
    ty = .90 - .20 * float(smooth(.95, .10, np.array(tx)))
    fir(ink, tx, ty + .012, .155, rng)
    fir(ink, tx + .075, ty + .035, .085, rng)
    over(img, rgb("12303B"), ink.mask())
    return img


def fir(ink, x, base, h, rng, v=255):
    """One fir tree: a trunk and drooping, ragged branches."""
    ink.poly([(x - h * .018, base), (x + h * .018, base), (x + h * .006, base - h), (x - h * .006, base - h)], v)
    n = 13
    for i in range(n):
        t = (i + .4) / n
        y = base - h * (.10 + .88 * t)
        w = h * .235 * (1 - t) ** .85 * rng.uniform(.82, 1.12) + h * .008
        drop = h * (.045 + .035 * (1 - t))
        up = h * .085
        for s in (-1, 1):
            ww = w * rng.uniform(.86, 1.1)
            ink.poly([(x, y - up), (x + s * ww * .45, y + drop * .15), (x + s * ww, y + drop), (x + s * ww * .55, y + drop * .72), (x, y + drop * .55)], v)


def dunes(rng):
    """Desert dunes in low sun: one side lit, one in shade, three walkers on a crest."""
    X, Y = GRID()
    img = ramp(Y, [(0, "8FB9C4"), (.30, "CFDDD2"), (.50, "F7E4C3"), (1, "F7E4C3")])
    over(img, rgb("FFF6DF"), aa(np.hypot(X - .30, Y - .33) - .046))
    # peak x, peak y, half widths left/right, how the edge between light and shade winds down
    specs = [(1.95, .40, 1.3, 1.2, "EFC596", "C99879", .10, .9), (.62, .43, 1.1, 1.25, "EDB97F", "BC7F62", .13, 1.1),
             (1.42, .50, 1.05, 1.15, "E9A766", "A3614B", .16, 1.0), (2.42, .60, 1.2, 1.0, "E39753", "8D4C3E", .18, 1.2), (.30, .69, 1.2, 1.9, "D98645", "74382F", .20, 1.0)]
    crest = None
    for k, (px, py, wl, wr, lit, dark, sway, f) in enumerate(specs):
        x = X[0]
        d = x - px
        fall = np.where(d < 0, (np.abs(d) / wl) ** 1.35, (np.abs(d) / wr) ** 1.2)
        y = py + .42 * fall + .012 * line(rng, 1.1, 2) * smooth(0, .4, np.abs(d))
        a = aa(y[None] - Y)
        depth = np.clip(Y - py, 0, 1)
        edge = px + sway * np.sin(depth * 6.2 * f) * (depth / .25 + .15) ** .8 + .28 * depth
        s = smooth(-.0025, .0025 + .02 * depth, X - edge)
        grain = .5 + .5 * np.sin((Y - y[None]) * 330 / (1 + k * .15) + 9 * np.sin(X * 3.1 + k) + 2.2 * np.sin(X * 11 + Y * 17))
        fade = np.clip((Y - y[None]) / .5, 0, 1)[..., None]
        L = rgb(lit) * (1 - fade) + rgb(lit) * .86 * fade
        L = L * (1 - .045 * grain * smooth(.0, .10, Y - y[None]))[..., None]
        D = rgb(dark) * (1 - fade) + (rgb(dark) * .55 + rgb(lit) * .30) * fade
        over(img, L * (1 - s[..., None]) + D * s[..., None], a)
        if k == 2:
            crest = (x, y, px)
    x, y, px = crest
    ink = Ink()
    for i, gx in enumerate((px - .245, px - .205, px - .150)):
        gy = float(np.interp(gx, x, y)) + .002
        h = (.036, .033, .037)[i]
        ink.poly([(gx - h * .16, gy), (gx + h * .20, gy), (gx + h * .11, gy - h * .74), (gx - h * .11, gy - h * .74)]).disc(gx + h * .02, gy - h * .86, h * .13)
    over(img, rgb("4A2422"), ink.mask())
    return img


def pines(rng):
    """A winter forest in fog under the moon; someone is home."""
    X, Y = GRID()
    img = ramp(Y, [(0, "16323E"), (.35, "3F6671"), (.62, "9DB8B8"), (1, "D3DDD6")])
    m = np.hypot(X - 2.02, Y - .30)
    over(img, rgb("DCE8E2"), .38 * np.exp(-(m / .20) ** 2))
    over(img, rgb("F6F3E4"), aa(m - .062))
    layers = [("8FAEB1", .60, .15, 78, .012), ("6A919A", .665, .20, 60, .015), ("446E7A", .74, .27, 44, .02), ("234A57", .83, .36, 26, .025), ("0C2530", 1.09, .60, 15, .02)]
    for k, (c, base, h, n, wob) in enumerate(layers):
        g = base + wob * line(rng, 1.0, 3)
        ink = Ink()
        xs = (np.arange(n) + rng.uniform(-.38, .38, n)) / n * (ASPECT + .3) - .15
        for tx in xs:
            if k == 3 and 1.06 < tx < 1.46:
                continue
            hh = h * rng.uniform(.62, 1.12)
            if k == 4:  # the nearest trees frame the picture
                if abs(tx - 1.30) < .78:
                    continue
                hh *= .45 + .75 * smooth(.78, 1.30, abs(tx - 1.30))
            fir(ink, tx, float(np.interp(tx, X[0], g)) + .01, hh, rng)
        over(img, rgb(c), ink.mask(.0035 if k == 4 else 0))
        foot = ["A9C2C2", "93B0B4", "D7E1DB", "EDF1EA", "0C2530"][k]
        ridge_layer(img, g.astype(np.float32), c if k < 2 else foot, foot, .06)
        if k == 3:
            cx, cy = 1.26, float(np.interp(1.26, X[0], g)) + .012
            over(img, rgb("F5B85A"), .55 * np.exp(-((X - cx) ** 2 + ((Y - cy + .02) * 1.5) ** 2) / .0052))
            over(img, rgb("17303A"), Ink().poly([(cx - .072, cy), (cx + .072, cy), (cx + .072, cy - .058), (cx - .072, cy - .058)]).mask())
            over(img, rgb("F1F3EC"), Ink().poly([(cx - .092, cy - .050), (cx + .092, cy - .050), (cx + .052, cy - .112), (cx - .052, cy - .112)]).poly([(cx + .030, cy - .10), (cx + .030, cy - .135), (cx + .047, cy - .135), (cx + .047, cy - .10)]).mask())
            w = Ink()
            for ox in (-.042, .018):
                w.poly([(cx + ox, cy - .016), (cx + ox + .026, cy - .016), (cx + ox + .026, cy - .042), (cx + ox, cy - .042)])
            over(img, rgb("FFCB6B"), w.mask())
        if k < 3:
            over(img, rgb("C9D8D4"), .30 * np.exp(-((Y - base - .02) / .05) ** 2) * (.7 + .5 * noise(rng, 1.5, 3)).clip(0, 1))
    return img


def harbour(rng):
    """The sun touching the sea, its light in broken bars, one sail."""
    X, Y = GRID()
    hz, sx = .52, 1.52
    img = ramp(Y, [(0, "1F4A5C"), (.20, "4F7A80"), (.36, "C9A583"), (.46, "F0A468"), (hz, "F7C485"), (1, "F7C485")])
    for _ in range(26):  # thin flat clouds
        cx, cy, l, t = rng.uniform(0, ASPECT), rng.uniform(.10, .44), rng.uniform(.18, .62), rng.uniform(.003, .010)
        d = ((X - cx) / l) ** 2 + ((Y - cy - .006 * np.sin(X * 9 + cy * 60)) / t) ** 2
        over(img, ramp(np.array([cy / hz]), [(0, "2F5B69"), (.6, "9A7F78"), (1, "E27F55")])[0], .75 * smooth(1, .1, d))
    r = np.hypot(X - sx, Y - (hz - .045))
    over(img, rgb("FFE2A4"), .45 * np.exp(-(r / .23) ** 2))
    over(img, rgb("FFF1CC"), aa(r - .125))
    far = hz + .003 - .034 * np.clip(line(rng, 2.0, 5) + .25, 0, 3) * smooth(1.0, .2, X[0]) - .024 * np.clip(line(rng, 2.4, 5) + .3, 0, 3) * smooth(2.05, 2.5, X[0])
    over(img, rgb("6E6A72"), aa(far[None] - Y) * (Y < hz))
    sea = ramp((Y - hz) / (1 - hz), [(0, "C78A68"), (.10, "7E7F7C"), (.35, "2F6069"), (1, "0F3542")])
    over(img, sea, aa(hz - Y))
    ink, dark = Ink(), Ink()
    for _ in range(5200):
        t = rng.random() ** 1.7
        y = hz + .004 + t * (1 - hz)
        l = (.010 + .085 * t) * rng.uniform(.4, 1.5)
        h = (.0011 + .0062 * t) * rng.uniform(.6, 1.2)
        spread = .085 + .30 * t
        if rng.random() < .40:
            x = sx + rng.normal(0, 1) * spread * .55
            ink.disc(x, y, l * .8, ry=h, v=int(255 * np.exp(-((x - sx) / spread) ** 2 * .6)))
        else:
            dark.disc(rng.uniform(0, ASPECT), y, l * 1.3, ry=h * .9, v=int(rng.uniform(40, 120)))
    over(img, rgb("0C2E3B"), dark.mask() * .55)
    over(img, ramp((Y - hz) / (1 - hz), [(0, "FFEFC4"), (.5, "FBC27E"), (1, "EE9A5F")]), ink.mask())
    b = Ink()
    bx, by, s = .92, hz + .035, .105
    b.poly([(bx - s * .42, by - s * .10), (bx + s * .46, by - s * .10), (bx + s * .30, by + s * .03), (bx - s * .32, by + s * .03)])
    b.poly([(bx - s * .02, by - s * .14), (bx - s * .02, by - s * 1.25), (bx - s * .46, by - s * .16)])
    b.poly([(bx + s * .03, by - s * .14), (bx + s * .03, by - s * 1.10), (bx + s * .40, by - s * .18)])
    over(img, rgb("15303B"), b.mask())
    for i in range(9):
        over(img, rgb("15303B"), Ink().disc(bx + rng.normal(0, .008), by + .010 + i * .009, s * (.36 - i * .032), ry=.0021).mask() * (.7 - i * .06))
    return img


def valley(rng):
    """A river valley cut from stacked paper."""
    X, Y = GRID()
    f = noise(rng, 1.15, 4, .38)
    river = Y - (.52 + .17 * np.sin(X * 2.35 + .5) + .06 * np.sin(X * 5.3))
    f = np.abs(river) * 1.95 + .30 * f
    cols = ["0E3A46", "14514F", "20695A", "3F8463", "73A06A", "A9BC74", "D8D28D", "F0E4B4", "FBF4DC"]
    img = flat(cols[0])
    glint = np.clip(np.sin((river + .02 * np.sin(X * 14)) * 260) - .72, 0, 1) * 1.8
    over(img, rgb("3E8C93"), np.clip(glint, 0, 1) * .55)
    lv = [.13, .24, .36, .48, .61, .75, .90, 1.06]
    gy, gx = np.gradient(f)
    g = np.hypot(gx, gy) + 1e-7
    fibre = noise(rng, 220, 2) * .007
    for t, c in zip(lv, cols[1:]):
        a = np.clip(.5 + (f - t) / g / SS, 0, 1)
        sh = gaussian_filter(a, .013 * H)
        sh = moved(sh, .012, .008)
        over(img, rgb("06222A"), np.clip(sh, 0, 1) * .50)
        lip = np.clip(a - moved(a, .0022, .0016), 0, 1)
        over(img, rgb(c) + fibre[..., None], a)
        over(img, rgb("FFFFFF"), lip * .30)
    return img


def meadow(rng):
    """Poppies and tall grass against a pale evening."""
    X, Y = GRID()
    img = ramp(Y, [(0, "BFD3CE"), (.40, "EFE3C8"), (.70, "F6D9AE"), (1, "EFC08D")])
    over(img, rgb("FFF7E2"), aa(np.hypot(X - 2.05, Y - .43) - .105) * .95)
    hill = .70 + .03 * line(rng, .8, 3)
    ridge_layer(img, hill.astype(np.float32), "B9BE96", "9DAE85", .2)
    hill = .77 + .03 * line(rng, 1.0, 3)
    ridge_layer(img, hill.astype(np.float32), "8AA27C", "6F8F6E", .2)

    def blades(n, top, c, w, blur, spread):
        ink = Ink()
        for x in rng.uniform(-.1, ASPECT + .1, n):
            h = rng.uniform(.45, 1) * spread * (1 + .35 * np.sin(x * 2.4 + 1))
            lean = rng.normal(.10, .16) * h
            t = np.linspace(0, 1, 9)
            cx, cy = x + lean * t ** 2, top + spread - h * t + spread * .2
            half = w * (1 - t) ** .7 * .5
            ink.poly(list(zip(cx - half, cy)) + list(zip(cx[::-1] + half[::-1], cy[::-1])))
        over(img, rgb(c), ink.mask(blur))

    def poppy(x, y, s, base, c, blur=0, stem="2E5A46"):
        bx = x - s * rng.uniform(-1.0, 1.4)
        t = np.linspace(0, 1, 16)
        ink = Ink().path(list(zip(bx + (x - bx) * t ** 1.8, base + (y - base) * t)), s * .085)
        over(img, rgb(stem), ink.mask(blur))
        turn, open_ = rng.uniform(-.55, .55), rng.uniform(.62, .98)
        ca, sa = np.cos(turn), np.sin(turn)
        # Back petals, then the two sides, then the front one, which is the lightest.
        petals = [(-.30, -.34, .62, .56, .74), (.34, -.36, .60, .54, .80), (-.46, .04, .56, .56, .90), (.48, .02, .54, .58, .86), (.02, .26, .70, .50, 1.0)]
        box = np.s_[max(0, int((y - 1.7 * s) * H)):max(0, int((y + 1.7 * s) * H)), max(0, int((x - 1.7 * s) * H)):max(0, int((x + 1.7 * s) * H))]
        part = img[box]
        if not part.size:
            return
        px, py = (X[box] - x) / s, (Y[box] - y) / s
        pu, pv = px * ca + py * sa, (-px * sa + py * ca) / open_
        for ox, oy, rx, ry, k in petals:
            rx, ry = rx * rng.uniform(.92, 1.10), ry * rng.uniform(.92, 1.10)
            u, v = pu - ox, pv - oy
            ang = np.arctan2(v, u)
            wave = .05 * np.sin(ang * 5 + rng.uniform(0, 6)) + .02 * np.sin(ang * 14 + rng.uniform(0, 6))
            d = (np.hypot(u / rx, v / ry) - 1 - wave) * min(rx, ry) * s * open_
            a = np.clip(.5 - d * H / SS, 0, 1) if not blur else smooth(blur * 1.8, -blur * 1.8, d)
            fold = 1 - .26 * np.exp(-(np.hypot(pu, pv) / .42) ** 2) + .07 * np.clip(-v / ry, -1, 1) + .025 * np.sin(ang * 22)
            over(part, rgb(c) * k * fold[..., None], a)
        hx, hy = x + .04 * s, y - .06 * s * open_
        heart = Ink().disc(hx, hy, s * .20, ry=s * .19 * open_)
        over(img, rgb("2A1C22"), heart.mask(blur))
        if not blur and s > .03:
            dots = Ink()
            for q in np.linspace(0, 2 * np.pi, 15)[:-1]:
                dots.disc(hx + np.cos(q) * s * .30, hy + np.sin(q) * s * .29 * open_, s * .028)
            over(img, rgb("2A1C22"), dots.mask())
            over(img, rgb("8FA36A"), Ink().disc(hx, hy, s * .085, ry=s * .08 * open_).mask())

    blades(900, .60, "6E9270", .0060, 0, .26)
    for x in rng.uniform(0, ASPECT, 26):
        poppy(x, rng.uniform(.60, .74), rng.uniform(.012, .019), .95, "DD6A48", stem="5E8465")
    blades(800, .62, "40715A", .0085, 0, .38)
    for x, y, s in [(.22, .50, .050), (.52, .62, .040), (.80, .44, .056), (1.10, .60, .036), (1.36, .53, .046), (1.67, .63, .040), (2.00, .57, .048), (2.38, .49, .055), (2.56, .65, .038)]:
        poppy(x, y, s, 1.05, "D9442C")
    blades(420, .66, "1F4A3E", .0125, .0008, .44)
    blades(60, .55, "12352E", .030, .010, .60)
    poppy(1.93, .93, .13, 1.4, "C23A28", blur=.010)
    poppy(.02, .84, .15, 1.4, "C23A28", blur=.012)
    return img


# ---- Space

def saturn(rng):
    """A ringed planet, side-lit, its shadow lying across the rings."""
    X, Y = GRID()
    img = flat("0B0D14")
    over(img, rgb("1B2030"), .5 * np.clip(noise(rng, 1.0, 4) + .2, 0, 1))
    stars(img, rng, 900)
    cx, cy, R, tilt, open_ = 1.62, .50, .232, -.30, .27
    ct, st = np.cos(tilt), np.sin(tilt)
    u, v = ((X - cx) * ct + (Y - cy) * st) / R, (-(X - cx) * st + (Y - cy) * ct) / R
    L = np.array([-.80, -.30, .52])
    L /= np.linalg.norm(L)
    r2 = u * u + v * v
    z = np.sqrt(np.clip(1 - r2, 0, 1))
    # The planet: soft bands along its latitude.
    lat = v * np.sqrt(1 - open_ ** 2) - z * open_
    bands = ramp(np.clip(.5 + lat * .5 + .010 * np.sin(u * 9 + lat * 30), 0, 1),
                 [(0, "8C6A4E"), (.14, "B98F66"), (.24, "D9B586"), (.33, "C79E70"), (.42, "EBCFA0"), (.50, "F3DDB4"), (.57, "DDB585"), (.66, "EACB99"), (.76, "C2946A"), (.88, "A37A58"), (1, "765843")])
    lu, lv = L[0] * ct + L[1] * st, -L[0] * st + L[1] * ct
    lit = np.clip(u * lu + v * lv + z * L[2], 0, 1)
    body = bands * (.035 + 1.10 * lit ** .85)[..., None]
    # The rings lie in the plane v = open_ * depth.
    rr = np.hypot(u, v / open_)
    prof = np.interp(rr, [1.22, 1.24, 1.38, 1.52, 1.54, 1.72, 1.93, 1.95, 1.955, 2.02, 2.03, 2.16, 2.265, 2.27, 2.275, 2.30, 2.32],
                     [0, .22, .30, .42, .80, .92, .86, .80, .06, .05, .62, .66, .60, .12, .55, .45, 0])
    fine = np.interp(rr, np.linspace(1.2, 2.35, 420), .84 + .16 * np.random.default_rng(3).standard_normal(420).clip(-2, 2) * .6)
    prof = np.clip(prof * fine, 0, 1)
    rc = ramp((rr - 1.2) / 1.15, [(0, "7D6650"), (.3, "D9BD93"), (.6, "F1DFBB"), (1, "BFA482")])
    # Shadow of the planet on the rings: points whose way to the sun passes through the ball.
    dz = -v / open_ * np.sqrt(1 - open_ ** 2)
    pl = u * lu + v * lv + dz * L[2]
    away = np.sqrt(np.clip(u * u + v * v + dz * dz - pl * pl, 0, None))
    dark = smooth(1.03, .97, away) * (pl < 0)
    rc = rc * (1 - .93 * dark)[..., None]
    px = 1 / (R * H / SS)
    ball = np.clip(.5 - (np.sqrt(r2) - 1) / px, 0, 1)
    over(img, rc, prof * (v < 0))
    over(img, body, ball)
    # Shadow of the rings on the planet.
    s = np.clip(np.interp(np.hypot(u, (v + .16) / open_), [1.2, 1.25, 1.9, 2.0, 2.3], [0, .35, .5, .1, 0]), 0, 1) * (v < .05) * ball
    over(img, rgb("20140F"), s * .55 * smooth(0, .4, lit))
    over(img, rc, prof * (v >= 0))
    for mx, my, mr, c in ((.62, .37, .021, "D8CBB6"), (.93, .66, .010, "C9A98A"), (2.45, .29, .013, "CFC6B8")):
        d = np.hypot(X - mx, Y - my) / mr
        mz = np.sqrt(np.clip(1 - d * d, 0, 1))
        ml = np.clip((X - mx) / mr * L[0] + (Y - my) / mr * L[1] + mz * L[2], 0, 1)
        over(img, rgb(c) * (.04 + ml)[..., None], np.clip(.5 - (d - 1) * mr * H / SS, 0, 1))
    return img


def eclipse(rng):
    """The Moon covering the Sun: a black disc in a pearl corona."""
    X, Y = GRID()
    cx, cy, R = 1.36, .49, .165
    dx, dy = X - cx, Y - cy
    r, th = np.hypot(dx, dy) / R, np.arctan2(dy, dx)
    img = ramp(np.clip(r / 8, 0, 1), [(0, "1A2030"), (.35, "0D111C"), (1, "05070D")])
    stars(img, rng, 420, where=smooth(2.0, 4.5, r))
    k = 4096
    a = np.linspace(-np.pi, np.pi, k, endpoint=False)

    def around(freqs, seed):
        g, s = np.random.default_rng(seed), np.zeros(k)
        for f in freqs:
            s += g.normal() * np.cos(f * a) + g.normal() * np.sin(f * a)
        return s / np.sqrt(len(freqs))

    pick = lambda s, twist: np.interp((th + twist + np.pi) % (2 * np.pi) - np.pi, a, s)
    broad = 1.0 + .55 * np.abs(np.cos(th + .42)) ** 3 + .30 * pick(around(range(2, 9), 1), 0)
    out = np.clip(r - 1, 0, None)
    rays = 1 + .34 * pick(around(range(18, 60), 2), .05 * out) + .15 * pick(around(range(70, 190), 5), -.04 * out)
    glow = np.exp(-out / (.20 * broad)) * .95 + .42 * np.exp(-out / (.62 * broad)) * np.clip(rays, 0, 2) + .13 * np.exp(-out / (1.7 * broad)) * np.clip(rays, 0, 2)
    c = ramp(np.clip(glow, 0, 1), [(0, "3B4A66"), (.25, "8FA0B8"), (.6, "E3E4E2"), (1, "FFFDF5")])
    over(img, c, np.clip(glow, 0, 1) * (r > .99))
    over(img, rgb("E4553F"), .85 * np.exp(-((r - 1.004) / .010) ** 2) * np.clip(pick(around(range(3, 22), 8), 0) * .9 + .15, 0, 1))
    disc = np.clip(.5 - (r - 1) * R * H / SS, 0, 1)
    over(img, rgb("07090F") + .016 * np.clip(noise(rng, 9, 4), 0, 1)[..., None], disc)
    bx, by = cx + R * np.cos(-.72), cy + R * np.sin(-.72)  # the last bead of sunlight
    d = np.hypot(X - bx, Y - by)
    over(img, rgb("FFFBEF"), np.clip(1.25 * np.exp(-(d / .013) ** 2) + .50 * np.exp(-d / .030), 0, 1))
    return img


def craters(rng, u, v, n, lo, hi, box):
    """Height of a cratered plain at ground points (u, v)."""
    z = np.zeros_like(u)
    x0, x1, y0, y1 = box
    for r in lo * (hi / lo) ** (rng.random(n) ** 2.6):
        x, y = rng.uniform(x0, x1), rng.uniform(y0, y1)
        m = (np.abs(u - x) < 2 * r) & (np.abs(v - y) < 2 * r)
        if not m.any():
            continue
        d = np.hypot(u[m] - x, v[m] - y) / r
        bowl = np.where(d < 1, (d * d - 1) * .34 + .12, .12 * np.exp(-((d - 1) / .28) ** 2))
        z[m] += bowl * r * rng.uniform(.6, 1.0)
    return z


def earthrise(rng):
    """Earth, half lit, above the grey plains of the Moon."""
    X, Y = GRID()
    img = flat("06080D")
    stars(img, rng, 500)
    L = np.array([-.86, -.30, .40])
    L /= np.linalg.norm(L)
    cx, cy, R = 1.72, .385, .130
    u, v = (X - cx) / R, (Y - cy) / R
    r = np.hypot(u, v)
    z = np.sqrt(np.clip(1 - r * r, 0, 1))
    b = np.s_[int((cy - R * 1.6) * H):int((cy + R * 1.6) * H), int((cx - R * 1.6) * H):int((cx + R * 1.6) * H)]
    U, V, Z = u[b], v[b], z[b]
    n1 = noise(rng, 3.2, 6, .55, U.shape)
    swirl = 1.1 * noise(rng, 2.2, 3, .5, U.shape)
    yy, xx = np.mgrid[0:U.shape[0], 0:U.shape[1]].astype(np.float32)
    warp = lambda f, k: map_coordinates(f, [yy + swirl * k * SS, xx + np.roll(swirl, 90, 0) * k * SS * 1.8], order=1, mode="reflect")
    cloud = warp(noise(rng, 3.4, 6, .60, U.shape), 34)
    sea = ramp(np.clip(.5 + n1 * .3, 0, 1), [(0, "12335C"), (1, "2A6493")])
    land = ramp(np.clip(.5 + warp(n1, 8), 0, 1), [(0, "3F6B45"), (.6, "9A8656"), (1, "C9AF7E")])
    e = sea * 1.0
    over(e, land, smooth(.24, .33, n1 - .10 * V))
    over(e, rgb("F4F6F5"), np.clip(smooth(-.10, .80, cloud + .30 * np.abs(V) ** 2) * .95 + .6 * smooth(.80, .97, np.abs(V)), 0, 1))
    lit = np.clip(U * L[0] + V * L[1] + Z * L[2], 0, 1)
    rim = (1 - Z) ** 3
    e = e * (.012 + 1.12 * lit ** .8)[..., None] + rgb("7FB4E8") * (rim * lit * .75)[..., None]
    part = img[b]
    out = np.clip(r[b] - 1, 0, None)
    over(part, rgb("5E9BDC"), .50 * np.exp(-out / .035) * np.clip(U * L[0] + V * L[1] + .15, 0, 1) * (r[b] >= 1))
    over(part, e, np.clip(.5 - (r[b] - 1) * R * H / SS, 0, 1))
    # The ground: a plain in perspective, shaded from its height; hills along the horizon.
    x = X[0]
    hz = .610 - .028 * line(rng, 1.3, 6, .5) - .030 * smooth(.9, .1, x) + .02 * np.sin(x * 2.2)
    q = np.clip(Y - (hz.mean() - .085), .02, None)
    depth = .30 / q
    gu, gv = (X - ASPECT / 2) * depth, depth
    box = (-3.2, 3.2, .5, 3.4)
    zc = craters(rng, gu, gv, 34, .16, .42, box) + craters(rng, gu, gv, 420, .022, .13, box)
    zc += (.022 * noise(rng, 3.0, 3) + .0022 * noise(rng, 26, 4, .6)) * np.clip(depth, 0, 1.6)
    zc = gaussian_filter(zc, .0009 * H)
    dzx = np.gradient(zc, axis=1) / (np.gradient(gu, axis=1) + 1e-9)
    dzy = np.gradient(zc, axis=0) / (np.gradient(gv, axis=0) - 1e-9)
    # A low sun on the left, the same one that lights the Earth.
    l = np.array([-.80, -.18, .46])
    l /= np.linalg.norm(l)
    norm = np.sqrt(dzx ** 2 + dzy ** 2 + 1)
    sh = np.clip((-dzx * l[0] - dzy * l[1] + l[2]) / norm, 0, 1)
    tone = ramp(sh, [(0, "0B0C10"), (.28, "3A3A3D"), (.50, "77746D"), (.72, "ABA69A"), (1, "E9E4D6")])
    near = smooth(1.05, .62, Y)
    tone = tone * (.62 + .38 * near + .03 * noise(rng, 120, 2))[..., None]
    over(img, tone, aa(hz[None] - Y))
    return img


def nebula(rng):
    """A cliff of dust, lit from above by the stars it is making."""
    X, Y = GRID()
    a, b = noise(rng, 1.3, 5, .52), noise(rng, 1.5, 5, .52)
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    warp = lambda f, k: map_coordinates(f, [yy + b * k * H, xx + a * k * H], order=1, mode="reflect")
    gas, warm, fil = warp(noise(rng, 1.6, 7, .55), .16), warp(noise(rng, .9, 4, .5), .12), warp(noise(rng, 3.2, 7, .62), .10)
    heart = np.exp(-(((X - 1.55) / .85) ** 2 + ((Y - .42) / .46) ** 2))
    d = np.clip(.34 + .42 * gas + .75 * heart - .22, 0, 1.3)
    d *= .72 + .42 * np.clip(1 - np.abs(fil) * 2.1, 0, 1)
    hue = np.clip(.5 + .55 * warm + .55 * (X - 1.45) * -.55, 0, 1)
    rust = ramp(np.clip(d, 0, 1), [(0, "0A0A10"), (.28, "3A1518"), (.52, "963A26"), (.75, "E08A4B"), (1, "FFE9C2")])
    green = ramp(np.clip(d, 0, 1), [(0, "070C12"), (.28, "0D2F38"), (.52, "1F6B6A"), (.75, "7DBBA3"), (1, "F4F1D8")])
    img = rust * (1 - hue[..., None]) + green * hue[..., None]
    stars(img, rng, 1500, where=np.clip(1.1 - d * .5, .2, 1))
    # The cliff: a long ragged bank of dust, higher on the left, with a few peaks.
    x = X[0]
    top = .80 - .30 * smooth(1.25, .10, x) - .16 * np.exp(-((x - .98) / .17) ** 2) - .10 * np.exp(-((x - 1.42) / .10) ** 2) - .13 * smooth(2.05, 2.6, x) - .030 * line(rng, 3.0, 4)
    pill = (Y - top[None]) * .8 + .070 * warp(noise(rng, 3.0, 6, .55), .05) + .030 * fil
    m = smooth(-.010, .022, pill)
    # Only the side that faces the hot stars glows.
    gy, gx = np.gradient(gaussian_filter(pill, .006 * H))
    tx, ty = 1.85 - X, .22 - Y
    facing = -(gx * tx + gy * ty) / (np.hypot(gx, gy) * np.hypot(tx, ty) + 1e-9)
    edge = np.exp(-((pill - .008) / .013) ** 2) * smooth(-.15, .85, facing) * (.45 + .55 * np.clip(d, 0, 1))
    dust = ramp(np.clip(.40 + fil * .4 + .35 * gas + .25 * facing * np.exp(-np.clip(pill, 0, 1) / .05), 0, 1), [(0, "0B080B"), (.5, "26140F"), (1, "6B3520")])
    over(img, dust, m * .96)
    over(img, rgb("FFD8A0"), np.clip(edge, 0, 1) * .80)
    for sx, sy, s in ((1.70, .26, 1.0), (2.16, .44, .65), (.52, .20, .55), (1.93, .60, .40), (1.20, .17, .45)):
        q = np.hypot(X - sx, Y - sy)
        spike = np.exp(-np.abs(X - sx) / (.028 * s)) * np.exp(-(np.abs(Y - sy) / .0011) ** 1.2) + np.exp(-np.abs(Y - sy) / (.028 * s)) * np.exp(-(np.abs(X - sx) / .0011) ** 1.2)
        over(img, rgb("FFF6E4"), np.clip(np.exp(-(q / (.0058 * s)) ** 2) * 1.3 + .22 * np.exp(-q / (.020 * s)) + spike * .75, 0, 1))
    return img


def spiral(rng):
    """A tilted galaxy, drawn star by star."""
    X, Y = GRID()
    n = 1500000
    cx, cy, tilt, squash = 1.40, .50, -.34, .40
    ct, st = np.cos(tilt), np.sin(tilt)

    def put(x, y, weight=None):
        u, v = x, y * squash
        px, py = (cx + u * ct - v * st) * H, (cy + u * st + v * ct) * H
        h, _, _ = np.histogram2d(py, px, bins=(H, W), range=((0, H), (0, W)), weights=weight)
        return h.astype(np.float32)

    r = rng.gamma(2.1, .165, n)
    arm = rng.integers(0, 2, n) * np.pi + (rng.random(n) < .22) * np.pi / 2
    wind = 2.75 * np.log(r / .09 + 1e-3)
    th = arm + wind + rng.normal(0, 1, n) * (.17 + .06 / (r + .15))
    s = rng.normal(0, .010, (2, n))
    arms = put(r * np.cos(th) + s[0], r * np.sin(th) + s[1])
    r2, t2 = rng.gamma(1.8, .17, n // 2), rng.random(n // 2) * 2 * np.pi
    disc = put(r2 * np.cos(t2), r2 * np.sin(t2))
    rb, tb = np.abs(rng.normal(0, .070, n // 2)), rng.random(n // 2) * 2 * np.pi
    core = put(rb * np.cos(tb), rb * np.sin(tb) * 1.7)
    k = 5000
    rk = rng.uniform(.17, .80, k)
    tk = rng.integers(0, 2, k) * np.pi + 2.75 * np.log(rk / .09) + .10 + rng.normal(0, .05, k)
    clump = np.repeat(rng.random(k // 25) ** 5, 25)
    order = np.argsort(rk)  # neighbours along the arm share a clump
    rk, tk = rk[order], tk[order]
    knots = put(rk * np.cos(tk), rk * np.sin(tk), clump * np.exp(-rk * 1.5))
    rd = rng.uniform(.10, .75, 300000)
    td = rng.integers(0, 2, 300000) * np.pi + 2.75 * np.log(rd / .09) - .30 + rng.normal(0, .085, 300000)
    dust = gaussian_filter(put(rd * np.cos(td), rd * np.sin(td)), .0055 * H)
    dust /= dust.max()
    blur = lambda f, a: gaussian_filter(f, a * H)
    unit = lambda f, p: f / (np.percentile(f, p) + 1e-9)
    glow = unit(.55 * blur(arms, .0016) + .45 * blur(arms, .010), 96.5)
    soft, c = unit(blur(disc, .016), 99.0), unit(blur(core, .012), 99.9)
    img = flat("070910")
    over(img, rgb("131A2A"), .6 * np.clip(noise(rng, .9, 3) + .1, 0, 1))
    stars(img, rng, 1100)
    rad = np.hypot((X - cx) * ct + (Y - cy) * st, (-(X - cx) * st + (Y - cy) * ct) / squash)
    warm = smooth(.42, .06, rad)[..., None]
    light = np.zeros((H, W, 3), np.float32)
    light += (rgb("8FB2E6") * (1 - warm) + rgb("E8B982") * warm) * (glow ** .85 * .62)[..., None]
    light += rgb("C99E74") * (soft * .22)[..., None]
    light += rgb("FFC98A") * (c * .95)[..., None]
    light += rgb("F07F86") * (unit(blur(knots, .0034), 99.8) * .42)[..., None]
    light *= (1 - .78 * np.clip(dust * 1.8, 0, 1) * smooth(.04, .16, rad))[..., None]
    sharp = unit(blur(arms, .0007), 99.0)
    light += rgb("EAF1FF") * (np.clip(sharp - glow * 1.35, 0, 3) * .42 * smooth(.10, .35, rad))[..., None]
    return 1 - (1 - img) * np.exp(-light * 1.30)


def starchart(rng):
    """An old star map: ivory lines on midnight blue."""
    X, Y = GRID()
    img = flat("14213F")
    ivory = rgb("EFE4C6")
    over(img, rgb("1D2E55"), .7 * np.clip(noise(rng, 1.4, 4) * .6 + .3, 0, 1))
    cx, cy = 1.335, .50
    r, th = np.hypot(X - cx, Y - cy), np.arctan2(Y - cy, X - cx)
    lw = .00115
    ring = lambda R, w=lw: np.clip(.5 - (np.abs(r - R) - w / 2) * H / SS, 0, 1)
    a = np.zeros((H, W), np.float32)
    for k in range(1, 12):
        a = np.maximum(a, ring(.125 * k) * .34)
    for k in range(24):
        t = k * np.pi / 12
        d = np.abs(np.sin(th - t)) * r
        a = np.maximum(a, np.clip(.5 - (d - lw * .45) * H / SS, 0, 1) * (np.cos(th - t) > 0) * (r > (.125 if k % 6 else 0)) * (.40 if k % 6 == 0 else .24))
    # The graduated ring.
    deg = (np.degrees(th) % 360)
    for R in (.4100, .4375):
        a = np.maximum(a, ring(R, .0021) * .95)
    for step, l in ((1, .009), (5, .016), (15, .0275)):
        off = np.abs((deg + step / 2) % step - step / 2) * np.pi / 180 * r
        a = np.maximum(a, np.clip(.5 - (off - lw * .55) * H / SS, 0, 1) * (r > .4375 - l) * (r < .4375) * .9)
    # The path of the sun, off centre and dashed.
    e = np.abs(np.hypot(X - cx - .115, Y - cy + .045) - .335)
    a = np.maximum(a, np.clip(.5 - (e - lw * .8) * H / SS, 0, 1) * (np.sin(np.arctan2(Y - cy + .045, X - cx - .115) * 90) > -.2) * .85)
    over(img, ivory, a)
    # The Milky Way, stippled.
    band = np.exp(-((Y - .5 - .42 * np.sin(X * 1.5 - 1.0) * .8 + .05 * noise(rng, 3, 3)) / .13) ** 2)
    stars(img, rng, 9000, where=band * .85, color="EFE4C6", biggest=.0013, power=6, floor=.62)
    # Made-up constellations: a wandering line of stars, sometimes with a branch.
    lines, dots, halo = Ink(), Ink(), Ink()
    spots = [(.30, .30), (.62, .66), (.98, .34), (1.18, .66), (1.52, .30), (1.66, .60), (2.02, .33), (2.12, .72), (2.44, .50), (.18, .72), (1.33, .47), (.72, .17), (2.45, .15)]
    for sx, sy in spots:
        p, h = np.array([sx - .10, sy]), rng.uniform(-.6, .6)
        pts = [p]
        for _ in range(rng.integers(4, 7)):
            h += rng.uniform(-1.05, 1.05)
            h *= .8
            p = p + np.array([np.cos(h), np.sin(h) * .9]) * rng.uniform(.042, .088)
            pts.append(p)
        segs = list(zip(pts, pts[1:]))
        if rng.random() < .7:
            m = pts[len(pts) // 2]
            q = m + np.array([rng.uniform(-.03, .03), rng.choice([-1, 1]) * rng.uniform(.055, .085)])
            segs.append((m, q))
            pts.append(q)
        for s, t in segs:
            v = (t - s) / np.linalg.norm(t - s) * .0115
            lines.path([s + v, t - v], .0016)
        for i, (x, y) in enumerate(pts):
            big = rng.random() < .17
            R = .0072 if big else rng.uniform(.0030, .0048)
            dots.disc(x, y, R)
            if big:
                halo.disc(x, y, R + .0050).disc(x, y, R + .0034, v=0)
                for k in range(4):
                    t = k * np.pi / 2
                    lines.path([(x + np.cos(t) * .013, y + np.sin(t) * .013), (x + np.cos(t) * .019, y + np.sin(t) * .019)], .0014)
    over(img, ivory, lines.mask() * .85)
    over(img, ivory, halo.mask())
    over(img, rgb("FFF7DF"), dots.mask())
    return img


# name: (section, label, focus, painter, seed). Focus = the height (0 top, 100 bottom) kept in view.
COVERS = {
    "tiles": ("geometric", "Tiles", 50, tiles, 11),
    "ribbons": ("geometric", "Ribbons", 50, ribbons, 5),
    "facets": ("geometric", "Facets", 50, facets, 2),
    "blocks": ("geometric", "Blocks", 50, blocks, 9),
    "overprint": ("geometric", "Overprint", 50, overprint, 1),
    "arches": ("geometric", "Arches", 50, arches, 1),
    "ridges": ("nature", "Ridges", 45, ridges, 12),
    "dunes": ("nature", "Dunes", 46, dunes, 3),
    "pines": ("nature", "Pines", 86, pines, 7),
    "harbour": ("nature", "Harbour", 50, harbour, 4),
    "valley": ("nature", "Valley", 50, valley, 6),
    "poppies": ("nature", "Poppies", 54, meadow, 8),
    "saturn": ("space", "Saturn", 50, saturn, 1),
    "eclipse": ("space", "Eclipse", 50, eclipse, 2),
    "earthrise": ("space", "Earthrise", 43, earthrise, 5),
    "nebula": ("space", "Nebula", 45, nebula, 21),
    "spiral": ("space", "Spiral", 50, spiral, 4),
    "starchart": ("space", "Star chart", 50, starchart, 17),
}


def crop(im, w, h, focus):
    """What a banner of w x h shows."""
    s = max(w / im.width, h / im.height)
    cw, ch = w / s, h / s
    x, y = (im.width - cw) / 2, (im.height - ch) * focus / 100
    return im.resize((w, h), Image.LANCZOS, box=(x, y, x + cw, y + ch))


def make(name):
    _, _, focus, paint, seed = COVERS[name]
    rng = np.random.default_rng(seed)
    img = np.clip(paint(rng), 0, 1)
    im = Image.fromarray((img * 255 + .5).astype(np.uint8)).resize((FW, FH), Image.LANCZOS)
    # A breath of grain: no banding in the skies, and the flat ones look printed.
    g = np.random.default_rng(99).normal(0, 1.1, (FH, FW, 1))
    im = Image.fromarray(np.clip(np.asarray(im, np.float32) + g, 0, 255).astype(np.uint8))
    im.save(os.path.join(OUT, f"{name}.webp"), quality=84, method=6)
    crop(im, 288, 156, focus).save(os.path.join(OUT, f"{name}-thumb.webp"), quality=82, method=6)
    return name


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    names = sys.argv[1:] or list(COVERS)
    with Pool(min(4, len(names))) as pool:
        for n in pool.imap_unordered(make, names):
            print(n, os.path.getsize(os.path.join(OUT, f"{n}.webp")) // 1024, "KB", flush=True)
    if os.path.isdir(os.path.dirname(ANDROID)) and "COVER_SS" not in os.environ:
        os.makedirs(ANDROID, exist_ok=True)
        for n in names:
            for a, b in ((f"{n}.webp", f"cover_{n}.webp"), (f"{n}-thumb.webp", f"cover_{n}_thumb.webp")):
                with open(os.path.join(OUT, a), "rb") as f, open(os.path.join(ANDROID, b), "wb") as g:
                    g.write(f.read())
