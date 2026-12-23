"""Validated, immutable settings for the physical film and print stages."""

from dataclasses import dataclass, fields
import math


@dataclass(frozen=True)
class Physical:
    scan: bool = False
    film_ev: float = 0
    dev_time: float = 0  # development time in minutes for stocks measured at several times (0 = the stock's standard)
    print_comp: bool = False  # off: the print does not compensate for Film exposure EV (the plugin's behaviour)
    print_ev: float = 0
    yellow: float = 0
    magenta: float = 0
    preflash: float = 0
    preflash_y: float = 0
    preflash_m: float = 0
    lens_blur: float = 0  # camera lens blur in um
    format_mm: float = 35
    grain_on: bool = True
    grain: float = 1
    grain_per_film: bool = False
    grain_mono: bool = False
    halation_on: bool = True
    antihalation: bool = True
    halation: float = 1
    scatter: float = 1
    boost: float = 0
    couplers_on: bool = True
    couplers: float = 1
    dc_size: float = 20  # DIR coupler inhibitor spread (um), the engine's own default
    dc_tail: float = 200
    dc_tailw: float = .06
    dc_same: float = 1   # multiplies the film's own same-layer coupler inhibition (1 = untouched)
    dc_inter: float = 1  # multiplies the film's own interlayer coupler inhibition (1 = untouched)
    spectral_blur: float = 0  # sigma in nm of a Gaussian blur on the rebuilt light spectrum (0 = the engine's own default)
    glare_on: bool = True
    glare: float = 1
    # Everything below: each default is "leave the engine as it is today".
    glare_rough: float = .7
    glare_blur: float = .5
    film_gamma: float = 1
    grain_sublayers: bool = True
    g_size_r: float = 1
    g_size_g: float = 1
    g_size_b: float = 1
    g_layer_1: float = 1
    g_layer_2: float = 1
    g_layer_3: float = 1
    g_dmin: float = 1
    g_nonuni: float = 1
    g_blur: float = 1
    g_cloud: float = 1
    g_micro_sigma: float = 1
    g_micro_clump: float = 1
    g_usm_sigma: float = 1
    g_usm_amount: float = 1
    h_scatter_size: float = 1
    h_halo_size: float = 1
    h_core: float = 1
    h_tail: float = 1
    h_tailw: float = 1
    h_str_r: float = 1
    h_str_g: float = 1
    h_str_b: float = 1
    h_sigma: float = 1
    h_decay: float = 1
    h_protect: float = 1
    h_range: float = 1
    h_thresh: float = 0
    h_tsoft: float = 1
    h_tluma: bool = True
    cd_on: bool = False
    cd_family: str = "black_pro_mist"
    cd_strength: float = .5
    cd_scale: float = 1
    cd_warmth: float = 0
    cd_core_i: float = 1
    cd_core_s: float = 1
    cd_halo_i: float = 1
    cd_halo_s: float = 1
    cd_bloom_i: float = 1
    cd_bloom_s: float = 1
    pd_on: bool = False
    pd_family: str = "black_pro_mist"
    pd_strength: float = .5
    pd_scale: float = 1
    pd_warmth: float = 0
    pd_core_i: float = 1
    pd_core_s: float = 1
    pd_halo_i: float = 1
    pd_halo_s: float = 1
    pd_bloom_i: float = 1
    pd_bloom_s: float = 1
    pc_on: bool = False
    pc_gamma: float = 1
    pc_fast: float = 1
    pc_slow: float = 1
    pc_red: float = 1
    pc_green: float = 1
    pc_blue: float = 1
    pc_exhaust: float = 0
    sc_blur: float = 0
    sc_white_on: bool = False
    sc_white: float = .98
    sc_black_on: bool = False
    sc_black: float = .01
    sc_unsharp_sigma: float = .7
    sc_unsharp_amount: float = .7


