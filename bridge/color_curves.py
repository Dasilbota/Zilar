"""Colour curves of Result grading: Hue vs Hue, Hue vs Sat, Hue vs Lum and Lum vs Sat.

Every curve is stored like the tone curves: points [x, y] from x = 0 to x = 1, y between 0 and 1,
with y = 0.5 meaning "no change". For the three hue curves x is the hue (0 to 1 = 0 to 360 degrees,
red at both ends, so the curve is periodic). For Lum vs Sat x is the brightness of the pixel.
The line between points is smooth (monotonic cubic, no overshoot), not straight like the tone curves.
"""

import math

import numpy as np

KEYS = ("hue_hue", "hue_sat", "hue_lum", "lum_sat")
PERIODIC = (True, True, True, False)
SIZE = 1024                 # table steps; every table has SIZE + 1 entries
HUE_RANGE_DEG = 60.0        # Hue vs Hue: y = 0 and y = 1 turn the colour by -60 and +60 degrees
LIGHT_RANGE = 0.25          # Hue vs Lum: y = 0 and y = 1 move the brightness by -0.25 and +0.25
CHROMA_SOFT = 0.1           # colours closer to grey than this fade out, so near-neutrals stay still
SQRT3 = math.sqrt(3.0)
TWO_PI = 2.0 * math.pi


def _slopes(xs, ys):
    """Fritsch-Carlson slopes with the same end rules as scipy's PchipInterpolator."""
    n = len(xs)
    h = np.diff(xs)
    d = np.diff(ys) / h
    if n == 2:
        return np.array([d[0], d[0]])
    m = np.zeros(n)
    w1 = 2 * h[1:] + h[:-1]
    w2 = h[1:] + 2 * h[:-1]
    for k in range(1, n - 1):
        if d[k - 1] * d[k] > 0:
            m[k] = (w1[k - 1] + w2[k - 1]) / (w1[k - 1] / d[k - 1] + w2[k - 1] / d[k])

    def edge(h0, h1, d0, d1):
        value = ((2 * h0 + h1) * d0 - h0 * d1) / (h0 + h1)
        if np.sign(value) != np.sign(d0):
            return 0.0
        if np.sign(d0) != np.sign(d1) and abs(value) > 3 * abs(d0):
            return 3 * d0
        return value

    m[0] = edge(h[0], h[1], d[0], d[1])
    m[-1] = edge(h[-1], h[-2], d[-1], d[-2])
    return m


def smooth(points, periodic, grid):
    """Values of the smooth curve through `points` at each x in `grid` (0 to 1)."""
    pts = [(float(x), float(y)) for x, y in points]
    if periodic:
        # Red is both ends of the hue axis: they must agree, or the curve would jump at red.
        end = (pts[0][1] + pts[-1][1]) / 2
        pts[0] = (pts[0][0], end)
        pts[-1] = (pts[-1][0], end)
        inner = pts[1:-1]
        pts = [(x - 1, y) for x, y in inner] + pts + [(x + 1, y) for x, y in inner]
    xs = np.array([p[0] for p in pts])
    ys = np.array([p[1] for p in pts])
    slopes = _slopes(xs, ys)
    grid = np.asarray(grid, np.float64)
    k = np.clip(np.searchsorted(xs, grid, side="right") - 1, 0, len(xs) - 2)
    h = xs[k + 1] - xs[k]
    t = (grid - xs[k]) / h
    t2, t3 = t * t, t * t * t
    value = ((2 * t3 - 3 * t2 + 1) * ys[k] + (t3 - 2 * t2 + t) * h * slopes[k]
             + (-2 * t3 + 3 * t2) * ys[k + 1] + (t3 - t2) * h * slopes[k + 1])
    return np.clip(value, 0.0, 1.0)


def is_identity(points):
    return all(y == 0.5 for _, y in points)


def tables(curves):
    """Lookup tables (4, SIZE + 1) and the on/off flags of the four colour curves."""
    luts = np.zeros((4, SIZE + 1), np.float64)
    on = np.zeros(4, np.int32)
    grid = np.linspace(0.0, 1.0, SIZE + 1)
    for i, key in enumerate(KEYS):
        points = curves.get(key)
        if not points or is_identity(points):
            luts[i] = 1.0 if i in (1, 3) else 0.0
            continue
        y = smooth(points, PERIODIC[i], grid)
        on[i] = 1
        if i == 0:
            luts[i] = (y - 0.5) * 2 * math.radians(HUE_RANGE_DEG)
        elif i == 2:
            luts[i] = (y - 0.5) * 2 * LIGHT_RANGE
        else:
            luts[i] = np.maximum(1.0 + (y - 0.5) * 2, 0.0)
    return luts, on


def _lookup(table, t, wrap):
    t = t - np.floor(t) if wrap else np.clip(t, 0.0, 1.0)
    p = t * SIZE
    i = np.minimum(p.astype(np.int64), SIZE - 1)
    f = p - i
    return table[i] + (table[i + 1] - table[i]) * f


def apply(block, luts, on, weights):
    """Vectorised version of pixel_ops.colour_curves, for small images. `block` is (..., 3)."""
    r, g, b = (block[..., c].astype(np.float64) for c in range(3))
    w0, w1, w2 = weights
    lum0 = np.clip(r * w0 + g * w1 + b * w2, 0.0, 1.0)
    a = 2 * r - g - b
    d = SQRT3 * (g - b)
    chroma = np.sqrt(a * a + d * d) / 2
    s = np.minimum(chroma / CHROMA_SOFT, 1.0)
    w = s * s * (3 - 2 * s)
    y0 = r * w0 + g * w1 + b * w2
    hue = np.arctan2(d, a) / TWO_PI
    if on[0]:
        theta = w * _lookup(luts[0], hue, True)
        m = (r + g + b) / 3
        c, sn = np.cos(theta), np.sin(theta)
        a2, d2 = a * c - d * sn, a * sn + d * c
        r = m + a2 / 3
        g = m - a2 / 6 + d2 / (2 * SQRT3)
        b = m - a2 / 6 - d2 / (2 * SQRT3)
        shift = y0 - (r * w0 + g * w1 + b * w2)
        r, g, b = r + shift, g + shift, b + shift
    factor = np.ones_like(r)
    if on[1]:
        factor = factor * (1 + w * (_lookup(luts[1], hue, True) - 1))
    if on[3]:
        factor = factor * _lookup(luts[3], lum0, False)
    if on[1] or on[3]:
        y = r * w0 + g * w1 + b * w2
        r, g, b = y + (r - y) * factor, y + (g - y) * factor, y + (b - y) * factor
    if on[2]:
        lift = w * _lookup(luts[2], hue, True)
        r, g, b = r + lift, g + lift, b + lift
    out = np.empty(block.shape, np.float64)
    out[..., 0], out[..., 1], out[..., 2] = r, g, b
    return out
