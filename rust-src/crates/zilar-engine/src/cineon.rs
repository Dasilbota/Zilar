//! Cineon output: film density → spectral printing-density read → calibrated log curve →
//! colour matrix → Cineon code values. The calibration itself (a small wedge, once per
//! stock) stays with the caller; this is the per-pixel part.

use rayon::prelude::*;
use spektrafilm_math::image::ImageBuf;
use spektrafilm_math::precision::{from_f64, Scalar};

/// Everything the per-pixel conversion needs, all produced by the calibration.
pub struct CineonTables {
    /// Dye spectral density, one row per usable wavelength: `[n][3]`.
    pub dye: Vec<[f64; 3]>,
    /// Normalised print-paper sensitivity weights: `[n][3]`.
    pub weights: Vec<[f64; 3]>,
    /// Calibration wedge: density abscissas (non-decreasing) per channel, 561 rows.
    pub abscissas: Vec<[f64; 3]>,
    /// log10 of the positive for each wedge step, per channel.
    pub positive_log: Vec<[f64; 3]>,
    pub floor: f64,
    /// `positive @ matrix`: `matrix[i][j]`, row vector times matrix.
    pub matrix: [[f64; 3]; 3],
}

/// numpy.interp for increasing `xp` (clamped at both ends).
fn interp(x: f64, xp: &[[f64; 3]], fp: &[[f64; 3]], c: usize) -> f64 {
    let n = xp.len();
    if x.is_nan() {
        return f64::NAN;
    }
    if x <= xp[0][c] {
        return fp[0][c];
    }
    if x >= xp[n - 1][c] {
        return fp[n - 1][c];
    }
    // first index with xp > x
    let (mut lo, mut hi) = (0usize, n - 1);
    while hi - lo > 1 {
        let mid = (lo + hi) / 2;
        if xp[mid][c] <= x {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    let (x0, x1) = (xp[lo][c], xp[hi][c]);
    let (y0, y1) = (fp[lo][c], fp[hi][c]);
    let slope = (y1 - y0) / (x1 - x0);
    y0 + slope * (x - x0)
}

#[inline]
fn encode_linear(v: f64) -> f64 {
    let black = 10f64.powf((95.0 - 685.0) / 300.0);
    ((685.0 + 300.0 * (v.max(0.0) * (1.0 - black) + black).log10()) / 1023.0).clamp(0.0, 1.0)
}

/// Convert a CMY film-density image into Cineon code values (0..1).
pub fn encode(density: &ImageBuf, t: &CineonTables) -> ImageBuf {
    let mut out = vec![from_f64(0.0) as Scalar; density.data.len()];
    let ln10 = std::f64::consts::LN_10;
    out.par_chunks_exact_mut(3)
        .zip(density.data.par_chunks_exact(3))
        .for_each(|(o, d)| {
            let cmy = [d[0] as f64, d[1] as f64, d[2] as f64];
            let mut sum = [0.0f64; 3];
            for (dye, w) in t.dye.iter().zip(&t.weights) {
                let optical = cmy[0] * dye[0] + cmy[1] * dye[1] + cmy[2] * dye[2];
                let tr = (-optical * ln10).exp();
                sum[0] += tr * w[0];
                sum[1] += tr * w[1];
                sum[2] += tr * w[2];
            }
            let mut pos = [0.0f64; 3];
            for c in 0..3 {
                let read = -sum[c].max(1e-10).log10();
                let log_pos = interp(read, &t.abscissas, &t.positive_log, c);
                pos[c] = 10f64.powf(log_pos) - t.floor;
            }
            for j in 0..3 {
                let v = pos[0] * t.matrix[0][j] + pos[1] * t.matrix[1][j] + pos[2] * t.matrix[2][j];
                o[j] = from_f64(encode_linear(v));
            }
        });
    ImageBuf::from_data(density.width, density.height, out)
}
