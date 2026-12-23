//! Scene preparation before the film stage (Highlights, Shadows, Contrast, Lift, Gain,
//! Color Boost, Saturation, detail). Port of bridge/prep.py, itself ported from Negs' Prep.

use rayon::prelude::*;
use std::collections::BTreeMap;

use crate::space::{decode, encode, Space};
use crate::Rgb;

const MIN_TOP: f64 = f32::from_bits(0x3a83126f) as f64;
const MAX_LIFT: f64 = f32::from_bits(0x3f7fbe77) as f64;
const TOP_OFFSET: f64 = f32::from_bits(0xbba3d70a) as f64;

pub const PREP_KEYS: [&str; 13] = [
    "exposure", "highlights", "shadows", "contrast", "lift", "gain", "black", "white", "color_boost",
    "saturation", "midtone_detail", "shadow_detail", "highlight_detail",
];

fn smooth_interval(lut: &mut [f64], start: usize, step: usize, p: [f64; 4]) {
    let a = -0.5 * p[0] + 0.5 * p[2];
    let b = p[0] - 2.5 * p[1] + 2.0 * p[2] - 0.5 * p[3];
    let c = -0.5 * p[0] + 1.5 * p[1] - 1.5 * p[2] + 0.5 * p[3];
    for j in 1..step {
        let t = j as f64 / step as f64;
        lut[start + j] = c * t * t * t + b * t * t + a * t + p[1];
    }
}

pub fn tone_lut(highlights: f64, shadows: f64) -> Vec<f64> {
    let he = 2f64.powf(1.5 * (highlights / 100.0));
    let se = 2f64.powf(-(shadows / 200.0) * 1.5);
    let denominator = 0.5f64.powf(se);
    let mut lut: Vec<f64> = (0..1024)
        .map(|i| {
            let x = i as f64 / 1023.0;
            let h = (1.0 - x).powf(he);
            let s = if x > 0.5 { x } else { 0.5 * (x.powf(se) / denominator) };
            s * (1.0 - x) + x * (1.0 - h)
        })
        .collect();
    let p = [lut[416], lut[480], lut[544], lut[608]];
    smooth_interval(&mut lut, 480, 64, p);
    let p = [lut[895], lut[959], lut[1023], lut[1023] + 64.0 / 1024.0];
    smooth_interval(&mut lut, 959, 64, p);
    lut
}

pub fn affine(lift: f64, gain: f64, black: f64, white: f64) -> (f64, f64) {
    let top = 1.0 / 10f64.powf(gain / 100.0).max(MIN_TOP);
    let lifted = (2.0 * (lift / 100.0)).min(MAX_LIFT);
    let bottom = (lifted / (lifted - 1.0)).min(top + TOP_OFFSET);
    let span = top - bottom;
    // Black and white point: the same stretch as in the result grading (value / 200 from each end), but before the film.
    let (low, high) = (black / 200.0, 1.0 - white / 200.0);
    (1.0 / span / (high - low), (-bottom / span - low) / (high - low))
}

#[inline]
fn encode709(x: f64) -> f64 {
    if x <= 0.018 { 4.5 * x } else { 1.099 * x.powf(0.45) - 0.099 }
}

#[inline]
fn decode709(x: f64) -> f64 {
    if x <= 0.081 { x / 4.5 } else { ((x + 0.099) / 1.099).powf(1.0 / 0.45) }
}

#[inline]
fn sample_lut(lut: &[f64], x: f64) -> f64 {
    let coordinate = (x * 1024.0 - 0.5).max(0.0).min(1023.0);
    let i = coordinate.floor() as usize;
    let j = (i + 1).min(1023);
    lut[i] + (lut[j] - lut[i]) * (coordinate - i as f64)
}

#[inline]
fn tone_sample(lut: &[f64], x: f64) -> f64 {
    if x > 1.0 {
        let y = sample_lut(lut, 1.0);
        return y + (y - sample_lut(lut, 0.875)) / 0.125 * (x - 1.0);
    }
    if x < 0.0 {
        let y = sample_lut(lut, 0.0);
        return y + (sample_lut(lut, 0.125) - y) / 0.125 * x;
    }
    sample_lut(lut, x)
}

