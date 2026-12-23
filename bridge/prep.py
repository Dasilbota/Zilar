"""Scene preparation before the film stage: Highlights, Shadows, Contrast, Lift,
Gain, Color Boost, Saturation and Midtone Detail.

Ported from the Prep stage of Negs (https://github.com/noahhaasis/negs,
crates/spektrafilm-core/src/prep.rs and prep/guided.rs; GPL-3.0, Copyright (c) 2026
yosoyelchris), which ports the control math that Sawmill recovered from DaVinci
Resolve's CameraRawAdjustFilter. This is control-math parity, not Resolve parity.

The controls work in a Rec.709 encoded domain. Highlights and Shadows act on a
self-guided base layer of the luminance (an edge-aware smooth version of the
image), so they behave like local tone mapping: the base is remapped and the
detail on top of it is kept. The guided base needs the complete frame.
"""

import math
import struct

import numpy as np
from numba import njit, prange

PREP_KEYS = ("exposure", "highlights", "shadows", "contrast", "lift", "gain", "black", "white", "color_boost",
             "saturation", "midtone_detail", "shadow_detail", "highlight_detail")
FAST_SPACES = ("sRGB", "Display P3", "ProPhoto RGB")


def _f32(bits):
    return struct.unpack(">f", bytes.fromhex(bits))[0]


_MIN_TOP = _f32("3a83126f")      # smallest allowed gain divisor
_MAX_LIFT = _f32("3f7fbe77")     # lift is limited just below 1
_TOP_OFFSET = _f32("bba3d70a")   # keeps the bottom point under the top point


# --------------------------------------------------------------------------- tone table
def _smooth_interval(lut, start, step, p):
    a = -0.5 * p[0] + 0.5 * p[2]
    b = p[0] - 2.5 * p[1] + 2.0 * p[2] - 0.5 * p[3]
    c = -0.5 * p[0] + 1.5 * p[1] - 1.5 * p[2] + 0.5 * p[3]
    for j in range(1, step):
        t = j / step
        lut[start + j] = c * t * t * t + b * t * t + a * t + p[1]


def tone_lut(highlights, shadows):
    he = 2.0 ** (1.5 * (highlights / 100.0))
    se = 2.0 ** (-(shadows / 200.0) * 1.5)
    denominator = 0.5 ** se
    x = np.arange(1024, dtype=np.float64) / 1023.0
    h = (1.0 - x) ** he
    s = np.where(x > 0.5, x, 0.5 * (x ** se / denominator))
    lut = s * (1.0 - x) + x * (1.0 - h)
    _smooth_interval(lut, 480, 64, [lut[416], lut[480], lut[544], lut[608]])
    _smooth_interval(lut, 959, 64, [lut[895], lut[959], lut[1023], lut[1023] + 64.0 / 1024.0])
    return lut


def affine(lift, gain, black=0.0, white=0.0):
    top = 1.0 / max(10.0 ** (gain / 100.0), _MIN_TOP)
    lifted = min(2.0 * (lift / 100.0), _MAX_LIFT)
    bottom = min(lifted / (lifted - 1.0), top + _TOP_OFFSET)
    span = top - bottom
    scale, offset = 1.0 / span, -bottom / span
    # Black and white point: the same stretch as in the result grading (value / 200 from each end), but before the film.
    low, high = black / 200.0, 1.0 - white / 200.0
    return scale / (high - low), (offset - low) / (high - low)


# --------------------------------------------------------------------------- pixel math
@njit(inline="always")
def _encode709(x):
    return 4.5 * x if x <= 0.018 else 1.099 * x ** 0.45 - 0.099


@njit(inline="always")
def _decode709(x):
    return x / 4.5 if x <= 0.081 else ((x + 0.099) / 1.099) ** (1.0 / 0.45)


@njit(inline="always")
def _decode(value, prophoto):
    if prophoto:
        return value / 16 if value < 16 / 512 else value ** 1.8
    return value / 12.92 if value <= .0031308 * 12.92 else ((value + .055) / 1.055) ** 2.4


@njit(inline="always")
def _encode(value, prophoto):
    if prophoto:
        return value * 16 if value < 1 / 512 else value ** (1 / 1.8)
    return value * 12.92 if value <= .0031308 else 1.055 * value ** (1 / 2.4) - .055


@njit(inline="always")
def _sample_lut(lut, x):
    coordinate = min(max(x * 1024.0 - 0.5, 0.0), 1023.0)
    i = int(math.floor(coordinate))
    j = min(i + 1, 1023)
    return lut[i] + (lut[j] - lut[i]) * (coordinate - i)


