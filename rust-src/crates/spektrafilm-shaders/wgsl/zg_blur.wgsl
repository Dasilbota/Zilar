// One separable pass over a single-channel plane. Slots: 0 w, 1 h, 2 radius, 3 horizontal.
@group(0) @binding(0) var<uniform> blk: Block;
@group(0) @binding(1) var<storage, read> src: array<f32>;
@group(0) @binding(2) var<storage, read> kern: array<f32>;
@group(0) @binding(3) var<storage, read_write> dst: array<f32>;

@compute @workgroup_size(256)
fn main(@builtin(workgroup_id) wid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {
    let idx = lin_index(wid, lid);
    let w = pu(blk, 0u);
    let h = pu(blk, 1u);
    if (idx >= w * h) { return; }
    let x = i32(idx % w);
    let y = i32(idx / w);
    let r = i32(pu(blk, 2u));
    var sum = 0.0;
    if (pu(blk, 3u) != 0u) {
        for (var k = -r; k <= r; k++) {
            let sx = clamp(x + k, 0, i32(w) - 1);
            sum += kern[u32(k + r)] * src[u32(y) * w + u32(sx)];
        }
    } else {
        for (var k = -r; k <= r; k++) {
            let sy = clamp(y + k, 0, i32(h) - 1);
            sum += kern[u32(k + r)] * src[u32(sy) * w + u32(x)];
        }
    }
    dst[idx] = sum;
}
