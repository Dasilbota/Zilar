# Zilar

**Film simulation inside Lightroom Classic.**

Zilar is a personal fork of [Spektrafilm-LrC-Exp](https://github.com/ainepadma/Spektrafilm-LrC-Exp), a test bench for film simulation inside Lightroom Classic: more films, black and white with development time, new functions and a different workflow. It is a beta, so feel free to test it.

Zilar renders with a Rust engine, on the graphics card when there is one and on the processor otherwise. If the Rust engine is not available, it falls back to the original Python engine and the results are the same.

Cull and do your basic edits in Lightroom, then open the Zilar workspace to pick a film and a paper, check the details and export in batches. Changed something in Lightroom afterwards? Refresh preview brings the edit into Zilar. The simulation engine is [spektrafilm](https://github.com/andreavolpato/spektrafilm) by Andrea Volpato.

**[Download the latest release](https://github.com/Dasilbota/Zilar/releases/latest)** · Windows x64 · Lightroom Classic · [Install steps](#install)

| Original | Fujifilm C200 |
|---|---|
| ![The photo before Zilar, as Lightroom shows it](docs/images/compare-before.jpg) | ![The same photo with Fujifilm C200 in Zilar](docs/images/compare-after.jpg) |

## A darkroom in a window

![The Zilar workspace: the photo on the left, film and paper selection and collapsible sections on the right, the filmstrip at the bottom](docs/images/workspace.jpg)

Pick a film and a paper, then shape the look: grain, halation, curves, frames. The preview follows every slider.

## What you get

**Films**
- Colour negative, colour slide and black and white (Kodak Double-X 5222 and Tri-X 7266), with a film type filter. Print Film 2302 is the paper for black and white.
- Development time for Kodak Double-X 5222 (4 to 12 minutes): contrast rises as you develop longer.
- The paper list follows the film you pick, and the film's recommended paper is chosen first. Previous and next arrows beside the film and paper fields step through the list.
- Films from the [Negs](https://github.com/noahhaasis/negs) project appear in the list with an N- in front of the name.

**Instant**
- One click gives the instant-film look: a film, a paper and a wide-bottom border together. One button for warm colour, one for black and white.

**Before the film: Prep**
- The Prep stage comes from [Negs](https://github.com/noahhaasis/negs): exposure, highlights, shadows, contrast, lift, gain, colour boost, saturation and midtone detail. Zilar adds shadow detail and highlight detail.
- A view-only mask mode shows where a detail adjustment acts.

![Prep with mask mode on for Highlight detail: the photo is shown in black, and in grey only where the adjustment acts](docs/images/prep-mask.jpg)

**After the film**
- Exposure, contrast, saturation and black and white points on the simulated result. Prep also has a black point and a white point.
- Curves (RGB, luma, per channel, plus four colour curves), a colour mixer (eight colours, each with hue, saturation and luminance) and zone grading.
- Halation with a mask mode that shows only the light it adds, plus antihalation layer, emulsion scatter and paper glare. A halation threshold lets only the brightest light feed the halo, so midtones and skin stay sharp.
- More control over the grain: strength, measured grain from real film data, and a monochrome grain option. Black-and-white films always have a single grain.
- Latitude compares the film's response with the scene's range and suggests a correction.

![Curves: the curve list open on Hue vs Sat, with RGB, luma, red, green, blue and four colour curves](docs/images/curves.jpg)

![Halation mask mode: the photo in black, with only the light that halation adds, in its own colour](docs/images/halation-mask.jpg)

![Film grain at 100%, with Measured grain and Monochrome grain ticked](docs/images/grain.jpg)

**Frame and marks**
- Paper border in several styles, film rebate (135, half frame, XPan and 120 gates), date back, custom text or PNG watermark and half-frame pairs.

![Frame and marks: paper border in the Instant wide bottom style on a black-and-white photo](docs/images/frame.jpg)

**Check your work**
- Histogram and waveform (RGB or luma), which stay at the top while the controls scroll, and also read a pinned photo.
- 100% crop with a sliding split against the original. Drag the divider right on the photo; it can be vertical or horizontal, and a double-click on its slider centres it.
- A/B compare: pin the current result, change the film, the paper or any setting, and compare. Swap puts the pinned photo on the other side; Pin another pins the photo you are editing as a second reference. The pinned photo stays while you edit another photo, so you can compare different photos.
- Clipping marks on the photo: red where all three channels are blown to white, blue where they are all at black, and black and yellow zebra stripes where one colour channel has reached its limit.

![The RGB histogram at the top of the right-hand column](docs/images/histogram.jpg)

![The luma waveform at the top of the right-hand column, next to the photo it measures](docs/images/waveform.jpg)

**Speed**
- The Rust engine renders on the graphics card (wgpu) or on the processor, and the panel lets you choose Automatic, GPU or CPU. It remembers the last film simulation, so repeating a render with the same film settings is quick.
- Display P3 and ProPhoto RGB output, Cineon and the halation and Prep masks also run in the Rust engine.

**Recipes and export**
- Save a complete film recipe and apply it to one photo or to a selection. Each photo remembers its own settings.
- Batch export with a queue: JPEG, PNG or TIFF, sRGB, Display P3 or ProPhoto RGB, output recipes and file name templates.

## Install

1. Download the release package and extract it fully.
2. Open the extracted `Zilar` folder and double-click `Install.bat`. The first installation needs an internet connection to download Python 3.13 and the rendering dependencies. If you need a proxy, run `.\scripts\setup.ps1 -Proxy http://127.0.0.1:PORT` in PowerShell instead. The release package already contains the compiled Rust engine, so there is nothing to compile. If it does not match the sources next to it, `Install.bat` builds it: that downloads Rust and the Microsoft C++ build tools, takes 15 to 30 minutes, and removes them again when it finishes.
3. In Lightroom Classic, go to File → Plug-in Manager, click Add and choose `Zilar.lrplugin`. Keep it in place next to the `workspace`, `assets`, `bridge` and `.venv` folders.
4. Open the window through File → Plug-in Extras → Zilar · Film Simulation.

The first export may take longer while the engine warms up. The workspace uses Windows PowerShell 5.1 and WPF, which come with Windows.

### A word about speed

The Rust engine is faster than the Python one, and a graphics card helps further. While you drag a slider you get a quick preview, and the full-quality one follows when you let go. The first render of a session takes longer while the engine warms up.

## License

Zilar is released under the GNU General Public License v3.0. See `LICENSE`. Credits for the work it builds on are in `NOTICE.md`: it is a fork of [ainepadma/Spektrafilm-LrC-Exp](https://github.com/ainepadma/Spektrafilm-LrC-Exp), its Rust engine is a modified copy of [turbasvin/spektrafilm-rs](https://github.com/turbasvin/spektrafilm-rs) (source in `rust-src/`), and it uses film profiles and the Prep stage from [Negs](https://github.com/noahhaasis/negs).

## Verification and sources

```
.\.venv\Scripts\python.exe -m unittest discover -s tests -p "test_*.py"
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\test_workspace_recipes.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\test_workspace_sidebar.ps1
```

The Rust engine has its own tests: run `cargo test` in `rust-src`. The Python tests use synthetic images to verify the physical recipes, black-and-white response, development time, local inspection, canvas, wide gamut, pairing, Cineon, accelerated kernels and file writing. The Lua 5.1 tests can be run from the project root with each script in `tests/test_*.lua`, and cover the floating window, recipes, photo selection and the export cache. Render error logs are under `.runtime/logs`.

The photos in the screenshots are free RAW files from [Signature Edits](https://www.signatureedits.com/free-raw-photos/). The film effects in the illustrations were rendered by this project.

The simulation engine was developed by Andrea Volpato, and the project pins its dependency to commit `3bb2c2d`. [spektrafilm](https://github.com/andreavolpato/spektrafilm) The Rust engine is a port of it. [spektrafilm-rs](https://github.com/turbasvin/spektrafilm-rs)

Cineon's spectral printing-density read follows the approach of SpektraLab's RFC-028. To reproduce the CineStill 800T look, use Kodak Vision3 500T with "Keep antihalation layer" unticked.

The LrC integration uses the Adobe Lightroom Classic SDK. [Adobe developer documentation](https://developer.adobe.com/lightroom-classic/)