PHYSICAL_LIMITS = {
    "film_ev": (-4, 4), "dev_time": (0, 30), "print_ev": (-3, 3), "yellow": (-1, 1),
    "magenta": (-1, 1), "preflash": (0, .03), "preflash_y": (-1, 1), "preflash_m": (-1, 1), "lens_blur": (0, 100), "format_mm": (4, 200),
    "grain": (0, 2), "halation": (0, 4), "scatter": (0, 4),
    "boost": (0, 8), "couplers": (0, 4), "dc_size": (0, 100), "dc_tail": (0, 1000), "dc_tailw": (0, 1), "dc_same": (0, 4), "dc_inter": (0, 4), "spectral_blur": (0, 10), "glare": (0, 30),
    "glare_rough": (0, 2), "glare_blur": (0, 10), "film_gamma": (.2, 3),
    "g_size_r": (.1, 4), "g_size_g": (.1, 4), "g_size_b": (.1, 4),
    "g_layer_1": (.1, 4), "g_layer_2": (.1, 4), "g_layer_3": (.1, 4),
    "g_dmin": (0, 4), "g_nonuni": (0, 4), "g_blur": (.1, 4), "g_cloud": (.1, 4),
    "g_micro_sigma": (.1, 4), "g_micro_clump": (.1, 4), "g_usm_sigma": (.1, 4), "g_usm_amount": (0, 4),
    "h_scatter_size": (0, 4), "h_halo_size": (0, 4), "h_core": (0, 4), "h_tail": (0, 4),
    "h_tailw": (0, 4), "h_str_r": (0, 4), "h_str_g": (0, 4), "h_str_b": (0, 4),
    "h_sigma": (0, 4), "h_decay": (0, 2), "h_protect": (0, 4), "h_range": (0, 4),
    "h_thresh": (0, 6), "h_tsoft": (0, 4),
    "pc_gamma": (.5, 2), "pc_fast": (.5, 2), "pc_slow": (.5, 2), "pc_red": (.5, 2),
    "pc_green": (.5, 2), "pc_blue": (.5, 2), "pc_exhaust": (0, 1),
    "sc_blur": (0, 10), "sc_white": (0, 1), "sc_black": (0, 1),
    "sc_unsharp_sigma": (0, 10), "sc_unsharp_amount": (0, 10),
}
for _prefix in ("cd", "pd"):
    PHYSICAL_LIMITS.update({
        _prefix + "_strength": (0, 2), _prefix + "_scale": (0, 10), _prefix + "_warmth": (-1.5, 1.5),
        _prefix + "_core_i": (0, 4), _prefix + "_core_s": (.1, 4), _prefix + "_halo_i": (0, 4),
        _prefix + "_halo_s": (.1, 4), _prefix + "_bloom_i": (0, 4), _prefix + "_bloom_s": (.1, 4),
    })
# Text choices. The engine's own list of diffusion filter families is read when a recipe is checked.
CHOICE_FIELDS = ("cd_family", "pd_family")
# Stage that only exists for spatial rendering. A colour-only table (fast-color) leaves them at their defaults.
SPATIAL_FIELDS = tuple(name for name in (
    "glare_rough", "glare_blur", "lens_blur", "grain_sublayers", "g_size_r", "g_size_g", "g_size_b", "g_layer_1", "g_layer_2",
    "g_layer_3", "g_dmin", "g_nonuni", "g_blur", "g_cloud", "g_micro_sigma", "g_micro_clump", "g_usm_sigma", "g_usm_amount", "h_scatter_size",
    "h_halo_size", "h_core", "h_tail", "h_tailw", "h_str_r", "h_str_g", "h_str_b", "h_sigma", "h_decay",
    "h_protect", "h_range", "h_thresh", "h_tsoft", "h_tluma", "dc_size", "dc_tail", "dc_tailw", "cd_on", "pd_on", "sc_blur", "sc_white_on", "sc_black_on", "sc_unsharp_sigma",
    "sc_unsharp_amount"))
POST_LIMITS = {
    "exposure": (-3, 3), "contrast": (-100, 100), "brightness": (-100, 100),
    "saturation": (-100, 100), "highlights": (-100, 100), "shadows": (-100, 100),
    "black": (0, 50), "white": (0, 50), "highlight_pull": (0, 8), "shadow_pull": (0, 8),
}
# Pre-film "Prep" controls (see bridge/prep.py). They live in the same flat options
# dictionary as everything else, prefixed with prep_, and reach the renderer as post["prep"].
PREP_LIMITS = {
    "prep_exposure": (-3, 3), "prep_highlights": (-180, 100), "prep_shadows": (-100, 100), "prep_contrast": (-100, 100),
    "prep_lift": (-100, 100), "prep_gain": (-100, 100), "prep_black": (0, 50), "prep_white": (0, 50), "prep_color_boost": (-100, 100),
    "prep_saturation": (-100, 100), "prep_midtone_detail": (-100, 100),
    "prep_shadow_detail": (-100, 100), "prep_highlight_detail": (-100, 100),
}
CHANNELS = ("rgb", "luma", "red", "green", "blue", "hue_hue", "hue_sat", "hue_lum", "lum_sat")
COLOUR_CHANNELS = ("hue_hue", "hue_sat", "hue_lum", "lum_sat")  # y = 0.5 is "no change"
ZONES = ("master", "shadows", "midtones", "highlights")


