# Liquid Glass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An opt-in Liquid Glass look for the bar, every dropdown and the quick-settings panel, with an opt-in live mode.

**Architecture:** MacShell's `liquidglass.frag` (MIT), changed to take a theme tint colour and an adaptive tint, draws
each glass shape. Each window has one `GlassBackdrop`. It holds a blurred picture of what is behind: the wallpaper for
the bar, a screen snapshot for dropdowns, or captured windows over the wallpaper in live mode. Every `GlassPanel` in
that window samples the shared picture at its own offset. Pure decisions (which wallpaper, light or dark, clamping) live
in a JS library with node tests. Visual behaviour is checked on the test VM with screenshots and pixel diffs.

**Tech Stack:** Quickshell 0.3.0 (QML, `ScreencopyView`, `ToplevelManager`, Hyprland module), Qt 6 `qsb`, Qt Quick
`MultiEffect`, node (JS tests), Python 3 + Pillow on the desktop (image diffs of VM screenshots).

**Spec:** `docs/superpowers/specs/2026-12-06-liquid-glass-design.md`

## Global Constraints

- Quickshell 0.3.0 and Hyprland 0.55.4 (desktop and test VM).
- Off by default: `glass` false, `glassLive` false. With `glass` false the dock looks exactly as today.
- Config keys: `glass` (bool), `glassLive` (bool), `glassTint` (0..1, default 0.10), `glassPopTint` (0..1, default
  0.42), `glassWallpaper` (path, optional). Read only through `Dock`.
- Trial looks: blur 22 px, refraction on (`liquid` 1), rim 0.45.
- Cost: with Glass on and live off, idle CPU at most 2 percentage points and memory at most 200 MB above Glass off.
  Load the wallpaper at screen size.
- UI copy: labels only (`Glass`, `Live glass`, `Bar tint`, `Dropdown tint`); no helper text (CLAUDE.md).
- MacShell code keeps its MIT header ("MIT License, Copyright (c) 2026 Rickky", `https://github.com/0-ss/MacShell`);
  every changed shader line is marked `// quickdock:`. NOTICE.md credits it.
- Test only on the test VM, never on the desktop; never restart `quickdock.service`. `vm` below means the local test-VM
  helper (`vm sync`, `vm run '<cmd>'`, `vm shot <png>`); it lives outside the repo. Start the dock on the VM with
  `vm run 'setsid quickshell -p ~/quickdock > ~/dock.log 2>&1 &'`, stop it with `ipc call dock closeAll`, wait 1.5 s,
  then kill it by PID (never `pkill -f` with a pattern that matches your own shell).
- "Log clean" means `vm run 'grep -E "ReferenceError|TypeError|Cannot|Unable|qrc|\.qml:[0-9]+" ~/dock.log | grep -v "widget failed"'`
  prints nothing.
- QML: no `//` comment in the middle of a line that has more properties after it.
- Open things with `Dock.launch`; secrets never in argv.
- Commit on a branch `liquid-glass`; never push or deploy without the user's go-ahead. No personal widget ids, hosts or
  home paths in code, docs or commit messages.

## Review Focus

1. **The wallpaper file is missing, unreadable, or session.json is half-written or not JSON.** Expect the bar to fall
   back to today's translucent fill, the last good session to stay in use, and no repeated log lines. (Tests: Task 1
   `bad JSON keeps last session`; Task 4 step "missing wallpaper".)
