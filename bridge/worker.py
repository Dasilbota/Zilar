"""File-based interface between the Lightroom plugin and the spektrafilm runtime."""

import argparse
from contextlib import contextmanager
from functools import lru_cache
from importlib.metadata import distribution
import json
import os
from pathlib import Path
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
if not __package__:
    # Lightroom launches the script by path; load sibling modules by their
    # canonical package names so Numba can share compiled kernels with setup.
    sys.path.insert(0, str(ROOT))

from bridge.session import serve
from bridge import processor, rust_engine
from bridge.recipe import Physical, parse_recipe, make_params

# The Lightroom TIFF is immutable within a preview job. Reuse the developed
# single frame when only paper margins, dates or film gates change.
_last_proof = None
# The simulation's output for the last display proof. The grading controls (exposure, contrast, curves...) act on it
# afterwards, so moving one of them regrades this instead of simulating again. See `engine_key`.
_last_engine = None
GRADE_ONLY = {"exposure", "contrast", "brightness", "saturation", "highlights", "shadows", "black", "white",
              "curves", "zones", "mixer"}


def engine_key(path, ev, film, paper, recipe, mode, src, dst, args):
    """Everything the simulation's output depends on: the photo, the film and paper, and every recipe setting that acts
    before or inside the engine. The pulls (`highlight_pull`, `shadow_pull`) act before it, so they stay in."""
    stat = Path(path).stat()
    settings = {k: v for k, v in json.loads(recipe).items() if k not in GRADE_ONLY}
    return (str(Path(path).resolve()), stat.st_ino, stat.st_mtime_ns, stat.st_size, ev, film, paper,
            json.dumps(settings, sort_keys=True), mode, src, dst, args.frame_fraction, bool(args.draft),
            processor.choice(rust_engine.RUNTIME))


def configure_runtime():
    cache = ROOT / ".cache"
    for key, folder in {
        "MPLCONFIGDIR": "matplotlib",
        "NUMBA_CACHE_DIR": "numba-canonical",
        "XDG_CACHE_HOME": "user-cache",
        "TEMP": "tmp",
        "TMP": "tmp",
        "TMPDIR": "tmp",
    }.items():
        path = cache / folder
        path.mkdir(exist_ok=True, parents=True)
        os.environ[key] = str(path)


@lru_cache(maxsize=1)
def profiles():
    # Reading the bundled metadata also works before starting the numerical runtime.
    folder = distribution("spektrafilm").locate_file("spektrafilm/data/profiles")
    from bridge.stock_data import merged_profiles
    entries = {}
    for path in sorted(folder.glob("*.json")):
        entries[path.stem] = json.loads(path.read_text(encoding="utf-8"))["info"]
    entries.update(merged_profiles())
    catalog = {"film": {}, "paper": {}}
    for stock, info in sorted(entries.items()):
        if info["support"] == "film" and info["stage"] == "filming":
            catalog["film"][stock] = info
        elif info["stage"] == "printing":
            # Cine negatives name positive print film rather than photographic paper.
            catalog["paper"][stock] = info
    if not all(catalog.values()):
        raise ValueError("The installed engine has no usable film or paper profiles.")
    return catalog


@contextmanager
def new_output(destination):
    """Publish a complete file without replacing an existing result, even on a race."""
    if destination.exists():
        raise FileExistsError(f"The output already exists: {destination}")
    fd, tmp = tempfile.mkstemp(dir=destination.parent, suffix=destination.suffix)
    os.close(fd)
    partial = Path(tmp)
    try:
        yield partial
        if os.name == "nt":
            os.rename(partial, destination)
        else:
            os.link(partial, destination)
    finally:
        partial.unlink(missing_ok=True)


