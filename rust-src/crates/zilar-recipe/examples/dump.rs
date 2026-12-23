use std::path::Path;
use spektrafilm_core::profile::load_profile_by_name;
use zilar_recipe::{make_params, parse_recipe, Options};

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let (film, paper, rec, preview) = (&a[1], &a[2], &a[3], a[4] == "1");
    let data = Path::new("data");
    let mut f = load_profile_by_name(data, film).unwrap();
    let p = load_profile_by_name(data, paper).unwrap();
    let (phys, _post) = parse_recipe(&serde_json::from_str(rec).unwrap()).unwrap();
    let params = make_params(&mut f, &p, &phys, &Options { preview, ..Default::default() }).unwrap();
    println!("{}", serde_json::to_string(&params).unwrap());
}
