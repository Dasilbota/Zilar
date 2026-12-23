//! Zilar recipes: the validated settings the plugin sends, and their mapping
//! onto the engine's runtime parameters.
//!
//! This is a port of `bridge/recipe.py`. Same keys, same limits, same
//! defaults, same order of operations, so a recipe saved by the Python
//! build opens and renders the same here.

use std::collections::BTreeMap;

use serde_json::{Map, Value};
use spektrafilm_core::params::{
    DiffusionFilterParams, PrintCurvesMorphParams, RuntimeParams,
};
use spektrafilm_core::pipeline::apply_film_specific_params;
use spektrafilm_core::profile::Profile;

type Res<T> = Result<T, String>;

// ---------------------------------------------------------------------------
// Physical settings
// ---------------------------------------------------------------------------

fn number(value: &Value, name: &str, low: f64, high: f64) -> Res<f64> {
    match value {
        Value::Number(n) => {
            let v = n.as_f64().unwrap_or(f64::NAN);
            if v.is_finite() && low <= v && v <= high {
                Ok(v)
            } else {
                Err(format!("{name} must be a number from {low} to {high}."))
            }
        }
        _ => Err(format!("{name} must be a number from {low} to {high}.")),
    }
}

fn boolean(value: &Value, name: &str) -> Res<bool> {
    value.as_bool().ok_or_else(|| format!("{name} requires true or false."))
}

/// Filter families the engine's diffusion model knows.
pub const DIFFUSION_FILTER_FAMILIES: [&str; 4] =
    ["glimmerglass", "black_pro_mist", "pro_mist", "cinebloom"];

fn choice(value: &Value, name: &str) -> Res<String> {
    match value.as_str() {
        Some(v) if DIFFUSION_FILTER_FAMILIES.contains(&v) => Ok(v.to_string()),
        _ => Err(format!("{name} must be one of {}.", DIFFUSION_FILTER_FAMILIES.join(", "))),
    }
}

macro_rules! physical {
    (
        floats { $($f:ident : $d:expr, $lo:expr, $hi:expr;)* }
        bools { $($b:ident : $bd:expr;)* }
        choices { $($c:ident : $cd:expr;)* }
    ) => {
        /// Settings for the physical film and print stages. Each default means
        /// "leave the engine as it is".
        #[derive(Debug, Clone, PartialEq)]
        pub struct Physical {
            $(pub $f: f64,)*
            $(pub $b: bool,)*
            $(pub $c: String,)*
        }

        impl Default for Physical {
            fn default() -> Self {
                Self { $($f: $d,)* $($b: $bd,)* $($c: $cd.to_string(),)* }
            }
        }

        impl Physical {
            /// Set one key. `Ok(false)` when the key is not a physical setting.
            fn set(&mut self, key: &str, value: &Value) -> Res<bool> {
                match key {
                    $(stringify!($f) => { self.$f = number(value, key, $lo, $hi)?; Ok(true) })*
                    $(stringify!($b) => { self.$b = boolean(value, key)?; Ok(true) })*
                    $(stringify!($c) => { self.$c = choice(value, key)?; Ok(true) })*
                    _ => Ok(false),
                }
            }
        }
    };
}

