use std::path::Path;
use zilar_engine::*;
use zilar_recipe::{parse_recipe, Options};
use zilar_stocks::Library;
use spektrafilm_math::image::ImageBuf;

fn stats(img: &ImageBuf, c: usize, x0: usize, x1: usize) -> (f64, f64, f64, f64) {
    let w = img.width as usize;
    let h = img.height as usize;
    let mut v = Vec::new();
    for y in 0..h {
        for x in x0..x1 {
            v.push(img.data[(y * w + x) * 3 + c] as f64);
        }
    }
    let n = v.len() as f64;
    let m = v.iter().sum::<f64>() / n;
    let var = v.iter().map(|a| (a - m) * (a - m)).sum::<f64>() / n;
    let sd = var.sqrt();
    let sk = v.iter().map(|a| ((a - m) / sd).powi(3)).sum::<f64>() / n;
    let mut ac = 0.0;
    for y in 0..h {
        for x in x0..x1 - 1 {
            ac += (img.data[(y * w + x) * 3 + c] as f64 - m) * (img.data[(y * w + x + 1) * 3 + c] as f64 - m);
        }
    }
    (m, sd, sk, ac / (n * var))
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    // graintest <assets> <film> <recipe-json> [pitch_um]
    let assets = Path::new(&a[1]);
    let engine_dir = Path::new("data");
    let lib = Library::open(assets, engine_dir).unwrap();
    let dir = prepare_data_dir(&lib, assets, engine_dir, Path::new("/tmp/zilar-data"), &a[2], "kodak_portra_endura").unwrap();
    let (phys, _) = parse_recipe(&serde_json::from_str(&a[3]).unwrap()).unwrap();
    let options = Options::default();
    let presets = zilar_engine::presets::GrainPresets::open(assets).unwrap();
    let engine = build_engine(&lib, &a[2], "kodak_portra_endura", &phys, &options, &presets, &dir).unwrap();
    let backend = spektrafilm_gpu::select_backend();
    let pitch: f64 = a.get(4).and_then(|s| s.parse().ok()).unwrap_or(14.58);
    let range = engine.density_range();
    let custom: Option<Vec<f64>> = std::env::var("GT_DENS").ok().map(|v| v.split(',').map(|x| x.parse().unwrap()).collect());
    let bands = custom.as_ref().map(|c| c.len()).unwrap_or(24);
    let bw = 100usize;
    let (w, h) = (bands * bw, 700usize);
    let mut d = ImageBuf::new(w as u32, h as u32);
    for y in 0..h {
        for b in 0..bands {
            let t = (b as f64 + 0.5) / bands as f64;
            for x in 0..bw {
                for c in 0..3 {
                    let v = match &custom { Some(cv) => cv[b], None => range[c].0 + t * (range[c].1 - range[c].0) };
                    d.data[(y * w + b * bw + x) * 3 + c] = v as _;
                }
            }
        }
    }
    let (cpu, gpu) = engine.grain_probe(&d, pitch, backend.as_ref());
    let gpu = gpu.expect("backend has no GPU grain");
    println!("band density | mean cpu/gpu | sd cpu/gpu (ratio) | skew cpu/gpu | ac1 cpu/gpu   (channel 1)");
    for b in 0..bands {
        let (x0, x1) = (b * bw + 8, (b + 1) * bw - 8);
        let s = stats(&cpu, 1, x0, x1);
        let g = stats(&gpu, 1, x0, x1);
        let dd = d.data[(b * bw) * 3 + 1];
        println!("{b:2} {dd:6.3} | {:7.4}/{:7.4} | {:.4}/{:.4} ({:.3}) | {:+.2}/{:+.2} | {:.3}/{:.3}", s.0, g.0, s.1, g.1, g.1 / s.1, s.2, g.2, s.3, g.3);
    }
}
