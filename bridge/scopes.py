"""Waveform picture of the viewed photo (view only, never part of a recipe or an export)."""

SCOPE_SIZE = (768, 480)      # waveform picture: taller than the histogram, brightness needs the height
SCALE_WIDTH = 44             # strip on the left of the waveform for the 0 to 100 numbers
SCALE_LEVELS = (0, 25, 50, 75, 100)   # numbers and reference lines
CLIP_SHARE = 0.005           # a pane's 0 or 100 line lights up when this share of its pixels (1 in 200) sits on level 0 or 255


def _font(size):
    from PIL import ImageFont
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def waveform_side_by_side(images, kind="luma"):
    """The pinned photos and the viewed one (last) as separate waveforms in one picture, labelled."""
    from PIL import Image, ImageDraw

    count = len(images)
    out_w, out_h = SCOPE_SIZE
    canvas = Image.new("RGB", (out_w, out_h), (39, 39, 39))
    part = out_w // count
    names = ["Pinned"] * (count - 1) + ["Now"]
    if count > 2:
        names = ["Pinned %d" % (n + 1) for n in range(count - 1)] + ["Now"]
    draw = ImageDraw.Draw(canvas)
    for number, image in enumerate(images):
        pane = waveform_image(image, kind, (part, out_h))
        canvas.paste(pane, (number * part, 0))
        draw.text((number * part + SCALE_WIDTH + 8, 14), names[number], fill=(255, 255, 255), font=_font(24))
    return canvas


def waveform_image(img, kind="luma", size=None):
    """Brightness (up, 0 to 100) against position in the photo (left to right). Luma, or RGB as a parade of three."""
    import numpy as np
    from PIL import Image, ImageDraw

    pixels = np.asarray(img.convert("RGB"))
    height, width = pixels.shape[:2]
    out_w, out_h = size or SCOPE_SIZE
    scale = 2
    w, h = out_w * scale, out_h * scale
    left, pad = SCALE_WIDTH * scale, 9 * scale          # room for the 0-100 numbers, and a little air above 100 / below 0
    top, bottom = pad, h - pad
    plot_h, plot_w = bottom - top, w - left
    if kind == "luma":
        series = [pixels[..., 0] * 0.2126 + pixels[..., 1] * 0.7152 + pixels[..., 2] * 0.0722]
        tints = [(205, 205, 205)]
    else:
        series = [pixels[..., c].astype(np.float64) for c in range(3)]
        tints = [(255, 22, 22), (22, 245, 70), (48, 108, 255)]
    panes = len(series)
    pane_w = plot_w // panes
    canvas = np.empty((h, w, 3), dtype=np.float64)
    canvas[:] = (39, 39, 39)
    canvas[top:bottom, left:] = (27, 27, 27)
    # Level 0..100 -> picture row.
    def row_of(level):
        return int(round(bottom - 1 - level / 100.0 * (plot_h - 1)))
    for s, values in enumerate(series):
        # Count on a grid with one column per output pixel (before the 2x drawing), then stretch it.
        base_w = max(pane_w // scale, 1)
        cols = np.minimum(np.arange(width) * base_w // width, base_w - 1)
        levels = np.clip(np.rint(values), 0, 255).astype(np.intp)
        index = (cols[None, :] * 256 + levels).ravel()
        counts = np.bincount(index, minlength=base_w * 256).reshape(base_w, 256).astype(np.float64)   # (column, level)
        per_column = height * (width / base_w)
        level_of_row = np.clip(np.rint((bottom - 1 - np.arange(top, bottom)) / (plot_h - 1) * 255), 0, 255).astype(np.intp)
        grid = np.repeat(counts.T[level_of_row], scale, axis=1)[:, :pane_w]
        if grid.shape[1] < pane_w:
            grid = np.pad(grid, ((0, 0), (0, pane_w - grid.shape[1])), mode="edge")
        gain = 256.0 / max(per_column, 1.0) * (1.4 if panes == 1 else 3.4)
        glow = 1.0 - np.exp(-grid * gain)
        x0 = left + s * pane_w
        part = canvas[top:bottom, x0:x0 + pane_w]
        tint = np.array(tints[s], dtype=np.float64)
        coloured = part + (tint - part) * (glow[..., None] * 0.99)
        canvas[top:bottom, x0:x0 + pane_w] = coloured
    # Reference lines at the numbered levels; the lines at 0 and 100 are the ones that matter.
    for level in SCALE_LEVELS:
        row = row_of(level)
        shade = (95, 95, 95) if level in (0, 100) else (53, 53, 53)
        band = canvas[row - 1:row + 1, left:]
        canvas[row - 1:row + 1, left:] = np.where(band > 60, band, shade)
    # Clipping: the 0 or 100 line of a pane lights up in the pane's colour when pixels really sit on level 0 or 255.
    for s, values in enumerate(series):
        levels = np.rint(values)
        x0 = left + s * pane_w
        for level, hit in ((0, levels <= 0), (100, levels >= 255)):
            if float(hit.mean()) >= CLIP_SHARE:
                row = row_of(level)
                lit = (240, 240, 240) if panes == 1 else tuple(min(255, int(c * 0.5 + 128)) for c in tints[s])
                canvas[row - 2:row + 2, x0:x0 + pane_w] = lit
    for s in range(1, panes):
        canvas[top:bottom, left + s * pane_w - 1:left + s * pane_w + 1] = (73, 73, 73)
    frame = (107, 107, 107)
    canvas[top:top + scale, left:] = frame
    canvas[bottom - scale:bottom, left:] = frame
    canvas[top:bottom, left:left + scale] = frame
    canvas[top:bottom, w - scale:] = frame
    image = Image.fromarray(np.clip(canvas, 0, 255).astype(np.uint8))
    draw = ImageDraw.Draw(image)
    font = _font(18 * scale)
    for level in SCALE_LEVELS:
        draw.text((left - 5 * scale, row_of(level)), str(level), fill=(200, 200, 200), font=font, anchor="rm")
    return image.resize((out_w, out_h), Image.Resampling.LANCZOS)
