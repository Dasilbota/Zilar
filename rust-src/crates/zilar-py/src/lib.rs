//! Python module `zilar_rs`: the Rust film engine and pixel operations for the Zilar bridge.

use numpy::{ndarray::Array3, IntoPyArray, PyArray3, PyArrayMethods, PyReadonlyArray2, PyReadonlyArray3, PyUntypedArrayMethods};
use pyo3::exceptions::PyValueError;
use pyo3::prelude::*;
use std::path::{Path, PathBuf};
use zilar_engine::{build_engine, decode_input, presets::GrainPresets, prepare_data_dir};
use zilar_post::{grade, prep, space::Space, Rgb};
use zilar_recipe::{parse_recipe, Options};
use zilar_stocks::Library;

fn err<E: ToString>(e: E) -> PyErr {
    PyValueError::new_err(e.to_string())
}

fn space_of(name: &str) -> PyResult<Space> {
    Space::from_name(name).ok_or_else(|| err(format!("Unsupported colour space: {name}")))
}

fn to_rgb(a: &PyReadonlyArray3<f32>) -> PyResult<Rgb> {
    let s = a.shape();
    if s[2] != 3 {
        return Err(err("An RGB image is needed."));
    }
    let data: Vec<f32> = match a.as_slice() {
        Ok(slice) => slice.to_vec(),
        Err(_) => a.as_array().iter().copied().collect(),
    };
    Ok(Rgb { width: s[1], height: s[0], data })
}

fn from_rgb<'py>(py: Python<'py>, rgb: Rgb) -> PyResult<Bound<'py, PyArray3<f32>>> {
    let array = Array3::from_shape_vec((rgb.height, rgb.width, 3), rgb.data).map_err(err)?;
    Ok(array.into_pyarray(py))
}

/// One film and paper pair with a recipe's physical settings, ready to render.
#[pyclass(unsendable)]
struct Engine {
    inner: zilar_engine::Engine,
    backend: Box<dyn spektrafilm_gpu::ComputeBackend>,
    cpu: Box<dyn spektrafilm_gpu::ComputeBackend>,
    /// Set once the GPU has failed: later frames stay on the CPU.
    gpu_failed: std::cell::Cell<bool>,
    /// What rendered the last frame: "GPU", "CPU", or "CPU (GPU failed)".
    last_backend: std::cell::Cell<&'static str>,
    input_space: String,
}

impl Engine {
    /// Render with the GPU when the frame fits, otherwise (or if the GPU fails) on the CPU.
    fn render(&self, image: spektrafilm_math::image::ImageBuf) -> spektrafilm_math::image::ImageBuf {
        let bytes = image.width as u64 * image.height as u64 * 3 * 4;
        let fits = self.backend.max_image_bytes().is_none_or(|limit| bytes <= limit / 2);
        if self.backend.is_gpu() && fits && !self.gpu_failed.get() {
            let backup = image.clone();
            let attempt = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                self.inner.process(image, self.backend.as_ref())
            }));
            match attempt {
                Ok(out) => {
                    self.last_backend.set("GPU");
                    return out;
                }
                Err(_) => {
                    eprintln!("Zilar: the GPU failed on this frame; using the CPU from now on.");
                    self.gpu_failed.set(true);
                    self.last_backend.set("CPU (GPU failed)");
                    return self.inner.process(backup, self.cpu.as_ref());
                }
            }
        }
        if !self.gpu_failed.get() || !self.backend.is_gpu() {
            self.last_backend.set("CPU");
        }
        self.inner.process(image, self.cpu.as_ref())
    }
}

