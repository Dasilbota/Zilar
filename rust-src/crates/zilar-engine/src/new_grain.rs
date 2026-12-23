//! The newer spektrafilm grain model ("Per-film grain"): each film's grain is set from its RMS
//! granularity. Port of `bridge/grain_new.py` (spektrafilm's experimental branch, GPL-3.0).

use rand::rngs::SmallRng;
use rand::{Rng, SeedableRng};
use rand_distr::{Distribution, Normal};
use rayon::prelude::*;
use spektrafilm_math::gaussian::gaussian_blur_channel;
use spektrafilm_math::image::ImageBuf;
use spektrafilm_math::precision::{from_f64, Scalar};

use crate::grain::{micro_planes, FilmCurves};

const APERTURE_AREA_UM2: f64 = std::f64::consts::PI * 24.0 * 24.0; // 48 um circular aperture
const REFERENCE_NET_DENSITY: f64 = 1.0;

#[derive(Debug, Clone)]
pub struct NewGrain {
    pub bw: bool,
    pub rms_granularity: Vec<f64>,
    pub particle_scale_sublayers: Vec<f64>,
    pub density_min: Vec<f64>,
    pub uniformity: Vec<f64>,
    pub blur: f64,
    pub blur_dye_clouds_um: f64,
    pub micro_structure: [f64; 2],
    pub usm_sigma: f64,
    pub usm_amount: f64,
    pub sublayers: bool,
}

/// Adapt a per-channel list to `n` channels (a black-and-white emulsion uses the first value).
fn per_channel(values: &[f64], n: usize) -> Vec<f64> {
    if values.len() == n { values.to_vec() } else { vec![values[0]; n] }
}

fn fast_poisson(rng: &mut SmallRng, lam: f64, normal: &Normal<f64>) -> f64 {
    if lam <= 0.0 {
        return 0.0;
    }
    if lam < 30.0 {
        let limit = (-lam).exp();
        let mut product = 1.0;
        let mut k = 0.0;
        while product > limit {
            k += 1.0;
            product *= rng.random::<f64>();
        }
        return k - 1.0;
    }
    (lam + lam.sqrt() * normal.sample(rng)).round().max(0.0)
}

/// Binomial draw from the smaller of p and 1 - p; same distribution as the engine's.
fn fast_binomial(rng: &mut SmallRng, n: f64, p: f64, normal: &Normal<f64>) -> f64 {
    if p <= 0.0 {
        return 0.0;
    }
    if p >= 1.0 {
        return n;
    }
    let flipped = p > 0.5;
    let q = if flipped { 1.0 - p } else { p };
    let count = if n < 25.0 {
        let mut c = 0.0;
        for _ in 0..(n as u64) {
            if rng.random::<f64>() < q {
                c += 1.0;
            }
        }
        c
    } else {
        let mean = n * q;
        let var = n * q * (1.0 - q);
        if var > 10.0 {
            (mean + var.sqrt() * normal.sample(rng)).round().clamp(0.0, n)
        } else {
            let u = rng.random::<f64>();
            let mut cdf = 0.0;
            let mut prob = (1.0 - q).powf(n);
            let mut k = 0.0;
            while cdf < u && k <= n {
                cdf += prob;
                if k < n {
                    prob *= ((n - k) / (k + 1.0)) * (q / (1.0 - q));
                }
                k += 1.0;
            }
            k - 1.0
        }
    };
    if flipped { n - count } else { count }
}

fn blurred(plane: Vec<Scalar>, w: u32, h: u32, sigma: f64) -> Vec<Scalar> {
    if 3.0 * sigma >= 0.5 { gaussian_blur_channel(&plane, w, h, sigma as f32) } else { plane }
}

/// Grain the developed density with the newer model; returns three channels.
fn debug_off(what: &str) -> bool {
    std::env::var("ZILAR_GRAIN_OFF").map(|v| v.split(',').any(|w| w == what)).unwrap_or(false)
}

