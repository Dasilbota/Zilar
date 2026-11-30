"""Write per-photo settings next to the photo file (one small JSON per photo).

The plugin stages the records under .runtime exactly like project_data.py. Each
record is {"path": "<photo>.spektrafilm.json", "data": {...}}. Only files whose
name ends in .spektrafilm.json, inside an existing folder, are ever written.
A record that cannot be written (read-only folder, missing drive) is skipped and
reported with exit code 3; the other records are still written.
"""

import base64
import json
import os
from pathlib import Path
import re
import sys
from tempfile import NamedTemporaryFile

SUFFIX = ".spektrafilm.json"


def valid_target(target):
    """True for an absolute path to a *.spektrafilm.json file in an existing folder."""
    if not isinstance(target, str) or not target or "\x00" in target:
        return False
    path = Path(target)
    return (path.is_absolute() and path.name.endswith(SUFFIX) and len(path.name) > len(SUFFIX)
            and path.parent.is_dir() and not path.is_dir())


def write_one(target, data):
    path = Path(target)
    tmp = None
    try:
        with NamedTemporaryFile(dir=path.parent, delete=False, mode="w", encoding="utf-8",
                                prefix=".spektrafilm-", suffix=".tmp") as file:
            tmp = file.name
            json.dump(data, file, ensure_ascii=False, allow_nan=False, indent=1)
        os.replace(tmp, path)
        tmp = None
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def publish(folder, staging):
    runtime = Path(__file__).resolve().parents[1] / ".runtime"
    if not folder.is_relative_to(runtime) or staging.parent != folder:
        raise ValueError("Settings must be staged inside the project runtime.")
    payload = staging / "records"
    if payload.exists():
        raw = payload.read_bytes()
    else:
        chunks = sorted(path.name for path in staging.iterdir())
        raw = base64.b64decode("".join(s.split("_", 1)[1] for s in chunks),
                               altchars=b"-_", validate=True)
    records = json.loads(raw)
    if not isinstance(records, dict) or not all(re.fullmatch(r"[A-Za-z0-9_-]{1,120}", k)
                                                 for k in records):
        raise ValueError("Invalid settings record key.")
    failed = []
    for key, record in records.items():
        try:
            if not isinstance(record, dict) or not valid_target(record.get("path")):
                raise ValueError("bad target")
            write_one(record["path"], record.get("data"))
        except (OSError, ValueError, TypeError) as error:
            failed.append(f"{key}: {error}")
    return failed


if __name__ == "__main__":
    problems = publish(*(Path(arg).resolve() for arg in sys.argv[1:]))
    if problems:
        print("\n".join(problems), file=sys.stderr)
        sys.exit(3)
