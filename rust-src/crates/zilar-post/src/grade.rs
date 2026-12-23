//! Scene placement on linear light and grading on the simulated encoded RGB.
//! Port of bridge/grade.py and the compiled kernels of bridge/pixel_ops.py.

use rayon::prelude::*;
use zilar_recipe::Post;

use crate::color_curves::{self, Tables};
use crate::space::{clamp01, decode, encode, Space};
use crate::Rgb;

/// Exposure on encoded values as a gain in linear light, with the cheap exact shortcuts.
#[inline]
fn exposure(value: f64, gain: f64, power_gain: f64, prophoto: bool) -> f64 {
    if gain == 1.0 {
        return value;
    }
    let cut = if prophoto { 16.0 / 512.0 } else { 0.0031308 * 12.92 };
    if value <= cut && value * gain <= cut {
        return value * gain;
    }
    let offset = if prophoto { 0.0 } else { 0.055 };
    let power_result = (value + offset) * power_gain - offset;
    if value >= cut && power_result > cut {
        return power_result;
    }
    encode(decode(value, prophoto) * gain, prophoto)
}

#[inline]
fn curve(value: f64, nodes: &[(f64, f64)]) -> f64 {
    if nodes.is_empty() {
        return value;
    }
    if value <= nodes[0].0 {
        return nodes[0].1;
    }
    let last = nodes.len() - 1;
    if value >= nodes[last].0 {
        return nodes[last].1;
    }
    let (mut left, mut right) = (0, last);
    while right - left > 1 {
        let middle = (left + right) / 2;
        if nodes[middle].0 < value {
            left = middle;
        } else {
            right = middle;
        }
    }
    let mix = (value - nodes[left].0) / (nodes[right].0 - nodes[left].0);
    nodes[left].1 + mix * (nodes[right].1 - nodes[left].1)
}

fn hsv_to_rgb(h: f64, s: f64, v: f64) -> [f64; 3] {
    // colorsys.hsv_to_rgb
    if s == 0.0 {
        return [v, v, v];
    }
    let i = (h * 6.0).floor();
    let f = h * 6.0 - i;
    let p = v * (1.0 - s);
    let q = v * (1.0 - s * f);
    let t = v * (1.0 - s * (1.0 - f));
    match (i as i64).rem_euclid(6) {
        0 => [v, t, p],
        1 => [q, v, p],
        2 => [p, v, t],
        3 => [p, q, v],
        4 => [t, p, v],
        _ => [v, p, q],
    }
}

fn value(post: &Post, key: &str) -> f64 {
    post.values.get(key).copied().unwrap_or(0.0)
}

/// True when the grade changes anything besides placement.
pub fn needs_grade(post: &Post) -> bool {
    post.values.keys().any(|k| k != "shadow_pull" && k != "highlight_pull")
        || !post.curves.is_empty()
        || !post.zones.is_empty()
        || !post.mixer.is_empty()
}

