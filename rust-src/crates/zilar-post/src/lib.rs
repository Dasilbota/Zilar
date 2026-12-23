//! Zilar's pixel operations outside the film simulation: Prep before it, and scene placement,
//! grading, colour curves after it. Port of bridge/prep.py, grade.py, color_curves.py and the
//! compiled kernels in bridge/pixel_ops.py.
//!
//! Images are interleaved RGB `f32` in the working colour space's encoding unless a function
//! says otherwise. Maths runs in `f64` per pixel.

pub mod color_curves;
pub mod grade;
pub mod prep;
pub mod space;

/// An RGB image, interleaved, row-major.
#[derive(Debug, Clone)]
pub struct Rgb {
    pub width: usize,
    pub height: usize,
    pub data: Vec<f32>,
}

impl Rgb {
    pub fn new(width: usize, height: usize) -> Self {
        Self { width, height, data: vec![0.0; width * height * 3] }
    }
}