physical! {
    floats {
        film_ev: 0.0, -4.0, 4.0;
        dev_time: 0.0, 0.0, 30.0;       // minutes; 0 = the stock's standard
        print_ev: 0.0, -3.0, 3.0;
        yellow: 0.0, -1.0, 1.0;
        magenta: 0.0, -1.0, 1.0;
        preflash: 0.0, 0.0, 0.03;
        preflash_y: 0.0, -1.0, 1.0;
        preflash_m: 0.0, -1.0, 1.0;
        lens_blur: 0.0, 0.0, 100.0;     // um
        format_mm: 35.0, 4.0, 200.0;
        grain: 1.0, 0.0, 2.0;
        halation: 1.0, 0.0, 4.0;
        scatter: 1.0, 0.0, 4.0;
        boost: 0.0, 0.0, 8.0;
        couplers: 1.0, 0.0, 4.0;
        dc_size: 20.0, 0.0, 100.0;
        dc_tail: 200.0, 0.0, 1000.0;
        dc_tailw: 0.06, 0.0, 1.0;
        dc_same: 1.0, 0.0, 4.0;
        dc_inter: 1.0, 0.0, 4.0;
        spectral_blur: 0.0, 0.0, 10.0;
        glare: 1.0, 0.0, 30.0;
        glare_rough: 0.7, 0.0, 2.0;
        glare_blur: 0.5, 0.0, 10.0;
        film_gamma: 1.0, 0.2, 3.0;
        g_size_r: 1.0, 0.1, 4.0;
        g_size_g: 1.0, 0.1, 4.0;
        g_size_b: 1.0, 0.1, 4.0;
        g_layer_1: 1.0, 0.1, 4.0;
        g_layer_2: 1.0, 0.1, 4.0;
        g_layer_3: 1.0, 0.1, 4.0;
        g_dmin: 1.0, 0.0, 4.0;
        g_nonuni: 1.0, 0.0, 4.0;
        g_blur: 1.0, 0.1, 4.0;
        g_cloud: 1.0, 0.1, 4.0;
        g_micro_sigma: 1.0, 0.1, 4.0;
        g_micro_clump: 1.0, 0.1, 4.0;
        g_usm_sigma: 1.0, 0.1, 4.0;
        g_usm_amount: 1.0, 0.0, 4.0;
        h_scatter_size: 1.0, 0.0, 4.0;
        h_halo_size: 1.0, 0.0, 4.0;
        h_core: 1.0, 0.0, 4.0;
        h_tail: 1.0, 0.0, 4.0;
        h_tailw: 1.0, 0.0, 4.0;
        h_str_r: 1.0, 0.0, 4.0;
        h_str_g: 1.0, 0.0, 4.0;
        h_str_b: 1.0, 0.0, 4.0;
        h_sigma: 1.0, 0.0, 4.0;
        h_decay: 1.0, 0.0, 2.0;
        h_protect: 1.0, 0.0, 4.0;
        h_range: 1.0, 0.0, 4.0;
        h_thresh: 0.0, 0.0, 6.0;
        h_tsoft: 1.0, 0.0, 4.0;
        cd_strength: 0.5, 0.0, 2.0;
        cd_scale: 1.0, 0.0, 10.0;
        cd_warmth: 0.0, -1.5, 1.5;
        cd_core_i: 1.0, 0.0, 4.0;
        cd_core_s: 1.0, 0.1, 4.0;
        cd_halo_i: 1.0, 0.0, 4.0;
        cd_halo_s: 1.0, 0.1, 4.0;
        cd_bloom_i: 1.0, 0.0, 4.0;
        cd_bloom_s: 1.0, 0.1, 4.0;
        pd_strength: 0.5, 0.0, 2.0;
        pd_scale: 1.0, 0.0, 10.0;
        pd_warmth: 0.0, -1.5, 1.5;
        pd_core_i: 1.0, 0.0, 4.0;
        pd_core_s: 1.0, 0.1, 4.0;
        pd_halo_i: 1.0, 0.0, 4.0;
        pd_halo_s: 1.0, 0.1, 4.0;
        pd_bloom_i: 1.0, 0.0, 4.0;
        pd_bloom_s: 1.0, 0.1, 4.0;
        pc_gamma: 1.0, 0.5, 2.0;
        pc_fast: 1.0, 0.5, 2.0;
        pc_slow: 1.0, 0.5, 2.0;
        pc_red: 1.0, 0.5, 2.0;
        pc_green: 1.0, 0.5, 2.0;
        pc_blue: 1.0, 0.5, 2.0;
        pc_exhaust: 0.0, 0.0, 1.0;
        sc_blur: 0.0, 0.0, 10.0;
        sc_white: 0.98, 0.0, 1.0;
        sc_black: 0.01, 0.0, 1.0;
        sc_unsharp_sigma: 0.7, 0.0, 10.0;
        sc_unsharp_amount: 0.7, 0.0, 10.0;
    }
    bools {
        scan: false;
        print_comp: false;   // off: the print does not compensate for Film exposure EV
        grain_on: true;
        grain_per_film: false;
        grain_mono: false;
        halation_on: true;
        antihalation: true;
        h_tluma: true;       // halation threshold: judge the overall brightness of the pixel, not each channel
        couplers_on: true;
        glare_on: true;
        grain_sublayers: true;
        cd_on: false;
        pd_on: false;
        pc_on: false;
        sc_white_on: false;
        sc_black_on: false;
    }
    choices {
        cd_family: "black_pro_mist";
        pd_family: "black_pro_mist";
    }
}

// ---------------------------------------------------------------------------
// Post-processing settings (grade, Prep, curves, colour zones)
// ---------------------------------------------------------------------------

