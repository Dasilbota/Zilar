# Credits and notices

Zilar is a fork. It exists because of the work below.

## Base project
- **Spektrafilm LrC-Exp** v0.6.0 by ainepadma, https://github.com/ainepadma/Spektrafilm-LrC-Exp
  (Lightroom Classic plugin, workspace window, bridge and original interface).

## Simulation engine
- **spektrafilm** by Andrea Volpato, https://github.com/andreavolpato/spektrafilm (GPLv3; film and paper profiles CC BY-SA 4.0, some of them adapted for the engine version used here).
  Installed by `scripts/setup.ps1`, pinned to commit 3bb2c2d. Film modeling powered by spektrafilm.

## Film data and Prep
- **SpektraLab**: Cineon's spectral printing-density read follows the approach of its RFC-028 (no SpektraLab data is included).
- **Measured grain**: `bridge/grain_new.py` is the grain model of spektrafilm's experimental branch (commit 28bf883, the one Negs
  follows), copied from `spektrafilm/model/grain.py` and its helpers with only the imports changed (spektrafilm: GPL-3.0, Andrea Volpato and
  contributors); `assets/grain-new.json` holds each film's grain settings exported from that engine.
- **Negs** (https://github.com/noahhaasis/negs): 27 film and print-film profiles (CC BY-SA 4.0) with their notices and
  the changes made here in `assets/stocks-negs/NOTICE.md`; the per-film grain presets in `assets/grain-presets.toml`;
  and the Prep stage, ported to Python in `bridge/prep.py` (GPL-3.0, Copyright (c) 2026 yosoyelchris).

## Other
- Lightroom Classic SDK by Adobe.
- Photos in the screenshots in `docs/images`: free RAW files from Signature Edits, https://www.signatureedits.com/free-raw-photos/.
- Kodak, Fujifilm, Agfa, Konica Minolta and other film names are trademarks of their owners and only name the published data each profile was built from.
