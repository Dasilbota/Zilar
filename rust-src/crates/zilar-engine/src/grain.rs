//! Zilar's film grain: exact Poisson thinning per emulsion sub-layer.
//!
//! Port of `PhysicalSimulator.multilayer_grain` (bridge/physical.py). The engine develops the
//! film, this adds sampled silver density to the CMY film density, and printing and scanning
//! carry on from there. Seeds depend only on the row, so the grain does not change with the
//! number of worker threads.

use rand::rngs::SmallRng;
use rand::SeedableRng;
use rand_distr::{Distribution, Normal, Poisson};
use rayon::prelude::*;
use spektrafilm_core::params::GrainParams;
use spektrafilm_core::profile::Profile;
use spektrafilm_math::gaussian::gaussian_blur_channel;
use spektrafilm_math::image::ImageBuf;
use spektrafilm_math::precision::{from_f64, Scalar};

const LUMA: [f64; 3] = [0.2126, 0.7152, 0.0722];

/// Everything the grain needs from the film.
pub struct FilmCurves {
    /// Density curves with each column's minimum removed, `[exposure][channel]`.
    pub curves: Vec<[f64; 3]>,
    /// Layer densities, `[exposure][layer][channel]` (a black-and-white stock repeats its one channel).
    pub layers: Vec<[[f64; 3]; 3]>,
    pub positive: bool,
}

impl FilmCurves {
    pub fn from_profile(film: &Profile) -> Self {
        let raw = film.density_curves_f64();
        let mut minimum = [f64::INFINITY; 3];
        for row in &raw {
            for c in 0..3 {
                if row[c].is_finite() {
                    minimum[c] = minimum[c].min(row[c]);
                }
            }
        }
        let curves = raw
            .iter()
            .map(|r| [r[0] - minimum[0], r[1] - minimum[1], r[2] - minimum[2]])
            .collect();
        let layers = film
            .data
            .density_curves_layers
            .iter()
            .map(|per_exposure| {
                let mut out = [[0.0; 3]; 3];
                for (l, per_layer) in per_exposure.iter().take(3).enumerate() {
                    for c in 0..3 {
                        out[l][c] = *per_layer.get(c).or(per_layer.first()).unwrap_or(&0.0);
                    }
                }
                out
            })
            .collect();
        Self { curves, layers, positive: film.is_positive() }
    }
}

fn nan_max_layers(layers: &[[[f64; 3]; 3]]) -> [[f64; 3]; 3] {
    let mut m = [[f64::NEG_INFINITY; 3]; 3];
    for row in layers {
        for l in 0..3 {
            for c in 0..3 {
                if row[l][c].is_finite() {
                    m[l][c] = m[l][c].max(row[l][c]);
                }
            }
        }
    }
    m
}

/// Sample the developed particles of one channel: three planes, one per sub-layer.
#[allow(clippy::too_many_arguments)]
fn particle_planes(
    density: &[Scalar],
    width: usize,
    axis: &[f64],
    layer_curves: &[[f64; 3]],
    minimum: [f64; 3],
    maximum: [f64; 3],
    particles: [f64; 3],
    uniformity: f64,
    positive: bool,
    channel: usize,
) -> [Vec<Scalar>; 3] {
    let n = density.len();
    let mut planes = [vec![0.0 as Scalar; n], vec![0.0 as Scalar; n], vec![0.0 as Scalar; n]];
    let (p0, rest) = planes.split_at_mut(1);
    let (p1, p2) = rest.split_at_mut(1);
    let rows = n / width;
    let chunks0 = p0[0].par_chunks_mut(width);
    let chunks1 = p1[0].par_chunks_mut(width);
    let chunks2 = p2[0].par_chunks_mut(width);
    let normal = Normal::new(0.0, 1.0).unwrap();
    chunks0
        .zip(chunks1)
        .zip(chunks2)
        .enumerate()
        .for_each(|(row, ((c0, c1), c2))| {
            debug_assert!(row < rows);
            let seed = ((row as u64) * 65537 + (channel as u64) * 1009 + 13879) % 4294967296;
            let mut rng = SmallRng::seed_from_u64(seed);
            let last = axis.len() - 1;
            let outs = [c0, c1, c2];
            for col in 0..width {
                let d = density[row * width + col] as f64;
                let value = if positive { -d } else { d };
                let (lo, hi, fraction) = if value <= axis[0] {
                    (0, 0, 0.0)
                } else if value >= axis[last] {
                    (last, last, 0.0)
                } else {
                    let hi = axis.partition_point(|&a| a <= value);
                    let lo = hi - 1;
                    (lo, hi, (value - axis[lo]) / (axis[hi] - axis[lo]))
                };
                for layer in 0..3 {
                    let layer_density =
                        layer_curves[lo][layer] + fraction * (layer_curves[hi][layer] - layer_curves[lo][layer]);
                    let probability =
                        ((layer_density + minimum[layer]) / maximum[layer]).clamp(1e-6, 1.0 - 1e-6);
                    let saturation = 1.0 - probability * uniformity * (1.0 - 1e-6);
                    // Seeds ~ Poisson(particles / saturation); developing each with probability p
                    // then gives exactly Poisson(particles * p / saturation).
                    let rate = particles[layer] * probability / saturation;
                    let sample = if rate > 1e18 {
                        // A near-zero particle area can exceed the integer generator's range;
                        // the relative noise is then below 1e-9.
                        probability * maximum[layer] * (1.0 + normal.sample(&mut rng) / rate.sqrt())
                    } else if rate <= 0.0 {
                        0.0
                    } else {
                        let count: f64 = Poisson::new(rate).map(|p| p.sample(&mut rng)).unwrap_or(rate);
                        count * (maximum[layer] / particles[layer]) * saturation
                    };
                    outs[layer][col] = from_f64(sample);
                }
            }
        });
    planes
}

