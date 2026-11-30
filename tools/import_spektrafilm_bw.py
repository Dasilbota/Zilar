"""Convert the black-and-white profiles of spektrafilm's development branch to the profile layout of
the engine Zilar runs on (spektrafilm commit 3bb2c2d).

The newer layout stores one density curve per development time and a single channel; the engine in use
expects three identical channels and one curve set. This picks one development time per stock and tiles it.

Every measured development time is kept in a "development" block next to the default one, so that the
program can interpolate between them (Development time control).

Usage: python tools/import_spektrafilm_bw.py <spektrafilm checkout on the dev branch>
Source data: spektrafilm, profiles CC BY-SA 4.0 (see NOTICE.md)."""

import json
import sys
from pathlib import Path

import numpy as np

# stock -> index of the development time to keep (Kodak's standard times: Double-X 6.5 min, 2302 5 min)
STOCKS = {"kodak_doublex": 2, "kodak_trix": 0, "kodak_2302": 2}
OUT = Path(__file__).resolve().parents[1] / "assets" / "stocks-bw"


def column(a, t):
    a = np.asarray(a, dtype=float)
    return a[:, min(t, a.shape[1] - 1)] if a.ndim == 2 else a


def convert(record, t):
    d = record["data"]
    wl = d["wavelengths"]
    out = {"wavelengths": wl}
    # Undefined sensitivity (NaN) becomes a very low value, and the single channel's density is shared by
    # the three identical channels, so that they still add up to the original density.
    sens = np.nan_to_num(column(d["log_sensitivity"], 0), nan=-9.3)
    out["log_sensitivity"] = np.tile(sens[:, None], (1, 3)).tolist()
    out["channel_density"] = np.tile(column(d["channel_density"], 0)[:, None] / 3, (1, 3)).tolist()
    out["base_density"] = column(d["base_density"], t).tolist() if np.ndim(d["base_density"]) == 2 else d["base_density"]
    if d.get("midscale_neutral_density") is not None:
        out["midscale_neutral_density"] = d["midscale_neutral_density"]
    out["log_exposure"] = d["log_exposure"]
    curve = column(d["density_curves"], t)
    out["density_curves"] = np.tile(curve[:, None], (1, 3)).tolist()
    layers = np.asarray(d["density_curves_layers"], dtype=float)  # (exposure, layer, channel/time)
    layer = layers[:, :, min(t, layers.shape[2] - 1)]
    out["density_curves_layers"] = np.tile(layer[:, :, None], (1, 1, 3)).tolist()
    m = d["density_curves_model"]
    row = min(t, len(m["centers"]) - 1)
    out["density_curves_model"] = {"model_type": "cdfs",
        **{k: [m[k][row]] * 3 for k in ("centers", "amplitudes", "sigmas")}}
    for key in ("hanatos2025_adaptation_window_params", "hanatos2025_adaptation_surface_params"):
        if d.get(key) is not None:
            out[key] = d[key]
    return out


def development(record):
    """Every measured development time, as plain lists, for interpolation at run time."""
    d = record["data"]
    times = [float(t) for t in d.get("development_time") or []]
    if len(times) < 2:
        return None
    layers = np.asarray(d["density_curves_layers"], dtype=float)
    m = d["density_curves_model"]
    return {
        "times": times,
        "curves": np.asarray(d["density_curves"], dtype=float).T.tolist(),            # one 256-vector per time
        "layers": np.moveaxis(layers, 2, 0).tolist(),                                  # per time: (exposure, layer)
        "base_density": np.asarray(d["base_density"], dtype=float).T.tolist(),         # one 81-vector per time
        "model": {k: m[k] for k in ("centers", "amplitudes", "sigmas")},               # one row per time
    }


def main(src):
    src = Path(src) / "src" / "spektrafilm" / "data"
    OUT.mkdir(exist_ok=True)
    for stock, t in STOCKS.items():
        record = json.loads((src / "profiles" / f"{stock}.json").read_text(encoding="utf-8"))
        info = dict(record["info"])
        if stock == "kodak_doublex":
            info["target_print"] = "kodak_2302"
        result = {"metadata": record["metadata"], "info": info, "data": convert(record, t)}
        extra = development(record)
        if extra:
            extra["default"] = t
            result["development"] = extra
        (OUT / f"{stock}.json").write_text(json.dumps(result), encoding="utf-8")
    filters = json.loads((src / "filters" / "neutral_print_filters.json").read_text(encoding="utf-8"))
    keep = {}
    for paper, table in filters.items():
        for illuminant, films in table.items():
            for film, value in films.items():
                if paper in STOCKS or film in STOCKS:
                    keep.setdefault(paper, {}).setdefault(illuminant, {})[film] = value
    (OUT / "neutral_print_filters.json").write_text(json.dumps(keep, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1])