def read_input(path, expected_space="srgb"):
    import numpy as np
    import tifffile

    with tifffile.TiffFile(path) as photo:
        page = photo.pages[0]
        tag = page.tags.get(34675)
        icc = tag.value if tag is not None else None
        if page.photometric.name != "RGB" or page.bitspersample != 16 or page.samplesperpixel != 3:
            raise ValueError("Input must be a 16-bit RGB TIFF rendered by Lightroom.")
        if page.sampleformat != 1:
            raise ValueError("Input samples must be unsigned 16-bit integers.")
        rgb = page.asarray()
        if page.planarconfig == 2:
            rgb = np.moveaxis(rgb, 0, -1)
        orientation = page.tags.get("Orientation")
        direction = orientation.value if orientation else 1
        if direction not in range(1, 9):
            raise ValueError("Invalid TIFF orientation.")
        if direction >= 5:
            rgb = rgb.swapaxes(0, 1)
        if direction in (2, 3, 6, 7):
            rgb = rgb[:, ::-1]
        if direction in (3, 4, 7, 8):
            rgb = rgb[::-1]
    rgb = np.ascontiguousarray(rgb, dtype=np.float32)
    rgb /= 65535.0
    from bridge.print_output import honor_input_profile
    return honor_input_profile(rgb, icc, expected_space)


@lru_cache(maxsize=4)
def simulator(film, paper, preview, physical=Physical(), input_space="sRGB",
              output_space="sRGB", frame_fraction=1):
    from bridge.physical import PhysicalSimulator
    from bridge.scanner import make_pipeline

    params = make_params(film, paper, physical, preview=preview, input_space=input_space,
                         output_space=output_space, frame_fraction=frame_fraction)
    new_grain = None
    if physical.grain_per_film and params.film_render.grain.active:
        from bridge.grain_presets import new_grain_settings
        new_grain = new_grain_settings(film, physical)
    return PhysicalSimulator(params, pipeline_factory=make_pipeline, mono=physical.grain_mono or params.film.is_bw,
                             new_grain=new_grain)


def resolve_paper(catalog, film_name, paper):
    if film_name in catalog["film"] and paper == "auto":
        film = catalog["film"][film_name]
        available = [name for name, stock in catalog["paper"].items()
                     if stock["channel_model"] == film["channel_model"]]
        paper = next((name for name in [film.get("target_print"), "kodak_portra_endura", *available]
                      if name in available), "kodak_portra_endura")
    if film_name not in catalog["film"] or paper not in catalog["paper"]:
        raise ValueError("Unknown film or paper. Use the 'profiles' command for valid IDs.")
    return paper


@lru_cache(maxsize=2)
def cineon_renderer(film, paper, physical, src, dst, frame_fraction):
    from bridge.cineon import build_renderer
    params = make_params(film, paper, physical, input_space=src, output_space=dst,
                         frame_fraction=frame_fraction)
    return build_renderer(params)


@lru_cache(maxsize=2)
def cineon_rust_renderer(film, paper, physical, physical_recipe, src, dst, frame_fraction):
    """Cineon with the Rust engine: calibration here (small, once), the per-pixel work in Rust."""
    from bridge.cineon import build_renderer
    params = make_params(film, paper, physical, input_space=src, output_space=dst,
                         frame_fraction=frame_fraction)
    tables = build_renderer(params, tables_only=True)
    engine = rust_engine.simulator(film, paper, physical_recipe, False, src, dst, frame_fraction)

    def render_frame(rgb):
        return rust_engine.module().cineon_encode(engine.density(rust_engine._f32(rgb)), tables["dye"],
                                                  tables["weights"], tables["abscissas"],
                                                  tables["positive_log"], tables["floor"], tables["matrix"])
    return render_frame


