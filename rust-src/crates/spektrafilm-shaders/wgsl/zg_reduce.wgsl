// Block partial sums and their final reduction.
// mode 0 (usm):  a = d, b = blur(d): a := d^(1+amt) / blur^amt, partial = (sum d, sum out)
//   slots: 0 n, 1 mode, 2 amount
// mode 1 (mono sums): a = sampled (3ch), b = density (3ch): partial = sum over (a - b) per channel
//   slots: 0 n
// mode 2 (final): reads partial (m blocks x 4), writes res[0..4]; slots: 0 m
@group(0) @binding(0) var<uniform> blk: Block;
@group(0) @binding(1) var<storage, read_write> a: array<f32>;
@group(0) @binding(2) var<storage, read> b: array<f32>;
@group(0) @binding(3) var<storage, read_write> partial: array<vec4<f32>>;
@group(0) @binding(4) var<storage, read_write> res: array<f32>;

var<workgroup> sh: array<vec4<f32>, 256>;

@compute @workgroup_size(256)
fn main(@builtin(workgroup_id) wid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {
    let mode = pu(blk, 1u);
    var acc = vec4<f32>(0.0);
    if (mode == 2u) {
        let m = pu(blk, 0u);
        for (var i = lid.x; i < m; i += WG) { acc += partial[i]; }
    } else {
        let idx = lin_index(wid, lid);
        let n = pu(blk, 0u);
        if (idx < n) {
            if (mode == 0u) {
                let amt = pf(blk, 2u);
                let d = a[idx];
                var o = 0.0;
                if (d > 0.0) {
                    o = pow(max(d, 1e-6), 1.0 + amt) / pow(max(b[idx], 1e-6), amt);
                }
                a[idx] = o;
                acc = vec4<f32>(d, o, 0.0, 0.0);
            } else if (mode == 1u) {
                acc = vec4<f32>(a[idx * 3u] - b[idx * 3u], a[idx * 3u + 1u] - b[idx * 3u + 1u], a[idx * 3u + 2u] - b[idx * 3u + 2u], 0.0);
            }
        }
    }
    sh[lid.x] = acc;
    workgroupBarrier();
    for (var s = 128u; s > 0u; s = s >> 1u) {
        if (lid.x < s) { sh[lid.x] = sh[lid.x] + sh[lid.x + s]; }
        workgroupBarrier();
    }
    if (lid.x == 0u) {
        if (mode == 2u) {
            res[0] = sh[0].x; res[1] = sh[0].y; res[2] = sh[0].z; res[3] = sh[0].w;
        } else {
            partial[block_index(wid)] = sh[0];
        }
    }
}
