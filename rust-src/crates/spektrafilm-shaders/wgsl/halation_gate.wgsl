// Highlight gate for halation: dst[i,c] = x * w with x = src[i,c].
//
// `w` is a smooth step centred on the linear level `thr` (a number of stops
// below white), spread over `soft_ev` stops in log2 space; `soft_ev` 0 is a
// hard step. Mirrors `halation_gate` in spektrafilm-model/src/diffusion.rs:
// only the part of the light selected here is scattered into the halo.

struct Params {
    n_pixels: u32,
    soft_ev: f32,
    thr: f32,
    luma: u32,
}

@group(0) @binding(0) var<uniform> params: Params;
@group(0) @binding(1) var<storage, read> src: array<f32>;
@group(0) @binding(2) var<storage, read_write> dst: array<f32>;

// Weight of the light at a pixel. `level` is what the threshold is judged on: the channel itself, or the
// overall brightness of the pixel.
fn weight(level: f32) -> f32 {
    if level <= 0.0 { return 0.0; }
    var w: f32;
    if params.soft_ev <= 1e-6 {
        w = select(0.0, 1.0, level >= params.thr);
    } else {
        let u = clamp(log2(level / params.thr) / params.soft_ev + 0.5, 0.0, 1.0);
        w = u * u * (3.0 - 2.0 * u);
    }
    return w;
}

@compute @workgroup_size(1024)
fn main(@builtin(global_invocation_id) gid: vec3<u32>) {
    let idx = gid.x;
    if idx >= params.n_pixels { return; }
    let base = idx * 3u;
    let r = src[base];
    let g = src[base + 1u];
    let b = src[base + 2u];
    if params.luma != 0u {
        let w = weight(0.2126 * r + 0.7152 * g + 0.0722 * b);
        dst[base]      = r * w;
        dst[base + 1u] = g * w;
        dst[base + 2u] = b * w;
    } else {
        dst[base]      = r * weight(r);
        dst[base + 1u] = g * weight(g);
        dst[base + 2u] = b * weight(b);
    }
}