const POST_LIMITS: [(&str, f64, f64); 10] = [
    ("exposure", -3.0, 3.0), ("contrast", -100.0, 100.0), ("brightness", -100.0, 100.0),
    ("saturation", -100.0, 100.0), ("highlights", -100.0, 100.0), ("shadows", -100.0, 100.0),
    ("black", 0.0, 50.0), ("white", 0.0, 50.0), ("highlight_pull", 0.0, 8.0), ("shadow_pull", 0.0, 8.0),
];

const PREP_LIMITS: [(&str, f64, f64); 13] = [
    ("prep_exposure", -3.0, 3.0), ("prep_highlights", -180.0, 100.0), ("prep_shadows", -100.0, 100.0),
    ("prep_contrast", -100.0, 100.0), ("prep_lift", -100.0, 100.0), ("prep_gain", -100.0, 100.0), ("prep_black", 0.0, 50.0), ("prep_white", 0.0, 50.0),
    ("prep_color_boost", -100.0, 100.0), ("prep_saturation", -100.0, 100.0),
    ("prep_midtone_detail", -100.0, 100.0), ("prep_shadow_detail", -100.0, 100.0),
    ("prep_highlight_detail", -100.0, 100.0),
];

const CHANNELS: [&str; 9] =
    ["rgb", "luma", "red", "green", "blue", "hue_hue", "hue_sat", "hue_lum", "lum_sat"];
const COLOUR_CHANNELS: [&str; 4] = ["hue_hue", "hue_sat", "hue_lum", "lum_sat"]; // y = 0.5 is "no change"
const ZONES: [&str; 4] = ["master", "shadows", "midtones", "highlights"];
/// The colour mixer's colours; each has hue, saturation and luminance sliders from -100 to 100.
pub const MIXER_COLORS: [&str; 8] = ["red", "orange", "yellow", "green", "aqua", "blue", "purple", "magenta"];

/// Settings an earlier beta saved that no longer exist; skipped so an old
/// recipe still opens.
const RETIRED_KEYS: [&str; 9] = [
    "uv_filter", "dc_ld_r", "dc_ld_g", "dc_ld_b", "dc_lr_r", "dc_lr_g", "dc_lr_b", "film_dev", "paper_dev",
];

#[derive(Debug, Clone, PartialEq, Default)]
pub struct ZoneSettings {
    pub hue: f64,
    pub saturation: f64,
    pub luminance: f64,
}

/// How the colour mixer reads the picture: where each colour sits on the hue axis (degrees, in the order of
/// `MIXER_COLORS`) and how far its Hue slider turns a colour at 100. The plugin may send its own (`mixer_setup`).
#[derive(Debug, Clone, PartialEq)]
pub struct MixerSetup {
    pub centres: [f64; 8],
    pub hue_degrees: f64,
}

impl Default for MixerSetup {
    fn default() -> Self {
        MixerSetup { centres: [0.0, 20.0, 55.0, 95.0, 180.0, 230.0, 275.0, 320.0], hue_degrees: 60.0 }
    }
}

/// The non-physical part of a recipe. Only values that change something are kept.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Post {
    /// exposure, contrast, ... (non-zero values only)
    pub values: BTreeMap<String, f64>,
    /// Prep controls, keyed without the `prep_` prefix.
    pub prep: BTreeMap<String, f64>,
    pub curves: BTreeMap<String, Vec<(f64, f64)>>,
    pub zones: BTreeMap<String, ZoneSettings>,
    /// Colour mixer: colour -> [hue, saturation, luminance]; only colours with a non-zero slider are kept.
    pub mixer: BTreeMap<String, [f64; 3]>,
    /// Where the mixer's colours sit and how far Hue turns them; `None` = the built-in setup.
    pub mixer_setup: Option<MixerSetup>,
}

fn object<'a>(value: &'a Value, what: &str) -> Res<&'a Map<String, Value>> {
    value.as_object().ok_or_else(|| format!("Unknown or invalid {what} settings."))
}