/// Grade an image already in the simulated encoded RGB of `space`.
pub fn grade(rgb: &Rgb, post: &Post, space: Space) -> Rgb {
    if !needs_grade(post) {
        return rgb.clone();
    }
    let weights = space.weights();
    let prophoto = space.prophoto();
    let gain = 2f64.powf(value(post, "exposure"));
    let contrast = 2f64.powf(value(post, "contrast") / 100.0);
    let black = value(post, "black") / 200.0;
    let white = 1.0 - value(post, "white") / 200.0;
    let brightness = 0.0025 * value(post, "brightness");
    let shadows = 0.0025 * value(post, "shadows");
    let highlights = 0.0025 * value(post, "highlights");
    let span = white - black;
    let saturation = 1.0 + value(post, "saturation") / 100.0;
    let power_gain = gain.powf(1.0 / if prophoto { 1.8 } else { 2.4 });
    let empty: Vec<(f64, f64)> = Vec::new();
    let curve_of = |key: &str| post.curves.get(key).unwrap_or(&empty).clone();
    let (c_rgb, c_red, c_green, c_blue, c_luma) =
        (curve_of("rgb"), curve_of("red"), curve_of("green"), curve_of("blue"), curve_of("luma"));
    let mut shifts = [[0.0f64; 3]; 4];
    for (i, key) in ["master", "shadows", "midtones", "highlights"].iter().enumerate() {
        if let Some(z) = post.zones.get(*key) {
            let hue = hsv_to_rgb(z.hue / 360.0, 1.0, 1.0);
            let hue_luma = hue[0] * weights[0] + hue[1] * weights[1] + hue[2] * weights[2];
            for c in 0..3 {
                shifts[i][c] = 0.25 * (z.saturation * (hue[c] - hue_luma) + z.luminance);
            }
        }
    }
    let zoned = !post.zones.is_empty();
    let tables: Tables = color_curves::tables(&post.curves, &post.mixer, &post.mixer_setup.clone().unwrap_or_default());
    let colour_on = tables.any();
    let mut out = Rgb::new(rgb.width, rgb.height);
    out.data.par_chunks_mut(3).zip(rgb.data.par_chunks(3)).for_each(|(o, px)| {
        let mut r = exposure(clamp01(px[0] as f64), gain, power_gain, prophoto);
        let mut g = exposure(clamp01(px[1] as f64), gain, power_gain, prophoto);
        let mut b = exposure(clamp01(px[2] as f64), gain, power_gain, prophoto);
        let mut tone = brightness;
        if shadows != 0.0 || highlights != 0.0 {
            let lum = clamp01(r * weights[0] + g * weights[1] + b * weights[2]);
            tone += shadows * (1.0 - lum).powi(2) + highlights * lum.powi(2);
        }
        r = ((r - 0.5) * contrast + 0.5 + tone - black) / span;
        g = ((g - 0.5) * contrast + 0.5 + tone - black) / span;
        b = ((b - 0.5) * contrast + 0.5 + tone - black) / span;
        if saturation != 1.0 {
            let grey = r * weights[0] + g * weights[1] + b * weights[2];
            r = grey + (r - grey) * saturation;
            g = grey + (g - grey) * saturation;
            b = grey + (b - grey) * saturation;
        }
        r = curve(curve(r, &c_rgb), &c_red);
        g = curve(curve(g, &c_rgb), &c_green);
        b = curve(curve(b, &c_rgb), &c_blue);
        if !c_luma.is_empty() {
            let lum = clamp01(r * weights[0] + g * weights[1] + b * weights[2]);
            let lift = curve(lum, &c_luma) - lum;
            r += lift;
            g += lift;
            b += lift;
        }
        if colour_on {
            (r, g, b) = color_curves::apply_pixel(r, g, b, &weights, &tables);
        }
        if zoned {
            let lum = clamp01(r * weights[0] + g * weights[1] + b * weights[2]);
            let shadow = (1.0 - 2.0 * lum).max(0.0);
            let high = (2.0 * lum - 1.0).max(0.0);
            let mid = 1.0 - shadow - high;
            r += shifts[0][0] + shadow * shifts[1][0] + mid * shifts[2][0] + high * shifts[3][0];
            g += shifts[0][1] + shadow * shifts[1][1] + mid * shifts[2][1] + high * shifts[3][1];
            b += shifts[0][2] + shadow * shifts[1][2] + mid * shifts[2][2] + high * shifts[3][2];
        }
        o[0] = clamp01(r) as f32;
        o[1] = clamp01(g) as f32;
        o[2] = clamp01(b) as f32;
    });
    out
}

/// Smooth, monotonic compression that approaches `strength` stops.
pub fn knee(distance: f64, strength: f64) -> f64 {
    if strength == 0.0 {
        return 0.0;
    }
    -strength * (-(distance.max(0.0)) / strength).exp_m1()
}

/// Move shadow and highlight exposures towards middle grey, with a smooth knee.
pub fn placement(rgb: &Rgb, post: &Post, space: Space) -> Rgb {
    let shadows = value(post, "shadow_pull");
    let highs = value(post, "highlight_pull");
    if shadows == 0.0 && highs == 0.0 {
        return rgb.clone();
    }
    let weights = space.weights();
    let prophoto = space.prophoto();
    let mut out = Rgb::new(rgb.width, rgb.height);
    out.data.par_chunks_mut(3).zip(rgb.data.par_chunks(3)).for_each(|(o, px)| {
        let r = decode((px[0] as f64).max(0.0), prophoto);
        let g = decode((px[1] as f64).max(0.0), prophoto);
        let b = decode((px[2] as f64).max(0.0), prophoto);
        let ev = ((r * weights[0] + g * weights[1] + b * weights[2]).max(1e-9) / 0.18).log2();
        let lift = if shadows != 0.0 { -shadows * (-((-ev - 1.0).max(0.0)) / shadows).exp_m1() } else { 0.0 };
        let pull = if highs != 0.0 { -highs * (-((ev - 1.0).max(0.0)) / highs).exp_m1() } else { 0.0 };
        let gain = 2f64.powf(lift - pull);
        o[0] = clamp01(encode(r * gain, prophoto)) as f32;
        o[1] = clamp01(encode(g * gain, prophoto)) as f32;
        o[2] = clamp01(encode(b * gain, prophoto)) as f32;
    });
    out
}

/// Silver density holds no dye hue: keep the luminance only.
pub fn silver(rgb: &Rgb, space: Space) -> Rgb {
    let weights = space.weights();
    let prophoto = space.prophoto();
    let mut out = Rgb::new(rgb.width, rgb.height);
    out.data.par_chunks_mut(3).zip(rgb.data.par_chunks(3)).for_each(|(o, px)| {
        let mut lum = 0.0;
        for c in 0..3 {
            lum += weights[c] * decode((px[c] as f64).max(0.0), prophoto);
        }
        let v = encode(lum, prophoto) as f32;
        o[0] = v;
        o[1] = v;
        o[2] = v;
    });
    out
}