struct Settings {
    detail_amount: f64,
    boost: f64,
    saturation: f64,
    shadow_detail: f64,
    highlight_detail: f64,
}

#[allow(clippy::too_many_arguments)]
#[inline]
fn core(r: f64, g: f64, b: f64, base: f64, s: &Settings, lut: &[f64], scale: f64, offset: f64, contrast: f64) -> [f64; 3] {
    let (pr, pg, pb) = (r * 0.5, g * 0.5, b * 0.5);
    let mut y = pr * 0.2126 + pg * 0.7152 + pb * 0.0722;
    let a = pr * 0.5 - pg * 0.25 - pb * 0.25;
    let bb = pg * 0.433012701892219 - pb * 0.433012701892219;
    let mut c = (a * a + bb * bb).sqrt();
    let mut hue = bb.atan2(a) / (2.0 * std::f64::consts::PI);
    if hue < 0.0 {
        hue += 1.0;
    }
    let base = base * 0.5;
    let detail = y - base;
    let mapped = tone_sample(lut, base);
    let mut ratio = 1.0;
    if base.abs() > 0.00001 {
        ratio = (mapped / base).max(1.0).min(4.0);
    }
    y = mapped + ratio * detail;
    c *= ratio;
    y += detail * (s.detail_amount / 100.0) * (y * (1.0 - y)).max(0.0) * 4.0;
    let d = (2.0 * mapped).max(0.0).min(1.0);
    y += detail * (s.shadow_detail / 100.0) * (1.0 - d) * (1.0 - d);
    y += detail * (s.highlight_detail / 100.0) * d * d;
    let boost = s.boost / 100.0;
    let weight = if boost >= 0.0 { 0.7 * boost } else { boost };
    if weight != 0.0 {
        c = (c + c.powf(0.4) * weight * 0.25).max(0.0);
    }
    c = (c * (1.0 + s.saturation / 100.0)).max(0.0);
    let (mut or, mut og, mut ob) = (y, y, y);
    if c > 0.0 {
        let angle = hue * 2.0 * std::f64::consts::PI;
        let a = c * angle.cos();
        let bb = c * angle.sin();
        or = y + a * 4.0 / 3.0;
        og = y - a * 2.0 / 3.0 + bb * 1.154700538379252;
        ob = y - a * 2.0 / 3.0 - bb * 1.154700538379252;
        let correction = y - (or * 0.2126 + og * 0.7152 + ob * 0.0722);
        or += correction;
        og += correction;
        ob += correction;
    }
    [
        ((2.0 * or - 0.5) * contrast + 0.5) * scale + offset,
        ((2.0 * og - 0.5) * contrast + 0.5) * scale + offset,
        ((2.0 * ob - 0.5) * contrast + 0.5) * scale + offset,
    ]
}

fn mat(m: &[[f64; 3]; 3], r: f64, g: f64, b: f64) -> [f64; 3] {
    [
        m[0][0] * r + m[0][1] * g + m[0][2] * b,
        m[1][0] * r + m[1][1] * g + m[1][2] * b,
        m[2][0] * r + m[2][1] * g + m[2][2] * b,
    ]
}

fn luminance(rgb: &Rgb, to709: &[[f64; 3]; 3], prophoto: bool) -> Vec<f32> {
    let mut luma = vec![0f32; rgb.width * rgb.height];
    luma.par_iter_mut().zip(rgb.data.par_chunks(3)).for_each(|(l, px)| {
        let (r, g, b) = (
            decode(px[0] as f64, prophoto),
            decode(px[1] as f64, prophoto),
            decode(px[2] as f64, prophoto),
        );
        let v = mat(to709, r, g, b);
        *l = (encode709(v[0]) * 0.2126 + encode709(v[1]) * 0.7152 + encode709(v[2]) * 0.0722) as f32;
    });
    luma
}