def number(value, name, low, high):
    if type(value) not in (int, float) or not math.isfinite(value) or not low <= value <= high:
        raise ValueError(f"{name} must be a number from {low} to {high}.")
    return float(value)


def mapping(value, keys, name):
    if not isinstance(value, dict) or not set(value) <= set(keys):
        raise ValueError(f"Unknown or invalid {name} settings.")
    return value


# Settings an earlier beta saved and that no longer exist. They are skipped, so an old recipe still opens.
RETIRED_KEYS = ("uv_filter",
                # Saved by the experimental build (new engine) for the same photo; this build does not have them.
                "dc_ld_r", "dc_ld_g", "dc_ld_b", "dc_lr_r", "dc_lr_g", "dc_lr_b", "film_dev", "paper_dev")


def parse_recipe(raw):
    if isinstance(raw, dict):
        raw = {key: value for key, value in raw.items() if key not in RETIRED_KEYS}
    physical = {}
    post = {}
    field_names = {field.name for field in fields(Physical)}
    mapping(raw, field_names | POST_LIMITS.keys() | PREP_LIMITS.keys() | {"curves", "zones", "mixer"}, "recipe")
    for key, value in raw.items():
        if key in field_names:
            if key in PHYSICAL_LIMITS:
                physical[key] = number(value, key, *PHYSICAL_LIMITS[key])
            elif key in CHOICE_FIELDS:
                from spektrafilm.model.diffusion import DIFFUSION_FILTER_FAMILIES
                if value not in DIFFUSION_FILTER_FAMILIES:
                    raise ValueError(f"{key} must be one of {', '.join(DIFFUSION_FILTER_FAMILIES)}.")
                physical[key] = value
            elif type(value) is bool:
                physical[key] = value
            else:
                raise ValueError(f"{key} requires true or false.")
        elif key in POST_LIMITS:
            v = number(value, key, *POST_LIMITS[key])
            if v:
                post[key] = v
        elif key in PREP_LIMITS:
            v = number(value, key, *PREP_LIMITS[key])
            if v:
                post.setdefault("prep", {})[key[len("prep_"):]] = v
    for channel, points in mapping(raw.get("curves", {}), CHANNELS, "curve channel").items():
        if not isinstance(points, list) or not 2 <= len(points) <= 256:
            raise ValueError("A tone curve needs 2–256 points.")
        pairs = []
        for point in points:
            if not isinstance(point, list) or len(point) != 2:
                raise ValueError("Curve points must be [input, output] pairs.")
            x, y = (number(v, channel, 0, 1) for v in point)
            if pairs and pairs[-1][0] >= x:
                raise ValueError("Curve input values must strictly increase.")
            pairs.append((x, y))
        if pairs[0][0] != 0 or pairs[-1][0] != 1:
            raise ValueError("A curve must span inputs 0 to 1.")
        neutral = all(y == .5 for _, y in pairs) if channel in COLOUR_CHANNELS else all(x == y for x, y in pairs)
        if not neutral:
            post.setdefault("curves", {})[channel] = pairs
    limits = {"hue": (0, 360), "saturation": (0, 1), "luminance": (-1, 1)}
    for zone, settings in mapping(raw.get("zones", {}), ZONES, "color zone").items():
        settings = mapping(settings, limits, "color zone")
        params = {k: number(settings.get(k, 0), k, *bounds) for k, bounds in limits.items()}
        if params["luminance"] or params["saturation"]:
            post.setdefault("zones", {})[zone] = params
    from bridge.color_curves import MIXER_COLORS, MIXER_FIELDS
    for color, settings in mapping(raw.get("mixer", {}), MIXER_COLORS, "colour mixer").items():
        settings = mapping(settings, MIXER_FIELDS, "colour mixer")
        params = {k: number(settings.get(k, 0), k, -100, 100) for k in MIXER_FIELDS}
        if any(params.values()):
            post.setdefault("mixer", {})[color] = params
    return Physical(**physical), post


