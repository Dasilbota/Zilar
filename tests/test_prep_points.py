import json
import sys
import unittest
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from bridge import prep, rust_engine  # noqa: E402
from bridge.recipe import parse_recipe  # noqa: E402


class PrepPoints(unittest.TestCase):
    def ramp(self):
        x = np.linspace(0, 1, 33, dtype=np.float32)
        return np.ascontiguousarray(np.tile(x[None, :, None], (16, 1, 3)), dtype=np.float32)

    def test_recipe_accepts_the_points(self):
        self.assertEqual(parse_recipe({"prep_black": 12, "prep_white": 7})[1]["prep"], {"black": 12.0, "white": 7.0})
        with self.assertRaises(ValueError):
            parse_recipe({"prep_black": -1})
        with self.assertRaises(ValueError):
            parse_recipe({"prep_white": 51})

    def test_zero_points_change_nothing(self):
        self.assertEqual(prep.affine(0.0, 0.0), prep.affine(0.0, 0.0, 0.0, 0.0))

    def test_black_deepens_and_white_lifts(self):
        image = self.ramp()
        black = prep.apply(image, {"black": 20.0}, "sRGB")
        white = prep.apply(image, {"white": 20.0}, "sRGB")
        self.assertEqual(float(black[0, 3, 0]), 0.0)
        self.assertGreater(float(white[0, 24, 0]), float(image[0, 24, 0]))
        self.assertAlmostEqual(float(black[0, -1, 0]), 1.0, places=3)

    @unittest.skipUnless(rust_engine.available(), "Rust engine not built")
    def test_rust_matches_python(self):
        image = self.ramp()
        for recipe in ({"black": 20.0}, {"white": 15.0}, {"black": 8.0, "white": 8.0, "lift": -10.0}):
            keyed = {"prep_" + k: v for k, v in recipe.items()}
            fast = rust_engine.prep_apply(image, json.dumps(keyed), "sRGB")
            slow = prep.apply(image, recipe, "sRGB")
            np.testing.assert_allclose(fast, slow, atol=2e-3)


if __name__ == "__main__":
    unittest.main()
