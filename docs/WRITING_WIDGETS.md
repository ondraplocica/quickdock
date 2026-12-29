# Writing your own widget

A widget is a folder with two files. The dock finds it by its folder name, so there is no registry to edit.

```
widgets/mywidget/
  manifest.json     # name, icon and settings for the Settings window
  Widget.qml        # the tile (root type: Tile)
```

The fastest start is to copy the working template and change it (to keep it out of the repo, see the section below):

```bash
cp -r widgets/example widgets/mywidget
# edit widgets/mywidget/manifest.json  -> set "id": "mywidget"
```

Then add `"mywidget"` to `"widgets"` in `config/dock.json`, or open Settings → Extensions (*Add to bar*) or
Settings → Bar and drag it onto the bar:

```bash
quickshell ipc -p . call dock config bar   # while the dock runs
scripts/open-builder.sh bar                # standalone window, works even if the line above does not
```

A key can open any widget's dropdown: `quickshell ipc -p <dock> call dock toggle <id>` runs its `toggle()`. A key for
quick notes is `quickshell ipc -p <dock> call dock toggle notes`.

Hot reload is **off** on purpose (a reload while a dropdown is open can crash Hyprland), so restart the dock to see
changes: `systemctl --user restart quickdock`, or stop it and run `quickshell -p .` in a terminal, which also prints
errors and `console.log` output. Close open dropdowns first.

## Keep your own widgets outside the repo

Widgets for your own setup (a work VPN, a smart-home panel, anything private) do not belong in a clone of this repo.
quickdock also loads widgets from your config folder:

```bash
scripts/new-widget.sh mywidget "My Widget"      # creates ~/.config/quickdock/widgets/mywidget/ from the template
```

(Settings → Extensions → *New extension* does the same. *Customise* on a built-in widget copies it there instead, so
you can change it without touching the repo; *Back to the built-in one* moves your copy aside, it is never deleted.)

```
~/.config/quickdock/widgets/mywidget/
  manifest.json
  Widget.qml
  Settings.qml        # optional
```

Add `"mywidget"` to `"widgets"` in `config/dock.json` (or use Settings) and restart the dock. They show up
in Settings next to the built-in ones, and `git pull` never touches them. Two differences from a built-in widget:

* import the shared types with **`import "root:/core"`** instead of `import "../../core"` (`root:/` is the dock's own folder;
  the scaffolder already does this for you);
* a user widget with the same id as a built-in one **replaces** it, which is handy for patching one locally.

`$XDG_CONFIG_HOME` is honoured. Helper files next to your `Widget.qml` work as usual
(`Qt.resolvedUrl("helper.py")`), and a `qmldir` there lets you split a widget into several QML files.

## manifest.json

```json
{ "id": "mywidget", "name": "My Widget", "description": "One line", "version": "0.1.0", "icon": "rocket_launch",
  "options": [
    { "key": "url",      "type": "string", "label": "Server", "default": "http://localhost:8080" },
    { "key": "interval", "type": "number", "label": "Refresh, seconds", "default": 60, "min": 5 },
    { "key": "compact",  "type": "bool",   "label": "Compact tile" }
  ] }
```

| field | meaning |
|---|---|
| `id` | must equal the folder name |
| `name` | shown in Settings |
| `description` | one line; Settings search matches it but never shows it |
| `icon` | optional Material Symbols name for the settings window |
| `options` | optional: Settings → Extensions builds a form from these, saved to `widgetConfig.<id>` (see below) |
| `settings` | optional `true`: Settings → Extensions also shows your own `Settings.qml` (it gets `instanceId`) |
| `multi` | optional `true`: the widget supports several copies (`mywidget:work`); Settings offers *Add copy* |

### options

Each option is `{ key, type, label, default?, placeholder? }`. `default` is only the hint shown in an empty field:
your widget applies its own default (`config.interval ?? 60`). An empty field removes the key.

The form shows the label and the control, with no help text under them. A short label ("City", "Folders") and an
example `placeholder` (`"swww\nimg\n{file}"`) carry the meaning. The form ignores a `desc` field.

