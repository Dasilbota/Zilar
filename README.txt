ZILAR 0.10.0 (beta) - film simulation workspace for Lightroom Classic (Windows)
======================================================================

Zilar is a fork of Spektrafilm LrC-Exp (v0.6.0, by ainepadma), powered by the
spektrafilm engine (Andrea Volpato) and its Rust port (spektrafilm-rs, by turbasvin).
Film profiles and the Prep stage from Negs. Full credits: NOTICE.md.

Highlights
  - English interface
  - Rust engine (graphics card or processor), with the Python engine as a fallback
  - 27 extra films from Negs (names start with "N-")
  - Black-and-white films (Double-X 5222, Tri-X 7266) with a development time control
  - Prep section (Exposure, Highlights, Shadows, Contrast, Lift, Gain, Color boost, Saturation, Midtone, Shadow and Highlight detail)
  - Film and paper search, previous/next arrows, favorites, recipes as files, 50% zoom, per-photo settings file
  - Colour mixer (eight colours), Prep black and white points, halation threshold
  - A/B compare with swap and a second pinned photo, draggable vertical or horizontal divider, clipping marks

INSTALL
-------
1. Extract the WHOLE zip (right-click > Extract All). Do not run it from inside
   the zip. Put the "Zilar" folder somewhere permanent, for example C:\Zilar,
   and do not move it afterwards.
2. Double-click "Install.bat" and wait for it to finish (internet required, can take
   several minutes). At the end it prints the path of the plugin folder.
   The package contains the compiled Rust engine. If it does not match the sources
   next to it, Install.bat builds it (15-30 minutes; it downloads Rust and the C++
   build tools and removes them again).
   - If Windows says "Windows protected your PC", click "More info" and then
     "Run anyway". If that option is missing: right-click the original zip >
     Properties > tick "Unblock" > OK, then extract again.
3. In Lightroom Classic: File > Plug-in Manager > Add, and choose the
   "Zilar.lrplugin" folder INSIDE the Zilar folder. It appears in the list as "Zilar".
4. To update from a previous Zilar: extract over the same folder (keep .runtime and .venv),
   restart Lightroom, and run Install.bat again if the release notes say so.

USE
---
File > Plug-in Extras > "Zilar - Film Simulation".
Prep is the first section in the right-hand column. All sliders default to 0, and
zero is an exact bypass (the image is unchanged). In the film list look for "N-".

REMOVE ZILAR
-------------
Remove "Zilar" in the Plug-in Manager, then delete the Zilar folder.

IF SOMETHING FAILS
------------------
Take a screenshot of the black installer window (or of the error in Lightroom) and send it to me.

TIP: double-click a slider (or its name) to reset it to its original value, as in Lightroom.

MEASURED GRAIN: tick "Measured grain" (under Grain strength) to scale the grain by each film's measured granularity. Off by default.

MONOCHROME GRAIN: tick "Monochrome grain" to remove the colour from the grain. Off by default.

FILM, PRINT AND SCANNER: the right-hand column follows the path of the light. "Film" holds format, film exposure,
film gamma, grain, halation, dye-layer coupling and the camera diffusion filter. "Print" holds print brightness, the filters,
preflash, print curves, paper glare and the print diffusion filter. "Scanner" holds blur, white/black point and unsharp mask.
Only "Film and paper" is open at start; every other section, and the "Advanced ..." and diffusion/print-curve groups, starts closed so you can open them in order. Their values start at "as it is
today": the advanced grain and halation sliders multiply what the film already has (1 = unchanged), and the filter and curve
groups do nothing until you tick their checkbox.

RESET: "Reset all adjustments" (top of the right-hand column) and "Reset section" (inside each section) restore the original values. Film and paper stay.

RECIPES
Each recipe is one .json file in the Recipes folder (Recipes\Film and Recipes\Output). Names like Travel/Beach make subfolders.
Type in the recipe box to search; right-click a recipe to rename, delete or export it.
To share a recipe, send its file. To use one you received, drop it in Recipes\Film (or Output) and press "Reload list from folder",
or use "Import recipes..." in the Recipe backup section.

FAVORITES
Use the star next to Film or Paper to mark favorites. "Film type" has a "Favorites" entry; the Paper list has "Favorite papers only".
Favorites are kept in their own folder: Favorites\favorites.json (separate from the recipes).

SETTINGS FILE NEXT TO EACH PHOTO
Each edited photo gets a small file beside it, e.g. IMG_0001.dng.spektrafilm.json. It holds that photo's
film settings, so you can add the photo to any Lightroom catalog (choose "Add") and the settings come back.
If you move or rename the photo yourself, move or rename this file with it. If you move photos inside Lightroom,
move the file by hand too, because Lightroom only moves its own XMP. Virtual copies do not get a file of their own.

License: GPL-3.0 (see LICENSE).
