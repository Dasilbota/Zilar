//! Zilar's rendering engine: stocks + recipe + the spektrafilm pipeline.

use std::path::{Path, PathBuf};

use spektrafilm_core::params::RuntimeParams;
use spektrafilm_core::pipeline::Pipeline;
use spektrafilm_math::image::ImageBuf;
use zilar_recipe::{make_params, Options, Physical};
use zilar_stocks::Library;

pub mod cineon;
pub mod grain;
pub mod new_grain;
pub mod presets;

pub use zilar_recipe;
pub use zilar_stocks;

type Res<T> = Result<T, String>;

/// Engine data folder as the pipeline wants it: the engine's colour tables plus a neutral
/// print filter table that includes Zilar's own stocks. Built once, reused afterwards.
///
/// Like Python, Zilar's own filter tables only apply when the film or the paper is one of Zilar's
/// stocks; any other pair keeps the engine's table untouched.
pub fn prepare_data_dir(
    library: &Library,
    assets: &Path,
    engine_data: &Path,
    target: &Path,
    film: &str,
    paper: &str,
) -> Res<PathBuf> {
    let own = library.is_zilar_stock(film) || library.is_zilar_stock(paper);
    let target = &target.join(if own { "zilar" } else { "engine" });
    let filters = target.join("filters");
    std::fs::create_dir_all(&filters).map_err(|e| e.to_string())?;
    let table = if own {
        library.merged_neutral_filters(Some(assets))?
    } else {
        library.merged_neutral_filters(None)?
    };
    std::fs::write(
        filters.join("neutral_print_filters.json"),
        serde_json::to_vec(&table).map_err(|e| e.to_string())?,
    )
    .map_err(|e| e.to_string())?;
    let luts = target.join("luts");
    if !luts.exists() {
        let source = engine_data.join("luts").canonicalize().map_err(|e| e.to_string())?;
        // a dangling link from an earlier run is replaced
        let _ = std::fs::remove_file(&luts);
        link_or_copy(&source, &luts)?;
    }
    Ok(target.to_path_buf())
}

fn link_or_copy(from: &Path, to: &Path) -> Res<()> {
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(from, to).map_err(|e| e.to_string())
    }
    #[cfg(not(unix))]
    {
        fn copy_tree(from: &Path, to: &Path) -> Res<()> {
            std::fs::create_dir_all(to).map_err(|e| e.to_string())?;
            for entry in std::fs::read_dir(from).map_err(|e| e.to_string())? {
                let entry = entry.map_err(|e| e.to_string())?;
                let target = to.join(entry.file_name());
                if entry.file_type().map_err(|e| e.to_string())?.is_dir() {
                    copy_tree(&entry.path(), &target)?;
                } else {
                    std::fs::copy(entry.path(), &target).map_err(|e| e.to_string())?;
                }
            }
            Ok(())
        }
        copy_tree(from, to)
    }
}

/// A render setup for one film and paper: the engine pipeline without its own grain, plus
/// Zilar's grain, which is added to the developed film density.
pub struct Engine {
    pub pipeline: Pipeline,
    pub params: RuntimeParams,
    grain: spektrafilm_core::params::GrainParams,
    curves: grain::FilmCurves,
    mono: bool,
    new_grain: Option<new_grain::NewGrain>,
}

impl Engine {
    /// Grain pitch in µm for an image of this size.
    fn pitch_for(&self, image: &ImageBuf) -> f64 {
        let upscale = self.params.io.upscale_factor.max(f32::MIN_POSITIVE) as f64;
        let longest = image.width.max(image.height) as f64;
        self.params.camera.film_format_mm as f64 * 1000.0 / (longest * upscale)
    }

