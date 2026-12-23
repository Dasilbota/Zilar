"""Compile frequently used renderer kernels during the project-local setup."""

from bridge.worker import configure_runtime


def prime():
    configure_runtime()
    import numpy as np
    from bridge import pixel_ops, worker

    pixel_ops.prime()
    from bridge import rust_engine
    if rust_engine.available():
        # The Rust engine needs no compiled kernels; building one engine checks the install.
        sample = np.full((24, 32, 3), .4, np.float32)
        rust_engine.simulator("kodak_portra_400", "kodak_portra_endura", "{}").process(sample)
        return
    from bridge import prep

    prep.prime()
    # Exercise both the normal density axis and the ascending negative axis
    # used for positive film, using the real array layouts the sampler sees.
    density = np.full((12, 16, 3), .5)
    for film in ("kodak_portra_400", "fujifilm_provia_100f"):
        model = worker.simulator(film, "kodak_portra_endura", False)
        model.multilayer_grain(density, pitch=7.)
        model.process(density)