| type | control | saved as |
|---|---|---|
| `string`, `path` | text field | string |
| `number` | text field (`min`, `max` optional) | number |
| `bool` | switch | `true` / `false` |
| `choice` | segmented buttons, `"choices": ["a", "b"]` or `[{ "v": "a", "l": "Label" }]` | string |
| `list` | one entry per line | array of strings |
| `json` | JSON editor | any JSON value |

Every widget also gets a raw JSON editor for its `widgetConfig` block, so options are a convenience, not a requirement.
`config` follows dock.json live, so a widget that binds to `config.x` updates as soon as the setting changes.

### Credentials

Never put tokens in dock.json. Add them in Settings → Accounts → *Your credentials* (stored as
`~/.config/quickdock/credentials/<name>.json`, mode 0600, flat fields such as `{"url": …, "token": …}`) and read them
from your widget's helper script:

```bash
python3 ~/quickdock/scripts/accounts.py get myservice        # the "token" field (or the only field)
python3 ~/quickdock/scripts/accounts.py get myservice url
```

or open the JSON file yourself. From QML, run the helper in a `Process` and read its stdout; keep the value out of
other commands' argv (pass it on stdin or let the script read the file).

## Widget.qml

The root element is a `Tile`: a rounded card with hover lift and a `clicked()` signal. You decide its `implicitWidth`;
the dock fixes the height.

```qml
import QtQuick
import Quickshell.Io
import "../../core"

Tile {
    id: w
    implicitWidth: 120
    onClicked: pop.open = !pop.open

    Text { anchors.centerIn: parent; text: "hello"; color: Theme.text; font.family: Theme.font }

    Popover {                       // the dropdown that opens next to the tile
        id: pop
        target: w
        panelWidth: 260; panelHeight: 120
        // ...content, laid out at 1x...
    }
}
```

### What you get for free

