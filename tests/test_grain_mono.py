import json, subprocess, sys, tempfile, unittest
from pathlib import Path
import numpy as np, tifffile
from PIL import ImageCms

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge.physical import monochrome
from bridge.recipe import parse_recipe

WORKER = ROOT / "bridge" / "worker.py"
QUIET = {"halation_on": False, "scatter": 0, "couplers_on": False, "glare_on": False}


class MonochromeUnit(unittest.TestCase):
    def test_noise_is_shared_and_offsets_and_clean_density_are_kept(self):
        rng = np.random.default_rng(3)
        density = np.full((60, 70, 3), .8)
        sampled = density + np.array([.01, -.02, .03]) + rng.normal(0, .05, density.shape)
        result = monochrome(sampled.copy(), density)
        noise = result - density
        offset = (sampled - density).mean(axis=(0, 1))
        centred = noise - offset
        np.testing.assert_allclose(centred[..., 0], centred[..., 1], atol=1e-12)
        np.testing.assert_allclose(centred[..., 0], centred[..., 2], atol=1e-12)
        np.testing.assert_allclose(noise.mean(axis=(0, 1)), (sampled - density).mean(axis=(0, 1)), atol=1e-12)
        # The shared grain is the luminance mix of the three channels' grain.
        expected = .05 * np.sqrt((np.array([0.2126, 0.7152, 0.0722]) ** 2).sum())
        self.assertAlmostEqual(noise[..., 0].std() / expected, 1.0, delta=.08)

    def test_recipe_flag(self):
        self.assertFalse(parse_recipe({})[0].grain_mono)
        self.assertTrue(parse_recipe({"grain_mono": True})[0].grain_mono)
        with self.assertRaises(ValueError):
            parse_recipe({"grain_mono": "yes"})


class MonochromeRender(unittest.TestCase):
    def setUp(self):
        runtime = ROOT / ".runtime"; runtime.mkdir(exist_ok=True)
        self.folder = tempfile.TemporaryDirectory(dir=runtime, prefix="mono ")
        self.addCleanup(self.folder.cleanup)
        self.work = Path(self.folder.name)
        icc = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
        self.sources = {}
        for size in (160, 640):          # small frame and large frame take different grain paths
            path = self.work / f"flat{size}.tif"
            tifffile.imwrite(path, np.full((size, size, 3), int(.46 * 65535), np.uint16),
                             photometric="rgb", iccprofile=icc)
            self.sources[size] = path

    def stats(self, film, size, mono):
        out = self.work / f"{film}-{size}-{mono}.tif"
        recipe = {**QUIET, "grain": 1.5, "grain_mono": mono}
        r = subprocess.run([sys.executable, str(WORKER), "render", "--input", str(self.sources[size]),
                            "--output", str(out), "--film", film, "--paper", "kodak_portra_endura",
                            "--recipe", json.dumps(recipe)], cwd=ROOT, capture_output=True, timeout=900)
        self.assertEqual(r.returncode, 0, r.stderr.decode("utf-8", "replace"))
        img = tifffile.imread(out).astype(np.float64) / 65535
        n = size // 4
        patch = img[n:-n, n:-n]
        luma = patch @ np.array([.2126, .7152, .0722])
        chroma = (patch[..., 0] - patch[..., 1]).std() + (patch[..., 2] - patch[..., 1]).std()
        return luma.std(), chroma, patch.mean(axis=(0, 1))

    def test_grain_loses_its_colour_but_keeps_its_strength(self):
        for film in ("kodak_portra_400", "kodak_vision3_500t"):
            for size in (160, 640):
                luma_c, chroma_c, mean_c = self.stats(film, size, False)
                luma_m, chroma_m, mean_m = self.stats(film, size, True)
                self.assertLess(chroma_m, chroma_c * .45, (film, size, chroma_c, chroma_m))
                self.assertAlmostEqual(luma_m / luma_c, 1.0, delta=.25, msg=(film, size, luma_c, luma_m))
                np.testing.assert_allclose(mean_m, mean_c, atol=.003)


if __name__ == "__main__":
    unittest.main()
