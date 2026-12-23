# Short explanations shown when the mouse rests on a control's name (or on a checkbox).
# Keys are the recipe keys.
function Get-FieldTips {
    $same = 'Multiplies the value this film already has. 1 = the film as it is.'
    $tips = @{
        # Prep (before the film)
        prep_exposure = 'Brightens or darkens the photo before the other Prep controls act, so Highlights and Shadows work on the adjusted picture. In stops (EV).'
        prep_highlights = 'Pulls the brightest areas down (negative) or pushes them up (positive), before the film.'
        prep_shadows = 'Lifts the dark areas (positive) or deepens them (negative), before the film.'
        prep_contrast = 'Contrast around mid grey, before the film. Positive = punchier, negative = flatter.'
        prep_lift = 'Moves the black level. Positive lifts the darks, negative deepens them. Acts mostly on the shadows.'
        prep_black = 'Pulls the darkest tones down to black before the film sees them. Higher values deepen the shadows and keep more separation in them than doing it at the end (Result grading).'
        prep_white = 'Pushes the brightest tones up to white before the film sees them.'
        prep_gain = 'Scales all tones up or down. Acts mostly on the highlights; the blacks barely move.'
        prep_color_boost = 'Adds (or removes) colour mostly in muted areas. Colours that are already strong change less.'
        prep_saturation = 'Overall colour saturation of the photo, before the film.'
        prep_midtone_detail = 'Boosts (or softens) fine detail and texture, strongest from the midtones up.'
        prep_shadow_detail = 'Boosts (or softens) fine detail only in the shadows. It also brings out noise.'
        prep_highlight_detail = 'Boosts (or softens) fine detail only in the highlights.'
        # Film
        format_mm = 'Size of the film frame, long edge in mm (35 = 35 mm film). A smaller frame shows more grain and halation for the same picture, a larger one less.'
        dev_time = 'How long the film stays in the developer, in minutes. Longer development raises contrast and density, shorter lowers them. 6.5 is the standard time. The curves are measured at 4, 5, 6.5, 9 and 12 minutes and the values in between are interpolated.'
        film_ev = 'Exposes the film more or less, in stops, inside the film (after Prep). It brightens or darkens the final picture, unless "Print compensates exposure" (just below) is on: then the print makes up for it and the brightness stays about the same.'
        film_gamma = 'Contrast of the negative. Below 1 lowers it, above 1 raises it.'
        grain_on = 'Simulated film grain. Untick for a clean image.'
        grain = 'Amount of grain. 1 = the film as it is, 0 = none, 2 = twice as strong.'
        grain_per_film = 'Uses the newer spektrafilm engine''s grain model with this film''s own measured granularity for each colour channel, its emulsion layers and blur. Fine films look finer and coarse films coarser.'
        grain_mono = 'Removes the colour from the grain, so it looks like monochrome noise. Black-and-white films always have a single grain, so this does not apply to them.'
        grain_sublayers = 'Models each colour layer as three sub-layers with different grain sizes. Off = a simpler, single-layer grain.'
        g_size_r = "Without Measured grain: grain size in the red layer. With it: granularity (RMS), how strong the grain is in the red layer. Not used with Monochrome grain. $same"
        g_size_g = "Without Measured grain: grain size in the green layer. With it: granularity (RMS), how strong the grain is in the green layer. Not used with Monochrome grain. $same"
        g_size_b = "Without Measured grain: grain size in the blue layer. With it: granularity (RMS), how strong the grain is in the blue layer. Not used with Monochrome grain. $same"
        g_layer_1 = "Grain size of sub-layer 1 (the coarsest grains). $same"
        g_layer_2 = "Grain size of sub-layer 2 (medium grains). $same"
        g_layer_3 = "Grain size of sub-layer 3 (the finest grains). $same"
        g_dmin = "Minimum density used by the grain model, which affects how the grain behaves in the lightest parts of the negative. $same"
        g_nonuni = "How uneven the grain is from place to place. Higher = more patchy. $same"
        g_blur = "Softens the grain. $same"
        g_cloud = "Softening from the dye clouds around each grain. $same"
        g_micro_sigma = "Strength of the fine clumping inside the grain. $same"
        g_micro_clump = "Size of the fine clumps inside the grain. $same"
        g_usm_sigma = "Size of the grain sharpening, which gives back the resolution that the grain blur takes away. Only with Measured grain. $same"
        g_usm_amount = "Amount of the grain sharpening. 0 = none. Only with Measured grain. $same"
        halation_on = 'Glow around bright areas, caused by light bouncing back inside the film (a reddish halo).'
        antihalation = 'Keeps the film''s anti-halation layer. Untick for the stronger halo of films without it. It is greyed out for films that already have no layer, like Cinestill.'
        halation = 'Strength of the halation halo. 1 = the film as it is.'
        scatter = 'Soft spread of light inside the emulsion, which gently blurs bright edges. It happens in every film, with or without halation. 1 = the film as it is, 0 = none.'
        boost = 'Brightens very bright spots before halation is computed, so lamps and highlights glow more. In stops; 0 = off.'
        h_scatter_size = "Size of the soft light scatter inside the emulsion. $same"
        h_halo_size = "Size of the halation halo. $same"
        h_core = "Width of the sharp core of the scatter. $same"
        h_tail = "Length of the soft tail of the scatter. $same"
        h_tailw = "How much of the scattered light goes into the tail instead of the core. $same"
        h_str_r = "Strength of the halo in the red layer (film halos are mostly red). $same"
        h_str_g = "Strength of the halo in the green layer. $same"
        h_str_b = "Strength of the halo in the blue layer. $same"
        h_sigma = "How far the halo spreads. $same"
        h_decay = "How much each bounce of light inside the film weakens the halo. $same"
        h_protect = "How many stops of the brightest highlights are protected from the highlight boost. $same"
        h_range = "How gradually the highlight boost fades in. $same"
        h_thresh = "Makes only the brightest light feed the halo, so midtones and skin stay sharp. The higher the value, the stricter: 3 = most of the highlights, 5 = only lamps and strong reflections, 6 = only what is almost clipped. 0 = off (the whole image feeds the halo, as in the film)."
        h_tluma = 'Ticked: the threshold looks at the overall brightness of each pixel, so skin and coloured clothes do not feed the halo just because one colour is high. Unticked: each colour is judged on its own, which also lets pure red lights glow. Only acts when Halation threshold is above 0.'
        h_tsoft = "How gradually the halo starts around the threshold, in stops. Small = abrupt, large = smooth. Only with Halation threshold above 0."
        couplers_on = 'Dye-layer coupling (DIR couplers): a chemical effect of colour negative film that separates colours more and slightly crisps edges. Untick to see the film without it.'
        couplers = 'Strength of the dye-layer coupling. 1 = the film as it is.'
        # Print
        print_ev = 'Exposure of the print, in stops. Positive = brighter picture, negative = darker.'
        yellow = 'Yellow filter in the enlarger. Positive makes the picture bluer, negative makes it more yellow.'
        magenta = 'Magenta filter in the enlarger. Positive makes the picture greener, negative makes it more magenta.'
        print_comp = 'Off (default): Film exposure EV brightens or darkens the final picture directly. On: the print exposure is adjusted to offset Film exposure EV, like a lab re-timing the print for an over- or underexposed negative, so the brightness stays about the same and only the negative''s character changes (contrast, colour, grain). It only matters when Film exposure EV is not 0.'
        lens_blur = 'Softness of the camera lens, in micrometres on the film. 0 = a perfectly sharp lens. Larger values soften fine detail before the film records it.'
        preflash_y = 'Tints the preflash light yellow (+) or blue (-). It only matters when Paper preflash is above 0.'
        preflash_m = 'Tints the preflash light magenta (+) or green (-). It only matters when Paper preflash is above 0.'
        preflash = 'Flashes the paper with a little uniform light before printing, which slightly darkens the lightest areas and flattens the print.'
        pc_on = 'Turns on the print-curve controls below. Off = the paper exactly as it is.'
        pc_gamma = 'Contrast of the paper, like a paper grade. 1 is the paper as it is.'
        pc_exhaust = 'Developer running out in the dark areas of the print: shadows roll off more gently.'
        pc_fast = 'Contrast of the paper''s fast layers (the more light-sensitive part of the emulsion).'
        pc_slow = 'Contrast of the paper''s slow layers (the less light-sensitive part of the emulsion).'
        pc_red = 'Contrast of the paper''s red-sensitive layer. Different values per colour create colour shifts that change between shadows and highlights.'
        pc_green = 'Contrast of the paper''s green-sensitive layer. Different values per colour create colour shifts that change between shadows and highlights.'
        pc_blue = 'Contrast of the paper''s blue-sensitive layer. Different values per colour create colour shifts that change between shadows and highlights.'
        spectral_blur = 'Gaussian blur applied to the light spectrum the program rebuilds for each pixel, in nanometres (nm, the unit of the wavelength of light). 0 = off. Low values are subtle, higher ones gradually mute the colours.'
        dc_same = "How strongly each colour layer holds back its own development, which raises contrast and local contrast. $same"
        dc_inter = "How strongly each colour layer holds back the other layers, which separates the colours and changes saturation. $same"
        dc_size = 'How far the coupler effect spreads sideways, in micrometres. Larger = a softer, wider edge effect. 20 is the film default, 0 = no spreading.'
        dc_tail = 'Reach of the long, faint part of that spread, in micrometres. 200 is the film default.'
        dc_tailw = 'How much of the coupler effect goes into the long tail instead of the near spread. 0.06 is the film default.'
        glare_on = 'Light reflecting off the paper surface, which lifts the deepest blacks a little and softens contrast.'
        glare = 'Strength of the paper glare. 1 = the default amount, 0 = none.'
        glare_rough = 'How uneven the glare is across the paper (0 = smooth, 2 = very patchy).'
        glare_blur = 'Softness of the glare pattern. Higher = smoother.'
        # Scanner
        sc_blur = 'Blur from the scanner lens, as in a slightly soft scan. 0 = none.'
        sc_white_on = 'Stretches the picture so its brightest point reaches the white level below.'
        sc_white = 'The level the white point is set to when white point correction is on.'
        sc_black_on = 'Stretches the picture so its darkest point reaches the black level below.'
        sc_black = 'The level the black point is set to when black point correction is on.'
        sc_unsharp_sigma = 'Radius of the scanner sharpening (unsharp mask). Larger = broader, softer sharpening.'
        sc_unsharp_amount = 'Strength of the scanner sharpening. 0 = none. The default (0.7) is what the program always applied.'
        # Result grading (after the print)
        exposure = 'Brightens or darkens the finished picture, in stops (EV). Unlike Film exposure it acts on the result, after the print.'
        contrast = 'Contrast around mid grey, on the finished picture. Positive = punchier, negative = flatter.'
        brightness = 'Moves all tones up or down a little, on the finished picture.'
        'options.saturation' = 'Colour saturation of the finished picture. 0 = as it is, negative = more muted, positive = more vivid.'
        highlights = 'Brightens (positive) or darkens (negative) mostly the bright areas of the finished picture.'
        shadows = 'Brightens (positive) or darkens (negative) mostly the dark areas of the finished picture.'
        black = 'Black point: tones below this level become pure black. Raising it deepens the blacks and adds contrast, at the cost of shadow detail.'
        white = 'White point: tones above this level become pure white. Raising it blows out more of the brightest areas.'
        # Latitude
        shadow_pull = 'Lifts very dark parts of the scene towards middle grey, by at most this many stops and with a soft knee. 0 = off. Useful when the shadows are deeper than the film and paper can hold.'
        highlight_pull = 'Pulls very bright parts of the scene down towards middle grey, by at most this many stops and with a soft knee. 0 = off. Useful when the highlights are brighter than the film and paper can hold.'
        # Zone grading
        'local.hue' = 'Colour of the tint added to the chosen range, as a position on the colour wheel in degrees (0 = red, 120 = green, 240 = blue).'
        'local.saturation' = 'How strong that tint is. 0 = no tint.'
        # Color mixer
        'local.mixHue' = 'Turns the chosen color around the color wheel, by up to 60° at 100 (positive = towards the next color: red to orange to yellow to green). Nearby colors follow a little. A dot after a color name in the list means that color has a slider moved.'
        'local.mixSaturation' = 'Makes the chosen color more vivid (positive) or more muted (negative) without changing how bright it is. -100 removes its color completely.'
        'local.mixLuminance' = 'Brightens (positive) or darkens (negative) the chosen color. Darkening a color gives it more weight and depth without making it grey.'
        luminance = 'Brightens (positive) or darkens (negative) the chosen range.'
        # Film and paper
        film = 'The camera film simulated for this photo.'
        paper = 'The paper the film is printed on. It is not used with "Scan film directly".'
        scan = 'Skips the paper and shows the film scanned directly (a negative looks inverted and orange). Slide films always work this way.'
        mode = 'Full simulation runs the complete film model, grain and halation included. Fast color is a quicker approximation that suits tone-focused batches.'
        # Frame and marks
        gate = 'Frame shape and rebate drawn around the picture. Choosing one crops the photo to that aspect ratio. "No rebate" leaves the picture as it is.'
        holes = 'Draws the sprocket holes of 35 mm film along the rebate.'
        markings = 'Prints the film name and the frame number on the rebate.'
        frameNumber = 'Frame number printed on the rebate.'
        fog = 'Fogging of the unexposed film edge, as on a real roll. 0 = clean.'
        leak = 'Light leaking in at the edge of the frame. 0 = none.'
        dateFace = 'Text imprinted like a camera date back: the capture date, or shutter speed, aperture and focal length. No date is invented when the photo has none.'
        datePosition = 'Corner of the picture where the date-back text goes.'
        dateSize = 'Size of the date-back text, as a share of the short edge of the picture.'
        dateMargin = 'Distance of the date-back text from the edge, as a share of the short edge.'
        dateBrightness = 'Brightness of the date-back text. Lower = more discreet.'
        paperLayout = 'Even = the same border on all sides. Instant = a wide bottom edge, like an instant print.'
        paperBorder = 'Colour of the paper border. Auto lets the program choose from the paper, Off draws no border, Custom uses the hex colour below.'
        paperMargin = 'Border width, as a percentage of the short edge of the picture.'
        paperColor = 'Colour of the border when Paper color is Custom, as a hex code (for example #F7F3E9).'
        instantFrame = 'Instant print only: keep the original proportions of the photo, or crop it to a square.'
        instantPosition = 'Square instant frame only: slides the crop along the long edge of the photo (left-right for landscape, up-down for portrait).'
        paperCaption = 'Text written on the wide bottom edge of an instant print. {date} inserts the capture date.'
        captionFont = 'Font of the bottom caption. Auto picks one that suits the border.'
        watermark = 'Off, a text watermark, or a PNG image placed on the finished picture.'
        watermarkText = 'The text of the watermark.'
        watermarkFont = 'Font of the watermark text. Auto picks one for you.'
        watermarkColor = 'Colour of the watermark text, as a hex code (for example #FFFFFF).'
        watermarkPng = 'Full path of the PNG file used as watermark, for example C:\Pictures\logo.png.'
        watermarkPosition = 'Where the watermark sits on the picture.'
        watermarkSize = 'Size of the watermark, as a percentage of the short edge of the picture.'
        watermarkOpacity = 'How solid the watermark is. 100 = fully opaque.'
        pair = 'Places two photos side by side or stacked on one frame, like a half-frame camera. With several photos selected they are paired two at a time, in order.'
        pairDirection = 'Place the two photos side by side (horizontal) or one above the other (vertical).'
        pairGap = 'Space between the two photos, in millimetres.'
        firstEv = 'Exposure of the first photo of the pair, in stops.'
        secondEv = 'Exposure of the second photo of the pair, in stops.'
        firstScale = 'Enlarges the first photo inside its half. 1 = fitted.'
        secondScale = 'Enlarges the second photo inside its half. 1 = fitted.'
        firstX = 'Moves the first photo left or right inside its half.'
        secondX = 'Moves the second photo left or right inside its half.'
        firstY = 'Moves the first photo up or down inside its half.'
        secondY = 'Moves the second photo up or down inside its half.'
        # Output settings
        format = 'File type of the exported photo. Cineon log TIFF keeps the film negative as a log scan, with no paper.'
        space = 'Colour space of the exported file. sRGB suits screens and most uses; Display P3 and ProPhoto RGB are wider.'
        quality = 'JPEG quality, from 1 to 100. Higher = larger file, fewer artefacts.'
        bits = 'TIFF bit depth. 16-bit keeps more tonal detail and makes bigger files.'
        pngBits = 'PNG bit depth. 8-bit is the usual PNG. 16-bit keeps more tonal detail and makes much bigger files; not every program opens it.'
        sharpen = 'Adds mild sharpening after the photo is made smaller. Only acts when Long edge is above 0; at original size nothing is added. Off by default.'
        metaMode = 'Which photo information (camera, lens, exposure, date...) is copied into the exported file. None = like before. All except location never copies where the photo was taken.'
        metaAuthor = 'Name written into the Author field of every exported file. Leave empty to write nothing.'
        metaCopyright = 'Text written into the Copyright field of every exported file, for example (c) Your Name 2026. Leave empty to write nothing.'
        edge = 'Length of the long edge of the exported file, in pixels. 0 = keep the original size.'
        nameTemplate = 'File name pattern. {name} original name, {film} film, {paper} paper, {date} date.'
        collision = 'What to do when a file with the same name already exists: add a suffix, skip the photo, or overwrite the old file.'
        folder = 'Folder where exported files are saved. Type the path or click Browse folders to choose it in a Windows folder window.'
    }
    foreach ($prefix in 'cd','pd') {
        $where = if ($prefix -eq 'cd') { 'on the camera lens' } else { 'at the enlarger' }
        $tips["${prefix}_on"] = "A diffusion filter ${where}: highlights bloom into a soft halo."
        $tips["${prefix}_family"] = 'Filter type. Black Pro-Mist absorbs a little of the scattered light, lifting shadows. The other three keep all of it.'
        $tips["${prefix}_strength"] = 'Filter stop: 0.125, 0.25, 0.5, 1 or 2. Higher = more glow.'
        $tips["${prefix}_scale"] = 'Size of the glow. Multiplies the filter''s own halo width.'
        $tips["${prefix}_warmth"] = 'Colour of the outer halo. Positive = warmer (redder), negative = cooler.'
        $share = ' The three shares (core, halo, bloom) always add up to the same total.'
        $tips["${prefix}_core_i"] = "Share of the glow in the tight inner core.$share"
        $tips["${prefix}_halo_i"] = "Share of the glow in the middle halo.$share"
        $tips["${prefix}_bloom_i"] = "Share of the glow in the wide outer bloom.$share"
        $tips["${prefix}_core_s"] = 'Width of the tight inner core.'
        $tips["${prefix}_halo_s"] = 'Width of the middle halo.'
        $tips["${prefix}_bloom_s"] = 'Width of the wide outer bloom.'
    }
    return $tips
}

