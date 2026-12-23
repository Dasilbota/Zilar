//! Per-film grain presets (`assets/grain-presets.toml`, `assets/grain-new.json`).
//!
//! Port of `bridge/grain_presets.py`.

use std::collections::HashMap;
use std::path::Path;

use serde_json::Value;
use zilar_recipe::Physical;

use crate::new_grain::NewGrain;

const REFERENCE_RMS: f64 = 10.5; // fitted to the newer engine on negatives
const REFERENCE_RMS_SLIDE: f64 = 18.5; // and on slides
const LOWEST: f64 = 0.2;
const HIGHEST: f64 = 3.0;

pub struct GrainPresets {
    rms: HashMap<String, f64>,
    new_table: serde_json::Map<String, Value>,
}

impl GrainPresets {
    pub fn open(assets: &Path) -> Result<Self, String> {
        let text = std::fs::read_to_string(assets.join("grain-presets.toml")).map_err(|e| e.to_string())?;
        let table: toml::Table = text.parse().map_err(|e: toml::de::Error| e.to_string())?;
        let mut rms = HashMap::new();
        for (film, entry) in &table {
            if let Some(values) = entry.get("rms_granularity").and_then(|v| v.as_array()) {
                let nums: Vec<f64> = values.iter().filter_map(|v| v.as_float().or(v.as_integer().map(|i| i as f64))).collect();
                if !nums.is_empty() {
                    rms.insert(film.clone(), nums.iter().sum::<f64>() / nums.len() as f64);
                }
            }
        }
        let text = std::fs::read_to_string(assets.join("grain-new.json")).map_err(|e| e.to_string())?;
        let new_table = serde_json::from_str::<Value>(&text)
            .map_err(|e| e.to_string())?
            .as_object()
            .cloned()
            .ok_or("grain-new.json is not an object")?;
        Ok(Self { rms, new_table })
    }

    /// Grain amplitude multiplier for a film (1.0 when it has no preset or is black and white).
    pub fn factor(&self, film: &str, positive: bool, bw: bool) -> f64 {
        let key = film.strip_prefix("negs_").unwrap_or(film);
        match self.rms.get(key) {
            Some(&value) if value != 0.0 && !bw => {
                (value / if positive { REFERENCE_RMS_SLIDE } else { REFERENCE_RMS }).clamp(LOWEST, HIGHEST)
            }
            _ => 1.0,
        }
    }

    /// Settings for the newer engine's grain model, or `None` when the film has no entry.
    pub fn new_grain(&self, film: &str, p: &Physical) -> Option<NewGrain> {
        let key = if film.starts_with("negs_") && !self.new_table.contains_key(film) {
            &film["negs_".len()..]
        } else {
            film
        };
        let row = self.new_table.get(key)?;
        let list = |k: &str| -> Vec<f64> {
            row[k].as_array().map(|a| a.iter().filter_map(Value::as_f64).collect()).unwrap_or_default()
        };
        let mono = p.grain_mono;
        let sizes = if mono { [1.0; 3] } else { [p.g_size_r, p.g_size_g, p.g_size_b] };
        let rms_row = list("rms");
        let rms: Vec<f64> = rms_row.iter().enumerate().map(|(i, v)| v * p.grain * sizes[i.min(2)]).collect();
        let sub = list("sublayers");
        let factors = [p.g_layer_1, p.g_layer_2, p.g_layer_3];
        let layers: Vec<f64> = sub.iter().enumerate().map(|(i, v)| v * factors[i.min(2)]).collect();
        let uniformity: Vec<f64> =
            list("uniformity").iter().map(|v| (1.0 - (1.0 - v) * p.g_nonuni).clamp(0.0, 1.0)).collect();
        let micro_row = list("micro");
        Some(NewGrain {
            bw: row["bw"].as_bool().unwrap_or(false),
            rms_granularity: rms,
            particle_scale_sublayers: layers,
            density_min: list("density_min").iter().map(|v| v * p.g_dmin).collect(),
            uniformity,
            blur: row["blur"].as_f64().unwrap_or(0.0) * p.g_blur,
            blur_dye_clouds_um: row["cloud"].as_f64().unwrap_or(0.0) * p.g_cloud,
            micro_structure: [micro_row[0] * p.g_micro_sigma, micro_row[1] * p.g_micro_clump],
            usm_sigma: row["usm_sigma"].as_f64().unwrap_or(0.0) * p.g_usm_sigma,
            usm_amount: row["usm_amount"].as_f64().unwrap_or(0.0) * p.g_usm_amount,
            sublayers: p.grain_sublayers,
        })
    }
}