/// Zilar's multilayer grain on the developed film density (`pitch_um` is the pixel pitch on the film).
pub fn multilayer_grain(density: &ImageBuf, film: &FilmCurves, grain: &GrainParams, pitch_um: f64) -> ImageBuf {
    let (w, h) = (density.width as usize, density.height as usize);
    let maximum_raw = nan_max_layers(&film.layers);
    let mut fractions = [[0.0; 3]; 3];
    let mut minimum = [[0.0; 3]; 3];
    let mut maximum = [[0.0; 3]; 3];
    let mut particles = [[0.0; 3]; 3];
    for c in 0..3 {
        let total: f64 = (0..3).map(|l| maximum_raw[l][c]).sum();
        for l in 0..3 {
            fractions[l][c] = maximum_raw[l][c] / total;
            minimum[l][c] = fractions[l][c] * grain.density_min[c];
            maximum[l][c] = maximum_raw[l][c] + minimum[l][c];
            let area = grain.agx_particle_area_um2 * grain.agx_particle_scale_layers[l] * grain.agx_particle_scale[c];
            particles[l][c] = pitch_um * pitch_um * fractions[l][c] / area;
        }
    }
    let mut out = ImageBuf::new(density.width, density.height);
    for c in 0..3 {
        let axis: Vec<f64> =
            film.curves.iter().map(|r| if film.positive { -r[c] } else { r[c] }).collect();
        let layer_curves: Vec<[f64; 3]> =
            film.layers.iter().map(|row| [row[0][c], row[1][c], row[2][c]]).collect();
        let channel: Vec<Scalar> = density.pixels().map(|px| px[c]).collect();
        let planes = particle_planes(
            &channel,
            w,
            &axis,
            &layer_curves,
            [minimum[0][c], minimum[1][c], minimum[2][c]],
            [maximum[0][c], maximum[1][c], maximum[2][c]],
            [particles[0][c], particles[1][c], particles[2][c]],
            grain.uniformity[c],
            film.positive,
            c,
        );
        let mut sum = vec![0.0 as Scalar; w * h];
        for (layer, plane) in planes.into_iter().enumerate() {
            let sigma = grain.blur_dye_clouds_um as f64 * (maximum[layer][c] / particles[layer][c]).sqrt();
            let plane = if 3.0 * sigma >= 0.5 {
                gaussian_blur_channel(&plane, density.width, density.height, sigma as f32)
            } else {
                plane
            };
            for (s, v) in sum.iter_mut().zip(plane) {
                *s += v;
            }
        }
        out.write_channel(c, &sum);
    }
    add_micro_structure(&mut out, grain.micro_structure, pitch_um);
    let dmin = grain.density_min;
    out.data.par_chunks_mut(3).for_each(|px| {
        for c in 0..3 {
            px[c] -= from_f64(dmin[c]);
        }
    });
    if grain.blur > 0.0 {
        blur_all(&mut out, grain.blur);
    }
    out
}

fn blur_all(img: &mut ImageBuf, sigma: f32) {
    for c in 0..3 {
        let channel: Vec<Scalar> = img.pixels().map(|px| px[c]).collect();
        let blurred = gaussian_blur_channel(&channel, img.width, img.height, sigma);
        img.write_channel(c, &blurred);
    }
}

/// Lognormal clumping of the grain (`add_micro_structure`): blur `micro[0]` um, spread `micro[1]` nm.
pub fn add_micro_structure(img: &mut ImageBuf, micro: [f32; 2], pitch_um: f64) {
    let mut planes: Vec<Vec<Scalar>> = (0..3).map(|c| img.pixels().map(|px| px[c]).collect()).collect();
    micro_planes(&mut planes, img.width, img.height, micro, pitch_um);
    for (c, plane) in planes.iter().enumerate() {
        img.write_channel(c, plane);
    }
}

