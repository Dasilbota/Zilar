//! Zilar's film grain on the GPU: sampling, dye-cloud blur, clumping, unsharp and the
//! monochrome merge, all on the resident density buffer. The planning (curves, particle
//! counts, sigmas) is done by the host in f64, exactly as for the CPU grain; only the random
//! numbers come from a GPU generator.

use std::collections::HashMap;
use std::sync::OnceLock;

use wgpu::util::DeviceExt;

use super::WgpuBackend;
use crate::{ZilarGrainGpu, ZilarGrainVariant};

const COMMON: &str = include_str!("../../../spektrafilm-shaders/wgsl/zg_common.wgsl");
const GRID_X: u64 = 32768;
const WG: u64 = 256;

type Cell = OnceLock<&'static str>;
static SAMPLE: Cell = OnceLock::new();
static BLUR: Cell = OnceLock::new();
static OPS: Cell = OnceLock::new();
static REDUCE: Cell = OnceLock::new();
static MONO: Cell = OnceLock::new();

fn source(cell: &'static Cell, body: &'static str) -> &'static str {
    cell.get_or_init(|| Box::leak(format!("{COMMON}\n{body}").into_boxed_str()))
}

const RO: wgpu::BufferBindingType = wgpu::BufferBindingType::Storage { read_only: true };
const RW: wgpu::BufferBindingType = wgpu::BufferBindingType::Storage { read_only: false };
const UNI: wgpu::BufferBindingType = wgpu::BufferBindingType::Uniform;

fn f(x: f32) -> u32 {
    x.to_bits()
}

/// Buffers and bind groups that must outlive the submit.
pub struct Keep {
    _buffers: Vec<wgpu::Buffer>,
    _groups: Vec<wgpu::BindGroup>,
}