/// Parse and validate a recipe, as `parse_recipe` does.
pub fn parse_recipe(raw: &Value) -> Res<(Physical, Post)> {
    let all = object(raw, "recipe")?;
    let mut physical = Physical::default();
    let mut post = Post::default();
    for (key, value) in all {
        if RETIRED_KEYS.contains(&key.as_str()) {
            continue;
        }
        if physical.set(key, value)? {
            continue;
        }
        if let Some((_, lo, hi)) = POST_LIMITS.iter().find(|(n, _, _)| n == key) {
            let v = number(value, key, *lo, *hi)?;
            if v != 0.0 {
                post.values.insert(key.clone(), v);
            }
        } else if let Some((_, lo, hi)) = PREP_LIMITS.iter().find(|(n, _, _)| n == key) {
            let v = number(value, key, *lo, *hi)?;
            if v != 0.0 {
                post.prep.insert(key["prep_".len()..].to_string(), v);
            }
        } else if key != "curves" && key != "zones" && key != "mixer" && key != "mixer_setup" {
            return Err("Unknown or invalid recipe settings.".into());
        }
    }
    if let Some(curves) = all.get("curves") {
        for (channel, points) in object(curves, "curve channel")? {
            if !CHANNELS.contains(&channel.as_str()) {
                return Err("Unknown or invalid curve channel settings.".into());
            }
            let points = points.as_array().filter(|p| (2..=256).contains(&p.len()))
                .ok_or("A tone curve needs 2–256 points.")?;
            let mut pairs: Vec<(f64, f64)> = Vec::new();
            for point in points {
                let pair = point.as_array().filter(|p| p.len() == 2)
                    .ok_or("Curve points must be [input, output] pairs.")?;
                let x = number(&pair[0], channel, 0.0, 1.0)?;
                let y = number(&pair[1], channel, 0.0, 1.0)?;
                if pairs.last().is_some_and(|last| last.0 >= x) {
                    return Err("Curve input values must strictly increase.".into());
                }
                pairs.push((x, y));
            }
            if pairs[0].0 != 0.0 || pairs[pairs.len() - 1].0 != 1.0 {
                return Err("A curve must span inputs 0 to 1.".into());
            }
            let neutral = if COLOUR_CHANNELS.contains(&channel.as_str()) {
                pairs.iter().all(|&(_, y)| y == 0.5)
            } else {
                pairs.iter().all(|&(x, y)| x == y)
            };
            if !neutral {
                post.curves.insert(channel.clone(), pairs);
            }
        }
    }
    if let Some(zones) = all.get("zones") {
        for (zone, settings) in object(zones, "color zone")? {
            if !ZONES.contains(&zone.as_str()) {
                return Err("Unknown or invalid color zone settings.".into());
            }
            let settings = object(settings, "color zone")?;
            if settings.keys().any(|k| !["hue", "saturation", "luminance"].contains(&k.as_str())) {
                return Err("Unknown or invalid color zone settings.".into());
            }
            let get = |k: &str, lo: f64, hi: f64| match settings.get(k) {
                Some(v) => number(v, k, lo, hi),
                None => Ok(0.0),
            };
            let z = ZoneSettings {
                hue: get("hue", 0.0, 360.0)?,
                saturation: get("saturation", 0.0, 1.0)?,
                luminance: get("luminance", -1.0, 1.0)?,
            };
            if z.luminance != 0.0 || z.saturation != 0.0 {
                post.zones.insert(zone.clone(), z);
            }
        }
    }
    if let Some(mixer) = all.get("mixer") {
        for (color, settings) in object(mixer, "colour mixer")? {
            if !MIXER_COLORS.contains(&color.as_str()) {
                return Err("Unknown or invalid colour mixer settings.".into());
            }
            let settings = object(settings, "colour mixer")?;
            if settings.keys().any(|k| !["hue", "saturation", "luminance"].contains(&k.as_str())) {
                return Err("Unknown or invalid colour mixer settings.".into());
            }
            let mut sliders = [0.0f64; 3];
            for (i, key) in ["hue", "saturation", "luminance"].iter().enumerate() {
                if let Some(v) = settings.get(*key) {
                    sliders[i] = number(v, key, -100.0, 100.0)?;
                }
            }
            if sliders.iter().any(|&v| v != 0.0) {
                post.mixer.insert(color.clone(), sliders);
            }
        }
    }
    if let Some(setup) = all.get("mixer_setup") {
        let setup = object(setup, "colour mixer setup")?;
        let bad = || -> String { "Unknown or invalid colour mixer setup.".into() };
        if setup.keys().any(|k| k != "centres" && k != "hue_degrees") {
            return Err(bad());
        }
        let mut made = MixerSetup::default();
        if let Some(c) = setup.get("centres") {
            let c = object(c, "colour mixer setup")?;
            if c.len() != MIXER_COLORS.len() || c.keys().any(|k| !MIXER_COLORS.contains(&k.as_str())) {
                return Err(bad());
            }
            for (i, color) in MIXER_COLORS.iter().enumerate() {
                made.centres[i] = number(&c[*color], color, 0.0, 359.9)?;
            }
            if made.centres[0] != 0.0 || made.centres.windows(2).any(|w| w[1] <= w[0]) {
                return Err(bad());
            }
        }
        if let Some(h) = setup.get("hue_degrees") {
            made.hue_degrees = number(h, "hue_degrees", 1.0, 90.0)?;
        }
        post.mixer_setup = Some(made);
    }
    Ok((physical, post))
}