@njit(inline="always")
def _tone_sample(lut, x):
    if x > 1.0:
        y = _sample_lut(lut, 1.0)
        return y + (y - _sample_lut(lut, 0.875)) / 0.125 * (x - 1.0)
    if x < 0.0:
        y = _sample_lut(lut, 0.0)
        return y + (_sample_lut(lut, 0.125) - y) / 0.125 * x
    return _sample_lut(lut, x)


@njit(cache=True)
def _core(r, g, b, base, settings, lut, scale, offset, contrast):
    """One pixel of encoded Rec.709 in, encoded Rec.709 out."""
    detail_amount, boost, saturation, shadow_detail, highlight_detail = settings
    pr, pg, pb = r * 0.5, g * 0.5, b * 0.5
    y = pr * 0.2126 + pg * 0.7152 + pb * 0.0722
    a = pr * 0.5 - pg * 0.25 - pb * 0.25
    bb = pg * 0.433012701892219 - pb * 0.433012701892219
    c = math.sqrt(a * a + bb * bb)
    hue = math.atan2(bb, a) / (2.0 * math.pi)
    if hue < 0.0:
        hue += 1.0
    base = base * 0.5
    detail = y - base
    mapped = _tone_sample(lut, base)
    ratio = 1.0
    if abs(base) > 0.00001:
        ratio = min(max(mapped / base, 1.0), 4.0)
    y = mapped + ratio * detail
    c *= ratio
    y += detail * (detail_amount / 100.0) * max(y * (1.0 - y), 0.0) * 4.0
    # Detail by tone (not in Negs): the same fine detail, boosted only in the shadows or only in the highlights.
    # The weight follows the smoothed tone (display value 0..1): (1-d)^2 for shadows, d^2 for highlights.
    d = min(max(2.0 * mapped, 0.0), 1.0)
    y += detail * (shadow_detail / 100.0) * (1.0 - d) * (1.0 - d)
    y += detail * (highlight_detail / 100.0) * d * d
    boost = boost / 100.0
    weight = 0.7 * boost if boost >= 0.0 else boost
    if weight != 0.0:
        c = max(c + c ** 0.4 * weight * 0.25, 0.0)
    c = max(c * (1.0 + saturation / 100.0), 0.0)
    out_r = out_g = out_b = y
    if c > 0.0:
        a = c * math.cos(hue * 2.0 * math.pi)
        bb = c * math.sin(hue * 2.0 * math.pi)
        out_r = y + a * 4.0 / 3.0
        out_g = y - a * 2.0 / 3.0 + bb * 1.154700538379252
        out_b = y - a * 2.0 / 3.0 - bb * 1.154700538379252
        correction = y - (out_r * 0.2126 + out_g * 0.7152 + out_b * 0.0722)
        out_r += correction
        out_g += correction
        out_b += correction
    out_r = ((2.0 * out_r - 0.5) * contrast + 0.5) * scale + offset
    out_g = ((2.0 * out_g - 0.5) * contrast + 0.5) * scale + offset
    out_b = ((2.0 * out_b - 0.5) * contrast + 0.5) * scale + offset
    return out_r, out_g, out_b


@njit(cache=True, parallel=True, nogil=True)
def _luminance(rgb, to709, decode_input, prophoto):
    height, width = rgb.shape[0], rgb.shape[1]
    luma = np.empty((height, width), np.float32)
    for row in prange(height):
        for col in range(width):
            r, g, b = rgb[row, col, 0], rgb[row, col, 1], rgb[row, col, 2]
            if decode_input:
                r, g, b = _decode(r, prophoto), _decode(g, prophoto), _decode(b, prophoto)
            lr = to709[0, 0] * r + to709[0, 1] * g + to709[0, 2] * b
            lg = to709[1, 0] * r + to709[1, 1] * g + to709[1, 2] * b
            lb = to709[2, 0] * r + to709[2, 1] * g + to709[2, 2] * b
            luma[row, col] = (_encode709(lr) * 0.2126 + _encode709(lg) * 0.7152
                              + _encode709(lb) * 0.0722)
    return luma


