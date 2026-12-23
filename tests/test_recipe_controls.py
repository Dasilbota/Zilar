"""Film, print and scanner controls: every one starts at "no change", reaches the engine, and is validated."""

from dataclasses import fields
from pathlib import Path
import sys
import unittest

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge import worker
worker.configure_runtime()
from bridge import fast_color
from bridge.recipe import CHOICE_FIELDS, PHYSICAL_LIMITS, SPATIAL_FIELDS, Physical, make_params, parse_recipe

FILM = "kodak_portra_400"
PAPER = "kodak_portra_endura"
NEW = [f.name for f in fields(Physical)][[f.name for f in fields(Physical)].index("glare_rough"):]


def params(preview=False, **changes):
    return make_params(FILM, PAPER, Physical(**changes), preview=preview)


class DefaultsAreTheEngineValues(unittest.TestCase):
    """Starting values must equal what the engine already did, so old photos render the same."""

    def test_scanner_glare_and_film_gamma_defaults(self):
        base = params()
        d = Physical()
        self.assertEqual(base.scanner.unsharp_mask, (d.sc_unsharp_sigma, d.sc_unsharp_amount))
        self.assertEqual(base.scanner.lens_blur, d.sc_blur)
        self.assertEqual(base.scanner.white_correction, d.sc_white_on)
        self.assertEqual(base.scanner.black_correction, d.sc_black_on)
        self.assertEqual(base.scanner.white_level, d.sc_white)
        self.assertEqual(base.scanner.black_level, d.sc_black)
        self.assertEqual(base.print_render.glare.roughness, d.glare_rough)
        self.assertEqual(base.print_render.glare.blur, d.glare_blur)
        self.assertEqual(base.film_render.density_curve_gamma, d.film_gamma)

    def test_print_curves_and_diffusion_default_to_off_with_engine_values(self):
        from spektrafilm.runtime.params_schema import DiffusionFilterParams
        from spektrafilm.utils.morph_curves import PrintCurvesMorphParams
        base, d = params(), Physical()
        self.assertFalse(base.print_render.density_curves_morph.active)
        reference = PrintCurvesMorphParams()
        for name, key in (("gamma_factor", "pc_gamma"), ("gamma_factor_fast", "pc_fast"),
                          ("gamma_factor_slow", "pc_slow"), ("gamma_factor_red", "pc_red"),
                          ("gamma_factor_green", "pc_green"), ("gamma_factor_blue", "pc_blue"),
                          ("developer_exhaustion", "pc_exhaust")):
            self.assertEqual(getattr(reference, name), getattr(d, key), key)
        reference = DiffusionFilterParams()
        for prefix, filter_ in (("cd", base.camera.diffusion_filter), ("pd", base.enlarger.diffusion_filter)):
            self.assertFalse(filter_.active)
            for name, key in (("filter_family", "family"), ("strength", "strength"), ("spatial_scale", "scale"),
                              ("halo_warmth", "warmth"), ("core_intensity", "core_i"), ("core_size", "core_s"),
                              ("halo_intensity", "halo_i"), ("halo_size", "halo_s"),
                              ("bloom_intensity", "bloom_i"), ("bloom_size", "bloom_s")):
                self.assertEqual(getattr(reference, name), getattr(d, f"{prefix}_{key}"), f"{prefix}_{key}")

    def test_explicit_default_values_change_nothing(self):
        explicit = {f: getattr(Physical(), f) for f in NEW if f not in CHOICE_FIELDS}
        for preview in (False, True):
            a, b = params(preview=preview), make_params(FILM, PAPER, Physical(**explicit), preview=preview)
            for part in ("scanner", "film_render", "print_render", "enlarger", "camera"):
                self.assertEqual(getattr(a, part), getattr(b, part), f"{part} preview={preview}")

    def test_empty_recipe_is_the_default_physical(self):
        physical, post = parse_recipe({})
        self.assertEqual(physical, Physical())
        self.assertEqual(post, {})