// ------------------------------------------------------------------ guided base
pub fn schedule(width: usize, height: usize) -> (usize, usize, usize) {
    let radius = (((width.max(height) as f32) * 0.02f32 * 0.5f32) as f32).ceil() as usize;
    let mut sub = (width / 320).max(1).min(4);
    if sub > radius || height < sub {
        sub = 1;
    }
    (width / sub, height / sub, (radius / sub).max(1))
}

fn axis(source: usize, target: usize) -> (Vec<usize>, Vec<usize>, Vec<f32>) {
    let scale = 1.0f32 / target as f32;
    let mut lo = vec![0; target];
    let mut hi = vec![0; target];
    let mut t = vec![0f32; target];
    for i in 0..target {
        let mut c = (i as f32 * scale + 0.5f32 * scale) * source as f32 - 0.5f32;
        c = c.max(0.0).min((source - 1) as f32);
        let low = c.floor() as usize;
        lo[i] = low;
        hi[i] = (low + 1).min(source - 1);
        t[i] = c - low as f32;
    }
    (lo, hi, t)
}

fn resize(source: &[f32], width: usize, height: usize, tw: usize, th: usize) -> Vec<f32> {
    let (xlo, xhi, xt) = axis(width, tw);
    let (ylo, yhi, yt) = axis(height, th);
    let mut out = vec![0f32; tw * th];
    out.par_chunks_mut(tw).enumerate().for_each(|(row, o)| {
        for col in 0..tw {
            let a = source[ylo[row] * width + xlo[col]];
            let b = source[ylo[row] * width + xhi[col]];
            let c = source[yhi[row] * width + xlo[col]];
            let d = source[yhi[row] * width + xhi[col]];
            let top = a + (b - a) * xt[col];
            let bottom = c + (d - c) * xt[col];
            o[col] = top + (bottom - top) * yt[row];
        }
    });
    out
}

fn combine(ma: &[f32], mb: &[f32], sw: usize, sh: usize, luma: &[f32], width: usize, height: usize) -> Vec<f32> {
    let (xlo, xhi, xt) = axis(sw, width);
    let (ylo, yhi, yt) = axis(sh, height);
    let mut out = vec![0f32; width * height];
    out.par_chunks_mut(width).enumerate().for_each(|(row, o)| {
        for col in 0..width {
            let s = |m: &[f32]| {
                let at = m[ylo[row] * sw + xlo[col]] + (m[ylo[row] * sw + xhi[col]] - m[ylo[row] * sw + xlo[col]]) * xt[col];
                let ab = m[yhi[row] * sw + xlo[col]] + (m[yhi[row] * sw + xhi[col]] - m[yhi[row] * sw + xlo[col]]) * xt[col];
                at + (ab - at) * yt[row]
            };
            o[col] = s(ma) * luma[row * width + col] + s(mb);
        }
    });
    out
}

/// (2r+1)^2 mean with replicated edges, summed in f64.
pub fn box_mean(values: &[f32], width: usize, height: usize, radius: usize) -> Vec<f32> {
    let size = 2 * radius + 1;
    let pw = width + 2 * radius;
    let ph = height + 2 * radius;
    let mut padded = vec![0f64; pw * ph];
    for y in 0..ph {
        let sy = (y as isize - radius as isize).max(0).min(height as isize - 1) as usize;
        for x in 0..pw {
            let sx = (x as isize - radius as isize).max(0).min(width as isize - 1) as usize;
            padded[y * pw + x] = values[sy * width + sx] as f64;
        }
    }
    // horizontal running mean through cumulative sums (as numpy cumsum)
    let mut horizontal = vec![0f64; width * ph];
    for y in 0..ph {
        let mut total = vec![0f64; pw + 1];
        for x in 0..pw {
            total[x + 1] = total[x] + padded[y * pw + x];
        }
        for x in 0..width {
            horizontal[y * width + x] = (total[x + size] - total[x]) / size as f64;
        }
    }
    let mut out = vec![0f32; width * height];
    for x in 0..width {
        let mut total = vec![0f64; ph + 1];
        for y in 0..ph {
            total[y + 1] = total[y] + horizontal[y * width + x];
        }
        for y in 0..height {
            out[y * width + x] = ((total[y + size] - total[y]) / size as f64) as f32;
        }
    }
    out
}