def log_timing(timing, mode, args):
    """One line per frame in .runtime/logs/timing.log: what took the time, and what rendered it. Best effort."""
    try:
        folder = ROOT / ".runtime" / "logs"
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / "timing.log"
        if path.exists() and path.stat().st_size > 256 * 1024:
            lines = path.read_text(encoding="utf-8").splitlines()
            path.write_text("\n".join(lines[len(lines) // 2:]) + "\n", encoding="utf-8")
        used = "" if timing.get("engine") == "cached" or not rust_engine.available() or rust_engine._last is None \
            else rust_engine._last.last_backend()
        fields = {"time": time.strftime("%Y-%m-%d %H:%M:%S"), "kind": "proof" if args.display_proof else "export",
                  "mode": mode, "mp": round(timing.get("pixels", 0) / 1e6, 2), "processor": used or "-",
                  "engine": timing.get("engine", f"{timing.get('engine_ms', '-')} ms"),
                  "frame_ms": timing.get("frame_ms", "-"), "publish_ms": timing.get("publish_ms", "-"),
                  "total_ms": timing.get("total_ms", "-")}
        with path.open("a", encoding="utf-8") as log:
            log.write("  ".join(f"{k}={v}" for k, v in fields.items()) + "\n")
    except Exception:
        pass


def render(args, catalog):
    global _last_proof
    import numpy as np
    from bridge import grade, print_output

    if not 1 <= args.quality <= 100:
        raise ValueError("JPEG quality must be between 1 and 100.")
    if args.draft and not args.display_proof:
        raise ValueError("Draft rendering requires a display proof.")
    if not 0 < args.frame_fraction <= 1:
        raise ValueError("frame-fraction must be > 0 and <= 1.")
    if args.output.exists() and args.collision != "overwrite":
        raise FileExistsError(f"Output exists: {args.output}")
    src = print_output.colour_name(args.input_space)
    dst = print_output.colour_name(args.output_space)

    timing = {}

    def frame(path, ev, film, paper, recipe, mode, diagnostic_path=None, first=False):
        global _last_engine
        began = time.perf_counter()
        paper = resolve_paper(catalog, film, paper)
        physical, post = parse_recipe(json.loads(recipe))
        rust = rust_engine.available()
        rgb = read_input(path, args.input_space)
        h, w = rgb.shape[:2]
        if args.draft and max(w, h) > 800:
            scale = 800 / max(w, h)
            rgb = print_output.resample(rgb, max(1, round(w*scale)), max(1, round(h*scale)))
        rgb = print_output.expose(rgb, ev, args.input_space)
        if post.get("prep"):
            if rust:
                rgb = rust_engine.prep_apply(rgb, recipe, src)
            else:
                from bridge import prep
                rgb = prep.apply(rgb, post["prep"], src)
        if diagnostic_path:
            values = grade.diagnostics(rgb, film, paper, physical, src, post)
            with new_output(diagnostic_path) as tmp:
                tmp.write_text("".join(f"{k}\t{v:.6f}\n" for k, v in values.items()), encoding="utf-8")
        rgb = rust_engine.placement(rgb, recipe, src) if rust else grade.placement(rgb, post, src)
        if args.cineon:
            try:
                if rust:
                    result = cineon_rust_renderer(film,paper,physical,rust_engine.physical_json(recipe),
                                                  src,dst,args.frame_fraction)(rgb)
                else:
                    result = cineon_renderer(film,paper,physical,src,dst,args.frame_fraction)(rgb)
            except Exception:
                cineon_renderer.cache_clear()
                cineon_rust_renderer.cache_clear()
                raise
            if catalog["film"][film]["channel_model"] == "bw":
                result = np.repeat(result.mean(axis=-1, keepdims=True), 3, axis=-1)
            return result, False
        if mode == "fast-color":
            from bridge.fast_color import apply
            result = apply(rgb, film, paper, physical, src, dst)
        elif rust:
            key = engine_key(path, ev, film, paper, recipe, mode, src, dst, args) \
                if first and args.display_proof and not args.pair_input and not diagnostic_path else None
            if key is not None and _last_engine is not None and _last_engine[0] == key:
                result = _last_engine[1]
                timing["engine"] = "cached"
            else:
                _last_engine = None
                try:
                    started = time.perf_counter()
                    result = rust_engine.simulator(film, paper, rust_engine.physical_json(recipe), mode == "preview",
                                                   src, dst, args.frame_fraction).process(rgb)
                    timing["engine_ms"] = round((time.perf_counter() - started) * 1000)
                    rust_engine.note_render()
                except Exception:
                    rust_engine.simulator.cache_clear()
                    raise
                if key is not None and result.nbytes <= 128 * 1024 * 1024:
                    result.setflags(write=False)   # shared with the next regrade: nothing may change it
                    _last_engine = (key, result)
        else:
            try:
                result = simulator(film, paper, mode == "preview", physical, src,
                                   dst, args.frame_fraction).process(rgb)
            except Exception:
                # Discard partially populated engine caches after a failed frame.
                simulator.cache_clear()
                raise
        if result.shape != rgb.shape or not np.isfinite(result).all():
            raise ValueError("The engine returned an invalid RGB image.")
        if catalog["film"][film]["channel_model"] == "bw":
            result = rust_engine.silver(result, dst) if rust else grade.silver_output(result, dst)
        printed = not (physical.scan or catalog["film"][film]["type"] == "positive")
        graded = rust_engine.grade(result, recipe, dst) if rust else grade.grade(result, post, dst)
        timing.setdefault("pixels", rgb.shape[0] * rgb.shape[1])
        timing.setdefault("frame_ms", round((time.perf_counter() - began) * 1000))
        return graded, printed

    started_at = time.perf_counter()
    mode = "fast-color" if args.fast_color else "preview" if args.preview else "full"
    proof_key = None
    if args.display_proof and not args.pair_input:
        stat = args.input.stat()
        proof_key = (args.input.resolve(), stat.st_ino, stat.st_mtime_ns, stat.st_size,
                     args.film, args.paper, args.recipe, mode, args.input_space, args.output_space,
                     args.frame_fraction, args.first_ev, args.cineon, args.draft, bool(args.diagnostics))
    if proof_key is not None and _last_proof is not None and _last_proof[0] == proof_key:
        _, result, printed, diagnostics = _last_proof
        timing["engine"] = "proof cache"
        if args.diagnostics:
            with new_output(args.diagnostics) as tmp:
                tmp.write_bytes(diagnostics)
    else:
        _last_proof = None
        result, printed = frame(args.input, args.first_ev, args.film, args.paper, args.recipe, mode, args.diagnostics,
                                first=True)
        if proof_key is not None and result.nbytes <= 128 * 1024 * 1024:
            diagnostics = args.diagnostics.read_bytes() if args.diagnostics else None
            _last_proof = (proof_key, result, printed, diagnostics)
    second = None
    if args.pair_input:
        second, mate_printed = frame(args.pair_input, args.second_ev, args.pair_film or args.film,
                                     args.pair_paper or args.paper, args.pair_recipe or args.recipe,
                                     args.pair_mode or mode)
        printed = printed and mate_printed
    published = time.perf_counter()
    print_output.publish(args.output, result, args, second=second, printed=printed)
    timing["publish_ms"] = round((time.perf_counter() - published) * 1000)
    timing["total_ms"] = round((time.perf_counter() - started_at) * 1000)
    log_timing(timing, mode, args)


def main():
    from bridge import inspection, print_output
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    listing = commands.add_parser("profiles")
    listing.add_argument("--output", type=Path, required=True)
    listing.add_argument("--details", action="store_true")
    rust_engine.announce()
    job = commands.add_parser("render")
    job.add_argument("--input", type=Path, required=True)
    job.add_argument("--output", type=Path, required=True)
    job.add_argument("--film", required=True)
    job.add_argument("--paper", required=True)
    job.add_argument("--quality", type=int, default=90)
    job.add_argument("--recipe", default="{}")
    job.add_argument("--diagnostics", type=Path)
    job.add_argument("--frame-fraction", type=float, default=1.0)
    print_output.add_arguments(job)
    inspection.configure_parser(commands)
    modes = job.add_mutually_exclusive_group()
    modes.add_argument("--preview", action="store_true")
    modes.add_argument("--fast-color", action="store_true")
    server = commands.add_parser("serve")
    server.add_argument("--session", type=Path, required=True)
    args = parser.parse_args()

    configure_runtime()
    catalog = profiles()
    if args.command == "serve":
        def run(fields):
            if not fields or fields[0] not in ("render", "profiles", "inspect", "crop-input", "sample", "thumb"):
                raise ValueError("Invalid worker command.")
            execute(parser.parse_args(fields), catalog)

        serve(args.session, run)
    else:
        execute(args, catalog)


def execute(args, catalog):
    if args.command == "profiles":
        rows = []
        for kind, stocks in catalog.items():
            for stock, info in stocks.items():
                fields = [kind, stock]
                if args.details:
                    fields.extend([info["type"], info["channel_model"], info.get("target_print") or "",
                                   info["name"], info["support"],
                                   ",".join(str(v) for v in info.get("development_span", [])),
                                   "no" if info.get("antihalation") == "no" else "yes"])
                rows.append("\t".join(fields) + "\n")
        with new_output(args.output) as destination:
            destination.write_text("".join(rows), encoding="utf-8")
    elif args.command == "render":
        render(args, catalog)
    else:
        from bridge import inspection
        inspection.run(args)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"Zilar: {error}", file=sys.stderr)
        sys.exit(1)
