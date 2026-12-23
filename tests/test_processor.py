import json
import tempfile
import unittest
from pathlib import Path

from bridge import processor


class ProcessorChoice(unittest.TestCase):
    def test_missing_or_unknown_choice_is_automatic(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(processor.choice(folder), "auto")
            (Path(folder) / "processor.json").write_text("{not json", encoding="utf-8")
            self.assertEqual(processor.choice(folder), "auto")
            (Path(folder) / "processor.json").write_text(json.dumps({"choice": "tpu"}), encoding="utf-8")
            self.assertEqual(processor.choice(folder), "auto")

    def test_each_choice_is_read_back_even_with_a_bom(self):
        with tempfile.TemporaryDirectory() as folder:
            for value in ("auto", "gpu", "cpu"):
                (Path(folder) / "processor.json").write_text(json.dumps({"choice": value}), encoding="utf-8-sig")
                self.assertEqual(processor.choice(folder), value)

    def test_status_is_written_only_when_it_changes(self):
        with tempfile.TemporaryDirectory() as folder:
            options = {"gpu": {"available": True, "detail": "Card"}}
            self.assertTrue(processor.write_status(folder, "auto", "GPU", options))
            self.assertFalse(processor.write_status(folder, "auto", "GPU", options))
            self.assertTrue(processor.write_status(folder, "cpu", "CPU", options))
            data = json.loads((Path(folder) / "processor-status.json").read_text(encoding="utf-8"))
            self.assertEqual((data["choice"], data["using"]), ("cpu", "CPU"))
            self.assertFalse((Path(folder) / "processor-status.json.tmp").exists())


class OlderEngine(unittest.TestCase):
    def test_an_engine_without_the_processor_argument_still_builds(self):
        from unittest.mock import patch
        from bridge import rust_engine

        class Old:
            def __init__(self, *arguments):
                if len(arguments) > 11:
                    raise TypeError("Engine.__new__() takes from 6 to 11 positional arguments but 12 were given")
                self.arguments = arguments

        class Module:
            Engine = Old

        rust_engine._simulator.cache_clear()
        with patch.object(rust_engine, "module", return_value=Module):
            engine = rust_engine.simulator("kodak_portra_400", "kodak_portra_endura", "{}")
        rust_engine._simulator.cache_clear()
        self.assertEqual(len(engine.arguments), 11)


if __name__ == "__main__":
    unittest.main()
