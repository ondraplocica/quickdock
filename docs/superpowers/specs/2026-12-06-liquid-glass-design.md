# Liquid Glass style: design

## Why

The user wants themes to go beyond colour and give users more choice of look. They like Apple's Liquid Glass. Earlier
attempts (a translucent fill with Hyprland's blur behind it, plus a highlight) looked flat. A throwaway trial
(2026-12-06) used MacShell's glass shader in quickdock. On the test VM the bar and a dropdown bent the wallpaper behind
them. The user then ran it on their own desktop and said "I like it".

## Goals

- A **Glass** option that gives the bar, every dropdown and the quick-settings panel a Liquid Glass surface: the
  background behind it is blurred, bent at the edges (refraction with slight colour split), tinted and lit by a rim.
- It works with every bar style (Bar, Segments, Pills), both positions, square corners, every bar and dropdown scale,
  and light and dark themes.
- Text stays readable on any wallpaper.
- Off by default. Turning it off gives back today's look exactly.

## Non-goals

- Glass in the settings window.
- Shapes that move like liquid on hover or press, or tiles that merge into each other.
- Getting the wallpaper from anything other than the sources listed below.

## Anti-goals (fail even if it works)

- Crashing the dock or Hyprland. On Hyprland 0.55, a dock crash with a dropdown open can take Hyprland down with it.
- Text you can't read over a bright or busy wallpaper.
- A dock that uses clearly more CPU or GPU while idle.
- Personal widgets, hosts or paths in the repo (see CLAUDE.md).

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| A (picked) | MacShell's `liquidglass.frag` (MIT), driven from QML; the shader samples a picture of what is behind the glass | Real refraction and rim; proven in the trial. Needs a picture of the backdrop, which we must supply. |
| B | Today's translucent fill with Hyprland's blur behind it, plus gradients and highlights | Cheap, and the compositor knows what is behind. But it can't bend light, and the user has called it "fairly lame". |
| C | Port Kyant0's AndroidLiquidGlass (Apache-2.0, AGSL) to GLSL | The user's Android app uses it and it looks good, but it is a port from another shader language, with no gain over A. |

The user picked A. The backdrop works as decided below: a still picture by default, and live window capture only if the
user opts in.

## What the user decided

1. **MacShell's shader**, kept as it is apart from the adaptive tint ("Readable text") and the tint colour (point 4).
   The MIT notice stays in the file header, and the README credits MacShell (`0-ss/MacShell`, Copyright (c) 2026 Rickky).
2. **Backdrop, by default:**
   - **Bar:** the wallpaper image, cropped to the part of the screen behind the bar.
   - **Dropdowns and the quick-settings panel:** one screen snapshot, taken each time one opens. The glass doesn't
     follow windows that move while it is open.
3. **Live backdrop, opt-in:** the glass follows the windows behind it as they change.
4. **Theme-coloured glass:** the glass carries a light wash of the theme's `bar` colour, so each theme still looks
   different. MacShell's shader tints with fixed white or near-black (`tintC`); replace that with a tint-colour
   uniform fed from `Theme`. Mark the changed lines.
5. **Looks as in the trial:** blur about 22 px, refraction on, rim about 0.45. Dropdowns need a stronger tint than the
   bar (0.42 against 0.10 in the trial) to keep text readable.

## Design

### Settings and config

- `dock.json`: `glass` (bool, default false), `glassLive` (bool, default false), `glassTint` (0..1, default 0.10),
  `glassPopTint` (0..1, default 0.42) and `glassEdge` (0..1, default 0.4). Read them through `Dock`.
- Settings → Theme gets a "Glass" card: a `Glass` toggle, then, shown only while Glass is on, `Live glass`, `Edges`,
  `Bar tint` and `Dropdown tint`. (Changed on 2026-12-07: the rows first sat in General's "Bar" card, but Glass is a
  theme choice and the user looked for it on the Theme page. Per CLAUDE.md, no helper text.)
- While Glass is on, General hides "Bar opacity" and "Dropdown opacity", since the tints replace them. The opacity keys
  stay untouched, so turning Glass off gives back the old look. (Our call.)
- Changing `glass` must not rebuild the bar, unless the build needs a rebuild; if it does, save through
  `Dock.saveSafely(...)`.

### Wallpaper source

- Read DankMaterialShell's `~/.local/state/DankMaterialShell/session.json`, key `wallpaperPath` (if empty, the dark
  path from `perModeWallpaper`). Watch the file, and pick up wallpaper changes without a restart. If the file has a
  per-monitor wallpaper for the dock's screen, use that. (Our call.)
- Support DMS's "Fill" mode only (crop to cover, `PreserveAspectCrop`). If session.json gives the dock's screen another
  fill mode, treat it as "no wallpaper found". Don't read DMS's settings.json. (Our call.)
- Also accept `glassWallpaper` in `dock.json`, a path that overrides the above.
- With no wallpaper found, the bar uses today's translucent fill (Hyprland's blur behind it). Glass then still applies
  to dropdowns, which use snapshots.

### Components

- `core/GlassPanel.qml`: one glass surface. Inputs: its place on the screen, its size, corner radius, tint, dark/light,
  and a backdrop source. The trial's `GlassPanel` is a starting point, not finished code.