// ---------------------------------------------------------------------------
// Mapping onto the engine's parameters
// ---------------------------------------------------------------------------

/// What `make_params` needs besides the recipe.
#[derive(Debug, Clone)]
pub struct Options {
    /// Quick preview: small LUTs, no stochastic or spatial extras (as in the engine's preview mode).
    pub preview: bool,
    /// Colour-table sampling mode (the fast-colour path).
    pub lut: bool,
    pub input_space: String,
    pub output_space: String,
    pub frame_fraction: f64,
    /// Grain amplitude multiplier for "per film grain" (1.0 when the film has no preset).
    pub film_grain_factor: f64,
    /// The stock's record switches the DIR couplers off (its curves are the final densities).
    pub film_couplers_off: bool,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            preview: false,
            lut: false,
            input_space: "sRGB".into(),
            output_space: "sRGB".into(),
            frame_fraction: 1.0,
            film_grain_factor: 1.0,
            film_couplers_off: false,
        }
    }
}

fn changed(a: f64, b: f64) -> bool {
    a != b
}

fn times3(values: [f64; 3], factor: f64) -> [f64; 3] {
    [values[0] * factor, values[1] * factor, values[2] * factor]
}

fn diffusion(prefix: &str, p: &Physical) -> DiffusionFilterParams {
    let (family, strength, scale, warmth, ci, cs, hi, hs, bi, bs) = if prefix == "cd" {
        (&p.cd_family, p.cd_strength, p.cd_scale, p.cd_warmth, p.cd_core_i, p.cd_core_s,
         p.cd_halo_i, p.cd_halo_s, p.cd_bloom_i, p.cd_bloom_s)
    } else {
        (&p.pd_family, p.pd_strength, p.pd_scale, p.pd_warmth, p.pd_core_i, p.pd_core_s,
         p.pd_halo_i, p.pd_halo_s, p.pd_bloom_i, p.pd_bloom_s)
    };
    DiffusionFilterParams {
        active: true,
        filter_family: family.clone(),
        strength: strength as f32,
        spatial_scale: scale as f32,
        halo_warmth: warmth as f32,
        core_intensity: ci as f32,
        core_size: cs as f32,
        halo_intensity: hi as f32,
        halo_size: hs as f32,
        bloom_intensity: bi as f32,
        bloom_size: bs as f32,
    }
}

/// The engine's own digest step for preview and colour-table modes
/// (`digest_params` in upstream).
fn digest_modes(params: &mut RuntimeParams, lut: bool) {
    if params.settings.preview_mode {
        params.enlarger.lens_blur = 0.0;
        params.film_render.dir_couplers.diffusion_size_um = 0.0;
        params.film_render.grain.active = false;
        params.film_render.grain.agx_particle_area_um2 = 0.0;
        params.film_render.grain.blur = 0.0;
        params.print_render.glare.blur = 0.0;
        params.camera.lens_blur_um = 0.0;
        params.scanner.lens_blur = 0.0;
        params.scanner.unsharp_mask = [0.0, 0.0];
    }
    if lut {
        params.camera.auto_exposure = false;
        params.camera.exposure_compensation_ev = 0.0;
        params.enlarger.print_exposure_compensation = false;
        params.enlarger.print_exposure = 1.0;
        params.film_render.halation.boost_ev = 0.0;
        params.scanner.white_correction = false;
        params.scanner.black_correction = false;
        params.scanner.unsharp_mask = [0.0, 0.0];
        // spatial effects off
        let h = &mut params.film_render.halation;
        h.active = false;
        h.scatter_core_um = [0.0; 3];
        h.scatter_tail_um = [0.0; 3];
        h.halation_first_sigma_um = [0.0; 3];
        params.film_render.dir_couplers.diffusion_size_um = 0.0;
        params.film_render.grain.blur = 0.0;
        params.film_render.grain.blur_dye_clouds_um = 0.0;
        params.print_render.glare.blur = 0.0;
        params.camera.lens_blur_um = 0.0;
        params.enlarger.lens_blur = 0.0;
        params.enlarger.diffusion_filter.active = false;
        params.camera.diffusion_filter.active = false;
        params.scanner.lens_blur = 0.0;
        // stochastic effects off
        params.film_render.grain.active = false;
        params.print_render.glare.active = false;
    }
}