    /// The developed film density (CMY, grain included) of an image in linear light:
    /// everything up to, not including, printing. Always stage by stage (CPU grain).
    /// With `zilar_grain` false the engine's own grain is used, as the Python Cineon path does.
    pub fn density(&self, image: ImageBuf, backend: &dyn spektrafilm_gpu::ComputeBackend, zilar_grain: bool) -> ImageBuf {
        let pitch = self.pitch_for(&image);
        let mut tap = |density: ImageBuf| {
            if !self.grain.active {
                return density;
            }
            if !zilar_grain {
                return self.plain_grain(&density, pitch as f32, backend);
            }
            if let Some(settings) = &self.new_grain {
                let mut sampled = new_grain::apply(&density, pitch, settings, &self.curves);
                if !settings.bw && self.mono {
                    grain::monochrome(&mut sampled, &density);
                }
                return sampled;
            }
            let mut sampled = if self.grain.sublayers_active {
                grain::multilayer_grain(&density, &self.curves, &self.grain, pitch)
            } else {
                self.plain_grain(&density, pitch as f32, backend)
            };
            if self.mono {
                grain::monochrome(&mut sampled, &density);
            }
            sampled
        };
        self.pipeline.film_density(image, backend, &mut tap)
    }

    /// Render an image (linear light, see `decode_input`).
    pub fn process(&self, image: ImageBuf, backend: &dyn spektrafilm_gpu::ComputeBackend) -> ImageBuf {
        if !self.grain.active {
            return self.pipeline.process(image, backend);
        }
        let pitch = self.pitch_for(&image);
        let mut tap = |density: ImageBuf| {
            if std::env::var_os("ZILAR_GRAIN_DEBUG").is_some() {
                let (w, h) = (density.width as usize, density.height as usize);
                for band in [0usize, 1, 5, 11] {
                    let i = (h / 2 * w + band * 200 + 100) * 3;
                    eprintln!("density band {band}: {:?}", &density.data[i..i + 3]);
                }
            }
            if let Some(settings) = &self.new_grain {
                let mut sampled = new_grain::apply(&density, pitch, settings, &self.curves);
                if !settings.bw && self.mono {
                    grain::monochrome(&mut sampled, &density);
                }
                return sampled;
            }
            let mut sampled = if self.grain.sublayers_active {
                grain::multilayer_grain(&density, &self.curves, &self.grain, pitch)
            } else {
                self.plain_grain(&density, pitch as f32, backend)
            };
            if self.mono {
                grain::monochrome(&mut sampled, &density);
            }
            sampled
        };
        // On a GPU the grain runs there too, from the same plan the CPU code uses.
        let plan = if backend.is_gpu() && std::env::var_os("ZILAR_GRAIN_CPU").is_none() {
            if let Some(settings) = &self.new_grain {
                Some(new_grain::gpu_plan(pitch, settings, &self.curves, self.mono))
            } else if self.grain.sublayers_active {
                Some(grain::multilayer_gpu_plan(&self.curves, &self.grain, pitch, self.mono))
            } else {
                None
            }
        } else {
            None
        };
        self.pipeline.process_with_film_tap(image, backend, &mut tap, plan.as_ref())
    }

    /// Probe: grain `density` with the CPU code and with the GPU plan, both unmodified by
    /// the rest of the pipeline. Returns (cpu, gpu) for comparing their statistics.
    pub fn grain_probe(
        &self,
        density: &ImageBuf,
        pitch: f64,
        backend: &dyn spektrafilm_gpu::ComputeBackend,
    ) -> (ImageBuf, Option<ImageBuf>) {
        let (cpu, plan) = if let Some(settings) = &self.new_grain {
            let mut s = new_grain::apply(density, pitch, settings, &self.curves);
            if !settings.bw && self.mono {
                grain::monochrome(&mut s, density);
            }
            (s, new_grain::gpu_plan(pitch, settings, &self.curves, self.mono))
        } else {
            let mut s = grain::multilayer_grain(density, &self.curves, &self.grain, pitch);
            if self.mono {
                grain::monochrome(&mut s, density);
            }
            (s, grain::multilayer_gpu_plan(&self.curves, &self.grain, pitch, self.mono))
        };
        let gpu = backend.zilar_grain_density(density, &plan);
        (cpu, gpu)
    }

    /// The film's density range, per channel (for probes).
    pub fn density_range(&self) -> [(f64, f64); 3] {
        let mut r = [(f64::INFINITY, f64::NEG_INFINITY); 3];
        for row in &self.curves.curves {
            for c in 0..3 {
                r[c].0 = r[c].0.min(row[c]);
                r[c].1 = r[c].1.max(row[c]);
            }
        }
        r
    }

