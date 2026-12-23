use std::path::Path;
use zilar_engine::*;
use zilar_recipe::{parse_recipe, Options};
use zilar_stocks::Library;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    // render <assets> <film> <paper> <recipe-json> <in> <out.tif> [preview]
    let assets = Path::new(&a[1]);
    let engine = Path::new("data");
    let lib = Library::open(assets, engine).unwrap();
    let dir = prepare_data_dir(&lib, assets, engine, Path::new("/tmp/zilar-data"), &a[2], &a[3]).unwrap();
    let (phys, _post) = parse_recipe(&serde_json::from_str(&a[4]).unwrap()).unwrap();
    let options = Options { preview: a.get(7).is_some_and(|s| s == "1"), ..Default::default() };
    let presets = zilar_engine::presets::GrainPresets::open(assets).unwrap();
    let engine = build_engine(&lib, &a[2], &a[3], &phys, &options, &presets, &dir).unwrap();
    let backend = spektrafilm_gpu::select_backend();
    let mut img = load_image(Path::new(&a[5])).unwrap();
    decode_input(&mut img, &options.input_space);
    let t = std::time::Instant::now();
    let out = engine.process(img, backend.as_ref());
    eprintln!("pipeline {} ms", t.elapsed().as_millis());
    save_tiff16(&out, Path::new(&a[6])).unwrap();
}