/// Build the engine parameters for a film and paper from a recipe.
///
/// `film` must already be the profile the render uses (for example with the
/// development time applied). When the recipe turns the antihalation layer
/// off, the film's tag is changed here, on this copy.
pub fn make_params(
    film: &mut Profile,
    paper: &Profile,
    p: &Physical,
    options: &Options,
) -> Res<RuntimeParams> {
    let mut params = RuntimeParams::default();
    let scan = p.scan || film.is_positive();
    if !scan && film.info.channel_model != paper.info.channel_model {
        return Err("The film and print stock use incompatible color channels.".into());
    }
    params.io.scan_film = scan;
    params.io.input_color_space = options.input_space.clone();
    params.io.output_color_space = options.output_space.clone();
    params.io.input_cctf_decoding = true;
    params.io.output_cctf_encoding = true;
    params.camera.auto_exposure = false;
    params.camera.film_format_mm = (p.format_mm * options.frame_fraction) as f32;
    params.settings.use_enlarger_lut = true;
    params.settings.use_scanner_lut = true;
    params.settings.lut_resolution = if options.preview { 17 } else { 33 };
    // Silver stocks carry measured sensitivity but no fitted adaptation window;
    // the engine then uses its unwindowed LUT.
    params.settings.apply_hanatos2025_adaptation_window =
        !film.data.hanatos2025_adaptation_window_params.is_empty();
    params.settings.preview_mode = options.preview;
    // Zilar's black-and-white stocks render with the full three-channel inhibitor matrix.
    params.settings.bw_keep_interlayer_couplers = true;
    params.film_render.development_time = if p.dev_time > 0.0 { Some(p.dev_time) } else { None };
    if !p.antihalation {
        film.info.antihalation = "no".into();
    }

    // Grain
    {
        let grain = &mut params.film_render.grain;
        grain.active = p.grain_on && p.grain > 0.0;
        grain.agx_particle_area_um2 *= p.grain * p.grain;
        if p.grain_per_film {
            grain.agx_particle_area_um2 *= options.film_grain_factor * options.film_grain_factor;
        }
    }
    grain_advanced(&mut params, p);
    let grain_area = params.film_render.grain.agx_particle_area_um2;
    let grain_blur = params.film_render.grain.blur;

    // Halation: scatter happens in every film; the switch only turns off the
    // light bouncing back from behind and the boost that feeds it.
    {
        let halo = &mut params.film_render.halation;
        halo.active = p.halation_on || p.scatter > 0.0;
        halo.halation_amount = if p.halation_on { p.halation } else { 0.0 };
        halo.scatter_amount = p.scatter;
        halo.boost_ev = if p.halation_on { p.boost as f32 } else { 0.0 };
    }
    params.film_render.dir_couplers.active = p.couplers_on && !options.film_couplers_off;
    params.film_render.dir_couplers.amount = p.couplers;
    params.print_render.glare.active = p.glare_on;
    params.print_render.glare.percent *= p.glare as f32;
    // Absolute CC units with stock-neutral offsets.
    params.enlarger.y_filter_shift = (30.0 * p.yellow) as f32;
    params.enlarger.m_filter_shift = (30.0 * p.magenta) as f32;
    params.enlarger.preflash_exposure = p.preflash as f32;
    params.enlarger.preflash_y_filter_shift = (30.0 * p.preflash_y) as f32;
    params.enlarger.preflash_m_filter_shift = (30.0 * p.preflash_m) as f32;
    stage_additions(&mut params, p);

    // The engine's own digest: preview/colour-table modes, then the stock presets.
    digest_modes(&mut params, options.lut);
    apply_film_specific_params(film, &mut params);
    // Presets are in; the multipliers below act on them, and the pipeline must not reapply them.
    params.settings.apply_stock_specifics = false;

    halation_advanced(&mut params, p);
    coupler_advanced(&mut params, p);
    if changed(p.spectral_blur, 0.0) {
        params.settings.spectral_gaussian_blur = p.spectral_blur as f32;
    }
    if changed(p.lens_blur, 0.0) && !options.lut {
        // Quick previews zero lens blur; set it again so the preview shows what the control does.
        params.camera.lens_blur_um = p.lens_blur as f32;
    }
    if options.preview && !options.lut && p.grain_on && p.grain > 0.0 {
        // Keep the faster preview tables and optics, but let the grain control show.
        let g = &mut params.film_render.grain;
        g.active = true;
        g.agx_particle_area_um2 = grain_area;
        g.blur = grain_blur;
    }
    // Fixed across every sample of a given film/print recipe.
    params.camera.exposure_compensation_ev = p.film_ev as f32;
    params.enlarger.print_exposure = 2f64.powf(-p.print_ev) as f32;
    if p.print_comp {
        params.enlarger.print_exposure_compensation = true;
    } else if p.film_ev != 0.0 {
        params.enlarger.print_exposure_compensation = false;
    }
    Ok(params)
}

