import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bridge"))
import sidecar_files  # noqa: E402


class SidecarFilesTest(unittest.TestCase):
    def setUp(self):
        self.runtime = ROOT / ".runtime"
        self.queue = Path(tempfile.mkdtemp(dir=self._runtime()))
        self.staging = self.queue / "write1"
        self.staging.mkdir()
        self.photos = Path(tempfile.mkdtemp())

    def _runtime(self):
        self.runtime.mkdir(exist_ok=True)
        return self.runtime

    def tearDown(self):
        shutil.rmtree(self.queue, ignore_errors=True)
        shutil.rmtree(self.photos, ignore_errors=True)

    def stage(self, records):
        (self.staging / "records").write_text(json.dumps(records), encoding="utf-8")

    def test_writes_next_to_the_photo_with_unicode_name(self):
        target = self.photos / "foto café ☀.dng.spektrafilm.json"
        self.stage({"7": {"path": str(target), "data": {"version": 1, "recipe": {"film": "x"}}}})
        self.assertEqual(sidecar_files.publish(self.queue, self.staging), [])
        self.assertEqual(json.loads(target.read_text("utf-8"))["recipe"]["film"], "x")
        self.assertEqual([p.name for p in self.photos.iterdir()], [target.name])  # no temp files left

    def test_replaces_an_existing_file(self):
        target = self.photos / "a.dng.spektrafilm.json"
        target.write_text('{"old": true}')
        self.stage({"1": {"path": str(target), "data": {"new": 1}}})
        sidecar_files.publish(self.queue, self.staging)
        self.assertEqual(json.loads(target.read_text()), {"new": 1})

    def test_refuses_other_file_names_and_missing_folders(self):
        bad = [self.photos / "a.dng", self.photos / "a.json", self.photos / ".spektrafilm.json",
               self.photos / "missing" / "a.dng.spektrafilm.json"]
        self.stage({str(i): {"path": str(p), "data": {}} for i, p in enumerate(bad)})
        failed = sidecar_files.publish(self.queue, self.staging)
        self.assertEqual(len(failed), len(bad))
        self.assertEqual(list(self.photos.iterdir()), [])

    def test_one_bad_record_does_not_stop_the_others(self):
        good = self.photos / "g.dng.spektrafilm.json"
        self.stage({"1": {"path": str(self.photos / "nope" / "x.spektrafilm.json"), "data": {}},
                    "2": {"path": str(good), "data": {"ok": 1}}})
        self.assertEqual(len(sidecar_files.publish(self.queue, self.staging)), 1)
        self.assertTrue(good.exists())

    def test_staging_must_be_inside_runtime(self):
        outside = Path(tempfile.mkdtemp())
        (outside / "s").mkdir()
        try:
            with self.assertRaises(ValueError):
                sidecar_files.publish(outside, outside / "s")
        finally:
            shutil.rmtree(outside)


if __name__ == "__main__":
    unittest.main()
