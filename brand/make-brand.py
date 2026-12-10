#!/usr/bin/env python3
"""Paperloft's mark: a page of notes under a roof drawn like a highlighter stroke (the loft), on
ultramarine. One highlighted line on the page. Flat, no gradients, bold enough for 24 px.

One set of shapes (in units of a 100x100 tile) drives every output:
  brand/paperloft-icon.svg          master, full tile (README, site)
  brand/paperloft-icon-1024.png     same, as PNG
  brand/paperloft-mark.svg          roof and page alone, for light backgrounds
  apps/macos/AppIcon.iconset/       macOS icon sizes (build.sh turns it into AppIcon.icns)
  apps/android/.../drawable/ic_launcher_{foreground,background,monochrome}.xml   adaptive icon

Needs Pillow:  python3 brand/make-brand.py
"""
from __future__ import annotations

import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

ULTRAMARINE = "#2A3BD6"
YELLOW = "#FFE14D"
PAPER = "#FFFFFF"
RULE = "#C8CEF6"

ROOF = [(19, 44), (50, 17), (81, 44)]  # highlighter chevron
ROOF_W = 9.5
PAGE = (30, 39, 70, 85, 4.5)  # x0, y0, x1, y1, corner radius
HILITE = (34.5, 47.5, 65.5, 56.5, 1.6)  # yellow band behind the first line
LINES = [  # (x0, y, x1, color)
    (39, 52, 61, ULTRAMARINE),
    (39, 64, 61, RULE),
    (39, 75, 53, RULE),
]
LINE_W = 3.6


# ---------- SVG ----------

def svg_elements(t=(0.0, 0.0), s=1.0, page_fill=PAPER, first_line=ULTRAMARINE):
    def P(x, y):
        return (t[0] + x * s, t[1] + y * s)

    x0, y0 = P(PAGE[0], PAGE[1])
    x1, y1 = P(PAGE[2], PAGE[3])
    hx0, hy0 = P(HILITE[0], HILITE[1])
    hx1, hy1 = P(HILITE[2], HILITE[3])
    roof = " ".join(f"{'M' if i == 0 else 'L'}{P(*p)[0]:.2f},{P(*p)[1]:.2f}" for i, p in enumerate(ROOF))
    out = [
        f'<rect x="{x0:.2f}" y="{y0:.2f}" width="{x1 - x0:.2f}" height="{y1 - y0:.2f}" rx="{PAGE[4] * s:.2f}" fill="{page_fill}"/>',
        f'<rect x="{hx0:.2f}" y="{hy0:.2f}" width="{hx1 - hx0:.2f}" height="{hy1 - hy0:.2f}" rx="{HILITE[4] * s:.2f}" fill="{YELLOW}"/>',
    ]
    for i, (lx0, ly, lx1, col) in enumerate(LINES):
        a, b = P(lx0, ly), P(lx1, ly)
        c = first_line if i == 0 else col
        out.append(f'<line x1="{a[0]:.2f}" y1="{a[1]:.2f}" x2="{b[0]:.2f}" y2="{b[1]:.2f}" stroke="{c}" stroke-width="{LINE_W * s:.2f}" stroke-linecap="round"/>')
    out.append(f'<path d="{roof}" fill="none" stroke="{YELLOW}" stroke-width="{ROOF_W * s:.2f}" stroke-linecap="round" stroke-linejoin="round"/>')
    return out


def write_svgs():
    tile = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="1024" height="1024">',
        f'<rect width="100" height="100" rx="22.4" fill="{ULTRAMARINE}"/>',
        *svg_elements(),
        "</svg>",
    ]
    open(os.path.join(ROOT, "brand/paperloft-icon.svg"), "w").write("\n".join(tile) + "\n")
    # On light backgrounds: an ultramarine page with white first line; the roof stays yellow.
    mark = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="12 10 76 80" width="76" height="80">',
        *svg_elements(page_fill=ULTRAMARINE, first_line=PAPER),
        "</svg>",
    ]
    open(os.path.join(ROOT, "brand/paperloft-mark.svg"), "w").write("\n".join(mark) + "\n")


# ---------- PNG ----------

