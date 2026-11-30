"""The eyedropper's reading of the original: average colour around a point, in the terms the colour curves use."""
from pathlib import Path
import json
import sys
import tempfile
import unittest
from argparse import Namespace

import numpy as np
import tifffile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge import inspection


class SampleTest(unittest.TestCase):
    def sample(self, frame, x, y, orientation=1):
        with tempfile.TemporaryDirectory() as folder:
            path, out = Path(folder, "in.tif"), Path(folder, "out.json")
            tifffile.imwrite(path, frame, photometric="rgb", extratags=[(274, "H", 1, orientation, True)])
            inspection.run(Namespace(command="sample", input=path, output=out, x=x, y=y))
            return json.loads(out.read_text())

    def test_reads_the_colour_at_the_point(self):
        frame = np.zeros((40, 60, 3), np.uint16)
        frame[:, 30:] = (65535, 0, 0)
        left, right = self.sample(frame, .1, .5), self.sample(frame, .9, .5)
        self.assertAlmostEqual(left["luma"], 0, places=6)
        self.assertAlmostEqual(right["r"], 1, places=6)
        self.assertAlmostEqual(right["luma"], .2126, places=4)
        self.assertAlmostEqual(right["hue"] % 1.0, 0, places=6)     # red

    def test_hue_matches_the_curve_convention(self):
        green = np.zeros((20, 20, 3), np.uint16)
        green[..., 1] = 65535
        blue = np.zeros((20, 20, 3), np.uint16)
        blue[..., 2] = 65535
        self.assertAlmostEqual(self.sample(green, .5, .5)["hue"], 1/3, places=5)
        self.assertAlmostEqual(self.sample(blue, .5, .5)["hue"], 2/3, places=5)

    def test_grey_has_no_chroma_and_corner_points_work(self):
        grey = np.full((10, 10, 3), 30000, np.uint16)
        self.assertAlmostEqual(self.sample(grey, 0, 0)["chroma"], 0, places=6)
        self.assertAlmostEqual(self.sample(grey, 1, 1)["luma"], 30000/65535, places=5)

    def test_outside_the_photo_is_refused(self):
        with self.assertRaises(ValueError):
            self.sample(np.zeros((4, 4, 3), np.uint16), 1.5, .5)


if __name__ == "__main__":
    unittest.main()