@njit(cache=True, parallel=True, nogil=True)
def _apply_pixels(rgb, base, to709, from709, decode_input, prophoto, settings, lut,
                  scale, offset, contrast, encode_output):
    height, width = rgb.shape[0], rgb.shape[1]
    out = np.empty_like(rgb)
    for row in prange(height):
        for col in range(width):
            r, g, b = rgb[row, col, 0], rgb[row, col, 1], rgb[row, col, 2]
            if decode_input:
                r, g, b = _decode(r, prophoto), _decode(g, prophoto), _decode(b, prophoto)
            lr = to709[0, 0] * r + to709[0, 1] * g + to709[0, 2] * b
            lg = to709[1, 0] * r + to709[1, 1] * g + to709[1, 2] * b
            lb = to709[2, 0] * r + to709[2, 1] * g + to709[2, 2] * b
            er, eg, eb = _core(_encode709(lr), _encode709(lg), _encode709(lb),
                               base[row, col], settings, lut, scale, offset, contrast)
            lr, lg, lb = _decode709(er), _decode709(eg), _decode709(eb)
            r = from709[0, 0] * lr + from709[0, 1] * lg + from709[0, 2] * lb
            g = from709[1, 0] * lr + from709[1, 1] * lg + from709[1, 2] * lb
            b = from709[2, 0] * lr + from709[2, 1] * lg + from709[2, 2] * lb
            r, g, b = max(r, 0.0), max(g, 0.0), max(b, 0.0)
            if encode_output:
                r, g, b = _encode(r, prophoto), _encode(g, prophoto), _encode(b, prophoto)
            out[row, col, 0], out[row, col, 1], out[row, col, 2] = r, g, b
    return out