class EachControlReachesTheEngine(unittest.TestCase):
    def test_print_curves(self):
        p = params(pc_on=True, pc_gamma=1.2, pc_fast=1.1, pc_slow=.9, pc_red=1.05, pc_green=.95, pc_blue=1.1,
                   pc_exhaust=.3)
        m = p.print_render.density_curves_morph
        self.assertTrue(m.active)
        self.assertEqual((m.gamma_factor, m.gamma_factor_fast, m.gamma_factor_slow, m.gamma_factor_red,
                          m.gamma_factor_green, m.gamma_factor_blue, m.developer_exhaustion),
                         (1.2, 1.1, .9, 1.05, .95, 1.1, .3))
        # The sliders alone do nothing until the checkbox is on.
        self.assertFalse(params(pc_gamma=1.4).print_render.density_curves_morph.active)

    def test_diffusion_filters_go_to_their_own_stage(self):
        p = params(cd_on=True, cd_family="cinebloom", cd_strength=1, cd_scale=2, cd_warmth=.5, cd_halo_i=2,
                   pd_on=True, pd_family="pro_mist", pd_strength=.25, pd_bloom_s=3)
        camera, enlarger = p.camera.diffusion_filter, p.enlarger.diffusion_filter
        self.assertEqual((camera.active, camera.filter_family, camera.strength, camera.spatial_scale,
                          camera.halo_warmth, camera.halo_intensity), (True, "cinebloom", 1, 2, .5, 2))
        self.assertEqual((enlarger.active, enlarger.filter_family, enlarger.strength, enlarger.bloom_size),
                         (True, "pro_mist", .25, 3))
        self.assertEqual(enlarger.halo_intensity, 1)
        self.assertFalse(params(cd_strength=1).camera.diffusion_filter.active)
        self.assertFalse(params(pd_strength=1).enlarger.diffusion_filter.active)

    def test_scanner_glare_and_film_gamma(self):
        p = params(sc_blur=1.5, sc_white_on=True, sc_white=.9, sc_black_on=True, sc_black=.05,
                   sc_unsharp_sigma=1.2, sc_unsharp_amount=2, glare_rough=.3, glare_blur=2, film_gamma=1.3)
        s = p.scanner
        self.assertEqual((s.lens_blur, s.white_correction, s.white_level, s.black_correction, s.black_level,
                          s.unsharp_mask), (1.5, True, .9, True, .05, (1.2, 2)))
        self.assertEqual((p.print_render.glare.roughness, p.print_render.glare.blur), (.3, 2))
        self.assertEqual(p.film_render.density_curve_gamma, 1.3)

    def test_preview_keeps_the_engine_rule_of_no_spatial_blur(self):
        p = params(preview=True, sc_blur=2, sc_unsharp_amount=3, glare_blur=2)
        self.assertEqual(p.scanner.lens_blur, 0)
        self.assertEqual(p.scanner.unsharp_mask, (0, 0))
        self.assertEqual(p.print_render.glare.blur, 0)

    def test_advanced_grain_multiplies_the_film_values(self):
        base = params().film_render.grain
        g = params(g_size_r=2, g_size_b=.5, g_layer_2=3, g_dmin=2, g_nonuni=2, g_blur=1.5, g_cloud=2,
                   g_micro_sigma=2, g_micro_clump=.5, grain_sublayers=False).film_render.grain
        self.assertEqual(g.particle_scale, (base.particle_scale[0]*2, base.particle_scale[1], base.particle_scale[2]*.5))
        self.assertEqual(g.particle_scale_layers[1], base.particle_scale_layers[1]*3)
        self.assertEqual(g.particle_scale_layers[0], base.particle_scale_layers[0])
        self.assertEqual(g.density_min, tuple(v*2 for v in base.density_min))
        for new, old in zip(g.uniformity, base.uniformity):
            self.assertAlmostEqual(1 - new, (1 - old)*2)
        self.assertAlmostEqual(g.blur, base.blur*1.5)
        self.assertAlmostEqual(g.blur_dye_clouds_um, base.blur_dye_clouds_um*2)
        self.assertEqual(g.micro_structure, (base.micro_structure[0]*2, base.micro_structure[1]*.5))
        self.assertFalse(g.sublayers_active)
        self.assertEqual(g.particle_area_um2, base.particle_area_um2)

    def test_advanced_grain_is_kept_in_the_preview(self):
        base = params(preview=True).film_render.grain
        g = params(preview=True, g_blur=2).film_render.grain
        self.assertTrue(g.active)
        self.assertAlmostEqual(g.blur, base.blur*2)

    def test_halation_threshold_keys_are_accepted_and_limited(self):
        # Only the Rust engine acts on them; the Python engine keeps the film as it is.
        self.assertEqual(Physical().h_thresh, 0)
        self.assertEqual(Physical().h_tsoft, 1)
        self.assertEqual(PHYSICAL_LIMITS["h_thresh"], (0, 6))
        self.assertEqual(PHYSICAL_LIMITS["h_tsoft"], (0, 4))
        self.assertIn("h_thresh", SPATIAL_FIELDS)
        self.assertIs(Physical().h_tluma, True)
        self.assertIn("h_tluma", SPATIAL_FIELDS)
        self.assertIs(parse_recipe({"h_tluma": False})[0].h_tluma, False)
        self.assertEqual(parse_recipe({"h_thresh": 6})[0].h_thresh, 6)
        with self.assertRaises(ValueError):
            parse_recipe({"h_thresh": 99})
        base = make_params(FILM, PAPER, Physical()).film_render.halation
        h = make_params(FILM, PAPER, Physical(h_thresh=1.5, h_tsoft=2)).film_render.halation
        self.assertEqual(h.halation_strength, base.halation_strength)

    def test_advanced_halation_multiplies_what_the_stock_preset_chose(self):
        for film in (FILM, "fujifilm_pro_400h"):
            base = make_params(film, PAPER, Physical()).film_render.halation
            h = make_params(film, PAPER, Physical(h_scatter_size=2, h_halo_size=3, h_core=2, h_tail=2, h_tailw=5,
                                                  h_str_r=2, h_str_g=3, h_str_b=4, h_sigma=2, h_decay=5,
                                                  h_protect=2, h_range=5)).film_render.halation
            self.assertEqual(h.scatter_spatial_scale, base.scatter_spatial_scale*2)
            self.assertEqual(h.halation_spatial_scale, base.halation_spatial_scale*3)
            self.assertEqual(h.scatter_core_um, tuple(v*2 for v in base.scatter_core_um))
            self.assertEqual(h.scatter_tail_um, tuple(v*2 for v in base.scatter_tail_um))
            self.assertTrue(all(0 <= v <= 1 for v in h.scatter_tail_weight))
            self.assertEqual(h.halation_strength,
                             (base.halation_strength[0]*2, base.halation_strength[1]*3, base.halation_strength[2]*4))
            self.assertEqual(h.halation_first_sigma_um, tuple(v*2 for v in base.halation_first_sigma_um))
            self.assertEqual(h.halation_bounce_decay, 1.0)
            self.assertEqual(h.protect_ev, base.protect_ev*2)
            self.assertEqual(h.boost_range, 1.0)

    def test_the_old_controls_still_work_together_with_the_new_ones(self):
        p = params(halation=2, scatter=1.5, boost=1, grain=1.5, couplers=.5, glare=3, h_core=2, g_blur=1.2)
        self.assertEqual((p.film_render.halation.halation_amount, p.film_render.halation.scatter_amount,
                          p.film_render.halation.boost_ev, p.film_render.dir_couplers.amount), (2, 1.5, 1, .5))
        self.assertAlmostEqual(p.print_render.glare.percent, .09)


