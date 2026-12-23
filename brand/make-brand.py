#!/usr/bin/env python3
"""Paperloft's mark, "Folio Swallow": a swallow in flight whose wing is a folded page, its ivory
reverse showing along one long crease, on marigold. Flat, no gradients, a silhouette that holds at 16 px.

One set of curves (on a 1024x1024 tile) drives every output:
  brand/paperloft-icon.svg          master, full tile (README)
  brand/paperloft-icon-1024.png     same, as PNG
  brand/paperloft-mark.svg          the swallow alone, for light backgrounds
  site/assets/logo.svg              the master again, for the website
  apps/macos/AppIcon.iconset/       macOS icon sizes (build.sh turns it into AppIcon.icns)
  apps/android/.../drawable/ic_launcher_{foreground,background,monochrome}.xml   adaptive icon

Needs Pillow:  python3 brand/make-brand.py
"""
from __future__ import annotations

import os
import re

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

MARIGOLD = "#FCD344"
MIDNIGHT = "#192241"
IVORY = "#FCF3DF"
RUST = "#C75125"

TILE = 1024
CORNER = 0.224  # tile corner radius, as a share of its side

# The body runs on under the throat (but not to its outer edge, which would leave a dark hairline).
BODY = (
    "M170,557 C254.8,558.6 331.9,566.8 414,574.2 C458.8,523.9 495.7,467.1 428.1,396.4 "
    "C387.5,354 325.2,313.4 265,283 C415.1,290.9 583,326.7 668,443 C677,421 700,405.6 730,400.3 "
    "C760.9,394.8 789,406.2 808,434.2 C823.3,438.4 838.1,440.8 853,447 C839,451.8 825.5,454.1 811,458 "
    "C760.1,474.6 747.5,503.1 760,540 C726.7,608.2 668.9,651.9 594.4,666 C517.7,680.5 456.4,633.4 381.8,648.6 "
    "C312.2,662.8 247.3,696.7 180,723 C226.9,685.7 274.8,655 325,618 C277,591.6 221.4,577.1 170,557 Z"
)
WING = (  # the page's reverse
    "M387,605 C472.9,537 567.8,491.8 668,443 C662.2,461.2 660.5,477.7 659,496 C566.7,532.5 477.4,568.7 387,605 Z"
)
THROAT = (
    "M811,458 C778.3,462.6 738.5,468.1 716.1,494.1 C697.9,515.5 700.5,560 680,591 "
    "C711.1,584.9 736.6,563.6 760,540 C775.5,511.1 788.1,482.6 811,458 Z"
)
EYE = (770.5, 438.5, 8.1)  # cx, cy, r
SHAPES = [(BODY, MIDNIGHT), (WING, IVORY), (THROAT, RUST)]
CENTRE = (511.5, 503.0)  # middle of the swallow's own box


# ---------- paths ----------

def moved(path, s=1.0, about=CENTRE, to=CENTRE):
    """The path scaled by s, with the point `about` landing on `to`."""
    def pt(m):
        x, y = float(m[1]), float(m[2])
        return f"{to[0] + (x - about[0]) * s:.2f},{to[1] + (y - about[1]) * s:.2f}"
    return re.sub(r"(-?[\d.]+),(-?[\d.]+)", pt, path)


def moved_eye(s=1.0, about=CENTRE, to=CENTRE, grow=1.0):
    return to[0] + (EYE[0] - about[0]) * s, to[1] + (EYE[1] - about[1]) * s, EYE[2] * s * grow


def circle_path(cx, cy, r):
    return f"M{cx - r:.2f},{cy:.2f} a{r:.2f},{r:.2f} 0 1,0 {2 * r:.2f},0 a{r:.2f},{r:.2f} 0 1,0 {-2 * r:.2f},0 Z"


def polygon(path, steps=48):
    out, here = [], None
    for cmd, body in re.findall(r"([MC])([^MCZ]*)", path):
        pts = [tuple(map(float, p.split(","))) for p in body.split()]
        if cmd == "M":
            here = pts[0]
            out.append(here)
            continue
        a, b, c, d = here, *pts
        for i in range(1, steps + 1):
            t = i / steps
            u = 1 - t
            out.append(tuple(u**3 * a[k] + 3 * u * u * t * b[k] + 3 * u * t * t * c[k] + t**3 * d[k] for k in (0, 1)))
        here = d
    return out


# ---------- SVG ----------

