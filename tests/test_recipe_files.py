import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bridge"))
import recipe_files  # noqa: E402


class RecipeFilesTest(unittest.TestCase):
    def test_names(self):
        for good in ("Plain", "Café ☀", "a b"):
            self.assertTrue(recipe_files.valid_name(good), good)
        for bad in ("", "a/b", "a:b", "NUL", "con.txt", "x.", " x", "a|b", "q" * 101):
            self.assertFalse(recipe_files.valid_name(bad), bad)

    def test_publish_writes_one_file_per_recipe(self):
        recipes = Path(tempfile.mkdtemp()) / "Recipes"
        folder = recipes / "Film" / "unit-test"
        folder.mkdir(parents=True)
        recipe_files.RECIPES_ROOT = recipes
        try:
            staging = folder / "write1"
            staging.mkdir()
            (staging / "records").write_text(json.dumps({"Café": {"film": "x"}, "B": {"film": "y"}}))
            recipe_files.publish(folder, staging)
            self.assertEqual(json.loads((folder / "Café.json").read_text("utf-8"))["film"], "x")
            self.assertTrue((folder / "B.json").exists())
            (staging / "records").write_text(json.dumps({"a/b": {}}))
            with self.assertRaises(ValueError):
                recipe_files.publish(folder, staging)
            outside = Path(tempfile.mkdtemp())
            (outside / "s").mkdir()
            with self.assertRaises(ValueError):
                recipe_files.publish(outside, outside / "s")
        finally:
            import shutil
            shutil.rmtree(recipes.parent)


if __name__ == "__main__":
    unittest.main()
