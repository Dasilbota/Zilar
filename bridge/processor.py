"""Which processor renders (Automatic, GPU or CPU), and what the engine says about it.

The panel writes the choice to <root>/.runtime/processor.json; the worker reads it before each
render and writes what it found to <root>/.runtime/processor-status.json, which the panel and the
status line read. Both files are small and may be missing: no file means Automatic.
"""

import json
from pathlib import Path

CHOICES = ("auto", "gpu", "cpu")


def _read(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def choice(runtime):
    """The saved choice; anything unknown or missing is Automatic."""
    value = _read(Path(runtime) / "processor.json").get("choice")
    return value if value in CHOICES else "auto"


def write_status(runtime, setting, using, options):
    """Write the status file when it changed. `options` is the engine's {"gpu": {...}}."""
    path = Path(runtime) / "processor-status.json"
    status = {"choice": setting, "using": using, "options": options}
    if _read(path) == status:
        return False
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        temp = path.with_suffix(".tmp")
        temp.write_text(json.dumps(status), encoding="utf-8")
        temp.replace(path)
    except OSError:
        return False
    return True
