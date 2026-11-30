import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bridge import prep

# Golden values from the Negs test suite (prep.rs, controls_match_shipped_source_goldens):
# input [0.12, 0.54, 1.3] with a guided base of 0.43, one control at +-70 at a time.
# Order: highlights, shadows, boost, saturation, lift, gain, contrast, detail.
GOLDENS = [
    ([-70, 0, 0, 0, 0, 0, 0, 0], [0.0745500326, 0.49454987, 1.25454986]),
    ([70, 0, 0, 0, 0, 0, 0, 0], [0.141301692, 0.635856271, 1.53076482]),
    ([0, -70, 0, 0, 0, 0, 0, 0], [0.0149120986, 0.434911877, 1.19491184]),
    ([0, 70, 0, 0, 0, 0, 0, 0], [0.147525907, 0.663865328, 1.59819412]),
    ([0, 0, -70, 0, 0, 0, 0, 0], [0.271212071, 0.525894344, 0.986748159]),
    ([0, 0, 70, 0, 0, 0, 0, 0], [0.0132041276, 0.548926234, 1.51832855]),
    ([0, 0, 0, -70, 0, 0, 0, 0], [0.389348537, 0.515348494, 0.743348479]),
    ([0, 0, 0, 70, 0, 0, 0, 0], [-0.150463283, 0.563536465, 1.85553646]),
    ([0, 0, 0, 0, -70, 0, 0, 0], [-1.1133374, -0.105337858, 1.71866179]),
    ([0, 0, 0, 0, 70, 0, 0, 0], [0.999119461, 0.999539435, 1.00029945]),
    ([0, 0, 0, 0, 0, -70, 0, 0], [0.0238319524, 0.107632942, 0.259272844]),
    ([0, 0, 0, 0, 0, 70, 0, 0], [0.598631561, 2.7036171, 6.51263952]),
    ([0, 0, 0, 0, 0, 0, -70, 0], [0.213479191, 0.529696226, 1.10189855]),
    ([0, 0, 0, 0, 0, 0, 70, 0], [-0.00545662642, 0.552387655, 1.56182039]),
    ([0, 0, 0, 0, 0, 0, 0, -70], [0.0794987679, 0.499498576, 1.25949848]),
    ([0, 0, 0, 0, 0, 0, 0, 70], [0.159386605, 0.579386413, 1.33938634]),
]


class PrepMath(unittest.TestCase):
    def test_controls_match_negs_goldens(self):
        for p, expected in GOLDENS:
            highlights, shadows, boost, saturation, lift, gain, contrast, detail = p
            lut = prep.tone_lut(highlights, shadows)
            scale, offset = prep.affine(lift, gain)
            actual = prep._core(0.12, 0.54, 1.3, 0.43, (detail, boost, saturation, 0.0, 0.0), lut,
                                scale, offset, 1.5 ** (contrast / 100.0))
            for channel in range(3):
                tolerance = 2e-5 * max(abs(expected[channel]), 1.0)
                self.assertLessEqual(abs(actual[channel] - expected[channel]), tolerance,
                                     f"{p} channel {channel}: {actual[channel]} != {expected[channel]}")

    def test_schedule_matches_negs(self):
        self.assertEqual(prep.schedule(1600, 1068), (400, 267, 4))
        self.assertEqual(prep.schedule(641, 427), (320, 213, 3))
        self.assertEqual(prep.schedule(300, 1600), (300, 1600, 16))
        self.assertEqual(prep.schedule(6240, 4160), (1560, 1040, 15))

    def test_box_mean_matches_brute_force(self):
        for width, height in ((1, 1), (1, 9), (9, 1), (11, 7)):
            source = (((np.arange(width * height) * 29 % 71) - 20.0) / 13.0).reshape(height, width).astype(np.float32)
            for radius in (1, 2, 15):
                expected = np.empty_like(source)
                for y in range(height):
                    for x in range(width):
                        total = 0.0
                        for dy in range(-radius, radius + 1):
                            for dx in range(-radius, radius + 1):
                                total += float(source[min(max(y + dy, 0), height - 1), min(max(x + dx, 0), width - 1)])
                        expected[y, x] = total / (2 * radius + 1) ** 2
                np.testing.assert_allclose(prep.box_mean(source, radius), expected, atol=5e-7)

    def test_guided_base_keeps_constants_and_steps(self):
        for width, height in ((1, 1), (17, 9), (641, 427)):
            for value in (-2.0, 0.0, 0.18, 1.0, 8.0):
                result = prep.base_luma(np.full((height, width), value, np.float32))
                self.assertLess(float(np.abs(result - value).max()), 2e-5)
        width, height = 23, 17
        index = np.arange(width * height)
        x = (index % width).astype(np.float32)
        detail = ((index * 13 % 19) - 9.0) * 0.002
        source = np.where(x < 11, 0.1 + x * 0.003 + detail, 0.8 + x * 0.003 + detail).astype(np.float32).reshape(height, width)
        base = prep.base_luma(source)
        self.assertGreater(base[8, 11] - base[8, 10], 0.6)  # edge aware, not a global blur