2. **Bar or dropdown scale other than 100%.** The glass must line up with the real wallpaper at its on-screen pixels.
   Expect a neutral glass (no tint, blur, refraction, rim) to be invisible. (Test: Task 4 step "neutral glass at scale
   0.8".)
3. **A dropdown opened, closed and reopened fast, or two opened one after another.** Expect each opening to show a fresh
   snapshot without the dropdown itself in it, and no panel stuck invisible. (Test: Task 5 step "fast reopen".)
4. **A light theme or a theme change while Glass is on.** Expect the glass to switch to light glass and the new tint
   colour without a restart. (Test: Task 1 `isDark` cases; Task 4 step "theme switch".)
5. **Dock on all screens (`monitor` "") with per-monitor wallpapers.** Expect each screen's bar to crop its own
   wallpaper. (Test: Task 1 `per-monitor wallpaper` cases.)

---

### Task 1: Glass settings and wallpaper source

**Files:**
- Create: `core/glass/glass.js` (`.pragma library`)
- Create: `tests/js/load.mjs`, `tests/js/glass.test.mjs`
- Modify: `core/Dock.qml` (new properties next to `style` / `popOpacity`; a `FileView` next to the existing two)

**Interfaces:**
- Produces, `core/glass/glass.js`:
  - `wallpaperFor(session: object|null, screen: string, override: string, home: string) -> string`: an absolute
    path, or `""` for none.
  - `isDark(r: real, g: real, b: real) -> bool`: channels 0..1; true when `0.2126r + 0.7152g + 0.0722b < 0.5`.
  - `clamp01(v: any, def: real) -> real`: `def` when `v` is not a finite number, else `v` clamped to 0..1.
- Produces, `Dock` (singleton): `readonly property bool glass`, `readonly property bool glassLive`,
  `readonly property real glassTint`, `readonly property real glassPopTint`, `property var dmsSession` (last good
  parsed session.json, or null), `function wallpaperFor(screenName: string): string`.

- [ ] **Step 1: Write `tests/js/load.mjs`**

`load(path) -> object`: reads the file, drops lines starting with `.pragma` or `.import`, runs the rest in a fresh
`node:vm` context and returns the context, so tests call the library's top-level functions.

- [ ] **Step 2: Write the failing tests in `tests/js/glass.test.mjs`** (node's `node:test` and `node:assert/strict`)

```js
const G = load("core/glass/glass.js");
const S = { wallpaperPath: "/w/main.png", wallpaperPathDark: "/w/dark.png", wallpaperPathLight: "/w/light.png",
            perModeWallpaper: false, perMonitorWallpaper: false, monitorWallpapers: {}, monitorWallpapersDark: {},
            monitorWallpaperFillModes: {} };
test("plain session", () => assert.equal(G.wallpaperFor(S, "DP-3", "", "/h"), "/w/main.png"));
test("override wins, ~ expands", () => assert.equal(G.wallpaperFor(S, "DP-3", "~/a.jpg", "/h"), "/h/a.jpg"));
test("no session", () => assert.equal(G.wallpaperFor(null, "DP-3", "", "/h"), ""));
test("per-mode uses the dark path", () =>
  assert.equal(G.wallpaperFor({ ...S, perModeWallpaper: true }, "DP-3", "", "/h"), "/w/dark.png"));
test("empty main path falls back to dark", () =>
  assert.equal(G.wallpaperFor({ ...S, wallpaperPath: "" }, "DP-3", "", "/h"), "/w/dark.png"));
test("per-monitor wallpaper", () => {
  const s = { ...S, perMonitorWallpaper: true, monitorWallpapers: { "DP-3": "/w/dp3.png" } };
  assert.equal(G.wallpaperFor(s, "DP-3", "", "/h"), "/w/dp3.png");
  assert.equal(G.wallpaperFor(s, "HDMI-A-1", "", "/h"), "/w/main.png");
});
test("per-monitor + per-mode", () => {
  const s = { ...S, perMonitorWallpaper: true, perModeWallpaper: true, monitorWallpapersDark: { "DP-3": "/w/d3.png" } };
  assert.equal(G.wallpaperFor(s, "DP-3", "", "/h"), "/w/d3.png");
});
test("non-Fill mode means none", () =>
  assert.equal(G.wallpaperFor({ ...S, monitorWallpaperFillModes: { "DP-3": "Fit" } }, "DP-3", "", "/h"), ""));
test("Fill mode is fine", () =>
  assert.equal(G.wallpaperFor({ ...S, monitorWallpaperFillModes: { "DP-3": "Fill" } }, "DP-3", "", "/h"), "/w/main.png"));
test("colour wallpaper means none", () =>
  assert.equal(G.wallpaperFor({ ...S, wallpaperPath: "#1e1e2e" }, "DP-3", "", "/h"), ""));
test("isDark", () => {
  assert.equal(G.isDark(0.07, 0.07, 0.09), true);
  assert.equal(G.isDark(0.95, 0.95, 0.97), false);
  assert.equal(G.isDark(0, 1, 0), false);
});
test("clamp01", () => {
  assert.equal(G.clamp01(undefined, 0.1), 0.1);
  assert.equal(G.clamp01("0.5", 0.1), 0.1);
  assert.equal(G.clamp01(NaN, 0.42), 0.42);
  assert.equal(G.clamp01(1.7, 0.1), 1);
  assert.equal(G.clamp01(-1, 0.1), 0);
  assert.equal(G.clamp01(0.3, 0.1), 0.3);
});
```

- [ ] **Step 3: Run them and see them fail**

Run: `node --test tests/js/glass.test.mjs`
Expected: FAIL (file `core/glass/glass.js` not found).

- [ ] **Step 4: Implement `core/glass/glass.js`**

`wallpaperFor` order: override (expand a leading `~/` with `home`) → no session → fill mode for `screen`, when present,
must be `"Fill"` → per-monitor map (`monitorWallpapersDark` when `perModeWallpaper`, else `monitorWallpapers`) →
`wallpaperPathDark` when `perModeWallpaper`, else `wallpaperPath` → the other of the two. Return a value only if it
starts with `/`.

- [ ] **Step 5: Run the tests and see them pass**

Run: `node --test tests/js/glass.test.mjs`
Expected: all tests pass.

- [ ] **Step 6: Add the `Dock` properties**

`import "glass/glass.js" as Glass`. `glassTint: Glass.clamp01(cfg.glassTint, 0.10)`, `glassPopTint:
Glass.clamp01(cfg.glassPopTint, 0.42)`, `glass: cfg.glass === true`, `glassLive: cfg.glassLive === true`. A
`FileView` on `<HOME>/.local/state/DankMaterialShell/session.json` with `watchChanges: true` that sets `dmsSession` only
when `JSON.parse` succeeds and gives an object (bad JSON keeps the last good session; it logs nothing). `wallpaperFor`
calls `Glass.wallpaperFor(dmsSession, screenName, cfg.glassWallpaper || "", HOME)`.

- [ ] **Step 7: Check the dock still loads**

Run: `vm sync`, start the dock on the VM, wait 5 s.
Expected: log clean; `vm run 'quickshell ipc -p ~/quickdock call dock closeAll'` exits 0.

- [ ] **Step 8: Commit**

```bash
git add core/glass/glass.js tests/js core/Dock.qml
git commit -m "glass: settings and wallpaper source"
```

---

### Task 2: The shader

**Files:**
- Create: `core/glass/liquidglass.frag` (from MacShell, header kept), `core/glass/liquidglass.frag.qsb`
- Create: `scripts/build-shaders.sh`
- Modify: `NOTICE.md` (bundled third-party code)

**Interfaces:**
- Produces: shader uniforms as in MacShell, plus `vec4 tintColor` (theme tint, used instead of the fixed white or
  near-black `tintC`) and `float adaptive` (0..1, extra tint where the blurred backdrop is bright; mirrored when `dark`
  is 0).

- [ ] **Step 1: Copy the shader** from the trial (`liquidglass.frag`, MacShell's file with the MIT header line after
  `#version 440`), and drop the trial's "TRIAL COPY" text.

- [ ] **Step 2: Write `scripts/build-shaders.sh`**

Compiles every `core/glass/*.frag` to `<name>.frag.qsb` with `qsb --qt6` (use `$QSB`, else
`/usr/lib64/qt6/bin/qsb`, else `qsb` on PATH); exits non-zero on the first failure.

- [ ] **Step 3: Add the two uniforms and mark the changed lines `// quickdock:`**

The tint becomes `tintColor.rgb`. The tint amount becomes `tintMix + adaptive * L` for dark glass and
`tintMix + adaptive * (1.0 - L)` for light glass, where `L` is the Rec.709 luma of the blurred sample, clamped to 1.

- [ ] **Step 4: Build and check the uniforms**

Run: `scripts/build-shaders.sh && /usr/lib64/qt6/bin/qsb --dump core/glass/liquidglass.frag.qsb | grep -E "tintColor|adaptive"`
Expected: exit 0 and both names listed.

- [ ] **Step 5: Credit MacShell in NOTICE.md**: change "One third-party script is bundled" to list the shader too
  (MacShell's Liquid Glass shader, MIT, Copyright (c) 2026 Rickky, licence header in the file).

- [ ] **Step 6: Commit**

```bash
git add core/glass/liquidglass.frag core/glass/liquidglass.frag.qsb scripts/build-shaders.sh NOTICE.md
git commit -m "glass: MacShell's liquid glass shader with theme and adaptive tint"
```

---

### Task 3: GlassBackdrop and GlassPanel

**Files:**
- Create: `core/GlassBackdrop.qml`, `core/GlassPanel.qml`; register both in `core/qmldir`
- Create: `tests/vm/glass-scene/shell.qml` (a wallpaper layer plus a test panel), `tests/vm/imgdiff.py`
- Create: `tests/vm/grid.png` (generated by `imgdiff.py --make-grid tests/vm/grid.png 3440 1440`: 40 px black and
  white checks with coloured diagonal lines, so any shift shows)

**Interfaces:**
- Consumes: the shader (Task 2), `Dock.wallpaperFor` (Task 1).
- Produces, `GlassBackdrop` (Item, invisible, one per window):
  - in: `screen: ShellScreen`, `mode: string` (`"wallpaper"` | `"snapshot"` | `"live"`), `wallpaper: string`,
    `region: rect` (screen pixels the glass in this window may cover), `blur: real` (default 22).
  - out: `readonly property bool ready` (a picture is loaded and blurred), `readonly property Item texture` (the
    blurred `ShaderEffectSource`), `readonly property point origin` (screen position of the texture's top-left),
    `readonly property real pxScale` (texture pixels per screen pixel).
  - `function capture()` (snapshot mode: new picture; `ready` goes false, then true on the new frame); `signal
    captured()`.
  - A wallpaper that fails to load (`Image.Error`) leaves `ready` false and logs one line.
- Produces, `GlassPanel` (Item, the visible glass shape): `backdrop: GlassBackdrop`, `screenX: real`, `screenY: real`
  (screen pixels of its top-left), `radius: real`, `tint: real`, `tintColor: color`, `dark: bool`, `liquid: real` (1),
  `rim: real` (0.45), `adaptive: real` (0.25), `saturation: real` (1.25), `grain: real` (0.0045). It draws nothing
  while `backdrop.ready` is false.
- Produces, `tests/vm/imgdiff.py`: `imgdiff.py A.png B.png X Y W H` prints the mean absolute difference (0..255) over
  that region and exits 1 when it is above `--max` (default 3).

- [ ] **Step 1: Write `imgdiff.py` and make the grid image**

Run: `python3 -I tests/vm/imgdiff.py --make-grid tests/vm/grid.png 3440 1440 && python3 -I tests/vm/imgdiff.py tests/vm/grid.png tests/vm/grid.png 0 0 100 100`
Expected: prints `0.00`, exit 0.

- [ ] **Step 2: Write the scene** `tests/vm/glass-scene/shell.qml`: a background layer showing `grid.png`, and an
  overlay `PanelWindow` with one `GlassBackdrop` (mode `"wallpaper"`, wallpaper = the grid) and one 600×120
  `GlassPanel` at screen (400, 300). An env var `QUICKDOCK_GLASS_NEUTRAL=1` sets tint 0, adaptive 0, liquid 0, rim 0, grain 0,
  saturation 1 and blur 0.

- [ ] **Step 3: Run the neutral test and see it fail** (no components yet)

Run: `vm sync`, copy the scene and grid to the VM, `vm run 'QUICKDOCK_GLASS_NEUTRAL=1 setsid quickshell -p ~/quickdock/tests/vm/glass-scene > ~/scene.log 2>&1 &'`,
wait 5 s, `vm shot /tmp/n.png`, then `python3 -I tests/vm/imgdiff.py /tmp/n.png tests/vm/grid.png 408 308 584 104`.
Expected: the scene fails to load (`GlassPanel is not a type`).

- [ ] **Step 4: Implement `GlassBackdrop` and `GlassPanel`**

Start from the trial's `core/GlassPanel.qml`, split in two. The backdrop crops its picture to `region` plus a 72 px
margin (blur and refraction reach) at `pxScale` = the window's device scale; the panel passes `srcOffset =
(screenX - origin.x, screenY - origin.y) * pxScale` and `srcSize` = the texture size. Wallpaper `sourceSize` = the
screen size. Live mode is a stub that behaves as `"wallpaper"` until Task 7.

- [ ] **Step 5: Run the neutral test and see it pass**

Run: as Step 3.
Expected: `imgdiff` prints at most 3.00, exit 0.

- [ ] **Step 6: Run the normal look and check it by eye**

Run: the scene without `QUICKDOCK_GLASS_NEUTRAL`, `vm shot /tmp/g.png`.
Expected: the panel shows blurred, bent checks with a rim; `~/scene.log` has no errors.

- [ ] **Step 7: Commit**

```bash
git add core/GlassBackdrop.qml core/GlassPanel.qml core/qmldir tests/vm
git commit -m "glass: shared backdrop and glass panel components"
```

---

### Task 4: Glass on the bar

**Files:**
- Modify: `shell.qml` (bar background, segment backgrounds, the bar's screen position)
- Modify: `core/Tile.qml` and `core/Theme.qml` (`tileBg`, `tileFill`, `tileFillHover` when glass is on)

**Interfaces:**
- Consumes: `Dock.glass`, `Dock.glassTint`, `Dock.wallpaperFor`, `GlassBackdrop`, `GlassPanel`, `Glass.isDark`.
- Produces, `Theme`: `readonly property bool glassOn` (`Dock.glass`), `readonly property color glassTintColor`
  (theme `bar` colour), `readonly property bool glassDark` (`Glass.isDark` of the `bar` colour). Tasks 5 and 6 use
  these.
- Produces, in each bar `PanelWindow`: `barBackdrop` (`GlassBackdrop`, mode `Dock.glassLive ? "live" : "wallpaper"`,
  wallpaper `Dock.wallpaperFor(modelData.name)`), and `readonly property bool glassReady` (`Dock.glass &&
  barBackdrop.ready`).

- [ ] **Step 1: Write the VM check script** `tests/vm/bar-shots.sh STYLE POSITION OUT.png`: writes the VM's
  `~/quickdock/config/dock.json` (write to a temp file, then `mv`) with `glass: true` and that style and position,
  starts the dock, waits 6 s, takes a shot, stops the dock.

- [ ] **Step 2: Run it and see it fail**

Run: `tests/vm/bar-shots.sh bar bottom /tmp/bar-bottom.png`
Expected: the bar shows today's solid fill (no glass yet).

- [ ] **Step 3: Implement**

The bar's screen position comes from its layer margins (sections: left `Dock.sideMargin` unless `fullWidth`; centred
otherwise; top or bottom `Dock.edgeMargin`), mapped through `uiScale`. While `glassReady`: the "bar" style background,
each "segments" background and each "pills" tile pill become a `GlassPanel` sampling `barBackdrop` with tint
`Dock.glassTint`, `Theme.glassTintColor` and `Theme.glassDark`; their solid fill and border go away. Not `glassReady`:
exactly today's drawing. While `Theme.glassOn`, tiles use lighter fills (start from `rgba(255,255,255,0.06)` and hover
`0.12` on dark glass; set the final values by eye). Changing `glass` must not rebuild the bar.

- [ ] **Step 4: Run all six shots and check them**

Run: `tests/vm/bar-shots.sh` for each of `bar`, `segments`, `pills` × `top`, `bottom`.
Expected: glass in all six, text readable; log clean in each run. Repeat `bar bottom` with a bright, a dark and a busy
wallpaper (set through the VM's session.json): text readable on all three.

- [ ] **Step 4b: Wallpaper change without restart**

Run: with the dock running, point session.json `wallpaperPath` at another existing image (write and `mv`), wait 3 s,
shot.
Expected: the bar's glass shows the new wallpaper; same dock PID.

- [ ] **Step 5: Neutral glass at scale 0.8** (Review Focus 2)

Run: the bar shot with `scale: 0.8`, `QUICKDOCK_GLASS_NEUTRAL=1`, the grid as `glassWallpaper` and on the wallpaper layer; then
`imgdiff.py` over the bar's inner rectangle (from `hyprctl layers -j`, inset 6 px) against `grid.png`.
Expected: at most 3.00.

- [ ] **Step 6: No rebuild on toggle**

Run: start with `glass: false`, note the bar's layer `address` from `vm run 'hyprctl layers -j'`, write `glass: true`,
wait 2 s, read it again.
Expected: same address; the bar now shows glass.

- [ ] **Step 7: Missing wallpaper** (Review Focus 1)

Run: point the VM's session.json `wallpaperPath` at a file that does not exist (write and `mv`), wait 3 s, shot; then
write half a JSON file to it, wait 3 s.
Expected: the bar shows today's translucent fill after the first change; the half-written file changes nothing; the log
has at most one wallpaper line in total.

- [ ] **Step 8: Theme switch** (Review Focus 4)

Run: with glass on, save a user theme whose `bar` colour is `#f2f2f5` and select it (`customThemes` and `theme:
"user:<id>"` in dock.json), wait 2 s, shot.
Expected: light glass (bright tint, dark text) without a restart; log clean.

- [ ] **Step 9: Glass off looks as before**

Run: shots of the three styles with `glass: false`, compared with `imgdiff.py` against shots taken from the
`settings-window` branch tip (take those first, same config).
Expected: at most 1.00 over the bar region (the clock may differ; cover it by using a config without the clock).

- [ ] **Step 10: Commit**

```bash
git add shell.qml core/Theme.qml core/Tile.qml tests/vm/bar-shots.sh
git commit -m "glass: liquid glass bar in all three styles"
```

---

### Task 5: Glass on dropdowns and the quick-settings panel

**Files:**
- Modify: `core/Popover.qml`, `core/QsStyle.qml`, `widgets/quicksettings/Widget.qml` (its own panel Rectangle)

**Interfaces:**
- Consumes: `Theme.glassOn`, `Theme.glassTintColor`, `Theme.glassDark`, `Dock.glassPopTint`, `GlassBackdrop`
  (mode `"snapshot"`), `GlassPanel`.
- Produces, `Popover`: `readonly property bool glassOn` (`Theme.glassOn`), and the body's glass surface. A `bare`
  popover gets the glass surface too when glass is on (radius `Theme.square ? 12 : QsStyle.panelRadius`), so the
  quick-settings panel drops its own Rectangle while `Theme.glassOn`. Other widgets need no change.
- Produces, `QsStyle`: lighter `card`, `iconBg` and `trackFill` while `Theme.glassOn` (set by eye).

- [ ] **Step 1: Write `tests/vm/drop-shot.sh WIDGET OUT.png`**: starts the dock with glass on, runs `vm run
  'quickshell ipc -p ~/quickdock call dock toggle WIDGET'`, waits 1 s, shot, then `closeAll` and stop.

- [ ] **Step 2: Run it and see it fail**

Run: `tests/vm/drop-shot.sh clock /tmp/d-clock.png`
Expected: the dropdown shows today's fill.

- [ ] **Step 3: Implement**

On `open` with glass on: set the backdrop's `region` to the panel's screen rectangle (mapped from the anchor, as in the
trial's `placeGlass()`), call `capture()`, keep the body at opacity 0 until `captured()`, then run today's open
animation. A 150 ms `Timer` started with the capture opens it with today's plain fill if no frame came. Every opening
takes a new snapshot; a reopen before the old one closed cancels the old wait.

- [ ] **Step 4: Run three dropdowns and check them**

Run: `drop-shot.sh` for `clock`, `apps`, `quicksettings`.
Expected: glass in all three, text readable on the default wallpaper and on a bright one; log clean.

- [ ] **Step 5: The dropdown is not in its own snapshot**

Run: with `QUICKDOCK_GLASS_NEUTRAL=1` and the grid wallpaper, open `clock`, shot; `imgdiff.py` over a 40×40 square inside the
panel that has no content, against `grid.png`.
Expected: at most 3.00.

- [ ] **Step 6: Fast reopen** (Review Focus 3)

Run: `toggle clock` three times 100 ms apart (`vm run 'for i in 1 2 3; do quickshell ipc -p ~/quickdock call dock toggle clock; sleep 0.1; done'`),
wait 1 s, shot; then `toggle clock`, `toggle apps` back to back, wait 1 s, shot.
Expected: one open dropdown each time with glass, never an invisible panel; log clean.

- [ ] **Step 7: Commit**

```bash
git add core/Popover.qml core/QsStyle.qml widgets/quicksettings/Widget.qml tests/vm/drop-shot.sh
git commit -m "glass: dropdowns and quick settings on a screen snapshot"
```

---

### Task 6: Settings rows

**Files:**
- Modify: `core/PageGeneral.qml` (the "Bar" card, below "Style"; the opacity rows)

**Interfaces:**
- Consumes: `Dock.glass`, `Dock.glassLive`, `Dock.glassTint`, `Dock.glassPopTint`, `Dock.save`.
- Produces: rows `Glass` (Toggle, saves `glass`), `Live glass` (Toggle, `visible: Dock.glass`, saves `glassLive`).
  While `Dock.glass`, the "Bar opacity" row is labelled `Bar tint` and steps `glassTint` (0..1, step 0.05), and
  "Dropdown opacity" is labelled `Dropdown tint` and steps `glassPopTint` (0..1, step 0.05). The opacity keys are not
  written while Glass is on.

- [ ] **Step 1: Shot the page and see it fail**

Run: on the VM, `vm run 'cd ~/quickdock && setsid scripts/open-builder.sh general > ~/b.log 2>&1 &'`, wait 4 s, shot.
Expected: no Glass row.

- [ ] **Step 2: Implement the rows**

- [ ] **Step 3: Check both states**

Run: the same shot with `glass: false`, then with `glass: true` in the VM's dock.json.
Expected: off: `Glass` row only, opacity labels unchanged. On: `Live glass` row appears, labels read `Bar tint` and
`Dropdown tint` with values 10% and 42%. `~/b.log` clean.

- [ ] **Step 4: Tint steps write the tint keys**

Run: on the VM install and start ydotool (`sudo dnf install -y ydotool`, `sudo systemctl start ydotool`), find the
Bar tint plus button in the Step 3 shot, `hyprctl dispatch movecursor X Y`, `ydotool click 0xC0`; read the VM's
dock.json.
Expected: `glassTint` is 0.15; `opacity` is unchanged.

- [ ] **Step 5: Commit**

```bash
git add core/PageGeneral.qml
git commit -m "settings: Glass and Live glass toggles, tint rows"
```

---

### Task 7: Live glass

**Files:**
- Create: `core/glass/SafeCapture.qml`, `core/glass/GlassCapture.qml`, `core/glass/CaptureGate.js` (ported from
  MacShell, MIT header in each, `MACSHELL_*` env names renamed `QUICKDOCK_*`)
- Modify: `core/GlassBackdrop.qml` (mode `"live"`)
- Create: `tests/vm/stress.sh`

**Interfaces:**
- Consumes: `SafeCapture` / `GlassCapture` as MacShell defines them (`want`, `wantLive`, `graceMs`, `armed`,
  `hasContent`, `snap()`, `heal()`); `ToplevelManager.toplevels`; Hyprland toplevel geometry.
- Produces: `GlassBackdrop` mode `"live"`: the wallpaper, with a `GlassCapture` per toplevel that is on the backdrop's
  screen and active workspace and overlaps `region`, placed at the window's screen geometry, refreshed at about 30 fps.
  `readonly property bool active`: false while nothing using this backdrop is visible; no capture runs then. Dropdown
  backdrops in live mode capture only while the dropdown is open. `readonly property int captureCount`; with
  `QUICKDOCK_GLASS_DEBUG=1` the backdrop logs `glass captures: <name> <n>` whenever it changes.

- [ ] **Step 1: Write `tests/vm/stress.sh`**: with `glass` and `glassLive` on and the clock dropdown open, opens 20
  `foot` windows as fast as it can, closes them all, repeats 3 times; prints the dock's PID before and after and
  whether Hyprland still answers `hyprctl version`. (Install `foot` on the VM first with `sudo dnf install -y foot`; it
  must not upgrade Hyprland or Quickshell.)

- [ ] **Step 2: Shot a window under the bar and see it fail**

Run: `reserveSpace: false`, `glassLive: true`, a `foot` window moved under the bar, shot.
Expected: the bar's glass shows only the wallpaper.

- [ ] **Step 3: Port the three MacShell files and implement live mode**

- [ ] **Step 4: Run the shot again**

Expected: the window shows through the bar's glass; log clean.

- [ ] **Step 5: Run the stress test**

Run: `tests/vm/stress.sh`
Expected: the same dock PID before and after, Hyprland answers, no `invalid object` in the log.

- [ ] **Step 6: Idle check**

Run: start the dock with `QUICKDOCK_GLASS_DEBUG=1`; open and close the clock dropdown; move every window away from
the bar; wait 3 s; read the log.
Expected: the dropdown's last line says 0 captures after it closed, and the bar's last line says 0 with no window
under it.

- [ ] **Step 7: Commit**

```bash
git add core/glass/SafeCapture.qml core/glass/GlassCapture.qml core/glass/CaptureGate.js core/GlassBackdrop.qml tests/vm/stress.sh
git commit -m "glass: opt-in live glass with MacShell's capture guards"
```

---

### Task 8: Docs and cost

**Files:**
- Modify: `README.md` (feature list and config table: `glass`, `glassLive`, `glassTint`, `glassPopTint`,
  `glassWallpaper`; credit MacShell), `docs/WRITING_WIDGETS.md` (a `Popover` gets glass by itself; a widget that draws
  its own panel with `bare: true` should use `GlassPanel` while `Theme.glassOn`), `CLAUDE.md` (one line:
  glass lives in `core/GlassBackdrop.qml` / `core/GlassPanel.qml`; rebuild shaders with `scripts/build-shaders.sh`)

- [ ] **Step 1: Write the docs.** Check the prose against the Orwell rules and the UI copy rule.

- [ ] **Step 2: Grep for personal data**

Run: `for id in $(ls ~/.config/quickdock/widgets 2>/dev/null); do git diff settings-window -- . | grep -n "$id"; done; git diff settings-window -- . | grep -nE "/home/|192\.168"`
Expected: no output.

- [ ] **Step 3: Measure cost on the desktop, only after the user says yes**

Run a second dock from a copy of this branch (as in the trial: own config with `position: bottom`, `reserveSpace:
false`, the Proton Pass focus hook turned off), first with `glass: false`, then `true`, then `glassLive: true`. For each,
read CPU over 10 s with `top -b -n 10 -d 1 -p <pid>` and RSS. Close its dropdowns, then stop it by PID.
Expected: Glass on vs off within +2 points CPU and +200 MB. Put the live numbers in the README.

- [ ] **Step 4: Commit**

```bash
git add README.md docs/WRITING_WIDGETS.md CLAUDE.md
git commit -m "docs: liquid glass option"
```