_DEFAULTS = Physical()


def _changed(physical, *names):
    return any(getattr(physical, name) != getattr(_DEFAULTS, name) for name in names)


def _edit(parent, name, **changes):
    """Replace one settings group with a copy that carries the changes."""
    from dataclasses import replace
    setattr(parent, name, replace(getattr(parent, name), **changes))


def _times(values, factor):
    return tuple(value * factor for value in values)


def _diffusion(prefix, physical):
    return dict(active=True, filter_family=getattr(physical, prefix + "_family"),
                strength=getattr(physical, prefix + "_strength"), spatial_scale=getattr(physical, prefix + "_scale"),
                halo_warmth=getattr(physical, prefix + "_warmth"),
                core_intensity=getattr(physical, prefix + "_core_i"), core_size=getattr(physical, prefix + "_core_s"),
                halo_intensity=getattr(physical, prefix + "_halo_i"), halo_size=getattr(physical, prefix + "_halo_s"),
                bloom_intensity=getattr(physical, prefix + "_bloom_i"), bloom_size=getattr(physical, prefix + "_bloom_s"))


def _grain_advanced(params, physical):
    """Multipliers on the film's own grain values. At the defaults nothing is touched."""
    names = ("grain_sublayers", "g_size_r", "g_size_g", "g_size_b", "g_layer_1", "g_layer_2", "g_layer_3",
             "g_dmin", "g_nonuni", "g_blur", "g_cloud", "g_micro_sigma", "g_micro_clump")
    if not _changed(physical, *names):
        return
    grain = params.film_render.grain
    changes = {}
    if _changed(physical, "grain_sublayers"):
        changes["sublayers_active"] = physical.grain_sublayers
    # Monochrome grain has one grain for all colours, so the per-colour sizes do not apply to it.
    if _changed(physical, "g_size_r", "g_size_g", "g_size_b") and not physical.grain_mono:
        changes["particle_scale"] = tuple(v * f for v, f in zip(
            grain.particle_scale, (physical.g_size_r, physical.g_size_g, physical.g_size_b)))
    if _changed(physical, "g_layer_1", "g_layer_2", "g_layer_3"):
        changes["particle_scale_layers"] = tuple(v * f for v, f in zip(
            grain.particle_scale_layers, (physical.g_layer_1, physical.g_layer_2, physical.g_layer_3)))
    if _changed(physical, "g_dmin"):
        changes["density_min"] = _times(grain.density_min, physical.g_dmin)
    if _changed(physical, "g_nonuni"):
        changes["uniformity"] = tuple(min(1.0, max(0.0, 1 - (1 - v) * physical.g_nonuni)) for v in grain.uniformity)
    if _changed(physical, "g_blur"):
        changes["blur"] = grain.blur * physical.g_blur
    if _changed(physical, "g_cloud"):
        changes["blur_dye_clouds_um"] = grain.blur_dye_clouds_um * physical.g_cloud
    if _changed(physical, "g_micro_sigma", "g_micro_clump"):
        sigma, clump = grain.micro_structure
        changes["micro_structure"] = (sigma * physical.g_micro_sigma, clump * physical.g_micro_clump)
    _edit(params.film_render, "grain", **changes)


def _coupler_advanced(params, physical):
    """Spatial spread and inhibition strengths of the DIR couplers. The spread is skipped where the engine switched it
    off (quick previews). The two inhibition controls multiply the film's own values and do nothing at 1."""
    couplers = params.film_render.dir_couplers
    changes = {}
    if _changed(physical, "dc_size", "dc_tail", "dc_tailw"):
        changes["diffusion_tail_weight"] = physical.dc_tailw
        if couplers.diffusion_size_um > 0:
            changes["diffusion_size_um"] = physical.dc_size
            changes["diffusion_tail_um"] = physical.dc_tail
    if _changed(physical, "dc_same"):
        changes["inhibition_samelayer"] = couplers.inhibition_samelayer * physical.dc_same
    if _changed(physical, "dc_inter"):
        changes["inhibition_interlayer"] = couplers.inhibition_interlayer * physical.dc_inter
    if changes:
        _edit(params.film_render, "dir_couplers", **changes)


