"""Optional per-film grain: scale the engine's single grain level by each film's RMS granularity.

The engine this plugin uses (spektrafilm main) has one grain setting for every film. Newer
spektrafilm work (the experimental branch, used by Negs) stores an RMS granularity per film in
a grain.toml table. That branch also rewrote the grain model, so there is no exact conversion.
Selwyn's law says RMS granularity grows with the square root of the grain area, so the grain
amplitude is scaled by (film RMS / reference). The references were measured against the newer
engine: the grain this engine gives every film matches a film of about RMS 10.5 (negatives) and
18.5 (slides), so a film finer than that comes out finer, as it does in the newer engine.
Slide films are measured on a different scale from negatives, so they use their own reference. Black-and-white films, whose RMS values are on yet
another scale, and films without an entry are left unchanged.
"""

from functools import lru_cache
from pathlib import Path
import tomllib

TABLE = Path(__file__).resolve().parents[1] / "assets" / "grain-presets.toml"
REFERENCE_RMS = 10.5       # fitted to the newer engine on negatives (Portra 400 = 4.5, Gold 200 = 5.0, Portra 800 = 6.0)
REFERENCE_RMS_SLIDE = 18.5  # fitted to the newer engine on slides (Provia 100F = 8.0, Velvia 100 = 8.0)
LOWEST, HIGHEST = 0.2, 3.0  # keep a profile typo from producing absurd grain


@lru_cache(maxsize=1)
def table():
    with TABLE.open("rb") as handle:
        return tomllib.load(handle)


def rms(film):
    key = film[len("negs_"):] if film.startswith("negs_") else film
    values = table().get(key, {}).get("rms_granularity")
    return sum(values) / len(values) if values else None


def factor(film, positive=False, bw=False):
    """Grain amplitude multiplier for this film (1.0 when the film has no preset or is black and white)."""
    value = rms(film)
    if not value or bw:
        return 1.0
    return min(HIGHEST, max(LOWEST, value / (REFERENCE_RMS_SLIDE if positive else REFERENCE_RMS)))



# --- the newer engine's grain, with each film's own settings -------------------------------------------------

@lru_cache(maxsize=1)
def new_table():
    import json
    with (TABLE.parent / "grain-new.json").open(encoding="utf-8") as handle:
        return json.load(handle)


def new_grain_settings(film, physical):
    """Grain settings for the newer engine's model, or None when the film has no entry.

    The film's own values are scaled by the Grain controls: the strength and each colour's granularity multiply the
    RMS granularity, and the sub-layer sizes, minimum density, non-uniformity, blur, dye clouds, micro-structure and
    grain sharpening are multipliers. Same meaning as in the experimental build. At the defaults nothing is changed
    from the film's own values.
    """
    from types import SimpleNamespace
    key = film[len("negs_"):] if film.startswith("negs_") and film not in new_table() else film
    row = new_table().get(key)
    if row is None:
        return None
    mono = physical.grain_mono
    sizes = (1.0, 1.0, 1.0) if mono else (physical.g_size_r, physical.g_size_g, physical.g_size_b)
    rms = [value * physical.grain * size for value, size in zip(row["rms"], sizes)]
    layers = [value * factor for value, factor in zip(row["sublayers"], (physical.g_layer_1, physical.g_layer_2, physical.g_layer_3))]
    uniformity = [min(1.0, max(0.0, 1 - (1 - value) * physical.g_nonuni)) for value in row["uniformity"]]
    micro = (row["micro"][0] * physical.g_micro_sigma, row["micro"][1] * physical.g_micro_clump)
    return SimpleNamespace(
        active=True, bw=row["bw"], rms_granularity=rms, particle_scale_sublayers=layers,
        density_min=[value * physical.g_dmin for value in row["density_min"]], uniformity=uniformity,
        blur=row["blur"] * physical.g_blur, blur_dye_clouds_um=row["cloud"] * physical.g_cloud, micro_structure=micro,
        mult_usm_sigma=row["usm_sigma"] * physical.g_usm_sigma, mult_usm_amount=row["usm_amount"] * physical.g_usm_amount, sublayers=physical.grain_sublayers)
