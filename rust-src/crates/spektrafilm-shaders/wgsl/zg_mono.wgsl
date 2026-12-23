// Monochrome grain: keep each channel's mean, share one luminance-weighted fluctuation.
// Slots: 0 n, 4..6 luma weights (floats). res holds the summed (sampled - density) per channel.
@group(0) @binding(0) var<uniform> blk: Block;
@group(0) @binding(1) var<storage, read> samp: array<f32>;
@group(0) @binding(2) var<storage, read_write> dens: array<f32>;
@group(0) @binding(3) var<storage, read> res: array<f32>;

@compute @workgroup_size(256)
fn main(@builtin(workgroup_id) wid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {
    let idx = lin_index(wid, lid);
    let n = pu(blk, 0u);
    if (idx >= n) { return; }
    let off = vec3<f32>(res[0], res[1], res[2]) / f32(n);
    let luma = vec3<f32>(pf(blk, 4u), pf(blk, 5u), pf(blk, 6u));
    let d = vec3<f32>(dens[idx * 3u], dens[idx * 3u + 1u], dens[idx * 3u + 2u]);
    let s = vec3<f32>(samp[idx * 3u], samp[idx * 3u + 1u], samp[idx * 3u + 2u]);
    let lum_part = dot(s - d - off, luma);
    dens[idx * 3u] = lum_part + off.x + d.x;
    dens[idx * 3u + 1u] = lum_part + off.y + d.y;
    dens[idx * 3u + 2u] = lum_part + off.z + d.z;
}