def _spectral_options(params, physical):
    """Spectral gaussian blur, the engine's own settings.spectral_gaussian_blur. It does nothing at 0, so the engine's value stays."""
    if _changed(physical, "spectral_blur"):
        params.settings.spectral_gaussian_blur = physical.spectral_blur


def _halation_advanced(params, physical):
    """Multipliers on the film's own halation values. Runs after the engine has chosen them for the stock."""
    names = ("h_scatter_size", "h_halo_size", "h_core", "h_tail", "h_tailw", "h_str_r", "h_str_g", "h_str_b",
             "h_sigma", "h_decay", "h_protect", "h_range")
    if not _changed(physical, *names):
        return
    halo = params.film_render.halation
    changes = {}
    if _changed(physical, "h_scatter_size"):
        changes["scatter_spatial_scale"] = halo.scatter_spatial_scale * physical.h_scatter_size
    if _changed(physical, "h_halo_size"):
        changes["halation_spatial_scale"] = halo.halation_spatial_scale * physical.h_halo_size
    if _changed(physical, "h_core"):
        changes["scatter_core_um"] = _times(halo.scatter_core_um, physical.h_core)
    if _changed(physical, "h_tail"):
        changes["scatter_tail_um"] = _times(halo.scatter_tail_um, physical.h_tail)
    if _changed(physical, "h_tailw"):
        changes["scatter_tail_weight"] = tuple(min(1.0, v * physical.h_tailw) for v in halo.scatter_tail_weight)
    if _changed(physical, "h_str_r", "h_str_g", "h_str_b"):
        changes["halation_strength"] = tuple(v * f for v, f in zip(
            halo.halation_strength, (physical.h_str_r, physical.h_str_g, physical.h_str_b)))
    if _changed(physical, "h_sigma"):
        changes["halation_first_sigma_um"] = _times(halo.halation_first_sigma_um, physical.h_sigma)
    if _changed(physical, "h_decay"):
        changes["halation_bounce_decay"] = min(1.0, halo.halation_bounce_decay * physical.h_decay)
    if _changed(physical, "h_protect"):
        changes["protect_ev"] = halo.protect_ev * physical.h_protect
    if _changed(physical, "h_range"):
        changes["boost_range"] = min(1.0, halo.boost_range * physical.h_range)
    _edit(params.film_render, "halation", **changes)


def _stage_additions(params, physical):
    """Controls that act before the engine finishes preparing its settings."""
    if _changed(physical, "film_gamma"):
        params.film_render.density_curve_gamma = physical.film_gamma
    if _changed(physical, "glare_rough"):
        _edit(params.print_render, "glare", roughness=physical.glare_rough)
    if _changed(physical, "glare_blur"):
        _edit(params.print_render, "glare", blur=physical.glare_blur)
    if physical.pc_on:
        from spektrafilm.utils.morph_curves import PrintCurvesMorphParams
        params.print_render.density_curves_morph = PrintCurvesMorphParams(
            active=True, gamma_factor=physical.pc_gamma, gamma_factor_fast=physical.pc_fast,
            gamma_factor_slow=physical.pc_slow, gamma_factor_red=physical.pc_red,
            gamma_factor_green=physical.pc_green, gamma_factor_blue=physical.pc_blue,
            developer_exhaustion=physical.pc_exhaust)
    if physical.cd_on:
        _edit(params.camera, "diffusion_filter", **_diffusion("cd", physical))
    if physical.pd_on:
        _edit(params.enlarger, "diffusion_filter", **_diffusion("pd", physical))
    scanner = {}
    if _changed(physical, "sc_blur"):
        scanner["lens_blur"] = physical.sc_blur
    if _changed(physical, "sc_white_on"):
        scanner["white_correction"] = physical.sc_white_on
    if _changed(physical, "sc_white"):
        scanner["white_level"] = physical.sc_white
    if _changed(physical, "sc_black_on"):
        scanner["black_correction"] = physical.sc_black_on
    if _changed(physical, "sc_black"):
        scanner["black_level"] = physical.sc_black
    if _changed(physical, "sc_unsharp_sigma", "sc_unsharp_amount"):
        scanner["unsharp_mask"] = (physical.sc_unsharp_sigma, physical.sc_unsharp_amount)
    if scanner:
        _edit(params, "scanner", **scanner)