    /// The engine's simpler grain, without sub-layers.
    fn plain_grain(&self, density: &ImageBuf, pitch: f32, backend: &dyn spektrafilm_gpu::ComputeBackend) -> ImageBuf {
        let g = &self.grain;
        let mut maximum = [f64::NEG_INFINITY; 3];
        for row in &self.curves.curves {
            for c in 0..3 {
                maximum[c] = maximum[c].max(row[c]);
            }
        }
        spektrafilm_model::grain::apply_grain_to_density(
            density,
            pitch,
            g.agx_particle_area_um2,
            g.agx_particle_scale,
            g.density_min,
            maximum,
            g.uniformity,
            g.blur,
            g.n_sub_layers,
            self.mono,
            backend,
        )
    }
}

/// Build the engine for one film and paper with a recipe's physical settings.
pub fn build_engine(
    library: &Library,
    film: &str,
    paper: &str,
    physical: &Physical,
    options: &Options,
    presets: &presets::GrainPresets,
    data_dir: &Path,
) -> Res<Engine> {
    let mut film_profile = library.load(film, physical.dev_time)?;
    let paper_profile = library.load(paper, 0.0)?;
    let mut options = options.clone();
    options.film_couplers_off = library.couplers_off(film);
    if physical.grain_per_film {
        options.film_grain_factor = presets.factor(film, film_profile.is_positive(), film_profile.is_bw());
    }
    let mut params = make_params(&mut film_profile, &paper_profile, physical, &options)?;
    // the engine takes linear light; `decode_input` is the caller's half of the colour conversion
    params.io.input_cctf_decoding = false;
    let grain = params.film_render.grain.clone();
    let mono = physical.grain_mono || film_profile.is_bw();
    // The engine runs without grain; Zilar adds its own at the developed-film tap.
    let mut engine_params = params.clone();
    engine_params.film_render.grain.active = false;
    let pipeline = Pipeline::new_with_spectral(film_profile, paper_profile, engine_params, data_dir)
        .map_err(|e| e.to_string())?;
    let curves = grain::FilmCurves::from_profile(&pipeline.film);
    let new_grain = if physical.grain_per_film && grain.active { presets.new_grain(film, physical) } else { None };
    Ok(Engine { pipeline, params, grain, curves, mono, new_grain })
}

pub fn load_image(path: &Path) -> Res<ImageBuf> {
    let img = image::open(path).map_err(|e| e.to_string())?;
    let rgb = img.to_rgb32f();
    let (w, h) = (rgb.width(), rgb.height());
    let data = rgb.into_raw().into_iter().map(spektrafilm_math::precision::from_f32).collect();
    Ok(ImageBuf::from_data(w, h, data))
}

pub fn save_tiff16(img: &ImageBuf, path: &Path) -> Res<()> {
    let data: Vec<u16> = img
        .data
        .iter()
        .map(|&v| ((v.clamp(0.0, 1.0) * 65535.0).round_ties_even()) as u16)
        .collect();
    let buf: image::ImageBuffer<image::Rgb<u16>, Vec<u16>> =
        image::ImageBuffer::from_raw(img.width, img.height, data).ok_or("bad image buffer")?;
    buf.save(path).map_err(|e| e.to_string())
}

/// Undo the transfer curve of an input image, in place. The engine expects linear light;
/// Zilar images arrive encoded (sRGB and Display P3 share one curve).
pub fn decode_input(img: &mut ImageBuf, space: &str) {
    use spektrafilm_math::precision::{from_f32, Scalar};
    let decode: fn(f64) -> f64 = match space {
        "sRGB" | "Display P3" => |v| {
            let v = v.max(0.0);
            if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
        },
        "ProPhoto RGB" => |v| {
            let v = v.max(0.0);
            if v < 16.0 / 512.0 { v / 16.0 } else { v.powf(1.8) }
        },
        _ => return,
    };
    // 16-bit input has at most 65536 distinct values; a table keeps this cheap for large frames.
    let table: Vec<Scalar> = (0..=65535).map(|i| from_f32(decode(i as f64 / 65535.0) as f32)).collect();
    for v in img.data.iter_mut() {
        let value = *v as f64;
        // Prep gain and exposure can push a value past 1: keep going along the curve, as Python does.
        *v = if value > 1.0 {
            from_f32(decode(value) as f32)
        } else {
            table[(value.max(0.0) * 65535.0).round() as usize]
        };
    }
}