# The tip of the Curve list follows the curve that is chosen: one short explanation for each.
$script:CurveTips=@{
    rgb='Tone curve for the whole picture. Raise the line to brighten, lower it to darken; an S shape adds contrast. It acts on the three colour channels together.'
    luma='Tone curve for brightness only. It makes tones lighter or darker without pushing the colours.'
    red='Tone curve for the red channel only. Raise the line to add red in those tones, lower it to take red away (towards cyan). Handy for tinting shadows or highlights.'
    green='Tone curve for the green channel only. Raise the line to add green in those tones, lower it to take green away (towards magenta). Handy for tinting shadows or highlights.'
    blue='Tone curve for the blue channel only. Raise the line to add blue in those tones, lower it to take blue away (towards yellow). Handy for tinting shadows or highlights.'
    hue_hue='Horizontal: the hue of each colour in the photo, running red, yellow, green, cyan, blue, magenta and back to red. Vertical: where that colour goes. Flat in the middle means no change. Raise a point to turn that colour towards the next one in that order (up to 60 degrees), lower it to turn it the other way. Greys and very faint colours stay put.'
    hue_sat='Horizontal: the hue of each colour in the photo, running red, yellow, green, cyan, blue, magenta and back to red. Vertical: its saturation. Flat in the middle means no change. Raise a point to make that colour more colourful, lower it to make it less. Greys stay put.'
    hue_lum='Horizontal: the hue of each colour in the photo, running red, yellow, green, cyan, blue, magenta and back to red. Vertical: its brightness. Flat in the middle means no change. Raise a point to make that colour lighter, lower it to make it darker. Greys stay put.'
    lum_sat='Horizontal: the brightness of the tones, from dark to light. Vertical: colourfulness. Flat in the middle means no change. Raise a point to make those tones more colourful, lower it to make them less.'
}
function Get-CurveTip([string]$Channel) {
    if ($script:CurveTips.ContainsKey($Channel)) { return $script:CurveTips[$Channel] }
    return $script:CurveTips['rgb']
}

