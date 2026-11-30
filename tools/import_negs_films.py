#!/usr/bin/env python3
"""Convert film/print-film profiles from the Negs project into the format this
plugin's engine reads, and install them in assets/stocks-negs.

Usage:
  python tools/import_negs_films.py PATH_TO_NEGS/data --list-new
  python tools/import_negs_films.py PATH_TO_NEGS/data STEM [STEM ...]
  python tools/import_negs_films.py PATH_TO_NEGS/data --builtin      (the 24 films listed below)

STEM is a profile file name without .json, e.g. fujifilm_eterna_250.
Each film is installed as key "negs_<stem>" with the display name "N-<name>".
"""
import json, sys
from pathlib import Path

PREFIX, LABEL = "negs_", "N-"
# Fields the engine's ProfileData accepts (spektrafilm commit 3bb2c2d).
DATA_FIELDS = {"wavelengths", "log_sensitivity", "hanatos2025_adaptation_window_params",
               "hanatos2025_adaptation_surface_params", "channel_density", "base_density",
               "midscale_neutral_density", "log_exposure", "density_curves",
               "density_curves_layers", "density_curves_model"}
BUILTIN = """fujifilm_pro_160c fujifilm_pro_160s fujifilm_pro_800z fujifilm_reala_ace fujifilm_superia_1600
fujifilm_true_definition_400 kodak_portra_400nc kodak_portra_400vc fujifilm_64t_type_ii fujifilm_provia_400f
fujifilm_provia_400x fujifilm_sensia_100 fujifilm_sensia_200 fujifilm_sensia_400 fujifilm_velvia_100f
fujifilm_eterna_250 fujifilm_eterna_250d fujifilm_eterna_400 fujifilm_eterna_vivid_160 fujifilm_eterna_vivid_250d
fujifilm_eterna_cp_3513di fujifilm_eterna_cp_3514di fujifilm_eterna_cp_3521xd fujifilm_eterna_cp_3523xd""".split()
HERE = Path(__file__).resolve().parents[1]
OUT = HERE / "assets" / "stocks-negs"


def convert(rec, stems):
    stem = rec["info"]["stock"]
    rec["info"]["stock"] = PREFIX + stem
    rec["info"]["name"] = LABEL + rec["info"]["name"]
    if rec["info"].get("target_print") in stems:
        rec["info"]["target_print"] = PREFIX + rec["info"]["target_print"]
    rec["data"] = {k: v for k, v in rec["data"].items() if k in DATA_FIELDS}
    layers = rec["data"].get("density_curves_layers")
    if layers:
        # Negs stores [exposure][channel][sublayer]; this engine reads [exposure][sublayer][channel].
        rec["data"]["density_curves_layers"] = [[list(col) for col in zip(*row)] for row in layers]
    model = rec["data"].get("density_curves_model")
    if model:
        if model.get("alphas") is not None:
            raise SystemExit(f"{stem}: skewed density model is not supported by this engine")
        model.pop("alphas", None)
        if model.get("model_type") == "norm_cdfs":
            model["model_type"] = "cdfs"  # same Gaussian formula under the older name
    rec["metadata"]["local_changes"] = (
        f"Installed as {PREFIX}{stem}; name prefixed '{LABEL}'; density_curves_model.model_type "
        "norm_cdfs -> cdfs (same formula), development_time removed and density_curves_layers axes "
        "swapped (channel/sublayer) so the older engine can read it.")
    return PREFIX + stem, rec


def remap_filters(db, stems):
    out = {}
    for paper, illums in db.items():
        p = PREFIX + paper if paper in stems else paper
        for illum, films in illums.items():
            target = out.setdefault(p, {}).setdefault(illum, {})
            for film, value in films.items():
                target[PREFIX + film if film in stems else film] = value
    return out


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    data = Path(args[0]); rest = args[1:]
    have = {p.stem for p in (data / "profiles").glob("*.json")}
    if "--list-new" in rest:
        installed = {p.stem[len(PREFIX):] for p in OUT.glob(PREFIX + "*.json")}
        print("\n".join(sorted(have - installed)))
        return
    stems = BUILTIN if "--builtin" in rest else rest
    missing = [s for s in stems if s not in have]
    if missing:
        raise SystemExit("Not found in Negs: " + ", ".join(missing))
    OUT.mkdir(parents=True, exist_ok=True)
    stems_set = set(stems) | {p.stem[len(PREFIX):] for p in OUT.glob(PREFIX + "*.json")}
    for stem in stems:
        key, rec = convert(json.loads((data / "profiles" / f"{stem}.json").read_text(encoding="utf-8")), stems_set)
        (OUT / f"{key}.json").write_text(json.dumps(rec, ensure_ascii=False, indent=1), encoding="utf-8")
        print("installed", key, "->", rec["info"]["name"])
    db = json.loads((data / "filters" / "neutral_print_filters.json").read_text(encoding="utf-8"))
    (OUT / "neutral_print_filters.json").write_text(
        json.dumps(remap_filters(db, stems_set), indent=1), encoding="utf-8")
    print("neutral print filters written")


if __name__ == "__main__":
    main()
