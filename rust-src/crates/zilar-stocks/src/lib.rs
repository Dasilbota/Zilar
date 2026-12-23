//! Zilar's film stocks: the Negs and black-and-white families that ship with
//! the plugin, loaded next to the engine's own profiles.
//!
//! Port of `bridge/stock_data.py`. Zilar stores each of these as one JSON
//! record with an optional `development` block (curves at several developing
//! times); a requested time is interpolated linearly between the two nearest
//! entries. Black-and-white records keep three identical colour columns for the
//! Python engine; the Rust engine wants one channel, so they are collapsed here.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use spektrafilm_core::profile::{load_profile_by_name, profile_from_value, Profile};

type Res<T> = Result<T, String>;

const FILTERS_FILE: &str = "neutral_print_filters.json";

/// Shortest, longest and standard developing time of a stock, in minutes.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DevelopmentRange {
    pub shortest: f64,
    pub longest: f64,
    pub standard: f64,
}

pub struct Library {
    engine_data: PathBuf,
    records: BTreeMap<String, Value>,
    negs: Vec<String>,
    bw: Vec<String>,
}

impl Library {
    /// `assets` is Zilar's `assets` folder; `engine_data` the engine's data folder.
    pub fn open(assets: &Path, engine_data: &Path) -> Res<Self> {
        let mut records = BTreeMap::new();
        let mut negs = Vec::new();
        let mut bw = Vec::new();
        for (folder, names) in [("stocks-negs", &mut negs), ("stocks-bw", &mut bw)] {
            let dir = assets.join(folder);
            let Ok(entries) = std::fs::read_dir(&dir) else { continue };
            let mut files: Vec<PathBuf> = entries
                .filter_map(|e| e.ok().map(|e| e.path()))
                .filter(|p| p.extension().is_some_and(|x| x == "json"))
                .filter(|p| p.file_name().is_some_and(|n| n != FILTERS_FILE))
                .collect();
            files.sort();
            for path in files {
                let text = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
                let value: Value = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?;
                let name = path.file_stem().unwrap().to_string_lossy().to_string();
                names.push(name.clone());
                records.insert(name, value);
            }
        }
        Ok(Self { engine_data: engine_data.to_path_buf(), records, negs, bw })
    }

    pub fn is_zilar_stock(&self, name: &str) -> bool {
        self.records.contains_key(name)
    }
    pub fn is_negs(&self, name: &str) -> bool {
        self.negs.iter().any(|n| n == name)
    }
    /// True when the stock's record carries `"dir_couplers": "off"`: its curves already are the final densities
    /// and the engine's coupler compensation would distort them.
    pub fn couplers_off(&self, name: &str) -> bool {
        self.records.get(name).and_then(|r| r.get("dir_couplers")).and_then(Value::as_str) == Some("off")
    }
    pub fn is_bw(&self, name: &str) -> bool {
        self.bw.iter().any(|n| n == name)
    }

    /// Developing-time range, or `None` when the stock has a single curve.
    pub fn development_range(&self, name: &str) -> Option<DevelopmentRange> {
        let block = self.records.get(name)?.get("development")?;
        let times = floats(block.get("times")?);
        let standard = *times.get(block.get("default")?.as_u64()? as usize)?;
        Some(DevelopmentRange {
            shortest: times.iter().cloned().fold(f64::INFINITY, f64::min),
            longest: times.iter().cloned().fold(f64::NEG_INFINITY, f64::max),
            standard,
        })
    }

    /// Load a stock; `development_minutes` of 0 means the standard time.
    pub fn load(&self, name: &str, development_minutes: f64) -> Res<Profile> {
        let Some(record) = self.records.get(name) else {
            return load_profile_by_name(&self.engine_data, name).map_err(|e| e.to_string());
        };
        let mut record = record.clone();
        if development_minutes > 0.0 && record.get("development").is_some() {
            record = at_development_time(&record, development_minutes)?;
        }
        if let Some(base) = record.get("derived_from").and_then(Value::as_str) {
            // Same data as an engine stock, with its own descriptive fields.
            let mut value = profile_value(&self.engine_data, base)?;
            if let Some(info) = record.get("info").and_then(Value::as_object) {
                for (k, v) in info {
                    value["info"][k] = v.clone();
                }
            }
            value["info"]["stock"] = json!(name);
            return profile_from_value(value, name).map_err(|e| e.to_string());
        }
        let mut value = record;
        value.as_object_mut().map(|o| o.remove("development"));
        if value["info"]["channel_model"] == "bw" {
            collapse_to_one_channel(&mut value);
        }
        profile_from_value(value, name).map_err(|e| e.to_string())
    }