/// Same, on separate channel planes (a black-and-white emulsion has one).
pub fn micro_planes(planes: &mut [Vec<Scalar>], width: u32, height: u32, micro: [f32; 2], pitch_um: f64) {
    let blur_px = micro[0] as f64 / pitch_um;
    let sigma = micro[1] as f64 * 0.001 / pitch_um;
    if sigma <= 0.05 {
        return;
    }
    // lognormal with mean 1 and standard deviation `sigma`
    let s2 = (1.0 + sigma * sigma).ln();
    let (mu, s) = (-s2 / 2.0, s2.sqrt());
    let w = width as usize;
    for (c, plane) in planes.iter_mut().enumerate() {
        let mut clump = vec![0.0 as Scalar; w * height as usize];
        clump.par_chunks_mut(w).enumerate().for_each(|(row, chunk)| {
            let mut rng = SmallRng::seed_from_u64((row as u64) * 7919 + (c as u64) * 104729 + 31337);
            let normal = Normal::new(0.0, 1.0).unwrap();
            for v in chunk.iter_mut() {
                *v = from_f64((mu + s * normal.sample(&mut rng)).exp());
            }
        });
        let clump = if blur_px > 0.4 { gaussian_blur_channel(&clump, width, height, blur_px as f32) } else { clump };
        for (v, k) in plane.iter_mut().zip(clump) {
            *v *= k;
        }
    }
}

/// Give all three dye layers the same grain, so the grain adds no colour speckle: the grain keeps
/// its per-channel average and the pixel-to-pixel part becomes one luminance-weighted value.
pub fn monochrome(sampled: &mut ImageBuf, density: &ImageBuf) {
    let n = (sampled.width as usize * sampled.height as usize) as f64;
    let mut offset = [0.0f64; 3];
    for (s, d) in sampled.data.chunks(3).zip(density.data.chunks(3)) {
        for c in 0..3 {
            offset[c] += (s[c] - d[c]) as f64;
        }
    }
    for o in offset.iter_mut() {
        *o /= n;
    }
    sampled.data.par_chunks_mut(3).zip(density.data.par_chunks(3)).for_each(|(s, d)| {
        let g = [s[0] as f64 - d[0] as f64 - offset[0], s[1] as f64 - d[1] as f64 - offset[1], s[2] as f64 - d[2] as f64 - offset[2]];
        let shared = g[0] * LUMA[0] + g[1] * LUMA[1] + g[2] * LUMA[2];
        for c in 0..3 {
            s[c] = from_f64(shared + offset[c] + d[c] as f64);
        }
    });
}

/// The multilayer grain as a GPU plan (same planning as `multilayer_grain`).
pub fn multilayer_gpu_plan(
    film: &FilmCurves,
    grain: &GrainParams,
    pitch_um: f64,
    monochrome: bool,
) -> spektrafilm_gpu::ZilarGrainGpu {
    use spektrafilm_gpu::{ZilarGrainChannel, ZilarGrainGpu, ZilarGrainSub, ZilarGrainVariant};
    let maximum_raw = nan_max_layers(&film.layers);
    let mut channels = Vec::new();
    for c in 0..3 {
        let total: f64 = (0..3).map(|l| maximum_raw[l][c]).sum();
        let axis: Vec<f32> = film
            .curves
            .iter()
            .map(|r| (if film.positive { -r[c] } else { r[c] }) as f32)
            .collect();
        let mut subs = Vec::new();
        for l in 0..3 {
            let fraction = maximum_raw[l][c] / total;
            let minimum = fraction * grain.density_min[c];
            let maximum = maximum_raw[l][c] + minimum;
            let area = grain.agx_particle_area_um2 * grain.agx_particle_scale_layers[l] * grain.agx_particle_scale[c];
            let particles = pitch_um * pitch_um * fraction / area;
            let od = maximum / particles;
            let sigma = grain.blur_dye_clouds_um as f64 * od.sqrt();
            subs.push(ZilarGrainSub {
                table: film.layers.iter().map(|row| row[l][c] as f32).collect(),
                min: minimum as f32,
                max: maximum as f32,
                particles: particles as f32,
                optical_density: od as f32,
                uniformity: grain.uniformity[c] as f32,
                blur_px: if 3.0 * sigma >= 0.5 { sigma as f32 } else { 0.0 },
            });
        }
        channels.push(ZilarGrainChannel { axis, subs });
    }
    let micro_sigma = grain.micro_structure[1] as f64 * 0.001 / pitch_um;
    ZilarGrainGpu {
        variant: ZilarGrainVariant::Multilayer,
        positive: film.positive,
        channels,
        micro: (micro_sigma > 0.05)
            .then(|| ((grain.micro_structure[0] as f64 / pitch_um) as f32, micro_sigma as f32)),
        grain_blur_px: if grain.blur > 0.0 { grain.blur } else { 0.0 },
        unsharp: None,
        density_min: [grain.density_min[0] as f32, grain.density_min[1] as f32, grain.density_min[2] as f32],
        monochrome,
    }
}