#[pymethods]
impl Engine {
    #[new]
    #[pyo3(signature = (assets, engine_data, cache, film, paper, recipe, preview=false, lut=false,
                        input_space="sRGB", output_space="sRGB", frame_fraction=1.0, backend="auto"))]
    #[allow(clippy::too_many_arguments)]
    fn new(
        assets: PathBuf, engine_data: PathBuf, cache: PathBuf, film: &str, paper: &str, recipe: &str,
        preview: bool, lut: bool, input_space: &str, output_space: &str, frame_fraction: f64,
        backend: &str,
    ) -> PyResult<Self> {
        let library = Library::open(&assets, &engine_data).map_err(err)?;
        let data = prepare_data_dir(&library, &assets, &engine_data, &cache, film, paper).map_err(err)?;
        let raw: serde_json::Value = serde_json::from_str(recipe).map_err(err)?;
        let (physical, _post) = parse_recipe(&raw).map_err(err)?;
        let options = Options {
            preview,
            lut,
            input_space: input_space.into(),
            output_space: output_space.into(),
            frame_fraction,
            ..Default::default()
        };
        let presets = GrainPresets::open(&assets).map_err(err)?;
        let inner = build_engine(&library, film, paper, &physical, &options, &presets, &data).map_err(err)?;
        Ok(Self {
            inner,
            backend: spektrafilm_gpu::select_backend_named(backend),
            cpu: spektrafilm_gpu::select_cpu_backend(),
            gpu_failed: std::cell::Cell::new(false),
            last_backend: std::cell::Cell::new("CPU"),
            input_space: input_space.into(),
        })
    }

    /// What rendered the last frame: "GPU", "CPU" or "CPU (GPU failed)".
    fn last_backend(&self) -> String {
        self.last_backend.get().to_string()
    }

    /// Render an encoded RGB float32 image in the input space; the result is encoded in the output space.
    fn process<'py>(&self, py: Python<'py>, rgb: PyReadonlyArray3<f32>) -> PyResult<Bound<'py, PyArray3<f32>>> {
        let s = rgb.shape();
        let (h, w) = (s[0], s[1]);
        let source = to_rgb(&rgb)?;
        let mut image = spektrafilm_math::image::ImageBuf::from_data(
            w as u32,
            h as u32,
            source.data.iter().map(|&v| spektrafilm_math::precision::from_f32(v)).collect(),
        );
        drop(source);
        decode_input(&mut image, &self.input_space);
        let out = self.render(image);
        let data: Vec<f32> = out.data.iter().map(|&v| v as f32).collect();
        from_rgb(py, Rgb { width: w, height: h, data })
    }

    /// The developed film density (CMY, with grain) of an encoded RGB image: the Cineon input.
    #[pyo3(signature = (rgb, zilar_grain=false))]
    fn density<'py>(&self, py: Python<'py>, rgb: PyReadonlyArray3<f32>, zilar_grain: bool) -> PyResult<Bound<'py, PyArray3<f32>>> {
        let s = rgb.shape();
        let (h, w) = (s[0], s[1]);
        let source = to_rgb(&rgb)?;
        let mut image = spektrafilm_math::image::ImageBuf::from_data(
            w as u32,
            h as u32,
            source.data.iter().map(|&v| spektrafilm_math::precision::from_f32(v)).collect(),
        );
        drop(source);
        decode_input(&mut image, &self.input_space);
        let out = self.inner.density(image, self.cpu.as_ref(), zilar_grain);
        let (ow, oh) = (out.width as usize, out.height as usize);
        let data: Vec<f32> = out.data.iter().map(|&v| v as f32).collect();
        from_rgb(py, Rgb { width: ow, height: oh, data })
    }

    /// The pipeline's response without grain: for stock probes.
    fn response<'py>(&self, py: Python<'py>, rgb: PyReadonlyArray3<f32>) -> PyResult<Bound<'py, PyArray3<f32>>> {
        let s = rgb.shape();
        let (h, w) = (s[0], s[1]);
        let source = to_rgb(&rgb)?;
        let mut image = spektrafilm_math::image::ImageBuf::from_data(
            w as u32,
            h as u32,
            source.data.iter().map(|&v| spektrafilm_math::precision::from_f32(v)).collect(),
        );
        decode_input(&mut image, &self.input_space);
        let out = self.inner.pipeline.process(image, self.backend.as_ref());
        let data: Vec<f32> = out.data.iter().map(|&v| v as f32).collect();
        from_rgb(py, Rgb { width: w, height: h, data })
    }
}

#[pyfunction]
fn prep_apply<'py>(py: Python<'py>, rgb: PyReadonlyArray3<f32>, recipe: &str, space: &str) -> PyResult<Bound<'py, PyArray3<f32>>> {
    let (_, post) = parse_recipe(&serde_json::from_str(recipe).map_err(err)?).map_err(err)?;
    from_rgb(py, prep::apply(&to_rgb(&rgb)?, &post.prep, space_of(space)?).map_err(err)?)
}

