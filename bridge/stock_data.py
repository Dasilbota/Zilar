"""Load the Negs and black-and-white film profiles alongside the unmodified spektrafilm package."""

from dataclasses import fields
from functools import lru_cache
from importlib.metadata import distribution
import json
from pathlib import Path


# Films converted from the Negs project (see tools/import_negs_films.py).
NEGS = Path(__file__).resolve().parents[1] / "assets" / "stocks-negs"
# Black-and-white stocks of spektrafilm's development branch, converted by tools/import_spektrafilm_bw.py.
BW = Path(__file__).resolve().parents[1] / "assets" / "stocks-bw"
PACKAGE = distribution("spektrafilm").locate_file("spektrafilm/data/profiles")


@lru_cache(maxsize=1)
def product_records():
    return {p.stem: json.loads(p.read_text(encoding="utf-8"))
            for folder in (NEGS, BW) if folder.is_dir() for p in folder.glob("*.json")
            if p.name != "neutral_print_filters.json"}


@lru_cache(maxsize=1)
def bw_names():
    return frozenset(p.stem for p in BW.glob("*.json") if p.name != "neutral_print_filters.json") \
        if BW.is_dir() else frozenset()


@lru_cache(maxsize=1)
def negs_names():
    return frozenset(p.stem for p in NEGS.glob("*.json") if p.name != "neutral_print_filters.json") \
        if NEGS.is_dir() else frozenset()


def development_range(record):
    """(shortest, longest, standard) development time in minutes, or None when the stock has a single curve."""
    block = record.get("development")
    if not block:
        return None
    times = block["times"]
    return min(times), max(times), times[block["default"]]


def merged_profiles():
    profiles = {}
    for key, record in product_records().items():
        base = {}
        if "derived_from" in record:
            base = json.loads((PACKAGE / (record["derived_from"] + ".json")).read_text(encoding="utf-8"))["info"]
        profiles[key] = {**base, **record["info"], "stock": key}
        span = development_range(record)
        if span:
            profiles[key]["development_span"] = list(span)
    return profiles


def _at_development_time(record, minutes):
    """The record with its curves interpolated to this development time (clamped to the measured range)."""
    import numpy as np
    block = record["development"]
    times = np.asarray(block["times"], dtype=float)
    t = float(np.clip(minutes, times.min(), times.max()))
    hi = int(min(max(np.searchsorted(times, t), 1), len(times) - 1))
    lo = hi - 1
    w = (t - times[lo]) / (times[hi] - times[lo])

    def mix(values):
        values = np.asarray(values, dtype=float)
        return (1 - w) * values[lo] + w * values[hi]

    data = dict(record["data"])
    data["density_curves"] = np.tile(mix(block["curves"])[:, None], (1, 3)).tolist()
    data["density_curves_layers"] = np.tile(mix(block["layers"])[:, :, None], (1, 1, 3)).tolist()
    data["base_density"] = mix(block["base_density"]).tolist()
    data["density_curves_model"] = {"model_type": "cdfs", **{
        k: [mix(block["model"][k]).tolist()] * 3 for k in ("centers", "amplitudes", "sigmas")}}
    return {**record, "data": data}


def load_stock(name, development_time=0):
    from spektrafilm import load_profile
    from spektrafilm.profiles.io import ProfileMetadata, profile_from_dict

    record = product_records().get(name)
    if record is None:
        return load_profile(name)
    if development_time and record.get("development"):
        record = _at_development_time(record, development_time)
    if "derived_from" in record:
        profile = load_profile(record["derived_from"])
        for attr, value in record["info"].items():
            setattr(profile.info, attr, value)
        profile.info.stock = name
        return profile
    # The original metadata also carries source digitization and fit provenance.
    # Preserve it in assets; the engine's metadata dataclass accepts a subset.
    metadata = {k.name: record["metadata"][k.name] for k in fields(ProfileMetadata)
                if k.name in record["metadata"]}
    return profile_from_dict({**record, "metadata": metadata})


def make_stock_params(film, paper, development_time=0):
    from spektrafilm.runtime.params_schema import RuntimePhotoParams
    from spektrafilm.runtime.params_builder import apply_database_neutral_print_filters

    params = RuntimePhotoParams(film=load_stock(film, development_time), print=load_stock(paper))
    own = {name for name in (film, paper) if name in negs_names() or name in bw_names()}
    if own:
        # These stocks carry their own neutral filter packs; merge them over the package's table.
        from spektrafilm.runtime.params_builder import _get_neutral_print_filters
        database = {paper_: {light: dict(films) for light, films in table.items()}
                    for paper_, table in _get_neutral_print_filters().items()}
        for folder in (NEGS, BW):
            file = folder / "neutral_print_filters.json"
            if not file.is_file():
                continue
            for paper_, table in json.loads(file.read_text(encoding="utf-8")).items():
                for light, films in table.items():
                    database.setdefault(paper_, {}).setdefault(light, {}).update(films)
        apply_database_neutral_print_filters(params, database=database, warn_missing=False)
        params.settings.neutral_print_filters_from_database = False
    return params
