use std::fs;
use zilar_post::{grade, prep, space::Space, Rgb};

// apply <prep|grade|place|silver> in.f32 width height recipe.json space out.f32
fn main() {
    let a: Vec<String> = std::env::args().collect();
    let bytes = fs::read(&a[2]).unwrap();
    let data: Vec<f32> = bytes.chunks(4).map(|c| f32::from_le_bytes([c[0], c[1], c[2], c[3]])).collect();
    let rgb = Rgb { width: a[3].parse().unwrap(), height: a[4].parse().unwrap(), data };
    let raw: serde_json::Value = serde_json::from_str(&fs::read_to_string(&a[5]).unwrap()).unwrap();
    let (_, post) = zilar_recipe::parse_recipe(&raw).unwrap();
    let space = Space::from_name(&a[6]).unwrap();
    let t = std::time::Instant::now();
    let out = match a[1].as_str() {
        "prep" => prep::apply(&rgb, &post.prep, space).unwrap(),
        "grade" => grade::grade(&rgb, &post, space),
        "place" => grade::placement(&rgb, &post, space),
        _ => grade::silver(&rgb, space),
    };
    eprintln!("{:?}", t.elapsed());
    let mut b = Vec::new();
    for v in out.data {
        b.extend_from_slice(&v.to_le_bytes());
    }
    fs::write(&a[7], b).unwrap();
}
