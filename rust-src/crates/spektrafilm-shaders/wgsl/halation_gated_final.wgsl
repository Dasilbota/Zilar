// Final step of the highlight-gated halation, per channel:
//   result[c] += f[c] * halo[c] - moved[c] * source[c]
// where `halo` is the blurred gated source and `source` the gated light itself.
// With renormalisation f = a/(1+a) and moved = f, so the gated light is moved
// from where it was into the halo (energy preserving). Without it f = a and
// moved = 0 (the halo is simply added). Mirrors the gated branch of
// `apply_halation_um`.

struct Params {
    n_pixels: u32,
    _pad0: u32,
    _pad1: u32,
    _pad2: u32,
    f: vec4<f32>,     // .xyz per channel
    moved: vec4<f32>, // .xyz per channel
}

@group(0) @binding(0) var<uniform> params: Params;
@group(0) @binding(1) var<storage, read> halo: array<f32>;
@group(0) @binding(2) var<storage, read> source: array<f32>;
@group(0) @binding(3) var<storage, read_write> result: array<f32>;

@compute @workgroup_size(1024)
fn main(@builtin(global_invocation_id) gid: vec3<u32>) {
    let idx = gid.x;
    if idx >= params.n_pixels { return; }
    let base = idx * 3u;
    result[base]      = result[base]      + params.f.x * halo[base]      - params.moved.x * source[base];
    result[base + 1u] = result[base + 1u] + params.f.y * halo[base + 1u] - params.moved.y * source[base + 1u];
    result[base + 2u] = result[base + 2u] + params.f.z * halo[base + 2u] - params.moved.z * source[base + 2u];
}
