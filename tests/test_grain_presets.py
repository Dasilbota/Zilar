import json, subprocess, sys, tempfile, unittest
from pathlib import Path
import numpy as np, tifffile
from PIL import ImageCms

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge import grain_presets
from bridge.recipe import parse_recipe

WORKER = ROOT / "bridge" / "worker.py"


class GrainTable(unittest.TestCase):
    def test_known_values(self):
        self.assertAlmostEqual(grain_presets.factor("kodak_gold_200"), 5.0 / 10.5)
        self.assertAlmostEqual(grain_presets.factor("kodak_portra_400"), 4.5 / 10.5)
        self.assertAlmostEqual(grain_presets.factor("negs_kodak_portra_400nc"), 4.5 / 10.5)
        self.assertAlmostEqual(grain_presets.factor("negs_agfa_portrait_xps_160"), 3.5 / 10.5)

    def test_slides_use_their_own_reference(self):
        self.assertAlmostEqual(grain_presets.factor("fujifilm_provia_100f", positive=True), 8.0 / 18.5)
        self.assertAlmostEqual(grain_presets.factor("kodak_kodachrome_64", positive=True), 10.0 / 18.5)
        self.assertAlmostEqual(grain_presets.factor("negs_fujifilm_velvia_100f", positive=True), 8.0 / 18.5)

    def test_black_and_white_is_unchanged(self):
        self.assertEqual(grain_presets.factor("kodak_trix", positive=True, bw=True), 1.0)
        self.assertEqual(grain_presets.factor("kodak_doublex", bw=True), 1.0)

    def test_unknown_film_is_unchanged(self):
        self.assertEqual(grain_presets.factor("not_a_film"), 1.0)
        self.assertEqual(grain_presets.factor("negs_not_a_film"), 1.0)

    def test_limits(self):
        for film in grain_presets.table():
            if film != "defaults":
                self.assertTrue(0.2 <= grain_presets.factor(film) <= 3.0, film)

    def test_installed_negs_films_without_a_preset(self):
        # The four Eterna-CP print films have no entry in the table, so they keep the generic grain.
        names = [p.stem[len("negs_"):] for p in (ROOT / "assets" / "stocks-negs").glob("negs_*.json")]
        self.assertEqual(sorted(n for n in names if grain_presets.rms(n) is None),
                         ["fujifilm_eterna_cp_3513di", "fujifilm_eterna_cp_3514di",
                          "fujifilm_eterna_cp_3521xd", "fujifilm_eterna_cp_3523xd"])

    def test_recipe_flag(self):
        self.assertFalse(parse_recipe({})[0].grain_per_film)
        self.assertTrue(parse_recipe({"grain_per_film": True})[0].grain_per_film)
        with self.assertRaises(ValueError):
            parse_recipe({"grain_per_film": 1})


class NewEngineGrain(unittest.TestCase):
    def test_every_catalog_film_has_an_entry(self):
        sys.path.insert(0, str(ROOT))
        from bridge import worker
        worker.configure_runtime()
        missing = [f for f in worker.profiles()["film"] if grain_presets.new_grain_settings(f, parse_recipe({})[0]) is None]
        self.assertEqual(missing, [])

    def test_values_follow_the_controls(self):
        base = grain_presets.new_grain_settings("kodak_portra_400", parse_recipe({})[0])
        self.assertEqual(base.rms_granularity, [4.5, 4.5, 4.5])
        self.assertFalse(base.bw)
        strong = grain_presets.new_grain_settings("kodak_portra_400", parse_recipe({"grain": 2, "g_size_b": 4})[0])
        self.assertEqual(strong.rms_granularity, [9.0, 9.0, 36.0])
        mono = grain_presets.new_grain_settings("kodak_portra_400", parse_recipe({"grain_mono": True, "g_size_b": 4})[0])
        self.assertEqual(mono.rms_granularity, [4.5, 4.5, 4.5])
        self.assertTrue(grain_presets.new_grain_settings("kodak_doublex", parse_recipe({})[0]).bw)

    def test_grain_sharpening_follows_the_controls(self):
        base = grain_presets.new_grain_settings("kodak_portra_400", parse_recipe({})[0])
        more = grain_presets.new_grain_settings("kodak_portra_400", parse_recipe({"g_usm_sigma": 2, "g_usm_amount": 0})[0])
        self.assertEqual((more.mult_usm_sigma, more.mult_usm_amount), (base.mult_usm_sigma * 2, 0))

    def test_unknown_film_has_no_entry(self):
        self.assertIsNone(grain_presets.new_grain_settings("not_a_film", parse_recipe({})[0]))


class GrainRender(unittest.TestCase):
    def setUp(self):
        runtime = ROOT / ".runtime"; runtime.mkdir(exist_ok=True)
        self.folder = tempfile.TemporaryDirectory(dir=runtime, prefix="pfg ")
        self.addCleanup(self.folder.cleanup)
        self.work = Path(self.folder.name)
        flat = np.full((160, 160, 3), 0.46)
        icc = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
        self.source = self.work / "flat.tif"
        tifffile.imwrite(self.source, np.rint(flat * 65535).astype(np.uint16), photometric="rgb", iccprofile=icc)

    def noise(self, film, strength=1, per_film=False):
        out = self.work / f"{film}-{strength}-{per_film}.tif"
        recipe = {"halation_on": False, "scatter": 0, "couplers_on": False, "glare_on": False,
                  "grain": strength, "grain_per_film": per_film}
        r = subprocess.run([sys.executable, str(WORKER), "render", "--input", str(self.source), "--output", str(out),
                            "--film", film, "--paper", "kodak_portra_endura", "--recipe", json.dumps(recipe)],
                           cwd=ROOT, capture_output=True, timeout=900)
        self.assertEqual(r.returncode, 0, r.stderr.decode("utf-8", "replace"))
        img = tifffile.imread(out).astype(np.float64) / 65535
        return float(img[40:120, 40:120].mean(axis=2).std())

    def test_fine_film_gets_much_less_grain_with_the_newer_model(self):
        # Measured against the newer engine: Portra 400 (RMS 4.5) carries well under half of the generic grain.
        plain = self.noise("kodak_portra_400")
        fine = self.noise("kodak_portra_400", per_film=True)
        self.assertTrue(.3 < fine / plain < .7, (plain, fine))

    def test_off_changes_nothing_and_on_scales_noise(self):
        film = "kodak_vision3_500t"      # RMS 9-30 per channel: coarser than the generic grain
        base = self.noise(film)
        self.assertGreater(base, 0)
        pf = self.noise(film, per_film=True)
        self.assertGreater(pf, base * 1.1, (base, pf))
        light = self.noise("negs_agfa_portrait_xps_160", per_film=True)
        plain = self.noise("negs_agfa_portrait_xps_160")
        self.assertLess(light, plain, (light, plain))


if __name__ == "__main__":
    unittest.main()
