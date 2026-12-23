"""Optional Rust engine (module `zilar_rs`). Falls back to the Python runtime when it is absent.

ZILAR_ENGINE=python forces the Python runtime. The module and its data live in <root>/rust.
"""

from functools import lru_cache
import json
import os
from pathlib import Path
import sys

from bridge import processor

ROOT = Path(__file__).resolve().parents[1]
FOLDER = ROOT / "rust"
POST_KEYS = {"exposure", "contrast", "brightness", "saturation", "highlights", "shadows", "black", "white",
             "highlight_pull", "shadow_pull", "curves", "zones", "mixer"}


@lru_cache(maxsize=1)
def module():
    if os.environ.get("ZILAR_ENGINE", "").lower() == "python" or not FOLDER.is_dir():
        return None
    sys.path.insert(0, str(FOLDER))
    try:
        import zilar_rs
        return zilar_rs
    except ImportError:
        return None
    finally:
        sys.path.remove(str(FOLDER))


def available():
    return module() is not None


def physical_json(recipe):
    """The recipe without grading and Prep: what decides the engine's setup (and its cache key)."""
    data = json.loads(recipe) if isinstance(recipe, str) else recipe
    keep = {k: v for k, v in data.items() if k not in POST_KEYS and not k.startswith("prep_")}
    return json.dumps(keep, sort_keys=True)


RUNTIME = ROOT / ".runtime"
_last = None


@lru_cache(maxsize=4)
def _simulator(film, paper, physical, preview, input_space, output_space, frame_fraction, lut, processor):
    cache = ROOT / ".cache" / "zilar-data"
    cache.mkdir(parents=True, exist_ok=True)
    arguments = (str(ROOT / "assets"), str(FOLDER / "data"), str(cache), film, paper, physical,
                 preview, lut, input_space, output_space, frame_fraction)
    try:
        return module().Engine(*arguments, processor)
    except TypeError:
        # An engine built before the processor choice existed. The installer warms up with whatever is
        # compiled and rebuilds it right after, so this must not stop the upgrade; it renders as before.
        return module().Engine(*arguments)


def simulator(film, paper, physical, preview=False, input_space="sRGB", output_space="sRGB",
              frame_fraction=1.0, lut=False):
    """The engine for this film and paper, on the processor chosen in the panel (changing it builds a new one)."""
    global _last
    _last = _simulator(film, paper, physical, preview, input_space, output_space, frame_fraction, lut,
                       processor.choice(RUNTIME))
    return _last


simulator.cache_clear = _simulator.cache_clear


def announce():
    """At startup: let the panel know what this machine offers, before the first frame."""
    try:
        if available():
            kept = processor._read(RUNTIME / "processor-status.json").get("using", "")
            processor.write_status(RUNTIME, processor.choice(RUNTIME), kept, json.loads(module().backends()))
    except Exception:
        pass


def note_render():
    """After a frame: tell the panel which processor did it. Never fails the render."""
    try:
        if _last is not None:
            processor.write_status(RUNTIME, processor.choice(RUNTIME), _last.last_backend(),
                                   json.loads(module().backends()))
    except Exception:
        pass


def _f32(rgb):
    import numpy as np
    return np.ascontiguousarray(rgb, dtype=np.float32)


def prep_apply(rgb, recipe, space):
    return module().prep_apply(_f32(rgb), recipe, space)


def placement(rgb, recipe, space):
    return module().placement(_f32(rgb), recipe, space)


def grade(rgb, recipe, space):
    if '"mixer"' in recipe:
        # The colour mixer's setup (assets/mixer.json) travels with the recipe, so changing it needs no rebuild.
        from bridge.color_curves import MIXER_COLORS, mixer_setup
        setup = mixer_setup()
        data = json.loads(recipe)
        data["mixer_setup"] = {"centres": dict(zip(MIXER_COLORS, setup["centres"])), "hue_degrees": setup["hue_degrees"]}
        recipe = json.dumps(data)
    return module().grade_apply(_f32(rgb), recipe, space)


def silver(rgb, space):
    return module().silver(_f32(rgb), space)
