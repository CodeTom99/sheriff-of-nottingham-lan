#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
generate_cards.py -- original medieval-tabletop art for the private LAN fan game.

Everything here is drawn from scratch with Pillow + numpy (no downloads, no
traced or copied artwork, no official Sheriff of Nottingham assets).  The
look is inspired only by the general genre: illuminated manuscripts, woodcut
prints, parchment, muted gold / olive / burgundy, hand-painted board games.

Outputs (relative to the project root):
  game/assets/art/cards/apple.png     400x560
  game/assets/art/cards/cheese.png    400x560
  game/assets/art/cards/bread.png     400x560
  game/assets/art/cards/chicken.png   400x560
  game/assets/art/cards/pepper.png    400x560
  game/assets/art/cards/mead.png      400x560
  game/assets/art/cards/silk.png      400x560
  game/assets/art/cards/crossbow.png  400x560
  -- Royal Goods (皇家货物; contraband, each counts as N legal goods) --
  game/assets/art/cards/green_apple.png          400x560  4/3  counts as 2 apples
  game/assets/art/cards/golden_apple.png         400x560  6/4  counts as 3 apples
  game/assets/art/cards/gouda_cheese.png         400x560  6/4  counts as 2 cheeses
  game/assets/art/cards/bleu_cheese.png          400x560  9/5  counts as 3 cheeses
  game/assets/art/cards/rye_bread.png            400x560  6/4  counts as 2 breads
  game/assets/art/cards/pumpernickel_bread.png   400x560  9/5  counts as 3 breads
  game/assets/art/cards/royal_rooster.png        400x560  8/4  counts as 2 chickens
  game/assets/art/cards/card_back.png 400x560
  game/assets/art/table_bg.png        2560x1440
  game/assets/art/app_icon.png        512x512

Usage:
  python generate_cards.py                 # regenerate everything
  python generate_cards.py --only apple    # one card (or comma separated names)
  python generate_cards.py --only cards    # all 15 card faces (8 normal + 7 royal)
  python generate_cards.py --only royal    # just the 7 Royal Goods cards
  python generate_cards.py --only green_apple,gouda_cheese  # individual royal cards
  python generate_cards.py --only back,table,icon
  python generate_cards.py --preview       # also write contact + 120x168 readability sheets
  python generate_cards.py --list

Fonts are loaded from the Windows system font directory (not bundled).
"""

from __future__ import annotations

import argparse
import math
import os
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont


# ---------------------------------------------------------------------------
# Paths and canvas state
# ---------------------------------------------------------------------------
ROOT = Path(__file__).resolve().parents[2]
ART_DIR = ROOT / "game" / "assets" / "art"
CARD_DIR = ART_DIR / "cards"
PREVIEW_DIR = ROOT / "tools" / "art" / "_preview"

# Cards are designed on an 800x1120 grid and rendered at 2x, then downsampled
# to 400x560.  All drawing coordinates below are in "design units".
CARD_FINAL_W, CARD_FINAL_H = 400, 560

CW, CH = 800, 1120
SS = 2
PW, PH = CW * SS, CH * SS

_GRID_XY = None
_GRAD_CACHE = {}
_LUT_CACHE = {}
_FONT_CACHE = {}


def use_canvas(design_w: int, design_h: int, ss: float = 2):
    """Switch the active design grid (used by cards, icon and table)."""
    global CW, CH, SS, PW, PH, _GRID_XY
    CW, CH, SS = design_w, design_h, ss
    PW, PH = int(round(CW * SS)), int(round(CH * SS))
    _GRID_XY = None
    _GRAD_CACHE.clear()


def _grid():
    global _GRID_XY
    if _GRID_XY is None:
        yy, xx = np.mgrid[0:PH, 0:PW].astype(np.float32)
        _GRID_XY = (xx, yy)
    return _GRID_XY


# ---------------------------------------------------------------------------
# Fonts (system fonts only -- nothing is copied into the project)
# ---------------------------------------------------------------------------
_WINDIR = Path(os.environ.get("WINDIR", r"C:\Windows"))
_FONT_DIRS = [
    _WINDIR / "Fonts",
    Path("/usr/share/fonts/truetype"),
    Path("/usr/share/fonts"),
    Path("/usr/local/share/fonts"),
    Path.home() / ".fonts",
]
_FONT_CANDIDATES = {
    # Chinese display / labels: kai (brush-script, illuminated feel), hei fallback
    "kai": ["simkai.ttf", "STKAITI.TTF", "simfang.ttf", "simsun.ttc", "msyhbd.ttc"],
    "hei": ["msyhbd.ttc", "simhei.ttf", "Dengb.ttf", "msyh.ttc", "simsun.ttc"],
    # Latin: Palatino for names & small caps, Cambria for lining numerals
    "latin": ["palab.ttf", "georgiab.ttf", "cambriab.ttf", "timesbd.ttf", "DejaVuSerif-Bold.ttf"],
    "latin_reg": ["pala.ttf", "georgia.ttf", "cambria.ttc", "times.ttf", "DejaVuSerif.ttf"],
    "latin_it": ["palai.ttf", "georgiai.ttf", "cambriai.ttf", "timesi.ttf"],
    "num": ["cambriab.ttf", "georgiab.ttf", "timesbd.ttf", "DejaVuSerif-Bold.ttf"],
}
_FONT_PATHS = {}


def _font_path(kind: str) -> str:
    if kind in _FONT_PATHS:
        return _FONT_PATHS[kind]
    for name in _FONT_CANDIDATES.get(kind, _FONT_CANDIDATES["latin"]):
        for folder in _FONT_DIRS:
            p = folder / name
            if p.is_file():
                _FONT_PATHS[kind] = str(p)
                return str(p)
    raise RuntimeError(
        f"No usable system font found for '{kind}'. Install a font from {_FONT_CANDIDATES[kind]} "
        "or edit _FONT_CANDIDATES in generate_cards.py."
    )


def F(kind: str, size: float) -> ImageFont.FreeTypeFont:
    """Font object for a design-unit size (rendered at SS scale)."""
    px = max(1, int(round(size * SS)))
    key = (kind, px)
    if key not in _FONT_CACHE:
        _FONT_CACHE[key] = ImageFont.truetype(_font_path(kind), px)
    return _FONT_CACHE[key]


def text_width(txt: str, kind: str, size: float, tracking: float = 0.0) -> float:
    """Width of a (tracked) string in design units."""
    f = F(kind, size)
    if not txt:
        return 0.0
    w = sum(f.getlength(ch) for ch in txt)
    return (w + tracking * SS * max(0, len(txt) - 1)) / SS


# ---------------------------------------------------------------------------
# Small geometry helpers
# ---------------------------------------------------------------------------
def P(x: float, y: float):
    return (x * SS, y * SS)


def B(x0: float, y0: float, x1: float, y1: float):
    return (x0 * SS, y0 * SS, x1 * SS, y1 * SS)


def catmull_rom(pts, closed: bool = False, steps: int = 14):
    """Smooth curve through control points (returns dense design-space points)."""
    pts = [(float(x), float(y)) for x, y in pts]
    if len(pts) < 3:
        return pts
    if closed:
        seq = [pts[-1]] + pts + [pts[0], pts[1]]
    else:
        seq = [pts[0]] + pts + [pts[-1]]
    out = []
    for i in range(1, len(seq) - 2):
        p0, p1, p2, p3 = seq[i - 1], seq[i], seq[i + 1], seq[i + 2]
        for j in range(steps):
            t = j / steps
            t2, t3 = t * t, t * t * t
            x = 0.5 * (
                2 * p1[0]
                + (-p0[0] + p2[0]) * t
                + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3
            )
            y = 0.5 * (
                2 * p1[1]
                + (-p0[1] + p2[1]) * t
                + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3
            )
            out.append((x, y))
    if not closed:
        out.append(seq[-2])
    return out


def rotate_pts(pts, deg: float, cx: float = 0.0, cy: float = 0.0):
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    out = []
    for x, y in pts:
        dx, dy = x - cx, y - cy
        out.append((cx + dx * ca - dy * sa, cy + dx * sa + dy * ca))
    return out


def ellipse_poly(cx: float, cy: float, rx: float, ry: float, angle: float = 0.0, n: int = 56):
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        pts.append((cx + rx * math.cos(a), cy + ry * math.sin(a)))
    if angle:
        pts = rotate_pts(pts, angle, cx, cy)
    return pts


def arc_pts(cx: float, cy: float, rx: float, ry: float, a0: float, a1: float, n: int = 40):
    """Arc from angle a0 to a1 (degrees, 0 = east, clockwise on screen)."""
    pts = []
    for i in range(n + 1):
        a = math.radians(a0 + (a1 - a0) * i / n)
        pts.append((cx + rx * math.cos(a), cy + ry * math.sin(a)))
    return pts


def arch_path(x0: float, y0: float, x1: float, y1: float, spring_y: float, steps: int = 48):
    """Rounded Romanesque arch: apex at y0, springing at spring_y, base at y1."""
    cx = (x0 + x1) / 2.0
    rx = (x1 - x0) / 2.0
    ry = spring_y - y0
    pts = []
    for i in range(steps + 1):
        a = math.pi - math.pi * i / steps
        pts.append((cx + rx * math.cos(a), spring_y - ry * math.sin(a)))
    pts.extend([(x1, y1), (x0, y1)])
    return pts


def wave_path(x0: float, x1: float, base_y: float, amp: float, freq: float, phase: float, bottom: float, n: int = 56):
    pts = []
    for i in range(n + 1):
        u = i / n
        x = x0 + (x1 - x0) * u
        y = base_y + amp * math.sin(phase + u * math.pi * 2 * freq) + amp * 0.32 * math.sin(
            phase * 1.7 + u * math.pi * 2 * freq * 2.2
        )
        pts.append((x, y))
    return [(x0, bottom)] + pts + [(x1, bottom)]


def ribbon_poly(pts, widths, steps: int = 10):
    """Build a tapered ribbon polygon along a smooth centreline.
    pts: control points; widths: single value or list matching control points.
    """
    center = catmull_rom(pts, closed=False, steps=steps) if len(pts) > 2 else pts
    n = len(center)
    if isinstance(widths, (int, float)):
        ws = [float(widths)] * n
    else:
        # resample widths smoothly along the same parameterisation
        ctrl_w = np.array(widths, dtype=np.float32)
        t_ctrl = np.linspace(0, 1, len(ctrl_w))
        t_all = np.linspace(0, 1, n)
        ws = list(np.interp(t_all, t_ctrl, ctrl_w))
    left, right = [], []
    for i, (x, y) in enumerate(center):
        if i == 0:
            dx, dy = center[1][0] - x, center[1][1] - y
        elif i == n - 1:
            dx, dy = x - center[i - 1][0], y - center[i - 1][1]
        else:
            dx, dy = center[i + 1][0] - center[i - 1][0], center[i + 1][1] - center[i - 1][1]
        L = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / L, dx / L
        hw = ws[i] / 2.0
        left.append((x + nx * hw, y + ny * hw))
        right.append((x - nx * hw, y - ny * hw))
    return left + right[::-1], center


# ---------------------------------------------------------------------------
# Colour helpers and gradients
# ---------------------------------------------------------------------------
def _stops_tuple(stops):
    out = []
    for s in stops:
        pos, col = s
        if len(col) == 3:
            col = (col[0], col[1], col[2], 255)
        out.append((float(pos), tuple(int(v) for v in col)))
    return tuple(out)


def _interp_stops(t, stops):
    lut = _LUT_CACHE.get(stops)
    if lut is None:
        pos = np.array([s[0] for s in stops], dtype=np.float32)
        cols = np.array([s[1] for s in stops], dtype=np.float32)
        xs = np.linspace(0.0, 1.0, 2048, dtype=np.float32)
        lut = np.stack([np.interp(xs, pos, cols[:, ch]) for ch in range(4)], axis=-1).astype(np.float32)
        _LUT_CACHE[stops] = lut
    idx = np.clip((t * 2047.0).astype(np.int32), 0, 2047)
    return lut[idx]


class _Grad:
    """Lazy gradient: rendered only for the pixel bbox that needs it."""

    __slots__ = ("kind", "stops", "params")

    def __init__(self, kind, stops, params):
        self.kind = kind
        self.stops = stops
        self.params = params

    def render(self, bbox):
        x0, y0, x1, y1 = bbox
        xs = (np.arange(x0, x1, dtype=np.float32) + 0.5) / SS
        ys = (np.arange(y0, y1, dtype=np.float32) + 0.5) / SS
        if self.kind == "lin":
            (px0, py0), (px1, py1) = self.params
            dx, dy = px1 - px0, py1 - py0
            denom = dx * dx + dy * dy
            if denom < 1e-9:
                denom = 1.0
            t = ((xs[None, :] - px0) * dx + (ys[:, None] - py0) * dy) / denom
        else:
            cx, cy, rx, ry, power = self.params
            t = np.sqrt(((xs[None, :] - cx) / rx) ** 2 + ((ys[:, None] - cy) / ry) ** 2)
            if power != 1.0:
                t = np.clip(t, 0.0, 1.0) ** power
        t = np.clip(t, 0.0, 1.0)
        arr = _interp_stops(t, self.stops)
        return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")


def linear(stops, p0, p1):
    """Linear gradient (coords in design units); returns a lazy gradient object."""
    stops = _stops_tuple(stops)
    key = ("lin", stops, round(p0[0], 3), round(p0[1], 3), round(p1[0], 3), round(p1[1], 3))
    g = _GRAD_CACHE.get(key)
    if g is None:
        g = _Grad("lin", stops, (p0, p1))
        _GRAD_CACHE[key] = g
    return g


def radial(stops, cx, cy, rx, ry, power: float = 1.0):
    """Radial gradient (t=0 centre, t=1 at rx/ry); returns a lazy gradient object."""
    stops = _stops_tuple(stops)
    key = ("rad", stops, round(cx, 3), round(cy, 3), round(rx, 3), round(ry, 3), round(power, 3))
    g = _GRAD_CACHE.get(key)
    if g is None:
        g = _Grad("rad", stops, (cx, cy, rx, ry, power))
        _GRAD_CACHE[key] = g
    return g


def rgba(c, a: int = 255):
    if len(c) == 4:
        return (int(c[0]), int(c[1]), int(c[2]), int(c[3]))
    return (int(c[0]), int(c[1]), int(c[2]), int(a))


# ---------------------------------------------------------------------------
# Masks and painting
# ---------------------------------------------------------------------------
def blank_mask():
    return Image.new("L", (PW, PH), 0)


def poly_mask(pts):
    m = blank_mask()
    ImageDraw.Draw(m).polygon([P(x, y) for x, y in pts], fill=255)
    return m


def ellipse_mask(cx, cy, rx, ry, angle: float = 0.0):
    if angle:
        return poly_mask(ellipse_poly(cx, cy, rx, ry, angle))
    m = blank_mask()
    ImageDraw.Draw(m).ellipse(B(cx - rx, cy - ry, cx + rx, cy + ry), fill=255)
    return m


def rrect_mask(x0, y0, x1, y1, r):
    m = blank_mask()
    ImageDraw.Draw(m).rounded_rectangle(B(x0, y0, x1, y1), radius=max(0, r * SS), fill=255)
    return m


def rrect_ring(x0, y0, x1, y1, r, w):
    outer = rrect_mask(x0, y0, x1, y1, r)
    inner = rrect_mask(x0 + w, y0 + w, x1 - w, y1 - w, max(0.0, r - w))
    return ImageChops.subtract(outer, inner)


def arch_mask(x0, y0, x1, y1, spring_y):
    return poly_mask(arch_path(x0, y0, x1, y1, spring_y))


def line_mask(pts, width: float, closed: bool = False):
    """Filled stroke mask with round caps (design units)."""
    m = blank_mask()
    d = ImageDraw.Draw(m)
    p = [P(x, y) for x, y in pts]
    if closed:
        p = p + [p[0]]
    w = max(1, int(round(width * SS)))
    if len(p) >= 2:
        d.line(p, fill=255, width=w, joint="curve")
    r = w / 2.0
    for x, y in p:
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    return m


def offset_mask(m, dx_px: int, dy_px: int):
    out = Image.new("L", m.size, 0)
    out.paste(m, (int(round(dx_px)), int(round(dy_px))))
    return out


def paint(canvas, mask, fill, blur: float = 0.0, opacity: float = 1.0):
    """Composite a colour or gradient through a mask onto an RGBA canvas."""
    bbox = mask.getbbox()
    if bbox is None:
        return
    if blur > 0:
        pad = int(math.ceil(blur * SS * 3.2)) + 2
        x0, y0, x1, y1 = bbox
        cb = (max(0, x0 - pad), max(0, y0 - pad), min(PW, x1 + pad), min(PH, y1 + pad))
        mask = mask.crop(cb).filter(ImageFilter.GaussianBlur(blur * SS))
        bbox = (cb[0], cb[1], cb[2], cb[3])
    x0, y0, x1, y1 = bbox
    if isinstance(fill, _Grad):
        layer = fill.render(bbox)
        a = layer.getchannel("A")
    elif isinstance(fill, Image.Image):
        if fill.size != canvas.size:
            fill = fill.resize(canvas.size)
        layer = fill.crop(bbox)
        a = layer.getchannel("A")
    else:
        col = rgba(fill)
        layer = Image.new("RGBA", (x1 - x0, y1 - y0), col)
        a = Image.new("L", (x1 - x0, y1 - y0), col[3])
    if opacity < 1.0:
        a = a.point(lambda v: int(v * opacity))
    if blur > 0:
        m = mask
    else:
        m = mask.crop(bbox)
    layer.putalpha(ImageChops.multiply(a, m))
    canvas.alpha_composite(layer, dest=(x0, y0))


def stroke_poly(canvas, pts, color, width: float, closed: bool = True):
    d = ImageDraw.Draw(canvas)
    p = [P(x, y) for x, y in pts]
    if closed:
        p = p + [p[0]]
    d.line(p, fill=rgba(color), width=max(1, int(round(width * SS))), joint="curve")


def stroke_ellipse(canvas, cx, cy, rx, ry, color, width: float, start=None, end=None):
    d = ImageDraw.Draw(canvas)
    d.ellipse(B(cx - rx, cy - ry, cx + rx, cy + ry), outline=rgba(color), width=max(1, int(round(width * SS))))


def glow(canvas, cx, cy, rx, ry, color, blur: float = 20.0):
    paint(canvas, ellipse_mask(cx, cy, rx, ry), rgba(color), blur=blur)


# ---------------------------------------------------------------------------
# Text rendering (bbox-centred, tracked, outlined, gradient-filled, shadowed)
# ---------------------------------------------------------------------------
class _TextMask:
    def __init__(self, txt: str, font, tracking: float = 0.0, stroke: float = 0.0):
        sw = int(round(stroke * SS))
        asc, desc = font.getmetrics()
        widths = [font.getlength(ch) for ch in txt]
        track_px = tracking * SS
        total = sum(widths) + track_px * max(0, len(txt) - 1)
        pad = sw + 8
        w = int(math.ceil(total)) + 2 * pad + 2
        h = asc + desc + 2 * pad + 4
        img = Image.new("L", (w, h), 0)
        d = ImageDraw.Draw(img)
        x = float(pad)
        for ch, cw in zip(txt, widths):
            d.text((x, pad + asc), ch, font=font, fill=255, anchor="ls", stroke_width=sw, stroke_fill=255)
            x += cw + track_px
        self.img = img
        self.bbox = img.getbbox() or (0, 0, w, h)
        self.baseline = pad + asc


def _place_mask(canvas, tm: _TextMask, cx: float, cy=None, baseline=None):
    l, t, r, b = tm.bbox
    full = Image.new("L", canvas.size, 0)
    px = int(round(cx * SS - (l + r) / 2.0))
    if baseline is not None:
        py = int(round(baseline * SS - tm.baseline))
    else:
        py = int(round(cy * SS - (t + b) / 2.0))
    full.paste(tm.img, (px, py))
    return full


def draw_text(
    canvas,
    txt: str,
    kind: str,
    size: float,
    cx: float,
    cy=None,
    baseline=None,
    fill=INK if False else (43, 26, 16),
    tracking: float = 0.0,
    stroke: float = 0.0,
    stroke_fill=None,
    shadow=None,
    opacity: float = 1.0,
):
    """Draw text centred (bbox) at (cx, cy) or baseline-aligned at (cx, baseline)."""
    font = F(kind, size)
    tm = _TextMask(txt, font, tracking, 0.0)
    full = _place_mask(canvas, tm, cx, cy, baseline)
    if shadow:
        dx, dy, col, blur = shadow
        sm = offset_mask(full, dx * SS, dy * SS)
        paint(canvas, sm, col, blur=blur)
    if stroke > 0 and stroke_fill is not None:
        tms = _TextMask(txt, font, tracking, stroke)
        sfull = _place_mask(canvas, tms, cx, cy, baseline)
        paint(canvas, sfull, stroke_fill)
    paint(canvas, full, fill, opacity=opacity)
    return full


def gold_fill(x0, y0, x1, y1):
    return linear(GOLD_STOPS, (x0, y0), (x1, y1))


# ---------------------------------------------------------------------------
# Palette
# ---------------------------------------------------------------------------
INK = (43, 26, 16)
INK_SOFT = (78, 52, 30)
CREAM = (250, 240, 212)

GOLD_STOPS = [
    (0.00, (255, 238, 168)),
    (0.20, (247, 212, 106)),
    (0.45, (218, 166, 60)),
    (0.62, (176, 120, 36)),
    (0.82, (240, 200, 96)),
    (1.00, (158, 102, 28)),
]
GOLD = (222, 174, 72)
GOLD_LIGHT = (250, 226, 140)
GOLD_DARK = (130, 84, 24)

PAL = {
    "legal": dict(
        band_top=(132, 146, 66),
        band_mid=(96, 110, 46),
        band_bot=(60, 72, 28),
        ban_top=(150, 162, 76),
        ban_mid=(104, 118, 48),
        ban_bot=(64, 78, 30),
        tail_top=(112, 126, 52),
        tail_mid=(86, 100, 40),
        tail_bot=(54, 66, 24),
        deep=(34, 43, 17),
        accent=(52, 66, 24),
        label_en=(56, 70, 26),
        gem=(168, 190, 92),
    ),
    "contraband": dict(
        band_top=(158, 62, 62),
        band_mid=(120, 34, 44),
        band_bot=(72, 16, 24),
        ban_top=(172, 66, 66),
        ban_mid=(128, 36, 46),
        ban_bot=(78, 18, 28),
        tail_top=(130, 40, 48),
        tail_mid=(100, 26, 36),
        tail_bot=(62, 13, 21),
        deep=(42, 10, 15),
        accent=(102, 28, 36),
        label_en=(106, 28, 36),
        gem=(232, 96, 84),
    ),
    # Royal Goods (contraband): deep wine/purple + gold, crown + sheriff-star motifs
    "royal": dict(
        band_top=(132, 52, 96),
        band_mid=(92, 30, 70),
        band_bot=(52, 14, 42),
        ban_top=(146, 52, 98),
        ban_mid=(100, 30, 74),
        ban_bot=(58, 14, 46),
        tail_top=(116, 42, 84),
        tail_mid=(86, 26, 64),
        tail_bot=(50, 12, 38),
        deep=(38, 8, 28),
        accent=(98, 30, 72),
        label_en=(96, 28, 70),
        gem=(250, 210, 118),
    ),
}


# ---------------------------------------------------------------------------
# Card backdrop, parchment, frame
# ---------------------------------------------------------------------------
def fbm(size, seed: int, base: int = 6, octaves: int = 4, persistence: float = 0.55):
    rng = np.random.default_rng(seed)
    w, h = size
    total = np.zeros((h, w), np.float32)
    amp = 1.0
    norm = 0.0
    for o in range(octaves):
        gw = max(2, int(base * (2 ** o)))
        gh = max(2, int(base * (2 ** o) * h / w))
        g = rng.normal(0, 1, (gh, gw)).astype(np.float32)
        g = (g - g.min()) / max(1e-6, float(g.max() - g.min()))
        im = Image.fromarray((g * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
        total += amp * (np.asarray(im, dtype=np.float32) / 255.0 - 0.5)
        norm += amp
        amp *= persistence
    return total / norm


def apply_grain(canvas, seed: int, amount: float = 3.5):
    rng = np.random.default_rng(seed)
    arr = np.asarray(canvas, dtype=np.float32).copy()
    n = rng.normal(0, amount, arr.shape[:2]).astype(np.float32)
    arr[..., :3] = np.clip(arr[..., :3] + n[..., None], 0, 255)
    return Image.fromarray(arr.astype(np.uint8), "RGBA")


def draw_parchment(card, seed: int):
    m = rrect_mask(50, 50, 750, 1070, 12)
    paint(
        card,
        m,
        linear(
            [(0, (250, 242, 222)), (0.35, (244, 234, 207)), (0.72, (235, 221, 187)), (1, (219, 201, 161))],
            (0, 50),
            (0, 1070),
        ),
    )
    paint(card, m, radial([(0, (255, 249, 228, 125)), (0.6, (255, 242, 212, 36)), (1, (255, 242, 212, 0))], 400, 260, 430, 380))
    # large mottling (warm/cool patches) clipped to parchment
    mott = fbm((PW, PH), seed + 11, base=7, octaves=4)
    ma = np.asarray(m, dtype=np.float32) / 255.0
    dark = np.clip(-mott, 0, 1) * 2.0
    light = np.clip(mott, 0, 1) * 2.0
    for col, amt in (((128, 92, 48), dark), ((255, 248, 226), light)):
        ov = np.zeros((PH, PW, 4), dtype=np.float32)
        ov[..., 0], ov[..., 1], ov[..., 2] = col
        ov[..., 3] = np.clip(amt * 62.0, 0, 66) * ma
        card.alpha_composite(Image.fromarray(np.clip(ov, 0, 255).astype(np.uint8), "RGBA"))
    # tea stains
    rng = np.random.default_rng(seed + 5)
    for _ in range(8):
        sx = rng.uniform(80, 720)
        sy = rng.uniform(90, 1030)
        rx = rng.uniform(26, 78)
        ry = rx * rng.uniform(0.6, 1.15)
        paint(card, ImageChops.multiply(ellipse_mask(sx, sy, rx, ry), m), (142, 100, 52, int(rng.integers(10, 22))), blur=16)
    # inner shadow around parchment edge
    edge = ImageChops.multiply(rrect_ring(50, 50, 750, 1070, 12, 26), m)
    paint(card, edge, (92, 62, 30, 105), blur=9)
    # soft corner vignette
    paint(card, m, radial([(0, (110, 74, 34, 0)), (0.68, (110, 74, 34, 0)), (1, (96, 62, 28, 60))], 400, 560, 500, 670))
    # sepia double rule inside parchment
    paint(card, rrect_ring(61, 61, 739, 1059, 9, 1.5), (122, 88, 44, 130))
    paint(card, rrect_ring(65, 65, 735, 1055, 7, 0.8), (146, 110, 60, 80))


def draw_stud(card, x, y, r: float = 5.0, gem=None):
    paint(card, ellipse_mask(x + 0.8, y + 1.4, r + 1.4, r + 1.4), (20, 12, 8, 160), blur=1.6)
    paint(card, ellipse_mask(x, y, r, r), radial([(0, (255, 236, 164)), (0.55, (226, 178, 74)), (1, (130, 82, 24))], x - r * 0.35, y - r * 0.35, r * 1.9, r * 1.9))
    stroke_ellipse(card, x, y, r, r, INK, 1.9)
    if gem is not None:
        paint(card, ellipse_mask(x, y, r * 0.42, r * 0.42), radial([(0, (255, 220, 170)), (0.6, gem), (1, (60, 30, 16))], x - r * 0.15, y - r * 0.15, r * 0.7, r * 0.7))


def draw_diamond(card, x, y, r: float, fill=GOLD, outline=INK, ow: float = 1.3, tall: float = 1.0):
    pts = [(x, y - r * tall), (x + r * 0.72, y), (x, y + r * tall), (x - r * 0.72, y)]
    paint(card, poly_mask(pts), fill if isinstance(fill, (_Grad, Image.Image)) else rgba(fill))
    if outline is not None:
        stroke_poly(card, pts, outline, ow)
    return pts


def draw_card_frame(card, kind: str, seed: int):
    pal = PAL[kind]
    # --- dark leather base -------------------------------------------------
    base = rrect_mask(0, 0, CW, CH, 34)
    paint(card, base, linear([(0, (74, 48, 31)), (0.4, (54, 34, 23)), (1, (29, 17, 12))], (0, 0), (0, CH)))
    paint(card, base, radial([(0, (255, 214, 150, 54)), (0.6, (255, 200, 130, 14)), (1, (255, 200, 130, 0))], 150, 80, 540, 430))
    paint(card, base, radial([(0, (0, 0, 0, 0)), (0.65, (0, 0, 0, 0)), (1, (0, 0, 0, 90))], 400, 560, 500, 660))

    # --- faction band around the card -------------------------------------
    band = rrect_ring(10, 10, 790, 1110, 24, 20)
    paint(card, band, linear([(0, pal["band_top"]), (0.5, pal["band_mid"]), (1, pal["band_bot"])], (0, 10), (0, 1110)))
    # subtle woven texture on band
    paint(card, band, radial([(0, (255, 246, 220, 42)), (0.5, (255, 246, 220, 10)), (1, (255, 246, 220, 0))], 240, 140, 520, 430))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(10, 10, 790, 1110, 24, 3.0), gold)
    paint(card, rrect_ring(27, 27, 773, 1093, 7, 3.0), gold)
    # ink separation lines
    paint(card, rrect_ring(8.6, 8.6, 791.4, 1111.4, 25.4, 1.5), (22, 13, 8, 230))
    paint(card, rrect_ring(13.0, 13.0, 787.0, 1107.0, 21.0, 1.2), (26, 15, 9, 150))
    paint(card, rrect_ring(29.8, 29.8, 770.2, 1090.2, 5.5, 1.2), (26, 15, 9, 160))

    # --- inner gold fillet -------------------------------------------------
    paint(card, rrect_ring(40.5, 40.5, 759.5, 1079.5, 13.5, 7.0), gold)
    paint(card, rrect_ring(39.1, 39.1, 760.9, 1080.9, 14.9, 1.7), (22, 13, 8, 235))
    paint(card, rrect_ring(47.4, 47.4, 752.6, 1072.6, 8.2, 2.2), (32, 19, 11, 220))

    # --- corner studs ------------------------------------------------------
    for sx, sy in ((35, 35), (765, 35), (35, 1085), (765, 1085)):
        draw_stud(card, sx, sy, 5.4, gem=pal["gem"])

    # --- parchment ---------------------------------------------------------
    draw_parchment(card, seed)


# ---------------------------------------------------------------------------
# Banner, arch frame, stat medallions, faction ribbon, flavour text
# ---------------------------------------------------------------------------
def draw_banner(card, good):
    pal = PAL[good["kind"]]
    zh, en = good["zh"], good["en"]
    # soft drop shadow
    sh = blank_mask()
    sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle(B(102, 46, 698, 174), radius=12 * SS, fill=255)
    sd.polygon([P(*p) for p in [(46, 64), (112, 64), (112, 176), (46, 176), (66, 118)]], fill=255)
    sd.polygon([P(*p) for p in [(754, 64), (688, 64), (688, 176), (754, 176), (734, 118)]], fill=255)
    paint(card, offset_mask(sh, 0, 6 * SS), (26, 15, 8, 125), blur=7)

    # ribbon tails behind the plaque
    tails = [
        [(110, 58), (44, 58), (64, 116), (44, 174), (110, 174)],
        [(690, 58), (756, 58), (736, 116), (756, 174), (690, 174)],
    ]
    for tail in tails:
        paint(card, poly_mask(tail), linear([(0, pal["tail_top"]), (0.55, pal["tail_mid"]), (1, pal["tail_bot"])], (0, 58), (0, 174)))
        # fold shadow near plaque
        stroke_poly(card, tail, INK, 5.2)
        stroke_poly(card, tail, GOLD, 2.1)
    # little fold triangles where tails meet plaque
    fold_l = [(110, 166), (110, 174), (98, 174)]
    fold_r = [(690, 166), (690, 174), (702, 174)]
    for f in (fold_l, fold_r):
        paint(card, poly_mask(f), (20, 10, 6, 150))

    # main plaque
    pm = rrect_mask(100, 38, 700, 166, 12)
    paint(card, pm, linear([(0, pal["ban_top"]), (0.45, pal["ban_mid"]), (1, pal["ban_bot"])], (0, 38), (0, 166)))
    paint(card, pm, linear([(0, (255, 255, 244, 58)), (0.28, (255, 255, 244, 14)), (0.52, (255, 255, 244, 0))], (0, 38), (0, 120)))
    paint(card, pm, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 62))], 400, 102, 330, 90))
    # gold border + ink lines
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(100, 38, 700, 166, 12, 6.2), gold)
    paint(card, rrect_ring(98.4, 36.4, 701.6, 167.6, 13.6, 1.8), (22, 13, 8, 235))
    paint(card, rrect_ring(106.8, 44.8, 693.2, 159.2, 6.6, 1.25), (252, 232, 160, 150))
    for rx, ry in ((118, 56), (682, 56), (118, 148), (682, 148)):
        draw_stud(card, rx, ry, 3.4)

    # Chinese name (large, brush script) + small tracked English name
    zsize = 88 if len(zh) <= 2 else 72
    name_fill = linear(
        [(0, (255, 251, 232)), (0.42, (255, 241, 198)), (0.7, (238, 210, 140)), (1, (255, 246, 216))],
        (400, 44),
        (400, 140),
    )
    draw_text(
        card,
        zh,
        "kai",
        zsize,
        400,
        87,
        fill=name_fill,
        stroke=3.4,
        stroke_fill=(24, 13, 7),
        shadow=(2.4, 3.8, (16, 8, 4, 180), 2.4),
    )
    en_fill = linear([(0, (255, 250, 228)), (1, (244, 220, 162))], (400, 136), (400, 160))
    draw_text(
        card,
        en,
        "latin",
        27,
        400,
        baseline=151,
        fill=en_fill,
        tracking=4.8,
        stroke=1.6,
        stroke_fill=(24, 13, 7),
        shadow=(1.4, 2.1, (16, 8, 4, 160), 1.4),
    )


def draw_stat_label(card, cx, cy, zh, en, accent):
    zw = text_width(zh, "kai", 42)
    ew = text_width(en, "latin", 24, 2.8)
    gap = 15.0
    total = zw + gap + ew
    x0 = cx - total / 2.0
    draw_text(card, zh, "kai", 42, x0 + zw / 2, cy + 0.5, fill=(50, 32, 17), shadow=(1.0, 1.8, (255, 245, 216, 130), 0.6))
    draw_diamond(card, x0 + zw + gap / 2, cy, 4.2, GOLD, INK, 1.2)
    draw_text(card, en, "latin", 24, x0 + zw + gap + ew / 2, cy, fill=accent, tracking=2.8, shadow=(1.0, 1.7, (255, 245, 216, 110), 0.6))


def draw_value_coin(card, cx, cy, value: int):
    # drop shadow
    paint(card, ellipse_mask(cx + 2.5, cy + 5.5, 86, 86), (26, 15, 8, 125), blur=6.5)
    # gold outer ring
    outer = ellipse_mask(cx, cy, 84, 84)
    paint(card, outer, linear([(0, (255, 238, 164)), (0.28, (242, 204, 98)), (0.55, (206, 152, 52)), (0.76, (166, 110, 34)), (0.9, (226, 184, 84)), (1, (150, 96, 26))], (cx - 78, cy - 82), (cx + 78, cy + 82)))
    stroke_ellipse(card, cx, cy, 84, 84, INK, 4.4)
    # dark groove
    paint(card, ImageChops.subtract(outer, ellipse_mask(cx, cy, 76.5, 76.5)), (96, 60, 18, 170))
    # beaded rim
    for i in range(30):
        a = 2 * math.pi * i / 30
        bx, by = cx + 80.2 * math.cos(a), cy + 80.2 * math.sin(a)
        paint(card, ellipse_mask(bx, by, 2.4, 2.4), (255, 240, 176, 210))
        paint(card, ellipse_mask(bx + 0.7, by + 0.9, 1.5, 1.5), (112, 70, 22, 160))
    # coin face
    face = ellipse_mask(cx, cy, 71, 71)
    paint(card, face, radial([(0, (255, 242, 168)), (0.5, (242, 204, 98)), (0.82, (206, 152, 54)), (1, (156, 100, 30))], cx - 22, cy - 26, 118, 118))
    # soft embossed highlight
    paint(card, face, radial([(0, (255, 252, 224, 150)), (0.35, (255, 244, 196, 40)), (1, (255, 244, 196, 0))], cx - 28, cy - 32, 62, 54))
    stroke_ellipse(card, cx, cy, 71, 71, (112, 68, 20), 3.2)
    paint(card, ImageChops.subtract(ellipse_mask(cx, cy, 64.5, 64.5), ellipse_mask(cx, cy, 61.0, 61.0)), (140, 88, 26, 150))
    # small decorative dots left/right
    for s in (-1, 1):
        for dy in (-16, 0, 16):
            paint(card, ellipse_mask(cx + s * 48, cy + dy, 2.1, 2.1), (150, 96, 28, 120))
    # number (engraved: warm highlight below, dark sepia on top)
    num_fill = linear([(0, (74, 44, 20)), (0.5, (50, 29, 13)), (1, (32, 18, 9))], (cx, cy - 44), (cx, cy + 44))
    draw_text(card, str(value), "num", 104, cx, cy + 2.5, fill=(255, 244, 200, 175), shadow=None)
    draw_text(card, str(value), "num", 104, cx, cy + 0.5, fill=num_fill, stroke=1.4, stroke_fill=(255, 244, 200, 110))


def draw_penalty_seal(card, cx, cy, penalty: int):
    # drop shadow
    paint(card, ellipse_mask(cx + 2.5, cy + 5.5, 86, 86), (26, 15, 8, 125), blur=6.5)
    # gold outer ring
    outer = ellipse_mask(cx, cy, 84, 84)
    paint(card, outer, linear([(0, (255, 238, 164)), (0.3, (238, 198, 92)), (0.55, (200, 146, 50)), (0.78, (160, 104, 32)), (0.92, (226, 182, 82)), (1, (146, 92, 26))], (cx - 78, cy - 82), (cx + 78, cy + 82)))
    stroke_ellipse(card, cx, cy, 84, 84, INK, 4.4)
    paint(card, ImageChops.subtract(outer, ellipse_mask(cx, cy, 76.5, 76.5)), (84, 50, 18, 185))
    # beaded rim
    for i in range(30):
        a = 2 * math.pi * (i + 0.5) / 30
        bx, by = cx + 80.2 * math.cos(a), cy + 80.2 * math.sin(a)
        paint(card, ellipse_mask(bx, by, 2.3, 2.3), (255, 238, 170, 190))
        paint(card, ellipse_mask(bx + 0.7, by + 0.9, 1.4, 1.4), (104, 64, 20, 165))
    # scalloped wax seal
    seal_pts = []
    for i in range(96):
        a = 2 * math.pi * i / 96
        rr = 72.0 + 2.8 * math.cos(12 * a)
        seal_pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    seal = poly_mask(seal_pts)
    paint(card, seal, radial([(0, (226, 100, 86)), (0.38, (184, 54, 56)), (0.7, (140, 34, 42)), (1, (86, 18, 26))], cx - 20, cy - 24, 108, 108))
    # wax highlights and inner shadow
    paint(card, seal, radial([(0, (255, 214, 178, 120)), (0.35, (255, 190, 150, 36)), (1, (255, 180, 140, 0))], cx - 26, cy - 32, 52, 44))
    paint(card, seal, radial([(0, (58, 10, 16, 0)), (0.68, (58, 10, 16, 0)), (1, (48, 8, 12, 125))], cx, cy, 76, 76))
    stroke_poly(card, seal_pts, INK, 4.4)
    # pressed inner ring
    paint(card, ImageChops.subtract(ellipse_mask(cx, cy, 59.5, 59.5), ellipse_mask(cx, cy, 55.5, 55.5)), (250, 200, 160, 62))
    paint(card, ImageChops.subtract(ellipse_mask(cx, cy, 57.2, 57.2), ellipse_mask(cx, cy, 55.5, 55.5)), (60, 12, 16, 100))
    # number in warm ivory, pressed into the wax
    num_fill = linear([(0, (255, 246, 218)), (0.5, (250, 232, 188)), (1, (232, 198, 132))], (cx, cy - 46), (cx, cy + 46))
    draw_text(card, str(penalty), "num", 104, cx, cy + 3.2, fill=(48, 8, 12, 190))
    draw_text(card, str(penalty), "num", 104, cx, cy + 0.5, fill=num_fill, stroke=2.8, stroke_fill=(60, 12, 16))


def draw_stats(card, good):
    pal = PAL[good["kind"]]
    draw_stat_label(card, 250, 700, "价值", "VALUE", pal["label_en"])
    draw_stat_label(card, 550, 700, "罚金", "PENALTY", pal["label_en"])
    draw_value_coin(card, 250, 824, good["value"])
    draw_penalty_seal(card, 550, 824, good["penalty"])


def draw_leaf(card, x, y, length, width, angle, c_light=(168, 190, 86), c_dark=(82, 112, 42), outline=INK, ow=3.4, vein=True):
    """Leaf with base at (x, y), pointing along `angle` degrees."""
    L, Wd = length, width
    local = [
        (0, 0),
        (0.18 * L, -0.40 * Wd),
        (0.46 * L, -0.52 * Wd),
        (0.78 * L, -0.32 * Wd),
        (L, 0),
        (0.78 * L, 0.26 * Wd),
        (0.48 * L, 0.40 * Wd),
        (0.18 * L, 0.34 * Wd),
    ]
    pts = rotate_pts([(px + x, py + y) for px, py in local], angle, x, y)
    curve = catmull_rom(pts, closed=True, steps=10)
    m = poly_mask(curve)
    paint(card, m, linear([(0, c_light), (1, c_dark)], (x - 0.3 * L, y - 0.4 * L), (x + 0.6 * L, y + 0.5 * L)))
    # lighter upper half
    mid_ax = rotate_pts([(0.05 * L, 0), (0.95 * L, 0)], angle, x, y)
    paint(card, ImageChops.multiply(m, poly_mask(rotate_pts([(0, 0), (L, 0), (L, -Wd), (0, -Wd)], angle, x, y))), (255, 250, 210, 46))
    if vein:
        vpts = rotate_pts([(0.03 * L + x, y), (0.45 * L + x, -0.04 * Wd + y), (0.96 * L + x, y)], angle, x, y)
        paint(card, line_mask(catmull_rom(vpts, False, 8), max(1.3, 0.035 * L)), (222, 232, 164, 190))
        for t, sgn in ((0.28, -1), (0.34, 1), (0.52, -1), (0.58, 1), (0.72, -1), (0.76, 1)):
            base = rotate_pts([(t * L + x, y)], angle, x, y)[0]
            tip = rotate_pts([((t + 0.13) * L + x, sgn * 0.30 * Wd + y)], angle, x, y)[0]
            paint(card, line_mask([base, tip], max(0.9, 0.022 * L)), (52, 78, 30, 150))
    if outline is not None:
        stroke_poly(card, curve, outline, ow)
    return curve


def draw_blossom(card, cx, cy, r=13.0, petal=(255, 248, 232), petal_edge=(214, 176, 132), center=(246, 200, 92)):
    for i in range(5):
        a = -90 + i * 72
        px = cx + math.cos(math.radians(a)) * r * 0.58
        py = cy + math.sin(math.radians(a)) * r * 0.58
        p = ellipse_poly(px, py, r * 0.52, r * 0.42, angle=a + 90)
        paint(card, poly_mask(p), radial([(0, (255, 253, 242)), (0.7, petal), (1, petal_edge)], px - r * 0.2, py - r * 0.2, r * 0.8, r * 0.8))
        stroke_poly(card, p, (104, 74, 46), 1.7)
    paint(card, ellipse_mask(cx, cy, r * 0.28, r * 0.28), radial([(0, (255, 236, 150)), (0.7, center), (1, (154, 94, 26))], cx - r * 0.1, cy - r * 0.1, r * 0.5, r * 0.5))
    stroke_ellipse(card, cx, cy, r * 0.28, r * 0.28, (92, 58, 22), 1.4)


def draw_wood_board(card, cx, cy, rx, ry, thick=20.0):
    # shadow on ground
    paint(card, ellipse_mask(cx + 4, cy + thick + 9, rx * 1.0, ry * 0.95), (36, 30, 14, 120), blur=11)
    # side band
    paint(card, ellipse_mask(cx, cy + thick, rx, ry), linear([(0, (124, 78, 40)), (0.5, (98, 58, 28)), (1, (68, 40, 19))], (cx - rx, cy), (cx + rx, cy + thick + ry)))
    stroke_ellipse(card, cx, cy + thick, rx, ry, INK, 5.0)
    # top face
    top = ellipse_mask(cx, cy, rx, ry)
    paint(card, top, linear([(0, (214, 160, 92)), (0.45, (184, 128, 68)), (1, (132, 86, 42))], (cx - rx, cy - ry), (cx + rx, cy + ry)))
    # wood grain arcs
    for k in range(5):
        yy = cy - ry * 0.55 + k * ry * 0.27
        gx0 = cx - rx * 0.78
        gx1 = cx + rx * 0.78
        pts = [(gx0 + (gx1 - gx0) * t, yy + math.sin(t * math.pi * 2.2 + k) * 3.0) for t in np.linspace(0, 1, 16)]
        paint(card, ImageChops.multiply(line_mask(pts, 1.8), top), (92, 58, 28, 105), blur=0.7)
    # rim highlight
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.88, ry * 0.82, 178, 300), 3.2), top), (255, 232, 178, 120), blur=1.2)
    stroke_ellipse(card, cx, cy, rx, ry, INK, 5.0)
    # top rim gold-ish highlight
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx - 5.5, ry - 3.5, 188, 280), 2.2), top), (255, 238, 190, 100), blur=0.8)


# ---------------------------------------------------------------------------
# Card illustration backdrops
# ---------------------------------------------------------------------------
def _rays(layer, cx, cy, r0, r1, count, a_start, a_end, color, alpha, width_deg=2.6, blur=2.2):
    m = blank_mask()
    d = ImageDraw.Draw(m)
    for i in range(count):
        a = math.radians(a_start + (a_end - a_start) * i / max(1, count - 1))
        half = math.radians(width_deg)
        p1 = P(cx + r0 * math.cos(a - half), cy + r0 * math.sin(a - half))
        p2 = P(cx + r1 * math.cos(a - half * 2.4), cy + r1 * math.sin(a - half * 2.4))
        p3 = P(cx + r1 * math.cos(a + half * 2.4), cy + r1 * math.sin(a + half * 2.4))
        p4 = P(cx + r0 * math.cos(a + half), cy + r0 * math.sin(a + half))
        d.polygon([p1, p2, p3, p4], fill=255)
    paint(layer, m, color, blur=blur, opacity=alpha)


def backdrop_legal(layer, seed: int):
    full = blank_mask()
    ImageDraw.Draw(full).rectangle((0, 0, PW, PH), fill=255)
    # painted sky
    paint(layer, full, linear([(0, (251, 242, 220)), (0.34, (246, 234, 202)), (0.62, (236, 222, 182)), (0.82, (210, 202, 158)), (1, (176, 174, 122))], (400, 196), (400, 650)))
    # warm sun halo
    paint(layer, full, radial([(0, (255, 252, 232, 210)), (0.32, (255, 243, 202, 140)), (0.62, (255, 234, 180, 52)), (1, (255, 230, 170, 0))], 400, 382, 300, 250))
    # sunburst fan
    _rays(layer, 400, 392, 60, 420, 15, 188, 352, (255, 246, 208, 255), 0.44, width_deg=2.4, blur=2.4)
    # distant hills
    far = wave_path(70, 730, 528, 16, 1.15, 0.6, 680)
    paint(layer, poly_mask(far), linear([(0, (204, 204, 148)), (1, (168, 175, 116))], (0, 500), (0, 640)))
    paint(layer, ImageChops.multiply(line_mask(catmull_rom([(p[0], p[1]) for p in far[1:-1:5]], False, 6), 2.0), poly_mask(far)), (130, 140, 82, 90), blur=0.8)
    # mid hills + tiny trees
    mid = wave_path(70, 730, 560, 13, 1.75, 2.1, 680)
    paint(layer, poly_mask(mid), linear([(0, (164, 176, 110)), (1, (120, 136, 78))], (0, 535), (0, 650)))
    for tx, ty, sc in ((176, 548, 1.0), (226, 542, 0.78), (612, 546, 0.92), (660, 552, 0.72), (688, 544, 0.6), (150, 556, 0.62)):
        trunk = [(tx - 2.4 * sc, ty), (tx + 2.4 * sc, ty), (tx + 1.8 * sc, ty - 16 * sc), (tx - 1.8 * sc, ty - 16 * sc)]
        paint(layer, poly_mask(trunk), (96, 68, 38, 235))
        for ox, oy, rr in ((0, -26, 13), (-9, -19, 9), (9, -19, 9), (0, -34, 9)):
            paint(layer, ellipse_mask(tx + ox * sc, ty + oy * sc, rr * sc, rr * sc * 0.95), linear([(0, (112, 126, 66)), (1, (66, 82, 40))], (tx - 14 * sc, ty - 44 * sc), (tx + 14 * sc, ty - 8 * sc)))
            stroke_ellipse(layer, tx + ox * sc, ty + oy * sc, rr * sc, rr * sc * 0.95, (44, 56, 28), 1.8 * sc)
    # near field
    near = wave_path(70, 730, 592, 9, 2.1, 4.0, 680)
    paint(layer, poly_mask(near), linear([(0, (138, 148, 82)), (0.5, (110, 124, 64)), (1, (82, 96, 46))], (0, 570), (0, 660)))
    paint(layer, ImageChops.multiply(line_mask(catmull_rom([(p[0], p[1]) for p in near[1:-1:5]], False, 6), 2.4), poly_mask(near)), (74, 88, 42, 110), blur=0.8)
    # warm light pool on the ground
    paint(layer, full, radial([(0, (255, 244, 204, 100)), (0.55, (255, 238, 190, 40)), (1, (255, 238, 190, 0))], 400, 596, 250, 62))
    # grass tufts in the foreground corners
    for bx, by, sc in ((132, 636, 1.0), (672, 640, 0.9), (160, 626, 0.65), (646, 622, 0.6)):
        for k in range(7):
            a = -100 + k * 14 + (k % 2) * 6
            ang = math.radians(a)
            tip = (bx + math.cos(ang) * 26 * sc * (0.7 + 0.3 * math.sin(k)), by + math.sin(ang) * 26 * sc)
            mid = (bx + (tip[0] - bx) * 0.5 + 3, by + (tip[1] - by) * 0.55)
            paint(layer, line_mask(catmull_rom([(bx + (k - 3) * 2.4 * sc, by), mid, tip], False, 8), 2.6 * sc), (70, 86, 40, 235))
    # tiny meadow flowers
    for fx, fy, sc in ((188, 622, 0.9), (610, 632, 0.8), (140, 612, 0.6), (660, 614, 0.75)):
        for i in range(5):
            a = math.radians(-90 + i * 72)
            paint(layer, ellipse_mask(fx + math.cos(a) * 4.6 * sc, fy + math.sin(a) * 4.6 * sc, 3.0 * sc, 3.0 * sc), (255, 250, 226, 240))
        paint(layer, ellipse_mask(fx, fy, 2.5 * sc, 2.5 * sc), (238, 186, 70, 255))
    # floating golden motes
    rng = np.random.default_rng(seed + 31)
    for _ in range(26):
        mx = rng.uniform(120, 680)
        my = rng.uniform(230, 590)
        rr = rng.uniform(1.2, 3.4)
        paint(layer, ellipse_mask(mx, my, rr, rr), (255, 240, 176, int(rng.integers(70, 150))), blur=0.9)
    # gentle vignette around arch edges
    paint(layer, full, radial([(0, (92, 78, 36, 0)), (0.62, (92, 78, 36, 0)), (1, (70, 60, 26, 70))], 400, 420, 320, 300))


def backdrop_contraband(layer, seed: int):
    full = blank_mask()
    ImageDraw.Draw(full).rectangle((0, 0, PW, PH), fill=255)
    # deep plum night
    paint(layer, full, linear([(0, (66, 30, 40)), (0.32, (50, 22, 32)), (0.62, (36, 16, 23)), (0.84, (24, 11, 15)), (1, (15, 7, 10))], (400, 196), (400, 650)))
    # warm lantern glow behind the subject
    paint(layer, full, radial([(0, (250, 168, 76, 180)), (0.28, (224, 130, 58, 128)), (0.58, (168, 80, 44, 62)), (0.82, (100, 42, 32, 22)), (1, (80, 30, 28, 0))], 400, 404, 300, 250))
    # gold fan of rays
    _rays(layer, 400, 420, 50, 430, 13, 186, 354, (255, 218, 150, 255), 0.28, width_deg=2.2, blur=2.8)
    # faint back wall / vault ribs for depth
    for sx in (-1, 1):
        rib = catmull_rom([(400 + sx * 40, 206), (400 + sx * 190, 250), (400 + sx * 270, 360), (400 + sx * 292, 520), (400 + sx * 296, 650)], False, 12)
        paint(layer, line_mask(rib, 16), (22, 10, 14, 150), blur=5)
        paint(layer, line_mask(rib, 3.0), (146, 84, 54, 70), blur=1.6)
    # dark stone floor
    floor = wave_path(70, 730, 588, 7, 2.0, 1.3, 680)
    paint(layer, poly_mask(floor), linear([(0, (46, 22, 26)), (0.5, (30, 14, 18)), (1, (17, 8, 11))], (0, 580), (0, 660)))
    # flagstone lines
    fm = poly_mask(floor)
    for k, yy in enumerate((604, 622, 640)):
        pts = [(90, yy + 8), (200 + k * 12, yy), (330, yy + 10), (470, yy - 2), (600 - k * 10, yy + 7), (710, yy + 2)]
        paint(layer, ImageChops.multiply(line_mask(catmull_rom(pts, False, 10), 2.4), fm), (152, 84, 52, 76), blur=1.0)
    for k, xx in enumerate((176, 288, 512, 632)):
        paint(layer, ImageChops.multiply(line_mask([(xx + 6, 594), (xx - 6, 646)], 2.2), fm), (126, 68, 44, 64), blur=1.0)
    # warm pool of light on the floor
    paint(layer, full, radial([(0, (255, 186, 96, 116)), (0.5, (230, 150, 70, 42)), (1, (200, 120, 60, 0))], 400, 600, 250, 62))
    # drifting embers / dust
    rng = np.random.default_rng(seed + 37)
    for _ in range(30):
        mx = rng.uniform(120, 680)
        my = rng.uniform(235, 610)
        rr = rng.uniform(1.2, 3.6)
        col = (255, 206, 124, int(rng.integers(70, 170))) if rng.random() < 0.75 else (255, 150, 90, int(rng.integers(60, 130)))
        paint(layer, ellipse_mask(mx, my, rr, rr), col, blur=1.0)
    # vignette
    paint(layer, full, radial([(0, (20, 8, 12, 0)), (0.6, (20, 8, 12, 0)), (1, (14, 6, 9, 120))], 400, 420, 330, 310))


def ground_shadow(layer, cx, cy, rx, ry, strength=130, color=(28, 22, 12)):
    paint(layer, ellipse_mask(cx, cy, rx, ry), (color[0], color[1], color[2], strength), blur=11)


# ---------------------------------------------------------------------------
# Original good illustrations
# ---------------------------------------------------------------------------
def apple_pts(cx, cy, w, h):
    pts = [
        (cx, cy - 0.40 * h),
        (cx + 0.11 * w, cy - 0.49 * h),
        (cx + 0.28 * w, cy - 0.53 * h),
        (cx + 0.47 * w, cy - 0.36 * h),
        (cx + 0.53 * w, cy - 0.06 * h),
        (cx + 0.47 * w, cy + 0.26 * h),
        (cx + 0.27 * w, cy + 0.45 * h),
        (cx + 0.08 * w, cy + 0.50 * h),
        (cx - 0.08 * w, cy + 0.50 * h),
        (cx - 0.27 * w, cy + 0.45 * h),
        (cx - 0.47 * w, cy + 0.26 * h),
        (cx - 0.53 * w, cy - 0.06 * h),
        (cx - 0.47 * w, cy - 0.36 * h),
        (cx - 0.28 * w, cy - 0.53 * h),
        (cx - 0.11 * w, cy - 0.49 * h),
    ]
    return catmull_rom(pts, closed=True, steps=10)


def draw_apple(card, cx, cy, w, h, deep=False, stem_dir=1, leaves=True, leaf_scale=1.0):
    pts = apple_pts(cx, cy, w, h)
    m = poly_mask(pts)
    if deep:
        body = linear([(0, (176, 52, 42)), (0.4, (140, 32, 34)), (0.78, (100, 20, 26)), (1, (72, 14, 20))], (cx - 0.55 * w, cy - 0.6 * h), (cx + 0.55 * w, cy + 0.6 * h))
    else:
        body = linear([(0, (242, 92, 58)), (0.32, (214, 58, 40)), (0.66, (168, 32, 30)), (1, (112, 18, 22))], (cx - 0.55 * w, cy - 0.6 * h), (cx + 0.55 * w, cy + 0.6 * h))
    paint(card, m, body)
    # warm highlight upper-left
    paint(card, m, radial([(0, (255, 224, 150, 215)), (0.42, (255, 176, 104, 92)), (0.75, (255, 160, 90, 26)), (1, (255, 160, 90, 0))], cx - 0.25 * w, cy - 0.27 * h, 0.60 * w, 0.60 * h))
    # core shadow lower-right
    paint(card, m, radial([(0, (56, 8, 12, 175)), (0.5, (66, 12, 16, 86)), (1, (70, 14, 18, 0))], cx + 0.33 * w, cy + 0.34 * h, 0.64 * w, 0.64 * h))
    # gentle reflected light at the bottom
    paint(card, m, radial([(0, (255, 156, 92, 88)), (0.55, (255, 150, 90, 34)), (1, (255, 150, 90, 0))], cx + 0.16 * w, cy + 0.46 * h, 0.52 * w, 0.28 * h))
    # speculars
    spec1 = ImageChops.multiply(poly_mask(ellipse_poly(cx - 0.25 * w, cy - 0.27 * h, 0.125 * w, 0.075 * h, angle=-28)), m)
    paint(card, spec1, (255, 240, 214, 160), blur=3.0)
    spec2 = ImageChops.multiply(poly_mask(ellipse_poly(cx - 0.29 * w, cy - 0.315 * h, 0.050 * w, 0.030 * h, angle=-28)), m)
    paint(card, spec2, (255, 252, 242, 230), blur=1.4)
    # tiny speckles
    for t, off in ((-0.06, 0.12), (0.10, 0.20), (0.22, 0.10), (-0.18, 0.22), (0.05, 0.32), (0.28, 0.25)):
        paint(card, ImageChops.multiply(ellipse_mask(cx + t * w, cy + off * h, 1.8, 1.8), m), (255, 214, 160, 88))
    # top dimple crease
    crease = catmull_rom([(cx - 0.13 * w, cy - 0.43 * h), (cx - 0.02 * w, cy - 0.38 * h), (cx + 0.10 * w, cy - 0.43 * h)], False, 8)
    paint(card, ImageChops.multiply(line_mask(crease, 5.0), m), (70, 12, 14, 175), blur=1.6)
    # stem
    sx, sy = cx - 0.015 * w * stem_dir, cy - 0.40 * h
    stem_pts = [(sx, sy), (sx + 0.035 * w * stem_dir, sy - 0.09 * h), (sx + 0.10 * w * stem_dir, sy - 0.17 * h)]
    stem = catmull_rom(stem_pts, False, 10)
    paint(card, line_mask(stem, 0.105 * w * 0.52), INK, blur=0.4)
    if deep:
        paint(card, line_mask(stem, 0.105 * w * 0.34), (86, 55, 27, 255))
        paint(card, line_mask([(p[0] - 1.2, p[1] - 1.0) for p in stem], 3.0), (136, 94, 48, 220))
    else:
        paint(card, line_mask(stem, 0.105 * w * 0.34), (116, 73, 36, 255))
        paint(card, line_mask([(p[0] - 1.2, p[1] - 1.0) for p in stem], 3.2), (176, 124, 64, 230))
    # stem base knot
    paint(card, ellipse_mask(sx, sy + 1.5, 8.0, 5.2), (96, 58, 28, 255))
    paint(card, ellipse_mask(sx, sy, 7.2, 4.6), (140, 92, 44, 255))
    # leaves
    if leaves:
        base = (sx + 0.06 * w * stem_dir, sy - 0.055 * h)
        draw_leaf(card, base[0], base[1], 0.54 * w * leaf_scale, 0.30 * w * leaf_scale, -34 * stem_dir, c_light=(176, 200, 96), c_dark=(78, 110, 40), ow=3.8)
        draw_leaf(card, base[0] - 0.01 * w * stem_dir, base[1] - 2, 0.34 * w * leaf_scale, 0.20 * w * leaf_scale, 198 * stem_dir, c_light=(150, 178, 80), c_dark=(66, 96, 34), ow=3.4)
    # ink outline
    stroke_poly(card, pts, INK, 5.6)


def illustrate_apple(layer, good, seed):
    backdrop_legal(layer, seed)
    # fallen leaf
    draw_leaf(layer, 246, 596, 46, 24, -24, c_light=(178, 196, 96), c_dark=(92, 118, 46), ow=3.0)
    draw_wood_board(layer, 400, 574, 178, 34, 20)
    paint(layer, ellipse_mask(328, 557, 74, 15), (44, 30, 14, 150), blur=7)
    paint(layer, ellipse_mask(452, 579, 96, 19), (44, 30, 14, 165), blur=8)
    # back apple
    draw_apple(layer, 322, 474, 152, 162, deep=True, stem_dir=-1, leaves=True, leaf_scale=0.86)
    # front apple
    draw_apple(layer, 444, 484, 196, 204, deep=False, stem_dir=1, leaves=True, leaf_scale=1.0)
    # blossom twig beside the leaf
    twig = catmull_rom([(470, 400), (496, 394), (512, 380)], False, 8)
    paint(layer, line_mask(twig, 4.6), INK)
    paint(layer, line_mask(twig, 2.4), (116, 76, 38, 255))
    draw_blossom(layer, 515, 373, 13.5)


# --- Cheese -----------------------------------------------------------------
def draw_cheese_wheel(card, cx, cy, rx, ry, h):
    """A whole wheel of cheese seen from slightly above: (cx, cy) top centre."""
    bottom = ellipse_mask(cx, cy + h, rx, ry)
    side_rect = rrect_mask(cx - rx, cy, cx + rx, cy + h, 0)
    body = ImageChops.lighter(bottom, side_rect)
    # body fill: warm wax rind
    paint(card, body, linear([(0, (248, 184, 78)), (0.4, (230, 150, 48)), (0.74, (190, 104, 30)), (1, (130, 62, 18))], (cx - rx * 0.9, cy + 10), (cx + rx * 0.95, cy + h + ry * 0.8)))
    paint(card, body, radial([(0, (255, 228, 146, 170)), (0.4, (255, 208, 120, 70)), (1, (255, 200, 110, 0))], cx - rx * 0.52, cy + 44, rx * 0.75, h * 0.8))
    paint(card, body, linear([(0, (92, 44, 12, 0)), (0.62, (92, 44, 12, 0)), (1, (72, 32, 8, 150))], (0, cy + h * 0.35), (0, cy + h + ry)))
    # curved rind grooves
    for dy in (h * 0.30, h * 0.55, h * 0.80):
        g = arc_pts(cx, cy + dy, rx * 0.985, ry * 0.98, 8, 172)
        paint(card, ImageChops.multiply(line_mask(g, 3.4), body), (148, 78, 20, 105), blur=1.0)
        g2 = arc_pts(cx, cy + dy - 4.0, rx * 0.985, ry * 0.98, 10, 170)
        paint(card, ImageChops.multiply(line_mask(g2, 1.8), body), (255, 220, 140, 95), blur=0.8)
    # vertical dimples
    for dx, dy, rr in ((-0.62, 0.32, 3.4), (-0.34, 0.48, 3.0), (0.08, 0.60, 3.6), (0.44, 0.42, 3.2), (0.70, 0.30, 2.8), (-0.72, 0.62, 2.6), (0.22, 0.80, 2.8)):
        px, py = cx + dx * rx, cy + dy * h
        paint(card, ImageChops.multiply(ellipse_mask(px, py, rr * 1.3, rr * 1.1), body), (138, 70, 18, 105), blur=1.0)
        paint(card, ImageChops.multiply(ellipse_mask(px - 1.2, py - 1.2, rr * 0.7, rr * 0.6), body), (255, 226, 150, 120), blur=0.7)
    # outline of the side
    paint(card, line_mask([(cx - rx, cy + 1), (cx - rx, cy + h)], 5.4), INK)
    paint(card, line_mask([(cx + rx, cy + 1), (cx + rx, cy + h)], 5.4), INK)
    paint(card, line_mask(arc_pts(cx, cy + h, rx, ry, 0, 180), 5.4), INK)
    # top rind face
    top = ellipse_mask(cx, cy, rx, ry)
    paint(card, top, linear([(0, (253, 204, 100)), (0.42, (240, 168, 60)), (0.78, (210, 130, 36)), (1, (158, 86, 22))], (cx - rx * 0.8, cy - ry), (cx + rx * 0.85, cy + ry)))
    paint(card, top, radial([(0, (255, 240, 172, 190)), (0.45, (255, 222, 130, 60)), (1, (255, 214, 120, 0))], cx - rx * 0.38, cy - ry * 0.42, rx * 0.75, ry * 1.1))
    paint(card, top, radial([(0, (112, 54, 12, 0)), (0.66, (112, 54, 12, 0)), (1, (100, 46, 10, 110))], cx + rx * 0.12, cy + ry * 0.12, rx * 1.08, ry * 1.25))
    # groove rings on the top
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy, rx * 0.83, ry * 0.80), 3.2, closed=True), top), (152, 82, 22, 135), blur=1.2)
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.83, ry * 0.80, 190, 330), 1.7), top), (255, 232, 160, 130), blur=0.8)
    # stamped rosette emblem on the rind
    ex, ey = cx, cy + 2
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(ex, ey, 27, 12.5), 3.0, closed=True), top), (152, 82, 22, 150), blur=0.9)
    for i in range(6):
        a = math.radians(i * 60 + 30)
        paint(card, ImageChops.multiply(ellipse_mask(ex + math.cos(a) * 11.0, ey + math.sin(a) * 5.4, 6.8, 3.6, angle=math.degrees(a)), top), (154, 84, 24, 165), blur=0.8)
    paint(card, ImageChops.multiply(ellipse_mask(ex, ey, 4.6, 2.8), top), (162, 92, 28, 195))
    paint(card, ImageChops.multiply(ellipse_mask(ex - 1.0, ey - 1.0, 2.2, 1.3), top), (255, 232, 160, 150), blur=0.6)
    # top rim highlight and outline
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.96, ry * 0.94, 196, 292), 3.6), top), (255, 244, 190, 140), blur=1.6)
    stroke_ellipse(card, cx, cy, rx, ry, INK, 5.4)


def draw_cheese_wedge(card, tip, r, a0, a1, rind=17.0):
    """Pale cut wedge of cheese, tip at `tip`, rind arc facing the viewer."""
    tx, ty = tip
    # contact shadow
    paint(card, ellipse_mask(tx + r * 0.66, ty + r * 0.58 + 14, r * 0.78, 18), (44, 36, 14, 120), blur=9)
    inner_arc = arc_pts(tx, ty, r, r, a0, a1, 44)
    outer_arc = arc_pts(tx, ty, r + rind, r + rind, a0, a1, 44)
    rind_poly = outer_arc + inner_arc[::-1]
    rim = poly_mask(rind_poly)
    paint(card, rim, linear([(0, (250, 190, 82)), (0.45, (222, 140, 44)), (0.82, (170, 92, 24)), (1, (124, 60, 16))], (tx + r * 0.55, ty - r * 0.6), (tx + r + rind, ty + r * 0.7)))
    paint(card, rim, radial([(0, (255, 232, 158, 140)), (0.5, (255, 216, 130, 40)), (1, (255, 210, 120, 0))], tx + r * 0.75, ty - r * 0.35, r * 0.7, r * 0.7))
    stroke_poly(card, rind_poly, INK, 5.2)
    for t in np.linspace(0.1, 0.9, 7):
        a = math.radians(a0 + (a1 - a0) * t)
        px, py = tx + (r + rind * 0.48) * math.cos(a), ty + (r + rind * 0.48) * math.sin(a)
        paint(card, ellipse_mask(px, py, 2.5, 2.5), (140, 74, 20, 120))
        paint(card, ellipse_mask(px - 0.8, py - 0.8, 1.3, 1.3), (255, 226, 150, 130))
    # pale cut face
    face_poly = [tip] + inner_arc
    fm = poly_mask(face_poly)
    paint(card, fm, linear([(0, (255, 244, 186)), (0.42, (252, 228, 150)), (0.78, (240, 204, 112)), (1, (222, 174, 78))], (tx, ty - r * 0.4), (tx + r, ty + r * 0.55)))
    paint(card, fm, radial([(0, (255, 253, 232, 180)), (0.5, (255, 248, 208, 54)), (1, (255, 240, 180, 0))], tx + r * 0.28, ty - r * 0.22, r * 0.72, r * 0.72))
    paint(card, fm, radial([(0, (160, 100, 30, 0)), (0.6, (160, 100, 30, 0)), (1, (132, 80, 22, 120))], tx + r * 0.85, ty + r * 0.25, r * 1.15, r * 1.15))
    # edge shading along the two straight cuts
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[0]], 4.0), fm), (196, 140, 54, 110), blur=1.6)
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[-1]], 4.0), fm), (196, 140, 54, 120), blur=1.6)
    # holes
    holes = [(0.42, -17, 11.5), (0.66, 3, 13.5), (0.55, 21, 9.5), (0.84, -11, 8.0), (0.80, 23, 7.4)]
    for rr, aa, hr in holes:
        hx, hy = tx + rr * r * math.cos(math.radians(aa)), ty + rr * r * math.sin(math.radians(aa))
        ang = aa * 0.28
        hp = ellipse_poly(hx, hy, hr * 1.14, hr, angle=ang)
        hm = poly_mask(hp)
        paint(card, hm, radial([(0, (122, 76, 22)), (0.52, (162, 108, 36)), (0.84, (208, 158, 68)), (1, (242, 210, 122))], hx - hr * 0.38, hy - hr * 0.42, hr * 2.0, hr * 1.8))
        hl = poly_mask(ellipse_poly(hx + hr * 0.28, hy + hr * 0.34, hr * 0.86, hr * 0.66, angle=ang))
        paint(card, ImageChops.multiply(hl, hm), (255, 246, 198, 110), blur=2.0)
        stroke_poly(card, hp, (110, 68, 20), 3.0)
    # top rim highlight along the arc
    paint(card, ImageChops.multiply(line_mask(arc_pts(tx, ty, r - 4.5, r - 4.5, a0 + 6, a1 - 6), 3.4), fm), (255, 250, 214, 150), blur=1.6)
    stroke_poly(card, face_poly, INK, 5.2)


def illustrate_cheese(layer, good, seed):
    backdrop_legal(layer, seed)
    draw_wood_board(layer, 400, 584, 194, 35, 21)
    # herbs on the left of the board
    draw_leaf(layer, 248, 610, 48, 22, -150, c_light=(176, 196, 96), c_dark=(84, 112, 44), ow=3.0)
    draw_leaf(layer, 258, 614, 40, 19, -30, c_light=(160, 184, 86), c_dark=(78, 104, 40), ow=2.8)
    stem = catmull_rom([(232, 614), (252, 608), (274, 596)], False, 8)
    paint(layer, line_mask(stem, 4.0), INK)
    paint(layer, line_mask(stem, 2.0), (110, 128, 52, 255))
    # contact shadow for the wheel
    paint(layer, ellipse_mask(360, 574, 128, 24), (44, 34, 14, 150), blur=9)
    draw_cheese_wheel(layer, 352, 438, 116, 46, 92)
    draw_cheese_wedge(layer, (402, 528), 126, -36, 36, 17)
    # a few crumbs and a blossom
    for cx, cy, rr in ((300, 604, 4.2), (326, 610, 3.2), (582, 590, 3.8), (318, 594, 2.8)):
        paint(layer, ellipse_mask(cx, cy, rr, rr * 0.8), (250, 224, 144, 255))
        stroke_ellipse(layer, cx, cy, rr, rr * 0.8, (116, 78, 30), 1.8)
    draw_blossom(layer, 214, 594, 11.0)


# --- Bread ------------------------------------------------------------------
def draw_wheat_stalk(card, base, tip, bend=(0.0, 0.0), scale=1.0, kernels=9, leaves=True):
    bx, by = base
    tx, ty = tip
    ctrl = [
        (bx, by),
        (bx * 0.58 + tx * 0.42 + bend[0] * 0.35, by * 0.58 + ty * 0.42 + bend[1] * 0.35),
        (bx * 0.25 + tx * 0.75 + bend[0], by * 0.25 + ty * 0.75 + bend[1]),
        (tx, ty),
    ]
    center = catmull_rom(ctrl, False, 18)
    paint(card, line_mask(center, 5.4 * scale), INK)
    paint(card, line_mask(center, 3.0 * scale), (178, 132, 52, 255))
    paint(card, line_mask([(x - 1.0 * scale, y - 0.7 * scale) for x, y in center], 1.2 * scale), (244, 214, 132, 225))
    if leaves:
        for t0, L, ang, side in ((0.22, 74, 208, -1), (0.34, 64, -30, 1)):
            ix = int(len(center) * t0)
            lx, ly = center[ix]
            ctrl_ang = ang + (12 if side < 0 else -10)
            draw_leaf(card, lx, ly, L * scale, 15 * scale, ctrl_ang, c_light=(200, 196, 112), c_dark=(124, 132, 62), outline=INK, ow=3.2, vein=False)
    # ear kernels along the last 40% of the stalk
    ear = center[int(len(center) * 0.60):]
    m = len(ear)
    last_tang = 0.0
    for i in range(kernels):
        t = i / max(1, kernels - 1)
        idx = min(m - 1, int(round(t * (m - 1))))
        x, y = ear[idx]
        i0, i1 = max(0, idx - 1), min(m - 1, idx + 1)
        tang = math.degrees(math.atan2(ear[i1][1] - ear[i0][1], ear[i1][0] - ear[i0][0]))
        last_tang = tang
        spread = 9.2 * scale * (1.0 - 0.30 * t)
        for side in (-1, 1):
            kx = x + math.cos(math.radians(tang + 90 * side)) * spread
            ky = y + math.sin(math.radians(tang + 90 * side)) * spread
            ka = tang + 32 * side
            kp = ellipse_poly(kx, ky, 11.0 * scale * (1.0 - 0.28 * t), 5.8 * scale * (1.0 - 0.22 * t), angle=ka)
            km = poly_mask(kp)
            paint(card, km, linear([(0, (255, 232, 156)), (0.45, (236, 194, 100)), (1, (176, 126, 46))], (kx - 8 * scale, ky - 7 * scale), (kx + 8 * scale, ky + 7 * scale)))
            kh = poly_mask(ellipse_poly(kx - 2.2 * scale, ky - 2.6 * scale, 4.6 * scale, 2.2 * scale, angle=ka))
            paint(card, ImageChops.multiply(kh, km), (255, 250, 212, 200), blur=1.2)
            stroke_poly(card, kp, (96, 60, 22), 2.4)
            # awn whisker
            aa = tang + 26 * side
            alen = (26 + 9 * (1 - t)) * scale
            ap0 = (kx + math.cos(math.radians(aa)) * 6 * scale, ky + math.sin(math.radians(aa)) * 6 * scale)
            ap1 = (kx + math.cos(math.radians(aa)) * alen, ky + math.sin(math.radians(aa)) * alen)
            paint(card, line_mask([ap0, ap1], 1.7 * scale), (198, 158, 82, 215))
    # terminal kernel
    x, y = ear[-1]
    kp = ellipse_poly(x + math.cos(math.radians(last_tang)) * 6 * scale, y + math.sin(math.radians(last_tang)) * 6 * scale, 6.4 * scale, 11.5 * scale, angle=last_tang)
    paint(card, poly_mask(kp), linear([(0, (255, 232, 156)), (1, (186, 134, 50))], (x - 7 * scale, y - 7 * scale), (x + 7 * scale, y + 7 * scale)))
    stroke_poly(card, kp, (96, 60, 22), 2.4)
    a0 = (x + math.cos(math.radians(last_tang)) * 14 * scale, y + math.sin(math.radians(last_tang)) * 14 * scale)
    a1 = (x + math.cos(math.radians(last_tang)) * 38 * scale, y + math.sin(math.radians(last_tang)) * 38 * scale)
    paint(card, line_mask([a0, a1], 1.7 * scale), (198, 158, 82, 215))


def _crust_grad(x0, y0, x1, y1):
    return linear([(0, (248, 204, 132)), (0.28, (232, 168, 88)), (0.58, (200, 118, 48)), (0.82, (150, 78, 28)), (1, (100, 46, 18))], (x0, y0), (x1, y1))


def draw_boule(card, cx, cy, w, h, seed=1):
    loc = [
        (0.00, -0.50), (0.22, -0.47), (0.40, -0.36), (0.50, -0.16), (0.48, 0.08),
        (0.38, 0.28), (0.20, 0.42), (0.00, 0.46), (-0.20, 0.42), (-0.38, 0.28),
        (-0.48, 0.08), (-0.50, -0.16), (-0.40, -0.36), (-0.22, -0.47),
    ]
    pts = catmull_rom([(cx + lx * w, cy + ly * h) for lx, ly in loc], True, 12)
    m = poly_mask(pts)
    # contact shadow
    paint(card, ellipse_mask(cx + 8, cy + 0.45 * h, w * 0.47, h * 0.12), (42, 30, 12, 155), blur=9)
    paint(card, m, _crust_grad(cx - 0.52 * w, cy - 0.52 * h, cx + 0.55 * w, cy + 0.55 * h))
    # warm top-left light, deep lower-right shade
    paint(card, m, radial([(0, (255, 238, 178, 175)), (0.42, (255, 214, 130, 66)), (1, (255, 200, 110, 0))], cx - 0.20 * w, cy - 0.27 * h, 0.6 * w, 0.55 * h))
    paint(card, m, radial([(0, (72, 30, 8, 170)), (0.48, (82, 36, 12, 84)), (1, (90, 40, 14, 0))], cx + 0.30 * w, cy + 0.34 * h, 0.68 * w, 0.62 * h))
    paint(card, m, linear([(0, (255, 200, 130, 0)), (0.72, (255, 190, 110, 0)), (1, (255, 190, 110, 90))], (0, cy - 0.1 * h), (0, cy + 0.5 * h)))
    # flour dusting
    rng = np.random.default_rng(seed + 3)
    for fx, fy, frx, fry, fa in ((-0.16, -0.31, 0.27, 0.13, 105), (0.10, -0.20, 0.20, 0.10, 70), (-0.30, -0.12, 0.12, 0.08, 65)):
        paint(card, ImageChops.multiply(ellipse_mask(cx + fx * w, cy + fy * h, frx * w, fry * h), m), (255, 248, 228, fa), blur=11)
    for _ in range(26):
        fx, fy = rng.uniform(-0.42, 0.42), rng.uniform(-0.44, 0.10)
        rr = rng.uniform(1.1, 2.6)
        paint(card, ImageChops.multiply(ellipse_mask(cx + fx * w, cy + fy * h, rr, rr * 0.8), m), (255, 246, 220, int(rng.integers(90, 180))), blur=0.4)
    # scoring slashes
    slashes = [
        [(cx - 0.27 * w, cy - 0.25 * h), (cx - 0.03 * w, cy - 0.35 * h), (cx + 0.22 * w, cy - 0.31 * h)],
        [(cx - 0.34 * w, cy - 0.03 * h), (cx - 0.05 * w, cy - 0.14 * h), (cx + 0.27 * w, cy - 0.09 * h)],
        [(cx - 0.25 * w, cy + 0.20 * h), (cx + 0.03 * w, cy + 0.09 * h), (cx + 0.32 * w, cy + 0.14 * h)],
    ]
    for s in slashes:
        cs = catmull_rom(s, False, 10)
        paint(card, ImageChops.multiply(line_mask([(x, y + 5.5) for x, y in cs], 6.0), m), (255, 224, 152, 150), blur=1.4)
        paint(card, ImageChops.multiply(line_mask(cs, 9.0), m), (84, 40, 14, 205), blur=1.2)
        paint(card, ImageChops.multiply(line_mask([(x, y - 3.2) for x, y in cs], 2.6), m), (70, 32, 10, 150), blur=1.0)
    # crust crackle
    for _ in range(9):
        x0, y0 = rng.uniform(-0.34, 0.34), rng.uniform(-0.30, 0.30)
        p0 = (cx + x0 * w, cy + y0 * h)
        p1 = (p0[0] + rng.uniform(-14, 14), p0[1] + rng.uniform(8, 18))
        paint(card, ImageChops.multiply(line_mask([p0, p1], 2.0), m), (110, 58, 22, 105), blur=0.6)
    # rim highlight
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, 0.44 * w, 0.42 * h, 195, 288), 3.6), m), (255, 240, 196, 125), blur=2.0)
    stroke_poly(card, pts, INK, 6.0)


def draw_roll(card, cx, cy, w, h, angle):
    pts = ellipse_poly(cx, cy, w * 0.52, h * 0.5, angle=angle)
    # slightly squarer rustic loaf: catmull through 10 points
    raw = []
    for i in range(12):
        a = 2 * math.pi * i / 12
        rr = 1.0 + 0.035 * math.sin(3 * a + 0.5)
        raw.append((math.cos(a) * w * 0.52 * rr, math.sin(a) * h * 0.5 * rr))
    raw = rotate_pts(raw, angle)
    pts = catmull_rom([(cx + x, cy + y) for x, y in raw], True, 10)
    m = poly_mask(pts)
    paint(card, ellipse_mask(cx + 6, cy + h * 0.38, w * 0.46, h * 0.15), (42, 30, 12, 150), blur=8)
    paint(card, m, _crust_grad(cx - 0.5 * w, cy - 0.5 * h, cx + 0.5 * w, cy + 0.5 * h))
    paint(card, m, radial([(0, (255, 238, 178, 170)), (0.45, (255, 214, 130, 60)), (1, (255, 200, 110, 0))], cx - 0.18 * w, cy - 0.2 * h, 0.55 * w, 0.5 * h))
    paint(card, m, radial([(0, (72, 30, 8, 150)), (0.5, (82, 36, 12, 70)), (1, (90, 40, 14, 0))], cx + 0.26 * w, cy + 0.28 * h, 0.62 * w, 0.56 * h))
    paint(card, ImageChops.multiply(ellipse_mask(cx - 0.12 * w, cy - 0.16 * h, 0.32 * w, 0.18 * h), m), (255, 248, 226, 90), blur=9)
    # diagonal slashes
    for off in (-0.20, 0.03, 0.24):
        a = math.radians(angle)
        ux, uy = math.cos(a), math.sin(a)
        vx, vy = -uy, ux
        p0 = (cx + ux * off * w - vx * 0.22 * h, cy + uy * off * w - vy * 0.22 * h)
        p1 = (cx + ux * off * w + vx * 4, cy + uy * off * w + vy * 4)
        p2 = (cx + ux * off * w + vx * 0.22 * h, cy + uy * off * w + vy * 0.22 * h)
        cs = catmull_rom([p0, p1, p2], False, 8)
        paint(card, ImageChops.multiply(line_mask([(x, y + 4.5) for x, y in cs], 5.0), m), (255, 224, 152, 140), blur=1.2)
        paint(card, ImageChops.multiply(line_mask(cs, 7.6), m), (84, 40, 14, 195), blur=1.0)
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, w * 0.42, h * 0.38, 200, 290), 3.0), m), (255, 240, 196, 110), blur=1.8)
    stroke_poly(card, pts, INK, 5.6)


def illustrate_bread(layer, good, seed):
    backdrop_legal(layer, seed)
    draw_wood_board(layer, 400, 580, 190, 34, 20)
    # cream linen cloth with olive stripes
    cloth_ctrl = [(236, 574), (250, 550), (322, 538), (410, 536), (492, 542), (552, 558), (568, 580), (550, 602), (470, 614), (388, 616), (308, 610), (252, 596)]
    cloth_curve = catmull_rom(cloth_ctrl, True, 10)
    cloth = poly_mask(cloth_curve)
    paint(layer, ellipse_mask(408, 592, 172, 28), (40, 28, 12, 125), blur=9)
    paint(layer, cloth, linear([(0, (252, 244, 222)), (0.45, (241, 228, 198)), (1, (206, 188, 150))], (300, 538), (500, 616)))
    paint(layer, cloth, radial([(0, (255, 252, 236, 140)), (0.5, (255, 248, 224, 40)), (1, (255, 244, 210, 0))], 380, 560, 170, 60))
    # soft folds
    for fpts, fw, fa in (([(272, 560), (310, 578), (338, 602)], 7.0, 60), ([(505, 558), (520, 580), (512, 602)], 7.0, 62), ([(420, 598), (444, 606), (478, 606)], 6.0, 45)):
        paint(layer, ImageChops.multiply(line_mask(catmull_rom(fpts, False, 8), fw), cloth), (128, 100, 62, fa), blur=2.6)
    # olive stripes near the ends
    for pts, w, col in (([(254, 584), (268, 566), (286, 550)], 6.2, (108, 122, 58, 190)), ([(528, 566), (546, 582), (550, 598)], 6.2, (108, 122, 58, 190))):
        paint(layer, ImageChops.multiply(line_mask(catmull_rom(pts, False, 8), w), cloth), col)
    stroke_poly(layer, cloth_curve, (88, 64, 34), 4.6)
    # wheat fan behind the loaves
    draw_wheat_stalk(layer, (566, 590), (500, 348), bend=(-16, -4), scale=1.0, kernels=9)
    draw_wheat_stalk(layer, (592, 594), (560, 318), bend=(4, -8), scale=1.06, kernels=10)
    draw_wheat_stalk(layer, (616, 590), (626, 352), bend=(18, -2), scale=0.98, kernels=9)
    # back roll
    draw_roll(layer, 286, 494, 174, 108, -20)
    # big boule
    draw_boule(layer, 454, 506, 286, 178, seed=seed)
    # foreground: loose wheat ear on the cloth
    draw_wheat_stalk(layer, (300, 612), (212, 596), bend=(6, -10), scale=0.78, kernels=7, leaves=False)
    # crumbs
    for cx, cy, rr in ((572, 601, 3.6), (596, 606, 2.8), (244, 604, 3.2)):
        paint(layer, ellipse_mask(cx, cy, rr, rr * 0.8), (238, 190, 104, 255))
        stroke_ellipse(layer, cx, cy, rr, rr * 0.8, (110, 66, 26), 1.8)
    draw_blossom(layer, 200, 588, 10.0)


# --- Chicken ----------------------------------------------------------------
def draw_tail_feather(card, base, tip, bend, width, cl=(92, 128, 96), cm=(44, 72, 56), cd=(18, 32, 27)):
    b, t = base, tip
    ctrl = [
        b,
        (b[0] * 0.58 + t[0] * 0.42 + bend[0] * 0.4, b[1] * 0.58 + t[1] * 0.42 + bend[1] * 0.4),
        (b[0] * 0.22 + t[0] * 0.78 + bend[0], b[1] * 0.22 + t[1] * 0.78 + bend[1]),
        t,
    ]
    poly, center = ribbon_poly(ctrl, [width, width * 0.96, width * 0.7, 4.0], steps=10)
    m = poly_mask(poly)
    paint(card, m, linear([(0, cl), (0.45, cm), (1, cd)], (b[0] - 25, b[1] - 30), (t[0] + 10, t[1] + 10)))
    paint(card, ImageChops.multiply(line_mask(center[3:-2], 3.6), m), (208, 196, 118, 105), blur=1.6)
    for k in range(2, len(center) - 2, max(2, len(center) // 7)):
        x, y = center[k]
        x2, y2 = center[min(len(center) - 1, k + 1)]
        dx, dy = x2 - x, y2 - y
        L = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / L, dx / L
        paint(card, ImageChops.multiply(line_mask([(x - nx * width * 0.34, y - ny * width * 0.34), (x + nx * width * 0.34, y + ny * width * 0.34)], 2.2), m), (220, 206, 134, 72), blur=0.6)
    stroke_poly(card, poly, INK, 5.2)


def illustrate_chicken(layer, good, seed):
    backdrop_legal(layer, seed)
    # rustic fence in the middle distance
    for yy in (498, 532):
        rail, _ = ribbon_poly([(118, yy + 5), (300, yy - 1), (500, yy + 2), (684, yy - 4)], 13)
        paint(layer, poly_mask(rail), linear([(0, (182, 146, 88)), (0.5, (150, 112, 62)), (1, (104, 74, 38))], (0, yy - 8), (0, yy + 14)))
        stroke_poly(layer, rail, (58, 40, 22), 4.2)
        paint(layer, line_mask([(124, yy - 1), (300, yy - 7), (500, yy - 4), (678, yy - 10)], 2.2), (248, 218, 158, 130))
    for px in (158, 652):
        post = [(px - 10, 474), (px + 11, 474), (px + 13, 572), (px + 8, 584), (px - 8, 584), (px - 13, 572)]
        pm = poly_mask(post)
        paint(layer, pm, linear([(0, (196, 160, 98)), (0.5, (158, 120, 68)), (1, (100, 72, 38))], (px - 12, 474), (px + 12, 584)))
        paint(layer, ImageChops.multiply(line_mask([(px - 5, 482), (px - 4, 572)], 3.0), pm), (248, 220, 162, 120), blur=1.0)
        stroke_poly(layer, post, (58, 40, 22), 4.4)
        paint(layer, ellipse_mask(px, 474, 12.5, 5.0), (176, 138, 80, 255))
        stroke_ellipse(layer, px, 474, 12.5, 5.0, (58, 40, 22), 4.0)

    # straw bed, ground shadow
    paint(layer, ellipse_mask(420, 628, 178, 23), (46, 44, 20, 150), blur=10)
    rng = np.random.default_rng(seed + 13)
    for k in range(22):
        sx = rng.uniform(252, 590)
        sy = rng.uniform(616, 640)
        ln = rng.uniform(28, 64)
        ang = rng.uniform(-0.32, 0.28)
        p0 = (sx, sy)
        p1 = (sx + ln * math.cos(ang), sy + ln * math.sin(ang) + rng.uniform(-4, 4))
        paint(layer, line_mask([p0, ((p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2 + rng.uniform(-5, 5)), p1], rng.uniform(2.2, 3.6)), (216, 180, 104, 220) if k % 3 else (168, 128, 58, 220))

    # tail plumes
    draw_tail_feather(layer, (510, 474), (630, 356), (22, -16), 44, cl=(112, 146, 102), cm=(48, 78, 58), cd=(18, 32, 27))
    draw_tail_feather(layer, (514, 486), (658, 392), (30, -10), 46, cl=(100, 136, 94), cm=(42, 70, 54), cd=(16, 28, 24))
    draw_tail_feather(layer, (518, 500), (654, 450), (28, -2), 42, cl=(92, 124, 86), cm=(38, 64, 50), cd=(14, 26, 22))
    draw_tail_feather(layer, (514, 516), (618, 514), (18, 6), 36, cl=(84, 114, 78), cm=(34, 58, 46), cd=(14, 24, 21))

    # neck (behind body)
    neck_ctrl = [(372, 476), (336, 450), (304, 424), (278, 404)]
    neck_poly, _ = ribbon_poly(neck_ctrl, [108, 92, 72, 58], steps=10)
    nm = poly_mask(neck_poly)
    paint(layer, nm, linear([(0, (244, 176, 108)), (0.4, (214, 134, 68)), (0.75, (162, 88, 38)), (1, (110, 54, 24))], (270, 390), (362, 480)))
    paint(layer, nm, radial([(0, (255, 228, 168, 160)), (0.5, (255, 204, 134, 52)), (1, (255, 196, 124, 0))], 296, 420, 54, 52))
    stroke_poly(layer, neck_poly, INK, 5.6)

    # body
    body_ctrl = [(302, 502), (304, 546), (336, 584), (390, 603), (452, 607), (506, 591), (540, 553), (548, 506), (534, 464), (492, 438), (434, 430), (372, 442), (324, 464)]
    body_pts = catmull_rom(body_ctrl, True, 12)
    bm = poly_mask(body_pts)
    paint(layer, bm, linear([(0, (242, 168, 98)), (0.28, (216, 130, 64)), (0.6, (172, 90, 40)), (0.84, (122, 60, 27)), (1, (84, 38, 18))], (320, 430), (540, 602)))
    paint(layer, bm, radial([(0, (255, 228, 166, 175)), (0.45, (255, 198, 124, 66)), (1, (255, 186, 112, 0))], 366, 474, 132, 112))
    paint(layer, bm, radial([(0, (72, 28, 10, 165)), (0.5, (84, 34, 12, 72)), (1, (90, 38, 14, 0))], 492, 574, 132, 106))
    for row, yy in enumerate((456, 490, 524, 558, 588)):
        for k, xx in enumerate(range(322 - row * 4, 544, 31)):
            arc = arc_pts(xx + (row % 2) * 15, yy, 15, 11, 12, 168)
            paint(layer, ImageChops.multiply(line_mask(arc, 2.7), bm), (255, 218, 156, 92), blur=0.7)
            arc2 = arc_pts(xx + (row % 2) * 15, yy + 3.0, 15, 11, 12, 168)
            paint(layer, ImageChops.multiply(line_mask(arc2, 2.7), bm), (90, 42, 16, 88), blur=0.7)
    stroke_poly(layer, body_pts, INK, 5.8)

    # wing
    wing_ctrl = [(382, 464), (430, 466), (486, 484), (530, 516), (534, 548), (500, 568), (452, 564), (404, 544), (376, 510), (368, 482)]
    wing_pts = catmull_rom(wing_ctrl, True, 12)
    wm = poly_mask(wing_pts)
    paint(layer, wm, linear([(0, (220, 144, 76)), (0.42, (170, 92, 40)), (0.8, (114, 56, 25)), (1, (76, 34, 16))], (380, 460), (522, 562)))
    paint(layer, wm, radial([(0, (255, 218, 154, 150)), (0.44, (255, 192, 118, 54)), (1, (255, 180, 100, 0))], 416, 490, 82, 64))
    for row, yy in enumerate((486, 514, 542)):
        for k, xx in enumerate(range(390, 524, 26)):
            arc = arc_pts(xx + (row % 2) * 10, yy, 13, 10, 15, 165)
            paint(layer, ImageChops.multiply(line_mask(arc, 2.9), wm), (255, 220, 158, 108), blur=0.7)
            arc2 = arc_pts(xx + (row % 2) * 10, yy + 3.0, 13, 10, 15, 165)
            paint(layer, ImageChops.multiply(line_mask(arc2, 2.9), wm), (78, 34, 14, 100), blur=0.7)
    stroke_poly(layer, wing_pts, INK, 5.2)

    # hackle feathers around the neck
    hackles = [
        ((264, 414), 54, 23, 104, (224, 178, 112), (168, 112, 54)),
        ((274, 404), 62, 25, 62, (252, 228, 170), (206, 158, 86)),
        ((286, 398), 60, 24, 48, (250, 226, 164), (198, 148, 78)),
        ((292, 412), 58, 24, 70, (252, 230, 172), (208, 160, 88)),
        ((282, 424), 56, 24, 82, (246, 220, 158), (196, 146, 76)),
        ((304, 428), 54, 23, 88, (250, 226, 164), (200, 150, 80)),
        ((322, 444), 50, 22, 96, (244, 214, 150), (188, 136, 68)),
        ((286, 438), 46, 20, 108, (232, 190, 124), (172, 116, 56)),
    ]
    for (bx, by), ln, wd, ang, cl, cd in hackles:
        draw_leaf(layer, bx, by, ln, wd, ang, c_light=cl, c_dark=cd, outline=(88, 52, 24), ow=2.8, vein=False)

    # head
    hx, hy = 266, 388
    head_pts = ellipse_poly(hx, hy, 41, 39)
    hm = poly_mask(head_pts)
    paint(layer, hm, linear([(0, (250, 184, 112)), (0.42, (222, 138, 68)), (0.78, (172, 92, 40)), (1, (112, 54, 24))], (232, 350), (304, 426)))
    paint(layer, hm, radial([(0, (255, 232, 174, 180)), (0.46, (255, 204, 132, 60)), (1, (255, 196, 124, 0))], 250, 372, 42, 38))
    paint(layer, hm, radial([(0, (80, 32, 12, 130)), (0.6, (86, 36, 14, 50)), (1, (90, 38, 14, 0))], 292, 414, 46, 42))
    stroke_poly(layer, head_pts, INK, 5.8)
    # comb
    comb_ctrl = [(238, 362), (232, 342), (242, 324), (255, 330), (259, 308), (274, 312), (282, 296), (297, 307), (308, 302), (312, 324), (302, 344), (292, 358), (268, 366)]
    comb_pts = catmull_rom(comb_ctrl, True, 10)
    cm = poly_mask(comb_pts)
    paint(layer, cm, linear([(0, (248, 112, 78)), (0.35, (222, 64, 48)), (0.72, (176, 34, 34)), (1, (112, 16, 22))], (240, 300), (310, 360)))
    paint(layer, cm, radial([(0, (255, 196, 150, 165)), (0.5, (255, 160, 120, 45)), (1, (255, 150, 110, 0))], 270, 320, 38, 28))
    stroke_poly(layer, comb_pts, INK, 4.8)
    # beak
    upper = catmull_rom([(240, 378), (214, 381), (192, 388), (179, 394), (194, 397), (218, 395), (240, 393)], True, 8)
    paint(layer, poly_mask(upper), linear([(0, (255, 204, 92)), (0.5, (238, 166, 52)), (1, (170, 100, 24))], (182, 382), (240, 402)))
    stroke_poly(layer, upper, INK, 4.0)
    lower = catmull_rom([(240, 395), (218, 399), (198, 402), (210, 409), (232, 409), (244, 403)], True, 8)
    paint(layer, poly_mask(lower), linear([(0, (230, 160, 58)), (1, (140, 82, 22))], (200, 396), (242, 412)))
    stroke_poly(layer, lower, INK, 3.6)
    paint(layer, ellipse_mask(219, 386, 2.1, 1.7), (84, 46, 16, 235))
    # wattle
    wattle = catmull_rom([(238, 404), (229, 414), (226, 432), (234, 443), (245, 435), (248, 416), (245, 404)], True, 8)
    wm2 = poly_mask(wattle)
    paint(layer, wm2, linear([(0, (246, 100, 72)), (0.4, (214, 56, 44)), (1, (124, 18, 24))], (226, 404), (246, 442)))
    paint(layer, ImageChops.multiply(ellipse_mask(233, 418, 5, 8, angle=14), wm2), (255, 196, 156, 130), blur=1.8)
    stroke_poly(layer, wattle, INK, 4.0)
    # eye
    ex, ey = 250, 379
    paint(layer, ellipse_mask(ex, ey, 12.0, 12.0), (172, 104, 44, 255))
    paint(layer, ellipse_mask(ex, ey, 10.6, 10.6), (78, 40, 18, 255))
    paint(layer, ellipse_mask(ex, ey, 8.8, 8.8), (24, 14, 10, 255))
    paint(layer, ellipse_mask(ex - 3.0, ey - 3.2, 3.4, 3.0), (255, 248, 228, 250))
    paint(layer, ellipse_mask(ex + 2.6, ey + 2.8, 1.5, 1.3), (255, 224, 170, 170))
    # eyebrow feather
    brow = catmull_rom([(236, 366), (248, 360), (262, 362)], False, 8)
    paint(layer, line_mask(brow, 4.2), INK)
    paint(layer, line_mask([(x, y - 1) for x, y in brow], 2.0), (244, 204, 138, 235))

    # legs and feet
    for (lx, ly, fx, fy, spread) in ((394, 594, 382, 630, 1), (438, 598, 446, 632, -1)):
        leg = catmull_rom([(lx, ly), ((lx + fx) / 2 + 2, (ly + fy) / 2), (fx, fy)], False, 8)
        paint(layer, line_mask(leg, 13.0), INK)
        paint(layer, line_mask(leg, 8.0), linear([(0, (252, 196, 74)), (0.5, (232, 160, 48)), (1, (168, 102, 26))], (lx, ly), (fx, fy)))
        paint(layer, line_mask([(x - 1.6, y) for x, y in leg], 2.6), (255, 232, 150, 190))
        for t in (0.35, 0.62):
            kx = lx + (fx - lx) * t
            ky = ly + (fy - ly) * t
            paint(layer, line_mask([(kx - 5, ky), (kx + 5, ky + 2)], 1.8), (150, 88, 24, 170))
        toes = [
            [(fx, fy), (fx - 24 * spread + 4, fy + 8), (fx - 38 * spread + 8, fy + 12)],
            [(fx, fy), (fx - 4, fy + 9), (fx - 6, fy + 18)],
            [(fx, fy), (fx + 22 * spread - 4, fy + 8), (fx + 36 * spread - 8, fy + 12)],
            [(fx, fy), (fx + 12 * spread, fy - 2), (fx + 24 * spread, fy - 2)],
        ]
        for toe in toes:
            tc = catmull_rom(toe, False, 8)
            paint(layer, line_mask(tc, 10.0), INK)
            paint(layer, line_mask(tc, 5.6), linear([(0, (250, 190, 68)), (1, (176, 108, 30))], toe[0], toe[-1]))
            paint(layer, line_mask([(x, y - 1.2) for x, y in tc[:-2]], 1.8), (255, 234, 156, 180))
            paint(layer, ellipse_mask(toe[-1][0], toe[-1][1] + 1, 2.4, 2.4), (52, 34, 18, 255))

    # foreground straw wisps and a loose feather
    for k in range(10):
        sx = rng.uniform(262, 580)
        sy = rng.uniform(634, 642)
        ln = rng.uniform(26, 52)
        ang = rng.uniform(-0.26, 0.2)
        p1 = (sx + ln * math.cos(ang), sy + ln * math.sin(ang))
        paint(layer, line_mask([(sx, sy), ((sx + p1[0]) / 2, (sy + p1[1]) / 2 - 3), p1], 3.0), (232, 198, 122, 235) if k % 2 else (186, 146, 72, 235))
    draw_leaf(layer, 548, 632, 34, 15, -16, c_light=(246, 214, 150), c_dark=(206, 146, 78), outline=(96, 58, 26), ow=2.4, vein=True)


# --- Contraband tray, peppercorns, pepper -----------------------------------
def draw_contraband_tray(card, cx, cy, rx, ry, thick=20.0):
    paint(card, ellipse_mask(cx + 4, cy + thick + 11, rx * 0.99, ry * 0.95), (8, 4, 6, 175), blur=11)
    paint(card, ellipse_mask(cx, cy + thick, rx, ry), linear([(0, (116, 66, 36)), (0.5, (78, 44, 24)), (1, (42, 22, 12))], (cx - rx, cy), (cx + rx, cy + thick + ry)))
    stroke_ellipse(card, cx, cy + thick, rx, ry, INK, 5.0)
    top = ellipse_mask(cx, cy, rx, ry)
    paint(card, top, linear([(0, (164, 106, 58)), (0.4, (128, 76, 40)), (0.75, (94, 54, 28)), (1, (60, 32, 16))], (cx - rx, cy - ry), (cx + rx, cy + ry)))
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.96, ry * 0.9, 192, 300), 4.0), top), (255, 214, 150, 115), blur=2.0)
    for dx in (-0.62, -0.36, -0.1, 0.16, 0.42, 0.68):
        pts = arc_pts(cx + dx * rx * 0.8, cy + 4, rx * 0.3, ry * 0.62, 12, 168)
        paint(card, ImageChops.multiply(line_mask(pts, 2.2), top), (58, 30, 14, 88), blur=0.8)
    gold = gold_fill(cx - rx, cy - ry, cx + rx, cy + ry)
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy, rx * 0.91, ry * 0.86), 3.4, closed=True), top), gold, opacity=0.9)
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy, rx * 0.865, ry * 0.815), 1.5, closed=True), top), (40, 22, 12, 150))
    stroke_ellipse(card, cx, cy, rx, ry, INK, 5.2)


def draw_peppercorn(card, x, y, r, tone="dark", seed=0, outline=(20, 11, 10)):
    ang = ((seed * 37) % 180) - 90
    pts = []
    for i in range(14):
        a = 2 * math.pi * i / 14
        rr = 1.0 + 0.06 * math.sin(3 * a + seed * 1.7)
        pts.append((x + math.cos(a) * r * rr, y + math.sin(a) * r * 0.94 * rr))
    pts = catmull_rom(rotate_pts(pts, ang * 0.2, x, y), True, 5)
    paint(card, ellipse_mask(x + r * 0.34, y + r * 0.48, r * 1.05, r * 0.88), (8, 4, 5, 155), blur=max(1.2, r * 0.28))
    stops = {
        "dark": [(0, (184, 126, 86)), (0.32, (108, 68, 46)), (0.68, (54, 32, 27)), (1, (24, 13, 13))],
        "red": [(0, (232, 146, 104)), (0.36, (150, 74, 52)), (0.72, (84, 36, 28)), (1, (38, 16, 14))],
        "green": [(0, (230, 236, 164)), (0.36, (152, 172, 90)), (0.72, (84, 108, 52)), (1, (42, 60, 28))],
    }[tone]
    m = poly_mask(pts)
    paint(card, m, radial(stops, x - r * 0.34, y - r * 0.38, r * 2.15, r * 2.15))
    hl = poly_mask(ellipse_poly(x - r * 0.36, y - r * 0.4, r * 0.36, r * 0.26, angle=-32 + (seed % 7) * 5))
    paint(card, ImageChops.multiply(hl, m), (255, 240, 214, 205), blur=max(0.45, r * 0.07))
    stroke_poly(card, pts, outline, max(2.0, r * 0.24))


def draw_pepper_sack(card, seed):
    paint(card, ellipse_mask(544, 600, 140, 28), (10, 6, 8, 175), blur=11)
    ctrl = [(502, 392), (556, 380), (600, 398), (634, 438), (660, 494), (664, 550), (636, 594), (566, 612), (486, 606), (436, 574), (422, 524), (444, 468), (474, 422)]
    pts = catmull_rom(ctrl, True, 12)
    m = poly_mask(pts)
    paint(card, m, linear([(0, (242, 208, 150)), (0.3, (212, 174, 114)), (0.6, (168, 128, 76)), (0.84, (114, 82, 46)), (1, (74, 48, 25))], (430, 390), (650, 612)))
    paint(card, m, radial([(0, (255, 244, 204, 165)), (0.45, (255, 230, 168, 56)), (1, (255, 224, 154, 0))], 468, 462, 118, 118))
    paint(card, m, radial([(0, (48, 28, 11, 175)), (0.5, (56, 32, 13, 82)), (1, (62, 36, 15, 0))], 630, 572, 122, 112))
    weave = blank_mask()
    wd = ImageDraw.Draw(weave)
    for k in range(-20, 44):
        off = k * 14
        wd.line([P(360 + off, 360), P(360 + off + 340, 680)], fill=82, width=int(2.0 * SS))
        wd.line([P(360 + off + 340, 360), P(360 + off, 680)], fill=52, width=int(2.0 * SS))
    paint(card, ImageChops.multiply(weave, m), (80, 52, 26, 110))
    for fpts, fw in (([(462, 474), (486, 528), (476, 580)], 11), ([(540, 452), (574, 512), (590, 574)], 9), ([(594, 442), (626, 494), (640, 546)], 8)):
        cs = catmull_rom(fpts, False, 10)
        paint(card, ImageChops.multiply(line_mask([(x + 5, y + 3) for x, y in cs], fw), m), (84, 54, 26, 95), blur=2.8)
        paint(card, ImageChops.multiply(line_mask([(x - 2, y - 2) for x, y in cs], fw * 0.6), m), (252, 230, 180, 90), blur=2.2)
    patch = rotate_pts([(582, 526), (626, 518), (634, 552), (590, 560)], -12, 606, 540)
    pm = poly_mask(patch)
    paint(card, pm, linear([(0, (230, 196, 136)), (1, (176, 136, 80))], (582, 518), (634, 560)))
    stroke_poly(card, patch, (86, 56, 28), 3.0)
    for i in range(5):
        t = i / 4.0
        ax = 586 + t * 36
        ay = 527 + t * 28
        paint(card, line_mask([(ax - 4, ay - 8), (ax + 4, ay + 8)], 2.0), (102, 66, 32, 220))
    mouth = ellipse_poly(522, 390, 49, 15, angle=-10)
    paint(card, poly_mask(mouth), radial([(0, (74, 44, 24)), (0.6, (40, 24, 13)), (1, (20, 11, 7))], 522, 388, 54, 20))
    stroke_poly(card, mouth, INK, 4.4)
    rim_pts = ellipse_poly(522, 385, 55, 20, angle=-10)
    paint(card, line_mask(rim_pts, 16.0, closed=True), INK)
    paint(card, line_mask(rim_pts, 10.0, closed=True), linear([(0, (248, 222, 170)), (0.5, (216, 182, 124)), (1, (156, 120, 68))], (468, 370), (578, 404)))
    paint(card, line_mask(arc_pts(522, 384, 52, 18, 188, 318), 3.0), (255, 246, 214, 170), blur=1.0)
    for i, (mx, my, mr) in enumerate(((500, 392, 9.5), (518, 386, 10.0), (536, 393, 9.2), (553, 388, 8.4), (528, 398, 8.0))):
        draw_peppercorn(card, mx, my, mr, "dark" if i % 3 else "red", seed=i + 2)
    cord = catmull_rom([(454, 442), (500, 440), (556, 430), (608, 414)], False, 12)
    paint(card, line_mask(cord, 16.0), INK)
    paint(card, line_mask(cord, 10.6), linear([(0, (224, 92, 78)), (0.5, (172, 44, 46)), (1, (104, 20, 28))], (454, 430), (608, 446)))
    paint(card, line_mask([(x, y - 2.4) for x, y in cord], 3.0), (255, 190, 150, 140))
    paint(card, ellipse_mask(612, 415, 12.5, 11.0), (156, 36, 40, 255))
    stroke_ellipse(card, 612, 415, 12.5, 11.0, INK, 4.0)
    paint(card, ellipse_mask(609, 411, 4.5, 3.6), (244, 150, 118, 170))
    for dx, dy in ((16, 34), (30, 14)):
        strand = catmull_rom([(614, 420), (614 + dx * 0.55, 420 + dy * 0.6), (614 + dx, 420 + dy + 22)], False, 10)
        paint(card, line_mask(strand, 12.0), INK)
        paint(card, line_mask(strand, 7.6), linear([(0, (228, 100, 80)), (1, (138, 28, 34))], (614, 420), (614 + dx, 420 + dy + 22)))
        for k in range(3):
            off = (k - 1) * 4.4
            tail = [(strand[-1][0] + off, strand[-1][1]), (strand[-1][0] + off + dx * 0.16, strand[-1][1] + 20)]
            paint(card, line_mask(tail, 3.4), (206, 72, 62, 245))
        paint(card, ellipse_mask(strand[-1][0], strand[-1][1] + 5, 6.2, 5.2), gold_fill(600, 440, 660, 500))
        stroke_ellipse(card, strand[-1][0], strand[-1][1] + 5, 6.2, 5.2, INK, 2.4)
    stroke_poly(card, pts, INK, 5.8)


def draw_brass_weight(card, x, y, s=1.0):
    paint(card, ellipse_mask(x + 4 * s, y + 8 * s, 36 * s, 11 * s), (8, 4, 6, 175), blur=6)
    body_ctrl = [(x - 30 * s, y + 2 * s), (x - 27 * s, y - 14 * s), (x - 14 * s, y - 32 * s), (x, y - 38 * s), (x + 14 * s, y - 32 * s), (x + 27 * s, y - 14 * s), (x + 30 * s, y + 2 * s)]
    body = catmull_rom(body_ctrl, True, 10)
    bm = poly_mask(body)
    paint(card, bm, linear([(0, (255, 230, 140)), (0.3, (236, 190, 88)), (0.62, (198, 138, 48)), (0.86, (128, 78, 24)), (1, (82, 46, 14))], (x - 28 * s, y - 38 * s), (x + 28 * s, y + 6 * s)))
    paint(card, ImageChops.multiply(ellipse_mask(x - 10 * s, y - 22 * s, 12 * s, 15 * s, angle=-18), bm), (255, 246, 196, 165), blur=3.0 * s)
    paint(card, ImageChops.multiply(ellipse_mask(x + 14 * s, y - 6 * s, 12 * s, 16 * s, angle=-20), bm), (116, 68, 22, 110), blur=3.4 * s)
    base_pts = ellipse_poly(x, y + 3 * s, 32 * s, 10 * s)
    paint(card, poly_mask(base_pts), linear([(0, (232, 186, 86)), (0.5, (180, 122, 42)), (1, (98, 58, 18))], (x - 32 * s, y - 6 * s), (x + 32 * s, y + 12 * s)))
    stroke_poly(card, base_pts, INK, 4.0 * s)
    stroke_poly(card, body, INK, 4.4 * s)
    dia = [(x, y - 24 * s), (x + 9 * s, y - 13 * s), (x, y - 2 * s), (x - 9 * s, y - 13 * s)]
    paint(card, poly_mask(dia), (148, 90, 28, 190))
    paint(card, poly_mask([(x - 1.0 * s, y - 23 * s), (x + 7.5 * s, y - 14 * s), (x - 1.0 * s, y - 5 * s), (x - 7.5 * s, y - 14 * s)]), (255, 238, 170, 150))
    ring_c = (x, y - 46 * s)
    paint(card, line_mask(ellipse_poly(ring_c[0], ring_c[1], 11 * s, 12 * s), 9.0 * s, closed=True), INK)
    paint(card, line_mask(ellipse_poly(ring_c[0], ring_c[1], 11 * s, 12 * s), 5.2 * s, closed=True), linear([(0, (255, 232, 148)), (0.5, (220, 168, 70)), (1, (132, 82, 24))], (x - 12 * s, y - 60 * s), (x + 12 * s, y - 32 * s)))
    paint(card, line_mask(arc_pts(ring_c[0], ring_c[1], 11 * s, 12 * s, 200, 300), 2.4 * s), (255, 248, 210, 190))


def illustrate_pepper(layer, good, seed):
    backdrop_contraband(layer, seed)
    draw_contraband_tray(layer, 400, 590, 200, 36, 20)
    stem = catmull_rom([(266, 566), (218, 530), (190, 470), (196, 414), (222, 370)], False, 14)
    paint(layer, line_mask(stem, 6.2), INK)
    paint(layer, line_mask(stem, 3.4), (122, 140, 62, 255))
    paint(layer, line_mask([(x - 1.0, y - 0.8) for x, y in stem], 1.3), (208, 212, 122, 220))
    for lx, ly, ln, wd, ang in ((234, 476, 58, 27, -148), (208, 440, 54, 26, -198), (200, 414, 48, 24, -108), (224, 390, 46, 22, -38), (240, 524, 54, 25, -18), (206, 486, 44, 21, 160)):
        draw_leaf(layer, lx, ly, ln, wd, ang, c_light=(180, 204, 104), c_dark=(70, 100, 42), outline=INK, ow=3.2)
    for gi, (gx, gy, spots) in enumerate(((206, 456, ((-11, -8, "red"), (2, -12, "red"), (11, 0, "green"), (-2, 4, "red"), (10, 12, "red"), (-8, 10, "green"))), (228, 400, ((-9, -4, "green"), (3, -10, "red"), (9, 3, "red"), (-2, 9, "red"))), (238, 540, ((0, -8, "red"), (10, 0, "green"), (-8, 4, "red"))))):
        paint(layer, line_mask([(gx - 20, gy - 18), (gx, gy - 4)], 3.0), (94, 112, 50, 245))
        for j, (ox, oy, tone) in enumerate(spots):
            draw_peppercorn(layer, gx + ox, gy + oy, 8.6 if tone == "red" else 8.0, tone, seed=gi * 7 + j + 3, outline=(30, 16, 12))
    tend = catmull_rom([(222, 370), (236, 354), (252, 360), (248, 374), (236, 372)], False, 10)
    paint(layer, line_mask(tend, 4.4), INK)
    paint(layer, line_mask(tend, 2.2), (140, 156, 72, 255))
    stream = catmull_rom([(492, 402), (478, 430), (462, 460), (440, 490), (418, 518), (398, 540)], False, 14)
    rng = np.random.default_rng(seed + 21)
    for i, idx in enumerate(range(0, len(stream), 5)):
        x, y = stream[idx]
        if i == 0:
            continue
        for j in range(2):
            ox = rng.uniform(-11, 11)
            oy = rng.uniform(-7, 7)
            r = rng.uniform(8.2, 11.2)
            tone = "dark" if rng.random() < 0.82 else "red"
            draw_peppercorn(layer, x + ox, y + oy, r, tone, seed=i * 3 + j)
    draw_pepper_sack(layer, seed)
    paint(layer, ellipse_mask(370, 572, 88, 22), (8, 4, 5, 190), blur=8)
    heap_rows = [(528, 352, 400, 12.4), (541, 334, 416, 12.6), (556, 324, 424, 12.8), (571, 332, 426, 12.6), (586, 348, 412, 11.8)]
    ci = 0
    for ry, x0, x1, rr in heap_rows:
        n = int((x1 - x0) / (rr * 1.55)) + 1
        for k in range(n):
            x = x0 + (x1 - x0) * (k / max(1, n - 1)) + rng.uniform(-5, 5)
            y = ry + rng.uniform(-5, 5)
            r = rr * rng.uniform(0.86, 1.06)
            tone = "dark" if rng.random() < 0.86 else ("red" if rng.random() < 0.6 else "green")
            draw_peppercorn(layer, x, y, r, tone, seed=ci + 10)
            ci += 1
    for x, y, r, tone in ((282, 588, 10.2, "dark"), (298, 610, 9.6, "dark"), (308, 578, 8.8, "red"), (456, 592, 10.0, "dark"), (476, 608, 9.2, "dark"), (488, 580, 8.6, "red"), (510, 578, 9.4, "dark"), (330, 612, 9.8, "dark"), (466, 566, 9.0, "green"), (266, 606, 8.6, "dark"), (560, 616, 9.4, "dark"), (604, 604, 8.6, "dark")):
        draw_peppercorn(layer, x, y, r, tone, seed=int(x + y))
    draw_brass_weight(layer, 258, 592, 1.0)


# --- Mead -------------------------------------------------------------------
def draw_sparkle(card, x, y, r, color=(255, 242, 184, 225), core=(255, 254, 240, 240)):
    pts = []
    for i in range(8):
        a = math.radians(i * 45 - 90)
        rr = r if i % 2 == 0 else r * 0.28
        pts.append((x + math.cos(a) * rr, y + math.sin(a) * rr))
    paint(card, poly_mask(pts), color, blur=0.8)
    paint(card, ellipse_mask(x, y, r * 0.2, r * 0.2), core)


def draw_bee(card, x, y, s=1.0, angle=-18.0):
    # wings behind the body
    for ang, ox, oy in ((-44, -5, -13), (28, -1, -13)):
        wp = ellipse_poly(x + ox * s, y + oy * s, 15 * s, 7.5 * s, angle=angle + ang)
        paint(card, poly_mask(wp), (255, 250, 226, 145))
        stroke_poly(card, wp, (128, 92, 42), 2.0)
        paint(card, line_mask([(x + ox * s, y + oy * s), (x + ox * s + 10 * s * math.cos(math.radians(angle + ang)), y + oy * s + 10 * s * math.sin(math.radians(angle + ang)))], 1.4), (160, 124, 66, 140))
    body_pts = ellipse_poly(x, y, 16 * s, 9.5 * s, angle=angle)
    bm = poly_mask(body_pts)
    paint(card, bm, linear([(0, (255, 228, 112)), (0.5, (246, 188, 60)), (1, (176, 112, 26))], (x - 15 * s, y - 8 * s), (x + 15 * s, y + 8 * s)))
    a = math.radians(angle)
    ux, uy = math.cos(a), math.sin(a)
    vx, vy = -uy, ux
    for off in (-6, 1, 8):
        p0 = (x + ux * off * s - vx * 12 * s, y + uy * off * s - vy * 12 * s)
        p1 = (x + ux * off * s + vx * 12 * s, y + uy * off * s + vy * 12 * s)
        paint(card, ImageChops.multiply(line_mask([p0, p1], 4.8 * s), bm), (44, 30, 16, 235))
    stroke_poly(card, body_pts, INK, 3.4)
    hd = (x - 16 * s * math.cos(a), y - 16 * s * math.sin(a))
    paint(card, ellipse_mask(hd[0], hd[1], 6.8 * s, 6.6 * s), (58, 38, 20, 255))
    paint(card, ellipse_mask(hd[0] - 1.5 * s, hd[1] - 1.6 * s, 1.7 * s, 1.7 * s), (255, 240, 200, 240))
    for da in (-22, 8):
        aa = math.radians(angle + 180 + da)
        p1 = (hd[0] + math.cos(aa) * 13 * s, hd[1] + math.sin(aa) * 13 * s)
        paint(card, line_mask([hd, ((hd[0] + p1[0]) / 2, (hd[1] + p1[1]) / 2 - 2 * s), p1], 2.2 * s), (46, 30, 16, 235))
    st = (x + 18 * s * math.cos(a), y + 18 * s * math.sin(a))
    paint(card, line_mask([st, (st[0] + 7 * s * math.cos(a), st[1] + 7 * s * math.sin(a))], 2.6 * s), (40, 26, 14, 240))


def draw_honeycomb(card, cx, cy, seed=0):
    slab_local = [(-82, -36), (-50, -50), (52, -46), (80, -16), (66, 30), (-12, 44), (-74, 34), (-90, 2)]
    pts = catmull_rom([(cx + x, cy + y) for x, y in slab_local], True, 10)
    paint(card, ellipse_mask(cx + 16, cy + 50, 90, 20), (10, 6, 8, 170), blur=8)
    side_pts = [(x + 9, y + 9) for x, y in pts]
    paint(card, poly_mask(side_pts), linear([(0, (156, 96, 28)), (0.5, (108, 62, 18)), (1, (62, 32, 10))], (cx - 80, cy), (cx + 80, cy + 60)))
    stroke_poly(card, side_pts, INK, 5.2)
    m = poly_mask(pts)
    paint(card, m, linear([(0, (255, 220, 112)), (0.38, (244, 186, 68)), (0.72, (204, 138, 38)), (1, (138, 82, 22))], (cx - 80, cy - 50), (cx + 70, cy + 44)))
    # hexagonal comb cells on their own layer, clipped to the slab
    cells = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    cd = ImageDraw.Draw(cells)
    r = 11.2
    dx = 1.5 * r + 1.2
    dy = math.sqrt(3) * r + 1.2
    rng = np.random.default_rng(seed + 41)
    for col in range(-8, 9):
        for row in range(-6, 7):
            hx = cx + col * dx
            hy = cy + row * dy + (0 if col % 2 == 0 else dy / 2)
            if not (-86 < hx - cx < 86 and -50 < hy - cy < 48):
                continue
            verts = [(hx + (r - 1.3) * math.cos(math.radians(60 * k + 30)), hy + (r - 1.3) * math.sin(math.radians(60 * k + 30))) for k in range(6)]
            tone = rng.random()
            if tone < 0.30:
                colr = (255, 230, 140, 255)
            elif tone < 0.62:
                colr = (251, 207, 98, 255)
            elif tone < 0.86:
                colr = (228, 166, 62, 255)
            else:
                colr = (196, 128, 36, 255)
            cd.polygon([P(*p) for p in verts], fill=colr)
            cd.line([P(*verts[0]), P(*verts[1]), P(*verts[2]), P(*verts[3]), P(*verts[4]), P(*verts[5]), P(*verts[0])], fill=(140, 82, 20, 255), width=max(1, int(round(3.0 * SS))), joint="curve")
            if tone < 0.42:
                cd.ellipse(B(hx - 5.5, hy - 6.5, hx + 0.5, hy - 2.0), fill=(255, 252, 224, 205))
    paint(card, m, cells)
    # sheen and shading across the comb
    paint(card, m, radial([(0, (255, 252, 216, 150)), (0.42, (255, 238, 170, 40)), (1, (255, 226, 140, 0))], cx - 34, cy - 24, 82, 56))
    paint(card, m, radial([(0, (94, 50, 10, 0)), (0.6, (94, 50, 10, 0)), (1, (82, 42, 8, 145))], cx + 24, cy + 16, 92, 66))
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, 70, 38, 196, 276), 4.0), m), (255, 248, 206, 150), blur=1.8)
    stroke_poly(card, pts, INK, 5.4)


def draw_honey_dipper(card, seed=0):
    # handle
    handle = catmull_rom([(240, 432), (264, 466), (288, 494), (302, 514)], False, 12)
    paint(card, line_mask(handle, 16.0), INK)
    paint(card, line_mask(handle, 10.4), linear([(0, (238, 178, 104)), (0.5, (190, 122, 58)), (1, (118, 64, 28))], (240, 432), (302, 514)))
    paint(card, line_mask([(x - 2.2, y - 1.2) for x, y in handle], 3.0), (255, 224, 160, 140))
    # grooved head: series of disks perpendicular to the dipper axis
    ax = (0.62, 0.78)
    axis_ang = math.degrees(math.atan2(ax[1], ax[0]))
    head_pts = [(304, 518), (310, 527), (316, 537), (322, 547), (327, 556), (331, 564)]
    for i, (px, py) in enumerate(reversed(head_pts)):
        ep = ellipse_poly(px, py, 18.5, 7.4, angle=axis_ang + 90)
        paint(card, poly_mask(ep), radial([(0, (250, 200, 128)), (0.5, (196, 128, 62)), (1, (104, 56, 24))], px - 7, py - 5, 26, 16))
        stroke_poly(card, ep, INK, 5.0)
        paint(card, ellipse_mask(px - 5, py - 2.6, 7.0, 2.2, angle=axis_ang + 90), (255, 232, 176, 120), blur=1.2)
    # honey glaze on the lower ridges
    for px, py in ((326, 552), (331, 562)):
        ep = ellipse_poly(px, py, 14.5, 5.4, angle=axis_ang + 90)
        paint(card, poly_mask(ep), radial([(0, (255, 226, 120, 220)), (0.6, (238, 174, 56, 210)), (1, (176, 108, 26, 190))], px - 5, py - 3, 20, 12))
        paint(card, ellipse_mask(px - 6, py - 2.2, 5.0, 1.7, angle=axis_ang + 90), (255, 252, 218, 220))
    # honey strand from the dipper to the comb
    strand = catmull_rom([(334, 568), (342, 582), (346, 596), (344, 610)], False, 10)
    paint(card, line_mask(strand, 13.0), (76, 44, 12, 255))
    paint(card, line_mask(strand, 8.2), linear([(0, (255, 218, 104)), (0.6, (236, 170, 52)), (1, (190, 118, 28))], (334, 568), (344, 610)))
    paint(card, line_mask([(x - 1.8, y) for x, y in strand[:-1]], 2.2), (255, 250, 210, 200), blur=0.7)
    paint(card, ellipse_mask(344, 612, 9.0, 7.0), radial([(0, (255, 230, 130)), (0.6, (236, 170, 52)), (1, (160, 96, 24))], 341, 609, 14, 10))
    stroke_ellipse(card, 344, 612, 9.0, 7.0, (76, 44, 12), 2.8)


def illustrate_mead(layer, good, seed):
    backdrop_contraband(layer, seed)
    draw_contraband_tray(layer, 400, 590, 200, 36, 20)
    cx = 448
    # ---- tankard handle, body, hoops, rim, mead, foam ----
    handle, _ = ribbon_poly([(524, 458), (586, 450), (634, 482), (634, 520), (598, 554), (522, 560)], [30, 28, 27, 27, 28, 30], steps=10)
    hm = poly_mask(handle)
    paint(layer, hm, linear([(0, (222, 152, 84)), (0.45, (176, 108, 52)), (0.8, (116, 64, 28)), (1, (74, 38, 16))], (540, 440), (630, 570)))
    paint(layer, ImageChops.multiply(line_mask(arc_pts(590, 500, 36, 42, 200, 330), 6.0), hm), (255, 208, 138, 110), blur=2.2)
    stroke_poly(layer, handle, INK, 5.8)
    top_e = ellipse_mask(cx, 440, 94, 32)
    bot_e = ellipse_mask(cx, 574, 82, 27)
    mid_poly = poly_mask([(cx - 94, 440), (cx + 94, 440), (cx + 82, 574), (cx - 82, 574)])
    body = ImageChops.lighter(ImageChops.lighter(top_e, bot_e), mid_poly)
    paint(layer, body, linear([(0, (226, 156, 86)), (0.22, (196, 124, 62)), (0.5, (158, 92, 42)), (0.78, (106, 56, 24)), (1, (66, 32, 14))], (cx - 92, 440), (cx + 90, 590)))
    paint(layer, body, radial([(0, (255, 218, 148, 165)), (0.4, (255, 194, 112, 54)), (1, (255, 184, 100, 0))], cx - 46, 484, 62, 96))
    paint(layer, body, radial([(0, (50, 22, 8, 170)), (0.5, (58, 26, 10, 80)), (1, (64, 30, 12, 0))], cx + 62, 568, 86, 92))
    for t in (-0.72, -0.42, -0.12, 0.18, 0.48, 0.74):
        xt = cx + t * 94
        xb = cx + t * 82
        pts = catmull_rom([(xt, 442), ((xt + xb) / 2 + 2, 508), (xb, 572)], False, 8)
        paint(layer, ImageChops.multiply(line_mask(pts, 3.4), body), (66, 34, 14, 130), blur=1.0)
        paint(layer, ImageChops.multiply(line_mask([(x - 2.4, y) for x, y in pts], 1.6), body), (250, 204, 136, 90), blur=0.7)
    paint(layer, ImageChops.multiply(line_mask(arc_pts(cx, 572, 82, 27, 10, 170), 10.0), body), (54, 28, 12, 150), blur=3.0)
    paint(layer, line_mask([(cx - 94, 440), (cx - 82, 574)], 5.8), INK)
    paint(layer, line_mask([(cx + 94, 440), (cx + 82, 574)], 5.8), INK)
    paint(layer, line_mask(arc_pts(cx, 574, 82, 27, 0, 180), 5.8), INK)
    for yc, rx_b in ((462, 92), (522, 87)):
        top_arc = arc_pts(cx, yc, rx_b, 30, 0, 180)
        bot_arc = arc_pts(cx, yc + 21, rx_b - 1.4, 30, 0, 180)
        band_poly = top_arc + bot_arc[::-1]
        bp = poly_mask(band_poly)
        paint(layer, bp, linear([(0, (226, 232, 236)), (0.28, (158, 166, 174)), (0.55, (96, 102, 110)), (0.8, (52, 56, 64)), (1, (34, 36, 42))], (cx - rx_b, yc), (cx + rx_b, yc + 46)))
        paint(layer, ImageChops.multiply(line_mask([(cx - rx_b + 8, yc + 10), (cx - 20, yc + 34), (cx + 30, yc + 34)], 3.0), bp), (255, 250, 230, 130), blur=1.2)
        paint(layer, ImageChops.multiply(line_mask([(cx - 20, yc + 44), (cx + 46, yc + 40)], 4.0), bp), (26, 28, 32, 150), blur=1.6)
        stroke_poly(layer, band_poly, INK, 4.4)
        for a_deg in (32, 62, 90, 118, 148):
            a = math.radians(a_deg)
            rx_ = cx + rx_b * math.cos(a) * 0.97
            ry_ = yc + 10 + 30 * math.sin(a) * 0.94
            paint(layer, ellipse_mask(rx_, ry_, 4.6, 4.6), radial([(0, (255, 238, 164)), (0.6, (216, 166, 68)), (1, (110, 68, 22))], rx_ - 1.5, ry_ - 1.5, 8, 8))
            stroke_ellipse(layer, rx_, ry_, 4.6, 4.6, INK, 2.2)
    outer = ellipse_mask(cx, 440, 97, 34)
    inner = ellipse_mask(cx, 441, 80, 24)
    ring = ImageChops.subtract(outer, inner)
    paint(layer, ring, linear([(0, (255, 236, 164)), (0.28, (244, 204, 96)), (0.55, (210, 154, 54)), (0.8, (164, 108, 34)), (1, (240, 202, 100))], (cx - 96, 408), (cx + 96, 474)))
    paint(layer, ImageChops.multiply(line_mask(arc_pts(cx, 440, 92, 30, 195, 320), 3.6), ring), (255, 250, 214, 150), blur=1.4)
    paint(layer, ImageChops.multiply(line_mask(arc_pts(cx, 440, 92, 30, 20, 160), 4.0), ring), (88, 50, 16, 130), blur=1.6)
    stroke_ellipse(layer, cx, 440, 97, 34, INK, 5.0)
    stroke_ellipse(layer, cx, 441, 80, 24, INK, 4.4)
    mead = ellipse_mask(cx, 442, 80, 24)
    paint(layer, mead, radial([(0, (255, 226, 122)), (0.5, (236, 170, 62)), (0.85, (184, 112, 34)), (1, (118, 62, 18))], cx - 20, 436, 104, 42))
    paint(layer, ImageChops.multiply(line_mask(arc_pts(cx - 18, 440, 40, 9, 190, 320), 4.0), mead), (255, 250, 214, 170), blur=1.2)
    for bx, by, br in ((410, 443, 4.2), (472, 452, 5.0), (492, 438, 3.0), (438, 456, 3.4), (458, 436, 2.6)):
        paint(layer, ellipse_mask(bx, by, br, br * 0.8), (255, 240, 174, 130))
        stroke_ellipse(layer, bx, by, br, br * 0.8, (160, 96, 26, 150), 1.6)
    blobs = [(430, 408, 42, 29), (472, 402, 36, 25), (406, 422, 36, 24), (496, 418, 34, 24), (450, 426, 48, 26), (388, 436, 26, 18), (512, 438, 24, 17), (424, 442, 30, 17), (472, 444, 30, 17), (448, 452, 26, 13)]
    for bx, by, brx, bry in blobs:
        paint(layer, ellipse_mask(bx + 2, by + 4, brx, bry), (70, 40, 14, 110), blur=4)
        paint(layer, ellipse_mask(bx, by, brx, bry), radial([(0, (255, 252, 236)), (0.45, (252, 240, 206)), (0.8, (238, 214, 162)), (1, (206, 168, 106))], bx - brx * 0.3, by - bry * 0.42, brx * 1.5, bry * 1.6))
        stroke_ellipse(layer, bx, by, brx, bry, (112, 74, 32), 4.6)
    for bx, by, br in ((408, 420, 6.5), (432, 400, 5.0), (466, 390, 6.0), (488, 414, 5.0), (450, 416, 4.0), (390, 432, 4.2), (510, 430, 3.6), (430, 438, 3.4), (470, 434, 4.2)):
        paint(layer, ellipse_mask(bx, by, br, br), radial([(0, (255, 254, 242)), (0.65, (248, 236, 204)), (1, (214, 182, 128))], bx - br * 0.3, by - br * 0.35, br * 1.7, br * 1.7))
        stroke_ellipse(layer, bx, by, br, br, (124, 84, 36), 2.6)
        paint(layer, ellipse_mask(bx - br * 0.32, by - br * 0.35, br * 0.32, br * 0.26), (255, 255, 248, 235))
    for (dx0, dy0, dx1, dy1, w0) in ((392, 452, 390, 500, 19), (420, 456, 418, 492, 15), (480, 452, 482, 486, 14), (506, 446, 508, 472, 12)):
        cx_ = (dx0 + dx1) / 2
        drip = catmull_rom([(dx0, dy0), (cx_ + 2, (dy0 + dy1) / 2), (dx1, dy1)], False, 10)
        paint(layer, line_mask(drip, w0 + 7.0), (112, 74, 32, 255))
        paint(layer, line_mask(drip, w0), linear([(0, (255, 250, 230)), (0.6, (248, 234, 198)), (1, (226, 194, 138))], (dx0, dy0), (dx1, dy1)))
        paint(layer, ellipse_mask(dx1, dy1 + 2, w0 * 0.52, w0 * 0.46), linear([(0, (255, 248, 224)), (1, (226, 194, 138))], (dx1 - 6, dy1 - 4), (dx1 + 6, dy1 + 8)))
        stroke_ellipse(layer, dx1, dy1 + 2, w0 * 0.52, w0 * 0.46, (112, 74, 32), 3.2)
        paint(layer, line_mask([(dx0 - w0 * 0.22, dy0 + 8), (dx1 - w0 * 0.18, dy1 - 8)], max(2.0, w0 * 0.18)), (255, 254, 244, 190), blur=1.0)
    # floating bubbles
    for bx, by, br in ((382, 384, 7.0), (506, 368, 5.0), (530, 390, 4.0), (360, 410, 4.6)):
        paint(layer, ellipse_mask(bx, by, br, br), (255, 250, 226, 60))
        stroke_ellipse(layer, bx, by, br, br, (255, 236, 180, 170), 2.6)
        paint(layer, ellipse_mask(bx - br * 0.3, by - br * 0.32, br * 0.3, br * 0.24), (255, 255, 246, 235))
    # ---- honeycomb, honey puddle, dipper, bees ----
    paint(layer, ellipse_mask(316, 608, 66, 15), (10, 6, 8, 175), blur=7)
    puddle = ellipse_poly(316, 608, 64, 14, angle=-3)
    paint(layer, poly_mask(puddle), radial([(0, (255, 228, 130)), (0.55, (236, 174, 56)), (1, (160, 96, 24))], 300, 600, 74, 26))
    stroke_poly(layer, puddle, (70, 40, 12), 4.0)
    paint(layer, ellipse_mask(296, 602, 22, 3.6, angle=-8), (255, 250, 214, 195), blur=1.2)
    draw_honeycomb(layer, 286, 558, seed=seed)
    # honey drip from the comb onto the tray
    for dxs, dys, w0 in (((300, 592), (303, 612), 13), ((342, 586), (345, 604), 10)):
        drip = catmull_rom([dxs, ((dxs[0] + dys[0]) / 2 + 1, (dxs[1] + dys[1]) / 2), dys], False, 8)
        paint(layer, line_mask(drip, w0 + 6.0), (70, 40, 12, 255))
        paint(layer, line_mask(drip, w0), linear([(0, (255, 222, 112)), (0.6, (238, 174, 56)), (1, (184, 112, 28))], dxs, dys))
        paint(layer, line_mask([(x - 1.5, y) for x, y in drip], 2.2), (255, 250, 214, 200), blur=0.6)
        paint(layer, ellipse_mask(dys[0], dys[1] + 1, w0 * 0.5, w0 * 0.42), radial([(0, (255, 232, 134)), (0.6, (238, 174, 56)), (1, (166, 98, 24))], dys[0] - 3, dys[1] - 3, 14, 10))
        stroke_ellipse(layer, dys[0], dys[1] + 1, w0 * 0.5, w0 * 0.42, (70, 40, 12), 2.8)
    draw_honey_dipper(layer, seed=seed)
    draw_bee(layer, 352, 388, 1.05, angle=-24)
    draw_bee(layer, 372, 486, 0.86, angle=18)
    for sx, sy, sr in ((548, 388, 8.0), (588, 422, 5.0), (342, 438, 5.6), (600, 592, 6.0), (504, 368, 5.0)):
        draw_sparkle(layer, sx, sy, sr)


# --- Silk -------------------------------------------------------------------
def draw_silk_stack(card, seed=0):
    # folded plum silk stack at back-left, behind the roll
    paint(card, ellipse_mask(256, 570, 104, 22), (8, 4, 6, 180), blur=9)
    bottom = catmull_rom([(168, 548), (186, 518), (250, 504), (324, 514), (348, 546), (332, 574), (258, 584), (190, 576)], True, 10)
    bm = poly_mask(bottom)
    paint(card, bm, linear([(0, (178, 76, 118)), (0.42, (134, 46, 86)), (0.78, (92, 26, 62)), (1, (54, 14, 38))], (180, 508), (336, 582)))
    paint(card, bm, radial([(0, (255, 190, 210, 125)), (0.45, (255, 160, 190, 40)), (1, (255, 150, 180, 0))], 220, 530, 78, 44))
    paint(card, bm, radial([(0, (40, 8, 26, 0)), (0.6, (40, 8, 26, 0)), (1, (36, 6, 22, 130))], 300, 566, 84, 44))
    stroke_poly(card, bottom, INK, 5.2)
    # gold edge trim on the lower fold
    trim = catmull_rom([(182, 556), (240, 570), (310, 564), (340, 548)], False, 10)
    paint(card, ImageChops.multiply(line_mask(trim, 5.6), bm), gold_fill(180, 540, 340, 580))
    paint(card, ImageChops.multiply(line_mask([(x, y + 2.2) for x, y in trim], 1.8), bm), (94, 52, 16, 170))
    top = catmull_rom([(176, 522), (200, 490), (262, 478), (330, 490), (352, 516), (336, 542), (270, 554), (202, 548)], True, 10)
    tm = poly_mask(top)
    paint(card, tm, linear([(0, (206, 104, 148)), (0.38, (164, 66, 110)), (0.74, (112, 36, 78)), (1, (66, 16, 48))], (182, 480), (344, 552)))
    paint(card, tm, radial([(0, (255, 210, 226, 150)), (0.45, (255, 180, 204, 46)), (1, (255, 170, 196, 0))], 232, 500, 84, 44))
    paint(card, tm, radial([(0, (44, 8, 28, 0)), (0.6, (44, 8, 28, 0)), (1, (40, 8, 26, 120))], 308, 544, 84, 44))
    # folds across the top fold
    for fpts, fw, fa in (([(204, 502), (244, 520), (292, 516), (326, 500)], 7.0, 110), ([(214, 534), (256, 544), (300, 538), (334, 522)], 5.4, 80)):
        cs = catmull_rom(fpts, False, 10)
        paint(card, ImageChops.multiply(line_mask(cs, fw), tm), (255, 196, 220, fa), blur=2.6)
        paint(card, ImageChops.multiply(line_mask([(x, y + 4) for x, y in cs], fw * 0.7), tm), (56, 12, 36, 110), blur=2.4)
    trim2 = catmull_rom([(190, 532), (256, 548), (326, 530), (346, 514)], False, 10)
    paint(card, ImageChops.multiply(line_mask(trim2, 5.4), tm), gold_fill(190, 510, 350, 550))
    paint(card, ImageChops.multiply(line_mask([(x, y + 2.2) for x, y in trim2], 1.8), tm), (94, 52, 16, 170))
    stroke_poly(card, top, INK, 5.4)
    # tiny gold tassel fringe at the left end
    for k in range(6):
        fy = 522 + k * 8
        paint(card, line_mask([(176, fy), (162 - (k % 2) * 4, fy + 6 + k * 1.6)], 3.4), (86, 48, 14, 235))
        paint(card, line_mask([(176, fy), (162 - (k % 2) * 4, fy + 6 + k * 1.6)], 1.8), (248, 214, 118, 245))


def draw_silk_roll(card, c0, a, p, half_h, length, seed=0):
    """Rolled bolt of teal silk; c0 = cap centre, a = axis unit vector, p = perpendicular."""
    c1 = (c0[0] + a[0] * length, c0[1] + a[1] * length)

    def pt(t, v=0.0):
        return (c0[0] + a[0] * t + p[0] * v, c0[1] + a[1] * t + p[1] * v)

    P0 = pt(0, half_h)
    P1 = pt(length, half_h)
    P2 = pt(length, -half_h)
    P3 = pt(0, -half_h)
    body = poly_mask([P0, P1, P2, P3])
    # contact shadow
    paint(card, ellipse_mask(c0[0] + 70, c0[1] + 66, 150, 30), (8, 4, 6, 175), blur=11)
    paint(card, body, linear([(0, (108, 214, 206)), (0.22, (58, 172, 170)), (0.5, (26, 126, 136)), (0.74, (14, 84, 100)), (1, (7, 48, 64))], pt(0, -half_h), pt(0, half_h)))
    paint(card, body, radial([(0, (255, 240, 210, 120)), (0.35, (255, 230, 190, 40)), (1, (255, 220, 180, 0))], pt(70, -half_h * 0.55)[0], pt(70, -half_h * 0.55)[1], 130, 80))
    paint(card, body, radial([(0, (4, 28, 42, 150)), (0.55, (6, 34, 48, 70)), (1, (8, 40, 54, 0))], pt(150, half_h * 0.62)[0], pt(150, half_h * 0.62)[1], 150, 95))
    # long sheen bands & folds along the roll
    for v, w, col, al, bl in ((-half_h * 0.58, 11.0, (206, 250, 242), 125, 4.0), (-half_h * 0.24, 7.0, (188, 244, 236), 92, 3.0), (half_h * 0.1, 8.0, (8, 52, 68), 120, 3.4), (half_h * 0.5, 13.0, (4, 34, 48), 150, 4.4)):
        ln = catmull_rom([pt(6, v), pt(length * 0.4, v + 3), pt(length * 0.75, v - 2), pt(length - 4, v)], False, 10)
        paint(card, ImageChops.multiply(line_mask(ln, w), body), (col[0], col[1], col[2], al), blur=bl)
    # gold woven bands and diamond motifs
    def band(t0, t1):
        return poly_mask([pt(t0, -half_h * 1.1), pt(t1, -half_h * 1.1), pt(t1, half_h * 1.1), pt(t0, half_h * 1.1)])

    for t0, t1 in ((72, 80), (146, 154)):
        paint(card, ImageChops.multiply(band(t0, t1), body), gold_fill(*pt(t0, -half_h), *pt(t1, half_h)))
        for tt in (t0, t1):
            paint(card, ImageChops.multiply(line_mask([pt(tt, -half_h), pt(tt, half_h)], 2.4), body), (92, 52, 16, 190))
    for tt in (88, 138):
        paint(card, ImageChops.multiply(line_mask([pt(tt, -half_h), pt(tt, half_h)], 2.8), body), gold_fill(*pt(tt, -half_h), *pt(tt, half_h)), opacity=0.92)
    for v in (-50, -25, 0, 25, 50):
        c = pt(113, v)
        d = 8.5
        dia = [pt(113 - d, v), pt(113 - d * 0.35, v - d), pt(113 + d, v), pt(113 - d * 0.35, v + d)]
        paint(card, ImageChops.multiply(poly_mask(dia), body), gold_fill(c[0] - 12, c[1] - 12, c[0] + 12, c[1] + 12))
        paint(card, ImageChops.multiply(line_mask([dp for dp in dia] + [dia[0]], 2.0), body), (88, 50, 16, 180))
    # gold cord with bow and tassels near the front
    band_c = poly_mask([pt(44, -half_h * 1.1), pt(58, -half_h * 1.1), pt(58, half_h * 1.1), pt(44, half_h * 1.1)])
    paint(card, ImageChops.multiply(band_c, body), linear([(0, (255, 236, 156)), (0.35, (238, 194, 86)), (0.62, (176, 120, 36)), (0.84, (240, 202, 100)), (1, (150, 96, 26))], pt(44, -half_h), pt(58, half_h)))
    for tt, w in ((44, 3.2), (58, 3.2), (51, 2.0)):
        paint(card, ImageChops.multiply(line_mask([pt(tt, -half_h), pt(tt, half_h)], w), body), (88, 50, 16, 200))
    knot = pt(51, half_h * 0.86)
    # tassels hanging from the knot
    for dx, dy, ln in ((-6, 26, 44), (14, 20, 38)):
        strand = catmull_rom([knot, (knot[0] + dx * 0.6, knot[1] + dy * 0.8), (knot[0] + dx, knot[1] + dy + ln * 0.5)], False, 8)
        paint(card, line_mask(strand, 13.0), INK)
        paint(card, line_mask(strand, 8.2), linear([(0, (255, 232, 146)), (0.5, (226, 178, 72)), (1, (150, 96, 26))], strand[0], strand[-1]))
        paint(card, line_mask([(x - 1.8, y) for x, y in strand[:-1]], 2.4), (255, 250, 214, 190))
        for k in range(4):
            off = (k - 1.5) * 4.2
            tail = [(strand[-1][0] + off, strand[-1][1]), (strand[-1][0] + off + dx * 0.12, strand[-1][1] + 22)]
            paint(card, line_mask(tail, 3.4), (232, 186, 84, 245))
            paint(card, line_mask(tail, 1.5), (255, 244, 190, 230))
        paint(card, ellipse_mask(strand[-1][0], strand[-1][1] + 3, 6.4, 5.4), gold_fill(strand[-1][0] - 8, strand[-1][1] - 6, strand[-1][0] + 8, strand[-1][1] + 12))
        stroke_ellipse(card, strand[-1][0], strand[-1][1] + 3, 6.4, 5.4, INK, 2.6)
    # bow loops
    for sgn in (-1, 1):
        loop = catmull_rom([
            (knot[0], knot[1] - 3),
            (knot[0] + sgn * 26, knot[1] - 24),
            (knot[0] + sgn * 44, knot[1] - 6),
            (knot[0] + sgn * 30, knot[1] + 12),
            (knot[0] + sgn * 6, knot[1] + 5),
        ], True, 8)
        lm = poly_mask(loop)
        paint(card, lm, linear([(0, (255, 240, 168)), (0.45, (236, 190, 82)), (0.8, (170, 114, 32)), (1, (120, 74, 20))], (knot[0] - 30, knot[1] - 26), (knot[0] + 30, knot[1] + 14)))
        paint(card, ImageChops.multiply(ellipse_mask(knot[0] + sgn * 24, knot[1] - 10, 12, 7, angle=sgn * 30), lm), (255, 252, 214, 160), blur=2.0)
        stroke_poly(card, loop, INK, 4.4)
    paint(card, ellipse_mask(knot[0], knot[1], 11.0, 9.6), radial([(0, (255, 240, 168)), (0.55, (230, 180, 74)), (1, (132, 82, 24))], knot[0] - 4, knot[1] - 4, 18, 16))
    stroke_ellipse(card, knot[0], knot[1], 11.0, 9.6, INK, 4.0)
    # end cap with crimson lining and spiralled fabric
    ang = math.degrees(math.atan2(a[1], a[0]))
    outer = ellipse_poly(c0[0], c0[1], 58, 76, angle=ang)
    paint(card, poly_mask(outer), radial([(0, (198, 78, 92)), (0.55, (138, 40, 58)), (1, (66, 14, 30))], c0[0] - 22, c0[1] - 32, 78, 82))
    stroke_poly(card, outer, INK, 5.6)
    inner = ellipse_poly(c0[0], c0[1], 47, 64, angle=ang)
    paint(card, poly_mask(inner), radial([(0, (76, 190, 188)), (0.5, (28, 130, 140)), (0.82, (12, 78, 96)), (1, (6, 44, 60))], c0[0] - 12, c0[1] - 14, 62, 76))
    stroke_poly(card, inner, INK, 4.2)
    # spiral of the rolled fabric
    spiral = []
    turns = 2.15
    for i in range(120):
        t = i / 119.0
        th = 0.6 + t * turns * 2 * math.pi
        rr = 5.0 + t * 39.0
        spiral.append((c0[0] + a[0] * (0.74 * rr * math.cos(th)) + p[0] * (rr * math.sin(th)), c0[1] + a[1] * (0.74 * rr * math.cos(th)) + p[1] * (rr * math.sin(th))))
    paint(card, line_mask(spiral, 12.0), (6, 40, 54, 255))
    paint(card, line_mask(spiral, 6.6), linear([(0, (208, 250, 240)), (0.45, (104, 208, 204)), (0.8, (40, 150, 158)), (1, (16, 94, 112))], (c0[0] - 50, c0[1] - 60), (c0[0] + 50, c0[1] + 60)))
    paint(card, line_mask([(x - 1.2, y - 1.2) for x, y in spiral[:-6]], 2.0), (248, 255, 244, 170), blur=0.8)
    # gold pin-stripe and dots on the cap
    gold_spiral = []
    for i in range(80):
        t = i / 79.0
        th = 1.1 + t * 1.75 * 2 * math.pi
        rr = 11.0 + t * 33.0
        gold_spiral.append((c0[0] + a[0] * (0.74 * rr * math.cos(th)) + p[0] * (rr * math.sin(th)), c0[1] + a[1] * (0.74 * rr * math.cos(th)) + p[1] * (rr * math.sin(th))))
    paint(card, line_mask(gold_spiral, 2.6), gold_fill(c0[0] - 50, c0[1] - 60, c0[0] + 50, c0[1] + 60), opacity=0.85)
    for k in range(7):
        th = 0.9 + k * 0.82
        rr = 20 + k * 5.2
        gx = c0[0] + a[0] * (0.74 * rr * math.cos(th)) + p[0] * (rr * math.sin(th))
        gy = c0[1] + a[1] * (0.74 * rr * math.cos(th)) + p[1] * (rr * math.sin(th))
        paint(card, ellipse_mask(gx, gy, 3.0, 3.0), gold_fill(gx - 4, gy - 4, gx + 4, gy + 4))
    # cap highlight
    paint(card, ImageChops.multiply(line_mask(arc_pts(c0[0], c0[1], 50, 68, 200, 285), 4.0), poly_mask(outer)), (255, 236, 214, 140), blur=1.8)
    # body outline last
    stroke_poly(card, [P0, P1, P2, P3], INK, 5.8)
    return c1


def draw_silk_drape(card, seed=0):
    # shadow under the cascading cloth
    paint(card, ellipse_mask(604, 634, 112, 22), (8, 4, 6, 180), blur=10)
    # upper fold draping over the far end of the roll
    upper = catmull_rom([(450, 438), (508, 414), (572, 424), (616, 456), (630, 492), (598, 510), (540, 496), (488, 478), (446, 464)], True, 10)
    um = poly_mask(upper)
    paint(card, um, linear([(0, (128, 224, 214)), (0.32, (66, 182, 180)), (0.62, (28, 132, 140)), (0.86, (12, 80, 96)), (1, (6, 48, 64))], (460, 420), (610, 510)))
    paint(card, um, radial([(0, (255, 244, 214, 140)), (0.42, (255, 232, 196, 46)), (1, (255, 224, 184, 0))], 520, 444, 80, 46))
    for fpts, fw, col, al in (([(468, 448), (520, 438), (574, 448), (612, 472)], 9.0, (214, 252, 244), 135), ([(490, 478), (546, 490), (596, 502)], 8.0, (4, 36, 50), 140)):
        cs = catmull_rom(fpts, False, 10)
        paint(card, ImageChops.multiply(line_mask(cs, fw), um), (col[0], col[1], col[2], al), blur=3.0)
    trim = catmull_rom([(470, 468), (512, 484), (566, 498), (604, 500)], False, 10)
    paint(card, ImageChops.multiply(line_mask(trim, 5.0), um), gold_fill(470, 470, 610, 505))
    stroke_poly(card, upper, INK, 5.4)
    # long draping length falling to the tray
    drape_pts = catmull_rom([(548, 498), (606, 492), (656, 520), (684, 566), (690, 606), (682, 632), (660, 644), (616, 626), (584, 602), (554, 566), (534, 528), (518, 504)], True, 12)
    dm = poly_mask(drape_pts)
    paint(card, dm, linear([(0, (136, 228, 218)), (0.24, (64, 180, 178)), (0.5, (24, 124, 136)), (0.76, (10, 76, 94)), (1, (5, 44, 60))], (540, 500), (676, 644)))
    paint(card, dm, radial([(0, (255, 244, 214, 130)), (0.42, (255, 232, 196, 40)), (1, (255, 224, 184, 0))], 590, 520, 76, 52))
    paint(card, dm, radial([(0, (2, 24, 38, 160)), (0.5, (4, 30, 44, 70)), (1, (6, 36, 50, 0))], 668, 626, 86, 60))
    # flowing folds
    for fpts, fw, col, al, bl in (
        ([(548, 508), (588, 512), (624, 534), (650, 568), (664, 604), (662, 630)], 12.0, (220, 252, 246), 128, 3.6),
        ([(544, 532), (580, 544), (606, 574), (624, 606)], 8.0, (4, 36, 50), 140, 3.2),
        ([(590, 508), (630, 522), (662, 554), (680, 596)], 8.0, (210, 250, 242), 95, 3.0),
        ([(558, 566), (584, 590), (614, 616), (648, 634)], 8.0, (4, 34, 48), 120, 3.0),
    ):
        cs = catmull_rom(fpts, False, 12)
        paint(card, ImageChops.multiply(line_mask(cs, fw), dm), (col[0], col[1], col[2], al), blur=bl)
    # gold border stripe and ornaments along the fall
    border = catmull_rom([(566, 508), (608, 508), (642, 528), (664, 560), (676, 596), (676, 618), (662, 634)], False, 12)
    paint(card, ImageChops.multiply(line_mask(border, 5.6), dm), gold_fill(560, 500, 690, 640))
    paint(card, ImageChops.multiply(line_mask([(x, y + 2.4) for x, y in border], 2.0), dm), (88, 50, 16, 190))
    for k, (ox, oy) in enumerate(((596, 506), (636, 530), (660, 566), (670, 600), (664, 624))):
        draw_sparkle(card, ox, oy, 6.2, color=(255, 240, 170, 240), core=(255, 255, 240, 250))
    # gold fringe at the tip
    for k in range(7):
        fx = 646 + k * 6.2
        fy = 640 + (k - 3) * -1.4 + (k * 2.2)
        paint(card, line_mask([(fx, fy), (fx + 5 + k * 0.8, fy + 20 - abs(k - 3) * 1.6)], 3.6), (82, 46, 12, 235))
        paint(card, line_mask([(fx, fy), (fx + 5 + k * 0.8, fy + 20 - abs(k - 3) * 1.6)], 2.0), (252, 220, 124, 245))
    stroke_poly(card, drape_pts, INK, 5.6)
    # a couple of folded-over corner details
    corner = catmull_rom([(600, 504), (640, 514), (666, 542), (676, 570), (664, 578), (640, 552), (606, 528)], True, 10)
    cm = poly_mask(corner)
    paint(card, cm, linear([(0, (170, 236, 226)), (0.5, (72, 186, 182)), (1, (22, 116, 128))], (600, 500), (676, 580)))
    stroke_poly(card, corner, INK, 4.8)


def draw_gold_spool(card, x, y, s=1.0):
    paint(card, ellipse_mask(x + 5 * s, y + 14 * s, 36 * s, 11 * s), (8, 4, 6, 175), blur=6)
    # thread body
    body = rrect_mask(x - 24 * s, y - 12 * s, x + 24 * s, y + 12 * s, 4 * s)
    paint(card, body, linear([(0, (255, 238, 164)), (0.3, (242, 200, 92)), (0.62, (196, 140, 48)), (0.84, (136, 86, 26)), (1, (220, 172, 72))], (x - 24 * s, y - 12 * s), (x + 24 * s, y + 12 * s)))
    for k in range(7):
        yy = y - 10 * s + k * 3.4 * s
        pts = arc_pts(x, yy, 23 * s, 4.6 * s, 0, 180)
        paint(card, ImageChops.multiply(line_mask(pts, 2.2 * s), body), (128, 78, 22, 150), blur=0.5)
        paint(card, ImageChops.multiply(line_mask([(px, py - 1.4 * s) for px, py in arc_pts(x, yy, 22 * s, 4.2 * s, 15, 120)], 1.4 * s), body), (255, 248, 208, 160), blur=0.4)
    stroke_poly(card, [(x - 24 * s, y - 12 * s), (x + 24 * s, y - 12 * s), (x + 24 * s, y + 12 * s), (x - 24 * s, y + 12 * s)], INK, 4.4)
    # wooden end discs
    for yy in (y - 13 * s, y + 12 * s):
        ep = ellipse_poly(x, yy, 30 * s, 10 * s)
        paint(card, poly_mask(ep), linear([(0, (226, 170, 100)), (0.5, (180, 122, 60)), (1, (108, 64, 28))], (x - 30 * s, yy - 10 * s), (x + 30 * s, yy + 10 * s)))
        paint(card, ellipse_mask(x, yy, 8.5 * s, 3.4 * s), (70, 40, 18, 255))
        stroke_ellipse(card, x, yy, 8.5 * s, 3.4 * s, INK, 2.4)
        stroke_poly(card, ep, INK, 4.6)
    # loose thread and needle
    thread = catmull_rom([(x + 12 * s, y - 14 * s), (x + 30 * s, y - 26 * s), (x + 48 * s, y - 32 * s), (x + 62 * s, y - 40 * s)], False, 10)
    paint(card, line_mask(thread, 4.4 * s), (88, 50, 14, 235))
    paint(card, line_mask(thread, 2.4 * s), (252, 220, 124, 255))
    needle = [(x + 54 * s, y - 30 * s), (x + 96 * s, y - 58 * s)]
    paint(card, line_mask(needle, 6.4 * s), INK)
    paint(card, line_mask(needle, 3.4 * s), linear([(0, (238, 242, 246)), (0.5, (170, 178, 188)), (1, (92, 100, 110))], needle[0], needle[1]))
    paint(card, line_mask([(x + 58 * s, y - 34 * s), (x + 90 * s, y - 55 * s)], 1.3 * s), (255, 255, 250, 200))
    paint(card, ellipse_mask(x + 92 * s, y - 56 * s, 2.4 * s, 1.4 * s, angle=-33), (50, 54, 60, 255))


def illustrate_silk(layer, good, seed):
    backdrop_contraband(layer, seed)
    draw_contraband_tray(layer, 400, 590, 200, 36, 20)
    draw_silk_stack(layer, seed)
    a = (0.867, -0.498)
    p = (0.498, 0.867)
    c0 = (292, 522)
    draw_silk_roll(layer, c0, a, p, 74.0, 224.0, seed=seed)
    draw_silk_drape(layer, seed=seed)
    draw_gold_spool(layer, 238, 592, 0.92)
    for sx, sy, sr in ((470, 350, 6.0), (612, 470, 6.5), (534, 432, 5.0), (312, 432, 5.4), (692, 566, 5.0)):
        draw_sparkle(layer, sx, sy, sr)


# --- Crossbow ---------------------------------------------------------------
def draw_small_coin(card, x, y, r, seed=0):
    paint(card, ellipse_mask(x + 2, y + 3, r, r * 0.92), (8, 4, 6, 165), blur=4)
    ep = ellipse_poly(x, y, r, r * 0.9, angle=-18)
    paint(card, poly_mask(ep), radial([(0, (255, 240, 164)), (0.5, (242, 202, 94)), (0.84, (192, 136, 46)), (1, (126, 82, 24))], x - r * 0.35, y - r * 0.4, r * 1.9, r * 1.8))
    stroke_poly(card, ep, INK, 3.6)
    paint(card, line_mask(ellipse_poly(x, y, r * 0.72, r * 0.64, angle=-18), 2.4, closed=True), (134, 84, 26, 160))
    draw_sparkle(card, x, y, r * 0.34, color=(148, 90, 26, 190), core=(255, 246, 200, 230))


def draw_crossbow_bolt(card, nock, tip, scale=1.0, shadow=True):
    nx, ny = nock
    tx, ty = tip
    dx, dy = tx - nx, ty - ny
    L = math.hypot(dx, dy) or 1.0
    ux, uy = dx / L, dy / L
    px, py = -uy, ux

    def pt(t, v=0.0):
        return (nx + ux * t * scale + px * v * scale, ny + uy * t * scale + py * v * scale)

    shaft_end = pt(L / scale - 40.0)
    center = catmull_rom([nock, pt(L / scale * 0.5), shaft_end], False, 12)
    if shadow:
        paint(card, line_mask([(x + 4, y + 8) for x, y in center], 16 * scale), (8, 4, 6, 150), blur=5)
    poly, _ = ribbon_poly([nock, shaft_end], 11.5 * scale)
    paint(card, poly_mask(poly), linear([(0, (240, 202, 140)), (0.42, (202, 150, 82)), (0.82, (140, 88, 42)), (1, (96, 56, 26))], nock, tip))
    stroke_poly(card, poly, INK, 4.2 * scale)
    paint(card, line_mask([(x - px * 2.4 * scale, y - py * 2.4 * scale) for x, y in center[:-2]], 2.0 * scale), (255, 240, 198, 175), blur=0.6)
    # crimson fletching
    for side in (-1, 1):
        pts = [
            pt(7, 0),
            pt(16, side * 21),
            pt(42, side * 22),
            pt(58, side * 10),
            pt(54, 0),
        ]
        fc = catmull_rom(pts, True, 8)
        fm = poly_mask(fc)
        paint(card, fm, linear([(0, (246, 116, 88)), (0.4, (196, 54, 52)), (0.78, (124, 26, 34)), (1, (74, 12, 20))], pt(10, side * 20), pt(56, side * 6)))
        for k in range(4):
            t = 14 + k * 10
            paint(card, ImageChops.multiply(line_mask([pt(t, 0), pt(t + 12, side * 18)], 2.4 * scale), fm), (255, 196, 160, 95), blur=0.7)
            paint(card, ImageChops.multiply(line_mask([pt(t + 1, side * 4), pt(t + 13, side * 20)], 1.6 * scale), fm), (86, 18, 24, 110), blur=0.6)
        stroke_poly(card, fc, INK, 3.8 * scale)
    # nock and gold binding
    bind = [pt(0, 0), pt(11, 0)]
    paint(card, line_mask(bind, 13.5 * scale), INK)
    paint(card, line_mask(bind, 8.4 * scale), gold_fill(nx - 8, ny - 8, nx + 12, ny + 12))
    paint(card, line_mask([pt(2, -1.6), pt(9, -1.6)], 2.2 * scale), (255, 244, 190, 190))
    # steel head, drawn around the tip (forward of the shaft)
    def hp(t, v=0.0):
        return (tx - ux * t * scale + px * v * scale, ty - uy * t * scale + py * v * scale)

    tip_pts = [hp(0, 0), hp(32, -12.5), hp(49, 0), hp(32, 12.5)]
    hm = poly_mask(tip_pts)
    paint(card, hm, linear([(0, (252, 253, 255)), (0.3, (204, 214, 224)), (0.6, (130, 140, 152)), (0.82, (70, 80, 92)), (1, (162, 172, 182))], hp(40, -9), hp(12, 10)))
    paint(card, ImageChops.multiply(line_mask([hp(8, -3.6), hp(34, -4.0)], 2.8 * scale), hm), (255, 255, 252, 215), blur=0.8)
    paint(card, ImageChops.multiply(line_mask([hp(12, 5.2), hp(34, 3.6)], 3.2 * scale), hm), (40, 48, 58, 150), blur=1.0)
    paint(card, ImageChops.multiply(line_mask([hp(40, 0), hp(29, 0)], 6.0 * scale), hm), (84, 56, 26, 160), blur=1.2)
    stroke_poly(card, tip_pts, INK, 4.2 * scale)


def draw_crimson_cloth(card, seed=0):
    ctrl = [(176, 586), (212, 560), (306, 550), (410, 548), (512, 552), (590, 564), (620, 588), (608, 610), (534, 622), (430, 628), (328, 626), (232, 616), (190, 602)]
    pts = catmull_rom(ctrl, True, 12)
    paint(card, ellipse_mask(404, 606, 212, 30), (8, 4, 6, 180), blur=10)
    m = poly_mask(pts)
    paint(card, m, linear([(0, (208, 78, 86)), (0.32, (166, 50, 62)), (0.68, (118, 30, 44)), (1, (76, 15, 27))], (240, 550), (560, 626)))
    paint(card, m, radial([(0, (255, 208, 180, 150)), (0.45, (255, 174, 144, 54)), (1, (255, 150, 120, 0))], 320, 566, 130, 52))
    paint(card, m, radial([(0, (30, 6, 10, 0)), (0.65, (30, 6, 10, 0)), (1, (26, 4, 8, 140))], 500, 610, 160, 60))
    for fpts, fw, col, al in (
        ([(230, 580), (290, 596), (360, 602), (440, 600)], 8.0, (255, 174, 150), 80),
        ([(300, 562), (380, 568), (460, 572), (540, 578)], 7.0, (50, 8, 16), 110),
        ([(252, 604), (330, 614), (420, 618), (500, 614)], 7.0, (255, 164, 140), 70),
        ([(470, 584), (530, 596), (580, 600)], 6.0, (50, 8, 16), 100),
    ):
        cs = catmull_rom(fpts, False, 10)
        paint(card, ImageChops.multiply(line_mask(cs, fw), m), (col[0], col[1], col[2], al), blur=2.8)
    for trim_pts in (
        [(214, 578), (280, 562), (370, 556), (460, 557), (540, 563), (592, 577)],
        [(214, 596), (280, 608), (370, 614), (460, 616), (540, 612), (594, 600)],
    ):
        trim = catmull_rom(trim_pts, False, 10)
        paint(card, ImageChops.multiply(line_mask(trim, 3.0), m), gold_fill(214, 560, 600, 620), opacity=0.9)
        paint(card, ImageChops.multiply(line_mask([(x, y + 2.2) for x, y in trim], 1.4), m), (80, 42, 12, 150))
    stroke_poly(card, pts, (66, 20, 26), 5.0)


def draw_crossbow(card, seed=0):
    # helper basis along the stock
    butt = (236, 566)
    front = (620, 456)
    ax = (front[0] - butt[0], front[1] - butt[1])
    aL = math.hypot(*ax)
    a = (ax[0] / aL, ax[1] / aL)
    p = (-a[1], a[0])  # points down-right

    def sp(t, v=0.0):
        return (butt[0] + ax[0] * t + p[0] * v, butt[1] + ax[1] * t + p[1] * v)

    # ---- stock ----
    ctrl = [sp(0.0), sp(0.28, -2), sp(0.58, -1), sp(0.82, 1), sp(1.0)]
    widths = [62, 56, 47, 38, 28]
    stock_poly, stock_center = ribbon_poly(ctrl, widths, steps=10)
    sm = poly_mask(stock_poly)
    paint(card, ellipse_mask(388, 592, 182, 17), (8, 4, 6, 140), blur=9)
    paint(card, sm, linear([(0, (244, 184, 112)), (0.26, (214, 144, 74)), (0.55, (168, 100, 46)), (0.8, (112, 60, 26)), (1, (68, 34, 14))], sp(0.3, -34), sp(0.55, 34)))
    paint(card, sm, radial([(0, (255, 224, 160, 170)), (0.42, (255, 200, 128, 56)), (1, (255, 190, 116, 0))], sp(0.18, -22)[0], sp(0.18, -22)[1], 130, 46))
    paint(card, sm, radial([(0, (44, 18, 6, 165)), (0.52, (52, 22, 8, 76)), (1, (58, 26, 10, 0))], sp(0.86, 22)[0], sp(0.86, 22)[1], 120, 58))
    # wood grain along the stock
    for v, w, col, al, bl in ((-20, 2.6, (110, 58, 22), 120, 1.0), (-9, 2.2, (104, 54, 20), 100, 0.9), (7, 2.4, (94, 48, 18), 110, 1.0), (18, 2.8, (86, 44, 18), 110, 1.0)):
        ln = catmull_rom([sp(0.06, v), sp(0.34, v + 3), sp(0.64, v - 2), sp(0.94, v + 1)], False, 12)
        paint(card, ImageChops.multiply(line_mask(ln, w), sm), (col[0], col[1], col[2], al), blur=bl)
    paint(card, ImageChops.multiply(line_mask(catmull_rom([sp(0.08, -25), sp(0.38, -22), sp(0.7, -17), sp(0.95, -12)], False, 12), 5.0), sm), (255, 236, 190, 135), blur=2.2)
    # bolt channel grooves along the top of the stock
    for v, w, al in ((-7.5, 3.4, 135), (7.5, 3.2, 125)):
        ln = catmull_rom([sp(0.32, v), sp(0.58, v), sp(0.88, v * 0.68)], False, 12)
        paint(card, ImageChops.multiply(line_mask(ln, w), sm), (60, 30, 11, al), blur=0.9)
        paint(card, ImageChops.multiply(line_mask([(x, y + 2.6) for x, y in ln], 1.8), sm), (255, 234, 188, 100), blur=0.7)
    # brass butt cap
    cap_poly = [sp(-0.015, -35), sp(0.055, -34), sp(0.055, 34), sp(-0.015, 35)]
    cm = poly_mask(cap_poly)
    for i, (t0, t1) in enumerate(((-0.005, 0.03), (0.036, 0.066))):
        ep = [sp(t0, -35), sp(t1, -35), sp(t1, 35), sp(t0, 35)]
        paint(card, poly_mask(ep), gold_fill(*sp(t0, -35), *sp(t1, 35)))
        stroke_poly(card, ep, INK, 4.4)
    paint(card, ImageChops.multiply(line_mask([sp(0.012, -28), sp(0.012, 28)], 3.0), sm), (255, 246, 200, 150), blur=1.0)
    # gold inlay strip on the top of the stock
    inlay = catmull_rom([sp(0.1, -20), sp(0.34, -18), sp(0.58, -14), sp(0.72, -11)], False, 12)
    paint(card, ImageChops.multiply(line_mask(inlay, 5.0), sm), gold_fill(*sp(0.1, -22), *sp(0.72, -10)))
    paint(card, ImageChops.multiply(line_mask([(x, y + 2.2) for x, y in inlay], 2.0), sm), (86, 48, 14, 190))
    for t in (0.18, 0.3, 0.42, 0.54, 0.66):
        c = sp(t, -16 if t < 0.5 else -13)
        d = 6.6
        dia = [(c[0] - a[0] * d, c[1] - a[1] * d), (c[0] + p[0] * d, c[1] + p[1] * d), (c[0] + a[0] * d, c[1] + a[1] * d), (c[0] - p[0] * d, c[1] - p[1] * d)]
        paint(card, ImageChops.multiply(poly_mask(dia), sm), (96, 54, 16, 220))
    stroke_poly(card, stock_poly, INK, 5.8)

    # ---- trigger lever under the stock ----
    lever, _ = ribbon_poly([(462, 536), (478, 552), (503, 565)], [11, 9, 6.5], steps=8)
    lm = poly_mask(lever)
    paint(card, lm, linear([(0, (236, 240, 244)), (0.4, (158, 168, 180)), (0.75, (76, 84, 96)), (1, (40, 46, 54))], (462, 534), (504, 566)))
    paint(card, ImageChops.multiply(line_mask([(470, 539), (486, 552), (500, 560)], 2.4), lm), (255, 255, 250, 190), blur=0.8)
    stroke_poly(card, lever, INK, 4.2)

    # ---- prod (steel bow) ----
    bow_c = (506, 452)
    r_out, r_in = 132.0, 106.0
    a0, a1 = -73.0, 73.0
    outer = arc_pts(bow_c[0], bow_c[1], r_out, r_out, a0, a1, 48)
    inner = arc_pts(bow_c[0], bow_c[1], r_in, r_in, a0, a1, 48)
    prod_poly = outer + inner[::-1]
    pm = poly_mask(prod_poly)
    paint(card, pm, linear([(0, (250, 252, 254)), (0.16, (206, 214, 224)), (0.38, (140, 150, 162)), (0.58, (74, 84, 96)), (0.78, (124, 134, 146)), (1, (54, 62, 74))], (470, 318), (610, 590)))
    paint(card, pm, radial([(0, (255, 255, 250, 150)), (0.42, (255, 250, 224, 40)), (1, (255, 246, 210, 0))], 560, 360, 76, 110, ))
    paint(card, ImageChops.multiply(line_mask(arc_pts(bow_c[0], bow_c[1], r_out - 5.0, r_out - 5.0, a0 + 4, a1 - 4, 40), 4.6), pm), (255, 255, 250, 195), blur=1.4)
    paint(card, ImageChops.multiply(line_mask(arc_pts(bow_c[0], bow_c[1], r_in + 6.0, r_in + 6.0, a0 + 5, a1 - 5, 40), 5.0), pm), (26, 32, 40, 150), blur=1.8)
    stroke_poly(card, prod_poly, INK, 5.8)
    # recurve tip caps with string nocks
    tips = [(bow_c[0] + r_out * math.cos(math.radians(a0)), bow_c[1] + r_out * math.sin(math.radians(a0))),
            (bow_c[0] + r_out * math.cos(math.radians(a1)), bow_c[1] + r_out * math.sin(math.radians(a1)))]
    nocks = []
    for (tx, ty), ang in ((tips[0], -73 + 90), (tips[1], 73 + 90)):
        cap = ellipse_poly(tx, ty, 11.0, 18.0, angle=ang)
        paint(card, poly_mask(cap), gold_fill(tx - 14, ty - 16, tx + 14, ty + 16))
        paint(card, ImageChops.multiply(ellipse_mask(tx - 3, ty - 5, 4.6, 7.0, angle=ang), poly_mask(cap)), (255, 246, 200, 160), blur=1.4)
        stroke_poly(card, cap, INK, 4.4)
        nx_ = bow_c[0] + (r_in - 4) * math.cos(math.radians(a0 if ang < 0 else a1))
        ny_ = bow_c[1] + (r_in - 4) * math.sin(math.radians(a0 if ang < 0 else a1))
        nocks.append((bow_c[0] + (r_in + 2) * math.cos(math.radians(a0 if ang < 0 else a1)), bow_c[1] + (r_in + 2) * math.sin(math.radians(a0 if ang < 0 else a1))))
    # leather + brass binding where the prod meets the stock
    bind_c = (630, 454)
    ep_b = ellipse_poly(bind_c[0], bind_c[1], 20.0, 31.0, angle=-17.0)
    bm_b = poly_mask(ep_b)
    paint(card, bm_b, linear([(0, (184, 126, 70)), (0.34, (130, 80, 42)), (0.68, (84, 48, 24)), (1, (46, 24, 12))], (bind_c[0] - 20, bind_c[1] - 32), (bind_c[0] + 20, bind_c[1] + 32)))
    paint(card, ImageChops.multiply(ellipse_mask(bind_c[0] - 6, bind_c[1] - 8, 6, 15, angle=-17), bm_b), (255, 222, 164, 130), blur=2.4)
    stroke_poly(card, ep_b, INK, 5.0)
    for off in (-9.0, 9.0):
        cxb, cyb = bind_c[0] + a[0] * off, bind_c[1] + a[1] * off
        strap = [
            (cxb - p[0] * 27 - a[0] * 3.6, cyb - p[1] * 27 - a[1] * 3.6),
            (cxb + p[0] * 27 - a[0] * 3.6, cyb + p[1] * 27 - a[1] * 3.6),
            (cxb + p[0] * 27 + a[0] * 3.6, cyb + p[1] * 27 + a[1] * 3.6),
            (cxb - p[0] * 27 + a[0] * 3.6, cyb - p[1] * 27 + a[1] * 3.6),
        ]
        paint(card, ImageChops.multiply(poly_mask(strap), bm_b), gold_fill(cxb - 26, cyb - 28, cxb + 26, cyb + 28))
        paint(card, ImageChops.multiply(line_mask([strap[0], strap[1]], 2.2), bm_b), (84, 46, 12, 200))
        paint(card, ImageChops.multiply(line_mask([strap[3], strap[2]], 2.2), bm_b), (84, 46, 12, 200))
    for bx_, by_ in ((bind_c[0] - 2, bind_c[1] - 20), (bind_c[0] + 3, bind_c[1] + 20)):
        paint(card, ellipse_mask(bx_, by_, 4.4, 4.4), radial([(0, (255, 240, 168)), (0.6, (216, 168, 70)), (1, (108, 66, 22))], bx_ - 2, by_ - 2, 8, 8))
        stroke_ellipse(card, bx_, by_, 4.4, 4.4, INK, 2.0)

    # ---- string (drawn back to the nut) ----
    lock = (438, 518)
    for nk, bend in ((nocks[0], (494, 404)), (nocks[1], (500, 520))):
        str_pts = catmull_rom([nk, bend, (lock[0] + 4, lock[1] - 2)], False, 16)
        paint(card, line_mask(str_pts, 9.4), INK)
        paint(card, line_mask(str_pts, 5.2), linear([(0, (255, 246, 214)), (0.5, (230, 210, 160)), (1, (170, 142, 92))], nk, lock))
        paint(card, line_mask([(x - 0.8, y - 1.2) for x, y in str_pts], 1.6), (255, 254, 236, 190), blur=0.5)
        # serving wraps near the tips
        for t in range(3):
            i = 2 + t * 3
            px_, py_ = str_pts[i]
            paint(card, ellipse_mask(px_, py_, 6.4 - t * 0.8, 6.4 - t * 0.8), (84, 50, 22, 255))
            paint(card, ellipse_mask(px_ - 0.8, py_ - 0.8, 4.2 - t * 0.5, 4.2 - t * 0.5), (246, 230, 186, 255))

    # ---- lock plate & nut ----
    plate_o = ellipse_poly(lock[0], lock[1], 34, 25, angle=-17.0)
    paint(card, poly_mask(plate_o), gold_fill(lock[0] - 34, lock[1] - 25, lock[0] + 34, lock[1] + 25))
    stroke_poly(card, plate_o, INK, 4.6)
    plate_i = ellipse_poly(lock[0], lock[1], 27, 18.5, angle=-17.0)
    paint(card, poly_mask(plate_i), radial([(0, (182, 190, 198)), (0.45, (108, 116, 128)), (0.8, (58, 64, 74)), (1, (34, 38, 44))], lock[0] - 8, lock[1] - 8, 42, 32))
    stroke_poly(card, plate_i, INK, 3.2)
    paint(card, ellipse_mask(lock[0], lock[1], 12.0, 12.0), radial([(0, (255, 240, 170)), (0.55, (216, 170, 74)), (1, (110, 68, 22))], lock[0] - 4, lock[1] - 4, 20, 20))
    stroke_ellipse(card, lock[0], lock[1], 12.0, 12.0, INK, 3.4)
    paint(card, line_mask([(lock[0] - 6.5, lock[1] - 3.5), (lock[0] + 6.5, lock[1] + 3.5)], 4.0), (54, 32, 14, 255))
    for dx_, dy_ in ((-22, -8), (22, 8)):
        paint(card, ellipse_mask(lock[0] + dx_, lock[1] + dy_, 3.6, 3.6), (255, 238, 170, 235))
        stroke_ellipse(card, lock[0] + dx_, lock[1] + dy_, 3.6, 3.6, INK, 1.8)

    # ---- loaded bolt ----
    draw_crossbow_bolt(card, (448, 514), (692, 440), scale=1.0, shadow=True)


def illustrate_crossbow(layer, good, seed):
    backdrop_contraband(layer, seed)
    draw_contraband_tray(layer, 400, 590, 200, 36, 20)
    draw_crimson_cloth(layer, seed)
    # spare bolt lying in front on the cloth
    draw_crossbow_bolt(layer, (230, 622), (426, 580), scale=0.9, shadow=True)
    # main crossbow
    draw_crossbow(layer, seed)
    # loose coins
    draw_small_coin(layer, 564, 606, 15.5, seed=1)
    draw_small_coin(layer, 590, 592, 14.0, seed=2)
    draw_small_coin(layer, 538, 618, 12.5, seed=3)
    for sx, sy, sr in ((592, 346, 7.0), (664, 420, 6.0), (486, 330, 5.2), (620, 624, 5.0), (306, 590, 5.0)):
        draw_sparkle(layer, sx, sy, sr)


# ===========================================================================
# ROYAL GOODS (original royal/contraband variant of the deck)
# ===========================================================================
# Royal Goods keep the "Illuminated Merchant's Ledger" frame but swap in a
# deep wine/purple + gold royal band, a crown + sheriff-star banner, a royal
# nameplate showing "计为 N 个XX / COUNTS AS N ...", a crimson velvet cushion,
# a royal treasury backdrop and a crown + sheriff-star ribbon.

ROYAL_PAL = dict(
    band_top=(132, 52, 96),
    band_mid=(92, 30, 70),
    band_bot=(52, 14, 42),
    ban_top=(146, 52, 98),
    ban_mid=(100, 30, 74),
    ban_bot=(58, 14, 46),
    tail_top=(116, 42, 84),
    tail_mid=(86, 26, 64),
    tail_bot=(50, 12, 38),
    deep=(38, 8, 28),
    accent=(98, 30, 72),
    label_en=(96, 28, 70),
    gem=(250, 210, 118),
)


def _mix(c1, c2, t):
    return tuple(int(round(c1[i] * (1.0 - t) + c2[i] * t)) for i in range(3))


# ---------------------------------------------------------------------------
# Royal emblems: gold crown + sheriff star
# ---------------------------------------------------------------------------
def draw_crown(card, cx, cy, s=1.0, tilt=0.0, cap=(172, 36, 58), shadow=True, ink=INK):
    """Original generic heraldic gold crown. Origin near the band centre."""
    def T(pts):
        return [(cx + px, cy + py) for px, py in rotate_pts([(x * s, y * s) for x, y in pts], tilt)]

    gf = gold_fill(cx - 44 * s, cy - 44 * s, cx + 44 * s, cy + 36 * s)
    sil = T([(-31, 12), (-38, -16), (-23, -5), (-17, -28), (-6, -8), (0, -38), (6, -8), (17, -28), (23, -5), (38, -16), (31, 12)])
    sm = poly_mask(sil)
    if shadow:
        paint(card, offset_mask(sm, int(round(2.2 * s * SS)), int(round(3.0 * s * SS))), (14, 7, 4, 170), blur=2.6 * s)
    # crimson velvet cap peeking between the arches
    cap_pts = catmull_rom(T([(-25, 11), (-19, -3), (-9, -7), (0, -10), (9, -7), (19, -3), (25, 11)]), True, 8)
    paint(card, poly_mask(cap_pts), linear([(0, (214, 74, 82)), (0.5, cap), (1, (84, 14, 28))], (cx - 24 * s, cy - 12 * s), (cx + 24 * s, cy + 12 * s)))
    paint(card, poly_mask(cap_pts), radial([(0, (255, 194, 164, 115)), (0.5, (255, 160, 130, 20)), (1, (255, 150, 120, 0))], cx - 8 * s, cy - 4 * s, 20 * s, 16 * s))
    stroke_poly(card, cap_pts, (52, 16, 18), 2.6 * s)
    # gold body
    paint(card, sm, gf)
    paint(card, sm, radial([(0, (255, 250, 216, 175)), (0.45, (255, 236, 160, 52)), (1, (255, 226, 140, 0))], cx - 12 * s, cy - 24 * s, 38 * s, 34 * s))
    stroke_poly(card, sil, ink, 3.8 * s)
    # band
    band_pts = T([(-32, 11), (32, 11), (32, 27), (-32, 27)])
    bm = poly_mask(band_pts)
    paint(card, bm, linear([(0, (255, 238, 166)), (0.32, (244, 204, 98)), (0.66, (196, 140, 48)), (0.86, (238, 194, 90)), (1, (150, 96, 26))], (cx - 32 * s, cy + 10 * s), (cx + 32 * s, cy + 28 * s)))
    paint(card, ImageChops.multiply(line_mask(T([(-27, 15.5), (27, 15.5)]), 2.2 * s), bm), (255, 250, 220, 170), blur=0.6 * s)
    paint(card, ImageChops.multiply(line_mask(T([(-28, 24.0), (28, 24.0)]), 2.2 * s), bm), (110, 68, 22, 155), blur=0.6 * s)
    stroke_poly(card, band_pts, ink, 3.4 * s)
    # jewels on the band
    for jx, jc in ((-16, (196, 44, 52)), (0, (60, 122, 160)), (16, (196, 44, 52))):
        px, py = T([(jx, 19)])[0]
        paint(card, ellipse_mask(px, py, 3.6 * s, 4.2 * s), radial([(0, (255, 228, 202)), (0.35, jc), (1, (44, 14, 16))], px - 1.4 * s, py - 1.6 * s, 6 * s, 6 * s))
        stroke_ellipse(card, px, py, 3.6 * s, 4.2 * s, ink, 1.7 * s)
        paint(card, ellipse_mask(px - 1.2 * s, py - 1.5 * s, 1.1 * s, 1.1 * s), (255, 250, 236, 220))
    # finial balls
    for tipx, tipy, br in ((-38, -16, 4.6), (-17, -28, 4.6), (0, -38, 5.6), (17, -28, 4.6), (38, -16, 4.6)):
        px, py = T([(tipx, tipy)])[0]
        paint(card, ellipse_mask(px + 1.0 * s, py + 1.4 * s, br * s, br * s), (18, 9, 5, 150), blur=1.2 * s)
        paint(card, ellipse_mask(px, py, br * s, br * s), radial([(0, (255, 252, 220)), (0.45, (250, 214, 112)), (0.8, (206, 150, 52)), (1, (130, 82, 24))], px - 1.5 * s, py - 1.6 * s, br * 2.0 * s, br * 2.0 * s))
        stroke_ellipse(card, px, py, br * s, br * s, ink, 2.2 * s)
    # edge glints
    for a, b in (((-30, -8), (-35, -14)), ((-12, -20), (-15, -25)), ((-3, -30), (-1, -35)), ((12, -20), (15, -25)), ((30, -8), (35, -14))):
        paint(card, line_mask(T([a, b]), 2.2 * s), (255, 252, 226, 180), blur=0.7 * s)


def draw_sheriff_star(card, cx, cy, r=27.0, crown_s=0.46, points=6, shadow=True):
    """Original gold sheriff-star badge with a small crown in the centre."""
    n = points * 2
    pts = []
    for i in range(n):
        a = -math.pi / 2 + i * 2 * math.pi / n
        rr = r if i % 2 == 0 else r * 0.56
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    sm = poly_mask(pts)
    if shadow:
        paint(card, offset_mask(sm, int(round(2.0 * SS)), int(round(3.0 * SS))), (14, 7, 4, 170), blur=2.6)
    paint(card, sm, linear([(0, (255, 246, 190)), (0.24, (252, 220, 122)), (0.5, (216, 162, 62)), (0.72, (170, 114, 36)), (0.88, (242, 204, 102)), (1, (150, 96, 26))], (cx - r, cy - r), (cx + r, cy + r)))
    paint(card, sm, radial([(0, (255, 252, 228, 175)), (0.45, (255, 238, 170, 46)), (1, (255, 230, 150, 0))], cx - r * 0.35, cy - r * 0.4, r * 1.0, r * 1.0))
    stroke_poly(card, pts, INK, 4.0)
    # inner bevel + dots
    inner_poly = [(cx + (px - cx) * 0.84, cy + (py - cy) * 0.84) for px, py in pts]
    paint(card, ImageChops.multiply(line_mask(inner_poly, 2.2, closed=True), sm), (255, 248, 210, 120), blur=0.8)
    for i in range(12):
        a = 2 * math.pi * i / 12
        px, py = cx + r * 0.73 * math.cos(a), cy + r * 0.73 * math.sin(a)
        paint(card, ellipse_mask(px, py, 2.0, 2.0), (255, 244, 190, 205))
        paint(card, ellipse_mask(px + 0.6, py + 0.7, 1.2, 1.2), (112, 70, 22, 160))
    # centre roundel
    paint(card, ellipse_mask(cx, cy, r * 0.62, r * 0.62), radial([(0, (138, 46, 82)), (0.5, (86, 24, 58)), (1, (42, 8, 26))], cx - r * 0.2, cy - r * 0.22, r * 1.2, r * 1.2))
    stroke_ellipse(card, cx, cy, r * 0.62, r * 0.62, INK, 3.6)
    paint(card, ImageChops.subtract(ellipse_mask(cx, cy, r * 0.58, r * 0.58), ellipse_mask(cx, cy, r * 0.53, r * 0.53)), gold_fill(cx - r, cy - r, cx + r, cy + r))
    paint(card, ellipse_mask(cx - r * 0.24, cy - r * 0.26, r * 0.22, r * 0.14, angle=-30), (255, 210, 196, 85), blur=2.0)
    draw_crown(card, cx, cy + r * 0.07, s=crown_s, shadow=False)
    # highlight on the top point
    paint(card, line_mask([(cx - r * 0.34, cy - r * 0.5), (cx - r * 0.12, cy - r * 0.86)], 2.6), (255, 252, 228, 195), blur=0.8)


def draw_text_run(card, cx, cy, segments, gap=6.0, stroke=0.0, stroke_fill=None, shadow=None):
    """Horizontally centred mixed run. segments: (text, kind, size, fill, tracking, dy)."""
    widths = [text_width(seg[0], seg[1], seg[2], seg[4]) for seg in segments]
    total = sum(widths) + gap * (len(segments) - 1)
    x = cx - total / 2.0
    for seg, w in zip(segments, widths):
        txt, kind, size, fill, tr, dy = seg
        draw_text(card, txt, kind, size, x + w / 2.0, cy + dy, fill=fill, tracking=tr, stroke=stroke, stroke_fill=stroke_fill, shadow=shadow)
        x += w + gap


# ---------------------------------------------------------------------------
# Royal backdrop + velvet cushion
# ---------------------------------------------------------------------------
def backdrop_royal(layer, seed: int):
    full = blank_mask()
    ImageDraw.Draw(full).rectangle((0, 0, PW, PH), fill=255)
    # royal treasury gradient
    paint(layer, full, linear([(0, (72, 30, 68)), (0.30, (54, 20, 52)), (0.58, (40, 15, 38)), (0.82, (26, 9, 24)), (1, (14, 5, 12))], (400, 196), (400, 650)))
    # damask lattice
    pat = blank_mask()
    pd = ImageDraw.Draw(pat)
    for k in range(-10, 26):
        off = k * 86
        pd.line([P(off, 196), P(off + 520, 660)], fill=255, width=int(1.6 * SS))
        pd.line([P(off + 520, 196), P(off, 660)], fill=255, width=int(1.6 * SS))
    paint(layer, ImageChops.multiply(pat, full), (255, 214, 138, 26))
    # faint crown watermark behind the subject
    wm = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    for wx, wy, ws, wt in ((258, 322, 0.58, -8), (542, 322, 0.58, 8), (400, 288, 0.86, 0)):
        draw_crown(wm, wx, wy, s=ws, tilt=wt, shadow=False)
    paint(layer, full, wm, opacity=0.28)
    # warm golden glow behind subject
    paint(layer, full, radial([(0, (255, 204, 120, 185)), (0.28, (246, 158, 78, 128)), (0.56, (186, 92, 52, 66)), (0.82, (110, 44, 42, 24)), (1, (80, 26, 36, 0))], 400, 410, 300, 250))
    # fan of golden rays
    _rays(layer, 400, 412, 48, 440, 15, 186, 354, (255, 222, 152, 255), 0.34, width_deg=2.4, blur=2.8)
    # soft velvet drape folds at the sides
    for sxn in (-1, 1):
        for xoff, w, al in ((146, 28, 135), (184, 22, 96), (224, 17, 72)):
            pts = catmull_rom([(400 + sxn * (xoff + 40), 214), (400 + sxn * (xoff + 98), 300), (400 + sxn * (xoff + 122), 440), (400 + sxn * (xoff + 132), 650)], False, 12)
            paint(layer, line_mask(pts, w), (20, 7, 24, al), blur=7)
            paint(layer, line_mask([(x - sxn * 7, y) for x, y in pts], 3.0), (212, 138, 122, 44), blur=3.2)
    # drifting golden motes
    rng = np.random.default_rng(seed + 53)
    for _ in range(36):
        mx = rng.uniform(116, 684)
        my = rng.uniform(222, 566)
        rr = rng.uniform(1.2, 3.8)
        col = (255, 228, 154, int(rng.integers(80, 180))) if rng.random() < 0.8 else (255, 196, 170, int(rng.integers(60, 130)))
        paint(layer, ellipse_mask(mx, my, rr, rr), col, blur=1.0)
    # vignette around the arch
    paint(layer, full, radial([(0, (16, 5, 12, 0)), (0.58, (16, 5, 12, 0)), (1, (12, 4, 9, 145))], 400, 420, 330, 310))


def draw_royal_cushion(card, cx=400, top_cy=548, rx=234, ry=34, tassels=True):
    """Crimson velvet royal cushion with gold piping and tassels."""
    # shadow under the cushion
    paint(card, ellipse_mask(cx + 4, 624, rx * 0.94, 22), (8, 3, 6, 180), blur=9)
    # front face (behind the top)
    front = catmull_rom([
        (cx - rx + 6, top_cy + 14), (cx - rx - 2, top_cy + 40), (cx - rx + 22, top_cy + 66), (cx - rx + 76, top_cy + 82),
        (cx - 110, top_cy + 92), (cx, top_cy + 96), (cx + 110, top_cy + 92), (cx + rx - 76, top_cy + 82),
        (cx + rx - 22, top_cy + 66), (cx + rx + 2, top_cy + 40), (cx + rx - 6, top_cy + 14),
        (cx + rx - 62, top_cy + 34), (cx + 100, top_cy + 44), (cx, top_cy + 46), (cx - 100, top_cy + 44), (cx - rx + 62, top_cy + 34),
    ], True, 10)
    fm = poly_mask(front)
    paint(card, fm, linear([(0, (156, 36, 54)), (0.3, (116, 24, 42)), (0.62, (76, 13, 29)), (1, (38, 6, 16))], (cx - rx, top_cy + 20), (cx + rx, top_cy + 96)))
    paint(card, fm, radial([(0, (255, 160, 136, 82)), (0.5, (255, 144, 124, 24)), (1, (255, 134, 114, 0))], cx - 60, top_cy + 46, 150, 50))
    for fx, fw, al in ((-150, 22, 90), (-70, 18, 70), (30, 20, 70), (120, 22, 90), (190, 18, 80)):
        pts = catmull_rom([(cx + fx, top_cy + 34), (cx + fx * 0.94, top_cy + 62), (cx + fx * 0.86, top_cy + 94)], False, 10)
        paint(card, ImageChops.multiply(line_mask(pts, fw), fm), (28, 5, 12, al), blur=4.5)
        paint(card, ImageChops.multiply(line_mask([(x - 8, y) for x, y in pts], fw * 0.45), fm), (255, 152, 132, 42), blur=3.0)
    stroke_poly(card, front, INK, 5.4)
    # top face
    top_ctrl = [
        (cx - rx, top_cy), (cx - rx + 10, top_cy - 18), (cx - rx + 58, top_cy - 28), (cx - 140, top_cy - 33), (cx, top_cy - 35),
        (cx + 140, top_cy - 33), (cx + rx - 58, top_cy - 28), (cx + rx - 10, top_cy - 18), (cx + rx, top_cy),
        (cx + rx - 10, top_cy + 18), (cx + rx - 58, top_cy + 30), (cx + 140, top_cy + 35), (cx, top_cy + 37),
        (cx - 140, top_cy + 35), (cx - rx + 58, top_cy + 30), (cx - rx + 10, top_cy + 18),
    ]
    top_pts = catmull_rom(top_ctrl, True, 10)
    tm = poly_mask(top_pts)
    paint(card, tm, linear([(0, (206, 68, 86)), (0.28, (170, 46, 68)), (0.58, (130, 26, 48)), (0.82, (88, 14, 32)), (1, (54, 8, 20))], (cx - rx * 0.8, top_cy - ry), (cx + rx * 0.85, top_cy + ry * 1.2)))
    paint(card, tm, radial([(0, (255, 200, 168, 140)), (0.4, (255, 170, 144, 48)), (1, (255, 154, 130, 0))], cx - rx * 0.35, top_cy - 6, rx * 0.75, ry * 1.35))
    paint(card, tm, radial([(0, (34, 4, 10, 0)), (0.62, (34, 4, 10, 0)), (1, (30, 4, 9, 140))], cx + rx * 0.2, top_cy + 8, rx * 1.1, ry * 1.5))
    rng = np.random.default_rng(771)
    for _ in range(7):
        ox = rng.uniform(-rx * 0.55, rx * 0.55)
        oy = rng.uniform(-12, 12)
        paint(card, ImageChops.multiply(ellipse_mask(cx + ox, top_cy + oy, rng.uniform(26, 55), rng.uniform(9, 18)), tm), (255, 194, 174, int(rng.integers(14, 34))), blur=10)
    for fpts, fw, col, al in (
        ([(cx - 176, top_cy - 2), (cx - 126, top_cy + 10), (cx - 76, top_cy + 12)], 7.0, (48, 8, 16), 95),
        ([(cx + 90, top_cy + 4), (cx + 152, top_cy - 4), (cx + 204, top_cy + 8)], 7.0, (48, 8, 16), 85),
        ([(cx - 60, top_cy + 16), (cx + 10, top_cy + 24), (cx + 80, top_cy + 16)], 6.0, (255, 174, 152), 48),
        ([(cx - 194, top_cy + 6), (cx - 154, top_cy + 18), (cx - 114, top_cy + 22)], 4.0, (255, 178, 156), 50),
    ):
        cs = catmull_rom(fpts, False, 10)
        paint(card, ImageChops.multiply(line_mask(cs, fw), tm), (col[0], col[1], col[2], al), blur=3.0)
    # gold piping along the front rim of the top face
    rim = catmull_rom([(cx - rx + 8, top_cy + 16), (cx - rx + 58, top_cy + 31), (cx - 140, top_cy + 36), (cx, top_cy + 38), (cx + 140, top_cy + 36), (cx + rx - 58, top_cy + 31), (cx + rx - 8, top_cy + 16)], False, 14)
    paint(card, line_mask(rim, 11.0), INK)
    paint(card, line_mask(rim, 7.0), gold_fill(cx - rx, top_cy + 14, cx + rx, top_cy + 42))
    paint(card, line_mask([(x, y - 2.2) for x, y in rim], 2.4), (255, 250, 214, 195), blur=0.8)
    # embroidered gold dots along the back edge of the cushion
    for k in range(15):
        t = k / 14.0
        xx = cx - rx + 34 + t * (2 * rx - 68)
        yy = top_cy - 30 + 26 * (abs(t - 0.5) * 2) ** 1.6
        paint(card, ellipse_mask(xx, yy, 3.2, 3.2), (250, 220, 140, 170))
        paint(card, ellipse_mask(xx + 0.8, yy + 0.9, 1.6, 1.6), (110, 68, 22, 150))
    stroke_poly(card, top_pts, INK, 5.4)
    # tassels at the front corners
    if tassels:
        for sxn in (-1, 1):
            tx0 = cx + sxn * (rx - 8)
            ty0 = top_cy + 26
            rope = catmull_rom([(tx0, ty0 - 8), (tx0 + sxn * 6, ty0 + 8), (tx0 + sxn * 4, ty0 + 20)], False, 8)
            paint(card, line_mask(rope, 11.0), INK)
            paint(card, line_mask(rope, 6.4), gold_fill(tx0 - 16, ty0 - 10, tx0 + 16, ty0 + 28))
            paint(card, line_mask([(tx0 - 2, ty0 - 6), (tx0 + sxn * 4, ty0 + 8)], 2.2), (255, 250, 214, 190), blur=0.6)
            kx, ky = tx0 + sxn * 4, ty0 + 24
            paint(card, ellipse_mask(kx, ky, 10.5, 9.0), gold_fill(kx - 12, ky - 10, kx + 12, ky + 10))
            stroke_ellipse(card, kx, ky, 10.5, 9.0, INK, 3.8)
            paint(card, ellipse_mask(kx - 3.2, ky - 3.4, 3.6, 2.6), (255, 252, 224, 200), blur=0.8)
            for j in range(7):
                off = (j - 3) * 4.6
                ex = kx + off * 1.15 + sxn * 2
                ey = ky + 14 + (3 - abs(j - 3)) * 2.4 + 22
                strand = catmull_rom([(kx + off * 0.5, ky + 8), (kx + off * 0.9 + sxn * 2, ky + 24), (ex, ey)], False, 8)
                paint(card, line_mask(strand, 7.0), INK)
                paint(card, line_mask(strand, 4.2), linear([(0, (255, 236, 158)), (0.5, (232, 186, 84)), (1, (164, 108, 34))], (kx, ky + 8), (ex, ey)))
                paint(card, line_mask([(x - 1.0, y) for x, y in strand[:-2]], 1.6), (255, 250, 218, 180), blur=0.5)


def royal_contact(layer, cx, cy, rx, ry, strength=170):
    paint(layer, ellipse_mask(cx, cy, rx, ry), (28, 5, 12, strength), blur=8)


# ---------------------------------------------------------------------------
# Royal banner, arch keystone, nameplate, ribbon
# ---------------------------------------------------------------------------
def draw_royal_banner(card, good):
    pal = ROYAL_PAL
    zh, en = good["zh"], good["en"]
    sh = blank_mask()
    sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle(B(102, 46, 698, 174), radius=12 * SS, fill=255)
    sd.polygon([P(*p) for p in [(46, 64), (112, 64), (112, 176), (46, 176), (66, 118)]], fill=255)
    sd.polygon([P(*p) for p in [(754, 64), (688, 64), (688, 176), (754, 176), (734, 118)]], fill=255)
    paint(card, offset_mask(sh, 0, 6 * SS), (24, 12, 8, 130), blur=7)
    tails = [
        [(110, 58), (44, 58), (64, 116), (44, 174), (110, 174)],
        [(690, 58), (756, 58), (736, 116), (756, 174), (690, 174)],
    ]
    for tail in tails:
        paint(card, poly_mask(tail), linear([(0, pal["tail_top"]), (0.55, pal["tail_mid"]), (1, pal["tail_bot"])], (0, 58), (0, 174)))
        stroke_poly(card, tail, INK, 5.2)
        stroke_poly(card, tail, GOLD, 2.2)
    for sx, sy in ((80, 92), (80, 140), (720, 92), (720, 140)):
        draw_sparkle(card, sx, sy, 5.6, color=(255, 234, 168, 215), core=(255, 250, 228, 235))
    for f in ([(110, 166), (110, 174), (98, 174)], [(690, 166), (690, 174), (702, 174)]):
        paint(card, poly_mask(f), (20, 10, 6, 150))
    # main plaque
    pm = rrect_mask(100, 38, 700, 166, 12)
    paint(card, pm, linear([(0, pal["ban_top"]), (0.45, pal["ban_mid"]), (1, pal["ban_bot"])], (0, 38), (0, 166)))
    paint(card, pm, linear([(0, (255, 255, 244, 58)), (0.28, (255, 255, 244, 14)), (0.52, (255, 255, 244, 0))], (0, 38), (0, 120)))
    paint(card, pm, radial([(0, (255, 226, 164, 52)), (0.5, (255, 214, 150, 14)), (1, (255, 214, 150, 0))], 400, 68, 270, 86))
    paint(card, pm, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 68))], 400, 102, 330, 90))
    # subtle damask dots inside the plaque
    for k in range(15):
        xx = 128 + k * 39
        for yy in (48.5, 155.5):
            paint(card, ellipse_mask(xx, yy, 1.7, 1.7), (255, 240, 190, 130))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(100, 38, 700, 166, 12, 7.0), gold)
    paint(card, rrect_ring(98.2, 36.2, 701.8, 167.8, 13.8, 1.9), (20, 10, 6, 240))
    paint(card, rrect_ring(108.2, 46.2, 691.8, 157.8, 6.2, 1.5), (252, 232, 160, 165))
    for rx, ry in ((118, 56), (682, 56), (118, 148), (682, 148)):
        draw_stud(card, rx, ry, 3.6, gem=(236, 92, 96))
    # crown (left) + sheriff star (right)
    draw_crown(card, 194, 94, s=1.02, tilt=-6.0)
    draw_sheriff_star(card, 606, 92, r=27.0, crown_s=0.46)
    # Chinese name
    zsize = 84 if len(zh) <= 3 else 72
    name_fill = linear([(0, (255, 251, 232)), (0.42, (255, 241, 198)), (0.7, (238, 210, 140)), (1, (255, 246, 216))], (400, 44), (400, 140))
    draw_text(card, zh, "kai", zsize, 400, 88, fill=name_fill, stroke=3.4, stroke_fill=(22, 11, 7), shadow=(2.4, 3.8, (14, 7, 4, 185), 2.4))
    # English name, auto-fitted between the two emblems
    en_size, en_tr = 26.0, 4.2
    for sz, tr in ((26.0, 4.2), (25.0, 3.8), (24.0, 3.2), (23.0, 2.8), (22.0, 2.4), (21.0, 2.2), (20.0, 2.0)):
        if text_width(en, "latin", sz, tr) <= 318.0:
            en_size, en_tr = sz, tr
            break
    en_fill = linear([(0, (255, 250, 228)), (1, (244, 220, 162))], (400, 136), (400, 160))
    draw_text(card, en, "latin", en_size, 400, baseline=152, fill=en_fill, tracking=en_tr, stroke=1.6, stroke_fill=(22, 11, 7), shadow=(1.4, 2.1, (14, 7, 4, 160), 1.4))


def draw_arch_royal_keystone(card, cx, cy, pal):
    for s in (-1, 1):
        draw_leaf(card, cx + s * 17, cy + 5, 22, 11, 180 if s > 0 else 0, c_light=(250, 224, 140), c_dark=(176, 122, 44), outline=INK, ow=2.0, vein=False)
    draw_crown(card, cx, cy, s=0.54, tilt=0.0, shadow=True)


def draw_royal_nameplate(card, good):
    """Gold-framed royal nameplate on the cushion front: 计为 N 个XX / COUNTS AS N ..."""
    x0, x1, y0, y1 = 194, 606, 578, 642
    sh = rrect_mask(x0 + 1, y0 + 3, x1 + 1, y1 + 4, 11)
    paint(card, sh, (10, 4, 6, 170), blur=6)
    m = rrect_mask(x0, y0, x1, y1, 11)
    paint(card, m, linear([(0, (124, 46, 96)), (0.44, (86, 28, 70)), (0.82, (54, 14, 46)), (1, (34, 8, 30))], (0, y0), (0, y1)))
    paint(card, m, linear([(0, (255, 250, 226, 48)), (0.35, (255, 250, 226, 10)), (0.6, (255, 250, 226, 0))], (0, y0), (0, y0 + 30)))
    paint(card, m, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 72))], 400, 610, 220, 38))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(x0, y0, x1, y1, 11, 4.8), gold)
    paint(card, rrect_ring(x0 - 1.5, y0 - 1.5, x1 + 1.5, y1 + 1.5, 12.5, 1.8), (20, 11, 7, 240))
    paint(card, rrect_ring(x0 + 6.4, y0 + 6.4, x1 - 6.4, y1 - 6.4, 5.5, 1.2), (252, 232, 160, 130))
    draw_crown(card, 214, 611, s=0.36, tilt=-6, shadow=False)
    draw_crown(card, 586, 611, s=0.36, tilt=6, shadow=False)
    zh_fill = linear([(0, (255, 251, 232)), (0.5, (252, 236, 190)), (1, (234, 206, 136))], (0, 586), (0, 620))
    num_fill = linear([(0, (255, 250, 206)), (0.35, (255, 226, 126)), (0.7, (224, 168, 62)), (1, (255, 238, 164))], (0, 584), (0, 620))
    segs = [
        ("计为", "kai", 33.0, zh_fill, 0.0, 0.0),
        (str(good["counts"]), "num", 46.0, num_fill, 0.0, -0.5),
        ("个" + good["equiv_zh"], "kai", 35.0, zh_fill, 0.0, 0.0),
    ]
    draw_text_run(card, 400, 599.5, segs, gap=8.0, stroke=2.2, stroke_fill=(24, 11, 8), shadow=(1.6, 2.4, (12, 6, 4, 170), 1.6))
    en_txt = good["counts_en"]
    en_fill = linear([(0, (255, 244, 204)), (1, (232, 200, 130))], (0, 618), (0, 636))
    size, tr = 18.0, 2.6
    while text_width(en_txt, "latin", size, tr) > 300.0 and size > 14.5:
        size -= 0.5
        tr = max(1.6, tr - 0.15)
    draw_text(card, en_txt, "latin", size, 400, 626.5, fill=en_fill, tracking=tr, stroke=1.2, stroke_fill=(24, 11, 8), shadow=(1.2, 1.8, (12, 6, 4, 150), 1.2))


def draw_royal_count_badge(card, good):
    """Round royal count seal at the top-left of the illustration: ×N + legal good name.
    Gives an at-a-glance 'counts as N' cue at thumbnail size (the nameplate spells it out)."""
    cx, cy, r = 206.0, 310.0, 52.0
    paint(card, ellipse_mask(cx + 2, cy + 4, r + 2, r + 1), (10, 4, 6, 175), blur=6)
    outer = ellipse_mask(cx, cy, r, r)
    paint(card, outer, linear([(0, (255, 242, 174)), (0.22, (246, 210, 106)), (0.48, (212, 158, 58)), (0.68, (172, 116, 38)), (0.86, (240, 200, 98)), (1, (148, 94, 26))], (cx - r, cy - r), (cx + r, cy + r)))
    stroke_ellipse(card, cx, cy, r, r, INK, 5.0)
    paint(card, ImageChops.subtract(outer, ellipse_mask(cx, cy, r - 7.0, r - 7.0)), (94, 58, 18, 165))
    for i in range(24):
        a = 2 * math.pi * (i + 0.5) / 24
        bx, by = cx + (r - 4.4) * math.cos(a), cy + (r - 4.4) * math.sin(a)
        paint(card, ellipse_mask(bx, by, 2.2, 2.2), (255, 244, 186, 215))
        paint(card, ellipse_mask(bx + 0.6, by + 0.7, 1.3, 1.3), (110, 68, 22, 165))
    field = ellipse_mask(cx, cy, r - 10.0, r - 10.0)
    paint(card, field, radial([(0, (150, 54, 90)), (0.42, (98, 30, 72)), (0.78, (60, 15, 46)), (1, (32, 8, 26))], cx - 10, cy - 14, 64, 64))
    paint(card, ImageChops.subtract(ellipse_mask(cx, cy, r - 10.0, r - 10.0), ellipse_mask(cx, cy, r - 12.6, r - 12.6)), gold_fill(cx - r, cy - r, cx + r, cy + r))
    # tiny crown on top
    draw_crown(card, cx, cy - 28.5, s=0.24, shadow=False)
    # multiplication cross, drawn as two gold bars
    px0, py0 = cx - 19.0, cy + 1.5
    for sgn in (-1, 1):
        bar = [(px0 - 8.2, py0 - 8.2 * sgn), (px0 + 8.2, py0 + 8.2 * sgn)]
        paint(card, line_mask(bar, 8.8), INK)
        paint(card, line_mask(bar, 5.4), gold_fill(px0 - 10, py0 - 10, px0 + 10, py0 + 10))
        paint(card, line_mask([(bar[0][0] - 0.6, bar[0][1] - 0.6), (bar[1][0] - 0.6, bar[1][1] - 0.6)], 1.8), (255, 250, 214, 190), blur=0.5)
    num_fill = linear([(0, (255, 250, 214)), (0.38, (255, 230, 136)), (0.72, (230, 176, 68)), (1, (255, 242, 176))], (cx, cy - 16), (cx, cy + 20))
    draw_text(card, str(good["counts"]), "num", 52, cx + 9.0, cy + 1.5, fill=num_fill, stroke=2.2, stroke_fill=(30, 10, 14), shadow=(1.4, 2.0, (10, 4, 6, 170), 1.2))
    gfill = linear([(0, (255, 250, 226)), (0.5, (246, 226, 172)), (1, (226, 194, 122))], (cx, cy + 22), (cx, cy + 40))
    draw_text(card, good["equiv_zh"], "kai", 21.0, cx, cy + 31.5, fill=gfill, stroke=1.4, stroke_fill=(26, 10, 8), shadow=(1.0, 1.6, (10, 4, 6, 160), 1.0))


def draw_royal_ribbon(card, good):
    pal = ROYAL_PAL
    x0, x1 = 128, 672
    y0, y1 = 924, 1004
    cy = 964.0
    tails = [
        [(x0, 938), (82, 938), (102, cy), (82, 994), (x0, 994)],
        [(x1, 938), (718, 938), (698, cy), (718, 994), (x1, 994)],
    ]
    sh = blank_mask()
    sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle(B(x0, y0, x1, y1), radius=9 * SS, fill=255)
    for t in tails:
        sd.polygon([P(*p) for p in t], fill=255)
    paint(card, offset_mask(sh, 0, 6 * SS), (24, 14, 8, 120), blur=6)
    for t in tails:
        paint(card, poly_mask(t), linear([(0, pal["tail_top"]), (0.55, pal["tail_mid"]), (1, pal["tail_bot"])], (0, 938), (0, 994)))
        stroke_poly(card, t, INK, 5.0)
        stroke_poly(card, t, GOLD, 2.2)
    for sx, sy in ((100, 964), (700, 964)):
        draw_sparkle(card, sx, sy, 5.0, color=(255, 234, 168, 215), core=(255, 250, 228, 235))
    for f in ([(x0, 986), (x0, 994), (x0 - 12, 994)], [(x1, 986), (x1, 994), (x1 + 12, 994)]):
        paint(card, poly_mask(f), (18, 9, 5, 150))
    bm = rrect_mask(x0, y0, x1, y1, 9)
    paint(card, bm, linear([(0, pal["ban_top"]), (0.48, pal["ban_mid"]), (1, pal["ban_bot"])], (0, y0), (0, y1)))
    paint(card, bm, linear([(0, (255, 255, 244, 52)), (0.3, (255, 255, 244, 12)), (0.55, (255, 255, 244, 0))], (0, y0), (0, y0 + 46)))
    paint(card, bm, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 62))], 400, cy, 290, 46))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(x0, y0, x1, y1, 9, 5.2), gold)
    paint(card, rrect_ring(x0 - 1.6, y0 - 1.6, x1 + 1.6, y1 + 1.6, 10.6, 1.7), (22, 13, 8, 235))
    paint(card, rrect_ring(x0 + 6.8, y0 + 6.8, x1 - 6.8, y1 - 6.8, 4.0, 1.1), (252, 232, 160, 115))
    # content: crown + 皇家货物 + [违禁品 pill] + diamond + ROYAL GOODS
    icon_w = 28.0
    zh = "皇家货物"
    zw = text_width(zh, "kai", 39)
    pill_w = 84.0
    en = "ROYAL GOODS"
    ew = text_width(en, "latin", 20.5, 2.3)
    g1, g2, g3, g4, dgap = 7.0, 8.0, 8.0, 8.0, 7.0
    total = icon_w + g1 + zw + g2 + pill_w + g3 + dgap + g4 + ew
    x = 400.0 - total / 2.0
    draw_crown(card, x + icon_w / 2.0, cy + 2.0, s=0.43, shadow=False)
    x += icon_w + g1
    txt_fill = linear([(0, (255, 251, 230)), (0.5, (252, 236, 188)), (1, (236, 208, 138))], (0, 940), (0, 990))
    draw_text(card, zh, "kai", 39, x + zw / 2.0, cy + 0.5, fill=txt_fill, stroke=2.4, stroke_fill=(24, 12, 8), shadow=(1.6, 2.5, (12, 6, 4, 165), 1.6))
    x += zw + g2
    pill = rrect_mask(x, cy - 16.5, x + pill_w, cy + 16.5, 9)
    paint(card, pill, linear([(0, (212, 74, 68)), (0.5, (162, 40, 46)), (1, (96, 18, 26))], (x, cy - 16), (x, cy + 16)))
    paint(card, pill, linear([(0, (255, 236, 210, 70)), (0.35, (255, 236, 210, 10)), (0.5, (255, 236, 210, 0))], (x, cy - 16), (x, cy + 2)))
    paint(card, rrect_ring(x, cy - 16.5, x + pill_w, cy + 16.5, 9, 2.6), gold_fill(x, cy - 16, x + pill_w, cy + 16))
    paint(card, rrect_ring(x - 1.0, cy - 17.5, x + pill_w + 1.0, cy + 17.5, 10, 1.2), (22, 11, 7, 230))
    draw_text(card, "违禁品", "kai", 22, x + pill_w / 2.0, cy + 0.5, fill=(255, 247, 218), stroke=1.5, stroke_fill=(52, 10, 12), shadow=(1.0, 1.6, (20, 6, 6, 160), 1.0))
    x += pill_w + g3
    draw_diamond(card, x + dgap / 2.0, cy, 4.6, GOLD_LIGHT, INK, 1.3)
    x += dgap + g4
    draw_text(card, en, "latin", 20.5, x + ew / 2.0, cy, fill=txt_fill, tracking=2.3, stroke=1.5, stroke_fill=(24, 12, 8), shadow=(1.4, 2.0, (12, 6, 4, 150), 1.4))


# ---------------------------------------------------------------------------
# Royal apple (green / golden) + first royal card (test render)
# ---------------------------------------------------------------------------
APPLE_STYLES = {
    "green": dict(
        light=(240, 248, 180), mid=(196, 224, 104), dark=(124, 170, 56), deep=(62, 106, 34), shadow=(24, 56, 20),
        hi=(255, 253, 208), stem=(112, 74, 34), stem_hi=(180, 130, 68), stem_dk=(60, 36, 16),
        leaf_light=(188, 214, 104), leaf_dark=(72, 110, 40),
    ),
    "gold": dict(
        light=(255, 250, 210), mid=(255, 226, 124), dark=(236, 180, 68), deep=(176, 110, 34), shadow=(92, 48, 14),
        hi=(255, 255, 246), stem=(122, 74, 26), stem_hi=(220, 172, 86), stem_dk=(66, 34, 12),
        leaf_light=(208, 208, 106), leaf_dark=(104, 122, 46),
    ),
}


def draw_fancy_apple(card, cx, cy, w, h, style="green", deep=False, stem_dir=1, leaves=True, leaf_scale=1.0):
    st = APPLE_STYLES[style]
    pts = apple_pts(cx, cy, w, h)
    m = poly_mask(pts)
    if deep:
        c0 = _mix(st["mid"], st["dark"], 0.30)
        c1 = _mix(st["dark"], st["deep"], 0.30)
        c2 = _mix(st["deep"], st["shadow"], 0.30)
        c3 = st["shadow"]
    else:
        c0, c1, c2, c3 = st["light"], st["mid"], st["deep"], st["shadow"]
    paint(card, m, linear([(0, c0), (0.28, c1), (0.62, st["dark"] if not deep else c1), (0.84, st["deep"] if not deep else c2), (1, c3)], (cx - 0.55 * w, cy - 0.6 * h), (cx + 0.55 * w, cy + 0.6 * h)))
    # warm upper-left highlight
    paint(card, m, radial([(0, (*st["hi"], 225)), (0.38, (*st["light"], 130)), (0.72, (*st["mid"], 38)), (1, (*st["mid"], 0))], cx - 0.26 * w, cy - 0.28 * h, 0.60 * w, 0.60 * h))
    # lower-right core shadow
    paint(card, m, radial([(0, (*st["shadow"], 185)), (0.5, (*st["shadow"], 90)), (1, (*st["shadow"], 0))], cx + 0.33 * w, cy + 0.35 * h, 0.64 * w, 0.64 * h))
    # reflected crimson rim light from the cushion
    paint(card, m, radial([(0, (255, 146, 100, 100)), (0.55, (255, 136, 96, 36)), (1, (255, 136, 96, 0))], cx + 0.16 * w, cy + 0.46 * h, 0.52 * w, 0.28 * h))
    # speculars
    spec1 = ImageChops.multiply(poly_mask(ellipse_poly(cx - 0.25 * w, cy - 0.27 * h, 0.125 * w, 0.075 * h, angle=-28)), m)
    paint(card, spec1, (*st["hi"], 180), blur=3.0)
    spec2 = ImageChops.multiply(poly_mask(ellipse_poly(cx - 0.29 * w, cy - 0.315 * h, 0.050 * w, 0.030 * h, angle=-28)), m)
    paint(card, spec2, (255, 255, 248, 240), blur=1.4)
    if style == "gold":
        for t, off, ang in ((-0.10, 0.10, -30), (0.14, 0.16, -30), (0.24, 0.06, -30)):
            paint(card, ImageChops.multiply(poly_mask(ellipse_poly(cx + t * w, cy + off * h, 0.075 * w, 0.028 * h, angle=ang)), m), (255, 254, 238, 195), blur=2.0)
        for t, off in ((-0.20, -0.05), (0.10, -0.18), (0.26, 0.12)):
            draw_sparkle(card, cx + t * w, cy + off * h, 5.4, color=(255, 250, 214, 225), core=(255, 255, 250, 245))
        paint(card, m, radial([(0, (255, 130, 96, 115)), (0.5, (230, 90, 80, 42)), (1, (230, 90, 80, 0))], cx + 0.22 * w, cy + 0.44 * h, 0.46 * w, 0.26 * h))
    else:
        for t, off in ((-0.06, 0.12), (0.10, 0.20), (0.22, 0.10), (-0.18, 0.22), (0.05, 0.32), (0.28, 0.25)):
            paint(card, ImageChops.multiply(ellipse_mask(cx + t * w, cy + off * h, 1.8, 1.8), m), (*st["hi"], 100))
        # dew drops
        for dx, dy, rr in ((0.10, 0.12, 5.0), (-0.30, 0.06, 3.6)):
            px, py = cx + dx * w, cy + dy * h
            paint(card, ellipse_mask(px, py, rr, rr * 1.15), (176, 218, 168, 135))
            paint(card, ellipse_mask(px - rr * 0.3, py - rr * 0.35, rr * 0.34, rr * 0.3), (255, 255, 250, 245))
            paint(card, ellipse_mask(px + rr * 0.25, py + rr * 0.35, rr * 0.28, rr * 0.22), (255, 236, 176, 170))
    # top dimple crease
    crease = catmull_rom([(cx - 0.13 * w, cy - 0.43 * h), (cx - 0.02 * w, cy - 0.38 * h), (cx + 0.10 * w, cy - 0.43 * h)], False, 8)
    paint(card, ImageChops.multiply(line_mask(crease, 5.0), m), (*st["shadow"], 190), blur=1.6)
    # stem
    sx, sy = cx - 0.015 * w * stem_dir, cy - 0.40 * h
    stem_pts = [(sx, sy), (sx + 0.035 * w * stem_dir, sy - 0.09 * h), (sx + 0.10 * w * stem_dir, sy - 0.17 * h)]
    stem = catmull_rom(stem_pts, False, 10)
    paint(card, line_mask(stem, 0.105 * w * 0.52), INK, blur=0.4)
    paint(card, line_mask(stem, 0.105 * w * 0.34), st["stem"] + (255,))
    paint(card, line_mask([(p[0] - 1.2, p[1] - 1.0) for p in stem], 3.2), st["stem_hi"] + (230,))
    paint(card, ellipse_mask(sx, sy + 1.5, 8.0, 5.2), st["stem_dk"] + (255,))
    paint(card, ellipse_mask(sx, sy, 7.2, 4.6), st["stem"] + (255,))
    if leaves:
        base = (sx + 0.06 * w * stem_dir, sy - 0.055 * h)
        draw_leaf(card, base[0], base[1], 0.54 * w * leaf_scale, 0.30 * w * leaf_scale, -34 * stem_dir, c_light=st["leaf_light"], c_dark=st["leaf_dark"], ow=3.8)
        draw_leaf(card, base[0] - 0.01 * w * stem_dir, base[1] - 2, 0.34 * w * leaf_scale, 0.20 * w * leaf_scale, 198 * stem_dir, c_light=_mix(st["leaf_light"], st["leaf_dark"], 0.25), c_dark=st["leaf_dark"], ow=3.4)
    stroke_poly(card, pts, INK, 5.6)


def illustrate_royal_green_apple(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    # royal seal badge resting on the cushion
    draw_sheriff_star(layer, 236, 556, r=17.0, crown_s=0.30)
    # two green apples (counts as 2 apples)
    royal_contact(layer, 330, 538, 72, 15)
    draw_fancy_apple(layer, 322, 456, 152, 162, style="green", deep=True, stem_dir=-1, leaf_scale=0.86)
    royal_contact(layer, 452, 568, 92, 17)
    draw_fancy_apple(layer, 444, 474, 194, 204, style="green", deep=False, stem_dir=1, leaf_scale=1.0)
    draw_crown(layer, 450, 386, s=0.80, tilt=-7.0)
    # blossom on the twig
    twig = catmull_rom([(500, 382), (524, 374), (540, 358)], False, 8)
    paint(layer, line_mask(twig, 4.4), INK)
    paint(layer, line_mask(twig, 2.2), (108, 72, 36, 255))
    draw_blossom(layer, 544, 352, 12.5)
    for sx, sy, sr in ((250, 330, 6.5), (590, 346, 5.5), (606, 430, 5.0), (286, 404, 4.6), (330, 312, 5.0)):
        draw_sparkle(layer, sx, sy, sr)


# ---------------------------------------------------------------------------
# Royal card renderer
# ---------------------------------------------------------------------------
def render_royal_card(good):
    key = good["key"]
    seed = sum(ord(ch) * (i + 7) for i, ch in enumerate(key)) + 101
    use_canvas(800, 1120, 2)
    card = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    draw_card_frame(card, "royal", seed)
    draw_royal_frame_trim(card)
    draw_royal_banner(card, good)
    draw_arch_frame_and_illustration(card, good, seed)
    draw_royal_count_badge(card, good)
    draw_royal_nameplate(card, good)
    draw_stats(card, good)
    draw_royal_ribbon(card, good)
    draw_flavor(card, good, "royal")
    draw_parchment_corner_sprays(card, "royal")
    card = apply_grain(card, seed + 77, 4.2)
    small = card.resize((CARD_FINAL_W, CARD_FINAL_H), Image.LANCZOS)
    small = apply_grain(small, seed + 99, 1.4)
    return small


# ---------------------------------------------------------------------------
# Royal frame trim + royal illustrations: golden apple, Gouda, Bleu
# ---------------------------------------------------------------------------
def draw_royal_frame_trim(card):
    """Small gold beads along the royal band (a regal trim absent on normal cards)."""
    pts = []
    for y in range(84, 1040, 58):
        pts.append((20.0, float(y)))
        pts.append((780.0, float(y)))
    for x in range(84, 720, 58):
        pts.append((float(x), 20.0))
        pts.append((float(x), 1100.0))
    for px, py in pts:
        paint(card, ellipse_mask(px + 0.6, py + 0.8, 2.7, 2.7), (28, 11, 9, 175), blur=0.6)
        paint(card, ellipse_mask(px, py, 2.5, 2.5), radial([(0, (255, 250, 210)), (0.55, (246, 208, 110)), (1, (156, 102, 28))], px - 1.0, py - 1.0, 5.0, 5.0))


def illustrate_royal_golden_apple(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 236, 556, r=17.0, crown_s=0.30)
    # three golden apples (counts as 3 apples)
    royal_contact(layer, 330, 538, 68, 14)
    draw_fancy_apple(layer, 318, 458, 144, 152, style="gold", deep=False, stem_dir=-1, leaf_scale=0.86)
    royal_contact(layer, 548, 535, 62, 13)
    draw_fancy_apple(layer, 548, 460, 136, 144, style="gold", deep=False, stem_dir=1, leaf_scale=0.82)
    royal_contact(layer, 448, 574, 90, 17)
    draw_fancy_apple(layer, 438, 478, 188, 196, style="gold", deep=False, stem_dir=1, leaf_scale=1.0)
    draw_crown(layer, 446, 390, s=0.84, tilt=8.0)
    for sx, sy, sr in ((248, 332, 6.8), (598, 340, 6.0), (612, 424, 5.2), (286, 404, 5.0), (334, 306, 5.2), (566, 296, 5.0), (598, 478, 4.6)):
        draw_sparkle(layer, sx, sy, sr)


def draw_gouda_wheel(card, cx, cy, rx, ry, h, seed=0):
    """Whole red-wax Gouda wheel with a gold royal seal and crown stamp."""
    bottom = ellipse_mask(cx, cy + h, rx, ry)
    side_rect = rrect_mask(cx - rx, cy, cx + rx, cy + h, 0)
    body = ImageChops.lighter(bottom, side_rect)
    paint(card, body, linear([(0, (250, 128, 76)), (0.36, (224, 84, 48)), (0.7, (172, 48, 28)), (1, (104, 22, 14))], (cx - rx * 0.9, cy + 10), (cx + rx * 0.95, cy + h + ry * 0.8)))
    paint(card, body, radial([(0, (255, 224, 160, 165)), (0.4, (255, 184, 120, 66)), (1, (255, 170, 100, 0))], cx - rx * 0.52, cy + 40, rx * 0.75, h * 0.8))
    paint(card, body, linear([(0, (70, 14, 8, 0)), (0.62, (70, 14, 8, 0)), (1, (56, 10, 6, 165))], (0, cy + h * 0.35), (0, cy + h + ry)))
    # red-wax grooves
    for dy in (h * 0.30, h * 0.56, h * 0.82):
        g = arc_pts(cx, cy + dy, rx * 0.985, ry * 0.98, 8, 172)
        paint(card, ImageChops.multiply(line_mask(g, 3.2), body), (112, 28, 12, 110), blur=1.0)
        g2 = arc_pts(cx, cy + dy - 4.0, rx * 0.985, ry * 0.98, 10, 170)
        paint(card, ImageChops.multiply(line_mask(g2, 1.8), body), (255, 176, 130, 100), blur=0.8)
    for dx, dy, rr in ((-0.62, 0.34, 3.2), (-0.32, 0.5, 3.0), (0.1, 0.6, 3.4), (0.46, 0.42, 3.0), (0.7, 0.3, 2.6), (-0.72, 0.62, 2.6), (0.22, 0.82, 2.6)):
        px, py = cx + dx * rx, cy + dy * h
        paint(card, ImageChops.multiply(ellipse_mask(px, py, rr * 1.3, rr * 1.1), body), (104, 24, 10, 115), blur=1.0)
        paint(card, ImageChops.multiply(ellipse_mask(px - 1.2, py - 1.2, rr * 0.7, rr * 0.6), body), (255, 176, 130, 125), blur=0.7)
    # glossy wax shine on the lit side
    paint(card, ImageChops.multiply(ellipse_mask(cx - rx * 0.52, cy + h * 0.44, rx * 0.14, h * 0.36, angle=-8), body), (255, 240, 214, 120), blur=5.0)
    paint(card, line_mask([(cx - rx, cy + 1), (cx - rx, cy + h)], 5.4), INK)
    paint(card, line_mask([(cx + rx, cy + 1), (cx + rx, cy + h)], 5.4), INK)
    paint(card, line_mask(arc_pts(cx, cy + h, rx, ry, 0, 180), 5.4), INK)
    # top rind face
    top = ellipse_mask(cx, cy, rx, ry)
    paint(card, top, linear([(0, (255, 156, 96)), (0.4, (244, 104, 62)), (0.74, (202, 64, 36)), (1, (134, 30, 18))], (cx - rx * 0.8, cy - ry), (cx + rx * 0.85, cy + ry)))
    paint(card, top, radial([(0, (255, 240, 196, 190)), (0.42, (255, 214, 152, 64)), (1, (255, 200, 140, 0))], cx - rx * 0.38, cy - ry * 0.42, rx * 0.75, ry * 1.1))
    paint(card, top, radial([(0, (94, 20, 10, 0)), (0.66, (94, 20, 10, 0)), (1, (82, 16, 8, 120))], cx + rx * 0.12, cy + ry * 0.12, rx * 1.08, ry * 1.25))
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy, rx * 0.84, ry * 0.80), 3.2, closed=True), top), (126, 34, 14, 140), blur=1.2)
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.84, ry * 0.80, 192, 330), 1.8), top), (255, 208, 160, 135), blur=0.8)
    # gold royal seal ring + crown stamp pressed into the top
    paint(card, ImageChops.multiply(ellipse_mask(cx, cy + 2, 48, 20), top), (118, 30, 12, 125), blur=1.4)
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy + 2, 46, 19), 4.4, closed=True), top), gold_fill(cx - 48, cy - 20, cx + 48, cy + 24))
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(cx, cy + 2, 39, 15.5), 1.8, closed=True), top), (98, 26, 10, 170))
    draw_crown(card, cx, cy + 1, s=0.46, shadow=False)
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, rx * 0.96, ry * 0.94, 196, 292), 3.8), top), (255, 248, 216, 165), blur=1.6)
    stroke_ellipse(card, cx, cy, rx, ry, INK, 5.4)


def draw_gouda_wedge(card, tip, r, a0, a1, rind=17.0):
    """Cut wedge of Gouda: deep red wax rind, creamy pale face with holes."""
    tx, ty = tip
    paint(card, ellipse_mask(tx + r * 0.66, ty + r * 0.58 + 14, r * 0.78, 18), (28, 5, 12, 175), blur=9)
    inner_arc = arc_pts(tx, ty, r, r, a0, a1, 44)
    outer_arc = arc_pts(tx, ty, r + rind, r + rind, a0, a1, 44)
    rind_poly = outer_arc + inner_arc[::-1]
    rim = poly_mask(rind_poly)
    paint(card, rim, linear([(0, (255, 152, 90)), (0.42, (232, 90, 52)), (0.8, (176, 50, 28)), (1, (112, 24, 14))], (tx + r * 0.55, ty - r * 0.6), (tx + r + rind, ty + r * 0.7)))
    paint(card, rim, radial([(0, (255, 236, 178, 150)), (0.5, (255, 216, 136, 44)), (1, (255, 210, 120, 0))], tx + r * 0.75, ty - r * 0.35, r * 0.7, r * 0.7))
    stroke_poly(card, rind_poly, INK, 5.2)
    for t in np.linspace(0.1, 0.9, 8):
        a = math.radians(a0 + (a1 - a0) * t)
        px, py = tx + (r + rind * 0.48) * math.cos(a), ty + (r + rind * 0.48) * math.sin(a)
        paint(card, ellipse_mask(px, py, 2.6, 2.6), (108, 24, 10, 130))
        paint(card, ellipse_mask(px - 0.8, py - 0.8, 1.4, 1.4), (255, 184, 136, 140))
    face_poly = [tip] + inner_arc
    fm = poly_mask(face_poly)
    paint(card, fm, linear([(0, (255, 247, 202)), (0.42, (253, 232, 162)), (0.78, (242, 208, 122)), (1, (224, 178, 86))], (tx, ty - r * 0.4), (tx + r, ty + r * 0.55)))
    paint(card, fm, radial([(0, (255, 254, 236, 185)), (0.5, (255, 248, 210, 56)), (1, (255, 240, 182, 0))], tx + r * 0.28, ty - r * 0.22, r * 0.72, r * 0.72))
    paint(card, fm, radial([(0, (160, 100, 30, 0)), (0.6, (160, 100, 30, 0)), (1, (132, 80, 22, 120))], tx + r * 0.85, ty + r * 0.25, r * 1.15, r * 1.15))
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[0]], 4.0), fm), (196, 140, 54, 110), blur=1.6)
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[-1]], 4.0), fm), (196, 140, 54, 120), blur=1.6)
    # eyes (holes)
    for rr, aa, hr in ((0.42, -17, 12.0), (0.66, 4, 14.0), (0.54, 22, 9.8), (0.84, -11, 8.4), (0.80, 24, 7.6), (0.30, 14, 6.4)):
        hx, hy = tx + rr * r * math.cos(math.radians(aa)), ty + rr * r * math.sin(math.radians(aa))
        ang = aa * 0.28
        hp = ellipse_poly(hx, hy, hr * 1.14, hr, angle=ang)
        hm = poly_mask(hp)
        paint(card, hm, radial([(0, (126, 78, 22)), (0.52, (166, 110, 36)), (0.84, (212, 162, 70)), (1, (244, 214, 128))], hx - hr * 0.38, hy - hr * 0.42, hr * 2.0, hr * 1.8))
        hl = poly_mask(ellipse_poly(hx + hr * 0.28, hy + hr * 0.34, hr * 0.86, hr * 0.66, angle=ang))
        paint(card, ImageChops.multiply(hl, hm), (255, 246, 198, 115), blur=2.0)
        stroke_poly(card, hp, (110, 68, 20), 3.0)
    paint(card, ImageChops.multiply(line_mask(arc_pts(tx, ty, r - 4.5, r - 4.5, a0 + 6, a1 - 6), 3.4), fm), (255, 250, 214, 150), blur=1.6)
    stroke_poly(card, face_poly, INK, 5.2)


def illustrate_royal_gouda_cheese(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 234, 558, r=17.0, crown_s=0.30)
    # whole Gouda wheel + cut wedge (counts as 2 cheeses)
    royal_contact(layer, 450, 572, 104, 20)
    draw_gouda_wheel(layer, 450, 446, 106, 42, 86, seed=seed)
    royal_contact(layer, 388, 568, 84, 16)
    draw_gouda_wedge(layer, (314, 494), 112, -34, 35, 17)
    # red grapes and leaves on the right of the cushion
    draw_leaf(layer, 554, 556, 46, 22, -32, c_light=(172, 196, 96), c_dark=(74, 106, 42), ow=3.0)
    draw_leaf(layer, 594, 552, 40, 20, -150, c_light=(158, 184, 86), c_dark=(68, 98, 40), ow=2.8)
    for gx, gy, gr, sd in ((566, 548, 11.5, 1), (586, 556, 11.0, 2), (552, 560, 10.5, 3), (574, 566, 11.5, 4), (594, 566, 9.6, 5), (562, 574, 9.0, 6)):
        paint(layer, ellipse_mask(gx + 1.5, gy + 2.4, gr, gr * 0.95), (24, 4, 10, 175), blur=3.0)
        gm = ellipse_mask(gx, gy, gr, gr * 0.95)
        paint(layer, gm, radial([(0, (250, 160, 196)), (0.32, (206, 84, 130)), (0.68, (140, 36, 78)), (1, (66, 12, 40))], gx - gr * 0.36, gy - gr * 0.4, gr * 2.1, gr * 2.0))
        paint(layer, ImageChops.multiply(ellipse_mask(gx - gr * 0.34, gy - gr * 0.38, gr * 0.34, gr * 0.24, angle=-30), gm), (255, 244, 232, 210), blur=0.8)
        stroke_ellipse(layer, gx, gy, gr, gr * 0.95, INK, 3.2)
    paint(layer, line_mask([(566, 542), (568, 532), (576, 526)], 5.0), INK)
    paint(layer, line_mask([(566, 542), (568, 532), (576, 526)], 2.8), (104, 108, 46, 255))
    # a couple of crumbs
    for cx_, cy_, rr in ((304, 562, 4.2), (476, 566, 3.6)):
        paint(layer, ellipse_mask(cx_, cy_, rr, rr * 0.8), (252, 230, 150, 255))
        stroke_ellipse(layer, cx_, cy_, rr, rr * 0.8, (116, 78, 30), 2.0)
    for sx, sy, sr in ((252, 330, 6.4), (608, 342, 6.0), (598, 424, 5.0), (296, 398, 4.8), (330, 312, 5.0)):
        draw_sparkle(layer, sx, sy, sr)


def draw_bleu_wedge(card, tip, r, a0, a1, rind=15.0, seed=0, shadow=True):
    """Original blue-cheese wedge: ivory paste, blue-teal veins, grey natural rind."""
    tx, ty = tip
    if shadow:
        paint(card, ellipse_mask(tx + r * 0.62, ty + r * 0.62, r * 0.70, 19), (26, 5, 12, 175), blur=10)
    inner_arc = arc_pts(tx, ty, r, r, a0, a1, 44)
    outer_arc = arc_pts(tx, ty, r + rind, r + rind, a0, a1, 44)
    rind_poly = outer_arc + inner_arc[::-1]
    rim = poly_mask(rind_poly)
    paint(card, rim, linear([(0, (212, 196, 166)), (0.4, (164, 148, 118)), (0.78, (110, 96, 74)), (1, (62, 52, 38))], (tx + r * 0.55, ty - r * 0.65), (tx + r + rind, ty + r * 0.7)))
    paint(card, rim, radial([(0, (255, 246, 218, 135)), (0.5, (255, 232, 194, 38)), (1, (255, 220, 180, 0))], tx + r * 0.75, ty - r * 0.4, r * 0.7, r * 0.7))
    stroke_poly(card, rind_poly, INK, 5.2)
    rng = np.random.default_rng(seed + 17)
    for t in np.linspace(0.07, 0.93, 13):
        a = math.radians(a0 + (a1 - a0) * t)
        rr = r + rind * rng.uniform(0.22, 0.8)
        px, py = tx + rr * math.cos(a), ty + rr * math.sin(a)
        paint(card, ellipse_mask(px, py, rng.uniform(2.2, 3.8), rng.uniform(1.8, 3.0), angle=math.degrees(a)), (82, 68, 50, int(rng.integers(90, 160))), blur=0.8)
        paint(card, ellipse_mask(px - 0.8, py - 0.8, 1.4, 1.2), (255, 246, 218, 125), blur=0.5)
    face_poly = [tip] + inner_arc
    fm = poly_mask(face_poly)
    paint(card, fm, linear([(0, (255, 252, 234)), (0.4, (251, 243, 212)), (0.74, (237, 224, 178)), (1, (208, 190, 138))], (tx, ty - r * 0.4), (tx + r, ty + r * 0.55)))
    paint(card, fm, radial([(0, (255, 254, 240, 190)), (0.5, (255, 248, 220, 58)), (1, (255, 240, 190, 0))], tx + r * 0.28, ty - r * 0.22, r * 0.72, r * 0.72))
    paint(card, fm, radial([(0, (140, 116, 60, 0)), (0.6, (140, 116, 60, 0)), (1, (118, 94, 44, 135))], tx + r * 0.85, ty + r * 0.25, r * 1.15, r * 1.15))
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[0]], 4.0), fm), (184, 162, 104, 110), blur=1.6)
    paint(card, ImageChops.multiply(line_mask([tip, inner_arc[-1]], 4.0), fm), (184, 162, 104, 120), blur=1.6)
    # soft blue mould blooms
    for _ in range(8):
        rr = rng.uniform(0.28, 0.9) * r
        aa = math.radians(a0 + (a1 - a0) * rng.uniform(0.1, 0.9))
        bx, by = tx + rr * math.cos(aa), ty + rr * math.sin(aa)
        paint(card, ImageChops.multiply(ellipse_mask(bx, by, rng.uniform(9, 22), rng.uniform(6, 14), angle=rng.uniform(0, 180)), fm), (86, 136, 150, int(rng.integers(40, 90))), blur=4.5)
    # main blue veins fanning from the rind towards the tip, with branches
    ang_mid = (a0 + a1) / 2.0
    for k, frac in enumerate((0.14, 0.30, 0.47, 0.64, 0.82, 0.96)):
        start_a = a0 + (a1 - a0) * frac
        end_a = ang_mid + (frac - 0.5) * (a1 - a0) * 0.42 + rng.uniform(-5, 5)
        r0 = rng.uniform(0.88, 0.97) * r
        r1 = rng.uniform(0.12, 0.26) * r
        sx, sy = tx + r0 * math.cos(math.radians(start_a)), ty + r0 * math.sin(math.radians(start_a))
        ex, ey = tx + r1 * math.cos(math.radians(end_a)), ty + r1 * math.sin(math.radians(end_a))
        mx, my = (sx + ex) / 2, (sy + ey) / 2
        nx, ny = -(ey - sy), (ex - sx)
        nl = math.hypot(nx, ny) or 1.0
        wob = r * 0.10 * (1 if k % 2 == 0 else -1)
        ctrl = [(sx, sy), (mx + nx / nl * wob, my + ny / nl * wob), ((mx + ex) / 2 - nx / nl * wob * 0.5, (my + ey) / 2 - ny / nl * wob * 0.5), (ex, ey)]
        vein = catmull_rom(ctrl, False, 12)
        paint(card, ImageChops.multiply(line_mask(vein, max(4.4, r * 0.062)), fm), (40, 86, 112, 195), blur=1.2)
        paint(card, ImageChops.multiply(line_mask(vein, max(2.6, r * 0.036)), fm), (86, 152, 178, 200), blur=0.8)
        paint(card, ImageChops.multiply(line_mask([(x - 1.0, y - 1.0) for x, y in vein[:-2]], max(1.4, r * 0.018)), fm), (176, 214, 222, 165), blur=0.5)
        # branch veins
        for bt in (0.42, 0.68):
            ix = int(len(vein) * bt)
            bx, by = vein[ix]
            ba = math.degrees(math.atan2(ey - sy, ex - sx)) + (36 if (k + int(bt * 10)) % 2 else -38)
            bl = r * rng.uniform(0.16, 0.26)
            b1 = (bx + math.cos(math.radians(ba)) * bl, by + math.sin(math.radians(ba)) * bl)
            bmid = ((bx + b1[0]) / 2 + rng.uniform(-5, 5), (by + b1[1]) / 2 + rng.uniform(-5, 5))
            bv = catmull_rom([(bx, by), bmid, b1], False, 8)
            paint(card, ImageChops.multiply(line_mask(bv, max(2.6, r * 0.032)), fm), (46, 96, 122, 180), blur=1.0)
            paint(card, ImageChops.multiply(line_mask(bv, max(1.4, r * 0.016)), fm), (112, 172, 192, 170), blur=0.6)
    # blue speckles along the veins
    for _ in range(16):
        rr = rng.uniform(0.2, 0.9) * r
        aa = math.radians(rng.uniform(a0 + 8, a1 - 8))
        px, py = tx + rr * math.cos(aa), ty + rr * math.sin(aa)
        paint(card, ImageChops.multiply(ellipse_mask(px, py, rng.uniform(1.6, 3.4), rng.uniform(1.4, 2.8)), fm), (48, 92, 114, int(rng.integers(110, 190))), blur=0.7)
    # small craters
    for rr, aa, hr in ((0.46, 2, 6.4), (0.68, 22, 7.2), (0.58, -16, 5.2), (0.84, 8, 4.6)):
        hx, hy = tx + rr * r * math.cos(math.radians(aa)), ty + rr * r * math.sin(math.radians(aa))
        ang = aa * 0.28
        hp = ellipse_poly(hx, hy, hr * 1.15, hr, angle=ang)
        hm = poly_mask(hp)
        paint(card, hm, radial([(0, (58, 82, 92)), (0.5, (98, 122, 126)), (0.84, (162, 174, 158)), (1, (232, 220, 184))], hx - hr * 0.38, hy - hr * 0.42, hr * 2.0, hr * 1.8))
        paint(card, ImageChops.multiply(poly_mask(ellipse_poly(hx + hr * 0.26, hy + hr * 0.32, hr * 0.8, hr * 0.6, angle=ang)), hm), (255, 250, 218, 110), blur=1.6)
        stroke_poly(card, hp, (72, 66, 46), 2.8)
    paint(card, ImageChops.multiply(line_mask(arc_pts(tx, ty, r - 4.5, r - 4.5, a0 + 6, a1 - 6), 3.4), fm), (255, 252, 228, 155), blur=1.6)
    stroke_poly(card, face_poly, INK, 5.2)


def illustrate_royal_bleu_cheese(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 226, 556, r=16.5, crown_s=0.29)
    # three blue-cheese wedges (counts as 3 cheeses)
    royal_contact(layer, 312, 566, 76, 16)
    draw_bleu_wedge(layer, (258, 480), 92, -30, 58, rind=14, seed=11)
    royal_contact(layer, 538, 566, 74, 16)
    draw_bleu_wedge(layer, (584, 480), 92, 120, 212, rind=14, seed=23)
    royal_contact(layer, 428, 574, 96, 18)
    draw_bleu_wedge(layer, (360, 502), 112, -33, 35, rind=15, seed=37)
    # crumbles and blue-veined chunks
    for cx_, cy_, rr, sd in ((306, 564, 9.5, 1), (532, 564, 8.6, 2), (556, 552, 7.4, 3), (286, 574, 6.2, 4)):
        pts = [(cx_ - rr, cy_ + rr * 0.2), (cx_ - rr * 0.5, cy_ - rr * 0.7), (cx_ + rr * 0.6, cy_ - rr * 0.6), (cx_ + rr, cy_ + rr * 0.2), (cx_ + rr * 0.4, cy_ + rr * 0.7), (cx_ - rr * 0.5, cy_ + rr * 0.7)]
        pts = catmull_rom(pts, True, 8)
        cm = poly_mask(pts)
        paint(layer, cm, linear([(0, (255, 250, 226)), (0.6, (240, 228, 184)), (1, (204, 186, 136))], (cx_ - rr, cy_ - rr), (cx_ + rr, cy_ + rr)))
        paint(layer, ImageChops.multiply(ellipse_mask(cx_ - rr * 0.2, cy_ - rr * 0.1, rr * 0.55, rr * 0.32, angle=20), cm), (66, 126, 152, 175), blur=1.4)
        paint(layer, ImageChops.multiply(ellipse_mask(cx_ + rr * 0.3, cy_ + rr * 0.3, rr * 0.4, rr * 0.24, angle=-15), cm), (46, 92, 118, 160), blur=1.2)
        stroke_poly(layer, pts, INK, 3.2)
    for sx, sy, sr in ((246, 336, 6.4), (604, 342, 6.0), (612, 422, 5.2), (296, 392, 5.0), (340, 310, 4.8)):
        draw_sparkle(layer, sx, sy, sr)


# ---------------------------------------------------------------------------
# Royal illustrations: rye bread, pumpernickel, royal rooster
# ---------------------------------------------------------------------------
def draw_rye_stalk(card, base, tip, bend=(0.0, 0.0), scale=1.0, kernels=9, leaves=True):
    """Dark rye ear with long awns (original drawing, adapted wheat-style geometry)."""
    bx, by = base
    tx, ty = tip
    ctrl = [
        (bx, by),
        (bx * 0.58 + tx * 0.42 + bend[0] * 0.35, by * 0.58 + ty * 0.42 + bend[1] * 0.35),
        (bx * 0.25 + tx * 0.75 + bend[0], by * 0.25 + ty * 0.75 + bend[1]),
        (tx, ty),
    ]
    center = catmull_rom(ctrl, False, 18)
    paint(card, line_mask(center, 5.2 * scale), INK)
    paint(card, line_mask(center, 2.9 * scale), (154, 122, 54, 255))
    paint(card, line_mask([(x - 1.0 * scale, y - 0.7 * scale) for x, y in center], 1.2 * scale), (234, 206, 134, 225))
    if leaves:
        for t0, L, ang, side in ((0.20, 76, 206, -1), (0.32, 68, -28, 1)):
            ix = int(len(center) * t0)
            lx, ly = center[ix]
            draw_leaf(card, lx, ly, L * scale, 15 * scale, ang + (12 if side < 0 else -10), c_light=(170, 184, 112), c_dark=(90, 108, 60), outline=INK, ow=3.2, vein=False)
    ear = center[int(len(center) * 0.56):]
    m = len(ear)
    last_tang = 0.0
    for i in range(kernels):
        t = i / max(1, kernels - 1)
        idx = min(m - 1, int(round(t * (m - 1))))
        x, y = ear[idx]
        i0, i1 = max(0, idx - 1), min(m - 1, idx + 1)
        tang = math.degrees(math.atan2(ear[i1][1] - ear[i0][1], ear[i1][0] - ear[i0][0]))
        last_tang = tang
        spread = 8.6 * scale * (1.0 - 0.28 * t)
        for side in (-1, 1):
            kx = x + math.cos(math.radians(tang + 90 * side)) * spread
            ky = y + math.sin(math.radians(tang + 90 * side)) * spread
            ka = tang + 30 * side
            kp = ellipse_poly(kx, ky, 11.6 * scale * (1.0 - 0.26 * t), 5.6 * scale * (1.0 - 0.20 * t), angle=ka)
            km = poly_mask(kp)
            paint(card, km, linear([(0, (248, 222, 152)), (0.45, (220, 178, 96)), (1, (150, 104, 46))], (kx - 8 * scale, ky - 7 * scale), (kx + 8 * scale, ky + 7 * scale)))
            kh = poly_mask(ellipse_poly(kx - 2.2 * scale, ky - 2.6 * scale, 4.6 * scale, 2.2 * scale, angle=ka))
            paint(card, ImageChops.multiply(kh, km), (255, 250, 214, 200), blur=1.2)
            stroke_poly(card, kp, (86, 58, 24), 2.4)
            aa = tang + 22 * side
            alen = (44 + 12 * (1 - t)) * scale
            ap0 = (kx + math.cos(math.radians(aa)) * 5 * scale, ky + math.sin(math.radians(aa)) * 5 * scale)
            ap1 = (kx + math.cos(math.radians(aa)) * alen, ky + math.sin(math.radians(aa)) * alen)
            am = ((ap0[0] + ap1[0]) / 2 + 2 * side * scale, (ap0[1] + ap1[1]) / 2 - 2 * scale)
            paint(card, line_mask(catmull_rom([ap0, am, ap1], False, 8), 1.7 * scale), (204, 172, 100, 215))
    x, y = ear[-1]
    kp = ellipse_poly(x + math.cos(math.radians(last_tang)) * 6 * scale, y + math.sin(math.radians(last_tang)) * 6 * scale, 6.4 * scale, 11.8 * scale, angle=last_tang)
    paint(card, poly_mask(kp), linear([(0, (250, 224, 154)), (1, (160, 112, 48))], (x - 7 * scale, y - 7 * scale), (x + 7 * scale, y + 7 * scale)))
    stroke_poly(card, kp, (86, 58, 24), 2.4)
    a0 = (x + math.cos(math.radians(last_tang)) * 14 * scale, y + math.sin(math.radians(last_tang)) * 14 * scale)
    a1 = (x + math.cos(math.radians(last_tang)) * 56 * scale, y + math.sin(math.radians(last_tang)) * 56 * scale)
    paint(card, line_mask([a0, a1], 1.8 * scale), (204, 172, 100, 215))


def loaf_shape(cx, cy, w, h, angle=0.0, shape="oval", seed=0, n=14):
    raw = []
    for i in range(n):
        a = 2 * math.pi * i / n
        if shape == "rect":
            ca, sa = math.cos(a), math.sin(a)
            rr = 1.0 / (abs(ca) ** 3.4 + abs(sa) ** 3.4) ** (1.0 / 3.4)
            raw.append((ca * w * 0.5 * rr, sa * h * 0.5 * rr))
        else:
            rr = 1.0 + 0.045 * math.sin(3 * a + 0.6 + seed * 1.3)
            raw.append((math.cos(a) * w * 0.52 * rr, math.sin(a) * h * 0.5 * rr))
    raw = rotate_pts(raw, angle)
    return catmull_rom([(cx + x, cy + y) for x, y in raw], True, 10)


def draw_dark_loaf(card, cx, cy, w, h, angle=0.0, seed=0, super_dark=False, shape="oval"):
    """Dark rye / pumpernickel loaf: oval or rounded-rectangle, scored and seeded."""
    if super_dark:
        L, M, D, E, S = (182, 128, 76), (122, 74, 40), (74, 40, 22), (38, 20, 11), (16, 8, 4)
        hi = (238, 188, 130)
        seed_light, seed_dark = (204, 160, 104), (58, 32, 16)
        flour_amt = 0.0
    else:
        L, M, D, E, S = (240, 194, 130), (198, 136, 72), (132, 78, 38), (76, 38, 18), (36, 16, 8)
        hi = (255, 230, 178)
        seed_light, seed_dark = (208, 162, 96), (64, 36, 16)
        flour_amt = 1.0
    pts = loaf_shape(cx, cy, w, h, angle, shape, seed)
    m = poly_mask(pts)
    paint(card, m, linear([(0, L), (0.28, M), (0.6, D), (0.84, E), (1, S)], (cx - 0.52 * w, cy - 0.52 * h), (cx + 0.55 * w, cy + 0.55 * h)))
    paint(card, m, radial([(0, (*hi, 175)), (0.42, (*hi, 66)), (1, (*hi, 0))], cx - 0.20 * w, cy - 0.27 * h, 0.6 * w, 0.55 * h))
    paint(card, m, radial([(0, (*S, 180)), (0.48, (*S, 84)), (1, (*S, 0))], cx + 0.30 * w, cy + 0.34 * h, 0.68 * w, 0.62 * h))
    paint(card, m, linear([(0, (255, 200, 130, 0)), (0.72, (255, 190, 110, 0)), (1, (255, 190, 110, 70))], (0, cy - 0.1 * h), (0, cy + 0.5 * h)))
    rng = np.random.default_rng(seed + 3)
    if flour_amt > 0:
        for fx, fy, frx, fry, fa in ((-0.16, -0.31, 0.27, 0.13, 105), (0.10, -0.20, 0.20, 0.10, 70), (-0.30, -0.12, 0.12, 0.08, 65)):
            paint(card, ImageChops.multiply(ellipse_mask(cx + fx * w, cy + fy * h, frx * w, fry * h), m), (255, 248, 228, fa), blur=11)
        for _ in range(24):
            fx, fy = rng.uniform(-0.42, 0.42), rng.uniform(-0.44, 0.10)
            rr = rng.uniform(1.1, 2.6)
            paint(card, ImageChops.multiply(ellipse_mask(cx + fx * w, cy + fy * h, rr, rr * 0.8), m), (255, 246, 220, int(rng.integers(90, 180))), blur=0.4)
    else:
        # rye meal dusting on pumpernickel
        for _ in range(20):
            fx, fy = rng.uniform(-0.4, 0.4), rng.uniform(-0.42, 0.06)
            rr = rng.uniform(1.2, 2.4)
            paint(card, ImageChops.multiply(ellipse_mask(cx + fx * w, cy + fy * h, rr, rr * 0.8), m), (232, 196, 146, int(rng.integers(60, 130))), blur=0.4)
    # scoring slashes
    a = math.radians(angle)
    ux, uy = math.cos(a), math.sin(a)
    vx, vy = -uy, ux
    for off in (-0.22, 0.0, 0.22):
        p0 = (cx + ux * off * w - vx * 0.24 * h, cy + uy * off * w - vy * 0.24 * h)
        p1 = (cx + ux * off * w + vx * 3, cy + uy * off * w + vy * 3)
        p2 = (cx + ux * off * w + vx * 0.24 * h, cy + uy * off * w + vy * 0.24 * h)
        cs = catmull_rom([p0, p1, p2], False, 8)
        paint(card, ImageChops.multiply(line_mask([(x, y + 4.8) for x, y in cs], 5.6), m), (*hi, 145), blur=1.3)
        paint(card, ImageChops.multiply(line_mask(cs, 8.6), m), (max(0, S[0] + 26), max(0, S[1] + 14), max(0, S[2] + 6), 205), blur=1.1)
        paint(card, ImageChops.multiply(line_mask([(x, y - 3.0) for x, y in cs], 2.6), m), (max(0, S[0] + 10), max(0, S[1] + 4), max(0, S[2] + 1), 160), blur=0.9)
    # crust cracks
    for _ in range(8):
        x0, y0 = rng.uniform(-0.32, 0.32), rng.uniform(-0.28, 0.28)
        p0 = (cx + x0 * w, cy + y0 * h)
        p1 = (p0[0] + rng.uniform(-14, 14), p0[1] + rng.uniform(8, 16))
        paint(card, ImageChops.multiply(line_mask([p0, p1], 2.0), m), (max(0, S[0] + 18), max(0, S[1] + 8), max(0, S[2] + 3), 115), blur=0.6)
    # caraway / rye seeds embedded in the crust
    for i in range(20):
        t = rng.uniform(0, 2 * math.pi)
        rad = math.sqrt(rng.uniform(0.02, 0.82))
        gx = cx + math.cos(t) * rad * 0.42 * w
        gy = cy + math.sin(t) * rad * 0.40 * h
        ga = rng.uniform(0, 180)
        gl = rng.uniform(4.0, 6.6)
        gm = ImageChops.multiply(ellipse_mask(gx, gy, gl, gl * 0.44, angle=ga), m)
        paint(card, gm, (*seed_dark, 220), blur=0.5)
        paint(card, ImageChops.multiply(ellipse_mask(gx - gl * 0.2, gy - gl * 0.18, gl * 0.5, gl * 0.18, angle=ga), m), (*seed_light, 175), blur=0.4)
    # rim highlight + outline
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, 0.43 * w, 0.40 * h, 198, 286), 3.6), m), (*hi, 135), blur=2.0)
    stroke_poly(card, pts, INK, 5.8)


def draw_pumpernickel_slice(card, cx, cy, w, h, angle=-8.0, seed=0):
    """A thick cut slice of pumpernickel: dark crust rim + dense seeded crumb."""
    pts = loaf_shape(cx, cy, w, h, angle, "rect", seed, n=16)
    m = poly_mask(pts)
    paint(card, offset_mask(m, 3 * SS, 5 * SS), (20, 4, 8, 170), blur=5)
    paint(card, m, linear([(0, (130, 86, 48)), (0.34, (84, 48, 26)), (0.7, (48, 25, 13)), (1, (22, 10, 5))], (cx - w * 0.5, cy - h * 0.5), (cx + w * 0.5, cy + h * 0.5)))
    paint(card, m, radial([(0, (240, 186, 124, 155)), (0.45, (224, 164, 100, 46)), (1, (214, 154, 94, 0))], cx - w * 0.22, cy - h * 0.26, w * 0.5, h * 0.5))
    stroke_poly(card, pts, INK, 5.4)
    inner_pts = loaf_shape(cx + 1.5, cy + 2.5, w * 0.80, h * 0.74, angle, "rect", seed + 2, n=16)
    im_ = poly_mask(inner_pts)
    paint(card, im_, linear([(0, (132, 86, 48)), (0.35, (96, 58, 32)), (0.7, (66, 39, 21)), (1, (38, 22, 12))], (cx - w * 0.36, cy - h * 0.32), (cx + w * 0.36, cy + h * 0.38)))
    paint(card, im_, radial([(0, (210, 162, 106, 125)), (0.5, (194, 144, 90, 38)), (1, (184, 134, 82, 0))], cx - w * 0.2, cy - h * 0.2, w * 0.5, h * 0.5))
    paint(card, im_, radial([(0, (24, 12, 6, 145)), (0.5, (28, 14, 7, 70)), (1, (30, 16, 8, 0))], cx + w * 0.2, cy + h * 0.24, w * 0.5, h * 0.5))
    stroke_poly(card, inner_pts, (28, 14, 7), 3.6)
    rng = np.random.default_rng(seed + 33)
    for _ in range(32):
        gx = cx + rng.uniform(-0.34, 0.34) * w
        gy = cy + rng.uniform(-0.30, 0.30) * h
        grx = rng.uniform(2.6, 5.4)
        gry = rng.uniform(1.4, 2.5)
        ang = rng.uniform(0, 180)
        kind = rng.random()
        colr = (208, 166, 110, 225) if kind < 0.55 else ((170, 122, 74, 220) if kind < 0.8 else (62, 36, 18, 225))
        paint(card, ImageChops.multiply(ellipse_mask(gx, gy, grx, gry, angle=ang), im_), colr, blur=0.5)
        if kind < 0.55:
            paint(card, ImageChops.multiply(ellipse_mask(gx - 0.8, gy - 0.8, grx * 0.5, gry * 0.45, angle=ang), im_), (255, 238, 202, 165), blur=0.4)
    for _ in range(7):
        hx = cx + rng.uniform(-0.26, 0.26) * w
        hy = cy + rng.uniform(-0.22, 0.22) * h
        hr = rng.uniform(2.4, 4.6)
        paint(card, ImageChops.multiply(ellipse_mask(hx, hy, hr, hr * 0.82), im_), (28, 14, 7, 195), blur=0.6)
        paint(card, ImageChops.multiply(ellipse_mask(hx - hr * 0.3, hy - hr * 0.3, hr * 0.45, hr * 0.36), im_), (170, 122, 74, 110), blur=0.5)
    paint(card, ImageChops.multiply(line_mask(arc_pts(cx, cy, w * 0.44, h * 0.44, 198, 286), 3.6), m), (250, 214, 160, 140), blur=1.6)


def _loose_grain(card, gx, gy, ga=18.0, gl=6.0, warm=True):
    paint(card, ellipse_mask(gx + 1.0, gy + 1.6, gl, 2.9, angle=ga), (18, 6, 8, 140), blur=1.4)
    if warm:
        stops = [(0, (250, 222, 160)), (0.5, (208, 164, 92)), (1, (140, 92, 40))]
    else:
        stops = [(0, (238, 204, 148)), (0.5, (184, 138, 78)), (1, (110, 68, 30))]
    paint(card, ellipse_mask(gx, gy, gl, 2.9, angle=ga), radial(stops, gx - 2, gy - 2, 9, 6))
    stroke_ellipse(card, gx, gy, gl, 2.9, (74, 44, 18), 1.8)


def illustrate_royal_rye_bread(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 226, 556, r=17.0, crown_s=0.30)
    # rye stalks behind the loaves
    draw_rye_stalk(layer, (576, 560), (516, 360), bend=(-14, -4), scale=1.0, kernels=9)
    draw_rye_stalk(layer, (600, 566), (556, 336), bend=(4, -6), scale=1.06, kernels=10)
    draw_rye_stalk(layer, (616, 560), (608, 364), bend=(16, -2), scale=0.96, kernels=9)
    # two dark rye loaves (counts as 2 breads)
    royal_contact(layer, 332, 516, 76, 15)
    draw_dark_loaf(layer, 320, 456, 170, 124, angle=-12, seed=seed, super_dark=False, shape="oval")
    royal_contact(layer, 468, 570, 118, 18)
    draw_dark_loaf(layer, 462, 494, 264, 154, angle=-5, seed=seed + 3, super_dark=False, shape="oval")
    draw_crown(layer, 462, 404, s=0.68, tilt=-5.0)
    for gx, gy, ga, gl in ((314, 566, 20, 6.4), (330, 572, -12, 5.6), (566, 568, 26, 6.0), (588, 560, -18, 5.4), (264, 570, 10, 5.2), (600, 570, 30, 5.0)):
        _loose_grain(layer, gx, gy, ga, gl, warm=True)
    draw_leaf(layer, 574, 576, 38, 18, -150, c_light=(170, 190, 100), c_dark=(78, 104, 46), ow=2.8)
    for sx, sy, sr in ((256, 330, 6.0), (608, 342, 5.6), (302, 398, 4.8), (640, 440, 5.0), (350, 316, 4.8)):
        draw_sparkle(layer, sx, sy, sr)


def illustrate_royal_pumpernickel_bread(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 228, 556, r=16.5, crown_s=0.29)
    draw_rye_stalk(layer, (574, 560), (520, 366), bend=(-12, -4), scale=1.0, kernels=9)
    draw_rye_stalk(layer, (600, 566), (560, 338), bend=(4, -6), scale=1.05, kernels=10)
    draw_rye_stalk(layer, (616, 560), (612, 364), bend=(14, -2), scale=0.94, kernels=9)
    # three very dark pumpernickel loaves (counts as 3 breads): two whole + one cut loaf with a slice
    royal_contact(layer, 330, 512, 72, 14)
    draw_dark_loaf(layer, 318, 452, 158, 120, angle=-10, seed=seed + 1, super_dark=True, shape="oval")
    royal_contact(layer, 546, 510, 70, 14)
    draw_dark_loaf(layer, 544, 456, 156, 110, angle=8, seed=seed + 2, super_dark=True, shape="rect")
    royal_contact(layer, 478, 568, 96, 16)
    draw_dark_loaf(layer, 476, 510, 208, 120, angle=4, seed=seed + 3, super_dark=True, shape="rect")
    royal_contact(layer, 352, 572, 56, 11)
    draw_pumpernickel_slice(layer, 348, 520, 122, 104, angle=-9, seed=seed + 5)
    draw_crown(layer, 476, 438, s=0.66, tilt=5.0)
    for gx, gy, ga, gl in ((282, 570, 16, 5.6), (298, 562, -22, 5.0), (556, 574, 24, 5.8), (582, 566, -14, 5.2), (440, 574, 8, 5.0), (600, 572, 28, 5.0)):
        _loose_grain(layer, gx, gy, ga, gl, warm=False)
    for sx, sy, sr in ((254, 332, 5.8), (606, 344, 5.6), (640, 444, 4.8), (306, 392, 4.6), (352, 316, 4.6)):
        draw_sparkle(layer, sx, sy, sr)


# --- Royal rooster + small hen ---------------------------------------------
def draw_royal_bird(card, cx, cy, s=1.0, royal=True):
    """Original storybook rooster/hen drawn from local coordinates and scaled.
    Royal rooster: crimson-gold body, gold hackles, long teal/emerald/gold tail plumes, gold crown.
    Small hen: warm golden-brown, cream hackles, shorter tail.
    """
    def tp(x, y):
        return (cx + x * s, cy + y * s)

    def T(pts):
        return [(cx + x * s, cy + y * s) for x, y in pts]

    ow = max(2.2, 5.6 * s)
    if royal:
        body_stops = [(0, (252, 142, 94)), (0.26, (226, 96, 60)), (0.56, (180, 56, 42)), (0.8, (122, 28, 26)), (1, (74, 12, 14))]
        wing_stops = [(0, (228, 114, 72)), (0.4, (176, 68, 44)), (0.78, (114, 32, 26)), (1, (70, 14, 16))]
        head_stops = [(0, (255, 172, 112)), (0.4, (238, 118, 72)), (0.76, (188, 70, 46)), (1, (122, 32, 26))]
        body_hi, body_sh = (255, 226, 168), (48, 8, 10)
        scallop_hi, scallop_sh = (255, 230, 178), (64, 14, 12)
        hackle_light, hackle_dark = (255, 240, 178), (224, 170, 84)
        hackle2_light, hackle2_dark = (248, 220, 146), (198, 138, 62)
        comb_stops = [(0, (255, 124, 94)), (0.35, (238, 78, 60)), (0.72, (186, 40, 42)), (1, (114, 18, 24))]
        wattle_stops = [(0, (252, 112, 84)), (0.4, (226, 64, 52)), (1, (130, 18, 26))]
        leg_stops = [(0, (255, 216, 110)), (0.5, (240, 174, 60)), (1, (170, 104, 28))]
        plumes = [
            ((88, -34), (212, -176), (24, -16), 40, "teal"),
            ((92, -22), (228, -116), (30, -8), 44, "teal"),
            ((94, -8), (228, -64), (30, 0), 42, "gold"),
            ((92, 6), (214, -14), (26, 8), 38, "emerald"),
            ((86, 20), (188, 34), (20, 8), 34, "gold"),
            ((78, 32), (150, 62), (14, 8), 28, "teal"),
        ]
    else:
        body_stops = [(0, (252, 200, 132)), (0.28, (228, 162, 90)), (0.6, (184, 112, 56)), (0.84, (126, 66, 30)), (1, (80, 36, 16))]
        wing_stops = [(0, (236, 174, 104)), (0.42, (188, 120, 62)), (0.8, (126, 68, 32)), (1, (76, 36, 16))]
        head_stops = [(0, (255, 216, 152)), (0.42, (236, 180, 112)), (0.78, (186, 122, 62)), (1, (120, 64, 28))]
        body_hi, body_sh = (255, 242, 206), (48, 24, 8)
        scallop_hi, scallop_sh = (255, 244, 214), (70, 34, 12)
        hackle_light, hackle_dark = (255, 242, 202), (216, 176, 112)
        hackle2_light, hackle2_dark = (246, 222, 162), (192, 140, 72)
        comb_stops = [(0, (252, 122, 90)), (0.35, (232, 76, 58)), (0.72, (178, 40, 38)), (1, (110, 20, 24))]
        wattle_stops = [(0, (250, 112, 82)), (0.4, (224, 62, 50)), (1, (128, 18, 26))]
        leg_stops = [(0, (255, 212, 106)), (0.5, (238, 170, 58)), (1, (168, 102, 28))]
        plumes = [
            ((86, -26), (166, -84), (18, -10), 34, "teal"),
            ((90, -12), (176, -42), (22, -4), 36, "emerald"),
            ((90, 2), (168, -6), (20, 4), 32, "gold"),
            ((84, 16), (146, 24), (14, 6), 28, "teal"),
            ((76, 28), (122, 46), (10, 6), 24, "emerald"),
        ]
    tone_map = {
        "teal": ((116, 210, 190), (28, 128, 132), (8, 52, 64)),
        "emerald": ((156, 212, 146), (54, 132, 90), (16, 58, 40)),
        "gold": ((255, 234, 154), (226, 170, 76), (116, 64, 20)),
    }

    # ---- tail plumes (behind everything) ----
    for base, tip, bend, width, tone in plumes:
        tt = tone_map[tone]
        draw_tail_feather(card, tp(*base), tp(*tip), (bend[0] * s, bend[1] * s), width * s, cl=tt[0], cm=tt[1], cd=tt[2])

    # ---- neck (behind body) ----
    neck_poly, _ = ribbon_poly([(-62, -30), (-94, -56), (-126, -82), (-152, -104)], [112, 94, 74, 58], steps=10)
    neck_poly = T(neck_poly)
    nm = poly_mask(neck_poly)
    paint(card, nm, linear(body_stops, tp(-160, -130), tp(-30, 10)))
    paint(card, nm, radial([(0, (*body_hi, 165)), (0.5, (*body_hi, 52)), (1, (*body_hi, 0))], tp(-132, -84)[0], tp(-132, -84)[1], 56 * s, 56 * s))
    stroke_poly(card, neck_poly, INK, 5.5 * s)

    # ---- body ----
    body_local = [(-112, 2), (-114, 44), (-90, 74), (-48, 92), (10, 98), (60, 88), (94, 60), (108, 22), (98, -20), (66, -44), (12, -52), (-40, -46), (-82, -30)]
    body_pts = catmull_rom(T(body_local), True, 12)
    bm = poly_mask(body_pts)
    paint(card, bm, linear(body_stops, tp(-86, -54), tp(96, 96)))
    paint(card, bm, radial([(0, (*body_hi, 182)), (0.45, (*body_hi, 66)), (1, (*body_hi, 0))], tp(-58, -24)[0], tp(-58, -24)[1], 128 * s, 110 * s))
    paint(card, bm, radial([(0, (*body_sh, 172)), (0.5, (*body_sh, 80)), (1, (*body_sh, 0))], tp(72, 70)[0], tp(72, 70)[1], 128 * s, 104 * s))
    # feather scallops
    for row, (yy, x0, x1) in enumerate(((-28, -98, 76), (8, -104, 86), (42, -102, 84), (74, -94, 76), (100, -80, 62))):
        n = 5
        for k in range(n):
            xx = x0 + (x1 - x0) * k / (n - 1) + (12 if row % 2 else 0)
            arc = T(arc_pts(xx, yy, 15, 11, 12, 168))
            paint(card, ImageChops.multiply(line_mask(arc, 2.7 * s), bm), (*scallop_hi, 95), blur=0.7)
            arc2 = T(arc_pts(xx, yy + 3.0, 15, 11, 12, 168))
            paint(card, ImageChops.multiply(line_mask(arc2, 2.7 * s), bm), (*scallop_sh, 88), blur=0.7)
    stroke_poly(card, body_pts, INK, 5.8 * s)

    # ---- wing ----
    wing_local = [(-38, -36), (10, -34), (66, -16), (110, 16), (114, 48), (80, 68), (32, 64), (-16, 44), (-44, 10), (-52, -18)]
    wing_pts = catmull_rom(T(wing_local), True, 12)
    wm = poly_mask(wing_pts)
    paint(card, wm, linear(wing_stops, tp(-48, -36), tp(100, 66)))
    paint(card, wm, radial([(0, (*body_hi, 150)), (0.44, (*body_hi, 54)), (1, (*body_hi, 0))], tp(-20, -8)[0], tp(-20, -8)[1], 82 * s, 64 * s))
    for row, (yy, x0, x1) in enumerate(((-12, -32, 98), (16, -36, 102), (44, -34, 94))):
        n = 5
        for k in range(n):
            xx = x0 + (x1 - x0) * k / (n - 1) + (10 if row % 2 else 0)
            arc = T(arc_pts(xx, yy, 13, 10, 15, 165))
            paint(card, ImageChops.multiply(line_mask(arc, 2.9 * s), wm), (*scallop_hi, 108), blur=0.7)
            arc2 = T(arc_pts(xx, yy + 3.0, 13, 10, 15, 165))
            paint(card, ImageChops.multiply(line_mask(arc2, 2.9 * s), wm), (*scallop_sh, 100), blur=0.7)
    stroke_poly(card, wing_pts, INK, 5.2 * s)

    # ---- hackle feathers around the neck ----
    hackles = [
        ((-168, -78), 54, 23, 104, hackle2_light, hackle2_dark),
        ((-158, -92), 62, 25, 62, hackle_light, hackle_dark),
        ((-146, -96), 60, 24, 48, hackle_light, hackle_dark),
        ((-136, -84), 58, 24, 70, hackle_light, hackle_dark),
        ((-150, -72), 56, 24, 82, hackle_light, hackle_dark),
        ((-128, -68), 54, 23, 88, hackle_light, hackle_dark),
        ((-110, -56), 50, 22, 96, hackle_light, hackle_dark),
        ((-144, -58), 46, 20, 108, hackle2_light, hackle2_dark),
        ((-122, -44), 48, 21, 100, hackle2_light, hackle2_dark),
    ]
    for (bx, by), ln, wd, ang, cl, cd in hackles:
        p = tp(bx, by)
        draw_leaf(card, p[0], p[1], ln * s, wd * s, ang, c_light=cl, c_dark=cd, outline=(88, 52, 24), ow=max(1.8, 2.8 * s), vein=False)

    # ---- head ----
    hx, hy = -158, -112
    head_pts = T(ellipse_poly(hx, hy, 41, 39))
    hm = poly_mask(head_pts)
    paint(card, hm, linear(head_stops, tp(hx - 38, hy - 38), tp(hx + 38, hy + 38)))
    paint(card, hm, radial([(0, (*body_hi, 185)), (0.46, (*body_hi, 60)), (1, (*body_hi, 0))], tp(hx - 16, hy - 16)[0], tp(hx - 16, hy - 16)[1], 42 * s, 38 * s))
    paint(card, hm, radial([(0, (*body_sh, 135)), (0.6, (*body_sh, 50)), (1, (*body_sh, 0))], tp(hx + 26, hy + 26)[0], tp(hx + 26, hy + 26)[1], 46 * s, 42 * s))
    stroke_poly(card, head_pts, INK, 5.8 * s)

    # ---- comb ----
    comb_local = [(-186, -138), (-192, -158), (-182, -176), (-169, -170), (-165, -192), (-150, -188), (-142, -204), (-127, -193), (-116, -198), (-112, -176), (-122, -156), (-132, -142), (-156, -134)]
    comb_pts = catmull_rom(T(comb_local), True, 10)
    cm = poly_mask(comb_pts)
    paint(card, cm, linear(comb_stops, tp(-190, -204), tp(-116, -136)))
    paint(card, cm, radial([(0, (255, 204, 162, 170)), (0.5, (255, 166, 126, 46)), (1, (255, 156, 116, 0))], tp(-164, -178)[0], tp(-164, -178)[1], 38 * s, 28 * s))
    stroke_poly(card, comb_pts, INK, 4.8 * s)

    # ---- beak ----
    upper = catmull_rom(T([(-184, -122), (-210, -119), (-232, -112), (-245, -106), (-230, -103), (-206, -105), (-184, -107)]), True, 8)
    paint(card, poly_mask(upper), linear([(0, (255, 212, 104)), (0.5, (244, 176, 60)), (1, (176, 106, 28))], tp(-245, -112), tp(-184, -100)))
    stroke_poly(card, upper, INK, 4.0 * s)
    lower = catmull_rom(T([(-184, -105), (-206, -101), (-226, -98), (-214, -91), (-192, -91), (-180, -97)]), True, 8)
    paint(card, poly_mask(lower), linear([(0, (234, 166, 62)), (1, (146, 86, 24))], tp(-230, -102), tp(-180, -92)))
    stroke_poly(card, lower, INK, 3.6 * s)
    paint(card, ellipse_mask(*tp(-205, -114), 2.1 * s, 1.7 * s), (84, 46, 16, 235))

    # ---- wattle ----
    wattle = catmull_rom(T([(-186, -96), (-195, -86), (-198, -68), (-190, -57), (-179, -65), (-176, -84), (-179, -96)]), True, 8)
    wm2 = poly_mask(wattle)
    paint(card, wm2, linear(wattle_stops, tp(-198, -96), tp(-176, -58)))
    paint(card, ImageChops.multiply(ellipse_mask(*tp(-191, -76), 5 * s, 8 * s, angle=14), wm2), (255, 198, 158, 130), blur=1.8 * s)
    stroke_poly(card, wattle, INK, 4.0 * s)

    # ---- eye ----
    ex_, ey_ = tp(-174, -121)
    paint(card, ellipse_mask(ex_, ey_, 12.0 * s, 12.0 * s), (172, 104, 44, 255))
    paint(card, ellipse_mask(ex_, ey_, 10.6 * s, 10.6 * s), (78, 40, 18, 255))
    paint(card, ellipse_mask(ex_, ey_, 8.8 * s, 8.8 * s), (24, 14, 10, 255))
    paint(card, ellipse_mask(ex_ - 3.0 * s, ey_ - 3.2 * s, 3.4 * s, 3.0 * s), (255, 248, 228, 250))
    paint(card, ellipse_mask(ex_ + 2.6 * s, ey_ + 2.8 * s, 1.5 * s, 1.3 * s), (255, 224, 170, 170))
    brow = catmull_rom(T([(-188, -134), (-176, -140), (-162, -138)]), False, 8)
    paint(card, line_mask(brow, 4.2 * s), INK)
    paint(card, line_mask([(x, y - 1.0 * s) for x, y in brow], 2.0 * s), (244, 204, 138, 235))

    # ---- legs, spurs, feet ----
    for (lx, ly, fx, fy, spread) in ((-28, 92, -40, 126, 1), (14, 96, 24, 128, -1)):
        leg = catmull_rom([(lx, ly), ((lx + fx) / 2 + 2, (ly + fy) / 2), (fx, fy)], False, 8)
        leg = T(leg)
        paint(card, line_mask(leg, 13.0 * s), INK)
        paint(card, line_mask(leg, 8.0 * s), linear(leg_stops, leg[0], leg[-1]))
        paint(card, line_mask([(x - 1.6 * s, y) for x, y in leg], 2.6 * s), (255, 232, 150, 190))
        for t in (0.35, 0.62):
            kx = lx + (fx - lx) * t
            ky = ly + (fy - ly) * t
            kp = T([(kx - 5, ky), (kx + 5, ky + 2)])
            paint(card, line_mask(kp, 1.8 * s), (150, 88, 24, 170))
        if royal:
            # rooster spur pointing back/up from the heel
            spur = T([(fx + 2, fy - 2), (fx + 12, fy - 8), (fx + 21, fy - 16)])
            paint(card, line_mask(spur, 8.0 * s), INK)
            paint(card, line_mask(spur, 4.6 * s), linear([(0, (255, 236, 158)), (1, (176, 110, 36))], spur[0], spur[-1]))
            paint(card, line_mask(T([(fx + 6, fy - 5), (fx + 18, fy - 13)]), 1.8 * s), (255, 250, 214, 190))
        toes = [
            [(fx, fy), (fx - 22 * spread + 4, fy + 8), (fx - 36 * spread + 8, fy + 11)],
            [(fx, fy), (fx - 4, fy + 9), (fx - 6, fy + 17)],
            [(fx, fy), (fx + 20 * spread - 4, fy + 8), (fx + 34 * spread - 8, fy + 11)],
            [(fx, fy), (fx + 11 * spread, fy - 2), (fx + 22 * spread, fy - 2)],
        ]
        for toe in toes:
            tc = catmull_rom(T(toe), False, 8)
            paint(card, line_mask(tc, 10.0 * s), INK)
            paint(card, line_mask(tc, 5.6 * s), linear(leg_stops, tc[0], tc[-1]))
            paint(card, line_mask([(x, y - 1.2 * s) for x, y in tc[:-2]], 1.8 * s), (255, 234, 156, 180))
            en = tc[-1]
            paint(card, ellipse_mask(en[0], en[1] + 1.0 * s, 2.4 * s, 2.4 * s), (52, 34, 18, 255))

    # ---- royal crown perched on the rooster's head ----
    if royal:
        cxp, cyp = tp(-150, -150)
        # little shadow on the head
        paint(card, ellipse_mask(cxp + 3 * s, cyp + 12 * s, 30 * s, 10 * s), (40, 12, 8, 110), blur=3.0 * s)
        draw_crown(card, cxp, cyp, s=0.76, tilt=-11.0, shadow=True)


def illustrate_royal_rooster(layer, good, seed):
    backdrop_royal(layer, seed)
    draw_royal_cushion(layer)
    draw_sheriff_star(layer, 594, 556, r=17.0, crown_s=0.30)
    # small hen (second chicken, counts as 2 chickens)
    royal_contact(layer, 272, 570, 62, 14)
    draw_royal_bird(layer, 258, 500, s=0.52, royal=False)
    # grand crowned royal rooster
    royal_contact(layer, 448, 570, 104, 18)
    draw_royal_bird(layer, 456, 440, s=0.92, royal=True)
    for sx, sy, sr in ((268, 300, 6.6), (606, 300, 6.2), (654, 404, 5.4), (240, 392, 5.0), (588, 470, 5.0), (330, 236, 5.2)):
        draw_sparkle(layer, sx, sy, sr)


ILLUSTRATORS = {
    "apple": illustrate_apple,
    "cheese": illustrate_cheese,
    "bread": illustrate_bread,
    "chicken": illustrate_chicken,
    "pepper": illustrate_pepper,
    "mead": illustrate_mead,
    "silk": illustrate_silk,
    "crossbow": illustrate_crossbow,
    "green_apple": illustrate_royal_green_apple,
    "golden_apple": illustrate_royal_golden_apple,
    "gouda_cheese": illustrate_royal_gouda_cheese,
    "bleu_cheese": illustrate_royal_bleu_cheese,
    "rye_bread": illustrate_royal_rye_bread,
    "pumpernickel_bread": illustrate_royal_pumpernickel_bread,
    "royal_rooster": illustrate_royal_rooster,
}


# ---------------------------------------------------------------------------
# Goods data
# ---------------------------------------------------------------------------
GOODS = {
    "apple": dict(zh="苹果", en="APPLE", value=2, penalty=2, kind="legal", flavor="果园晨露，集市上的寻常好货"),
    "cheese": dict(zh="奶酪", en="CHEESE", value=3, penalty=2, kind="legal", flavor="牧人手工，醇香满轮"),
    "bread": dict(zh="面包", en="BREAD", value=3, penalty=2, kind="legal", flavor="炉火新烤，麦香扑鼻"),
    "chicken": dict(zh="鸡肉", en="CHICKEN", value=4, penalty=2, kind="legal", flavor="农家散养，肥美鲜嫩"),
    "pepper": dict(zh="胡椒", en="PEPPER", value=6, penalty=4, kind="contraband", flavor="远渡重洋，暗巷里的黑金"),
    "mead": dict(zh="蜜酒", en="MEAD", value=7, penalty=4, kind="contraband", flavor="蜂蜜酿成，醉倒守夜人"),
    "silk": dict(zh="丝绸", en="SILK", value=8, penalty=4, kind="contraband", flavor="东方织锦，寸缕寸金"),
    "crossbow": dict(zh="强弩", en="CROSSBOW", value=9, penalty=4, kind="contraband", flavor="私铸军械，绝非寻常商货"),
    # ---- Royal Goods (皇家货物) — all contraband; each counts as N legal goods ----
    "green_apple": dict(zh="青苹果", en="GREEN APPLE", value=4, penalty=3, kind="royal", royal=True, counts=2, equiv_zh="苹果", counts_en="COUNTS AS 2 APPLES", flavor="御苑青果，清甜亦违禁"),
    "golden_apple": dict(zh="金苹果", en="GOLDEN APPLE", value=6, penalty=4, kind="royal", royal=True, counts=3, equiv_zh="苹果", counts_en="COUNTS AS 3 APPLES", flavor="金果盈枝，王室珍馐"),
    "gouda_cheese": dict(zh="古达奶酪", en="GOUDA CHEESE", value=6, penalty=4, kind="royal", royal=True, counts=2, equiv_zh="奶酪", counts_en="COUNTS AS 2 CHEESES", flavor="红蜡封香，王家窖藏"),
    "bleu_cheese": dict(zh="蓝纹奶酪", en="BLEU CHEESE", value=9, penalty=5, kind="royal", royal=True, counts=3, equiv_zh="奶酪", counts_en="COUNTS AS 3 CHEESES", flavor="蓝纹如玺，浓郁矜贵"),
    "rye_bread": dict(zh="黑麦面包", en="RYE BREAD", value=6, penalty=4, kind="royal", royal=True, counts=2, equiv_zh="面包", counts_en="COUNTS AS 2 BREADS", flavor="黑麦沉香，御厨特供"),
    "pumpernickel_bread": dict(zh="裸麦面包", en="PUMPERNICKEL BREAD", value=9, penalty=5, kind="royal", royal=True, counts=3, equiv_zh="面包", counts_en="COUNTS AS 3 BREADS", flavor="裸麦醇厚，皇家专享"),
    "royal_rooster": dict(zh="皇家公鸡", en="ROYAL ROOSTER", value=8, penalty=4, kind="royal", royal=True, counts=2, equiv_zh="鸡肉", counts_en="COUNTS AS 2 CHICKENS", flavor="金冠昂首，御苑司晨"),
}

ROYAL_KEYS = [k for k, v in GOODS.items() if v.get("royal")]


# ---------------------------------------------------------------------------
# Card renderer
# ---------------------------------------------------------------------------
def draw_faction_ribbon(card, kind: str):
    pal = PAL[kind]
    legal = kind == "legal"
    zh = "合法货物" if legal else "违禁货物"
    en = "LEGAL GOODS" if legal else "CONTRABAND"
    x0, x1 = 140, 660
    y0, y1 = 924, 1004
    cy = (y0 + y1) / 2.0
    tails = [
        [(x0, 938), (94, 938), (114, cy), (94, 994), (x0, 994)],
        [(x1, 938), (706, 938), (686, cy), (706, 994), (x1, 994)],
    ]
    # shadow
    sh = blank_mask()
    sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle(B(x0, y0, x1, y1), radius=9 * SS, fill=255)
    for t in tails:
        sd.polygon([P(*p) for p in t], fill=255)
    paint(card, offset_mask(sh, 0, 6 * SS), (24, 14, 8, 115), blur=6)
    for t in tails:
        paint(card, poly_mask(t), linear([(0, pal["tail_top"]), (0.55, pal["tail_mid"]), (1, pal["tail_bot"])], (0, 938), (0, 994)))
        stroke_poly(card, t, INK, 5.0)
        stroke_poly(card, t, GOLD, 2.0)
    for f in ([(x0, 986), (x0, 994), (x0 - 12, 994)], [(x1, 986), (x1, 994), (x1 + 12, 994)]):
        paint(card, poly_mask(f), (18, 9, 5, 150))
    # body
    bm = rrect_mask(x0, y0, x1, y1, 9)
    paint(card, bm, linear([(0, pal["ban_top"]), (0.48, pal["ban_mid"]), (1, pal["ban_bot"])], (0, y0), (0, y1)))
    paint(card, bm, linear([(0, (255, 255, 244, 52)), (0.3, (255, 255, 244, 12)), (0.55, (255, 255, 244, 0))], (0, y0), (0, y0 + 46)))
    paint(card, bm, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 60))], 400, cy, 280, 46))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(x0, y0, x1, y1, 9, 5.2), gold)
    paint(card, rrect_ring(x0 - 1.6, y0 - 1.6, x1 + 1.6, y1 + 1.6, 10.6, 1.7), (22, 13, 8, 235))
    paint(card, rrect_ring(x0 + 6.8, y0 + 6.8, x1 - 6.8, y1 - 6.8, 4.0, 1.1), (252, 232, 160, 115))
    # content layout
    icon_w = 28.0
    zw = text_width(zh, "kai", 46)
    ew = text_width(en, "latin", 25, 2.9)
    g1, g2, g3 = 10.0, 13.0, 13.0
    total = icon_w + g1 + zw + g2 + 8.0 + g3 + ew
    x = 400.0 - total / 2.0
    draw_ribbon_icon(card, x + icon_w / 2.0, cy + 0.5, legal, icon_w)
    x += icon_w + g1
    txt_fill = linear([(0, (255, 251, 230)), (0.5, (252, 236, 188)), (1, (236, 208, 138))], (0, 938), (0, 992))
    draw_text(card, zh, "kai", 46, x + zw / 2.0, cy + 0.5, fill=txt_fill, stroke=2.4, stroke_fill=(24, 13, 7), shadow=(1.6, 2.5, (14, 7, 4, 165), 1.6))
    x += zw + g2
    draw_diamond(card, x + 4.0, cy, 4.8, GOLD_LIGHT, INK, 1.3)
    x += 8.0 + g3
    draw_text(card, en, "latin", 25, x + ew / 2.0, cy, fill=txt_fill, tracking=2.9, stroke=1.6, stroke_fill=(24, 13, 7), shadow=(1.4, 2.1, (14, 7, 4, 150), 1.4))


def draw_ribbon_icon(card, cx, cy, legal: bool, size: float):
    if legal:
        stem = catmull_rom([(cx - 10, cy + 11), (cx - 2, cy + 2), (cx + 9, cy - 9)], False, 8)
        paint(card, line_mask(stem, 3.2), (44, 56, 22, 255))
        paint(card, line_mask(stem, 1.7), (208, 190, 100, 255))
        for lx, ly, ang, ln, wd in ((cx - 7.5, cy + 7.0, -152, 13, 7.6), (cx + 0.5, cy - 0.5, -42, 13, 7.6), (cx + 7.5, cy - 7.5, -118, 12, 7.0), (cx - 3.5, cy + 2.5, 152, 11, 6.6)):
            draw_leaf(card, lx, ly, ln, wd, ang, c_light=(206, 214, 128), c_dark=(112, 134, 58), outline=(32, 40, 16), ow=1.9, vein=False)
    else:
        # gold padlock
        arc = arc_pts(cx, cy - 3.5, 8.2, 9.4, 180, 360)
        paint(card, line_mask(arc, 5.0), (34, 18, 8, 255))
        paint(card, line_mask(arc, 2.8), gold_fill(cx - 10, cy - 14, cx + 10, cy + 4))
        body = rrect_mask(cx - 11.5, cy - 2.5, cx + 11.5, cy + 14.0, 4.2)
        paint(card, body, gold_fill(cx - 12, cy - 2, cx + 12, cy + 14))
        paint(card, body, linear([(0, (255, 252, 224, 120)), (0.4, (255, 252, 224, 0))], (cx - 10, cy - 2), (cx + 4, cy + 12)))
        paint(card, rrect_ring(cx - 11.5, cy - 2.5, cx + 11.5, cy + 14.0, 4.2, 2.3), (34, 18, 8, 255))
        paint(card, ellipse_mask(cx, cy + 5.0, 2.7, 2.7), (38, 20, 9, 255))
        paint(card, poly_mask([(cx - 1.7, cy + 6.0), (cx + 1.7, cy + 6.0), (cx + 2.6, cy + 11.0), (cx - 2.6, cy + 11.0)]), (38, 20, 9, 255))


def draw_flavor(card, good, kind: str):
    txt = good["flavor"]
    tw = text_width(txt, "kai", 28)
    cy = 1038.0
    draw_text(card, txt, "kai", 28, 400, cy + 0.5, fill=(104, 77, 43), shadow=(0.8, 1.4, (255, 248, 224, 115), 0.5))
    for s in (-1, 1):
        x = 400 + s * (tw / 2.0 + 26.0)
        draw_diamond(card, x, cy, 4.4, (202, 154, 62), (92, 60, 24), 1.2)
        p0 = (x + s * 11, cy)
        p1 = (x + s * 38, cy)
        paint(card, line_mask([p0, p1], 1.5), (148, 112, 60, 160))
        paint(card, ellipse_mask(p1[0], p1[1], 1.8, 1.8), (148, 112, 60, 190))


def draw_parchment_corner_sprays(card, kind: str):
    pal = PAL[kind]
    for sx, sy, ang in ((70, 1048, -38), (730, 1048, 218)):
        stem = catmull_rom([(sx, sy), (sx + 22 * math.cos(math.radians(ang)), sy + 22 * math.sin(math.radians(ang))),
                            (sx + 46 * math.cos(math.radians(ang - 18)), sy + 46 * math.sin(math.radians(ang - 18)))], False, 8)
        paint(card, line_mask(stem, 2.6), (138, 96, 38, 220))
        paint(card, line_mask(stem, 1.2), (238, 200, 104, 220))
        for i, (t, da, ln) in enumerate(((0.35, -58, 17), (0.62, 52, 17), (0.9, -34, 15))):
            bx = sx + (46 * t + 8) * math.cos(math.radians(ang - 12 * t))
            by = sy + (46 * t + 8) * math.sin(math.radians(ang - 12 * t))
            draw_leaf(card, bx, by, ln, 9.0, ang + da, c_light=(238, 208, 120), c_dark=(168, 118, 44), outline=(84, 54, 22), ow=1.7, vein=False)
        paint(card, ellipse_mask(sx + 8 * math.cos(math.radians(ang + 90)), sy + 8 * math.sin(math.radians(ang + 90)), 2.6, 2.6), (180, 130, 52, 235))


def draw_arch_frame_and_illustration(card, good, seed: int):
    kind = good["kind"]
    pal = PAL[kind]
    # drop shadow under arch
    paint(card, offset_mask(arch_mask(86, 182, 714, 666, 364), 0, 8 * SS), (30, 18, 10, 125), blur=8)
    # illustration layer, clipped to the arch interior
    interior = arch_mask(106, 202, 694, 646, 352)
    illus = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    fn = ILLUSTRATORS[good["key"]]
    fn(illus, good, seed)
    paint(card, interior, illus)
    # inner glass highlight (subtle top sheen)
    paint(card, interior, linear([(0, (255, 250, 228, 44)), (0.22, (255, 250, 228, 12)), (0.4, (255, 250, 228, 0))], (0, 202), (0, 400)))
    # arch frame rings (outside in): every band is outer arch minus the next arch
    gold = gold_fill(0, 0, CW, CH)
    arch_r0 = arch_path(82, 176, 718, 670, 368)
    arch_r1 = arch_path(86, 180, 714, 666, 366)
    arch_r2 = arch_path(92, 186, 708, 660, 363)
    arch_r3 = arch_path(95, 189, 705, 657, 361)
    arch_r4 = arch_path(100, 195, 700, 652, 357)
    arch_r5 = arch_path(106, 202, 694, 646, 352)
    m0, m1, m2, m3, m4, m5 = (poly_mask(p) for p in (arch_r0, arch_r1, arch_r2, arch_r3, arch_r4, arch_r5))
    paint(card, ImageChops.subtract(m0, m1), rgba(pal["deep"]))       # faction outer rim
    paint(card, ImageChops.subtract(m1, m2), gold)                    # wide gold band
    paint(card, ImageChops.subtract(m2, m3), (44, 26, 15))            # dark groove
    paint(card, ImageChops.subtract(m3, m4), gold)                    # inner gold band
    paint(card, ImageChops.subtract(m4, m5), (34, 20, 12))            # inner ink lip
    # ink line around outer arch and inner arch
    paint(card, ImageChops.subtract(m0, poly_mask(arch_path(84.6, 178.6, 715.4, 667.4, 366.4))), (20, 11, 7, 240))
    paint(card, ImageChops.subtract(m4, poly_mask(arch_path(103.2, 198.2, 696.8, 648.8, 354.6))), (20, 11, 7, 235))
    # frame highlights
    paint(card, ImageChops.subtract(poly_mask(arch_path(87.0, 181.0, 713.0, 665.0, 365.4)), poly_mask(arch_path(88.4, 182.4, 711.6, 663.6, 364.6))), (255, 246, 200, 130))
    # keystone rosette at the apex (royal cards use a gold crown instead)
    if good.get("royal"):
        draw_arch_royal_keystone(card, 400, 193.0, pal)
    else:
        draw_arch_keystone(card, 400, 188.5, pal)
    # shoulder studs
    for sx in (93.0, 707.0):
        draw_stud(card, sx, 362.0, 6.4, gem=pal["gem"])
    # bottom corner studs of the arch
    for sx in (93.0, 707.0):
        draw_stud(card, sx, 652.0, 5.0, gem=pal["gem"])


def draw_arch_keystone(card, cx, cy, pal):
    # gold diamond with a gem, flanked by little gold leaves
    for s in (-1, 1):
        draw_leaf(card, cx + s * 10, cy + 1, 20, 10, 180 if s > 0 else 0, c_light=(250, 224, 140), c_dark=(176, 122, 44), outline=INK, ow=2.0, vein=False)
    pts = [(cx, cy - 16), (cx + 12.5, cy), (cx, cy + 16), (cx - 12.5, cy)]
    paint(card, poly_mask(pts), gold_fill(cx - 14, cy - 16, cx + 14, cy + 16))
    stroke_poly(card, pts, INK, 3.2)
    inner = [(cx, cy - 9), (cx + 7, cy), (cx, cy + 9), (cx - 7, cy)]
    paint(card, poly_mask(inner), radial([(0, (255, 214, 176)), (0.5, pal["gem"]), (1, (54, 26, 14))], cx - 3, cy - 4, 12, 12))
    stroke_poly(card, inner, (62, 36, 16), 1.6)
    paint(card, ellipse_mask(cx - 2.6, cy - 3.2, 2.4, 1.8, angle=-30), (255, 250, 230, 190))


def render_card(key: str) -> Image.Image:
    good = dict(GOODS[key])
    good["key"] = key
    if good.get("royal"):
        return render_royal_card(good)
    seed = sum(ord(ch) * (i + 7) for i, ch in enumerate(key)) + 101
    use_canvas(800, 1120, 2)
    card = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    draw_card_frame(card, good["kind"], seed)
    draw_banner(card, good)
    draw_arch_frame_and_illustration(card, good, seed)
    draw_stats(card, good)
    draw_faction_ribbon(card, good["kind"])
    draw_flavor(card, good, good["kind"])
    draw_parchment_corner_sprays(card, good["kind"])
    card = apply_grain(card, seed + 77, 4.2)
    small = card.resize((CARD_FINAL_W, CARD_FINAL_H), Image.LANCZOS)
    small = apply_grain(small, seed + 99, 1.4)
    return small


# ---------------------------------------------------------------------------
# Shared heraldic ornaments (original): fleurons, gold scrolls, guild crest
# ---------------------------------------------------------------------------
def draw_fleuron(card, x, y, s=1.0, angle=0.0):
    """Small original gold fleur-de-lis style ornament (generic heraldic shape)."""

    def T(pts):
        return [(x + px, y + py) for px, py in rotate_pts([(a * s, b * s) for a, b in pts], angle)]

    petal = catmull_rom(T([(0, -31), (8, -23), (11, -10), (7, 0), (0, 5), (-7, 0), (-11, -10), (-8, -23)]), True, 10)
    left = catmull_rom(T([(0, -2), (-12, -8), (-23, -21), (-27, -9), (-22, 3), (-10, 6), (-2, 4)]), True, 10)
    right = catmull_rom(T([(0, -2), (12, -8), (23, -21), (27, -9), (22, 3), (10, 6), (2, 4)]), True, 10)
    base = catmull_rom(T([(0, 7), (7, 15), (5, 26), (0, 36), (-5, 26), (-7, 15)]), True, 10)
    gf = gold_fill(x - 32 * s, y - 36 * s, x + 32 * s, y + 38 * s)
    for curve in (base, left, right, petal):
        paint(card, poly_mask(curve), gf)
        stroke_poly(card, curve, INK, 3.2 * s)
    band = T([(-12, 2), (12, 2), (12, 10), (-12, 10)])
    paint(card, poly_mask(band), gf)
    stroke_poly(card, band, INK, 3.2 * s)
    paint(card, line_mask(T([(-3, -22), (-3.5, -8)]), 2.4 * s), (255, 252, 220, 160), blur=0.8 * s)


def draw_gold_scroll(card, x, y, s=1.0, flip=1):
    stem = catmull_rom([(x, y), (x + flip * 24 * s, y - 9 * s), (x + flip * 50 * s, y + 1 * s), (x + flip * 66 * s, y + 16 * s)], False, 12)
    paint(card, line_mask(stem, 5.6 * s), INK)
    paint(card, line_mask(stem, 3.0 * s), gold_fill(x - 60 * s, y - 26 * s, x + 76 * s, y + 34 * s))
    for t, da, ln in ((0.34, -46, 21), (0.64, 38, 23), (0.9, -24, 18)):
        ix = int(len(stem) * t)
        bx, by = stem[ix]
        i0, i1 = max(0, ix - 2), min(len(stem) - 1, ix + 2)
        tang = math.degrees(math.atan2(stem[i1][1] - stem[i0][1], stem[i1][0] - stem[i0][0]))
        draw_leaf(card, bx, by, ln * s, 9.5 * s, tang + da * flip, c_light=(252, 230, 152), c_dark=(178, 124, 46), outline=INK, ow=2.4 * s, vein=False)
    ex, ey = stem[-1]
    paint(card, ellipse_mask(ex, ey, 4.2 * s, 4.2 * s), gold_fill(ex - 5 * s, ey - 5 * s, ex + 5 * s, ey + 5 * s))
    stroke_ellipse(card, ex, ey, 4.2 * s, 4.2 * s, INK, 2.0 * s)


def draw_crest(card, cx, cy, s=1.0, glow=True):
    """Original guild crest: stone gatehouse, gold key and a coin pouch.
    Local design spans roughly x -134..107, y -118..166 at s=1.
    """

    def T(pts):
        return [(cx + px * s, cy + py * s) for px, py in pts]

    def tp(x, y):
        return (cx + x * s, cy + y * s)

    if glow:
        paint(card, ellipse_mask(cx - 6 * s, cy + 4 * s, 196 * s, 190 * s), (255, 190, 112, 84), blur=28 * s)
        paint(card, ellipse_mask(cx + 14 * s, cy + 30 * s, 160 * s, 62 * s), (8, 4, 6, 145), blur=16 * s)

    # ---- stone gatehouse ----
    gate = T([(-90, 72), (-90, -80), (-88, -116), (-68, -116), (-68, -82), (-52, -82), (-52, -116), (-32, -116), (-32, -82), (-16, -82), (-16, -116), (4, -116), (4, -82), (20, -82), (20, -116), (40, -116), (40, -82), (56, -82), (56, -116), (76, -116), (76, -82), (90, -80), (90, 72)])
    gm = poly_mask(gate)
    paint(card, gm, linear([(0, (246, 222, 174)), (0.3, (218, 184, 130)), (0.62, (166, 132, 84)), (0.84, (110, 82, 50)), (1, (70, 48, 26))], tp(-88, -116), tp(88, 74)))
    paint(card, gm, radial([(0, (255, 242, 204, 155)), (0.42, (255, 226, 168, 46)), (1, (255, 216, 152, 0))], tp(-40, -72)[0], tp(-40, -72)[1], 118 * s, 112 * s))
    paint(card, gm, radial([(0, (40, 22, 10, 0)), (0.62, (40, 22, 10, 0)), (1, (36, 18, 8, 145))], tp(42, 42)[0], tp(42, 42)[1], 132 * s, 132 * s))
    for yy in (-42, -14, 14, 42):
        pts = catmull_rom(T([(-86, yy), (-44, yy + 3), (0, yy + 1), (44, yy + 3), (86, yy)]), False, 8)
        paint(card, ImageChops.multiply(line_mask(pts, 2.8 * s), gm), (92, 62, 34, 95), blur=0.8 * s)
        paint(card, ImageChops.multiply(line_mask([(px, py - 2.6 * s) for px, py in pts], 1.4 * s), gm), (255, 242, 204, 85), blur=0.6 * s)
    for col, y0, y1 in ((-58, -42, -14), (-20, -42, -14), (42, -14, 14), (66, 14, 42), (-44, 14, 42), (8, 42, 72), (-66, 42, 72), (30, -42, -14), (62, -42, -14), (-74, 14, 42)):
        paint(card, ImageChops.multiply(line_mask(T([(col, y0), (col + 2, y1)]), 2.2 * s), gm), (92, 62, 34, 88), blur=0.7 * s)
    stroke_poly(card, gate, INK, 5.6 * s)

    # ---- arched doorway with a portcullis and keyhole ----
    arch = [(cx + 34 * s, cy + 72 * s), (cx + 34 * s, cy + 30 * s)]
    for i in range(1, 25):
        a = math.pi * i / 24
        arch.append((cx + 34 * s * math.cos(a), cy + (30 - 34 * math.sin(a)) * s))
    arch += [(cx - 34 * s, cy + 30 * s), (cx - 34 * s, cy + 72 * s)]
    am = poly_mask(arch)
    paint(card, am, linear([(0, (72, 36, 32)), (0.45, (44, 22, 20)), (1, (20, 10, 10))], tp(0, -4), tp(0, 72)))
    paint(card, am, radial([(0, (255, 176, 92, 135)), (0.5, (160, 84, 44, 62)), (1, (40, 18, 14, 0))], tp(0, 58)[0], tp(0, 58)[1], 36 * s, 48 * s))
    bars = blank_mask()
    bd = ImageDraw.Draw(bars)
    for bx in (-20, 0, 20):
        seg = T([(bx, -4), (bx, 72)])
        bd.line([P(*seg[0]), P(*seg[1])], fill=255, width=max(1, int(round(9.0 * s * SS))))
    for by in (34, 56):
        seg = T([(-34, by), (34, by)])
        bd.line([P(*seg[0]), P(*seg[1])], fill=255, width=max(1, int(round(9.0 * s * SS))))
    bars = ImageChops.multiply(bars, am)
    paint(card, bars, (26, 14, 10, 255))
    bars2 = blank_mask()
    bd2 = ImageDraw.Draw(bars2)
    for bx in (-20, 0, 20):
        seg = T([(bx, -4), (bx, 72)])
        bd2.line([P(*seg[0]), P(*seg[1])], fill=255, width=max(1, int(round(4.8 * s * SS))))
    for by in (34, 56):
        seg = T([(-34, by), (34, by)])
        bd2.line([P(*seg[0]), P(*seg[1])], fill=255, width=max(1, int(round(4.8 * s * SS))))
    bars2 = ImageChops.multiply(bars2, am)
    paint(card, bars2, gold_fill(cx - 34 * s, cy + 0 * s, cx + 34 * s, cy + 72 * s))
    paint(card, ImageChops.multiply(line_mask(T([(-20, 4), (-20, 68)]), 1.4 * s), bars2), (255, 248, 208, 165), blur=0.5 * s)
    stroke_poly(card, arch, INK, 5.2 * s)
    # glowing keyhole
    kh = tp(0, 58)
    paint(card, ellipse_mask(kh[0], kh[1], 11 * s, 11 * s), gold_fill(kh[0] - 12 * s, kh[1] - 12 * s, kh[0] + 12 * s, kh[1] + 12 * s))
    stroke_ellipse(card, kh[0], kh[1], 11 * s, 11 * s, INK, 3.4 * s)
    paint(card, ellipse_mask(kh[0], kh[1] - 2 * s, 5.2 * s, 5.2 * s), (22, 11, 8, 255))
    paint(card, poly_mask(T([(-4, 0), (4, 0), (6, 12), (-6, 12)])), (22, 11, 8, 255))
    paint(card, ellipse_mask(kh[0] - 3 * s, kh[1] - 5.5 * s, 2.2 * s, 1.8 * s), (255, 244, 200, 220), blur=0.6 * s)

    # ---- large gold key crossed over the gate ----
    k0 = tp(-104, 100)
    k1 = tp(98, -82)
    kd = (k1[0] - k0[0], k1[1] - k0[1])
    kL = math.hypot(*kd)
    ku = (kd[0] / kL, kd[1] / kL)
    kn = (-ku[1], ku[0])
    paint(card, line_mask([(k0[0] + 5 * s, k0[1] + 8 * s), (k1[0] + 5 * s, k1[1] + 8 * s)], 18 * s), (8, 4, 6, 160), blur=6 * s)
    paint(card, line_mask([k0, k1], 16.0 * s), INK)
    paint(card, line_mask([k0, k1], 10.0 * s), gold_fill(k0[0] - 12 * s, k0[1] - 12 * s, k1[0] + 12 * s, k1[1] + 12 * s))
    paint(card, line_mask([(k0[0] - kn[0] * 2.6 * s, k0[1] - kn[1] * 2.6 * s), (k1[0] - kn[0] * 2.6 * s, k1[1] - kn[1] * 2.6 * s)], 2.8 * s), (255, 250, 216, 175), blur=0.8 * s)
    for t in (0.80, 0.91):
        bx, by = k0[0] + kd[0] * t, k0[1] + kd[1] * t
        w2 = 8.5 * s
        ext = 30 * s
        tooth = [(bx - ku[0] * w2, by - ku[1] * w2), (bx + ku[0] * w2, by + ku[1] * w2), (bx + ku[0] * w2 + kn[0] * ext, by + ku[1] * w2 + kn[1] * ext), (bx - ku[0] * w2 + kn[0] * ext, by - ku[1] * w2 + kn[1] * ext)]
        paint(card, poly_mask(tooth), gold_fill(bx - 22 * s, by - 22 * s, bx + 32 * s, by + 32 * s))
        stroke_poly(card, tooth, INK, 4.6 * s)
    bow_c = tp(-108, 105)
    r_out, r_in = 26.5 * s, 12.0 * s
    ring = ImageChops.subtract(ellipse_mask(bow_c[0], bow_c[1], r_out, r_out), ellipse_mask(bow_c[0], bow_c[1], r_in, r_in))
    paint(card, ring, gold_fill(bow_c[0] - r_out, bow_c[1] - r_out, bow_c[0] + r_out, bow_c[1] + r_out))
    paint(card, ImageChops.multiply(line_mask(arc_pts(bow_c[0], bow_c[1], r_out - 4.6 * s, r_out - 4.6 * s, 200, 292), 3.4 * s), ring), (255, 250, 216, 195), blur=0.8 * s)
    stroke_ellipse(card, bow_c[0], bow_c[1], r_out, r_out, INK, 5.0 * s)
    stroke_ellipse(card, bow_c[0], bow_c[1], r_in, r_in, INK, 4.6 * s)
    paint(card, ellipse_mask(k1[0], k1[1], 9.2 * s, 9.2 * s), gold_fill(k1[0] - 11 * s, k1[1] - 11 * s, k1[0] + 11 * s, k1[1] + 11 * s))
    stroke_ellipse(card, k1[0], k1[1], 9.2 * s, 9.2 * s, INK, 4.0 * s)

    # ---- coin pouch in front ----
    body = catmull_rom(T([(-26, 10), (0, 4), (26, 10), (40, 26), (60, 42), (74, 64), (76, 88), (60, 110), (32, 124), (0, 128), (-32, 124), (-58, 108), (-74, 86), (-72, 60), (-56, 38), (-38, 22)]), True, 10)
    bm = poly_mask(body)
    paint(card, bm, linear([(0, (252, 218, 156)), (0.28, (230, 184, 114)), (0.58, (188, 136, 72)), (0.82, (132, 86, 42)), (1, (84, 48, 22))], tp(-72, 2), tp(72, 130)))
    paint(card, bm, radial([(0, (255, 246, 210, 175)), (0.45, (255, 230, 172, 58)), (1, (255, 222, 162, 0))], tp(-34, 42)[0], tp(-34, 42)[1], 88 * s, 94 * s))
    paint(card, bm, radial([(0, (38, 18, 6, 165)), (0.52, (46, 22, 8, 74)), (1, (52, 26, 10, 0))], tp(48, 112)[0], tp(48, 112)[1], 84 * s, 80 * s))
    for lpts, w, al in (([(-40, 30), (-52, 60), (-44, 88)], 5.0, 110), ([(40, 30), (54, 58), (48, 86)], 5.0, 110), ([(-8, 36), (-6, 64), (-10, 94)], 3.4, 80)):
        cs = catmull_rom(T(lpts), False, 8)
        paint(card, ImageChops.multiply(line_mask([(px + 2.4 * s, py + 2.0 * s) for px, py in cs], w * s), bm), (80, 46, 20, al), blur=1.8 * s)
        paint(card, ImageChops.multiply(line_mask(cs, w * 0.6 * s), bm), (255, 232, 180, 92), blur=1.6 * s)
    # embossed coin emblem on the pouch
    ec = tp(0, 78)
    er = 17.5 * s
    paint(card, ellipse_mask(ec[0], ec[1], er, er), radial([(0, (255, 244, 178)), (0.55, (234, 188, 86)), (1, (148, 96, 30))], ec[0] - er * 0.4, ec[1] - er * 0.4, er * 1.9, er * 1.9))
    stroke_ellipse(card, ec[0], ec[1], er, er, INK, 3.6 * s)
    paint(card, line_mask(ellipse_poly(ec[0], ec[1], er * 0.72, er * 0.72), 2.0 * s, closed=True), (128, 80, 24, 175))
    draw_sparkle(card, ec[0], ec[1], er * 0.46, color=(130, 78, 24, 205), core=(255, 248, 212, 240))
    stroke_poly(card, body, INK, 5.8 * s)
    # gathered mouth
    mouth = ellipse_poly(*tp(0, 7), 34 * s, 12 * s)
    paint(card, poly_mask(mouth), radial([(0, (124, 78, 38)), (0.6, (74, 44, 22)), (1, (36, 20, 10))], tp(-8, 6)[0], tp(-8, 4)[1], 46 * s, 20 * s))
    stroke_poly(card, mouth, INK, 4.8 * s)
    for k in range(-2, 3):
        fold = catmull_rom([tp(k * 11, 3), tp(k * 13, 11), tp(k * 15, 20)], False, 6)
        paint(card, line_mask(fold, 2.6 * s), (66, 38, 18, 170))
    # crimson drawstring
    cord = catmull_rom([tp(-39, 21), tp(-16, 27), tp(10, 27), tp(39, 19)], False, 10)
    paint(card, line_mask(cord, 12.5 * s), INK)
    paint(card, line_mask(cord, 7.6 * s), linear([(0, (240, 114, 90)), (0.5, (184, 50, 50)), (1, (104, 20, 28))], tp(-39, 17), tp(39, 27)))
    paint(card, line_mask([(px, py - 1.8 * s) for px, py in cord], 2.2 * s), (255, 202, 164, 155))
    kc = tp(39, 19)
    paint(card, ellipse_mask(kc[0], kc[1], 8.6 * s, 8.0 * s), (178, 44, 46, 255))
    stroke_ellipse(card, kc[0], kc[1], 8.6 * s, 8.0 * s, INK, 3.4 * s)
    for dx_, dy_ in ((16, 24), (26, 8)):
        tail = catmull_rom([tp(40, 20), tp(40 + dx_ * 0.5, 20 + dy_ * 0.6), tp(40 + dx_, 20 + dy_ + 16)], False, 8)
        paint(card, line_mask(tail, 8.5 * s), INK)
        paint(card, line_mask(tail, 5.0 * s), (206, 72, 62, 255))
        tx_, ty_ = tail[-1]
        paint(card, ellipse_mask(tx_, ty_ + 3 * s, 5.2 * s, 4.4 * s), gold_fill(tx_ - 6 * s, ty_ - 4 * s, tx_ + 6 * s, ty_ + 8 * s))
        stroke_ellipse(card, tx_, ty_ + 3 * s, 5.2 * s, 4.4 * s, INK, 2.2 * s)
    # coins at the base
    for cxl, cyl, cr in ((-70, 128, 19), (-28, 144, 17), (22, 146, 18), (68, 130, 17)):
        cxp, cyp = tp(cxl, cyl)
        draw_small_coin(card, cxp, cyp, cr * s, seed=3)


# ---------------------------------------------------------------------------
# Card back
# ---------------------------------------------------------------------------
def render_card_back() -> Image.Image:
    use_canvas(800, 1120, 2)
    seed = 9091
    card = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    # dark leather base
    base = rrect_mask(0, 0, CW, CH, 34)
    paint(card, base, linear([(0, (68, 40, 32)), (0.42, (46, 25, 23)), (1, (24, 11, 12))], (0, 0), (0, CH)))
    paint(card, base, radial([(0, (255, 206, 146, 52)), (0.6, (255, 200, 130, 13)), (1, (255, 200, 130, 0))], 150, 80, 540, 430))
    paint(card, base, radial([(0, (0, 0, 0, 0)), (0.66, (0, 0, 0, 0)), (1, (0, 0, 0, 95))], 400, 560, 500, 660))
    # burgundy band + gold rules (same construction as the faces)
    band = rrect_ring(10, 10, 790, 1110, 24, 20)
    paint(card, band, linear([(0, (160, 62, 64)), (0.5, (116, 34, 44)), (1, (68, 16, 24))], (0, 10), (0, 1110)))
    paint(card, band, radial([(0, (255, 246, 220, 42)), (0.5, (255, 246, 220, 10)), (1, (255, 246, 220, 0))], 240, 140, 520, 430))
    gold = gold_fill(0, 0, CW, CH)
    paint(card, rrect_ring(10, 10, 790, 1110, 24, 3.0), gold)
    paint(card, rrect_ring(27, 27, 773, 1093, 7, 3.0), gold)
    paint(card, rrect_ring(8.6, 8.6, 791.4, 1111.4, 25.4, 1.5), (22, 13, 8, 230))
    paint(card, rrect_ring(13.0, 13.0, 787.0, 1107.0, 21.0, 1.2), (26, 15, 9, 150))
    paint(card, rrect_ring(29.8, 29.8, 770.2, 1090.2, 5.5, 1.2), (26, 15, 9, 160))
    paint(card, rrect_ring(40.5, 40.5, 759.5, 1079.5, 13.5, 7.0), gold)
    paint(card, rrect_ring(39.1, 39.1, 760.9, 1080.9, 14.9, 1.7), (22, 13, 8, 235))
    paint(card, rrect_ring(47.4, 47.4, 752.6, 1072.6, 8.2, 2.2), (32, 19, 11, 220))
    for sx, sy in ((35, 35), (765, 35), (35, 1085), (765, 1085)):
        draw_stud(card, sx, sy, 5.4, gem=(232, 96, 84))
    # tooled leather field
    field = rrect_mask(50, 50, 750, 1070, 14)
    paint(card, field, radial([(0, (124, 46, 46)), (0.42, (86, 28, 32)), (0.78, (52, 17, 21)), (1, (28, 9, 12))], 400, 480, 470, 660))
    mott = fbm((PW, PH), seed + 3, base=7, octaves=4)
    fm = np.asarray(field, dtype=np.float32) / 255.0
    for colr, amt in (((20, 8, 8), np.clip(-mott, 0, 1) * 2.0), ((255, 196, 150), np.clip(mott, 0, 1) * 2.0)):
        ov = np.zeros((PH, PW, 4), dtype=np.float32)
        ov[..., 0], ov[..., 1], ov[..., 2] = colr
        ov[..., 3] = np.clip(amt * 66.0, 0, 70) * fm
        card.alpha_composite(Image.fromarray(np.clip(ov, 0, 255).astype(np.uint8), "RGBA"))
    # diamond lattice tooling
    pat = blank_mask()
    pd = ImageDraw.Draw(pat)
    for k in range(-24, 36):
        off = k * 96
        pd.line([P(off, 50), P(off + 1020, 1070)], fill=255, width=int(1.5 * SS))
        pd.line([P(off + 1020, 50), P(off, 1070)], fill=255, width=int(1.5 * SS))
    paint(card, ImageChops.multiply(pat, field), (240, 200, 126, 30))
    for gy in range(122, 1040, 94):
        for gx in range(104, 720, 98):
            ox = 49 if ((gy - 122) // 94) % 2 else 0
            px, py = gx + ox, gy
            if 300 < px < 500 and 330 < py < 800:
                continue
            draw_sparkle(card, px, py, 6.0, color=(244, 208, 130, 105), core=(255, 240, 190, 120))
    # double rules inside the field
    paint(card, rrect_ring(62, 62, 738, 1058, 9, 2.4), gold, opacity=0.92)
    paint(card, rrect_ring(68, 68, 732, 1052, 7, 1.2), (255, 232, 176, 85))
    # corner fleurons
    for fx, fy, ang in ((116, 116, 135), (684, 116, 225), (116, 1004, 45), (684, 1004, 315)):
        draw_fleuron(card, fx, fy, 1.22, ang)
    # top and bottom finials with scrolls
    for fy, ang, sflip in ((160, 180, 1), (960, 0, 1)):
        draw_fleuron(card, 400, fy, 1.85, ang)
        draw_gold_scroll(card, 348, fy + (14 if ang == 180 else -14), 1.05, -1)
        draw_gold_scroll(card, 452, fy + (14 if ang == 180 else -14), 1.05, 1)
    for dy in (292, 826):
        draw_diamond(card, 400, dy, 8.5, gold_fill(390, dy - 9, 410, dy + 9), INK, 2.2)
        for sx in (-22, 22):
            draw_sparkle(card, 400 + sx, dy, 5.0, color=(246, 220, 150, 170), core=(255, 250, 216, 190))
    for sx in (100, 700):
        draw_diamond(card, sx, 560, 8.0, gold_fill(sx - 9, 551, sx + 9, 569), INK, 2.2)

    # ---- central medallion ----
    mx, my = 400, 560
    paint(card, ellipse_mask(mx + 4, my + 8, 214, 214), (8, 4, 5, 180), blur=13)
    outer = ellipse_mask(mx, my, 208, 208)
    paint(card, outer, linear([(0, (255, 240, 170)), (0.22, (242, 206, 100)), (0.48, (206, 152, 54)), (0.68, (168, 112, 36)), (0.86, (238, 198, 94)), (1, (146, 92, 26))], (mx - 190, my - 200), (mx + 190, my + 200)))
    stroke_ellipse(card, mx, my, 208, 208, INK, 5.8)
    paint(card, ImageChops.subtract(outer, ellipse_mask(mx, my, 198, 198)), (94, 58, 18, 165))
    for i in range(48):
        a = 2 * math.pi * (i + 0.5) / 48
        bx, by = mx + 201.5 * math.cos(a), my + 201.5 * math.sin(a)
        paint(card, ellipse_mask(bx, by, 3.2, 3.2), (255, 242, 180, 220))
        paint(card, ellipse_mask(bx + 0.8, by + 1.0, 2.0, 2.0), (112, 70, 22, 170))
    ring_b = ImageChops.subtract(ellipse_mask(mx, my, 192, 192), ellipse_mask(mx, my, 170, 172))
    paint(card, ring_b, linear([(0, (152, 56, 60)), (0.45, (110, 32, 42)), (0.8, (66, 16, 24)), (1, (42, 9, 15))], (mx - 180, my - 190), (mx + 180, my + 190)))
    paint(card, ImageChops.subtract(ellipse_mask(mx, my, 192, 192), ellipse_mask(mx, my, 186, 186)), (30, 12, 14, 150))
    for i in range(16):
        a = 2 * math.pi * (i + 0.5) / 16
        dx_, dy_ = mx + 181 * math.cos(a), my + 181 * math.sin(a)
        pts = [(dx_, dy_ - 7.5), (dx_ + 5.2, dy_), (dx_, dy_ + 7.5), (dx_ - 5.2, dy_)]
        pts = rotate_pts(pts, math.degrees(a) + 90, dx_, dy_)
        paint(card, poly_mask(pts), gold_fill(dx_ - 9, dy_ - 9, dx_ + 9, dy_ + 9))
        stroke_poly(card, pts, INK, 2.0)
        a2 = a + math.pi / 16
        paint(card, ellipse_mask(mx + 181 * math.cos(a2), my + 181 * math.sin(a2), 3.0, 3.0), (250, 218, 140, 215))
    paint(card, ImageChops.subtract(ellipse_mask(mx, my, 170, 170), ellipse_mask(mx, my, 158, 158)), gold)
    paint(card, ImageChops.subtract(ellipse_mask(mx, my, 158, 158), ellipse_mask(mx, my, 155.5, 155.5)), (30, 12, 14, 200))
    inner = ellipse_mask(mx, my, 154, 154)
    paint(card, inner, radial([(0, (142, 62, 52)), (0.4, (96, 36, 38)), (0.74, (58, 20, 26)), (1, (32, 10, 15))], mx - 24, my - 34, 200, 200))
    _rays(card, mx, my, 28, 154, 17, 0, 338, (255, 222, 160, 255), 0.16, width_deg=3.2, blur=2.8)
    paint(card, inner, radial([(0, (20, 6, 9, 0)), (0.62, (20, 6, 9, 0)), (1, (16, 5, 8, 150))], mx, my, 158, 158))
    paint(card, ImageChops.subtract(ellipse_mask(mx, my, 154, 154), ellipse_mask(mx, my, 148, 148)), (255, 226, 160, 80), blur=1.6)
    # crest
    draw_crest(card, mx + 13 * 0.80, my - 18 * 0.80, 0.80, glow=True)
    # sparkles around the medallion
    for sx, sy, sr in ((278, 404, 6.0), (522, 404, 6.0), (278, 716, 6.0), (522, 716, 6.0), (400, 356, 5.0), (400, 764, 5.0)):
        draw_sparkle(card, sx, sy, sr, color=(255, 236, 170, 195), core=(255, 252, 232, 220))

    card = apply_grain(card, seed + 77, 4.2)
    small = card.resize((CARD_FINAL_W, CARD_FINAL_H), Image.LANCZOS)
    small = apply_grain(small, seed + 99, 1.4)
    return small


# ---------------------------------------------------------------------------
# App icon (512x512)
# ---------------------------------------------------------------------------
def render_app_icon() -> Image.Image:
    use_canvas(512, 512, 2)
    card = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    seed = 5151
    base = rrect_mask(0, 0, 512, 512, 112)
    paint(card, base, radial([(0, (150, 58, 58)), (0.42, (102, 34, 40)), (0.78, (58, 18, 24)), (1, (28, 9, 13))], 256, 190, 360, 360))
    # warm glow behind the crest and subtle rays
    paint(card, base, radial([(0, (255, 194, 112, 130)), (0.4, (255, 170, 88, 56)), (1, (255, 150, 80, 0))], 256, 236, 250, 240))
    _rays(card, 256, 250, 40, 340, 18, 0, 340, (255, 222, 164, 255), 0.16, width_deg=3.6, blur=3.0)
    paint(card, base, radial([(0, (0, 0, 0, 0)), (0.62, (0, 0, 0, 0)), (1, (0, 0, 0, 130))], 256, 256, 300, 300))
    # gold frame
    gold = gold_fill(0, 0, 512, 512)
    paint(card, rrect_ring(13, 13, 499, 499, 102, 15.0), gold)
    paint(card, rrect_ring(10.5, 10.5, 501.5, 501.5, 104.5, 3.2), (22, 12, 8, 240))
    paint(card, rrect_ring(28, 28, 484, 484, 89, 2.6), (255, 238, 180, 120))
    paint(card, rrect_ring(27, 27, 485, 485, 90, 1.6), (30, 16, 10, 190))
    paint(card, rrect_ring(31, 31, 481, 481, 86, 1.6), (30, 16, 10, 170))
    for sx, sy in ((52, 52), (460, 52), (52, 460), (460, 460)):
        draw_stud(card, sx, sy, 12.0, gem=(232, 96, 84))
    # crest (shifted so its visual mass is centred)
    s = 1.18
    draw_crest(card, 256 + 13 * s, 234 - 18 * s, s, glow=True)
    # small gold accents at the bottom corners
    draw_fleuron(card, 106, 420, 0.72, 45)
    draw_fleuron(card, 406, 420, 0.72, 315)
    card = apply_grain(card, seed + 7, 4.5)
    out = card.resize((512, 512), Image.LANCZOS)
    out = apply_grain(out, seed + 9, 1.2)
    return out


# ---------------------------------------------------------------------------
# Tabletop background (2560x1440; designed on the same 800x450 grid as before)
# ---------------------------------------------------------------------------
def render_table_bg() -> Image.Image:
    use_canvas(800, 450, 3.2)  # final image = 2560x1440
    W, H = PW, PH
    rng = np.random.default_rng(4242)
    full = blank_mask()
    ImageDraw.Draw(full).rectangle((0, 0, PW, PH), fill=255)

    # ---------- dark walnut planks ----------
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    n_planks = 7
    plank_w = W / n_planks
    warp = fbm((W, H), 77, base=3, octaves=4) * 190.0
    fine = fbm((W, H), 78, base=16, octaves=3)
    base_cols = [(66, 43, 27), (56, 35, 22), (74, 48, 29), (50, 31, 20), (62, 39, 24), (54, 34, 21), (70, 45, 27)]
    col = np.zeros((H, W, 3), np.float32)
    for p in range(n_planks):
        x0 = int(round(p * plank_w))
        x1 = int(round((p + 1) * plank_w))
        xs = xx[:, x0:x1]
        ys = yy[:, x0:x1]
        lx = xs - x0
        pw = x1 - x0
        w = warp[:, x0:x1]
        g1 = np.sin(lx * 0.052 + w * 0.26 + p * 1.9 + np.sin(ys * 0.011 + p * 0.7) * 1.4)
        g2 = np.sin(lx * 0.17 + w * 0.42 + ys * 0.006 + p * 2.3)
        g3 = np.sin(lx * 0.46 + w * 0.7 + p * 0.5)
        grain = np.clip(0.52 * g1 + 0.32 * g2 + 0.16 * g3, -1, 1) * 0.5 + 0.5
        grain = grain * 0.78 + (fine[:, x0:x1] * 0.5 + 0.5) * 0.22
        br = 0.84 + 0.25 * (((p * 7) % 5) / 4.0)
        bc = np.array(base_cols[p], np.float32) * br
        light = np.array((140, 98, 60), np.float32) * br
        c = bc[None, None, :] * (1 - 0.42 * grain[..., None]) + light[None, None, :] * (0.42 * grain[..., None])
        col[:, x0:x1, :] = c
        seam = np.exp(-((lx - 2.0) / 2.6) ** 2) + np.exp(-((lx - pw + 2.0) / 2.6) ** 2)
        col[:, x0:x1, :] *= (1 - 0.62 * np.clip(seam, 0, 1))[..., None]
        edge = np.exp(-((lx - 8.0) / 3.6) ** 2) + np.exp(-((lx - pw + 8.0) / 3.6) ** 2)
        col[:, x0:x1, :] += np.clip(edge, 0, 1)[..., None] * np.array((18, 12, 7), np.float32)
        if p % 2 == 0:
            jy = int((0.22 + 0.13 * p) * H) % H
            band = np.exp(-((ys - jy) / 2.8) ** 2)
            col[:, x0:x1, :] *= (1 - 0.5 * np.clip(band, 0, 1))[..., None]
            col[:, x0:x1, :] += np.exp(-((ys - jy - 8) / 2.6) ** 2)[..., None] * np.array((13, 9, 5), np.float32)
    arr = np.clip(col, 0, 255).astype(np.uint8)
    card = Image.fromarray(np.dstack([arr, np.full((H, W), 255, np.uint8)]), "RGBA")
    # knots
    for kx, ky, krx, kry in ((86, 322, 24, 11), (592, 96, 21, 10), (378, 386, 27, 12)):
        paint(card, ellipse_mask(kx, ky, krx, kry), (16, 9, 5, 160), blur=8)
        for rr in (0.95, 0.66, 0.38):
            paint(card, ImageChops.subtract(ellipse_mask(kx, ky, krx * rr, kry * rr), ellipse_mask(kx, ky, krx * rr - 1.4, kry * rr - 1.0)), (14, 8, 4, 140), blur=0.8)
    # warm candle light pooling from the top centre
    paint(card, full, radial([(0, (255, 190, 112, 72)), (0.42, (255, 168, 92, 30)), (1, (255, 150, 80, 0))], 400, 120, 520, 380))

    # ---------- aged parchment runner / map sheet ----------
    sp = []
    hw, hh = 288, 166
    cx, cy = 400, 232

    def jit(a=3.6):
        return rng.uniform(-a, a)

    for i in range(17):
        x = cx - hw + 2 * hw * i / 16
        sp.append((x, cy - hh + jit()))
    for i in range(1, 13):
        y = cy - hh + 2 * hh * i / 12
        sp.append((cx + hw + jit(), y))
    for i in range(17):
        x = cx + hw - 2 * hw * i / 16
        sp.append((x, cy + hh + jit()))
    for i in range(1, 12):
        y = cy + hh - 2 * hh * i / 12
        sp.append((cx - hw + jit(), y))
    sheet_curve = catmull_rom(sp, True, 3)
    sheet = poly_mask(sheet_curve)
    paint(card, offset_mask(sheet, 2, 9 * SS), (6, 4, 2, 195), blur=15)
    paint(card, sheet, linear([(0, (164, 136, 90)), (0.32, (140, 112, 68)), (0.66, (112, 88, 52)), (1, (80, 62, 37))], (110, 64), (690, 400)))
    paint(card, sheet, radial([(0, (255, 228, 172, 92)), (0.45, (255, 216, 154, 36)), (1, (255, 204, 140, 0))], 400, 206, 330, 214))
    mott = fbm((W, H), 91, base=6, octaves=4)
    sm = np.asarray(sheet, dtype=np.float32) / 255.0
    for colr, amt in (((72, 48, 24), np.clip(-mott, 0, 1) * 2.0), ((255, 240, 204), np.clip(mott, 0, 1) * 2.0)):
        ov = np.zeros((H, W, 4), np.float32)
        ov[..., 0], ov[..., 1], ov[..., 2] = colr
        ov[..., 3] = np.clip(amt * 66.0, 0, 72) * sm
        card.alpha_composite(Image.fromarray(np.clip(ov, 0, 255).astype(np.uint8), "RGBA"))
    for sx, sy, rx, ry, al in ((250, 138, 92, 46, 28), (516, 324, 122, 56, 30), (640, 168, 72, 42, 24), (326, 330, 60, 36, 22), (482, 112, 64, 32, 20), (180, 300, 54, 40, 20)):
        paint(card, ImageChops.multiply(ellipse_mask(sx, sy, rx, ry), sheet), (68, 46, 22, al), blur=18)
    ring = ImageChops.multiply(line_mask(ellipse_poly(540, 316, 46, 40), 5.0, closed=True), sheet)
    paint(card, ring, (64, 42, 20, 58), blur=2.4)
    paint(card, ImageChops.multiply(line_mask(ellipse_poly(542, 318, 51, 44), 3.0, closed=True), sheet), (64, 42, 20, 28), blur=3.2)

    # faint map / compass-rose watermark (no text)
    def wm(mask, col, alpha, blur=0.8):
        paint(card, ImageChops.multiply(mask, sheet), (col[0], col[1], col[2], alpha), blur=blur)

    wx, wy = 400, 226
    wm(line_mask(ellipse_poly(wx, wy, 126, 126), 4.2, closed=True), (104, 74, 36), 72)
    wm(line_mask(ellipse_poly(wx, wy, 114, 114), 2.2, closed=True), (104, 74, 36), 52)
    wm(line_mask(ellipse_poly(wx, wy, 34, 34), 3.0, closed=True), (104, 74, 36), 64)
    for k in range(24):
        a = 2 * math.pi * k / 24
        a0 = a - 0.035
        a1 = a + 0.035
        tick = [(wx + 114 * math.cos(a0), wy + 114 * math.sin(a0)), (wx + 126 * math.cos(a0), wy + 126 * math.sin(a0)), (wx + 126 * math.cos(a1), wy + 126 * math.sin(a1)), (wx + 114 * math.cos(a1), wy + 114 * math.sin(a1))]
        wm(poly_mask(tick), (104, 74, 36), 54)
    star = []
    for i in range(16):
        a = -math.pi / 2 + i * 2 * math.pi / 16
        r = 142 if i % 4 == 0 else (88 if i % 8 == 2 else 26)
        star.append((wx + r * math.cos(a), wy + r * math.sin(a)))
    wm(poly_mask(star), (110, 78, 38), 60)
    wm(line_mask(star, 2.6, closed=True), (88, 60, 28), 90)
    for i in range(4):
        a = -math.pi / 2 + i * math.pi / 2
        ax_, ay_ = wx + 142 * math.cos(a), wy + 142 * math.sin(a)
        draw_sparkle(card, ax_, ay_, 8.0, color=(112, 80, 38, 88), core=(255, 236, 186, 90))
    wm(line_mask(ellipse_poly(wx, wy, 12, 12), 3.0, closed=True), (96, 66, 32), 90)
    wm(ellipse_mask(wx, wy, 4.0, 4.0), (96, 66, 32), 115)
    # faint chart coastline curves
    for pts in (
        [(150, 120), (196, 142), (238, 132), (262, 158), (250, 190), (206, 198)],
        [(548, 128), (592, 116), (634, 138), (656, 170), (642, 200), (606, 212)],
        [(190, 322), (232, 306), (282, 320), (312, 346), (296, 372)],
        [(540, 344), (582, 330), (626, 340), (652, 366), (640, 386)],
    ):
        wm(line_mask(catmull_rom(pts, False, 12), 3.0), (86, 60, 30), 58, blur=1.0)
        wm(line_mask(catmull_rom([(x, y + 5) for x, y in pts], False, 12), 1.6), (86, 60, 30), 36, blur=1.2)

    # burned / deckled edge
    paint(card, ImageChops.multiply(line_mask(sheet_curve, 26.0, closed=True), sheet), (54, 36, 18, 120), blur=13)
    paint(card, line_mask(sheet_curve, 4.4, closed=True), (42, 28, 14, 215), blur=0.8)
    paint(card, ImageChops.multiply(line_mask(sheet_curve, 1.6, closed=True), sheet), (255, 226, 174, 60), blur=1.6)

    # ---------- quiet props: wax seal + coins ----------
    # wax seal (bottom-right of the sheet)
    sx0, sy0, sr0 = 634, 348, 27.0
    paint(card, ellipse_mask(sx0 + 2, sy0 + 5, sr0 + 2, sr0 + 1), (10, 6, 4, 150), blur=5)
    seal_pts = []
    for i in range(72):
        a = 2 * math.pi * i / 72
        rr = sr0 + 2.2 * math.cos(10 * a)
        seal_pts.append((sx0 + rr * math.cos(a), sy0 + rr * math.sin(a) * 0.94))
    paint(card, poly_mask(seal_pts), radial([(0, (196, 76, 68)), (0.42, (150, 46, 48)), (0.78, (98, 26, 32)), (1, (58, 14, 20))], sx0 - 8, sy0 - 9, 40, 38))
    paint(card, ImageChops.multiply(ellipse_mask(sx0 - 10, sy0 - 12, 13, 9, angle=-30), poly_mask(seal_pts)), (255, 196, 160, 95), blur=4)
    stroke_poly(card, seal_pts, (38, 16, 14), 3.6)
    paint(card, line_mask(ellipse_poly(sx0, sy0, 18, 17), 2.8, closed=True), (216, 168, 84, 200))
    draw_sparkle(card, sx0, sy0, 10.0, color=(224, 178, 96, 210), core=(255, 236, 190, 220))
    # a few muted coins (bottom-left of the sheet)
    for cxn, cyn, crn, ang in ((126, 340, 15.5, -18), (150, 356, 14.0, 12), (108, 360, 12.5, 24)):
        ep = ellipse_poly(cxn, cyn, crn, crn * 0.9, angle=ang)
        paint(card, ellipse_mask(cxn + 2, cyn + 3, crn + 1, crn * 0.9), (10, 6, 4, 145), blur=4)
        paint(card, poly_mask(ep), radial([(0, (236, 204, 124)), (0.5, (196, 152, 72)), (0.84, (142, 100, 38)), (1, (92, 60, 22))], cxn - crn * 0.35, cyn - crn * 0.4, crn * 1.9, crn * 1.8))
        stroke_poly(card, ep, (34, 20, 10), 3.2)
        paint(card, line_mask(ellipse_poly(cxn, cyn, crn * 0.68, crn * 0.6, angle=ang), 2.2, closed=True), (118, 76, 26, 165))
        draw_sparkle(card, cxn, cyn, crn * 0.34, color=(118, 74, 24, 190), core=(250, 234, 186, 210))

    # ---------- atmosphere ----------
    paint(card, full, radial([(0, (255, 184, 104, 46)), (0.4, (255, 166, 90, 14)), (1, (255, 150, 80, 0))], 400, 78, 520, 340))
    paint(card, full, radial([(0, (8, 5, 3, 0)), (0.48, (8, 5, 3, 0)), (1, (8, 5, 3, 218))], 400, 225, 610, 390))
    card = apply_grain(card, 555, 5.0)
    return card.convert("RGB").convert("RGBA")


# ---------------------------------------------------------------------------
# Preview sheet (optional; writes into tools/art/_preview)
# ---------------------------------------------------------------------------
def write_previews():
    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    regular = [k for k in GOODS if not GOODS[k].get("royal")]
    royal = [k for k in GOODS if GOODS[k].get("royal")]
    everything = regular + royal

    def thumb_sheet(keys, name):
        if not keys:
            return
        cols = len(keys)
        bg = Image.new("RGB", (cols * 136 + 24, 168 + 48), (34, 24, 17))
        for i, k in enumerate(keys):
            p = CARD_DIR / f"{k}.png"
            if not p.exists():
                continue
            im = Image.open(p).convert("RGBA")
            sm = im.resize((120, 168), Image.LANCZOS)
            bg.paste(sm, (20 + i * 136, 20), sm)
        bg.save(PREVIEW_DIR / name)

    def contact_sheet(keys, name, cols=4):
        if not keys:
            return
        rows = (len(keys) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * 408 + 16, rows * 568 + 16), (34, 24, 17))
        for i, k in enumerate(keys):
            p = CARD_DIR / f"{k}.png"
            if not p.exists():
                continue
            im = Image.open(p).convert("RGBA")
            sheet.paste(im, (16 + (i % cols) * 408, 16 + (i // cols) * 568), im)
        sheet.save(PREVIEW_DIR / name)

    contact_sheet(everything, "cards_contact.png")
    thumb_sheet(everything, "readability_120x168.png")
    contact_sheet(royal, "royal_contact.png")
    thumb_sheet(royal, "royal_readability_120x168.png")
    print(f"[preview] {PREVIEW_DIR / 'readability_120x168.png'}")
    if royal:
        print(f"[preview] {PREVIEW_DIR / 'royal_contact.png'} and royal_readability_120x168.png")


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default="all", help="comma separated: all, cards, royal, back, table, icon, or card keys (apple, green_apple, ...)")
    ap.add_argument("--preview", action="store_true", help="write preview contact sheets to tools/art/_preview")
    ap.add_argument("--list", action="store_true", help="list available targets")
    args = ap.parse_args()
    if args.list:
        print("cards:", ", ".join(k for k in GOODS if not GOODS[k].get("royal")))
        print("royal:", ", ".join(ROYAL_KEYS))
        print("others: back, table, icon")
        return
    only = [s.strip().lower() for s in args.only.split(",") if s.strip()]
    CARD_DIR.mkdir(parents=True, exist_ok=True)
    ART_DIR.mkdir(parents=True, exist_ok=True)
    t0 = time.time()
    everything = "all" in only
    for key in GOODS:
        if not (everything or "cards" in only or ("royal" in only and GOODS[key].get("royal")) or key in only):
            continue
        img = render_card(key)
        out = CARD_DIR / f"{key}.png"
        img.save(out, "PNG", optimize=True)
        print(f"[card] {out.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}  ({time.time() - t0:.1f}s)")
    if everything or "back" in only or "card_back" in only:
        img = render_card_back()
        out = CARD_DIR / "card_back.png"
        img.save(out, "PNG", optimize=True)
        print(f"[back] {out.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}  ({time.time() - t0:.1f}s)")
    if everything or "table" in only or "table_bg" in only:
        img = render_table_bg()
        out = ART_DIR / "table_bg.png"
        img.convert("RGB").save(out, "PNG", optimize=True)
        print(f"[table] {out.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}  ({time.time() - t0:.1f}s)")
    if everything or "icon" in only or "app_icon" in only:
        img = render_app_icon()
        out = ART_DIR / "app_icon.png"
        img.save(out, "PNG", optimize=True)
        print(f"[icon] {out.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}  ({time.time() - t0:.1f}s)")
    if args.preview:
        write_previews()
    print(f"done in {time.time() - t0:.1f}s.")


if __name__ == "__main__":
    main()