class PrepFrame(unittest.TestCase):
    def frame(self):
        rng = np.random.default_rng(3)
        ramp = np.linspace(0.02, 0.95, 160, dtype=np.float32)
        image = np.stack([ramp] * 3, axis=-1)[None].repeat(90, axis=0)
        image[:, :, 0] *= 0.9
        return np.clip(image + rng.normal(0, 0.004, image.shape).astype(np.float32), 0, 1)

    def test_zero_is_an_exact_bypass(self):
        image = self.frame()
        self.assertIs(prep.apply(image, {}, "ProPhoto RGB"), image)
        self.assertIs(prep.apply(image, {"shadows": 0.0}, "sRGB"), image)

    def test_shadows_lift_dark_areas_more_than_bright_ones(self):
        image = self.frame()
        for space in ("sRGB", "ProPhoto RGB", "Adobe RGB (1998)"):
            result = prep.apply(image, {"shadows": 80}, space)
            self.assertEqual(result.shape, image.shape)
            self.assertTrue(np.isfinite(result).all())
            dark, bright = slice(0, 20), slice(140, 160)
            self.assertGreater(result[:, dark].mean() - image[:, dark].mean(), 0.02, space)
            self.assertLess(abs(result[:, bright].mean() - image[:, bright].mean()),
                            result[:, dark].mean() - image[:, dark].mean(), space)

    def test_highlights_negative_darkens_bright_areas(self):
        image = self.frame()
        result = prep.apply(image, {"highlights": -80}, "ProPhoto RGB")
        self.assertLess(result[:, 140:160].mean(), image[:, 140:160].mean() - 0.02)

    def test_saturation_and_color_boost_move_chroma(self):
        image = np.full((40, 60, 3), (0.5, 0.35, 0.3), np.float32)
        chroma = lambda a: float((a.max(axis=-1) - a.min(axis=-1)).mean())
        self.assertGreater(chroma(prep.apply(image, {"saturation": 60}, "sRGB")), chroma(image))
        self.assertLess(chroma(prep.apply(image, {"saturation": -60}, "sRGB")), chroma(image))
        self.assertGreater(chroma(prep.apply(image, {"color_boost": 60}, "sRGB")), chroma(image))


class PrepExposure(unittest.TestCase):
    """Negs "Prep exposure": a gain in linear light, applied before the other Prep controls."""

    def setUp(self):
        x, y = np.meshgrid(np.linspace(.05, .9, 40), np.linspace(.1, .8, 30))
        self.image = np.stack([x, y, (x + y) / 2], axis=-1).astype(np.float32)

    def test_zero_is_a_bypass_and_exposure_is_a_linear_gain(self):
        self.assertIs(prep.apply(self.image, {"exposure": 0}, "sRGB"), self.image)
        import colour
        out = prep.apply(self.image, {"exposure": 1}, "sRGB")
        linear = colour.RGB_COLOURSPACES["sRGB"].cctf_decoding
        np.testing.assert_allclose(linear(out), linear(self.image) * 2, rtol=2e-4, atol=1e-5)
        np.testing.assert_allclose(linear(prep.apply(self.image, {"exposure": -1}, "sRGB")),
                                   linear(self.image) / 2, rtol=2e-4, atol=1e-5)

    def test_exposure_comes_before_the_other_controls(self):
        both = prep.apply(self.image, {"exposure": 1, "shadows": 60}, "sRGB")
        after = prep.apply(prep.apply(self.image, {"exposure": 1}, "sRGB"), {"shadows": 60}, "sRGB")
        np.testing.assert_allclose(both, after, atol=1e-4)
        other_way = prep.apply(prep.apply(self.image, {"shadows": 60}, "sRGB"), {"exposure": 1}, "sRGB")
        self.assertGreater(np.abs(both - other_way).max(), 1e-3)


class PrepDetailByTone(unittest.TestCase):
    """Shadow detail / Highlight detail: the same fine detail as Midtone detail, limited to one tonal range."""

    def setUp(self):
        rng = np.random.default_rng(3)
        image = np.empty((120, 160, 3), np.float32)
        image[:, :80] = .18   # dark half
        image[:, 80:] = .80   # bright half
        image += rng.normal(0, .02, image.shape[:2])[..., None].astype(np.float32)
        self.image = np.clip(image, 0, 1)

    def spread(self, out, half):
        region = out[:, :80] if half == "dark" else out[:, 80:]
        return float(region[20:-20, 10:-10].std())

    def test_each_slider_acts_on_its_own_tones(self):
        base = prep.apply(self.image, {"contrast": 1}, "sRGB")
        high = prep.apply(self.image, {"highlight_detail": 100}, "sRGB")
        low = prep.apply(self.image, {"shadow_detail": 100}, "sRGB")
        self.assertGreater(self.spread(high, "bright"), self.spread(base, "bright") * 1.3)
        self.assertLess(self.spread(high, "dark"), self.spread(base, "dark") * 1.15)
        self.assertGreater(self.spread(low, "dark"), self.spread(base, "dark") * 1.3)
        self.assertLess(self.spread(low, "bright"), self.spread(base, "bright") * 1.15)

    def test_negative_values_soften_and_zero_is_a_bypass(self):
        soft = prep.apply(self.image, {"highlight_detail": -100}, "sRGB")
        flat = prep.apply(self.image, {"contrast": 1}, "sRGB")
        self.assertLess(self.spread(soft, "bright"), self.spread(flat, "bright"))
        self.assertIs(prep.apply(self.image, {"shadow_detail": 0, "highlight_detail": 0}, "sRGB"), self.image)


if __name__ == "__main__":
    unittest.main()
