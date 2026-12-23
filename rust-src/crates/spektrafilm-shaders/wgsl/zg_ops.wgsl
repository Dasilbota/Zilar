// Element-wise helpers. Slots: 0 n, 1 op, then per-op values.
//   op 0: a += b          op 1: a *= b
//   op 2: a = max(a, 0)   op 3: clump a = exp(mu + s z)   [2 stream, 4 mu, 5 s]
//   op 4: a *= (res[0] / res[1])  (mass renormalisation; res[1] <= 0 leaves a alone)
//   op 6: a (3ch interleaved) channels clamped to [lo, hi]  [4..6 lo, 7..9 hi as floats]
//   op 5: out(3ch)[i*3+c] = a - dmin  [2 channel, 3 replicate, 4 dmin]
@group(0) @binding(0) var<uniform> blk: Block;
@group(0) @binding(1) var<storage, read_write> a: array<f32>;
@group(0) @binding(2) var<storage, read> b: array<f32>;
@group(0) @binding(3) var<storage, read> res: array<f32>;
@group(0) @binding(4) var<storage, read_write> out3: array<f32>;

@compute @workgroup_size(256)
fn main(@builtin(workgroup_id) wid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {
    let idx = lin_index(wid, lid);
    if (idx >= pu(blk, 0u)) { return; }
    let op = pu(blk, 1u);
    if (op == 0u) { a[idx] = a[idx] + b[idx]; }
    else if (op == 1u) { a[idx] = a[idx] * b[idx]; }
    else if (op == 2u) { a[idx] = max(a[idx], 0.0); }
    else if (op == 3u) {
        var rng = xo_seed(idx, pu(blk, 2u));
        a[idx] = exp(pf(blk, 4u) + pf(blk, 5u) * nrm(&rng));
    } else if (op == 4u) {
        if (res[1] > 0.0) { a[idx] = a[idx] * (res[0] / res[1]); }
    } else if (op == 6u) {
        for (var c = 0u; c < 3u; c++) {
            a[idx * 3u + c] = clamp(a[idx * 3u + c], pf(blk, 4u + c), pf(blk, 7u + c));
        }
    } else if (op == 5u) {
        let v = a[idx] - pf(blk, 4u);
        if (pu(blk, 3u) != 0u) {
            out3[idx * 3u] = v; out3[idx * 3u + 1u] = v; out3[idx * 3u + 2u] = v;
        } else {
            out3[idx * 3u + pu(blk, 2u)] = v;
        }
    }
}