fn grain_advanced(params: &mut RuntimeParams, p: &Physical) {
    let d = Physical::default();
    let any = |names: &[(f64, f64)]| names.iter().any(|&(a, b)| changed(a, b));
    let sublayers = changed(p.grain_sublayers as u8 as f64, d.grain_sublayers as u8 as f64);
    let sizes = [(p.g_size_r, d.g_size_r), (p.g_size_g, d.g_size_g), (p.g_size_b, d.g_size_b)];
    let layers = [(p.g_layer_1, d.g_layer_1), (p.g_layer_2, d.g_layer_2), (p.g_layer_3, d.g_layer_3)];
    let micro = [(p.g_micro_sigma, d.g_micro_sigma), (p.g_micro_clump, d.g_micro_clump)];
    if !(sublayers || any(&sizes) || any(&layers) || any(&micro)
        || any(&[(p.g_dmin, d.g_dmin), (p.g_nonuni, d.g_nonuni), (p.g_blur, d.g_blur), (p.g_cloud, d.g_cloud)]))
    {
        return;
    }
    let grain = &mut params.film_render.grain;
    if sublayers {
        grain.sublayers_active = p.grain_sublayers;
    }
    // Monochrome grain has one grain for all colours, so per-colour sizes do not apply.
    if any(&sizes) && !p.grain_mono {
        let f = [p.g_size_r, p.g_size_g, p.g_size_b];
        for i in 0..3 {
            grain.agx_particle_scale[i] *= f[i];
        }
    }
    if any(&layers) {
        let f = [p.g_layer_1, p.g_layer_2, p.g_layer_3];
        for i in 0..3 {
            grain.agx_particle_scale_layers[i] *= f[i];
        }
    }
    if changed(p.g_dmin, d.g_dmin) {
        grain.density_min = times3(grain.density_min, p.g_dmin);
    }
    if changed(p.g_nonuni, d.g_nonuni) {
        for v in grain.uniformity.iter_mut() {
            *v = (1.0 - (1.0 - *v) * p.g_nonuni).clamp(0.0, 1.0);
        }
    }
    if changed(p.g_blur, d.g_blur) {
        grain.blur = (grain.blur as f64 * p.g_blur) as f32;
    }
    if changed(p.g_cloud, d.g_cloud) {
        grain.blur_dye_clouds_um = (grain.blur_dye_clouds_um as f64 * p.g_cloud) as f32;
    }
    if any(&micro) {
        grain.micro_structure = [
            (grain.micro_structure[0] as f64 * p.g_micro_sigma) as f32,
            (grain.micro_structure[1] as f64 * p.g_micro_clump) as f32,
        ];
    }
}

fn coupler_advanced(params: &mut RuntimeParams, p: &Physical) {
    let d = Physical::default();
    let c = &mut params.film_render.dir_couplers;
    if changed(p.dc_size, d.dc_size) || changed(p.dc_tail, d.dc_tail) || changed(p.dc_tailw, d.dc_tailw) {
        c.diffusion_tail_weight = p.dc_tailw;
        // The spread is skipped where the engine switched it off (quick previews).
        if c.diffusion_size_um > 0.0 {
            c.diffusion_size_um = p.dc_size;
            c.diffusion_tail_um = p.dc_tail;
        }
    }
    if changed(p.dc_same, d.dc_same) {
        c.inhibition_samelayer *= p.dc_same;
    }
    if changed(p.dc_inter, d.dc_inter) {
        c.inhibition_interlayer *= p.dc_inter;
    }
}

