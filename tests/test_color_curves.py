"""Colour curves (Hue vs Hue / Sat / Lum, Lum vs Sat): neutral by default, same result native and vectorised."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

import numpy as np
from scipy.interpolate import PchipInterpolator

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge import worker
worker.configure_runtime()
from bridge import color_curves, grade, pixel_ops
from bridge.recipe import parse_recipe

WEIGHTS = np.array([.2126, .7152, .0722])
FLAT = [[0, .5], [1, .5]]


def luma(rgb):
    return rgb @ WEIGHTS


def hue_of(rgb):
    r, g, b = rgb
    return np.degrees(np.arctan2(np.sqrt(3) * (g - b), 2 * r - g - b)) % 360


class SmoothCurveTest(unittest.TestCase):
    def test_matches_scipy_pchip(self):
        points = [(0, .2), (.2, .35), (.5, .9), (.7, .4), (1, .6)]
        grid = np.linspace(0, 1, 301)
        reference = PchipInterpolator([p[0] for p in points], [p[1] for p in points])(grid)
        np.testing.assert_allclose(color_curves.smooth(points, False, grid), reference, atol=1e-12)

    def test_passes_through_its_points_and_never_overshoots(self):
        points = [(0, .5), (.25, .9), (.3, .1), (.8, .6), (1, .5)]
        xs = np.array([p[0] for p in points])
        ys = np.array([p[1] for p in points])
        np.testing.assert_allclose(color_curves.smooth(points, False, xs), ys, atol=1e-12)
        values = color_curves.smooth(points, False, np.linspace(0, 1, 2001))
        self.assertGreaterEqual(values.min(), ys.min() - 1e-12)
        self.assertLessEqual(values.max(), ys.max() + 1e-12)

    def test_hue_curve_is_continuous_across_red(self):
        # The two ends disagree on purpose: they are averaged, so there is no jump at red.
        points = [(0, .9), (.4, .5), (1, .3)]
        values = color_curves.smooth(points, True, np.array([0, 1e-6, 1 - 1e-6, 1]))
        np.testing.assert_allclose(values, .6, atol=1e-3)

    def test_two_flat_points_are_neutral(self):
        luts, on = color_curves.tables({k: FLAT for k in color_curves.KEYS})
        self.assertFalse(on.any())
        self.assertTrue((luts[0] == 0).all() and (luts[2] == 0).all())
        self.assertTrue((luts[1] == 1).all() and (luts[3] == 1).all())


class ColourCurveGradeTest(unittest.TestCase):
    def run_grade(self, rgb, curves, space="sRGB", native=False):
        post = {"curves": curves}
        with patch.object(pixel_ops, "LARGE_IMAGE", 0 if native else 10**12):
            return grade.grade(rgb.astype(np.float32), post, space)

    def test_native_kernel_and_vectorised_copy_agree(self):
        rng = np.random.default_rng(7)
        rgb = rng.uniform(0, 1, (48, 61, 3)).astype(np.float32)
        curves = {"hue_hue": [[0, .5], [.2, .7], [.6, .3], [1, .5]],
                  "hue_sat": [[0, .5], [.35, .2], [.7, .8], [1, .5]],
                  "hue_lum": [[0, .5], [.5, .65], [1, .5]],
                  "lum_sat": [[0, .5], [.5, .3], [1, .5]]}
        for space in ("sRGB", "Display P3", "ProPhoto RGB"):
            with self.subTest(space=space):
                np.testing.assert_allclose(self.run_grade(rgb, curves, space, True),
                                           self.run_grade(rgb, curves, space, False), atol=2e-6, rtol=0)

    def test_only_the_edited_curves_act(self):
        rng = np.random.default_rng(3)
        rgb = rng.uniform(0, 1, (30, 40, 3)).astype(np.float32)
        base = self.run_grade(rgb, {"rgb": [[0, 0], [.4, .45], [1, 1]]})
        flat = {k: FLAT for k in color_curves.KEYS}
        np.testing.assert_array_equal(self.run_grade(rgb, {"rgb": [[0, 0], [.4, .45], [1, 1]], **flat}), base)

    def test_greys_and_near_greys_stay_put(self):
        grey = np.linspace(0, 1, 21, dtype=np.float32)[:, None, None] * np.ones((1, 4, 3), np.float32)
        curves = {"hue_hue": [[0, 1], [1, 1]], "hue_sat": [[0, 1], [1, 1]], "hue_lum": [[0, 1], [1, 1]]}
        np.testing.assert_allclose(self.run_grade(grey, curves), grey, atol=1e-6)
        near = grey.copy()
        near[..., 0] += .002
        out = self.run_grade(np.clip(near, 0, .99), curves)
        self.assertLess(np.abs(out - np.clip(near, 0, .99)).max(), .01)

    def test_hue_vs_hue_turns_the_colour_and_keeps_brightness(self):
        orange = np.array([[[.8, .45, .2]]], np.float32)
        # y = 1 everywhere: +60 degrees.
        out = self.run_grade(orange, {"hue_hue": [[0, 1], [1, 1]]})[0, 0].astype(np.float64)
        self.assertAlmostEqual((hue_of(out) - hue_of(orange[0, 0].astype(np.float64))) % 360, 60, delta=.5)
        self.assertAlmostEqual(luma(out), luma(orange[0, 0].astype(np.float64)), places=5)

    def test_hue_vs_hue_only_moves_the_colours_it_points_at(self):
        blue = np.array([[[.2, .35, .9]]], np.float32)       # about 220 degrees
        red = np.array([[[.9, .25, .2]]], np.float32)        # about 5 degrees
        curve = {"hue_hue": [[0, .5], [.0103, 1], [.05, .5], [1, .5]]}   # peak right on the red
        self.assertTrue(np.allclose(self.run_grade(blue, curve), blue, atol=1e-6))
        self.assertGreater(np.abs(self.run_grade(red, curve) - red).max(), .005)

    def test_hue_vs_sat_scales_chroma_and_keeps_brightness(self):
        green = np.array([[[.3, .7, .35]]], np.float32)
        none = self.run_grade(green, {"hue_sat": [[0, 0], [1, 0]]})[0, 0].astype(np.float64)   # factor 0
        self.assertAlmostEqual(luma(none), luma(green[0, 0].astype(np.float64)), places=5)
        self.assertLess(none.max() - none.min(), .02)
        more = self.run_grade(green, {"hue_sat": [[0, 1], [1, 1]]})[0, 0].astype(np.float64)   # factor 2
        self.assertAlmostEqual(luma(more), luma(green[0, 0].astype(np.float64)), places=5)
        self.assertGreater(more.max() - more.min(), 1.5 * (green.max() - green.min()))

    def test_hue_vs_lum_moves_brightness(self):
        sky = np.array([[[.35, .5, .8]]], np.float32)
        out = self.run_grade(sky, {"hue_lum": [[0, 0], [1, 0]]})[0, 0]
        self.assertLess(luma(out.astype(np.float64)), luma(sky[0, 0].astype(np.float64)) - .15)

    def test_lum_vs_sat_follows_brightness(self):
        dark = np.array([[[.1, .12, .3]]], np.float32)
        light = np.array([[[.7, .8, .95]]], np.float32)
        curves = {"lum_sat": [[0, 0], [.5, .5], [1, .5]]}   # shadows desaturated, highlights untouched
        d = self.run_grade(dark, curves)[0, 0]
        self.assertLess(d.max() - d.min(), (dark.max() - dark.min()) * .8)
        np.testing.assert_allclose(self.run_grade(light, curves), light, atol=1e-4)


class RecipeColourCurveTest(unittest.TestCase):
    def test_parse_keeps_edited_and_drops_neutral_colour_curves(self):
        _, post = parse_recipe({"curves": {"hue_hue": [[0, .5], [.3, .8], [1, .5]],
                                           "hue_sat": [[0, .5], [1, .5]]}})
        self.assertEqual(list(post["curves"]), ["hue_hue"])
        self.assertEqual(post["curves"]["hue_hue"], [(0, .5), (.3, .8), (1, .5)])

    def test_tone_curves_keep_their_rule(self):
        _, post = parse_recipe({"curves": {"rgb": [[0, 0], [1, 1]], "red": [[0, 0], [.5, .7], [1, 1]]}})
        self.assertEqual(list(post["curves"]), ["red"])

    def test_colour_curves_obey_the_same_point_rules(self):
        for bad in ([[0, .5]], [[0, .5], [0, .6], [1, .5]], [[.1, .5], [1, .5]], [[0, 1.2], [1, .5]]):
            with self.assertRaises(ValueError):
                parse_recipe({"curves": {"hue_hue": bad}})


if __name__ == "__main__":
    unittest.main()


class ColourMixerTest(unittest.TestCase):
    ORANGE = np.array([[[.7, .4063, .25]]], np.float32)   # hue 20 degrees, the orange centre
    GREEN = np.array([[[.45, .7, .2]]], np.float32)      # hue 90 degrees, leaf green
    BLUE = np.array([[[.2, .35, .9]]], np.float32)

    def mixed(self, rgb, mixer, curves=None, space="sRGB"):
        post = {"mixer": mixer}
        if curves:
            post["curves"] = curves
        return grade.grade(rgb.astype(np.float32), post, space)[0, 0].astype(np.float64)

    def test_a_mixer_with_nothing_moved_changes_nothing(self):
        _, post = parse_recipe({"mixer": {"red": {"hue": 0, "saturation": 0, "luminance": 0}, "green": {}}})
        self.assertNotIn("mixer", post)
        rng = np.random.default_rng(11)
        rgb = rng.uniform(0, 1, (20, 30, 3)).astype(np.float32)
        np.testing.assert_array_equal(grade.grade(rgb, {}, "sRGB"), grade.grade(rgb, post, "sRGB"))

    def test_parse_keeps_only_the_colours_that_moved_and_checks_the_range(self):
        _, post = parse_recipe({"mixer": {"orange": {"luminance": -30}, "blue": {"hue": 0}}})
        self.assertEqual(post["mixer"], {"orange": {"hue": 0.0, "saturation": 0.0, "luminance": -30.0}})
        for bad in ({"pink": {"hue": 5}}, {"red": {"tone": 5}}, {"red": {"hue": 101}}, {"red": {"hue": "a"}}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                parse_recipe({"mixer": bad})

    def test_luminance_darkens_its_colour_and_leaves_far_colours_alone(self):
        orange = self.mixed(self.ORANGE, {"orange": {"luminance": -50}})
        self.assertLess(luma(orange), luma(self.ORANGE[0, 0].astype(np.float64)) - .05)
        # Still a clearly orange colour, not a grey one.
        self.assertGreater(orange.max() - orange.min(), .8 * (self.ORANGE.max() - self.ORANGE.min()))
        np.testing.assert_allclose(self.mixed(self.BLUE, {"orange": {"luminance": -50}}), self.BLUE[0, 0], atol=1e-6)
        np.testing.assert_allclose(self.mixed(self.GREEN, {"orange": {"luminance": -50}}), self.GREEN[0, 0], atol=1e-6)

    def test_saturation_scales_the_colour_and_keeps_its_brightness(self):
        grey = self.mixed(self.GREEN, {"green": {"saturation": -100}})
        self.assertAlmostEqual(luma(grey), luma(self.GREEN[0, 0].astype(np.float64)), places=5)
        self.assertLess(grey.max() - grey.min(), .04)   # from a spread of .5
        more = self.mixed(self.GREEN, {"green": {"saturation": 100}})
        self.assertGreater(more.max() - more.min(), 1.5 * (self.GREEN.max() - self.GREEN.min()))

    def test_hue_turns_the_colour_by_up_to_sixty_degrees(self):
        out = self.mixed(self.ORANGE, {"orange": {"hue": 100}})
        turned = (hue_of(out) - hue_of(self.ORANGE[0, 0].astype(np.float64))) % 360
        self.assertAlmostEqual(turned, 60, delta=.7)

    def test_skin_and_leaves_land_in_the_colours_a_photographer_expects(self):
        # Measured on a photo: skin near 18 degrees, leaves near 80, a red cap near 358.
        def share(hue_deg, colour):
            from bridge.color_curves import SIZE, LIGHT_RANGE, tables
            luts, _ = tables({}, {colour: {"luminance": 100}})
            return luts[2][int(round(hue_deg / 360 * SIZE))] / LIGHT_RANGE
        self.assertLess(share(18, "red"), .10)
        self.assertGreater(share(18, "orange"), .85)
        self.assertGreater(share(80, "green"), .60)
        self.assertGreater(share(358, "red"), .95)

    def test_neighbours_follow_a_little_and_greys_stay_put(self):
        yellowish = np.array([[[.8, .7, .2]]], np.float32)             # about 50 degrees, between orange and yellow
        out = self.mixed(yellowish, {"orange": {"luminance": -60}})
        self.assertLess(luma(out), luma(yellowish[0, 0].astype(np.float64)))
        grey = np.full((1, 1, 3), .4, np.float32)
        np.testing.assert_allclose(self.mixed(grey, {"orange": {"luminance": -100, "saturation": 100}}), grey[0, 0], atol=1e-6)

    def test_the_mixer_and_the_curves_add_up(self):
        mixer = {"green": {"luminance": -40}}
        curve = {"hue_lum": [[0, .5], [.12, .5], [.25, .4], [.38, .5], [1, .5]]}   # also darkens green
        alone = luma(self.mixed(self.GREEN, mixer))
        curve_only = luma(grade.grade(self.GREEN, {"curves": curve}, "sRGB")[0, 0].astype(np.float64))
        both = luma(self.mixed(self.GREEN, mixer, curve))
        start = luma(self.GREEN[0, 0].astype(np.float64))
        self.assertLess(both, min(alone, curve_only))
        self.assertAlmostEqual(start - both, (start - alone) + (start - curve_only), delta=.01)

    def test_native_kernel_and_vectorised_copy_agree(self):
        rng = np.random.default_rng(5)
        rgb = rng.uniform(0, 1, (40, 50, 3)).astype(np.float32)
        post = {"mixer": {"orange": {"luminance": -35, "saturation": 10}, "green": {"saturation": -60, "hue": 20},
                          "blue": {"luminance": 25}}}
        for space in ("sRGB", "ProPhoto RGB"):
            with self.subTest(space=space):
                with patch.object(pixel_ops, "LARGE_IMAGE", 0):
                    native = grade.grade(rgb, post, space)
                with patch.object(pixel_ops, "LARGE_IMAGE", 10**12):
                    vector = grade.grade(rgb, post, space)
                np.testing.assert_allclose(native, vector, atol=2e-6, rtol=0)

    def test_the_rust_engine_gives_the_same_result(self):
        from bridge import rust_engine
        if rust_engine.module() is None:
            self.skipTest("The Rust engine is not built here.")
        import json
        rng = np.random.default_rng(9)
        rgb = rng.uniform(0, 1, (36, 44, 3)).astype(np.float32)
        recipe = {"mixer": {"orange": {"luminance": -35, "saturation": 10}, "green": {"saturation": -60, "hue": 20},
                            "aqua": {"hue": -40}, "magenta": {"luminance": 25}},
                  "curves": {"hue_sat": [[0, .5], [.35, .3], [1, .5]]}, "contrast": 10}
        _, post = parse_recipe(recipe)
        expected = grade.grade(rgb, post, "sRGB")
        got = rust_engine.grade(rgb, json.dumps(recipe), "sRGB")
        np.testing.assert_allclose(np.asarray(got), expected, atol=3e-4, rtol=0)

    def test_the_setup_file_gives_the_same_result_in_rust_and_in_python(self):
        from bridge import rust_engine
        if rust_engine.module() is None:
            self.skipTest("The Rust engine is not built here.")
        import json
        from bridge.color_curves import MIXER_COLORS, mixer_setup
        setup = mixer_setup()
        self.assertEqual(setup["hue_degrees"], 60.0)
        rng = np.random.default_rng(21)
        rgb = rng.uniform(0, 1, (30, 40, 3)).astype(np.float32)
        recipe = json.dumps({"mixer": {"yellow": {"hue": 80, "saturation": -30}, "green": {"luminance": -40}}})
        # The engine's built-in setup (nothing sent) is the one in assets/mixer.json.
        builtin = np.asarray(rust_engine.module().grade_apply(rgb, recipe, "sRGB"))
        np.testing.assert_allclose(np.asarray(rust_engine.grade(rgb, recipe, "sRGB")), builtin, atol=1e-6, rtol=0)
        # A different file changes both engines in the same way: send other centres straight to Rust, and to Python.
        other = {"centres": dict(zip(MIXER_COLORS, (0, 15, 45, 85, 170, 220, 270, 310))), "hue_degrees": 40}
        sent = json.dumps({**json.loads(recipe), "mixer_setup": other})
        rust = np.asarray(rust_engine.module().grade_apply(rgb, sent, "sRGB"))
        self.assertGreater(np.abs(rust - builtin).max(), .01)
        from bridge import color_curves
        _, post = parse_recipe(json.loads(recipe))
        luts, on = color_curves.tables({}, post["mixer"], {"centres": tuple(other["centres"].values()), "hue_degrees": 40})
        with patch.object(color_curves, "tables", lambda curves, mixer=None, setup=None: (luts, on)):
            python = grade.grade(rgb, post, "sRGB")
        np.testing.assert_allclose(rust, python, atol=3e-4, rtol=0)

    def test_a_missing_or_damaged_setup_file_falls_back_to_the_defaults(self):
        from bridge import color_curves
        color_curves.mixer_setup.cache_clear()
        with patch.object(color_curves.Path, "read_text", side_effect=OSError("gone")):
            self.assertEqual(color_curves.mixer_setup()["hue_degrees"], 60.0)
        color_curves.mixer_setup.cache_clear()
        with patch.object(color_curves.Path, "read_text", return_value='{"centres": {"red": 5}}'):
            self.assertEqual(color_curves.mixer_setup()["centres"][0], 0)
        color_curves.mixer_setup.cache_clear()

    def test_the_rust_engine_ignores_a_mixer_with_nothing_moved(self):
        from bridge import rust_engine
        if rust_engine.module() is None:
            self.skipTest("The Rust engine is not built here.")
        import json
        rng = np.random.default_rng(13)
        rgb = rng.uniform(0, 1, (24, 30, 3)).astype(np.float32)
        base = {"contrast": 10, "curves": {"hue_sat": [[0, .5], [.35, .3], [1, .5]]}}
        flat = {**base, "mixer": {"red": {"hue": 0, "saturation": 0, "luminance": 0}, "blue": {}}}
        np.testing.assert_array_equal(np.asarray(rust_engine.grade(rgb, json.dumps(flat), "sRGB")),
                                      np.asarray(rust_engine.grade(rgb, json.dumps(base), "sRGB")))
