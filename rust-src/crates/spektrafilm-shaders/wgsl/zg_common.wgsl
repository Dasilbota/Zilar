// Zilar grain: shared prelude (indexing, random numbers, samplers).
// Parameters arrive as one 16-word block; floats are bit-cast.
struct Block { v: array<vec4<u32>, 4> }
fn pu(b: Block, i: u32) -> u32 { return b.v[i / 4u][i % 4u]; }
fn pf(b: Block, i: u32) -> f32 { return bitcast<f32>(pu(b, i)); }

const WG: u32 = 256u;
const GRID_X: u32 = 32768u;
fn lin_index(wid: vec3<u32>, lid: vec3<u32>) -> u32 { return (wid.y * GRID_X + wid.x) * WG + lid.x; }
fn block_index(wid: vec3<u32>) -> u32 { return wid.y * GRID_X + wid.x; }

fn pcg(v: u32) -> u32 {
    let s = v * 747796405u + 2891336453u;
    let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}

struct Xo { a: u32, b: u32, c: u32, d: u32 }
fn rotl(x: u32, k: u32) -> u32 { return (x << k) | (x >> (32u - k)); }
fn xo_next(s: ptr<function, Xo>) -> u32 {
    let r = rotl((*s).b * 5u, 7u) * 9u;
    let t = (*s).b << 9u;
    (*s).c = (*s).c ^ (*s).a;
    (*s).d = (*s).d ^ (*s).b;
    (*s).b = (*s).b ^ (*s).c;
    (*s).a = (*s).a ^ (*s).d;
    (*s).c = (*s).c ^ t;
    (*s).d = rotl((*s).d, 11u);
    return r;
}
// xoshiro128** seeded from (index, stream): distinct pairs give distinct 128-bit states.
fn xo_seed(idx: u32, stream: u32) -> Xo {
    var s: Xo;
    s.a = pcg(idx ^ 0x68E31DA4u);
    s.b = pcg(stream * 0x9E3779B1u + 0x1B873593u);
    s.c = pcg(s.a ^ (s.b + 0x85EBCA6Bu));
    s.d = pcg(s.c + s.a * 3u + 0xC2B2AE35u) | 1u;
    for (var i = 0u; i < 6u; i++) { xo_next(&s); }
    return s;
}
fn uf(s: ptr<function, Xo>) -> f32 {
    return (f32(xo_next(s) >> 8u) + 0.5) / 16777216.0;
}
fn nrm(s: ptr<function, Xo>) -> f32 {
    let u1 = uf(s);
    let u2 = uf(s);
    return sqrt(-2.0 * log(u1)) * cos(6.283185307 * u2);
}

// log(k!) by Stirling's series after shifting the argument above 8.
fn log_factorial(k: f32) -> f32 {
    var x = k + 1.0;
    var acc = 0.0;
    for (var i = 0; i < 8; i++) {
        if (x >= 8.0) { break; }
        acc += log(x);
        x += 1.0;
    }
    let ix = 1.0 / x;
    let ix2 = ix * ix;
    return (x - 0.5) * log(x) - x + 0.9189385332 + ix * (1.0 / 12.0 - ix2 * (1.0 / 360.0 - ix2 / 1260.0)) - acc;
}

fn poisson_knuth(s: ptr<function, Xo>, lam: f32) -> f32 {
    let limit = exp(-lam);
    var product = 1.0;
    var k = 0.0;
    for (var i = 0; i < 400; i++) {
        if (product <= limit) { break; }
        k += 1.0;
        product *= uf(s);
    }
    return k - 1.0;
}

// Exact Poisson: inversion-by-products below 10, Hormann's PTRS above.
fn poisson_exact(s: ptr<function, Xo>, lam: f32) -> f32 {
    if (lam <= 0.0) { return 0.0; }
    if (lam < 10.0) { return poisson_knuth(s, lam); }
    if (lam >= 50000.0) { return max(round(lam + sqrt(lam) * nrm(s)), 0.0); }
    let slam = sqrt(lam);
    let loglam = log(lam);
    let b = 0.931 + 2.53 * slam;
    let a = -0.059 + 0.02483 * b;
    let inv_alpha = 1.1239 + 1.1328 / (b - 3.4);
    let vr = 0.9277 - 3.6224 / (b - 2.0);
    for (var i = 0; i < 200; i++) {
        let u = uf(s) - 0.5;
        let v = uf(s);
        let us = 0.5 - abs(u);
        let k = floor((2.0 * a / us + b) * u + lam + 0.43);
        if (us >= 0.07 && v <= vr) { return k; }
        if (k < 0.0 || (us < 0.013 && v > us)) { continue; }
        if (log(v) + log(inv_alpha) - log(a / (us * us) + b) <= -lam + k * loglam - log_factorial(k)) { return k; }
    }
    return max(round(lam + slam * nrm(s)), 0.0);
}

// The per-film model's own samplers (same approximations as the CPU code).
fn poisson_fast(s: ptr<function, Xo>, lam: f32) -> f32 {
    if (lam <= 0.0) { return 0.0; }
    if (lam < 30.0) { return poisson_knuth(s, lam); }
    return max(round(lam + sqrt(lam) * nrm(s)), 0.0);
}

fn binomial_fast(s: ptr<function, Xo>, n: f32, p: f32) -> f32 {
    if (p <= 0.0) { return 0.0; }
    if (p >= 1.0) { return n; }
    let flipped = p > 0.5;
    var q = p;
    if (flipped) { q = 1.0 - p; }
    var count = 0.0;
    if (n < 25.0) {
        for (var i = 0; i < 25; i++) {
            if (f32(i) >= n) { break; }
            if (uf(s) < q) { count += 1.0; }
        }
    } else {
        let mean = n * q;
        let variance = n * q * (1.0 - q);
        if (variance > 10.0) {
            count = clamp(round(mean + sqrt(variance) * nrm(s)), 0.0, n);
        } else {
            let u = uf(s);
            var cdf = 0.0;
            // (1 - q)^n through a series for log(1 - q): 1 - q is not representable for tiny q
            var lq = log(1.0 - q);
            if (q < 0.01) { lq = -(q + q * q * 0.5 + q * q * q * 0.3333333); }
            var prob = exp(n * lq);
            var k = 0.0;
            var done = false;
            for (var i = 0; i < 400; i++) {
                if (k > n) { done = true; break; }
                cdf += prob;
                if (cdf >= u) { done = true; break; }
                if (k < n) { prob *= ((n - k) / (k + 1.0)) * (q / (1.0 - q)); }
                k += 1.0;
            }
            if (done) {
                count = min(k, n);
            } else {
                // single precision lost some probability mass: fall back to the mean
                count = round(n * q);
            }
        }
    }
    if (flipped) { return n - count; }
    return count;
}
