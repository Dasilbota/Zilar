# Films imported from Negs

These 27 film and print-film profiles (24 from the first import plus Kodak EXR 100T, Agfa Portrait XPS 160 and Konica Minolta Professional 160, added 2026-11-25) come from the Negs project
(https://github.com/noahhaasis/negs, `data/profiles`). Each file keeps its original
`metadata` block with the copyright, license and citation text.

- Profiles: Copyright (c) 2026 Noah Haasis (Negs preparation), licensed CC BY-SA 4.0.
  Prepared with the profile-creation method and generic dye spectra of spektrafilm by
  Andrea Volpato (https://github.com/andreavolpato/spektrafilm, profiles CC BY-SA 4.0).
  Measurement data (c) FUJIFILM Corporation / Kodak, taken from the manufacturers' datasheets.
- `neutral_print_filters.json` is Negs' `data/filters/neutral_print_filters.json` with the
  imported stock names renamed.

## Changes made here (CC BY-SA 4.0 requires noting them)

- Installed under the key `negs_<original name>` and display name prefixed `N-`.
- `density_curves_model.model_type` `norm_cdfs` -> `cdfs` (same Gaussian formula, older name).
- `development_time` removed; `density_curves_layers` axes swapped from
  [exposure][channel][sublayer] to [exposure][sublayer][channel], as this engine reads them.
- Per-film grain tuning (`grain.toml`) and per-film coupler presets from Negs are not applied;
  the engine's generic grain and DIR-coupler defaults are used.

Converter: `tools/import_negs_films.py`.

## assets/grain-presets.toml
Copy of Negs' data/presets/grain.toml (spektrafilm experimental branch by Andrea Volpato, CC BY-SA 4.0, plus Negs-only entries). Used only for the optional "Measured grain" (named "Per-film grain" before Zilar 0.9.0).