pub fn apply(density: &ImageBuf, pitch_um: f64, g: &NewGrain, film: &FilmCurves) -> ImageBuf {
    let mut g = g.clone();
    if debug_off("usm") { g.usm_amount = 0.0; }
    if debug_off("blur") { g.blur = 0.0; }
    if debug_off("dye") { g.blur_dye_clouds_um = 0.0; }
    let g = &g;
    let (w, h) = (density.width, density.height);
    let n_ch = if g.bw { 1 } else { 3 };
    let n_sub = if g.sublayers { 3 } else { 1 };
    let n_le = film.curves.len();
    // [exposure][sub][channel]
    let layers: Vec<Vec<Vec<f64>>> = (0..n_le)
        .map(|le| {
            (0..n_sub)
                .map(|sl| {
                    (0..n_ch)
                        .map(|c| if g.sublayers { film.layers[le][sl][c] } else { film.curves[le][c] })
                        .collect()
                })
                .collect()
        })
        .collect();
    let psl: Vec<f64> = g.particle_scale_sublayers.iter().take(n_sub).cloned().collect();
    let dmin = per_channel(&g.density_min, n_ch);
    let unif = per_channel(&g.uniformity, n_ch);
    let rms = per_channel(&g.rms_granularity, n_ch);

    // sizing from the exact realized peak over the sub-layer curves
    let mut max_layers = vec![vec![f64::NEG_INFINITY; n_ch]; n_sub];
    for row in &layers {
        for sl in 0..n_sub {
            for c in 0..n_ch {
                if row[sl][c].is_finite() {
                    max_layers[sl][c] = max_layers[sl][c].max(row[sl][c]);
                }
            }
        }
    }
    let mut fractions = vec![vec![0.0; n_ch]; n_sub];
    let mut min_layers = vec![vec![0.0; n_ch]; n_sub];
    for c in 0..n_ch {
        let total: f64 = (0..n_sub).map(|sl| max_layers[sl][c]).sum();
        for sl in 0..n_sub {
            fractions[sl][c] = max_layers[sl][c] / total;
            min_layers[sl][c] = fractions[sl][c] * dmin[c];
        }
    }
    for sl in 0..n_sub {
        for c in 0..n_ch {
            max_layers[sl][c] += min_layers[sl][c];
        }
    }
    let mut a_coarsest = vec![0.0; n_ch];
    for c in 0..n_ch {
        let mut peak = f64::NEG_INFINITY;
        for row in &layers {
            let mut total = 0.0;
            for sl in 0..n_sub {
                let d = if row[sl][c].is_finite() { row[sl][c] } else { 0.0 } + min_layers[sl][c];
                total += (psl[sl] / fractions[sl][c]) * d * (max_layers[sl][c] - unif[c] * d);
            }
            peak = peak.max(total);
        }
        let sigma_in = rms[c] / 1000.0;
        a_coarsest[c] = sigma_in * sigma_in * APERTURE_AREA_UM2 / peak.max(1e-9);
    }

    let mut planes: Vec<Vec<Scalar>> = Vec::with_capacity(n_ch);
    let n = (w as usize) * (h as usize);
    for c in 0..n_ch {
        let axis: Vec<f64> = film.curves.iter().map(|r| if film.positive { -r[c] } else { r[c] }).collect();
        let channel: Vec<Scalar> = density.pixels().map(|px| px[c]).collect();
        let mut sum = vec![0.0 as Scalar; n];
        for sl in 0..n_sub {
            let area = a_coarsest[c] * psl[sl];
            let particles = pitch_um * pitch_um * fractions[sl][c] / area;
            let dmax = max_layers[sl][c];
            let od = dmax / particles;
            let fp: Vec<f64> = layers.iter().map(|row| row[sl][c]).collect();
            let mut plane = vec![0.0 as Scalar; n];
            let wu = w as usize;
            let last = axis.len() - 1;
            plane.par_chunks_mut(wu).enumerate().for_each(|(row, out)| {
                let seed = (c as u64) * 1_000_003 + (sl as u64) * 10 + (row as u64) * 65537 + 99;
                let mut rng = SmallRng::seed_from_u64(seed);
                let normal = Normal::new(0.0, 1.0).unwrap();
                for (col, o) in out.iter_mut().enumerate() {
                    let d = channel[row * wu + col] as f64;
                    let x = if film.positive { -d } else { d };
                    let value = if x <= axis[0] {
                        fp[0]
                    } else if x >= axis[last] {
                        fp[last]
                    } else {
                        let hi = axis.partition_point(|&a| a <= x);
                        let lo = hi - 1;
                        fp[lo] + (x - axis[lo]) / (axis[hi] - axis[lo]) * (fp[hi] - fp[lo])
                    };
                    let p = ((value + min_layers[sl][c]) / dmax).clamp(1e-6, 1.0 - 1e-6);
                    let sat = 1.0 - p * unif[c] * (1.0 - 1e-6);
                    let seeds = fast_poisson(&mut rng, particles / sat, &normal);
                    *o = from_f64(fast_binomial(&mut rng, seeds, p, &normal) * od * sat);
                }
            });
            let plane = if g.blur_dye_clouds_um > 0.0 {
                blurred(plane, w, h, g.blur_dye_clouds_um * od.sqrt())
            } else {
                plane
            };
            for (s, v) in sum.iter_mut().zip(plane) {
                *s += v;
            }
        }
        planes.push(sum);
    }

    // finishing: micro-structure, grain blur, multiplicative unsharp mask, remove the density floor
    micro_planes(&mut planes, w, h, [g.micro_structure[0] as f32, g.micro_structure[1] as f32], pitch_um);
    for plane in planes.iter_mut() {
        if g.blur > 0.0 {
            *plane = blurred(std::mem::take(plane), w, h, g.blur);
        }
    }
    if g.usm_amount > 0.0 && g.usm_sigma > 0.0 {
        for plane in planes.iter_mut() {
            multiplicative_unsharp(plane, w, h, g.usm_sigma, g.usm_amount);
        }
    }
    let mut out = ImageBuf::new(w, h);
    for c in 0..3 {
        let src = &planes[c.min(n_ch - 1)];
        let dm = from_f64(dmin[c.min(n_ch - 1)]);
        let channel: Vec<Scalar> = src.iter().map(|&v| v - dm).collect();
        out.write_channel(c, &channel);
    }
    out
}