# --------------------------------------------------------------------------- guided base
def schedule(width, height):
    radius = int(math.ceil(float(np.float32(max(width, height)) * np.float32(0.02)
                                 * np.float32(0.5))))
    sub = min(max(width // 320, 1), 4)
    if sub > radius or height < sub:
        sub = 1
    return width // sub, height // sub, max(radius // sub, 1)


@njit(cache=True)
def _axis(source, target):
    lo = np.empty(target, np.int64)
    hi = np.empty(target, np.int64)
    t = np.empty(target, np.float32)
    scale = np.float32(1.0) / np.float32(target)
    for i in range(target):
        coordinate = (np.float32(i) * scale + np.float32(0.5) * scale) * np.float32(source) - np.float32(0.5)
        coordinate = min(max(coordinate, np.float32(0.0)), np.float32(source - 1))
        low = int(math.floor(coordinate))
        lo[i] = low
        hi[i] = min(low + 1, source - 1)
        t[i] = coordinate - np.float32(low)
    return lo, hi, t


@njit(cache=True, parallel=True, nogil=True)
def _resize(source, target_w, target_h):
    height, width = source.shape
    xlo, xhi, xt = _axis(width, target_w)
    ylo, yhi, yt = _axis(height, target_h)
    out = np.empty((target_h, target_w), np.float32)
    for row in prange(target_h):
        for col in range(target_w):
            a = source[ylo[row], xlo[col]]
            b = source[ylo[row], xhi[col]]
            c = source[yhi[row], xlo[col]]
            d = source[yhi[row], xhi[col]]
            top = a + (b - a) * xt[col]
            bottom = c + (d - c) * xt[col]
            out[row, col] = top + (bottom - top) * yt[row]
    return out


@njit(cache=True, parallel=True, nogil=True)
def _combine(mean_a, mean_b, luma):
    """output = upsample(a) * luma + upsample(b), sampling the small fields directly."""
    height, width = luma.shape
    small_h, small_w = mean_a.shape
    xlo, xhi, xt = _axis(small_w, width)
    ylo, yhi, yt = _axis(small_h, height)
    out = np.empty((height, width), np.float32)
    for row in prange(height):
        for col in range(width):
            at = mean_a[ylo[row], xlo[col]] + (mean_a[ylo[row], xhi[col]] - mean_a[ylo[row], xlo[col]]) * xt[col]
            ab = mean_a[yhi[row], xlo[col]] + (mean_a[yhi[row], xhi[col]] - mean_a[yhi[row], xlo[col]]) * xt[col]
            bt = mean_b[ylo[row], xlo[col]] + (mean_b[ylo[row], xhi[col]] - mean_b[ylo[row], xlo[col]]) * xt[col]
            bb = mean_b[yhi[row], xlo[col]] + (mean_b[yhi[row], xhi[col]] - mean_b[yhi[row], xlo[col]]) * xt[col]
            a = at + (ab - at) * yt[row]
            b = bt + (bb - bt) * yt[row]
            out[row, col] = a * luma[row, col] + b
    return out


def box_mean(values, radius):
    """(2r+1) x (2r+1) mean with replicated edges, summed in float64."""
    size = 2 * radius + 1
    padded = np.pad(values.astype(np.float64), radius, mode="edge")
    total = np.cumsum(padded, axis=1)
    total = np.concatenate([np.zeros((total.shape[0], 1)), total], axis=1)
    horizontal = (total[:, size:] - total[:, :-size]) / size
    total = np.cumsum(horizontal, axis=0)
    total = np.concatenate([np.zeros((1, total.shape[1])), total], axis=0)
    return ((total[size:, :] - total[:-size, :]) / size).astype(np.float32)


def base_luma(luma):
    """Self-guided filter of the luminance (radius and sub-sampling follow the frame size)."""
    height, width = luma.shape
    if not np.isfinite(luma).all():
        raise ValueError("Prep needs finite pixel values.")
    small_w, small_h, radius = schedule(width, height)
    small = luma if (small_w, small_h) == (width, height) else _resize(luma, small_w, small_h)
    mean = box_mean(small, radius)
    square = box_mean(small * small, radius)
    variance = np.maximum(square - mean * mean, 0.0)
    a = variance / np.maximum(variance + np.float32(0.01), np.float32(0.0001))
    b = mean - a * mean
    mean_a, mean_b = box_mean(a, radius), box_mean(b, radius)
    if (small_w, small_h) == (width, height):
        return (mean_a * luma + mean_b).astype(np.float32)
    return _combine(np.ascontiguousarray(mean_a), np.ascontiguousarray(mean_b), luma)


# --------------------------------------------------------------------------- public API
def clean(prep):
    """The non-zero settings as floats, or an empty dict for an exact bypass."""
    return {key: float(prep[key]) for key in PREP_KEYS if prep and prep.get(key)}


def _matrices(space):
    import colour
    source = colour.RGB_COLOURSPACES[space]
    to709 = np.asarray(colour.matrix_RGB_to_RGB(source, colour.RGB_COLOURSPACES["sRGB"], "Bradford"),
                       np.float64)
    return np.ascontiguousarray(to709), np.ascontiguousarray(np.linalg.inv(to709))


def _blockwise(rgb, space, name):
    import colour
    function = getattr(colour.RGB_COLOURSPACES[space], name)
    out = np.empty_like(rgb)
    for start in range(0, rgb.shape[0], 128):
        out[start:start + 128] = function(np.maximum(rgb[start:start + 128], 0) if name == "cctf_encoding"
                                          else rgb[start:start + 128])
    return out


def apply(rgb, prep, space):
    """Return `rgb` (encoded float32 in `space`) with Prep applied; unchanged if all zero."""
    values = clean(prep)
    if not values:
        return rgb
    rgb = np.ascontiguousarray(rgb, dtype=np.float32)
    exposure = values.pop("exposure", 0.0)
    if exposure:
        # Scene placement (Negs "Prep exposure"): a plain gain in linear light, applied before the other
        # controls so that Highlights and Shadows see the already placed picture.
        linear = _blockwise(rgb, space, "cctf_decoding")
        linear *= np.float32(2.0 ** exposure)
        rgb = np.ascontiguousarray(_blockwise(linear, space, "cctf_encoding"), dtype=np.float32)
        if not values:
            return rgb
    to709, from709 = _matrices(space)
    fast = space in FAST_SPACES
    prophoto = space == "ProPhoto RGB"
    source = rgb if fast else _blockwise(rgb, space, "cctf_decoding")
    luma = _luminance(source, to709, fast, prophoto)
    base = base_luma(luma)
    del luma
    lut = tone_lut(values.get("highlights", 0.0), values.get("shadows", 0.0))
    scale, offset = affine(values.get("lift", 0.0), values.get("gain", 0.0), values.get("black", 0.0), values.get("white", 0.0))
    contrast = 1.5 ** (values.get("contrast", 0.0) / 100.0)
    settings = (values.get("midtone_detail", 0.0), values.get("color_boost", 0.0),
                values.get("saturation", 0.0), values.get("shadow_detail", 0.0),
                values.get("highlight_detail", 0.0))
    result = _apply_pixels(source, base, to709, from709, fast, prophoto, settings, lut,
                           scale, offset, contrast, fast)
    return result if fast else _blockwise(result, space, "cctf_encoding")


def prime():
    """Compile the kernels during project setup."""
    sample = np.full((24, 32, 3), .4, np.float32)
    apply(sample, {"highlights": -10, "shadows": 10}, "sRGB")
    apply(sample, {"highlights": -10}, "ProPhoto RGB")