| | |
|---|---|
| `Theme.*` | colours (`text`, `textDim`, `accent`, `good`, `warn`, `bad`, `tileFill`, `hairline`), sizes, the font. Never hard-code them: the dock re-themes from these. |
| `Tile` | `config` (your widget's block), `instanceId`, `active` (accent tint), `interactive`, `clicked()`. |
| `Popover` | dropdown with the shared Material surface. It follows the user's *Dropdown opacity*, *Dropdown scale*, the blur-behind rule and the *Glass* look automatically. |
| `Icon` | Material Symbols by name: `Icon { name: "schedule"; size: 20 }`. Add `filled: true` for the solid glyph. |
| `Ring` | circular progress: `Ring { size: 28; value: 0.4 }`. |
| `Stepper`, `Segmented`, `Slider`, `MacSlider`, `IconButton` | the controls the settings page uses. |
| `QsStyle.*` | the quick-settings palette (`panel`, `card`, `accent`, `text`) if you draw your own panel-like surface. |

With **Glass** on, dark fills look heavy on the glass. Inside a `Popover`, `QsWindow.window.glassShown` is true while
that dropdown shows glass; pick lighter fills then (`QsStyle.cardGlass`, `QsStyle.iconBgGlass`, `Theme.glassFill`), as
`widgets/quicksettings` does. On the bar, a tile's `onGlass` is true while the bar shows glass, and `glassPill` while
it is the tile's own glass pill (Pills style): don't paint your own `color` or `border` over it then (see
`widgets/apps`). Nothing breaks if you ignore this; your fills just stay as they are.

### Running commands and reading data

Use Quickshell's `Process`; the output is data, never build a command from text you did not write.

```qml
Timer { interval: 5000; running: true; repeat: true; triggeredOnStart: true; onTriggered: proc.running = true }
Process {
    id: proc
    command: ["sh", "-c", "uptime -p"]
    stdout: StdioCollector { onStreamFinished: w.text = text.trim() }
}
```

For anything longer than a one-liner, put a script next to the widget (`widgets/mywidget/helper.py`) and call it with
`String(Qt.resolvedUrl("helper.py")).replace("file://", "")`. Keep helpers read-only and have them print JSON.
Several bundled widgets (`clock`, `syncthing`, `tasks`) do exactly this and are good references.

### Opening apps, files and links

Start anything the user opens with `Dock.launch(["xdg-open", path])`, or `Dock.launchEntry(entry)` for a desktop
entry, not `Quickshell.execDetached` or `entry.execute()`. The dock runs as a systemd service, and restarting it stops
every process the dock started, including apps. `Dock.launch` puts each one in its own scope, so it keeps running.
Use it for `wl-copy` too, which stays alive to hold the clipboard. Short helper calls (`notify-send`, `hyprctl`) can
stay on `Quickshell.execDetached`.

A `Process` whose state or output you need, but which may start an app (a toggle script that launches a VPN client,
say), runs through `Dock.scoped`: `Process { command: Dock.scoped([script, "toggle"]) }`. It runs in the
foreground, so `running` and the output still work, and whatever it starts gets its own scope.

## Settings

Each widget owns one block in `config/dock.json`:

```json
{ "widgetConfig": { "mywidget": { "label": "Hello", "count": 3 } } }
```

* `config` on the Tile is that block, handed over **once when the widget loads**.
* For values the user changes while the dock runs, read live: `(Dock.cfg.widgetConfig || {})[w.instanceId]`.
* Save with `Dock.saveWidget(w.instanceId, { count: 4 })`; it merges into your block and writes the file.

### Several copies of one widget

An id with a suffix (`"mywidget:work"`) loads the same `Widget.qml` again with `instanceId = "mywidget:work"` and its
own `widgetConfig` block. Always use `instanceId`, never a hard-coded id, when you read or save settings.

## Multiple QML files in one widget

Add a `qmldir` next to `Widget.qml` so the other files can be used as types:

```
# widgets/mywidget/qmldir
MyList 1.0 MyList.qml
```

Without it, helper components in the widget folder are not found when the widget is loaded.

## Quick tiles

The toggles in the quick-settings panel (Night, Dark, VPN...) are defined in `core/Quick.qml`. Tiles for *your* setup do
not need a code change: list them in `~/.config/quickdock/quick-tiles.json` (`$XDG_CONFIG_HOME` honoured). Commands are
argv arrays (never run through a shell) and a leading `~/` is your home folder.

```json
[
  { "id": "vpn2", "label": "Work VPN", "icon": "vpn_lock",
    "widget": "myvpn",                                    // optional: the dock widget that represents this tile
    "toggle": ["~/bin/vpn", "work", "toggle"],            // run on click (shown as "Working..." while it runs)
    "state":  ["~/bin/vpn", "work", "status"],            // optional, polled every 8 s
    "on": "connected",                                    // the tile is lit while `state` prints this (default "true")
    "place": { "class": "SomeApp", "w": 640, "h": 480 },  // optional: put that window next to the dock afterwards
    "hook": ["~/bin/app", "--focus-changed"] }            // optional: run on every focus change, new window address appended
]
```

`id` is lowercase letters, digits and `_`, and cannot reuse a built-in id. Entries that do not validate are ignored.
You can also add plain *custom shortcut tiles* (a label, an icon and a shell command) in Settings → Quick settings.

Every widget that is not on the bar, built-in or yours, is on the shelf of that page too. Its card there
shows the widget's own tile, live, over the `name` of the manifest (the `icon` while the tile has no width). A click calls
its `toggle()`, or `press()` if it has one (for a widget whose `toggle()` does more than open the dropdown, like the
recorder); a widget without `toggle()` gets the clicks itself.
It is loaded only while its tile is in the panel.

## Etiquette

* Do not poll faster than you need to; timers keep running while the dock is hidden.
* Treat everything from the network, a clipboard or another program as untrusted text: show it as `Text.PlainText`
  and never run it.
* Do not store secrets in `dock.json`; use `~/.config/quickdock/` with mode `0600` like the `tasks` widget does.
* Keep it small. A widget that needs ten files probably wants to be its own project.

If you made something other people might use, open a pull request.