impl WgpuBackend {
    /// Clamp an interleaved density buffer per channel to `[lo, hi]`.
    pub(super) fn encode_density_clamp(
        &self,
        enc: &mut wgpu::CommandEncoder,
        buf: &wgpu::Buffer,
        lo: [f32; 3],
        hi: [f32; 3],
        n: u64,
    ) -> Keep {
        let mut keep = Keep { _buffers: Vec::new(), _groups: Vec::new() };
        let mk = |label: &str| {
            self.device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(label),
                size: 16,
                usage: wgpu::BufferUsages::STORAGE,
                mapped_at_creation: false,
            })
        };
        let (d1, d2, d3) = (mk("c1"), mk("c2"), mk("c3"));
        let mut w = [0u32; 16];
        w[0] = n as u32;
        w[1] = 6;
        for c in 0..3 {
            w[4 + c] = f(lo[c]);
            w[7 + c] = f(hi[c]);
        }
        let s_ops = source(&OPS, include_str!("../../../spektrafilm-shaders/wgsl/zg_ops.wgsl"));
        self.zg_run(enc, &mut keep, s_ops, &[UNI, RW, RO, RO, RW], w, &[buf, &d1, &d2, &d3], n);
        keep._buffers.extend([d1, d2, d3]);
        keep
    }

    /// Grain a density image on its own (tests and probes).
    pub(super) fn run_zilar_grain_standalone(
        &self,
        density: &spektrafilm_math::image::ImageBuf,
        plan: &ZilarGrainGpu,
    ) -> spektrafilm_math::image::ImageBuf {
        let n = density.width as u64 * density.height as u64;
        let bytes = n * 12;
        let usage = wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC | wgpu::BufferUsages::COPY_DST;
        let mk = |label| self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some(label),
            size: bytes,
            usage,
            mapped_at_creation: false,
        });
        let buf_a = mk("probe_a");
        let buf_b = mk("probe_b");
        let host = super::scalars_to_f32(&density.data);
        self.queue.write_buffer(&buf_a, 0, bytemuck::cast_slice(&host));
        let mut enc = self.device.create_command_encoder(&Default::default());
        let keep = self.encode_zilar_grain(&mut enc, plan, &buf_a, &buf_b, density.width, density.height);
        let stage = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("probe_stage"),
            size: bytes,
            usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        enc.copy_buffer_to_buffer(&buf_a, 0, &stage, 0, bytes);
        self.queue.submit(Some(enc.finish()));
        let slice = stage.slice(..);
        let (tx, rx) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |r| {
            tx.send(r).unwrap();
        });
        self.device.poll(wgpu::Maintain::Wait);
        rx.recv().unwrap().unwrap();
        let out: Vec<f32> = bytemuck::cast_slice(&slice.get_mapped_range()).to_vec();
        stage.unmap();
        drop(keep);
        spektrafilm_math::image::ImageBuf::from_data(density.width, density.height, super::f32_to_scalars(out))
    }
    #[allow(clippy::too_many_arguments)]
    fn zg_run(
        &self,
        enc: &mut wgpu::CommandEncoder,
        keep: &mut Keep,
        src: &'static str,
        layout: &[wgpu::BufferBindingType],
        words: [u32; 16],
        bufs: &[&wgpu::Buffer],
        threads: u64,
    ) {
        let pipe = self.cached_pipeline(src, layout);
        let ubuf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("zg_params"),
            contents: bytemuck::cast_slice(&words),
            usage: wgpu::BufferUsages::UNIFORM,
        });
        let mut entries = vec![wgpu::BindGroupEntry { binding: 0, resource: ubuf.as_entire_binding() }];
        for (i, b) in bufs.iter().enumerate() {
            entries.push(wgpu::BindGroupEntry { binding: i as u32 + 1, resource: b.as_entire_binding() });
        }
        let group = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("zg_group"),
            layout: &pipe.layout,
            entries: &entries,
        });
        let total = threads.div_ceil(WG).max(1);
        let x = total.min(GRID_X);
        let y = total.div_ceil(x);
        {
            let mut pass = enc.begin_compute_pass(&wgpu::ComputePassDescriptor { label: None, timestamp_writes: None });
            pass.set_pipeline(&pipe.pipeline);
            pass.set_bind_group(0, &group, &[]);
            pass.dispatch_workgroups(x as u32, y as u32, 1);
        }
        keep._buffers.push(ubuf);
        keep._groups.push(group);
    }

    /// Grain the developed density in `buf_a` (interleaved CMY), leaving the result there.
    /// `buf_b` is used as scratch and is free at this point of the chain.
    pub(super) fn encode_zilar_grain(
        &self,
        enc: &mut wgpu::CommandEncoder,
        g: &ZilarGrainGpu,
        buf_a: &wgpu::Buffer,
        buf_b: &wgpu::Buffer,
        width: u32,
        height: u32,
    ) -> Keep {
        let n = width as u64 * height as u64;
        let plane_bytes = n * 4;
        let mut keep = Keep { _buffers: Vec::new(), _groups: Vec::new() };
        let mk = |label: &str, size: u64| {
            self.device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(label),
                size,
                usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        };
        let plane_p = mk("zg_p", plane_bytes);
        let plane_s = mk("zg_s", plane_bytes);
        let plane_t = mk("zg_t", plane_bytes);
        let blocks = n.div_ceil(WG);
        let partial = mk("zg_partial", blocks * 16);
        let res = mk("zg_res", 16);
        let dummy1 = mk("zg_d1", 16);
        let dummy2 = mk("zg_d2", 16);
        let dummy3 = mk("zg_d3", 16);

        let s_sample = source(&SAMPLE, include_str!("../../../spektrafilm-shaders/wgsl/zg_sample.wgsl"));
        let s_blur = source(&BLUR, include_str!("../../../spektrafilm-shaders/wgsl/zg_blur.wgsl"));
        let s_ops = source(&OPS, include_str!("../../../spektrafilm-shaders/wgsl/zg_ops.wgsl"));
        let s_reduce = source(&REDUCE, include_str!("../../../spektrafilm-shaders/wgsl/zg_reduce.wgsl"));
        let s_mono = source(&MONO, include_str!("../../../spektrafilm-shaders/wgsl/zg_mono.wgsl"));

        let mut kernels: HashMap<u32, (wgpu::Buffer, u32)> = HashMap::new();
        // blur `plane` in place (the horizontal pass goes through `plane_t`)
        let mut blur = |this: &Self, enc: &mut wgpu::CommandEncoder, keep: &mut Keep, plane: &wgpu::Buffer, sigma: f32| {
            let entry = kernels.entry(sigma.to_bits()).or_insert_with(|| {
                let radius = (3.0 * sigma as f64 + 0.5) as i64;
                let two_s2 = 2.0 * (sigma as f64) * (sigma as f64);
                let mut k: Vec<f64> = (-radius..=radius).map(|i| (-(i * i) as f64 / two_s2).exp()).collect();
                let sum: f64 = k.iter().sum();
                k.iter_mut().for_each(|v| *v /= sum);
                let kf: Vec<f32> = k.into_iter().map(|v| v as f32).collect();
                let buf = this.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("zg_kernel"),
                    contents: bytemuck::cast_slice(&kf),
                    usage: wgpu::BufferUsages::STORAGE,
                });
                (buf, radius as u32)
            });
            let (kbuf, radius) = (&entry.0, entry.1);
            let mut w = [0u32; 16];
            w[0] = width;
            w[1] = height;
            w[2] = radius;
            w[3] = 1;
            this.zg_run(enc, keep, s_blur, &[UNI, RO, RO, RW], w, &[plane, kbuf, &plane_t], n);
            w[3] = 0;
            this.zg_run(enc, keep, s_blur, &[UNI, RO, RO, RW], w, &[&plane_t, kbuf, plane], n);
        };
        let will_blur = |sigma: f32| sigma > 0.0 && 3.0 * sigma as f64 >= 0.5;

        let ops = |this: &Self, enc: &mut wgpu::CommandEncoder, keep: &mut Keep, w: [u32; 16], bufs: [&wgpu::Buffer; 4]| {
            this.zg_run(enc, keep, s_ops, &[UNI, RW, RO, RO, RW], w, &bufs, n);
        };
        let mut op_words = |op: u32| {
            let mut w = [0u32; 16];
            w[0] = n as u32;
            w[1] = op;
            w
        };

        let multilayer = g.variant == ZilarGrainVariant::Multilayer;
        for (ci, ch) in g.channels.iter().enumerate() {
            let axis_buf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                label: Some("zg_axis"),
                contents: bytemuck::cast_slice(&ch.axis),
                usage: wgpu::BufferUsages::STORAGE,
            });
            for (si, sub) in ch.subs.iter().enumerate() {
                let table_buf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("zg_table"),
                    contents: bytemuck::cast_slice(&sub.table),
                    usage: wgpu::BufferUsages::STORAGE,
                });
                let dst = if si == 0 { &plane_s } else { &plane_p };
                let mut w = [0u32; 16];
                w[0] = width;
                w[1] = height;
                w[2] = if multilayer { 1 } else { 0 };
                w[3] = g.positive as u32;
                w[4] = ch.axis.len() as u32;
                w[5] = ci as u32;
                w[6] = (ci as u32) * 16 + si as u32 + 1;
                w[8] = f(sub.min);
                w[9] = f(sub.max);
                w[10] = f(sub.particles);
                w[11] = f(sub.optical_density);
                w[12] = f(sub.uniformity);
                self.zg_run(enc, &mut keep, s_sample, &[UNI, RO, RO, RO, RW], w, &[buf_a, &axis_buf, &table_buf, dst], n);
                if will_blur(sub.blur_px) {
                    blur(self, enc, &mut keep, dst, sub.blur_px);
                }
                if si > 0 {
                    ops(self, enc, &mut keep, op_words(0), [&plane_s, &plane_p, &dummy1, &dummy2]);
                }
                keep._buffers.push(table_buf);
            }
            keep._buffers.push(axis_buf);

            if let Some((blur_px, spread_px)) = g.micro {
                // lognormal with mean 1 and standard deviation `spread_px`
                let s2 = (1.0 + (spread_px as f64) * (spread_px as f64)).ln();
                let (mu, s) = (-s2 / 2.0, s2.sqrt());
                let mut w = op_words(3);
                w[2] = 0x4000 + ci as u32;
                w[4] = f(mu as f32);
                w[5] = f(s as f32);
                ops(self, enc, &mut keep, w, [&plane_p, &dummy1, &dummy2, &dummy3]);
                if blur_px > 0.4 {
                    blur(self, enc, &mut keep, &plane_p, blur_px);
                }
                ops(self, enc, &mut keep, op_words(1), [&plane_s, &plane_p, &dummy1, &dummy2]);
            }
            if will_blur(g.grain_blur_px) {
                blur(self, enc, &mut keep, &plane_s, g.grain_blur_px);
            }
            if let (false, Some((sigma, amount))) = (multilayer, g.unsharp) {
                // D' = D * (D / blur(D))^amount, renormalised so the channel's total is unchanged
                ops(self, enc, &mut keep, op_words(2), [&plane_s, &dummy1, &dummy2, &dummy3]);
                enc.copy_buffer_to_buffer(&plane_s, 0, &plane_p, 0, plane_bytes);
                blur(self, enc, &mut keep, &plane_p, sigma);
                let mut w = [0u32; 16];
                w[0] = n as u32;
                w[1] = 0;
                w[2] = f(amount);
                self.zg_run(enc, &mut keep, s_reduce, &[UNI, RW, RO, RW, RW], w, &[&plane_s, &plane_p, &partial, &dummy3], n);
                let mut w = [0u32; 16];
                w[0] = blocks as u32;
                w[1] = 2;
                self.zg_run(enc, &mut keep, s_reduce, &[UNI, RW, RO, RW, RW], w, &[&dummy1, &dummy2, &partial, &res], WG);
                ops(self, enc, &mut keep, op_words(4), [&plane_s, &dummy1, &res, &dummy2]);
            }
            let mut w = op_words(5);
            w[2] = ci as u32;
            w[3] = (g.channels.len() == 1) as u32;
            w[4] = f(g.density_min[ci.min(2)]);
            ops(self, enc, &mut keep, w, [&plane_s, &dummy1, &dummy2, buf_b]);
        }

        if g.monochrome {
            let mut w = [0u32; 16];
            w[0] = n as u32;
            w[1] = 1;
            self.zg_run(enc, &mut keep, s_reduce, &[UNI, RW, RO, RW, RW], w, &[buf_b, buf_a, &partial, &dummy3], n);
            let mut w = [0u32; 16];
            w[0] = blocks as u32;
            w[1] = 2;
            self.zg_run(enc, &mut keep, s_reduce, &[UNI, RW, RO, RW, RW], w, &[&dummy1, &dummy2, &partial, &res], WG);
            let mut w = [0u32; 16];
            w[0] = n as u32;
            w[4] = f(0.2126);
            w[5] = f(0.7152);
            w[6] = f(0.0722);
            self.zg_run(enc, &mut keep, s_mono, &[UNI, RO, RW, RO], w, &[buf_b, buf_a, &res], n);
        } else {
            enc.copy_buffer_to_buffer(buf_b, 0, buf_a, 0, n * 12);
        }
        keep._buffers.extend([plane_p, plane_s, plane_t, partial, res, dummy1, dummy2, dummy3]);
        keep
    }
}
