import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from bridge.inspection import inspection_view  # noqa: E402


class SplitOrientation(unittest.TestCase):
    def view(self, folder, orient, position=50):
        before, after = folder / "before.png", folder / "after.png"
        Image.new("RGB", (400, 300), (200, 20, 20)).save(before)
        Image.new("RGB", (400, 300), (20, 20, 200)).save(after)
        args = SimpleNamespace(before=before, after=after, info=None, position=position, mode="split",
                               output=folder / "split.png", histogram=folder / "hist.png")
        if orient:
            args.orient = orient
        inspection_view(args)
        return np.asarray(Image.open(args.output).convert("RGB"))

    def test_vertical_is_the_default_and_keeps_the_original_on_the_left(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            out = self.view(Path(tmp), None)
            self.assertGreater(out[150, 20, 0], 150)
            self.assertGreater(out[150, out.shape[1] - 20, 2], 150)

    def test_horizontal_puts_the_original_on_top(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            out = self.view(Path(tmp), "h")
            self.assertGreater(out[10, 100, 0], 150)
            self.assertGreater(out[out.shape[0] - 10, 100, 2], 150)
            self.assertGreater(out[10, out.shape[1] - 10, 0], 150)

    def test_horizontal_follows_the_position(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            out = self.view(Path(tmp), "h", 25)
            rows = out.shape[0]
            self.assertGreater(out[int(rows * .1), 50, 0], 150)
            self.assertGreater(out[int(rows * .4), 50, 2], 150)


if __name__ == "__main__":
    unittest.main()