    /// Neutral print filter table: the engine's, with Zilar's stocks merged over it.
    /// Returns the JSON text to place at `<data>/filters/neutral_print_filters.json`.
    pub fn merged_neutral_filters(&self, assets: Option<&Path>) -> Res<Value> {
        let path = self.engine_data.join("filters").join(FILTERS_FILE);
        let mut table: Value = match std::fs::read_to_string(&path) {
            Ok(text) => serde_json::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?,
            Err(_) => json!({}),
        };
        for folder in ["stocks-negs", "stocks-bw"] {
            let Some(assets) = assets else { break };
            let file = assets.join(folder).join(FILTERS_FILE);
            let Ok(text) = std::fs::read_to_string(&file) else { continue };
            let own: Value = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", file.display()))?;
            for (paper, lights) in own.as_object().into_iter().flatten() {
                for (light, films) in lights.as_object().into_iter().flatten() {
                    for (film, cmy) in films.as_object().into_iter().flatten() {
                        table[paper][light][film] = cmy.clone();
                    }
                }
            }
        }
        Ok(table)
    }
}

fn profile_value(engine_data: &Path, stock: &str) -> Res<Value> {
    let path = engine_data.join("profiles").join(format!("{stock}.json"));
    let text = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    serde_json::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))
}

fn floats(value: &Value) -> Vec<f64> {
    value.as_array().map(|a| a.iter().map(|v| v.as_f64().unwrap_or(f64::NAN)).collect()).unwrap_or_default()
}

/// Linear mix of rows `lo` and `hi` of an array whose first axis is the developing time.
fn mix(value: &Value, lo: usize, hi: usize, w: f64) -> Value {
    fn go(a: &Value, b: &Value, w: f64) -> Value {
        match (a, b) {
            (Value::Array(x), Value::Array(y)) => Value::Array(x.iter().zip(y).map(|(p, q)| go(p, q, w)).collect()),
            _ => match (a.as_f64(), b.as_f64()) {
                (Some(p), Some(q)) => json!((1.0 - w) * p + w * q),
                _ => a.clone(), // null stays null
            },
        }
    }
    go(&value[lo], &value[hi], w)
}

/// A copy of the record with its curves at `minutes`, as `_at_development_time` does.
fn at_development_time(record: &Value, minutes: f64) -> Res<Value> {
    let block = &record["development"];
    let times = floats(&block["times"]);
    if times.len() < 2 {
        return Ok(record.clone());
    }
    let (min, max) = (times[0], times[times.len() - 1]);
    let t = minutes.clamp(min, max);
    let hi = times.iter().position(|&x| x >= t).unwrap_or(times.len() - 1).clamp(1, times.len() - 1);
    let lo = hi - 1;
    let w = (t - times[lo]) / (times[hi] - times[lo]);

    let curves = mix(&block["curves"], lo, hi, w); // [256]
    let layers = mix(&block["layers"], lo, hi, w); // [256][3]
    let base = mix(&block["base_density"], lo, hi, w);
    let model = |k: &str| mix(&block["model"][k], lo, hi, w);
    let tile3 = |row: Value| json!([row.clone(), row.clone(), row]);

    let mut data = record["data"].clone();
    data["density_curves"] = Value::Array(
        curves.as_array().unwrap().iter().map(|c| json!([c, c, c])).collect(),
    );
    data["density_curves_layers"] = Value::Array(
        layers.as_array().unwrap().iter()
            .map(|row| Value::Array(row.as_array().unwrap().iter().map(|v| json!([v, v, v])).collect()))
            .collect(),
    );
    data["base_density"] = base;
    data["density_curves_model"] = json!({
        "model_type": "cdfs",
        "centers": tile3(model("centers")),
        "amplitudes": tile3(model("amplitudes")),
        "sigmas": tile3(model("sigmas")),
    });
    let mut out = record.clone();
    out["data"] = data;
    Ok(out)
}

/// Keep channel 0 of every per-channel array and shape the data as one developing time,
/// the layout the Rust engine expects for black-and-white stocks.
fn collapse_to_one_channel(value: &mut Value) {
    fn column(value: &Value) -> Value {
        Value::Array(value.as_array().into_iter().flatten().map(|row| json!([row[0].clone()])).collect())
    }
    let data = &mut value["data"];
    for key in ["log_sensitivity", "density_curves"] {
        data[key] = column(&data[key]);
    }
    // The three Python columns each hold a third of the dye density; the one Rust channel holds all of it.
    data["channel_density"] = Value::Array(
        data["channel_density"].as_array().into_iter().flatten()
            .map(|row| {
                let cells: Vec<Option<f64>> = row.as_array().unwrap().iter().map(Value::as_f64).collect();
                match cells.iter().copied().collect::<Option<Vec<f64>>>() {
                    Some(v) => json!([v.iter().sum::<f64>()]),
                    None => json!([Value::Null]),
                }
            })
            .collect(),
    );
    // density_curves_layers: [exposure][sublayer][channel] -> [exposure][sublayer][time]
    data["density_curves_layers"] = Value::Array(
        data["density_curves_layers"].as_array().into_iter().flatten()
            .map(|row| Value::Array(row.as_array().unwrap().iter().map(|s| json!([s[0].clone()])).collect()))
            .collect(),
    );
    // base_density: [wavelength] -> [wavelength][time]
    data["base_density"] = Value::Array(
        data["base_density"].as_array().into_iter().flatten().map(|v| json!([v])).collect(),
    );
    let model = &mut data["density_curves_model"];
    if model.is_object() {
        for key in ["centers", "amplitudes", "sigmas"] {
            if let Some(first) = model[key].get(0).cloned() {
                model[key] = json!([first]);
            }
        }
    }
}
