use std::path::Path;
use zilar_recipe::{make_params, parse_recipe, Options};
use zilar_stocks::Library;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    // dump <assets> <film> <paper> <recipe-json> <preview 0|1>
    let lib = Library::open(Path::new(&a[1]), Path::new("data")).unwrap();
    let (phys, _) = parse_recipe(&serde_json::from_str(&a[4]).unwrap()).unwrap();
    let mut f = lib.load(&a[2], phys.dev_time).unwrap();
    let p = lib.load(&a[3], 0.0).unwrap();
    let params = make_params(&mut f, &p, &phys, &Options { preview: a[5] == "1", ..Default::default() }).unwrap();
    println!("{}", serde_json::to_string(&params).unwrap());
}
