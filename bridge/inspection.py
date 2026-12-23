"""Compose split views, RGB histograms and native-resolution regions for Lightroom."""

import json
from pathlib import Path

from bridge.preview_canvas import parse_box


TONES = ("off", "shadow_detail", "midtone_detail", "highlight_detail", "halation")
HIST_MODES = ("rgb", "luma")
SCOPES = ("histogram", "waveform")
HIST_SIZE = (768, 320)
HIST_LABELS = 0      # no label strip: the histogram has no numbers (the waveform carries the 0-100 scale)
CLIP_SHARE = 0.005  # exposure flag: this share of the pixels (1 in 200) has all three channels (or the luma) on level 0 or 255; a few edge pixels pushed to 0 by sharpening in the small preview stay below it
COLOR_CLIP_SHARE = 0.005  # colour flag: one channel alone needs this share (1 in 200)


REFERENCE_TINTS = ((255, 255, 255), (255, 205, 70))   # line colours of the first and second pinned photo


def _luma_counts(img):
    """Brightness counts (256 levels) as a share of the pixels, so photos of any size compare."""
    import numpy as np
    pixels = np.asarray(img.convert("RGB")).astype(np.float64)
    y = pixels[..., 0] * 0.2126 + pixels[..., 1] * 0.7152 + pixels[..., 2] * 0.0722
    counts = np.bincount(np.clip(np.rint(y), 0, 255).astype(np.intp).ravel(), minlength=256)[:256].astype(np.float64)
    return counts / max(counts.sum(), 1.0)


def reference_summary(shown, references):
    """One line per pinned photo: how the viewed photo differs in brightness and warmth. Only informs, changes nothing."""
    import numpy as np

    def levels(img):
        x = np.asarray(img.convert("RGB")).astype(np.float64) / 255
        linear = np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)
        luminance = float((linear * (0.2126, 0.7152, 0.0722)).sum(axis=2).mean())
        warmth = float(np.log2(max(linear[..., 0].mean(), 1e-6) / max(linear[..., 2].mean(), 1e-6)))
        return luminance, warmth
    now_l, now_w = levels(shown)
    lines = []
    for number, reference in enumerate(references, 1):
        ref_l, ref_w = levels(reference)
        ev = float(np.log2(max(now_l, 1e-6) / max(ref_l, 1e-6)))
        warm = now_w - ref_w
        brightness = "about the same brightness" if abs(ev) < 0.15 else "%.1f EV %s" % (abs(ev), "darker" if ev < 0 else "brighter")
        tint = "about the same warmth" if abs(warm) < 0.08 else ("warmer" if warm > 0 else "cooler")
        name = "pinned" if len(references) == 1 else "pinned %d" % number
        lines.append("Now vs %s: %s, %s" % (name, brightness, tint))
    return lines


ZEBRA_PERIOD = 7     # width of one zebra stripe in pixels