class RecipeValidation(unittest.TestCase):
    def test_new_keys_are_accepted(self):
        physical, _ = parse_recipe({"pc_on": True, "pc_gamma": 1.2, "cd_family": "pro_mist", "pd_on": True,
                                    "sc_unsharp_amount": 0, "film_gamma": 1.1, "g_blur": 2, "h_core": .5,
                                    "grain_sublayers": False, "glare_blur": 0})
        self.assertTrue(physical.pc_on)
        self.assertEqual(physical.cd_family, "pro_mist")
        self.assertFalse(physical.grain_sublayers)
        self.assertEqual(physical.glare_blur, 0)

    def test_bad_values_are_refused(self):
        for bad in ({"pc_gamma": 3}, {"pc_gamma": "1"}, {"pc_on": 1}, {"cd_family": "nope"}, {"pd_family": 3},
                    {"film_gamma": 0}, {"sc_white": 2}, {"g_blur": float("nan")}, {"h_decay": -1},
                    {"cd_warmth": 2}, {"unknown_control": 1}, {"pc_gamma": True}):
            with self.assertRaises(ValueError, msg=str(bad)):
                parse_recipe(bad)

    def test_every_number_has_limits_that_contain_its_default(self):
        d = Physical()
        for name in NEW:
            value = getattr(d, name)
            if name in CHOICE_FIELDS or isinstance(value, bool):
                continue
            low, high = PHYSICAL_LIMITS[name]
            self.assertTrue(low <= value <= high, name)


