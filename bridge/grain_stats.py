"""Faster grain sampling that never stalls.

The engine's fast binomial sampler draws small-variance cases by walking the distribution from zero. When the
chance is close to one (dense areas of fine-grain films such as Velvia) and there are millions of particles per
pixel, that walk takes millions of steps per pixel: 28 s against 0.2 s for a 360 x 240 crop. Drawing the
complement instead (the particles that did not develop) gives exactly the same distribution with a short walk.
Everything else is the engine's own algorithm, so grain statistics do not change.
"""

import numpy as np
from numba import njit, prange
from math import exp, sqrt


@njit(cache=True, inline="always")
def _binomial_one(n_val, p_val):
    """One draw of the engine's fast binomial, using the smaller of p and 1 - p (see the module note)."""
    if p_val <= 0.0:
        return 0
    if p_val >= 1.0:
        return n_val
    flipped = p_val > 0.5
    q = 1.0 - p_val if flipped else p_val
    if n_val < 25:
        count = 0
        for k in range(n_val):
            if np.random.rand() < q:
                count += 1
    else:
        mean = n_val * q
        var = n_val * q * (1.0 - q)
        if var > 10:
            count = int(np.round(mean + sqrt(var) * np.random.randn()))
            if count < 0:
                count = 0
            elif count > n_val:
                count = n_val
        else:
            u = np.random.rand()
            cdf = 0.0
            prob = (1.0 - q) ** n_val
            k = 0
            while cdf < u and k <= n_val:
                cdf += prob
                if k < n_val:
                    prob = prob * ((n_val - k) / (k + 1)) * (q / (1.0 - q))
                k += 1
            count = k - 1
    return n_val - count if flipped else count


@njit(cache=True, inline="always")
def _poisson_one(lam):
    """One draw of the engine's fast Poisson: Knuth below 30, a rounded normal above."""
    if lam <= 0.0:
        return 0
    if lam < 30.0:
        limit = exp(-lam)
        product = 1.0
        k = 0
        while product > limit:
            k += 1
            product *= np.random.rand()
        return k - 1
    value = int(np.round(lam + sqrt(lam) * np.random.randn()))
    return value if value > 0 else 0


@njit(parallel=True, cache=True)
def _grain_layer(density, out, density_max, n_particles, uniformity, particle_density):
    """The engine's layer_particle_model in one pass: develop probability, sensitised grains, developed grains."""
    flat = density.ravel()
    result = out.ravel()
    inverse_max = 1.0 / density_max
    for i in prange(flat.shape[0]):
        p = flat[i] * inverse_max
        p = min(max(p, 1e-6), 1.0 - 1e-6)
        saturation = 1.0 - p * uniformity * (1.0 - 1e-6)
        seeds = _poisson_one(n_particles / saturation)
        result[i] = _binomial_one(seeds, p) * particle_density * saturation


def layer_particle_model(density, density_max=2.2, n_particles_per_pixel=10, grain_uniformity=0.98, seed=None,
                         blur_particle=0.0, use_fast_stats=False):
    """Same result as the engine's function with its fast samplers, computed in a single parallel pass (always the fast samplers)."""
    if seed is not None:
        np.random.seed(seed)
    density_max = float(density_max)
    n_particles_per_pixel = float(n_particles_per_pixel)
    od_particle = density_max / n_particles_per_pixel
    source = np.ascontiguousarray(density)
    grain = np.empty(source.shape, dtype=source.dtype)
    _grain_layer(source, grain, density_max, n_particles_per_pixel, float(grain_uniformity), od_particle)
    if blur_particle > 0:
        from spektrafilm.utils.fast_gaussian_filter import fast_gaussian_filter
        grain = fast_gaussian_filter(grain, blur_particle * np.sqrt(od_particle))
    return grain


@njit(parallel=True, cache=True)
def fast_binomial(N_arr, p_arr):
    result = np.empty(N_arr.shape, dtype=np.int32)
    flat_N = N_arr.ravel()
    flat_p = p_arr.ravel()
    flat_result = result.ravel()
    for i in prange(flat_N.shape[0]):
        flat_result[i] = _binomial_one(flat_N[i], flat_p[i])
    return result