def render(size, full_bleed=False, inset_frac=100 / 1024):
    """PNG of the tile. macOS icons leave a margin (the tile fills 824/1024 of the canvas)."""
    S = 2048
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    inset = 0 if full_bleed else int(S * inset_frac)
    u = (S - 2 * inset) / 100.0

    def P(x, y):
        return (inset + x * u, inset + y * u)

    def round_line(a, b, w, col):
        d.line((a, b), fill=col, width=int(round(w)))
        for px, py in (a, b):
            d.ellipse((px - w / 2, py - w / 2, px + w / 2, py + w / 2), fill=col)

    d.rounded_rectangle((*P(0, 0), *P(100, 100)), radius=22.4 * u, fill=ULTRAMARINE)
    d.rounded_rectangle((*P(PAGE[0], PAGE[1]), *P(PAGE[2], PAGE[3])), radius=PAGE[4] * u, fill=PAPER)
    d.rounded_rectangle((*P(HILITE[0], HILITE[1]), *P(HILITE[2], HILITE[3])), radius=HILITE[4] * u, fill=YELLOW)
    for lx0, ly, lx1, col in LINES:
        round_line(P(lx0, ly), P(lx1, ly), LINE_W * u, col)
    for a, b in zip(ROOF, ROOF[1:]):
        round_line(P(*a), P(*b), ROOF_W * u, YELLOW)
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
    # 108 dp canvas, 66 dp safe zone: the mark (x 14..86, y 12..89) is scaled to fit inside it.
    s = 0.78
    t = 54 - 50 * s

    def P(x, y):
        return (t + x * s, t + y * s)

    def rrect(x0, y0, x1, y1, r):
        (x0, y0), (x1, y1), r = P(x0, y0), P(x1, y1), r * s
        return (
            f"M{x0 + r:.2f},{y0:.2f} H{x1 - r:.2f} Q{x1:.2f},{y0:.2f} {x1:.2f},{y0 + r:.2f} V{y1 - r:.2f} "
            f"Q{x1:.2f},{y1:.2f} {x1 - r:.2f},{y1:.2f} H{x0 + r:.2f} Q{x0:.2f},{y1:.2f} {x0:.2f},{y1 - r:.2f} "
            f"V{y0 + r:.2f} Q{x0:.2f},{y0:.2f} {x0 + r:.2f},{y0:.2f} Z"
        )

    roof = " ".join(f"{'M' if i == 0 else 'L'}{P(*p)[0]:.2f},{P(*p)[1]:.2f}" for i, p in enumerate(ROOF))

    def stroke(path, col, w):
        return (f'    <path android:strokeColor="{col}" android:strokeWidth="{w * s:.2f}" android:strokeLineCap="round" '
                f'android:strokeLineJoin="round" android:pathData="{path}"/>')

    head = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Generated by brand/make-brand.py. -->",
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
        '    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">',
    ]
    lines = [stroke(f"M{P(x0, y)[0]:.2f},{P(x0, y)[1]:.2f} H{P(x1, y)[0]:.2f}", col, LINE_W) for x0, y, x1, col in LINES]
    fg = head + [
        f'    <path android:fillColor="{PAPER}" android:pathData="{rrect(*PAGE)}"/>',
        f'    <path android:fillColor="{YELLOW}" android:pathData="{rrect(*HILITE)}"/>',
        *lines,
        stroke(roof, YELLOW, ROOF_W),
        "</vector>",
    ]
    open(os.path.join(res, "ic_launcher_foreground.xml"), "w").write("\n".join(fg) + "\n")
    mono = head + [
        f'    <path android:fillColor="#FFFFFFFF" android:pathData="{rrect(*PAGE)}"/>',
        stroke(roof, "#FFFFFFFF", ROOF_W),
        "</vector>",
    ]
    open(os.path.join(res, "ic_launcher_monochrome.xml"), "w").write("\n".join(mono) + "\n")
    bg = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Generated by brand/make-brand.py. -->",
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">',
        f'    <solid android:color="{ULTRAMARINE}"/>',
        "</shape>",
    ]
    open(os.path.join(res, "ic_launcher_background.xml"), "w").write("\n".join(bg) + "\n")


if __name__ == "__main__":
    write_svgs()
    write_pngs()
    write_android()
    print("wrote brand/, apps/macos/AppIcon.iconset, Android launcher drawables")