# Short explanations for buttons and lists that are not recipe fields. They are matched by their text (or, for
# lists, their accessible name) and never replace a tip that was already set.
function Set-ControlTips($Root) {
    $buttons = @{
        'Apply measured suggestion' = 'Sets Shadow pull and Highlight pull to the largest values this photo needs to fit its shadows and highlights inside the film and paper range. It is a ceiling, not a recommendation: high values lift the shadows a lot or darken the highlights a lot, and can flatten the image. Try a smaller value by hand, or use Reset section.'
        'Add point' = 'Adds a control point halfway between the selected point and the next one. Or click an empty spot on the curve. Drag to adjust (Ctrl: fine). Double-click a point: back to where you created it.'
        'Remove point' = 'Removes the selected control point. The two end points cannot be removed.'
        'Reset curve' = 'Puts the chosen curve back to no change: a straight diagonal for the tone curves, a flat line for the colour curves.'
        'Instant · warm color' = 'Sets Kodak Portra 400, Portra Endura paper and a warm-white instant border on this photo.'
        'Instant · black and white' = 'Sets Kodak Double-X 5222, Print Film 2302 and a white instant border on this photo.'
        'Copy settings' = 'Copies the recipe of this photo, limited to the groups ticked above.'
        'Paste to current' = 'Applies the copied settings, limited to the groups ticked above, to this photo.'
        'Sync to selection' = 'Applies this photo''s settings, limited to the groups ticked above, to every selected photo.'
        'Load recipe' = 'Applies the output recipe chosen in the list: folder, format, quality, size, colour space and file naming.'
        'Save recipe' = 'Saves the current output settings under the name typed above. An existing name is updated.'
    }
    $lists = @{
        'Range' = 'Which part of the picture the hue, saturation and luminance below act on: everything (Master), the shadows, the midtones or the highlights.'
    }
    function Visit($Element) {
        if ($null -eq $Element) { return }
        try {
            if ($Element -is [Windows.Controls.Button] -and !$Element.ToolTip) {
                $text = [string]$Element.Content
                if ($buttons.ContainsKey($text)) { $Element.ToolTip = $buttons[$text] }
            } elseif ($Element -is [Windows.Controls.ComboBox] -and !$Element.ToolTip) {
                $name = [Windows.Automation.AutomationProperties]::GetName($Element)
                if ($name -and $lists.ContainsKey($name)) { $Element.ToolTip = $lists[$name] }
            }
            foreach ($child in @([Windows.LogicalTreeHelper]::GetChildren($Element))) {
                if ($child -is [Windows.DependencyObject]) { Visit $child }
            }
        } catch {}
    }
    # A tip is a convenience: whatever happens here, the window must still open.
    try { Visit $Root } catch {}
}