- **One blurred backdrop per window, shared.** Blur is the costly step. In Segments and Pills there are many glass
  shapes per bar; all of them sample the same blurred texture with their own offset (the shader's `srcOffset` and
  `srcSize` already allow this). The same goes for a dropdown and any glass inside it.
- `core/glass/liquidglass.frag` plus its compiled `.qsb`, built with
  `/usr/lib64/qt6/bin/qsb --qt6`. Commit both files. Add the build command to a comment, or to a script in `scripts/`.

### Where glass replaces today's fill

- **Bar style:** the shared bar background (`shell.qml`).
- **Segments style:** each segment background.
- **Pills style:** each tile's pill (`Theme.tileBg` today).
- **Dropdowns:** `core/Popover.qml`'s body.
- **Quick-settings panel:** it draws its own panel (`bare: true`, `widgets/quicksettings/Widget.qml`). With Glass on it
  must get the same glass surface as other dropdowns. Either it stops drawing its own Rectangle and uses Popover's
  surface, or it uses `GlassPanel` itself. Leave the choice to the builder; widgets must keep working without changes.
- **Inner fills on glass:** tiles, cards and icon discs get lighter, more transparent fills, so the glass shows through.
  Today's dark fills (`rgba(0,0,0,0.30)`, the `QsStyle` card colours) look heavy on glass. Set the exact values by eye
  on the VM.

### Readable text

- The tint should adapt: darker where the blurred backdrop is bright, lighter where it is dark (light themes:
  mirrored). Do this in the shader from the brightness of the blurred sample, so each pixel gets its own amount. This
  is a change to MacShell's shader; mark the changed lines in the file.
- The tint settings set the base amount; the adaptive part adds to it.
- Light or dark glass follows the theme's brightness (work it out from the `bar` colour; no preset is light today, but
  user themes can be).

### Snapshot timing (dropdowns)

- The snapshot must not contain the dropdown itself. Take the snapshot, and show the panel only once the snapshot has a
  frame (`hasContent` or the next frame after `captureFrame()`). If no frame arrives within about 150 ms, show the
  panel with the plain fill rather than wait longer.
- The bar's own glass appearing in a dropdown's snapshot is fine.

### Live glass (opt-in)

- Applies to the bar and to dropdowns.

- Capture the windows behind the glass (Hyprland toplevels, through Quickshell's toplevel capture) and draw them over
  the wallpaper, as MacShell does. Don't capture the whole screen live: the glass would then see itself, and that
  feedback would fill the picture.
- Port MacShell's `SafeCapture.qml`, `GlassCapture.qml` and `CaptureGate.js` (MIT, credit in each file header). They
  guard against "wl_display#1: error 0: invalid object", which MacShell's README reports when windows open and close
  fast while live capture runs. That would crash the dock; on Hyprland 0.55 it could crash Hyprland too.
- Capture only the windows that overlap the glass, on the dock's workspace, and stop all capture while no glass is
  visible (dropdowns closed and the bar hidden or off-screen).
- Limit the frame rate (MacShell uses about 30 fps); the builder picks the exact number.

### Cost

- Trial on the user's desktop (RTX 2070, bar style, snapshot mode): idle CPU about the same as the solid dock (about 10%
  each), memory 380 MB against 240 MB. Most of the extra memory is the wallpaper texture.
- Budget: with Glass on and live glass off, idle CPU at most 2 percentage points above Glass off, and memory at most
  200 MB above it. Load the wallpaper at screen size, not at full size.
- Live glass will cost more. Measure it and state the numbers when it ships; it stays opt-in.

## Constraints

- Quickshell 0.3.0 and Hyprland 0.55.4, the versions on the user's desktop and the test VM.
- Open things with `Dock.launch`; never restart the live dock while testing (CLAUDE.md).
- Test on the test VM, never on the user's desktop. The VM draws in software, so it
  shows whether things work, not what they cost. Measure cost on the desktop only with the user's go-ahead, as a
  separate instance (as in the trial), never by restarting `quickdock.service`.
- No helper text or secondary labels in the UI (CLAUDE.md).
- QML: no `//` comment in the middle of a line that has more properties after it.

## Left to the builder

- The file layout beyond `GlassPanel.qml` and `core/glass/`.
- Exact tint, rim, blur and fill values, set by eye on the VM against bright, dark and busy wallpapers.
- How the quick-settings panel gets its glass (see above).
- How to find the dock's screen position for the backdrop crop (the trial worked it out from the layer margins).
- The live-glass frame rate and the details of the guard port.

## Done means

- Glass off: no visible change from today.
- Glass on: the bar in each of the three styles, at top and bottom, and three kinds of dropdown (an ordinary widget, the
  apps list, quick settings) show glass on the VM, in screenshots against a bright, a dark and a busy wallpaper, with
  readable text.
- Wallpaper change: the bar follows it without a restart.
- Live glass on: opening and closing 20 terminals fast on the VM, with a dropdown open, doesn't crash the dock.
- The cost budget holds on the desktop (measured with the user's go-ahead).
- README and `docs/` mention the option, and MacShell is credited.
