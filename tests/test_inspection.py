"""Check native pixels, orientation, the wipe and profile memory on synthetic images."""

import base64
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

import numpy as np
from PIL import Image, JpegImagePlugin
import tifffile

from bridge.inspection import crop_input, inspection_view
from bridge.project_data import publish

ROOT = Path(__file__).resolve().parents[1]


class InspectionTest(unittest.TestCase):
    def test_large_viewport_uses_native_roi_and_a_lossless_unboxed_image(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            yy, xx = np.indices((900,1300))
            original = np.stack((xx * 31, yy * 51, (xx ^ yy) * 27), axis=-1).astype(np.uint16)
            source, roi, info = (folder / name for name in ("source.tif","roi.tif","region.json"))
            tifffile.imwrite(source, original, photometric="rgb")
            worker = [sys.executable, str(ROOT/"bridge"/"worker.py")]
            subprocess.run([*worker,"crop-input","--input",source,"--output",roi,"--info",info,
                            "--box","960x640","--x","0","--y","1"],check=True)
            x, y, r, b = json.loads(info.read_text())["box"]
            cropped = tifffile.imread(roi)
            np.testing.assert_array_equal(cropped[y:b,x:r],original[-640:,:960])
            original_png, edited_png, out = [folder/n for n in ("in.png","edited.png","out.png")]
            high_frequency = ((cropped >> 8).astype(np.uint8)) ^ np.uint8(93)
            Image.fromarray(high_frequency).save(edited_png)
            Image.fromarray((original>>8).astype(np.uint8)).save(original_png)
            subprocess.run([*worker,"inspect","--before",roi,"--after",edited_png,"--info",info,
                            "--mode","after","--box","960x640","--output",out,
                            "--histogram",folder/"hist.png"], check=True)
            with Image.open(out) as proof:
                self.assertEqual(proof.size,(960,640))
                np.testing.assert_array_equal(proof,high_frequency[y:b,x:r])
            # Fit the whole picture at the requested viewport resolution.
            target = folder/"overview.jpg"
            subprocess.run([*worker,"inspect","--before",original_png,"--after",original_png,
                            "--mode","after","--box","1040x720","--output",target,
                            "--histogram",folder/"hist.png"], check=True)
            with Image.open(target) as proof:
                self.assertEqual(proof.size,(1040,720))
                self.assertEqual(JpegImagePlugin.get_sampling(proof),0)

    def test_half_size_view_reads_double_area_and_shows_it_at_half_size(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            yy, xx = np.indices((900,1300))
            original = np.stack((xx * 31, yy * 51, (xx ^ yy) * 27), axis=-1).astype(np.uint16)
            source, roi, info, out = (folder / n for n in ("source.tif","roi.tif","region.json","out.png"))
            tifffile.imwrite(source, original, photometric="rgb")
            worker = [sys.executable, str(ROOT/"bridge"/"worker.py")]
            subprocess.run([*worker,"crop-input","--input",source,"--output",roi,"--info",info,
                            "--box","1000x600","--x","0.5","--y","0.5"],check=True)
            record = json.loads(info.read_text())
            region = record["box"]
            self.assertEqual((region[2]-region[0], region[3]-region[1]), (1000,600))
            self.assertEqual(record["size"], [1300,900])
            after = folder/"after.png"
            Image.fromarray((tifffile.imread(roi)>>8).astype(np.uint8)).save(after)
            subprocess.run([*worker,"inspect","--before",roi,"--after",after,"--info",info,"--mode","after",
                            "--box","500x300","--scale","0.5","--output",out,"--histogram",folder/"hist.png"],check=True)
            with Image.open(out) as proof:
                self.assertEqual(proof.size,(500,300))

    def test_oriented_roi_and_split_view(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            yy,xx = np.indices((940,720))
            original = np.stack([xx*68,yy*52,(xx+yy)*28],axis=2).astype(np.uint16)
            source, roi, info = (folder / name for name in ("source.tif","roi.tif","region.json"))
            tifffile.imwrite(source,original,photometric="rgb",extratags=[(274,"H",1,6,False)])
            crop_input(SimpleNamespace(input=source,output=roi,info=info,x=.5,y=.5))
            oriented = np.rot90(original,3)
            box = json.loads(info.read_text())["box"]
            x,y,right,bottom = box
            cropped = tifffile.imread(roi)
            np.testing.assert_array_equal(cropped[y:bottom,x:right],oriented[200:520,214:726])
            after = folder/"after.jpg"
            Image.new("RGB",(cropped.shape[1],cropped.shape[0]),(4,16,222)).save(after)
            args = SimpleNamespace(before=roi,after=after,info=info,position=50,mode="split",
                                   output=folder/"split.jpg",histogram=folder/"rgb.png")
            inspection_view(args)
            with Image.open(args.output) as out:
                self.assertEqual(out.size,(512,320))
                self.assertLess(np.abs(np.asarray(out)[80,60].astype(float) -
                                       cropped[y+80,x+60] / 257).max(),4)
                self.assertGreater(np.asarray(out)[80,380,2],215)
            with Image.open(args.histogram) as hist:
                self.assertEqual(hist.size,(768,320))

    def test_record_publish_on_unicode_path_with_curves(self):
        with TemporaryDirectory(dir=ROOT / ".runtime",prefix="目录 & ") as name:
            folder=Path(name)
            staging=folder / "write"
            staging.mkdir()
            (folder/"1.json").write_text('{"film":"original"}')
            records={"1":{"film":"黑白","options":{"curves":{"blue":[[0,0],[1,.8]]}}},
                     "2":{"film":"other"}}
            encoded=base64.urlsafe_b64encode(json.dumps(records,ensure_ascii=False).encode()).decode()
            for pos in range(0,len(encoded),80):
                (staging / f"{pos+1:08d}_{encoded[pos:pos+80]}").mkdir()
            publish(folder,staging)
            self.assertEqual(json.loads((folder/"1.json").read_text("utf8")),records["1"])
            self.assertEqual(json.loads((folder/"2.json").read_text("utf8")),records["2"])


if __name__ == "__main__":
    unittest.main()


class ToneMapTest(unittest.TestCase):
    @staticmethod
    def textured():
        # Left half dark, right half bright; fine texture only in the top half, flat in the bottom half.
        rng = np.random.default_rng(3)
        base = np.where(np.arange(192)[None, :] < 96, 0.12, 0.85).astype(np.float32) * np.ones((128, 1), np.float32)
        noise = rng.normal(0, 0.03, (128, 192)).astype(np.float32)
        noise[64:] = 0
        return np.clip(np.repeat((base + noise)[:, :, None], 3, axis=2), 0, 1)

    def test_effect_is_black_where_nothing_changes_and_follows_the_tone(self):
        from bridge.inspection import detail_effect
        photo = self.textured()
        shadow = detail_effect(photo, "shadow_detail", {"shadow_detail": 100})
        high = detail_effect(photo, "highlight_detail", {"highlight_detail": 100})
        # Flat areas away from the dark/bright edge: no detail to boost, so black (the edge itself does glow).
        flat = np.r_[0:56, 136:192]
        self.assertLess(float(shadow[80:][:, flat].mean()), 0.01)
        self.assertLess(float(high[80:][:, flat].mean()), 0.01)
        # Textured top half: shadow detail acts in the dark side, highlight detail in the bright side.
        self.assertGreater(float(shadow[:48, :80].mean()), 5 * float(shadow[:48, 112:].mean()))
        self.assertGreater(float(high[:48, 112:].mean()), 5 * float(high[:48, :80].mean()))

    def test_slider_value_scales_the_effect_and_zero_is_black(self):
        from bridge.inspection import detail_effect
        photo = self.textured()
        off = detail_effect(photo, "shadow_detail", {"shadow_detail": 0})
        mild = detail_effect(photo, "shadow_detail", {"shadow_detail": 20})
        full = detail_effect(photo, "shadow_detail", {"shadow_detail": 100})
        self.assertEqual(float(off.max()), 0.0)
        self.assertGreater(float(full[:48, :80].mean()), float(mild[:48, :80].mean()))

    def test_view_is_grey_and_off_leaves_the_photo_alone(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            photo = folder / "photo.png"
            Image.fromarray((self.textured() * 255).astype(np.uint8)).save(photo)
            worker = [sys.executable, str(ROOT / "bridge" / "worker.py")]
            def view(tone):
                out = folder / f"{tone}.png"
                subprocess.run([*worker, "inspect", "--before", photo, "--after", photo, "--mode", "after", "--tone", tone,
                                "--prep-json", json.dumps({"shadow_detail": 60}),
                                "--box", "192x128", "--output", out, "--histogram", folder / "h.png"], check=True)
                return np.asarray(Image.open(out).convert("RGB"))
            np.testing.assert_array_equal(view("off"), np.asarray(Image.open(photo).convert("RGB")))
            shadows = view("shadow_detail")
            self.assertTrue((shadows[..., 0] == shadows[..., 1]).all())
            self.assertGreater(float(shadows[:48, :80].mean()), 5 * float(shadows[80:, 112:].mean()) + 1)

class HistogramImageTest(unittest.TestCase):
    def test_modes_flags_and_size(self):
        import numpy as np
        from PIL import Image
        from bridge.inspection import histogram_image
        rng = np.random.default_rng(3)
        mid = np.clip(rng.normal(120, 30, (80, 80, 3)), 5, 250).astype(np.uint8)
        clean_rgb, clean_luma = (np.asarray(histogram_image(Image.fromarray(mid), k)) for k in ("rgb", "luma"))
        self.assertEqual(clean_rgb.shape, (320, 768, 3))
        # no clipped pixels: no flag in the top corners (flag colours are bright and saturated, the background is dark)
        self.assertLess(clean_rgb[6:20, 6:40].max(), 100)
        blown = mid.copy(); blown[:20, :, 0] = 255          # only red reaches white
        red = np.asarray(histogram_image(Image.fromarray(blown), "rgb"))
        corner = red[6:20, 768 - 40:763].reshape(-1, 3)
        self.assertTrue(((corner[:, 0] > 200) & (corner[:, 1] < 120)).any())       # a red flag on the right
        self.assertLess(red[6:20, 6:40].max(), 100)                                  # nothing on the left
        luma = np.asarray(histogram_image(Image.fromarray(blown), "luma"))
        self.assertLess(luma[6:20, 768 - 40:763].max(), 100)                         # brightness alone does not clip
        # a lone channel on level 0 in a small area is colour, not exposure: no flag; all three together is a light flag
        few = mid.copy(); few[:1, :40, 2] = 0                   # 40 of 6400 pixels (0.6%) in blue only -> colour flag
        tiny = mid.copy(); tiny[:1, :16, 2] = 0                 # 16 of 6400 (0.25%) in blue only -> nothing
        allthree = mid.copy(); allthree[:2, :, :] = 0           # every channel -> exposure flag, light grey
        left = lambda arr: np.asarray(histogram_image(Image.fromarray(arr), "rgb"))[6:20, 6:40].reshape(-1, 3)
        self.assertTrue(((left(few)[:, 2] > 200) & (left(few)[:, 0] < 120)).any())
        self.assertLess(left(tiny).max(), 100)
        self.assertTrue(((left(allthree) > 220).all(axis=1)).any())
        # overlapping channels read as neutral grey, a lone channel does not


class WaveformTest(unittest.TestCase):
    def test_scale_and_columns(self):
        from bridge.scopes import waveform_image
        # left half mid grey (level 128 = about 50), right half level 230 (about 90)
        a = np.full((60, 900, 3), 128, dtype=np.uint8); a[:, 450:] = 230
        pic = np.asarray(waveform_image(Image.fromarray(a), "luma")).astype(int)
        self.assertEqual(pic.shape, (480, 768, 3))
        h = pic.shape[0]; top, bottom = 9, h - 9
        row = lambda level: round(bottom - 1 - level / 100 * (bottom - top - 1))
        left = pic[:, 60:400].sum(axis=2); right = pic[:, 420:760].sum(axis=2)
        band = lambda part, level: part[row(level) - 2:row(level) + 3].max()
        self.assertGreater(band(left, 50), 400)       # the lit band sits on 50 on the left ...
        self.assertLess(band(left, 90), 200)          # ... and not on 90
        self.assertGreater(band(right, 90), 400)      # on the right it sits on 90
        self.assertLess(band(right, 50), 250)
        parade = np.asarray(waveform_image(Image.fromarray(a), "rgb"))
        self.assertEqual(parade.shape, (480, 768, 3))

    def test_inspect_writes_scope_picture(self):
        with TemporaryDirectory(dir=ROOT / ".runtime", prefix="wf ") as name:
            folder = Path(name)
            src = folder / "a.png"; Image.new("RGB", (96, 64), (90, 120, 200)).save(src)
            out = folder / "v.jpg"; hist = folder / "w.png"
            args = SimpleNamespace(before=src, after=src, info=None, position=50, mode="after", output=out, histogram=hist,
                                   hist="luma", scope="waveform")
            inspection_view(args)
            with Image.open(hist) as picture:
                self.assertEqual(picture.size, (768, 480))


class HalationMaskTest(unittest.TestCase):
    def setUp(self):
        try:
            from bridge.inspection import halation_map
        except Exception as error:  # the engine is not installed where the tests run
            self.skipTest(str(error))
        self.map = halation_map
        photo = np.full((200, 300, 3), .03, np.float32)
        photo[90:110, 140:160] = 1.0
        self.photo = photo

    def setup_for(self, **options):
        return {"film": "kodak_portra_400", "paper": "kodak_portra_endura", "options": options}

    def test_black_when_halation_is_off_and_light_follows_the_bright_area(self):
        off = self.map(self.photo, self.setup_for(halation_on=False))
        self.assertEqual(float(off.max()), 0.0)
        on = self.map(self.photo, self.setup_for())
        # The spill appears right beside the bright patch; broad even areas stay black.
        self.assertGreater(float(on[100, 138:140].mean()), 0.2)
        self.assertEqual(float(on[10, 10].mean()), 0.0)
        flat = self.map(np.full((200, 300, 3), .5, np.float32), self.setup_for())
        self.assertLess(float(flat.max()), 0.01)

    def test_colour_follows_the_halo_channel_strengths(self):
        red = self.map(self.photo, self.setup_for()).reshape(-1, 3).max(0)
        self.assertGreater(red[0], red[1])
        self.assertEqual(float(red[2]), 0.0)
        green = self.map(self.photo, self.setup_for(h_str_r=0, h_str_g=3)).reshape(-1, 3).max(0)
        self.assertGreater(green[1], green[0])


class ThumbnailTest(unittest.TestCase):
    def test_strip_thumbnail_from_the_exported_tiff(self):
        import argparse
        import tifffile
        from PIL import ImageCms
        from bridge.inspection import make_thumbnail
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            picture = np.zeros((600, 900, 3), np.uint16)
            picture[:, :450] = (60000, 8000, 8000)
            picture[:, 450:] = (8000, 8000, 60000)
            icc = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
            tifffile.imwrite(folder / "in.tif", picture, photometric="rgb", iccprofile=icc)
            make_thumbnail(argparse.Namespace(input=folder / "in.tif", output=folder / "t.jpg", size=(224, 150)))
            thumb = np.asarray(Image.open(folder / "t.jpg"))
            self.assertLessEqual(thumb.shape[1], 224)
            self.assertLessEqual(thumb.shape[0], 150)
            self.assertGreater(float(thumb[:, :thumb.shape[1] // 3, 0].mean()), 180)   # left half is red
            self.assertGreater(float(thumb[:, -thumb.shape[1] // 3:, 2].mean()), 180)  # right half is blue
