# Zilar

> **Zilar is a fork of [ainepadma/Spektrafilm-LrC-Exp](https://github.com/ainepadma/Spektrafilm-LrC-Exp) (based on v0.6.0)**, powered by [spektrafilm](https://github.com/andreavolpato/spektrafilm) by Andrea Volpato. See `NOTICE.md` for credits (including the film profiles and the Prep stage taken from [Negs](https://github.com/noahhaasis/negs)).

An experimental film-simulation plugin for Lightroom Classic, for **Windows only**.

Use Lightroom Classic to cull photos and make basic adjustments, then use the landscape workspace to choose a film and print paper, inspect details and export in batches. Current Zilar release: **0.9.0 (beta)**. The workspace uses Windows PowerShell 5.1 and WPF.

![The Zilar workspace. The photo is on the left; on the right, film and paper selection and the collapsed sections; at the bottom, the filmstrip.](docs/images/workspace.jpg)

The photo uses Kodak Portra 400 on Kodak Portra Endura paper.

## Installation and updates

Download and fully extract the Windows x64 release package. Open the extracted `Zilar` folder and double-click `Install.bat` (or run `.\scripts\setup.ps1` in PowerShell). The first installation needs an internet connection to download Python 3.13 and the rendering dependencies. 

```
.\scripts\setup.ps1
```

If you need a proxy, pass `-Proxy http://127.0.0.1:PORT` to the script. In Lightroom Classic, go to **File → Plug-in Manager** and add `Zilar.lrplugin`, keeping its relative position to the `workspace`, `assets`, `bridge` and `.venv` folders. Open the floating window through **File → Plug-in Extras → Zilar · Film Simulation**.

The first export may compile CPU kernels; the setup script can also do this ahead of time.

## Landscape workspace

The workspace title bar, sliders, input boxes, buttons and scroll bars share one dark-gray theme. The photo is shown on the left, and the filmstrip at the bottom switches photos. Film, paper, paper border, print settings, sync, export folder and export log all expand in the right-hand column of the same window. You can type or paste the absolute path of the export folder directly.

The preview requests a 16-bit LrC image at the actual display pixels of the photo area (including Windows display scaling) and then produces a lossless PNG. Resizing the window updates the preview resolution, up to 4096 px on the long edge. The full simulation keeps grain and halation; fast color uses the matching fast recipe. Paper border and film gate go through the same finishing step in the main preview and in normal exports. For a single photo, if only the border, date or film gate changes, the engine can reuse the image it already simulated.

## Film and darkroom

While you drag a slider in the right-hand column, the main canvas first shows a "Quick view", computed from an input with an 800 px long edge. When you stop adjusting, the plugin automatically produces an HD preview at display resolution. The 100% crop inspection and the export always use their own official rendering paths.


- **Choose film and paper.** The catalog covers black-and-white and color negative, color reversal (slide) and cinema positive print film. The paper list is filtered by the selected film, and the film's recommended paper is chosen first when you switch films. Reversal films use direct scanning; you can also turn on direct scanning manually for negatives. The black-and-white stocks (Kodak Double-X 5222, Tri-X 7266 and Print Film 2302) are grouped under one "B&W" film type. For Double-X, a **Development (min)** control in the Film section sets the development time from 4 to 12 minutes (6.5 is the standard); contrast rises with longer development.
- **Prepare the photo before the film.** "Prep" (Exposure, Highlights, Shadows, Contrast, Lift, Gain, Color boost, Saturation and midtone, shadow and highlight detail) adjusts the photo before it enters the film. The detail controls have a view-only "Mask mode" that shows, in grey, the area the adjustment changes.
- **Adjust print settings.** Expand the print settings in the right-hand column to adjust film exposure, print brightness, yellow/magenta filtration and preflash. The format is set in millimeters. The full simulation supports grain, halation, antihalation layer, emulsion scatter, highlight boost, dye-layer coupling (DIR couplers) and paper glare. Fast color uses a fixed recipe to generate a lookup table and suits tone-focused batch output.
- **Result grading.** Exposure, contrast, saturation and black/white points after printing act on the simulated result. Curves support RGB, luma and separate red, green and blue channels, plus four colour curves (Hue vs Hue, Hue vs Sat, Hue vs Lum and Lum vs Sat), and you can select, add, move and delete control points. Zone grading controls hue, saturation and luminance separately for master, shadows, midtones and highlights.
- **Check latitude.** "Latitude" compares the neutral gray-scale response of the current film scanned directly, of film plus paper, and the scene luminance of the current photo. The medium range is taken at 5%–95% of the simulated response and the scene range at the 1st and 99th percentiles of image luminance, with 18% gray as 0 EV. You can use the measured suggestion or adjust highlight and shadow pull manually. These values are computed from the current recipe.

![Prep with Mask mode on for Highlight detail: the photo is shown in black, and in grey only where the adjustment acts.](docs/images/prep-mask.jpg)

## Browsing and per-photo settings

- **Save a complete film recipe.** Enter a name under "Film recipes" in the right-hand column and save it to remember the current film, paper, simulation mode, grain, curves, zone grading, paper border and other finishing settings. After selecting a saved name you can apply it to the current photo or to all selected photos in LrC at once. Saving under the same name updates the original recipe. Export folder, file format and naming rules continue to be managed by "Output recipes".
- **Compare two finishing recipes.** After the HD preview is ready, click "A/B compare", then change the film, paper or parameters. The left side A keeps the result from the moment you clicked, and the right side B shows the current recipe; drag the divider in the right-hand column to compare the same position. Click "End A/B" to return to the current result. Switching photos or entering the original, histogram or local inspection ends the comparison. Export uses the current recipe.
- With a single photo selected you browse within the current filter result; with several selected you browse within the selection. You can go to the previous or next photo, page the thumbnails at the bottom or click a thumbnail to jump. After adjusting exposure or crop in LrC, click "Refresh preview".
- "Compare, histogram and 100% crop" lets you view the LrC-adjusted image, the film result or a sliding split. Crop mode obtains a full-size TIFF and sends only the selected area plus the surrounding margin needed for optical calculations to the engine. Inspection mode shows a single sRGB film result directly on the left canvas. Click "Result" to return to the whole image, including paper border, layout and date, as the full output.
- Changing a photo's film, paper or darkroom parameters saves its recipe in the project's `.runtime/photo-recipes`. Records are keyed by LrC catalog path and photo ID, including virtual copies. If you move or rename the catalog, you need to link the original recipes again. Use "Copy settings", "Paste to current" and "Sync to selection" to choose which parameter groups to sync.
- Output settings have three optional extras, all off by default: 16-bit PNG, a mild "Sharpen for screen" that only acts when Long edge is above 0, and Metadata (None, Copyright only, All except location, All, plus typed Author and Copyright). With the defaults the exported file is the same as before.
- Batch export prefers each photo's saved recipe; photos you have not edited individually use the current recipe. While the window is open, the same render process is reused. The first render may need to load the engine or compile numerical modules.


Click "100%" and "Split", then drag "Split position" to compare the same texture. The histogram in the right column covers the simulated result of the current crop.

![The RGB histogram at the top of the right-hand column.](docs/images/histogram.jpg)

## Paper border, film rebate and half frame

![Frame and marks: Paper border with the Instant wide bottom style, applied to a black-and-white photo.](docs/images/frame.jpg)

Film rebate, Date back, Paper border, Custom watermark and Half-frame pair are now groups inside one section, **Frame and marks** (click the group name to open it).

Click **Instant · warm color** under "Paper border" in the right-hand column to apply Kodak Portra 400, Portra Endura printing and a warm-white paper border to the current photo. **Instant · black and white** does the same with Kodak Double-X 5222, Kodak Print Film 2302 and a white border. Both are instant-film-style combinations built from the existing film simulation data. They turn off direct scanning and the film gate and keep your composition. The top and the left and right sides default to 6% of the short edge each, and the bottom is three times the top; you can keep adjusting the width and paper color, or switch back to equal borders on all four sides under "Border style".


After choosing "Instant wide bottom", use "Instant frame" to switch between the original ratio and a 1:1 square. In square mode, "Framing position" moves the crop frame along the long edge of the original: left-right for landscape photos, up-down for portrait photos. The crop applies to the whole picture before the border is added, including any film gate or layout already added.

Enter a single-line caption under "Bottom caption" and press Enter, and the text is printed centered on the wide bottom border. Writing `{date}` uses the capture date of the photo; if there is no date, that spot stays empty. Composition, framing position and caption can all be saved with the film recipe.

"Caption font" lets you choose a TrueType, OpenType or font collection installed on Windows. For Chinese captions, choose a font that includes Chinese glyphs.

### Custom watermark

Expand "Custom watermark" in the right-hand column and choose "Text" to set a signature, font and text color (such as `#FFFFFF`); `{date}` is also supported. After choosing "PNG image", paste the full path of a transparent PNG and press Enter. You can place it in one of the four corners or the center and adjust size and opacity. The watermark is drawn at the final output size and is visible in the preview and in normal exports.

Fonts and PNG paths are saved with the film recipe. When you use another computer, install the corresponding font and point to an accessible PNG file again. Cineon negative output does not get a watermark.

- "Paper border" leaves an equal-width margin of paper around the result, in bright white, warm white, black or a custom color. Automatic printing uses warm white, with each side defaulting to 3.5% of the short edge of the image before the border, adjustable between 0–30% or off. Older per-photo recipes without border settings also use automatic mode. Direct film scans have no border by default, but you can set a paper color manually. The paper border is exported together with the result; when you set an output long edge, the size includes the border. Cineon negatives keep their density encoding.
- "Film rebate" offers 135, half frame, XPan and several 120 gates, with adjustable sprocket holes, film name, frame number, rebate fog and light leaks. The gate geometry and edge markings are drawn by the program, and choosing a gate crops to its aspect ratio.
- The date back can be used on its own and reads the capture date or the shutter speed, aperture and focal length of the photo, with options for position, size, brightness and margin. If no date is available, the current date is not filled in.
- "Half-frame pair" places two photos side by side or stacked, with separate exposure, scale and offset for each frame and an adjustable gap. With several photos selected, they are paired two at a time in order, and each side keeps its own recipe. A leftover single photo is marked as skipped in the export log.

## Export

You can click Export while a preview is still rendering. Each click adds the current photo or selection, the per-photo film recipes and the output settings to a queue, and the batches are processed in the order you clicked. You can then switch photos, grade, or change the folder for the next batch; "Stop after this item" lets the current export finish and cancels the remaining queue. The queue runs only while the workspace is open. LrC basic adjustments follow the state at the moment the intermediate TIFF is generated.

Extra films and print films from the Negs project are listed with names starting with "N-" (see `assets/stocks-negs/NOTICE.md`).

"Output recipes" saves named export settings, including folder, format, JPEG quality, custom long edge, color space and file naming. The file name template supports `{name}`, `{film}`, `{paper}` and `{date}`. For same-name files you can add a suffix, skip, or overwrite existing results. The default output goes to `exports` inside the project. You can stop the queue after the current photo finishes and check the result of each item in the "Export log".

Normal output supports JPEG, 8-bit PNG and 8/16-bit TIFF, with sRGB, Display P3 or ProPhoto RGB. The render pipeline receives a 16-bit ProPhoto RGB intermediate image from LrC, generates pixels in the chosen space and embeds the matching ICC profile. The EXIF, IPTC and XMP of the source photo are not copied over as a whole.

The full simulation uses parallel CPU kernels to compute grain and scanner color response. Grain keeps the statistical distribution of the original model, but the random texture at each pixel may differ from older versions. Fast color processes full-size pixels directly through compiled interpolation and grading. Actual time depends on image size, whether it is the first load, the recipe and how long LrC takes to generate the TIFF.

When exporting consecutively from the same window, the plugin keeps up to four intermediate TIFFs totaling 384 MiB. Before reusing one, it checks the photo, edit time, source file state and output size. Click "Refresh preview" to clear the reuse records manually. The export log shows separately the time to prepare the LrC image and the time to render and write to disk.

Cineon DI generates log encoding from the density of the developed negative and outputs a single 16-bit TIFF. On the 10-bit Cineon scale the reference black is 95 and the reference white is 685, with code values scaled to 16-bit storage and no display ICC embedded. In grading software that supports Cineon, interpret it as Cineon Log. It follows its own negative-density pipeline, without printing, rebate or layout. The implementation has not been compared pixel by pixel with the reference program.

## License

Zilar is released under the GNU General Public License v3.0. See `LICENSE`; credits for the work it builds on are in `NOTICE.md`.

## Verification and sources

```
.\.venv\Scripts\python.exe -m unittest discover -s tests -p "test_*.py"
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\test_workspace_recipes.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\test_workspace_sidebar.ps1
```

The Python tests use synthetic images to verify the physical recipes, black-and-white response, development time, local inspection, canvas, wide gamut, pairing, Cineon, accelerated kernels and file writing. The Lua 5.1 tests can be run from the project root with each script in `tests/test_*.lua`, and cover the floating window, recipes, photo selection and the export cache. Render error logs are under `.runtime/logs`.

The photos in the screenshots are free RAW files from [Signature Edits](https://www.signatureedits.com/free-raw-photos/). The film effects in the illustrations were rendered by this project.

The simulation engine was developed by Andrea Volpato, and the project pins its dependency to commit `3bb2c2d`. [spektrafilm](https://github.com/andreavolpato/spektrafilm)

Cineon's spectral printing-density read follows the approach of SpektraLab's RFC-028. To reproduce the CineStill 800T look, use Kodak Vision3 500T with "Keep antihalation layer" unticked.

The LrC integration uses the Adobe Lightroom Classic SDK. [Adobe developer documentation](https://developer.adobe.com/lightroom-classic/)