#[pyfunction]
fn grade_apply<'py>(py: Python<'py>, rgb: PyReadonlyArray3<f32>, recipe: &str, space: &str) -> PyResult<Bound<'py, PyArray3<f32>>> {
    let (_, post) = parse_recipe(&serde_json::from_str(recipe).map_err(err)?).map_err(err)?;
    from_rgb(py, grade::grade(&to_rgb(&rgb)?, &post, space_of(space)?))
}

#[pyfunction]
fn placement<'py>(py: Python<'py>, rgb: PyReadonlyArray3<f32>, recipe: &str, space: &str) -> PyResult<Bound<'py, PyArray3<f32>>> {
    let (_, post) = parse_recipe(&serde_json::from_str(recipe).map_err(err)?).map_err(err)?;
    from_rgb(py, grade::placement(&to_rgb(&rgb)?, &post, space_of(space)?))
}

#[pyfunction]
fn silver<'py>(py: Python<'py>, rgb: PyReadonlyArray3<f32>, space: &str) -> PyResult<Bound<'py, PyArray3<f32>>> {
    from_rgb(py, grade::silver(&to_rgb(&rgb)?, space_of(space)?))
}

fn rows3(a: &PyReadonlyArray2<f64>) -> PyResult<Vec<[f64; 3]>> {
    let v = a.as_array();
    if v.shape()[1] != 3 {
        return Err(err("A table with three columns is needed."));
    }
    Ok(v.outer_iter().map(|r| [r[0], r[1], r[2]]).collect())
}

/// Film density (CMY) → Cineon code values, from the calibration tables.
#[pyfunction]
#[allow(clippy::too_many_arguments)]
fn cineon_encode<'py>(
    py: Python<'py>,
    density: PyReadonlyArray3<f32>,
    dye: PyReadonlyArray2<f64>,
    weights: PyReadonlyArray2<f64>,
    abscissas: PyReadonlyArray2<f64>,
    positive_log: PyReadonlyArray2<f64>,
    floor: f64,
    matrix: PyReadonlyArray2<f64>,
) -> PyResult<Bound<'py, PyArray3<f32>>> {
    let s = density.shape();
    let (h, w) = (s[0], s[1]);
    let src = to_rgb(&density)?;
    let image = spektrafilm_math::image::ImageBuf::from_data(
        w as u32,
        h as u32,
        src.data.iter().map(|&v| spektrafilm_math::precision::from_f32(v)).collect(),
    );
    drop(src);
    let m = rows3(&matrix)?;
    if m.len() != 3 {
        return Err(err("The Cineon matrix must be 3x3."));
    }
    let tables = zilar_engine::cineon::CineonTables {
        dye: rows3(&dye)?,
        weights: rows3(&weights)?,
        abscissas: rows3(&abscissas)?,
        positive_log: rows3(&positive_log)?,
        floor,
        matrix: [m[0], m[1], m[2]],
    };
    let out = zilar_engine::cineon::encode(&image, &tables);
    let data: Vec<f32> = out.data.iter().map(|&v| v as f32).collect();
    from_rgb(py, Rgb { width: w, height: h, data })
}

#[pyfunction]
fn backend_name() -> String {
    spektrafilm_gpu::select_backend().name().to_string()
}

/// What this machine offers, as JSON: {"gpu": {"available", "detail"}}.
/// Probed once per process: the answer does not change while the app runs.
#[pyfunction]
fn backends() -> String {
    static ANSWER: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    ANSWER
        .get_or_init(|| {
            let gpu = match spektrafilm_gpu::probe_gpu() {
                Some(p) if p.software => serde_json::json!({"available": true, "detail": format!("{} (software)", p.name)}),
                Some(p) => serde_json::json!({"available": true, "detail": p.name}),
                None => serde_json::json!({"available": false, "detail": "no graphics card found"}),
            };
            serde_json::json!({"gpu": gpu}).to_string()
        })
        .clone()
}

#[pymodule]
fn zilar_rs(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_class::<Engine>()?;
    m.add_function(wrap_pyfunction!(prep_apply, m)?)?;
    m.add_function(wrap_pyfunction!(grade_apply, m)?)?;
    m.add_function(wrap_pyfunction!(placement, m)?)?;
    m.add_function(wrap_pyfunction!(silver, m)?)?;
    m.add_function(wrap_pyfunction!(cineon_encode, m)?)?;
    m.add_function(wrap_pyfunction!(backend_name, m)?)?;
    m.add_function(wrap_pyfunction!(backends, m)?)?;
    let _ = Path::new("");
    Ok(())
}