pub fn base_luma(luma: &[f32], width: usize, height: usize) -> Result<Vec<f32>, String> {
    if luma.iter().any(|v| !v.is_finite()) {
        return Err("Prep needs finite pixel values.".into());
    }
    let (sw, sh, radius) = schedule(width, height);
    let same = (sw, sh) == (width, height);
    let small: Vec<f32> = if same { luma.to_vec() } else { resize(luma, width, height, sw, sh) };
    let mean = box_mean(&small, sw, sh, radius);
    let squared: Vec<f32> = small.iter().map(|v| v * v).collect();
    let square = box_mean(&squared, sw, sh, radius);
    let n = small.len();
    let mut a = vec![0f32; n];
    let mut b = vec![0f32; n];
    for i in 0..n {
        let variance = (square[i] - mean[i] * mean[i]).max(0.0);
        a[i] = variance / (variance + 0.01f32).max(0.0001f32);
        b[i] = mean[i] - a[i] * mean[i];
    }
    let ma = box_mean(&a, sw, sh, radius);
    let mb = box_mean(&b, sw, sh, radius);
    if same {
        return Ok((0..n).map(|i| ma[i] * luma[i] + mb[i]).collect());
    }
    Ok(combine(&ma, &mb, sw, sh, luma, width, height))
}

/// The non-zero controls, or empty for an exact bypass.
fn clean(prep: &BTreeMap<String, f64>) -> BTreeMap<&'static str, f64> {
    PREP_KEYS
        .iter()
        .filter_map(|k| prep.get(*k).copied().filter(|v| *v != 0.0).map(|v| (*k, v)))
        .collect()
}

/// `rgb` (encoded in `space`) with Prep applied; a copy when every control is zero.
pub fn apply(rgb: &Rgb, prep: &BTreeMap<String, f64>, space: Space) -> Result<Rgb, String> {
    let mut values = clean(prep);
    if values.is_empty() {
        return Ok(rgb.clone());
    }
    let prophoto = space.prophoto();
    let mut work = rgb.clone();
    if let Some(exposure) = values.remove("exposure") {
        let gain = 2f64.powf(exposure);
        work.data.par_iter_mut().for_each(|v| {
            let linear = decode(*v as f64, prophoto) as f32 as f64 * gain;
            *v = encode(linear.max(0.0), prophoto) as f32;
        });
        if values.is_empty() {
            return Ok(work);
        }
    }
    let (to709, from709) = space.to_709();
    let luma = luminance(&work, &to709, prophoto);
    let base = base_luma(&luma, work.width, work.height)?;
    drop(luma);
    let get = |k: &str| values.get(k).copied().unwrap_or(0.0);
    let lut = tone_lut(get("highlights"), get("shadows"));
    let (scale, offset) = affine(get("lift"), get("gain"), get("black"), get("white"));
    let contrast = 1.5f64.powf(get("contrast") / 100.0);
    let settings = Settings {
        detail_amount: get("midtone_detail"),
        boost: get("color_boost"),
        saturation: get("saturation"),
        shadow_detail: get("shadow_detail"),
        highlight_detail: get("highlight_detail"),
    };
    let mut out = Rgb::new(work.width, work.height);
    out.data.par_chunks_mut(3).zip(work.data.par_chunks(3)).zip(base.par_iter()).for_each(|((o, px), base)| {
        let (r, g, b) = (
            decode(px[0] as f64, prophoto),
            decode(px[1] as f64, prophoto),
            decode(px[2] as f64, prophoto),
        );
        let v = mat(&to709, r, g, b);
        let e = core(encode709(v[0]), encode709(v[1]), encode709(v[2]), *base as f64, &settings, &lut, scale, offset, contrast);
        let l = mat(&from709, decode709(e[0]), decode709(e[1]), decode709(e[2]));
        for c in 0..3 {
            o[c] = encode(l[c].max(0.0), prophoto) as f32;
        }
    });
    Ok(out)
}
