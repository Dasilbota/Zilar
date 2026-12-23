import argparse
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np
import tifffile
from PIL import Image

from bridge import print_output as printing, rust_engine, worker

ROOT = Path(__file__).resolve().parents[1]
worker.configure_runtime()


def options(*fields):
    parser = argparse.ArgumentParser()
    printing.add_arguments(parser)
    result = parser.parse_args(fields)
    result.quality, result.preview = 90, False
    return result


@unittest.skipUnless(rust_engine.available(), "needs the Rust engine")
class SimulationCache(unittest.TestCase):
    def render(self, path, name, recipe, args):
        args.recipe, args.output, args.diagnostics = recipe, path / f"{name}.png", None
        worker.render(args, worker.profiles())
        with Image.open(path / f"{name}.png") as image:
            return np.asarray(image).copy()

    def setUp(self):
        self.folder = tempfile.TemporaryDirectory(dir=ROOT / ".runtime")
        self.path = Path(self.folder.name)
        x, y = np.meshgrid(np.linspace(0, 1, 96), np.linspace(0, 1, 64))
        pixels = (np.stack([x, y, (x + y) / 2], axis=-1) * 60000 + 2000).astype(np.uint16)
        self.args = options("--display-proof")
        self.args.input = self.path / "input.tif"
        tifffile.imwrite(self.args.input, pixels, photometric="rgb")
        self.args.film, self.args.paper, self.args.fast_color = "kodak_portra_400", "auto", False
        self.args.frame_fraction = 1
        worker._last_engine = worker._last_proof = None

    def tearDown(self):
        worker._last_engine = worker._last_proof = None
        self.folder.cleanup()

    def fresh(self, name, recipe):
        """The same render with nothing cached."""
        worker._last_engine = worker._last_proof = None
        return self.render(self.path, name, recipe, self.args)

    def test_grading_controls_regrade_without_simulating_and_match_a_fresh_render(self):
        graded = ('{"exposure": 0.4, "contrast": 25, "saturation": -15, "highlights": -20, '
                  '"curves": {"rgb": [[0, 0], [0.5, 0.58], [1, 1]]}}')
        with patch.object(rust_engine, "simulator", wraps=rust_engine.simulator) as engine:
            self.render(self.path, "a", "{}", self.args)
            cached = self.render(self.path, "b", graded, self.args)
            self.assertEqual(engine.call_count, 1, "a grading change must not simulate again")
            again = self.render(self.path, "c", '{"exposure": -0.3}', self.args)
            self.assertEqual(engine.call_count, 1)
        np.testing.assert_array_equal(cached, self.fresh("b2", graded))
        np.testing.assert_array_equal(again, self.fresh("c2", '{"exposure": -0.3}'))
        self.assertTrue(np.any(cached != self.fresh("a2", "{}")), "the grade must change the picture")

    def test_anything_before_or_inside_the_engine_simulates_again(self):
        with patch.object(rust_engine, "simulator", wraps=rust_engine.simulator) as engine:
            self.render(self.path, "a", "{}", self.args)
            for i, recipe in enumerate(('{"highlight_pull": 1.5}', '{"shadow_pull": 1}', '{"halation": 1.2}',
                                        '{"prep_exposure": 0.5}', '{"film_ev": 0.5}', "{}"), 1):
                self.render(self.path, f"r{i}", recipe, self.args)
                self.assertEqual(engine.call_count, i + 1, recipe)
