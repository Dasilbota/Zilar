"""The GPU (wgpu) and the CPU agree on the highlight-gated halation.

Both are run in separate processes (the CPU one through SPEKTRAFILM_BACKEND=cpu) on the same
synthetic scene. The two backends differ a little on their own (f32 against f64), so the check is
relative: with the threshold on the gap stays at the level it has with the threshold off, while
the threshold itself changes the picture many times more than that gap.
Skipped when this engine build has no GPU or no threshold support."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

CHILD = r"""
import json, sys
sys.path.insert(0, sys.argv[1])
import numpy as np
from bridge import rust_engine
img = np.full((480, 640, 3), 0.04, np.float32)
img[160:320, 40:200] = (0.45, 0.25, 0.18)
yy, xx = np.mgrid[0:480, 0:640]
img[np.hypot(yy - 200, xx - 480) < 10] = 1.0
r = {"grain_on": False, "halation": 4, "boost": 3, "h_str_r": 4, "h_str_g": 4, "h_str_b": 4, "antihalation": False}
r.update(json.loads(sys.argv[3]))
rj = json.dumps(r)
sim = rust_engine.simulator("kodak_vision3_500t", "fujifilm_crystal_archive_typeii",
                            rust_engine.physical_json(rj), False, "sRGB", "sRGB", 1.0)
np.save(sys.argv[2], sim.process(np.ascontiguousarray(img)))
"""


def render(tmp, name, extra, cpu):
    out = os.path.join(tmp, name + ".npy")
    env = dict(os.environ)
    env["SPEKTRAFILM_BACKEND"] = "cpu" if cpu else "wgpu"
    done = subprocess.run([sys.executable, "-c", CHILD, str(ROOT), out, json.dumps(extra)],
                          env=env, capture_output=True, text=True)
    if done.returncode:
        raise unittest.SkipTest("engine unavailable: " + done.stderr.strip().splitlines()[-1][:120])
    import numpy as np
    return np.load(out)


class GpuHalationThreshold(unittest.TestCase):
    def test_gpu_matches_cpu_with_threshold(self):
        for by_brightness in (True, False):
            with self.subTest(by_brightness=by_brightness):
                self.check_gpu_matches_cpu(by_brightness)

    def check_gpu_matches_cpu(self, by_brightness):
        try:
            import numpy as np
            from bridge import rust_engine  # noqa: F401
        except Exception as e:  # no numpy / no engine in this environment
            self.skipTest(str(e))
        with tempfile.TemporaryDirectory() as tmp:
            on = {"h_thresh": 5.5, "h_tsoft": 1, "h_tluma": by_brightness}
            gpu_off, cpu_off = render(tmp, "g0", {}, False), render(tmp, "c0", {}, True)
            gpu_on, cpu_on = render(tmp, "g1", on, False), render(tmp, "c1", on, True)
            zone = (slice(140, 340), slice(195, 215))  # just outside the mid-tone patch's right edge
            gap_off = float(np.abs(gpu_off - cpu_off)[zone].mean())
            if gap_off == 0:
                self.skipTest("no GPU backend in this environment")
            gap_on = float(np.abs(gpu_on - cpu_on)[zone].mean())
            effect = float(np.quantile(np.abs(cpu_on - cpu_off)[zone], 0.99))
            gap_p99 = float(np.quantile(np.abs(gpu_off - cpu_off)[zone], 0.99))
            self.assertLess(gap_on, gap_off * 1.5 + 1e-4, (gap_on, gap_off))
            self.assertGreater(effect, gap_p99 * 3, (effect, gap_p99))


if __name__ == "__main__":
    unittest.main()
