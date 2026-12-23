//! Colour curves of Result grading: Hue vs Hue, Hue vs Sat, Hue vs Lum and Lum vs Sat.
//! Port of bridge/color_curves.py. Each curve is stored like a tone curve: points `[x, y]`
//! from x = 0 to 1, y between 0 and 1, y = 0.5 meaning "no change".

use std::f64::consts::PI;

pub const KEYS: [&str; 4] = ["hue_hue", "hue_sat", "hue_lum", "lum_sat"];
const PERIODIC: [bool; 4] = [true, true, true, false];
pub const SIZE: usize = 1024;
const HUE_RANGE_DEG: f64 = 60.0;
const LIGHT_RANGE: f64 = 0.25;
pub const CHROMA_SOFT: f64 = 0.1;
pub const SQRT3: f64 = 1.7320508075688772;
pub const TWO_PI: f64 = 2.0 * PI;

/// Fritsch-Carlson slopes with the same end rules as scipy's PchipInterpolator.
fn slopes(xs: &[f64], ys: &[f64]) -> Vec<f64> {
    let n = xs.len();
    let h: Vec<f64> = xs.windows(2).map(|w| w[1] - w[0]).collect();
    let d: Vec<f64> = (0..n - 1).map(|i| (ys[i + 1] - ys[i]) / h[i]).collect();
    if n == 2 {
        return vec![d[0], d[0]];
    }
    let mut m = vec![0.0; n];
    for k in 1..n - 1 {
        let w1 = 2.0 * h[k] + h[k - 1];
        let w2 = h[k] + 2.0 * h[k - 1];
        if d[k - 1] * d[k] > 0.0 {
            m[k] = (w1 + w2) / (w1 / d[k - 1] + w2 / d[k]);
        }
    }
    fn sign(v: f64) -> f64 {
        if v > 0.0 { 1.0 } else if v < 0.0 { -1.0 } else { 0.0 }
    }
    let edge = |h0: f64, h1: f64, d0: f64, d1: f64| {
        let value = ((2.0 * h0 + h1) * d0 - h0 * d1) / (h0 + h1);
        if sign(value) != sign(d0) {
            0.0
        } else if sign(d0) != sign(d1) && value.abs() > 3.0 * d0.abs() {
            3.0 * d0
        } else {
            value
        }
    };
    m[0] = edge(h[0], h[1], d[0], d[1]);
    m[n - 1] = edge(h[n - 2], h[n - 3], d[n - 2], d[n - 3]);
    m
}

/// Values of the smooth curve through `points` at each x of `grid` (0 to 1).
pub fn smooth(points: &[(f64, f64)], periodic: bool, grid: &[f64]) -> Vec<f64> {
    let mut pts: Vec<(f64, f64)> = points.to_vec();
    if periodic {
        // Red is both ends of the hue axis: they must agree, or the curve would jump at red.
        let end = (pts[0].1 + pts[pts.len() - 1].1) / 2.0;
        let last = pts.len() - 1;
        pts[0].1 = end;
        pts[last].1 = end;
        let inner: Vec<(f64, f64)> = pts[1..last].to_vec();
        let mut all: Vec<(f64, f64)> = inner.iter().map(|&(x, y)| (x - 1.0, y)).collect();
        all.extend(pts.iter().cloned());
        all.extend(inner.iter().map(|&(x, y)| (x + 1.0, y)));
        pts = all;
    }
    let xs: Vec<f64> = pts.iter().map(|p| p.0).collect();
    let ys: Vec<f64> = pts.iter().map(|p| p.1).collect();
    let m = slopes(&xs, &ys);
    grid.iter()
        .map(|&g| {
            let k = (xs.partition_point(|&x| x <= g) as isize - 1).clamp(0, xs.len() as isize - 2) as usize;
            let h = xs[k + 1] - xs[k];
            let t = (g - xs[k]) / h;
            let (t2, t3) = (t * t, t * t * t);
            let value = (2.0 * t3 - 3.0 * t2 + 1.0) * ys[k]
                + (t3 - 2.0 * t2 + t) * h * m[k]
                + (-2.0 * t3 + 3.0 * t2) * ys[k + 1]
                + (t3 - t2) * h * m[k + 1];
            value.clamp(0.0, 1.0)
        })
        .collect()
}

/// Lookup tables of the four colour curves and their on/off flags.
#[derive(Debug, Clone)]
pub struct Tables {
    pub luts: [Vec<f64>; 4],
    pub on: [bool; 4],
}

impl Tables {
    pub fn any(&self) -> bool {
        self.on.iter().any(|&b| b)
    }
}

