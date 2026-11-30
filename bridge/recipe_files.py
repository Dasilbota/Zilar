"""Write recipe files (one .json per recipe) into the project's Recipes folder."""

import base64
import json
import os
from pathlib import Path
import re
import sys
from tempfile import NamedTemporaryFile

RESERVED = {"con", "prn", "aux", "nul", *(f"com{i}" for i in range(1, 10)),
            *(f"lpt{i}" for i in range(1, 10))}


RECIPES_ROOT = Path(__file__).resolve().parents[1] / "Recipes"


def valid_name(name):
    return (isinstance(name, str) and 1 <= len(name) <= 100
            and not re.search(r'[\\/:*?"<>|\x00-\x1f]', name)
            and name == name.strip() and not name.endswith(".")
            and name.split(".")[0].lower() not in RESERVED)


def publish(folder, staging):
    recipes = RECIPES_ROOT
    if not folder.is_relative_to(recipes) or staging.parent != folder:
        raise ValueError("Recipes must be stored inside the Recipes folder.")
    payload = staging / "records"
    if payload.exists():
        data = payload.read_bytes()
    else:
        chunks = sorted(path.name for path in staging.iterdir())
        data = base64.b64decode("".join(s.split("_", 1)[1] for s in chunks),
                                altchars=b"-_", validate=True)
    records = json.loads(data)
    if not isinstance(records, dict) or not all(valid_name(k) for k in records):
        raise ValueError("Invalid recipe name.")
    for key, record in records.items():
        with NamedTemporaryFile(dir=staging, delete=False, mode="w", encoding="utf-8") as file:
            json.dump(record, file, ensure_ascii=False, indent=1, allow_nan=False)
        os.replace(file.name, folder / f"{key}.json")


if __name__ == "__main__":
    publish(*(Path(arg).resolve() for arg in sys.argv[1:]))