fn halation_advanced(params: &mut RuntimeParams, p: &Physical) {
    let d = Physical::default();
    let h = &mut params.film_render.halation;
    if changed(p.h_scatter_size, d.h_scatter_size) {
        h.scatter_spatial_scale *= p.h_scatter_size;
    }
    if changed(p.h_halo_size, d.h_halo_size) {
        h.halation_spatial_scale *= p.h_halo_size;
    }
    if changed(p.h_core, d.h_core) {
        h.scatter_core_um = times3(h.scatter_core_um, p.h_core);
    }
    if changed(p.h_tail, d.h_tail) {
        h.scatter_tail_um = times3(h.scatter_tail_um, p.h_tail);
    }
    if changed(p.h_tailw, d.h_tailw) {
        for v in h.scatter_tail_weight.iter_mut() {
            *v = (*v * p.h_tailw).min(1.0);
        }
    }
    if changed(p.h_str_r, d.h_str_r) || changed(p.h_str_g, d.h_str_g) || changed(p.h_str_b, d.h_str_b) {
        h.halation_strength[0] *= p.h_str_r;
        h.halation_strength[1] *= p.h_str_g;
        h.halation_strength[2] *= p.h_str_b;
    }
    if changed(p.h_sigma, d.h_sigma) {
        h.halation_first_sigma_um = times3(h.halation_first_sigma_um, p.h_sigma);
    }
    if changed(p.h_decay, d.h_decay) {
        h.halation_bounce_decay = (h.halation_bounce_decay * p.h_decay).min(1.0);
    }
    if changed(p.h_protect, d.h_protect) {
        h.protect_ev = (h.protect_ev as f64 * p.h_protect) as f32;
    }
    if changed(p.h_range, d.h_range) {
        h.boost_range = (h.boost_range as f64 * p.h_range).min(1.0) as f32;
    }
    // Absolute values, not multipliers: 0 keeps the whole-image halation. The slider grows with the strictness
    // (more = only brighter light), the engine takes the distance below white, so the two run opposite ways.
    if p.h_thresh > 0.0 {
        h.halation_threshold_ev = threshold_ev(p.h_thresh);
        h.halation_threshold_soft_ev = p.h_tsoft;
        h.halation_threshold_luma = p.h_tluma;
    }
}

/// The engine's distance below white for the slider value: the slider grows with the strictness.
fn threshold_ev(slider: f64) -> f64 {
    (6.0 - slider).max(0.05)
}

#[cfg(test)]
mod threshold_tests {
    use super::threshold_ev;

    #[test]
    fn higher_slider_means_closer_to_white() {
        assert!((threshold_ev(5.0) - 1.0).abs() < 1e-12);
        assert!((threshold_ev(5.5) - 0.5).abs() < 1e-12);
        assert!(threshold_ev(1.0) > threshold_ev(3.0));
        assert!(threshold_ev(3.0) > threshold_ev(5.0));
    }

    #[test]
    fn the_top_of_the_slider_still_selects_something() {
        assert!(threshold_ev(6.0) > 0.0, "a value of 0 would switch the effect off");
    }
}

/// Controls that act before the engine finishes preparing its settings.
fn stage_additions(params: &mut RuntimeParams, p: &Physical) {
    let d = Physical::default();
    if changed(p.film_gamma, d.film_gamma) {
        params.film_render.density_curve_gamma = p.film_gamma as f32;
    }
    if changed(p.glare_rough, d.glare_rough) {
        params.print_render.glare.roughness = p.glare_rough as f32;
    }
    if changed(p.glare_blur, d.glare_blur) {
        params.print_render.glare.blur = p.glare_blur as f32;
    }
    if p.pc_on {
        params.print_render.density_curves_morph = PrintCurvesMorphParams {
            active: true,
            gamma_factor: p.pc_gamma,
            gamma_factor_fast: p.pc_fast,
            gamma_factor_slow: p.pc_slow,
            gamma_factor_red: p.pc_red,
            gamma_factor_green: p.pc_green,
            gamma_factor_blue: p.pc_blue,
            developer_exhaustion: p.pc_exhaust,
        };
    }
    if p.cd_on {
        params.camera.diffusion_filter = diffusion("cd", p);
    }
    if p.pd_on {
        params.enlarger.diffusion_filter = diffusion("pd", p);
    }
    let s = &mut params.scanner;
    if changed(p.sc_blur, d.sc_blur) {
        s.lens_blur = p.sc_blur as f32;
    }
    if p.sc_white_on != d.sc_white_on {
        s.white_correction = p.sc_white_on;
    }
    if changed(p.sc_white, d.sc_white) {
        s.white_level = p.sc_white as f32;
    }
    if p.sc_black_on != d.sc_black_on {
        s.black_correction = p.sc_black_on;
    }
    if changed(p.sc_black, d.sc_black) {
        s.black_level = p.sc_black as f32;
    }
    if changed(p.sc_unsharp_sigma, d.sc_unsharp_sigma) || changed(p.sc_unsharp_amount, d.sc_unsharp_amount) {
        s.unsharp_mask = [p.sc_unsharp_sigma as f32, p.sc_unsharp_amount as f32];
    }
}
