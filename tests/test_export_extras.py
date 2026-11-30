"""Optional export extras: PNG 16-bit, screen sharpening, metadata. Defaults must change nothing."""
import argparse
from pathlib import Path
import sys
import tempfile
import unittest

import numpy as np
import tifffile
from PIL import Image, ImageCms

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from bridge import worker
worker.configure_runtime()
from bridge import print_output as printing
from bridge import metadata


def options(*fields, output="x"):
    parser = argparse.ArgumentParser()
    printing.add_arguments(parser)
    args = parser.parse_args(fields)
    args.quality, args.preview, args.output, args.input = 90, False, output, None
    return args


def photo(height=60, width=80):
    rng = np.random.default_rng(3)
    return np.clip(rng.random((height, width, 3), dtype=np.float32) * .6 + .2, 0, 1)


def source_tiff(path):
    import exiv2
    tifffile.imwrite(path, np.zeros((8, 8, 3), np.uint16), photometric="rgb",
                     extratags=[(271, "s", 0, "Canon", True), (272, "s", 0, "EOS R", True),
                                (315, "s", 0, "Original Author", True)])
    image = exiv2.ImageFactory.open(str(path)); image.readMetadata()
    exif = image.exifData()
    exif["Exif.Photo.ExposureTime"] = "1/250"
    exif["Exif.Photo.ISOSpeedRatings"] = "400"
    exif["Exif.Image.Orientation"] = "6"
    exif["Exif.GPSInfo.GPSLatitudeRef"] = "S"
    exif["Exif.GPSInfo.GPSLatitude"] = "22/1 54/1 0/1"
    image.xmpData()["Xmp.crs.Exposure2012"] = "+0.5"
    image.writeMetadata()


def keys(path):
    import exiv2
    image = exiv2.ImageFactory.open(str(path)); image.readMetadata()
    found = {d.key() for d in image.exifData()} | {d.key() for d in image.xmpData()}
    # A TIFF always describes its own layout; that is not photo metadata.
    return {k for k in found if k.split(".")[-1] not in metadata._STRUCTURE}


class ExportExtrasTest(unittest.TestCase):
    def setUp(self):
        (ROOT / ".runtime").mkdir(exist_ok=True)
        self.folder = tempfile.TemporaryDirectory(dir=ROOT / ".runtime")
        self.work = Path(self.folder.name)

    def tearDown(self):
        self.folder.cleanup()

    def publish(self, name, *fields, image=None, source=None):
        out = self.work / name
        args = options(*fields, output=out)
        args.input = source
        printing.publish(out, photo() if image is None else image, args)
        return out

    def test_defaults_write_the_same_file_as_before(self):
        png = self.publish("a.png")
        with Image.open(png) as shown:
            self.assertEqual(shown.mode, "RGB")
            self.assertTrue(shown.info.get("icc_profile"))
        self.assertEqual(keys(png), set())
        tif = self.publish("a.tif")
        self.assertEqual(tifffile.imread(tif).dtype, np.uint16)
        self.assertEqual(keys(tif), set())

    def test_png_16_bit_keeps_codes_and_profile(self):
        import OpenImageIO as oiio
        image = photo()
        out = self.publish("b.png", "--png-bit-depth", "16", image=image)
        buf = oiio.ImageBuf(str(out))
        self.assertEqual(buf.spec().format, "uint16")
        expected = np.rint(image * 65535).astype(np.uint16)
        np.testing.assert_array_equal(buf.get_pixels(oiio.UINT16), expected)
        with Image.open(out) as shown:
            self.assertTrue(shown.info.get("icc_profile"))

    def test_png_depth_flag_is_ignored_for_jpeg(self):
        out = self.publish("c.jpg", "--png-bit-depth", "16")
        with Image.open(out) as shown:
            self.assertEqual(shown.mode, "RGB")

    def test_sharpening_only_with_a_long_edge(self):
        image = photo()
        base = printing.finish(image, options())
        np.testing.assert_array_equal(printing.finish(image, options("--output-sharpen")), base)
        small = printing.finish(image, options("--long-edge", "40"))
        sharp = printing.finish(image, options("--long-edge", "40", "--output-sharpen"))
        self.assertEqual(sharp.shape, small.shape)
        self.assertGreater(float(np.abs(sharp - small).mean()), 1e-3)
        self.assertGreaterEqual(float(sharp.min()), 0); self.assertLessEqual(float(sharp.max()), 1)
        flat = np.full((60, 80, 3), .4, np.float32)
        np.testing.assert_allclose(printing.finish(flat, options("--long-edge", "40", "--output-sharpen")),
                                   printing.finish(flat, options("--long-edge", "40")), atol=1e-6)

    def test_sharpening_raises_edge_contrast(self):
        edge = np.zeros((40, 80, 3), np.float32); edge[:, 40:] = .8
        soft = printing.finish(edge, options("--long-edge", "60"))
        sharp = printing.finish(edge, options("--long-edge", "60", "--output-sharpen"))
        row = lambda a: a[20, :, 1]
        self.assertGreater(row(sharp).max(), row(soft).max())

    def test_metadata_levels(self):
        source = self.work / "src.tif"; source_tiff(source)
        for ext in ("jpg", "png", "tif"):
            levels = {}
            for mode in ("none", "copyright", "no_location", "all"):
                out = self.publish(f"m_{mode}.{ext}", "--metadata", mode, source=source)
                levels[mode] = keys(out)
            self.assertEqual(levels["none"], set())
            self.assertEqual(levels["copyright"], {"Exif.Image.Artist"})
            self.assertIn("Exif.Photo.ExposureTime", levels["no_location"])
            self.assertIn("Exif.Image.Make", levels["no_location"])
            self.assertFalse(any("GPS" in k for k in levels["no_location"]))
            self.assertTrue(any("GPS" in k for k in levels["all"]))
            for mode in ("no_location", "all"):
                self.assertNotIn("Exif.Image.Orientation", levels[mode])
                self.assertNotIn("Xmp.crs.Exposure2012", levels[mode])

    def test_typed_author_and_copyright_work_even_with_none(self):
        import exiv2
        out = self.publish("t.jpg", "--meta-author=Fulana", "--meta-copyright=© Fulana 2026")
        image = exiv2.ImageFactory.open(str(out)); image.readMetadata()
        self.assertEqual(image.exifData()["Exif.Image.Artist"].toString(), "Fulana")
        self.assertIn("Fulana 2026", image.exifData()["Exif.Image.Copyright"].toString())
        self.assertNotIn("Exif.Photo.ExposureTime", keys(out))

    def test_metadata_leaves_pixels_and_profile_alone(self):
        source = self.work / "src.tif"; source_tiff(source)
        image = photo()
        plain = self.publish("p.tif", image=image)
        marked = self.publish("q.tif", "--metadata", "all", "--meta-author=A", image=image, source=source)
        np.testing.assert_array_equal(tifffile.imread(plain), tifffile.imread(marked))
        with tifffile.TiffFile(marked) as t:
            self.assertIsNotNone(t.pages[0].tags.get(34675))
        jpg = self.publish("r.jpg", "--metadata", "all", source=source)
        with Image.open(jpg) as shown:
            self.assertTrue(shown.info.get("icc_profile"))


if __name__ == "__main__":
    unittest.main()
