// Slots: 0 w, 1 h, 2 variant (0 per-film, 1 multilayer), 3 positive, 4 n_axis, 5 channel,
// 6 stream, 8 min, 9 max, 10 particles, 11 optical density, 12 uniformity.
@group(0) @binding(0) var<uniform> blk: Block;
@group(0) @binding(1) var<storage, read> dens: array<f32>;
@group(0) @binding(2) var<storage, read> axis: array<f32>;
@group(0) @binding(3) var<storage, read> table: array<f32>;
@group(0) @binding(4) var<storage, read_write> outp: array<f32>;

@compute @workgroup_size(256)
fn main(@builtin(workgroup_id) wid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {
    let idx = lin_index(wid, lid);
    let n = pu(blk, 0u) * pu(blk, 1u);
    if (idx >= n) { return; }
    let n_axis = pu(blk, 4u);
    let channel = pu(blk, 5u);
    let d = dens[idx * 3u + channel];
    var x = d;
    if (pu(blk, 3u) != 0u) { x = -d; }
    let last = n_axis - 1u;
    var value = table[0];
    if (x >= axis[last]) {
        value = table[last];
    } else if (x > axis[0]) {
        // first index whose axis value is above x
        var lo = 0u;
        var hi = last;
        for (var i = 0; i < 24; i++) {
            if (hi - lo <= 1u) { break; }
            let mid = (lo + hi) / 2u;
            if (axis[mid] <= x) { lo = mid; } else { hi = mid; }
        }
        let f = (x - axis[lo]) / (axis[lo + 1u] - axis[lo]);
        value = table[lo] + f * (table[lo + 1u] - table[lo]);
    }
    let minl = pf(blk, 8u);
    let dmax = pf(blk, 9u);
    let particles = pf(blk, 10u);
    let od = pf(blk, 11u);
    let unif = pf(blk, 12u);
    let p = clamp((value + minl) / dmax, 1e-6, 1.0 - 1e-6);
    let sat = 1.0 - p * unif * (1.0 - 1e-6);
    var rng = xo_seed(idx, pu(blk, 6u));
    var count = 0.0;
    if (pu(blk, 2u) == 0u) {
        let seeds = poisson_fast(&rng, particles / sat);
        count = binomial_fast(&rng, seeds, p);
    } else {
        count = poisson_exact(&rng, particles * p / sat);
    }
    outp[idx] = count * od * sat;
}