class QuickColourTable(unittest.TestCase):
    image = np.stack([*np.meshgrid(np.linspace(.02, .96, 64), np.linspace(.04, .91, 48)),
                      np.full((48, 64), .4)], axis=-1).astype(np.float32)

    def test_spatial_controls_do_not_change_the_colour_table(self):
        base = fast_color.apply(self.image, FILM, PAPER)
        spatial = Physical(cd_on=True, pd_on=True, sc_blur=2, sc_unsharp_amount=3, g_blur=2, h_core=3, glare_rough=.2,
                           grain_sublayers=False)
        np.testing.assert_allclose(fast_color.apply(self.image, FILM, PAPER, spatial), base)

    def test_pointwise_controls_do_change_it(self):
        base = fast_color.apply(self.image, FILM, PAPER)
        for change in ({"film_gamma": 1.4}, {"pc_on": True, "pc_gamma": 1.3}):
            changed = fast_color.apply(self.image, FILM, PAPER, Physical(**change))
            self.assertGreater(np.mean(np.abs(changed - base)), .005, change)

    def test_spatial_field_list_names_real_controls(self):
        names = {f.name for f in fields(Physical)}
        self.assertTrue(set(SPATIAL_FIELDS) <= names)


class RenderedImages(unittest.TestCase):
    """Whole-pipeline renders (CPU, small image): each new control changes the picture, defaults do not."""

    @classmethod
    def setUpClass(cls):
        x, y = np.meshgrid(np.linspace(.02, .96, 72), np.linspace(.04, .91, 54))
        image = np.stack([x, y, (x + y)/2], axis=-1).astype(np.float32)
        image[10:30, 20:50] = .95
        cls.image = image

    def render(self, **changes):
        physical = Physical(grain_on=False, glare_on=False, boost=3, **changes)
        return worker.simulator(FILM, PAPER, False, physical).process(self.image)

    def test_each_new_control_changes_the_image_and_is_finite(self):
        base = self.render()
        for change in ({"film_gamma": 1.3}, {"pc_on": True, "pc_gamma": 1.3}, {"pd_on": True, "pd_strength": 1, "pd_scale": 4},
                       {"cd_on": True, "cd_strength": 1, "cd_scale": 4}, {"sc_blur": 2}, {"sc_unsharp_amount": 3},
                       {"sc_white_on": True, "sc_white": .9}, {"h_str_r": 4, "h_sigma": 3}):
            image = self.render(**change)
            self.assertTrue(np.isfinite(image).all(), change)
            self.assertGreater(np.mean(np.abs(image - base)), 1e-4, change)

    def test_defaults_render_exactly_like_no_new_keys(self):
        explicit = {f: getattr(Physical(), f) for f in NEW if f not in CHOICE_FIELDS}
        np.testing.assert_array_equal(self.render(**explicit), self.render())


class MonochromeGrain(unittest.TestCase):
    def test_per_colour_sizes_do_not_apply_to_monochrome_grain(self):
        colour = make_params(FILM, PAPER, Physical(g_size_g=2)).film_render.grain.particle_scale
        default = make_params(FILM, PAPER, Physical()).film_render.grain.particle_scale
        self.assertNotEqual(colour, default)
        mono = make_params(FILM, PAPER, Physical(g_size_g=2, grain_mono=True)).film_render.grain.particle_scale
        self.assertEqual(mono, default)
        other = make_params(FILM, PAPER, Physical(g_blur=2, grain_mono=True)).film_render.grain.blur
        self.assertAlmostEqual(other, make_params(FILM, PAPER, Physical()).film_render.grain.blur * 2)


class ScatterIndependentOfHalation(unittest.TestCase):
    def halo(self, **changes):
        return make_params(FILM, PAPER, Physical(**changes)).film_render.halation

    def test_halation_switch_keeps_scatter(self):
        off = self.halo(halation_on=False, boost=2)
        self.assertTrue(off.active)
        self.assertEqual(off.halation_amount, 0)
        self.assertEqual(off.boost_ev, 0)
        self.assertEqual(off.scatter_amount, 1)

    def test_everything_off_skips_the_stage(self):
        self.assertFalse(self.halo(halation_on=False, scatter=0).active)

    def test_halation_on_is_unchanged(self):
        on = self.halo(boost=2)
        self.assertTrue(on.active)
        self.assertEqual((on.halation_amount, on.scatter_amount, on.boost_ev), (1, 1, 2))