/// The colour mixer: eight colours with Hue, Saturation and Luminance sliders (-100 to 100). It feeds the same
/// tables as the colour curves, along a smooth curve through the eight colour centres, and adds up with them.
const MIXER_COLORS: [&str; 8] = ["red", "orange", "yellow", "green", "aqua", "blue", "purple", "magenta"];
fn add_mixer(
    mixer: &std::collections::BTreeMap<String, [f64; 3]>,
    setup: &zilar_recipe::MixerSetup,
    luts: &mut [Vec<f64>; 4],
    on: &mut [bool; 4],
) {
    let grid: Vec<f64> = (0..=SIZE).map(|i| i as f64 / SIZE as f64).collect();
    for i in 0..3 {
        let values: Vec<f64> = MIXER_COLORS.iter().map(|c| mixer.get(*c).map_or(0.0, |s| s[i])).collect();
        if values.iter().all(|&v| v == 0.0) {
            continue;
        }
        let scale = 1.0 / 2.0 / 100.0;
        let mut points: Vec<(f64, f64)> =
            setup.centres.iter().zip(&values).map(|(c, v)| (c / 360.0, 0.5 + v * scale)).collect();
        points.push((1.0, points[0].1));
        let y = smooth(&points, true, &grid);
        for (k, &v) in y.iter().enumerate() {
            match i {
                0 => luts[0][k] += (v - 0.5) * 2.0 * setup.hue_degrees.to_radians(),
                1 => luts[1][k] *= (1.0 + (v - 0.5) * 2.0).max(0.0),
                _ => luts[2][k] += (v - 0.5) * 2.0 * LIGHT_RANGE,
            }
        }
        on[i] = true;
    }
}

pub fn tables(
    curves: &std::collections::BTreeMap<String, Vec<(f64, f64)>>,
    mixer: &std::collections::BTreeMap<String, [f64; 3]>,
    setup: &zilar_recipe::MixerSetup,
) -> Tables {
    let grid: Vec<f64> = (0..=SIZE).map(|i| i as f64 / SIZE as f64).collect();
    let mut luts: [Vec<f64>; 4] = [vec![0.0; SIZE + 1], vec![0.0; SIZE + 1], vec![0.0; SIZE + 1], vec![0.0; SIZE + 1]];
    let mut on = [false; 4];
    for (i, key) in KEYS.iter().enumerate() {
        let points = match curves.get(*key) {
            Some(p) if !p.iter().all(|&(_, y)| y == 0.5) => p,
            _ => {
                luts[i] = vec![if i == 1 || i == 3 { 1.0 } else { 0.0 }; SIZE + 1];
                continue;
            }
        };
        let y = smooth(points, PERIODIC[i], &grid);
        on[i] = true;
        luts[i] = y
            .iter()
            .map(|&v| match i {
                0 => (v - 0.5) * 2.0 * HUE_RANGE_DEG.to_radians(),
                2 => (v - 0.5) * 2.0 * LIGHT_RANGE,
                _ => (1.0 + (v - 0.5) * 2.0).max(0.0),
            })
            .collect();
    }
    if !mixer.is_empty() {
        add_mixer(mixer, setup, &mut luts, &mut on);
    }
    Tables { luts, on }
}

#[inline]
fn lookup(table: &[f64], t: f64, wrap: bool) -> f64 {
    let t = if wrap { t - t.floor() } else { t.clamp(0.0, 1.0) };
    let p = t * SIZE as f64;
    let i = (p as usize).min(SIZE - 1);
    table[i] + (table[i + 1] - table[i]) * (p - i as f64)
}

/// Hue vs Hue / Sat / Lum and Lum vs Sat on one pixel.
#[inline]
pub fn apply_pixel(mut r: f64, mut g: f64, mut b: f64, w: &[f64; 3], t: &Tables) -> (f64, f64, f64) {
    let lum0 = (r * w[0] + g * w[1] + b * w[2]).clamp(0.0, 1.0);
    let y0 = r * w[0] + g * w[1] + b * w[2];
    let a = 2.0 * r - g - b;
    let d = SQRT3 * (g - b);
    let s = ((a * a + d * d).sqrt() / 2.0 / CHROMA_SOFT).min(1.0);
    let weight = s * s * (3.0 - 2.0 * s);
    let hue = d.atan2(a) / TWO_PI;
    if t.on[0] && weight > 0.0 {
        let theta = weight * lookup(&t.luts[0], hue, true);
        let m = (r + g + b) / 3.0;
        let (cos_t, sin_t) = (theta.cos(), theta.sin());
        let (a2, d2) = (a * cos_t - d * sin_t, a * sin_t + d * cos_t);
        r = m + a2 / 3.0;
        g = m - a2 / 6.0 + d2 / (2.0 * SQRT3);
        b = m - a2 / 6.0 - d2 / (2.0 * SQRT3);
        let shift = y0 - (r * w[0] + g * w[1] + b * w[2]);
        r += shift;
        g += shift;
        b += shift;
    }
    let mut factor = 1.0;
    if t.on[1] && weight > 0.0 {
        factor *= 1.0 + weight * (lookup(&t.luts[1], hue, true) - 1.0);
    }
    if t.on[3] {
        factor *= lookup(&t.luts[3], lum0, false);
    }
    if factor != 1.0 {
        let y = r * w[0] + g * w[1] + b * w[2];
        r = y + (r - y) * factor;
        g = y + (g - y) * factor;
        b = y + (b - y) * factor;
    }
    if t.on[2] && weight > 0.0 {
        let lift = weight * lookup(&t.luts[2], hue, true);
        r += lift;
        g += lift;
        b += lift;
    }
    (r, g, b)
}
