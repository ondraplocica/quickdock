# quickdock

A modular, animated dock / top bar for **Hyprland**, built on [Quickshell](https://quickshell.org). Live widget tiles,
spring motion, Material You colours and a translucent "blur behind" look.

<p align="center"><img src="docs/images/bar.png" alt="quickdock bar" width="860"></p>

<p align="center">
  <img src="docs/images/weather.png" alt="weather dropdown" width="420">
  <img src="docs/images/notifications.png" alt="notification bell with This PC / Phone tabs" width="420">
</p>

* 37 ready-made widgets: workspaces, app launcher, clock + calendar, weather, now playing, system stats, tray,
  network speed, clipboard history, notes, notification bell with separate This PC / Phone tabs, a quick-settings
  panel with sliders and toggles, and more.
* One settings window for everything: layout, the bar and quick-settings builders, themes, every widget's settings,
  and accounts / credentials. Or edit one JSON file.
* An optional Liquid Glass look: the bar and dropdowns bend and blur what is behind them (Settings → Theme → Glass).
* Writing your own widget is two files: see [docs/WRITING_WIDGETS.md](docs/WRITING_WIDGETS.md).

> **Status:** This is a personal project made public as I had trouble finding what suited me. Bug reports welcome! :)

## Requirements

| | |
|---|---|
| Required | [Quickshell](https://quickshell.org) 0.3+, **Hyprland**, `python3` |
| Icons | the *Material Symbols Rounded* font (your distro's `material-symbols` package; also bundled with DankMaterialShell) |
| Colours | Optional. If [DankMaterialShell](https://danklinux.com) is installed its generated Material 3 palette is used live; otherwise a built-in lavender palette |
| Optional tools | `cliphist` + `wl-clipboard` (clipboard), `playerctl`/MPRIS (now playing), `grim` + `slurp` (screenshots), `upower`, `tailscale`, `kdeconnect-cli`, `solaar`, `nvidia-smi`, `gh`, `hyprsunset` (Night tile), `jq`. Each only affects its own widget. |
| Focus / notification tiles | The *Focus (Do Not Disturb)* tile and the notification centre button talk to DankMaterialShell (`dms ipc`). With another notification daemon those two tiles do nothing; everything else works. |

## Install

```bash
git clone https://github.com/ondraplocica/quickdock ~/quickdock
cd ~/quickdock
scripts/install.sh --start        # checks dependencies, installs a systemd user service, starts the dock
```

`scripts/install.sh --help` lists the options (`--enable` to start at login, `--uninstall`, `--dry-run`). It never edits
your Hyprland config; add the blur rules below yourself.

Prefer no service? Run it directly: `quickshell -p ~/quickdock`.

### Blur behind (Hyprland)

Add to `hyprland.conf` (this is the Hyprland 0.55 `layerrule` syntax; older versions spell it differently, check the
Hyprland wiki for yours), then reload:

```ini
layerrule = blur on, match:namespace ^quickdock$
layerrule = ignore_alpha 0.1, match:namespace ^quickdock$
layerrule = blur_popups on, match:namespace ^quickdock$
```

Then lower **Dropdown opacity** in Settings → General (the gear on the quick-settings panel). Blur only shows where the
surface is translucent; the floor is 30%.

## Configure

Open **Settings** with the gear on the quick-settings panel, or:

```bash
quickshell ipc -p ~/quickdock call dock config            # or: config theme / config weather (a widget's settings)
scripts/open-builder.sh [page]                           # standalone window, works even if the dock is not running
```

| page | |
|---|---|
| General | monitor, position, width, layout, style, corners, scales, opacities, margins |
| Bar | drag widgets between the left / centre / right zones (a draft: Apply updates the bar) |
| Quick settings | modules and tiles of the quick-settings panel, any widget that is not on the bar, your own shortcut tiles (draft + Apply) |
| Theme | Material You (live from DankMaterialShell), presets (Catppuccin, Nord, Gruvbox, Tokyo Night, Dracula, Rosé Pine, Terminal, …), your own themes with a colour editor, import / export as JSON, accent override |
| Extensions | every widget, built-in or yours: its settings, add / remove from the bar, extra copies (`folder:work`), *Customise* (an editable copy in `~/.config/quickdock/widgets`), *New extension*, open its files |
| Accounts | Google (OAuth client + sign-in), Home Assistant (URL + token, test), GitHub (`gh` login status), and **your own credentials** for your own widgets |

Credentials are stored in `~/.config/quickdock` with mode 0600 and are passed to the helper on stdin, never on a
command line. See [docs/WRITING_WIDGETS.md](docs/WRITING_WIDGETS.md#credentials) for reading one from a widget.

`config/dock.json` is **yours**: it is created the first time you change a setting and is git-ignored, so
`git pull` never overwrites it. Until then the shipped `config/dock.default.json` is used. Edits to the file apply
live. The most useful keys:

| key | values | |
|---|---|---|
| `position` | `"bottom"` / `"top"` | dropdowns open away from the dock |
| `monitor` | e.g. `"DP-1"` | show the dock on this output only (omit to show it on every monitor) |
| `scale` | `0.5` to `1.6` | default bar scale |
| `dropdownScale` | `0.5` to `1.8` | default dropdown scale |
| `screens` | `{ "<output>": { "scale", "dropdownScale" } }` | per-screen bar and dropdown scale overrides (e.g. `"eDP-1"`, `"DP-1"`) |
| `opacity` | `0.1` to `1` | bar fill opacity |
| `panelOpacity` | `0.3` to `1` | dropdown / quick-settings opacity (lower = more blur behind) |
| `glass` | `true` / `false` | Liquid Glass look for the bar, dropdowns and quick settings (off by default) |
| `glassTint`, `glassPopTint` | `0` to `1` | glass tint on the bar (default `0.1`) and on dropdowns (default `0.42`) |
| `glassEdge` | `0` to `1` | brightness of the glass edges (default `0.4`) |
| `glassLive` | `true` / `false` | the glass follows the windows behind it, not just the wallpaper (off by default; needs Hyprland's window close animations) |
| `glassWallpaper` | path | the picture the bar's glass bends; by default DankMaterialShell's wallpaper |
| `theme` | `"auto"`, a preset id, `"user:<id>"` | colours; `"auto"` = DankMaterialShell's palette (Lavender without DMS) |
| `customThemes` | object | your themes: `{ "<id>": { "name", "tint", "colors": { "primary": "#…", … }, "font", "square" } }` (made in Settings → Theme); `font` is a family or a list to try in order, `square: true` gives square corners |
| `accent` | colour or `""` | overrides the theme's primary colour (`""` follows the theme) |
| `style` | `"bar"` / `"segments"` / `"pills"` | one shared background / one per segment / one per widget |
| `layout` | `"compact"` / `"sections"` | one centred dock, or a full-width bar with left / centre / right zones |
| `fullWidth`, `margin`, `sideMargin`, `spacing`, `squareCorners`, `reserveSpace` | | geometry; `margin` is the gap to the top or bottom edge, `sideMargin` the gap to the sides (left / centre / right layout, not full width); `reserveSpace` makes windows stop at the dock, `appGap` adds space between the dock and those windows |
| `widgets` | list of ids | order of widgets; `"|"` starts a new segment, `"@left"` / `"@center"` / `"@right"` start a zone |
| `widgetConfig` | object | per-widget settings, keyed by widget id (`"folder:work"` for a second copy) |

Most changes apply live. Adding a new or customised extension needs a restart (below).

### Restarting

Hot reload is off on purpose: on Hyprland 0.55 a reload while a dropdown is open can crash the compositor. Close the
dropdowns, then `systemctl --user restart quickdock`, or use *Restart dock* at the bottom of the settings sidebar. The
button appears when the dock runs as that service, and it closes the dropdowns first.

## Widgets

| id | What | Needs |
|---|---|---|
| `workspaces` | Hyprland workspaces 1-10, click or scroll to switch | |
| `apps` | Pinned launchers + running apps, magnify on hover, right-click menu | |
| `focusedwindow` | Icon, title and app of the active window | |
| `clock` | Date + time; dropdown is a month calendar with agenda and world clocks | calendar: your secret iCal address (see `widgets/clock/cal.py`) |
| `weather` | Open-Meteo tile; hourly strip and 5-day range | `widgetConfig.weather = {city, lat, lon}` (defaults to London) |
| `nowplaying` | MPRIS art, equalizer, progress | |
| `nextevent` | Next calendar event with a countdown | calendar as for `clock` |
| `sysstats` | CPU/RAM with sparkline; click for memory by app, Close and Lower | |
| `battery` | Laptop battery level; time left, power draw, health and power mode in the dropdown. Takes no space without a battery | `upower`; power modes: `tuned-ppd` or `power-profiles-daemon` |
| `gpu` | NVIDIA temperature + utilisation | `nvidia-smi` |
| `network` | Live up/down speed + 60 s graph, interface, IP | |
| `tray` | StatusNotifier tray icons | |
| `notifications` | Bell with **This PC / Phone** tabs, unread badge, repeats from KDE Connect collapsed | KDE Connect for the Phone tab |
| `dnd` | Do Not Disturb toggle | DankMaterialShell |
| `clipboard` | Clipboard history, search, click to copy | `cliphist`, `wl-clipboard` |
| `notes` | Markdown notes in a folder: search, checkboxes, pop-out window, Anytype; your terminal commands and keyboard shortcuts | `kf6-syntax-highlighting` (optional) |
| `recentfiles` | Last 10 files | |
| `screenshot` | Region / window / screen menu + last-shot preview | `grim`, `slurp`, `wl-copy` |
| `tasks` | Google Tasks checklist | one-time OAuth: `widgets/tasks/README.md` |
| `focustimer` | Pomodoro ring + presets | |
| `folder` | A stack of pinned apps / files / folders (`folder:work` for more) | |
| `github` | Contribution heatmap, open PRs, review requests | `gh` logged in |
| `kdeconnect` | Phone battery, ring, ping, send clipboard | `kdeconnect-cli`; `widgetConfig.kdeconnect.device` |
| `peripherals` | Batteries of Logitech, Bluetooth and other upower devices as rings (also a "Wired" row for a USB Keychron) | `upower`; Solaar's udev rules for Logitech |
| `tailscale` | Tailnet status and peers | `tailscale` |
| `syncthing` | Syncthing folders and devices | Syncthing running |
| `terminal` | A command line in a dropdown: output underneath, history, Stop; the Terminal button opens the command in a real terminal (`quickshell ipc call dock toggle terminal` for a key) | `python3`, `bash` |
| `privacy` | Mic / camera / screen-share indicator | |
| `quickconvert` | Currency and unit converter | |
| `quicksettings` | Control-Center style panel: Network, Wi-Fi and Bluetooth (with lists to connect from), toggles, shortcuts, Battery and power mode, Display / Sound / Microphone sliders, media player, settings page | |
| `qtile` | A single quick toggle on the dock: `qtile:night`, `qtile:dark`, `qtile:vpn`, `qtile:awake` | `hyprsunset` for night |
| `usage` | Claude, Codex and Antigravity limits in one tile (a ring each) with a tab for each in the dropdown; Settings chooses which ones to show and how the tile looks | same as `claude`, `codex` and `antigravity` below; `widgetConfig.usage` = `{claude, codex, antigravity, tile}` |
| `claude` | Claude usage: 5-hour / 7-day limit ring, cost and token bars | Claude Code logged in (`~/.claude/.credentials.json`); uses `get-claude-usage` from the claudeCodeUsage plugin (MIT, see NOTICE.md) |
| `antigravity` | Antigravity 5-hour and weekly quota per model group | an Antigravity / `agy` process running (reads its local server; shows the last reading otherwise) |
| `home` | Home Assistant: temperatures as pills, pinned entities as tiles in sections you name; the pencil arranges them | `~/.config/quickdock/ha.json` = `{"url": "...", "token": "..."}`, layout in `widgetConfig.home` |
| `protonpass` | Show / hide the Proton Pass desktop app as a dropdown | flatpak `me.proton.Pass` + Hyprland window rules, see below |
| `recorder` | Screen recorder: whole screen, a region or the active window; red dot and timer while recording, recent recordings in the dropdown (`quickshell ipc call dock toggle recorder` starts/stops, handy for a keybind) | `wf-recorder` (or `wl-screenrec`), `slurp` for regions; `widgetConfig.recorder` = `{dir, defaultMode, audio}` |
| `repos` | Git overview: how many repositories have uncommitted changes or unpushed / unpulled commits; the dropdown lists them (click opens the folder). Read-only, "Fetch all" is the only network access | `git`; `widgetConfig.repos` = `{roots, repos, exclude, worktrees, open}`, scans `~` one level deep by default |
| `wallpaper` | Thumbnail grid of your wallpaper folder; click to set, Random | one of `dms`, `awww`, `swww`, `hyprpaper` (autodetected) or `widgetConfig.wallpaper.command` with `{file}`; folders in `widgetConfig.wallpaper.dirs` |
| `codex` | OpenAI Codex CLI limits: ring + percentage of the fullest window (weekly and/or 5-hour), the dropdown shows each window, its reset time, plan and credits | the `codex` CLI used at least once; reads the rate limits it logs in `~/.codex/sessions` (no network, no login token), updates while Codex runs |
| `example` | Template widget to copy | |

### Proton Pass dropdown

The `protonpass` tile (also a quick-settings tile) parks the flatpak app on a hidden workspace and brings it back next to
the dock; `scripts/place-window.sh` positions it. Add these window rules to `hyprland.conf` so it floats at a fixed size
(Hyprland 0.55 syntax; the app's minimum width is 881):

```ini
windowrule = float 1, match:class ^(me\.proton\.Pass)$
windowrule = size 881 760, match:class ^(me\.proton\.Pass)$
```

The tile starts the app with `scripts/protonpass-run`. Hyprland hides the clipboard protocols Proton Pass copies with
from flatpak apps, so started plainly with `flatpak run` its copy buttons do nothing; the script gives it the
compositor's own Wayland socket instead (the access a natively installed app has). Start it the same way anywhere else, for example parked so the first click is
instant: `exec-once = [workspace special:protonpass silent] ~/quickdock/scripts/protonpass-run`.

## Writing a widget

Two files, no registry. See **[docs/WRITING_WIDGETS.md](docs/WRITING_WIDGETS.md)** and copy `widgets/example`.
Keep private widgets out of the repo with `scripts/new-widget.sh <id>`: they live in `~/.config/quickdock/widgets/` and survive `git pull`.

## Layout of the repo

| Path | Purpose |
|---|---|
| `shell.qml` | Layer-shell window, loads the widgets listed in the config |
| `config/dock.default.json` | shipped defaults; your settings go in `config/dock.json` (git-ignored) |
| `core/` | `Theme` (tokens), `Themes` (palettes), `Dock` (live config), `Tile`, `Popover`, `Quick` (quick tiles), `QsStyle` (Material surface), `Settings` + `Page*` (the settings window), controls |
| `widgets/<id>/` | one folder per widget: `manifest.json` + `Widget.qml` |
| `scripts/` | installer, widget scaffolder, settings launcher, `accounts.py` (credentials), `extensions.py` (customise / create widgets), window placement helper, Google OAuth helper |

### Liquid Glass

Turn on **Glass** in Settings → Theme. The bar bends your wallpaper, which it reads from DankMaterialShell
(`~/.local/state/DankMaterialShell/session.json`, "Fill" mode only), or from `glassWallpaper` in `dock.json`. With no
wallpaper it keeps the translucent look above. Each dropdown takes a snapshot of the screen as it opens and bends that.
If the snapshot takes longer than 150 ms, the dropdown opens with the plain surface.

**Live glass** makes the glass follow the windows behind it. It captures those windows many times a second, so it
costs more, and it stays off while Hyprland's window close animations are off, because Quickshell can crash then.

The same card sets how bright the glass edges are and how much of the theme's colour the bar and dropdowns carry.

The glass shader and the capture guards come from [MacShell](https://github.com/0-ss/MacShell) (MIT, see NOTICE.md).

## Known limitations

* Hyprland only; there is no Sway / niri / KDE support.
* The notification bell reads the session bus, so it only shows what arrived since the dock started.
* Crash rule for contributors: never anchor a popup (`PopupWindow`, `QsMenuAnchor`, `Popover`) to a Repeater/Loader
  delegate; delegates are destroyed when the dock rebuilds and Quickshell can segfault. Anchor to a stable item inside
  the widget (see `widgets/apps`).

## Licence

MIT, see [LICENSE](LICENSE). Third-party notes: [NOTICE.md](NOTICE.md).