def clip_overlay(img, blown=True, colour=False):
    """Marks clipping on a copy of the picture (view only). Blown: red where all three channels are at the top (pure white),
    blue where all are at the bottom (pure black), like Lightroom. Colour: black and yellow zebra stripes where a single
    channel is at its limit while the others are not (a colour saturated so far that it loses detail)."""
    import numpy as np
    from PIL import Image

    pixels = np.array(img.convert("RGB"))
    top, bottom = pixels.min(axis=2), pixels.max(axis=2)
    white, black = top >= 250, bottom <= 5
    if colour:
        single = ((bottom >= 250) & ~white) | ((top <= 2) & (bottom >= 40))
        yy, xx = np.mgrid[0:pixels.shape[0], 0:pixels.shape[1]]
        stripe = ((xx + yy) // ZEBRA_PERIOD) % 2 == 0
        pixels[single & stripe] = (255, 220, 0)
        pixels[single & ~stripe] = (0, 0, 0)
    if blown:
        pixels[white] = (255, 30, 30)
        pixels[black] = (40, 90, 255)
    return Image.fromarray(pixels)


def add_reference_note(image, lines):
    """The summary lines on top of a scope picture, on a dark strip so they stay readable."""
    from PIL import ImageDraw, ImageFont
    if not lines:
        return image
    image = image.convert("RGB")
    draw = ImageDraw.Draw(image, "RGBA")
    try:
        font = ImageFont.load_default(size=22)
    except TypeError:
        font = ImageFont.load_default()
    height = 12 + 30 * len(lines)
    top = image.height - height - 8
    draw.rectangle((8, top, image.width - 8, image.height - 8), fill=(20, 20, 20, 215))
    for number, line in enumerate(lines):
        tint = REFERENCE_TINTS[min(number, len(REFERENCE_TINTS) - 1)] if len(lines) > 1 else REFERENCE_TINTS[0]
        draw.text((18, top + 8 + 30 * number), line, fill=tint, font=font)
    return image


def histogram_image(img, kind="rgb", references=()):
    """The histogram picture (view only). RGB: three translucent areas that add up to grey where they overlap.
    Luma: one grey area from the Rec. 709 brightness. Height is linear in the count, like Lightroom's histogram,
    with the tallest ordinary level as full height. A small square in a top corner appears only when pixels really sit on
    level 0 or 255: a light one for exposure (luma, or all three channels), a coloured one for a single channel
    that clips over a larger share."""
    import numpy as np
    from PIL import Image

    pixels = np.asarray(img.convert("RGB"))
    total = pixels.shape[0] * pixels.shape[1]
    if kind == "luma":
        y = pixels[..., 0] * 0.2126 + pixels[..., 1] * 0.7152 + pixels[..., 2] * 0.0722
        counts = np.bincount(np.rint(y).astype(np.intp).ravel(), minlength=256)[:256][None, :].astype(np.float64)
    else:
        counts = np.stack([np.bincount(pixels[..., c].ravel(), minlength=256)[:256] for c in range(3)]).astype(np.float64)
    # Flags per side: an exposure flag (luma, or all three channels together) and, in RGB, colour flags for
    # single channels that clip over a larger share. One saturated channel in a few shadows is not underexposure.
    flags = []
    for end in (0, 255):
        share = counts[:, end] / total
        # Exposure: the brightness, or all three channels on the same pixel (not just each somewhere).
        joint = share[0] if kind == "luma" else float(np.all(pixels == end, axis=2).mean())
        exposure = bool(joint >= CLIP_SHARE)
        colors = [] if kind == "luma" else [] if share.min() >= COLOR_CLIP_SHARE else [int(c) for c in np.nonzero(share >= COLOR_CLIP_SHARE)[0]]
        flags.append(([-1] if exposure else []) + colors)
    # Soften single-level noise; the tallest ordinary level is full height, so a spike on the very first or
    # last level runs off the top instead of flattening everything else.
    kernel = np.array([1, 4, 6, 4, 1], dtype=np.float64) / 16
    smooth = np.stack([np.convolve(np.pad(row, 2, mode="edge"), kernel, mode="valid") for row in counts])
    full = max(smooth[:, 2:254].max(), 1.0)
    width, height = HIST_SIZE
    scale = 2
    w, h = width * scale, height * scale
    plot = h - HIST_LABELS * scale
    x = np.linspace(0, 255, w)
    ratio = np.clip(np.stack([np.interp(x, np.arange(256), row) for row in smooth]) / full, 0, 1)
    tops = ratio * (plot - 10 * scale) * 0.95
    rows = (plot - 1 - np.arange(plot))[:, None]     # height above the plot bottom, per picture row
    canvas = np.empty((h, w, 3), dtype=np.float64)
    canvas[:] = (39, 39, 39)                          # the panel colour behind the picture
    canvas[:plot] = (27, 27, 27)
    # Each series lights its own colour channel to the same level, so where all three overlap the area is neutral grey.
    present = rows[None, :, :] < tops[:, None, :]     # (series, plot, w)
    high, low = 205, 38
    if kind == "luma":
        covered = present[0]
        lit = np.full((plot, w, 3), float(high))
    else:
        covered = present.any(axis=0)
        lit = np.where(np.moveaxis(present, 0, 2), float(high), float(low))
    area = np.where(covered[..., None], lit, canvas[:plot])
    # Quarter lines over the curve: lighter on the background, darker on the light area.
    for fraction in (0.25, 0.5, 0.75):
        col = slice(int(w * fraction) - 1, int(w * fraction) + 1)
        area[:, col] = np.where(covered[:, col, None], area[:, col] * 0.6, (63, 63, 63))
    canvas[:plot] = area
    # Clipping flags: left = black, right = white; in RGB one per clipped channel.
    flag_colors = {-1: (240, 240, 240), 0: (236, 70, 70), 1: (70, 214, 104), 2: (84, 134, 255)}
    size, gap = 14 * scale, 5 * scale   # the panel shows this picture at about 45%, so these stay small but visible
    yy, xx = np.mgrid[0:size, 0:size]
    corner = (xx + yy) < size            # right angle at the top-left corner of the square
    for side, items in enumerate(flags):
        shape = corner if side == 0 else corner[:, ::-1]
        shown = list(items) if items else [None]   # nothing clipped: one faint triangle, almost invisible
        for n, index in enumerate(shown):
            left = gap + n * (size + gap) if side == 0 else w - gap - size - n * (size + gap)
            region = canvas[gap:gap + size, left:left + size]
            region[shape] = (61, 61, 61) if index is None else flag_colors[index]
    # Frame around the plot: the left wall is black (0), the right wall white (255).
    frame, thick = (107, 107, 107), scale
    canvas[:thick, :] = frame
    canvas[plot - thick:plot, :] = frame
    canvas[:plot, :thick] = frame
    canvas[:plot, w - thick:] = frame
    out = Image.fromarray(np.clip(canvas, 0, 255).astype(np.uint8))
    if references:
        # Pinned photos: their brightness as a line over the histogram, each in its own colour, scaled like the photo.
        from PIL import ImageDraw
        draw = ImageDraw.Draw(out)
        for number, reference in enumerate(references):
            share = _luma_counts(reference)
            ref_smooth = np.convolve(np.pad(share * total, 2, mode="edge"), kernel, mode="valid")
            line_y = plot - 1 - np.clip(np.interp(x, np.arange(256), ref_smooth) / full, 0, 1) * (plot - 10 * scale) * 0.95
            draw.line(list(zip(np.arange(w).tolist(), line_y.tolist())), fill=REFERENCE_TINTS[min(number, 1)], width=2 * scale)
    return out.resize((width, height), Image.Resampling.LANCZOS)


def detail_effect(rgb, tone, values):
    """Where one Prep detail control changes the picture, 0..1 per pixel, for an sRGB picture (0..1, h x w x 3).

    Prep is run twice, with the control at its current value and with it at zero, and the brightness
    difference is shown: black while the slider is at zero, the affected area appearing as it is raised."""
    import numpy as np
    from bridge import prep

    key = tone.replace("_detail", "") + "_detail"
    values = {k: float(v) for k, v in (values or {}).items() if k in prep.PREP_KEYS}
    with_control = dict(values)
    without_control = dict(values)
    without_control[key] = 0.0
    rgb = np.ascontiguousarray(rgb, dtype=np.float32)
    weights = np.array([.2126, .7152, .0722], np.float32)
    from bridge import rust_engine
    if rust_engine.available():
        def run(v):
            return rust_engine.prep_apply(rgb, json.dumps({"prep_" + k: x for k, x in v.items()}), "sRGB")
    else:
        def run(v):
            return prep.apply(rgb, v, "sRGB")
    change = np.abs((run(with_control) - run(without_control)) @ weights)
    # A fixed gain keeps a stronger setting brighter. The soft knee (1 - e^-x) is linear for faint changes, so the
    # usual slider values (5 to 30) are clearly visible, and it levels off instead of clipping at strong ones.
    # Differences below about 0.2% are rounding noise in the two renders, not an effect.
    return 1.0 - np.exp(-np.maximum(change - 0.002, 0.0) * 30.0)


HALATION_REFERENCE = 0.015  # extra exposure, in stops, that lights a channel almost fully; fixed, so a stronger setting looks brighter
HALATION_FLOOR = 0.02  # linear light below which the relative change stops counting (deep shadow)


def halation_map(srgb, setup, frame_fraction=1.0):
    """The light halation adds, as a picture (0..1 per channel, h x w x 3) for an sRGB picture (0..1).

    It is the engine's own halation step (highlight boost, then the sum of blurred bounces scaled by each
    channel's strength) measured on the photo: black where nothing is added, and in the colour of the halation
    (red for a normal film, following Advanced halation) where light bleeds. A view only."""
    import numpy as np
    from bridge import print_output
    from bridge.recipe import make_params, parse_recipe
    from spektrafilm.model.diffusion import boost_highlights
    from spektrafilm.utils.fast_gaussian_filter import fast_gaussian_filter

    physical, post = parse_recipe(setup["options"])
    rgb = np.ascontiguousarray(srgb, dtype=np.float32)
    if post.get("prep"):
        from bridge import prep
        rgb = prep.apply(rgb, post["prep"], "sRGB")
    if not physical.halation_on:
        return np.zeros_like(rgb)
    params = make_params(setup["film"], setup["paper"], physical, preview=True, frame_fraction=frame_fraction)
    halo = params.film_render.halation
    import colour
    curve = colour.RGB_COLOURSPACES[print_output.colour_name("srgb")]
    linear = np.ascontiguousarray(curve.cctf_decoding(rgb), dtype=np.float64)
    boost_highlights(linear, halo.boost_ev, halo.boost_range, halo.protect_ev, out=linear)
    pixel_um = params.camera.film_format_mm * 1000.0 / max(linear.shape[:2])
    strength = np.asarray(halo.halation_strength, dtype=np.float64) * float(halo.halation_amount)
    sigma = np.asarray(halo.halation_first_sigma_um, dtype=np.float64) * float(halo.halation_spatial_scale) / pixel_um
    bounces = int(halo.halation_n_bounces)
    if bounces < 1 or not np.any(strength > 0) or not np.any(sigma > 0):
        return np.zeros_like(rgb)
    weights = np.array([halo.halation_bounce_decay ** k for k in range(bounces)], dtype=np.float64)
    weights /= weights.sum()
    blurred = np.zeros_like(linear)
    for k, weight in enumerate(weights, start=1):
        blurred += weight * fast_gaussian_filter(linear, np.maximum(sigma * np.sqrt(k), 1e-6))
    # What the film records after halation, against what it would record without it. Halation spreads light from bright
    # areas into their surroundings, so it matters where that spill is large next to the local light; inside broad
    # even areas the renormalised result equals the original and nothing shows.
    after = (linear + strength * blurred) / (1.0 + strength) if halo.halation_renormalize else linear + strength * blurred
    gain = np.maximum(after - linear, 0.0) / (linear + HALATION_FLOOR)
    stops = np.log2(1.0 + gain)
    return 1.0 - np.exp(-(stops / HALATION_REFERENCE) ** 2)


def configure_parser(commands):
    crop = commands.add_parser("crop-input")
    crop.add_argument("--input", type=Path, required=True)
    crop.add_argument("--output", type=Path, required=True)
    crop.add_argument("--info", type=Path, required=True)
    crop.add_argument("--x", type=float, default=0.5)
    crop.add_argument("--y", type=float, default=0.5)
    crop.add_argument("--box", type=parse_box, default=(512, 320))
    thumb = commands.add_parser("thumb")
    thumb.add_argument("--input", type=Path, required=True)
    thumb.add_argument("--output", type=Path, required=True)
    thumb.add_argument("--size", type=parse_box, default=(224, 150))
    pick = commands.add_parser("sample")
    pick.add_argument("--input", type=Path, required=True)
    pick.add_argument("--output", type=Path, required=True)
    pick.add_argument("--x", type=float, required=True)
    pick.add_argument("--y", type=float, required=True)
    view = commands.add_parser("inspect")
    for key in ("before", "after", "output", "histogram"):
        view.add_argument("--" + key, type=Path, required=True)
    view.add_argument("--position", type=int, default=50)
    view.add_argument("--tone", choices=TONES, default="off")
    view.add_argument("--prep-json", default="{}")
    view.add_argument("--halation-json", default="{}")
    view.add_argument("--hist", choices=HIST_MODES, default="rgb")
    view.add_argument("--scope", choices=SCOPES, default="histogram")
    view.add_argument("--mode", choices=("before", "after", "split"), default="split")
    view.add_argument("--orient", choices=("v", "h"), default="v")  # split divider: v = vertical, h = horizontal
    view.add_argument("--info", type=Path)
    view.add_argument("--clip-blown", action="store_true")    # mark pure white (red) and pure black (blue) on the picture
    view.add_argument("--clip-colour", action="store_true")   # zebra stripes where a single colour channel is at its limit
    view.add_argument("--reference", type=Path, action="append", default=[])   # pinned photos shown in the scope (up to two)
    view.add_argument("--box", type=parse_box, default=(512, 320))
    view.add_argument("--scale", type=float, default=1.0)


def make_thumbnail(args):
    """A small JPEG of the 16-bit TIFF that Lightroom rendered for the preview, for the photo strip.

    Used for the photo the window opened on: the thumbnail Lightroom hands out for it can come back white while
    the window is still exporting that same photo. The TIFF is thinned out first, so this stays quick."""
    import numpy as np
    import tifffile
    from PIL import Image
    from bridge.print_output import honor_input_profile

    with tifffile.TiffFile(args.input) as photo:
        page = photo.pages[0]
        tag = page.tags.get(34675)
        icc = tag.value if tag is not None else None
        if page.photometric.name != "RGB" or page.bitspersample != 16 or page.samplesperpixel != 3:
            raise ValueError("Input must be a 16-bit RGB TIFF rendered by Lightroom.")
        rgb = page.asarray()
        if page.planarconfig == 2:
            rgb = np.moveaxis(rgb, 0, -1)
        orientation = page.tags.get("Orientation")
        direction = orientation.value if orientation else 1
    if direction >= 5:
        rgb = rgb.swapaxes(0, 1)
    if direction in (2, 3, 6, 7):
        rgb = rgb[:, ::-1]
    if direction in (3, 4, 7, 8):
        rgb = rgb[::-1]
    width, height = args.size
    step = max(1, min(rgb.shape[0] // (2 * height), rgb.shape[1] // (2 * width)))
    small = np.ascontiguousarray(rgb[::step, ::step], dtype=np.float32) / 65535.0
    small = np.clip(honor_input_profile(small, icc, "srgb"), 0, 1)
    image = Image.fromarray(np.rint(small * 255).astype(np.uint8))
    image.thumbnail((width, height), Image.Resampling.LANCZOS)
    image.save(args.output, quality=88)


def crop_input(args):
    import numpy as np
    import tifffile

    if not all(0 <= v <= 1 for v in (args.x, args.y)):
        raise ValueError("Region center must be in the range 0–1.")
    with tifffile.TiffFile(args.input) as photo:
        page = photo.pages[0]
        if page.samplesperpixel != 3 or page.bitspersample != 16 or page.sampleformat != 1:
            raise ValueError("A native-resolution region requires an unsigned 16-bit RGB TIFF.")
        try:
            frame = tifffile.memmap(args.input, page=0, mode="r")
        except ValueError:
            frame = page.asarray()
        if page.planarconfig == 2:
            frame = np.moveaxis(frame, 0, -1)
        orientation = int(page.tags.valueof("Orientation", default=1))
        if orientation >= 5:
            frame = frame.swapaxes(0, 1)
        if orientation in (2, 3, 6, 7):
            frame = frame[:, ::-1]
        if orientation in (3, 4, 7, 8):
            frame = frame[::-1]
        h, w = frame.shape[:2]
        target_w, target_h = getattr(args, "box", (512, 320))
        width, height = min(target_w, w), min(target_h, h)
        left = min(w-width, max(0, round(args.x*w-width/2)))
        top = min(h-height, max(0, round(args.y*h-height/2)))
        # Render neighbouring pixels as well so blur kernels have context.
        x0, y0 = max(0,left-96), max(0,top-96)
        x1, y1 = min(w,left+width+96), min(h,top+height+96)
        icc = page.tags.valueof("InterColorProfile")
        tifffile.imwrite(args.output, frame[y0:y1,x0:x1], photometric="rgb", iccprofile=icc)
    args.info.write_text(json.dumps({
        "box": [left-x0, top-y0, left-x0+width, top-y0+height],
        "fraction": max(x1-x0,y1-y0) / max(w,h),
        "size": [w, h],
    }), encoding="utf8")


_SAMPLED = {"key": None, "rgb": None}
SAMPLE_RADIUS = 2           # 5 x 5 pixels around the click
LUMA_WEIGHTS = (.2126, .7152, .0722)


def read_rgb(path):
    """The photo as float RGB 0 to 1, upright. Only the last one is kept, so a run of clicks reads the file once."""
    import numpy as np
    import tifffile

    info = path.stat()
    key = (str(path), info.st_mtime_ns, info.st_size)
    if _SAMPLED["key"] != key:
        with tifffile.TiffFile(path) as photo:
            page = photo.pages[0]
            if page.samplesperpixel != 3 or page.bitspersample != 16 or page.sampleformat != 1:
                raise ValueError("The original must be an unsigned 16-bit RGB TIFF.")
            frame = page.asarray()
            if page.planarconfig == 2:
                frame = np.moveaxis(frame, 0, -1)
            orientation = int(page.tags.valueof("Orientation", default=1))
        if orientation >= 5:
            frame = frame.swapaxes(0, 1)
        if orientation in (2, 3, 6, 7):
            frame = frame[:, ::-1]
        if orientation in (3, 4, 7, 8):
            frame = frame[::-1]
        _SAMPLED["rgb"] = np.ascontiguousarray(frame, dtype=np.float32) / 65535.0
        _SAMPLED["key"] = key
    return _SAMPLED["rgb"]


def colour_of(rgb):
    """Luma, channels, hue (0 to 1, red = 0) and chroma of one colour, as the colour curves read them."""
    import math

    r, g, b = (float(v) for v in rgb)
    a, d = 2*r - g - b, math.sqrt(3.0)*(g - b)
    return {"r": r, "g": g, "b": b,
            "luma": min(max(LUMA_WEIGHTS[0]*r + LUMA_WEIGHTS[1]*g + LUMA_WEIGHTS[2]*b, 0.0), 1.0),
            "hue": (math.atan2(d, a)/(2*math.pi)) % 1.0,
            "chroma": math.hypot(a, d)/2}


def sample_point(args):
    """Average colour around a point of the photo (x and y are fractions of its width and height)."""
    if not all(0 <= v <= 1 for v in (args.x, args.y)):
        raise ValueError("The sampled point must be inside the photo.")
    frame = read_rgb(args.input)
    h, w = frame.shape[:2]
    cx, cy = min(w-1, int(args.x*w)), min(h-1, int(args.y*h))
    block = frame[max(0, cy-SAMPLE_RADIUS):cy+SAMPLE_RADIUS+1, max(0, cx-SAMPLE_RADIUS):cx+SAMPLE_RADIUS+1]
    args.output.write_text(json.dumps(colour_of(block.reshape(-1, 3).mean(axis=0))), encoding="utf8")


def inspection_view(args):
    import numpy as np
    from PIL import Image, ImageDraw, ImageOps

    if not 0 <= args.position <= 100:
        raise ValueError("Divider position must be between 0 and 100.")
    box = json.loads(args.info.read_text(encoding="utf8"))["box"] if args.info else None
    def display(path, picture=None):
        if picture is None:
            with Image.open(path) as source:
                picture = ImageOps.exif_transpose(source).convert("RGB")
        img = picture
        if box:
            img = img.crop(tuple(box))
            scale = getattr(args, "scale", 1.0)
            if scale != 1.0:
                # A native-resolution crop shown smaller, like zooming out on the real pixels.
                size = (max(1, round(img.width*scale)), max(1, round(img.height*scale)))
                img = img.resize(size, Image.Resampling.LANCZOS)
            return img
        img.thumbnail(getattr(args, "box", (512, 320)), Image.Resampling.LANCZOS)
        return img
    before, after = display(args.before), display(args.after)
    if before.size != after.size:
        raise ValueError("Before and after comparison requires matching image geometry.")
    composed = before if args.mode == "before" else after.copy()
    if args.mode == "split":
        if getattr(args, "orient", "v") == "h":
            # Horizontal divider: the original on top, the result below.
            split = round(before.height * args.position / 100)
            if split:
                composed.paste(before.crop((0,0,before.width,split)), (0,0))
            if 0 < split < before.height:
                ImageDraw.Draw(composed).line((0,split,before.width,split), fill="white")
        else:
            split = round(before.width * args.position / 100)
            if split:
                composed.paste(before.crop((0,0,split,before.height)), (0,0))
            if 0 < split < before.width:
                ImageDraw.Draw(composed).line((split,0,split,before.height), fill="white")
    if getattr(args, "tone", "off") == "halation":
        # A view only: black, with the light halation adds shown in its own colour. Active whenever Film halation is on.
        with Image.open(args.before) as source:
            full = np.asarray(ImageOps.exif_transpose(source).convert("RGB"), dtype=np.float32) / 255
        setup = json.loads(getattr(args, "halation_json", "{}") or "{}")
        fraction = json.loads(args.info.read_text(encoding="utf8")).get("fraction", 1.0) if args.info else 1.0
        light = np.round(255 * halation_map(full, setup, fraction)).astype(np.uint8)
        composed = display(args.before, Image.fromarray(light))
    elif getattr(args, "tone", "off") != "off":
        # A view only: grey = how much the chosen Prep detail control changes each pixel. Never part of a recipe or an export.
        # The Prep controls act on the photo before the film, so the effect is measured on the original.
        shown = np.asarray(before, dtype=np.float32) / 255
        gray = np.round(255 * detail_effect(shown, args.tone, json.loads(getattr(args, "prep_json", "{}")))).astype(np.uint8)
        composed = Image.fromarray(np.repeat(gray[:, :, None], 3, axis=2))
    if getattr(args, "clip_blown", False) or getattr(args, "clip_colour", False):
        composed = clip_overlay(composed, getattr(args, "clip_blown", False), getattr(args, "clip_colour", False))
    composed.save(args.output, quality=97, subsampling=0)
    # Split mode reports the processed photo's histogram, independent of divider position.
    shown = before if args.mode == "before" else after
    references = []
    for path in list(getattr(args, "reference", None) or [])[:2]:
        try:
            with Image.open(path) as source:
                picture = ImageOps.exif_transpose(source).convert("RGB")
            picture.thumbnail((512, 512), Image.Resampling.LANCZOS)
            references.append(picture)
        except (OSError, ValueError):
            continue     # a pinned picture that cannot be read is left out
    if getattr(args, "scope", "histogram") == "waveform":
        from bridge.scopes import waveform_image, waveform_side_by_side
        kind = "luma" if getattr(args, "hist", "rgb") == "luma" else "rgb"
        scope = waveform_side_by_side(references + [shown], kind) if references else waveform_image(shown, kind)
    else:
        scope = histogram_image(shown, getattr(args, "hist", "rgb"), references)
    add_reference_note(scope, reference_summary(shown, references)).save(args.histogram)


def run(args):
    if args.command == "crop-input":
        crop_input(args)
    elif args.command == "thumb":
        make_thumbnail(args)
    elif args.command == "sample":
        sample_point(args)
    else:
        inspection_view(args)
