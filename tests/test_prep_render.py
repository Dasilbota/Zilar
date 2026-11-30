import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
import tifffile
from PIL import ImageCms

ROOT = Path(__file__).resolve().parents[1]
WORKER = ROOT / "bridge" / "worker.py"
# Grain, halation, couplers and glare vary slightly between renders; turn them off so the
# only difference between two renders is the Prep setting.
QUIET = {"grain_on": False, "halation_on": False, "scatter": 0, "couplers_on": False, "glare_on": False}


class PrepRender(unittest.TestCase):
    def setUp(self):
        runtime = ROOT / ".runtime"
        runtime.mkdir(exist_ok=True)
        self.folder = tempfile.TemporaryDirectory(dir=runtime, prefix="prep ")
        self.addCleanup(self.folder.cleanup)
        self.work = Path(self.folder.name)
        ramp = np.linspace(0.03, 0.9, 128)
        linear = np.broadcast_to(ramp[None, :, None], (96, 128, 3)) * np.array([1.0, 0.85, 0.7])
        encoded = np.where(linear <= .0031308, 12.92 * linear, 1.055 * linear ** (1 / 2.4) - .055)
        self.source = self.work / "in.tif"
        icc = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
        tifffile.imwrite(self.source, np.rint(encoded * 65535).astype(np.uint16),
                         photometric="rgb", iccprofile=icc)

    def render(self, name, recipe, expect_ok=True):
        output = self.work / name
        result = subprocess.run(
            [sys.executable, str(WORKER), "render", "--input", str(self.source), "--output", str(output),
             "--film", "kodak_portra_400", "--paper", "kodak_portra_endura",
             "--recipe", json.dumps({**QUIET, **recipe})],
            cwd=ROOT, capture_output=True, timeout=600)
        if expect_ok:
            self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
            return tifffile.imread(output).astype(np.float64) / 65535
        self.assertNotEqual(result.returncode, 0)
        return result.stderr.decode("utf-8", "replace")

    def test_prep_changes_the_render_and_zero_does_not(self):
        base = self.render("base.tif", {})
        zero = self.render("zero.tif", {"prep_shadows": 0, "prep_highlights": 0})
        np.testing.assert_array_equal(base, zero)  # Prep at zero is an exact bypass
        lifted = self.render("lift.tif", {"prep_shadows": 90})
        self.assertGreater(lifted[:, :24].mean() - base[:, :24].mean(), 0.01)
        calmer = self.render("calm.tif", {"prep_highlights": -90})
        self.assertLess(calmer[:, 100:].mean(), base[:, 100:].mean() - 0.005)

    def test_out_of_range_prep_is_rejected(self):
        self.assertIn("prep_shadows", self.render("bad.tif", {"prep_shadows": 150}, expect_ok=False))
        self.render("bad2.tif", {"prep_highlights": -181}, expect_ok=False)
        self.render("ok.tif", {"prep_highlights": -180})  # the extended range is allowed


if __name__ == "__main__":
    unittest.main()
