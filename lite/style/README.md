# Monitor App pixel-art style kit

Wilson (2026-12-01): the panel art style "should apply to everything in the
app, including UI". This folder is that style as plain files, made by the
same code that draws the device panels, so screens and panels match.
Regenerate with `dart run bin/panelart.dart kit ../style` in `lite/core`.

| File | What |
|---|---|
| `palette.json`, `palette.png` | The only colours. Ramps dark to light (`grey.0` darkest); `roles` maps UI roles (background, surface, text, ok, warn, fault, transfer, planned, inactive, accent) to ramp steps; `led` gives every LED colour off/on/glow |
| `font3x5.png`, `font5x7.png`, `fonts.json` | The two pixel fonts. `fonts.json` has every glyph as rows of `#`/`.` plus its place on the sheet; advance is width + 1. 5x7 for titles and readouts, 3x5 for small labels |
| `parts.png`, `parts.json` | Every standard part (ports, jacks, LED, button, knob, bay, vent, screen) at its standard size, 2 px per mm |
| `ui.png`, `ui.json` | UI pieces drawn with the same rules: `panel` (raised card), `inset` (well), `button`, `buttonPressed`, `buttonAccent`, `buttonDanger`, `screen` (readout), every LED on/off. Nine-slice: the outer `slice` px are corners and edges |

Rules (what makes something look like it belongs):

1. **Pixels stay square and sharp.** Draw at a whole-number scale with
   nearest-neighbour filtering (`FilterQuality.none` in Flutter). Pick one
   scale per screen (2x phone, 3x desktop) and keep everything on it.
2. **Only palette colours.** No gradients, no opacity blends, no blur or
   drop shadows.
3. **Light from the top left.** Raised things: top and left edge one ramp
   step lighter, bottom and right two steps darker. Recessed things: the
   reverse. Corners of a box are cut (one transparent pixel).
4. **1 px lines.** Outlines and dividers are one pixel at 1x.
5. **Text is a pixel font.** 5x7 or 3x5 from `fonts.json`, upper case.
6. **Colour means state**, as before: quiet greys for what works, `ok` /
   `warn` / `fault` only where something needs attention; LEDs use their
   `on`/`off` colours.
7. **Devices are their panels.** A device on the map or in a rack is its
   `panel.png` (FORMAT.md "Panel art"); live state is painted onto its
   parts' `px` boxes (an LED lit, a port outlined), not drawn beside it.