def write_svgs():
    bird = [f'<path fill="{col}" d="{path}"/>' for path, col in SHAPES]
    bird.append(f'<circle cx="{EYE[0]}" cy="{EYE[1]}" r="{EYE[2]}" fill="{IVORY}"/>')
    tile = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {TILE} {TILE}" width="{TILE}" height="{TILE}">',
        f'<rect width="{TILE}" height="{TILE}" rx="{TILE * CORNER:.1f}" fill="{MARIGOLD}"/>',
        *bird,
        "</svg>",
    ]
    for name in ("brand/paperloft-icon.svg", "site/assets/logo.svg"):
        open(os.path.join(ROOT, name), "w").write("\n".join(tile) + "\n")
    mark = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="150 263 724 480" width="724" height="480">', *bird, "</svg>"]
    open(os.path.join(ROOT, "brand/paperloft-mark.svg"), "w").write("\n".join(mark) + "\n")


# ---------- PNG ----------

def render(size, full_bleed=False, inset_frac=100 / 1024):
    """PNG of the tile. macOS icons leave a margin (the tile fills 824/1024 of the canvas)."""
    S = 4096
    # The smallest sizes get a larger swallow, so the wing and the tail stay readable.
    zoom, eye = (1.2, 1.7) if size <= 32 else (1.08, 1.25) if size <= 64 else (1.0, 1.0)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    inset = 0 if full_bleed else S * inset_frac
    u = (S - 2 * inset) / TILE

    def fit(p):
        return inset + p[0] * u, inset + p[1] * u

    d.rounded_rectangle((*fit((0, 0)), *fit((TILE, TILE))), radius=CORNER * TILE * u, fill=MARIGOLD)
    for path, col in SHAPES:
        d.polygon([fit(p) for p in polygon(moved(path, zoom))], fill=col)
    x, y, r = moved_eye(zoom, grow=eye)
    d.ellipse((*fit((x - r, y - r)), *fit((x + r, y + r))), fill=IVORY)
    return img.resize((size, size), Image.LANCZOS)


def write_pngs():
    render(1024, full_bleed=True).save(os.path.join(ROOT, "brand/paperloft-icon-1024.png"))
    iconset = os.path.join(ROOT, "apps/macos/AppIcon.iconset")
    os.makedirs(iconset, exist_ok=True)
    for base in (16, 32, 128, 256, 512):
        render(base).save(os.path.join(iconset, f"icon_{base}x{base}.png"))
        render(base * 2).save(os.path.join(iconset, f"icon_{base}x{base}@2x.png"))


# ---------- Android adaptive icon ----------

def write_android():
    res = os.path.join(ROOT, "apps/android/app/src/main/res/drawable")
    # 108 dp canvas; launchers show the middle 72 dp and promise only a 66 dp circle. The swallow is 53 dp wide.
    place = dict(s=53 / 683, to=(54.0, 54.0))
    eye = circle_path(*moved_eye(**place, grow=1.25))

    def vector(shapes):
        return "\n".join([
            '<?xml version="1.0" encoding="utf-8"?>',
            "<!-- Generated by brand/make-brand.py. -->",
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
            '    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">',
            *shapes,
            "</vector>",
        ]) + "\n"

    def shape(path, col, extra=""):
        return f'    <path android:fillColor="{col}"{extra} android:pathData="{path}"/>'

    colour = [shape(moved(path, **place), col) for path, col in SHAPES] + [shape(eye, IVORY)]
    open(os.path.join(res, "ic_launcher_foreground.xml"), "w").write(vector(colour))
    # Themed icons keep only the alpha: the page, the throat and the eye are left open in the silhouette.
    holes = " ".join([moved(BODY, **place), moved(WING, **place), moved(THROAT, **place), eye])
    mono = [shape(holes, "#FFFFFFFF", ' android:fillType="evenOdd"'), shape(moved(THROAT, **place), "#8CFFFFFF")]
    open(os.path.join(res, "ic_launcher_monochrome.xml"), "w").write(vector(mono))
    bg = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Generated by brand/make-brand.py. -->",
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">',
        f'    <solid android:color="{MARIGOLD}"/>',
        "</shape>",
    ]
    open(os.path.join(res, "ic_launcher_background.xml"), "w").write("\n".join(bg) + "\n")


if __name__ == "__main__":
    write_svgs()
    write_pngs()
    write_android()
    print("wrote brand/, site/assets/logo.svg, apps/macos/AppIcon.iconset, Android launcher drawables")
