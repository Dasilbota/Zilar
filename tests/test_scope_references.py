import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from bridge.inspection import clip_overlay, histogram_image, inspection_view, reference_summary  # noqa: E402
from bridge.scopes import SCOPE_SIZE, waveform_side_by_side  # noqa: E402


def flat(value, size=(120, 80)):
    return Image.new("RGB", size, value)


class ScopeReferences(unittest.TestCase):
    def test_a_pinned_photo_adds_a_line_to_the_histogram(self):
        shown = flat((120, 120, 120))
        plain = np.asarray(histogram_image(shown))
        with_line = np.asarray(histogram_image(shown, "rgb", [flat((200, 200, 200))]))
        self.assertEqual(plain.shape, with_line.shape)
        self.assertGreater(int(np.abs(plain.astype(int) - with_line.astype(int)).sum()), 0)

    def test_summary_says_how_the_viewed_photo_differs(self):
        darker = reference_summary(flat((60, 60, 60)), [flat((120, 120, 120))])
        self.assertEqual(len(darker), 1)
        self.assertIn("darker", darker[0])
        cooler = reference_summary(flat((100, 120, 160)), [flat((140, 120, 100))])
        self.assertIn("cooler", cooler[0])
        same = reference_summary(flat((100, 100, 100)), [flat((100, 100, 100))])
        self.assertIn("about the same brightness", same[0])
        self.assertEqual(len(reference_summary(flat((90, 90, 90)), [flat((120, 120, 120)), flat((50, 50, 50))])), 2)

    def test_waveforms_sit_side_by_side_in_the_usual_size(self):
        picture = waveform_side_by_side([flat((90, 90, 90)), flat((160, 160, 160))])
        self.assertEqual(picture.size, SCOPE_SIZE)

    def view(self, folder, scope, references):
        before, after = folder / "before.png", folder / "after.png"
        flat((90, 80, 70), (200, 150)).save(before)
        flat((100, 90, 80), (200, 150)).save(after)
        args = SimpleNamespace(before=before, after=after, info=None, position=50, mode="after", orient="v",
                               output=folder / "view.png", histogram=folder / "scope.png", scope=scope, hist="rgb",
                               reference=references)
        inspection_view(args)
        return Image.open(args.histogram)

    def test_the_scope_of_a_view_takes_pinned_photos_and_skips_unreadable_ones(self):
        with TemporaryDirectory(dir=ROOT / ".runtime") as tmp:
            folder = Path(tmp)
            pinned = folder / "pinned.png"
            flat((200, 190, 180)).save(pinned)
            plain = np.asarray(self.view(folder, "histogram", []))
            with_ref = np.asarray(self.view(folder, "histogram", [pinned, folder / "missing.png"]))
            self.assertGreater(int(np.abs(plain.astype(int) - with_ref.astype(int)).sum()), 0)
            wave = self.view(folder, "waveform", [pinned])
            self.assertEqual(wave.size, SCOPE_SIZE)


class ClipOverlay(unittest.TestCase):
    def picture(self):
        image = Image.new("RGB", (40, 10), (120, 120, 120))
        image.paste((255, 255, 255), (0, 0, 10, 10))   # pure white
        image.paste((0, 0, 0), (10, 0, 20, 10))        # pure black
        image.paste((255, 40, 40), (20, 0, 30, 10))    # saturated red: one channel at the top
        return image

    def test_blown_marks_white_red_and_black_blue_and_leaves_the_rest(self):
        out = np.asarray(clip_overlay(self.picture(), True, False))
        self.assertEqual(tuple(out[5, 5]), (255, 30, 30))
        self.assertEqual(tuple(out[5, 15]), (40, 90, 255))
        self.assertEqual(tuple(out[5, 25]), (255, 40, 40))     # a single clipped channel is not marked here
        self.assertEqual(tuple(out[5, 35]), (120, 120, 120))

    def test_colour_marks_a_single_clipped_channel_with_stripes_only(self):
        out = np.asarray(clip_overlay(self.picture(), False, True)).astype(int)
        marked = {tuple(v) for v in out[:, 20:30].reshape(-1, 3)}
        self.assertEqual(marked, {(255, 220, 0), (0, 0, 0)})
        self.assertEqual(tuple(out[5, 5]), (255, 255, 255))    # pure white is the other mode's job
        self.assertEqual(tuple(out[5, 35]), (120, 120, 120))


if __name__ == "__main__":
    unittest.main()