/// The per-film grain as a GPU plan (same planning as `apply`).
pub fn gpu_plan(
    pitch_um: f64,
    g: &NewGrain,
    film: &FilmCurves,
    mono: bool,
) -> spektrafilm_gpu::ZilarGrainGpu {
    use spektrafilm_gpu::{ZilarGrainChannel, ZilarGrainGpu, ZilarGrainSub, ZilarGrainVariant};
    let mut g = g.clone();
    if debug_off("usm") { g.usm_amount = 0.0; }
    if debug_off("blur") { g.blur = 0.0; }
    if debug_off("dye") { g.blur_dye_clouds_um = 0.0; }
    let g = &g;
    let n_ch = if g.bw { 1 } else { 3 };
    let n_sub = if g.sublayers { 3 } else { 1 };
    let value = |le: usize, sl: usize, c: usize| -> f64 {
        if g.sublayers { film.layers[le][sl][c] } else { film.curves[le][c] }
    };
    let psl: Vec<f64> = g.particle_scale_sublayers.iter().take(n_sub).cloned().collect();
    let dmin = per_channel(&g.density_min, n_ch);
    let unif = per_channel(&g.uniformity, n_ch);
    let rms = per_channel(&g.rms_granularity, n_ch);
    let n_le = film.curves.len();
    let mut max_layers = vec![vec![f64::NEG_INFINITY; n_ch]; n_sub];
    for le in 0..n_le {
        for sl in 0..n_sub {
            for c in 0..n_ch {
                let v = value(le, sl, c);
                if v.is_finite() {
                    max_layers[sl][c] = max_layers[sl][c].max(v);
                }
            }
        }
    }
    let mut fractions = vec![vec![0.0; n_ch]; n_sub];
    let mut min_layers = vec![vec![0.0; n_ch]; n_sub];
    for c in 0..n_ch {
        let total: f64 = (0..n_sub).map(|sl| max_layers[sl][c]).sum();
        for sl in 0..n_sub {
            fractions[sl][c] = max_layers[sl][c] / total;
            min_layers[sl][c] = fractions[sl][c] * dmin[c];
        }
    }
    for sl in 0..n_sub {
        for c in 0..n_ch {
            max_layers[sl][c] += min_layers[sl][c];
        }
    }
    let mut a_coarsest = vec![0.0; n_ch];
    for c in 0..n_ch {
        let mut peak = f64::NEG_INFINITY;
        for le in 0..n_le {
            let mut total = 0.0;
            for sl in 0..n_sub {
                let v = value(le, sl, c);
                let d = if v.is_finite() { v } else { 0.0 } + min_layers[sl][c];
                total += (psl[sl] / fractions[sl][c]) * d * (max_layers[sl][c] - unif[c] * d);
            }
            peak = peak.max(total);
        }
        let sigma_in = rms[c] / 1000.0;
        a_coarsest[c] = sigma_in * sigma_in * APERTURE_AREA_UM2 / peak.max(1e-9);
    }
    let mut channels = Vec::new();
    for c in 0..n_ch {
        let axis: Vec<f32> =
            film.curves.iter().map(|r| (if film.positive { -r[c] } else { r[c] }) as f32).collect();
        let mut subs = Vec::new();
        for sl in 0..n_sub {
            let area = a_coarsest[c] * psl[sl];
            let particles = pitch_um * pitch_um * fractions[sl][c] / area;
            let dmax = max_layers[sl][c];
            let od = dmax / particles;
            let sigma = g.blur_dye_clouds_um * od.sqrt();
            subs.push(ZilarGrainSub {
                table: (0..n_le).map(|le| value(le, sl, c) as f32).collect(),
                min: min_layers[sl][c] as f32,
                max: dmax as f32,
                particles: particles as f32,
                optical_density: od as f32,
                uniformity: unif[c] as f32,
                blur_px: if g.blur_dye_clouds_um > 0.0 && 3.0 * sigma >= 0.5 { sigma as f32 } else { 0.0 },
            });
        }
        channels.push(ZilarGrainChannel { axis, subs });
    }
    if std::env::var_os("ZILAR_GRAIN_DEBUG").is_some() {
        for (c, ch) in channels.iter().enumerate() {
            eprintln!("axis[{c}] first {:?} last {:?} len {}", &ch.axis[..3], ch.axis.last(), ch.axis.len());
            for (s, sub) in ch.subs.iter().enumerate() {
                eprintln!("  sub{s}: part {} od {} min {} max {} unif {} blur {} table0 {} tableN {}", sub.particles, sub.optical_density, sub.min, sub.max, sub.uniformity, sub.blur_px, sub.table[0], sub.table.last().unwrap());
            }
        }
        eprintln!("pitch {pitch_um} blur {} usm {:?} micro {:?}", g.blur, (g.usm_sigma, g.usm_amount), g.micro_structure);
    }
    let micro_sigma = g.micro_structure[1] * 0.001 / pitch_um;
    let dm = |c: usize| dmin[c.min(n_ch - 1)] as f32;
    ZilarGrainGpu {
        variant: ZilarGrainVariant::PerFilm,
        positive: film.positive,
        channels,
        micro: (micro_sigma > 0.05).then(|| ((g.micro_structure[0] / pitch_um) as f32, micro_sigma as f32)),
        grain_blur_px: if g.blur > 0.0 { g.blur as f32 } else { 0.0 },
        unsharp: (g.usm_amount > 0.0 && g.usm_sigma > 0.0).then(|| (g.usm_sigma as f32, g.usm_amount as f32)),
        density_min: [dm(0), dm(1), dm(2)],
        monochrome: !g.bw && mono,
    }
}

/// Mass-conserving, non-negative unsharp mask in the density domain: D' = D * (D / blur(D)) ** amount,
/// renormalised so the channel's total density is unchanged.
fn multiplicative_unsharp(plane: &mut Vec<Scalar>, w: u32, h: u32, sigma: f64, amount: f64) {
    const EPS: f64 = 1e-6;
    let d: Vec<Scalar> = plane.iter().map(|&v| v.max(0.0)).collect();
    let blur = gaussian_blur_channel(&d, w, h, sigma as f32);
    let mut out: Vec<Scalar> = d
        .par_iter()
        .zip(blur.par_iter())
        .map(|(&dv, &bv)| {
            let dv = dv as f64;
            if dv <= 0.0 {
                0.0
            } else {
                from_f64(dv.max(EPS).powf(1.0 + amount) / (bv as f64).max(EPS).powf(amount))
            }
        })
        .collect();
    let s_out: f64 = out.iter().map(|&v| v as f64).sum();
    if s_out > 0.0 {
        let k = d.iter().map(|&v| v as f64).sum::<f64>() / s_out;
        out.par_iter_mut().for_each(|v| *v = from_f64(*v as f64 * k));
    }
    *plane = out;
}