class CouplerSpread(unittest.TestCase):
    def couplers(self, preview=False, **changes):
        return make_params(FILM, PAPER, Physical(**changes), preview=preview).film_render.dir_couplers

    def test_defaults_leave_engine_values(self):
        c = self.couplers()
        self.assertEqual((c.diffusion_size_um, c.diffusion_tail_um, c.diffusion_tail_weight), (20, 200, .06))

    def test_values_apply(self):
        c = self.couplers(dc_size=40, dc_tail=300, dc_tailw=.1)
        self.assertEqual((c.diffusion_size_um, c.diffusion_tail_um, c.diffusion_tail_weight), (40, 300, .1))

    def test_inhibition_defaults_leave_the_film_untouched(self):
        base = make_params(FILM, PAPER, Physical()).film_render.dir_couplers
        c = self.couplers()
        self.assertEqual((c.inhibition_samelayer, c.inhibition_interlayer), (base.inhibition_samelayer, base.inhibition_interlayer))
        self.assertEqual(c, base)

    def test_inhibition_multiplies_the_films_own_values(self):
        base = make_params(FILM, PAPER, Physical()).film_render.dir_couplers
        c = self.couplers(dc_same=2, dc_inter=.5)
        self.assertAlmostEqual(c.inhibition_samelayer, base.inhibition_samelayer * 2)
        self.assertAlmostEqual(c.inhibition_interlayer, base.inhibition_interlayer * .5)
        self.assertEqual(c.diffusion_size_um, base.diffusion_size_um)

    def test_quick_preview_keeps_spread_off(self):
        self.assertEqual(self.couplers(preview=True, dc_size=40).diffusion_size_um, 0)


class SpectralOptions(unittest.TestCase):
    def test_defaults_leave_engine_values(self):
        base = make_params(FILM, PAPER, Physical())
        self.assertEqual(base.settings.spectral_gaussian_blur, 0.0)
        self.assertEqual(base.camera.filter_uv[0], 0.0)   # the engine's UV filter stays off; Zilar has no control for it

    def test_value_applies(self):
        p = make_params(FILM, PAPER, Physical(spectral_blur=3))
        self.assertEqual(p.settings.spectral_gaussian_blur, 3)
        self.assertEqual(p.camera.filter_uv[0], 0.0)

    def test_a_recipe_saved_by_the_retired_uv_option_still_opens(self):
        parsed = parse_recipe({"uv_filter": True, "spectral_blur": 2})
        self.assertEqual(parsed[0].spectral_blur, 2)

    def test_colour_table_gets_it_too(self):
        p = make_params(FILM, PAPER, Physical(spectral_blur=3), lut=True)
        self.assertEqual(p.settings.spectral_gaussian_blur, 3)


class LensBlurPreflashGlare(unittest.TestCase):
    def test_defaults_leave_engine_values(self):
        p = make_params(FILM, PAPER, Physical())
        self.assertEqual(p.camera.lens_blur_um, 0)
        self.assertEqual((p.enlarger.preflash_y_filter_shift, p.enlarger.preflash_m_filter_shift), (0, 0))

    def test_lens_blur_reaches_the_engine_even_in_preview(self):
        self.assertEqual(make_params(FILM, PAPER, Physical(lens_blur=12)).camera.lens_blur_um, 12)
        self.assertEqual(make_params(FILM, PAPER, Physical(lens_blur=12), preview=True).camera.lens_blur_um, 12)

    def test_lens_blur_stays_out_of_the_colour_table(self):
        self.assertEqual(make_params(FILM, PAPER, Physical(lens_blur=12), lut=True).camera.lens_blur_um, 0)

    def test_preflash_tint_uses_the_filter_scale(self):
        p = make_params(FILM, PAPER, Physical(preflash_y=.5, preflash_m=-1))
        self.assertEqual((p.enlarger.preflash_y_filter_shift, p.enlarger.preflash_m_filter_shift), (15, -30))

    def test_glare_roughness_up_to_two(self):
        self.assertEqual(make_params(FILM, PAPER, Physical(glare_rough=2)).print_render.glare.roughness, 2)


class ExposureCompensation(unittest.TestCase):
    def comp(self, **changes):
        return make_params(FILM, PAPER, Physical(**changes)).enlarger.print_exposure_compensation

    def test_default_behaviour_is_unchanged(self):
        self.assertTrue(self.comp())               # film_ev 0: the engine's own value, no effect
        self.assertFalse(self.comp(film_ev=1))     # as in the original plugin

    def test_switch_turns_it_on(self):
        self.assertTrue(self.comp(film_ev=1, print_comp=True))

    def test_quick_colour_table_follows_the_switch(self):
        self.assertFalse(make_params(FILM, PAPER, Physical(film_ev=1), lut=True).enlarger.print_exposure_compensation)
        self.assertTrue(make_params(FILM, PAPER, Physical(film_ev=1, print_comp=True), lut=True).enlarger.print_exposure_compensation)


if __name__ == "__main__":
    unittest.main()