def make_params(film, paper, physical, preview=False, lut=False,
                input_space="sRGB", output_space="sRGB", frame_fraction=1):
    from spektrafilm import digest_params
    from bridge.stock_data import make_stock_params

    params = make_stock_params(film, paper, physical.dev_time)
    scan = physical.scan or params.film.is_positive
    if not scan and params.film.info.channel_model != params.print.info.channel_model:
        raise ValueError("The film and print stock use incompatible color channels.")
    params.io.scan_film = scan
    params.io.input_color_space = input_space
    params.io.output_color_space = output_space
    params.io.input_cctf_decoding = params.io.output_cctf_encoding = True
    params.camera.auto_exposure = False
    params.camera.film_format_mm = physical.format_mm * frame_fraction
    params.settings.use_enlarger_lut = params.settings.use_scanner_lut = True
    params.settings.lut_resolution = 17 if preview else 33
    # Product silver stocks supply measured sensitivity but no fitted Hanatos
    # adaptation window. The engine supports this through its unwindowed LUT.
    params.settings.apply_hanatos2025_adaptation_window = bool(
        params.film.data.hanatos2025_adaptation_window_params.size
    )
    params.settings.preview_mode = preview
    params.debug.lut_mode = lut
    if not physical.antihalation:
        params.film.info.antihalation = "no"  # Select the engine's no-layer stock preset.
    grain = params.film_render.grain
    grain.active = physical.grain_on and physical.grain > 0
    grain.particle_area_um2 *= physical.grain ** 2
    if physical.grain_per_film:
        from bridge.grain_presets import factor
        grain.particle_area_um2 *= factor(film, params.film.is_positive, params.film.is_bw) ** 2
    _grain_advanced(params, physical)
    grain = params.film_render.grain
    grain_area, grain_blur = grain.particle_area_um2, grain.blur
    halo = params.film_render.halation
    # Scatter inside the emulsion happens in every film. The Film halation switch only turns off the light
    # bouncing back from behind (and the highlight boost that feeds it); scatter has its own amount.
    halo.active = physical.halation_on or physical.scatter > 0
    halo.halation_amount = physical.halation if physical.halation_on else 0
    halo.scatter_amount = physical.scatter
    halo.boost_ev = physical.boost if physical.halation_on else 0
    params.film_render.dir_couplers.active = physical.couplers_on
    params.film_render.dir_couplers.amount = physical.couplers
    params.print_render.glare.active = physical.glare_on
    params.print_render.glare.percent *= physical.glare
    # The Python engine takes absolute CC units, with stock-neutral offsets.
    params.enlarger.y_filter_shift = 30 * physical.yellow
    params.enlarger.m_filter_shift = 30 * physical.magenta
    params.enlarger.preflash_exposure = physical.preflash
    params.enlarger.preflash_y_filter_shift = 30 * physical.preflash_y
    params.enlarger.preflash_m_filter_shift = 30 * physical.preflash_m
    _stage_additions(params, physical)
    params = digest_params(params)
    _halation_advanced(params, physical)
    _coupler_advanced(params, physical)
    _spectral_options(params, physical)
    if _changed(physical, "lens_blur") and not lut:
        # The engine zeroes lens blur in quick previews; set it again so the preview shows what the control does.
        params.camera.lens_blur_um = physical.lens_blur
    if preview and not lut and physical.grain_on and physical.grain > 0:
        # Keep the faster preview tables and optics, but let the user actually
        # inspect the grain control, especially inside a native-pixel ROI.
        params.film_render.grain.active = True
        params.film_render.grain.particle_area_um2 = grain_area
        params.film_render.grain.blur = grain_blur
    # lut_mode normally resets exposures for LUT sampling. Here these controls
    # are fixed across every sample of a given film/print recipe.
    params.camera.exposure_compensation_ev = physical.film_ev
    params.enlarger.print_exposure = 2 ** -physical.print_ev
    # Set explicitly, also for the quick colour table, so it matches the full render.
    if physical.print_comp:
        params.enlarger.print_exposure_compensation = True
    elif physical.film_ev:
        params.enlarger.print_exposure_compensation = False
    return params
