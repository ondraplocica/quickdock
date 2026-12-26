# quickdock — agent rules

## UI copy

Cut taglines, helper text and secondary labels. If a screen needs them to make sense, fix the layout.

- `SetCard` takes only a `title` and `SetRow` only a `label`. Don't add `subtitle` / `desc` back. If something needs
  explaining, use a clearer label, a state badge, a placeholder with an example, an action button such as "Cloud Console",
  or show the control only when it applies.
- Show errors, not success messages. A button can confirm briefly in its own label ("Copied").
- Manifest options are `{ key, type, label, default?, placeholder? }`. There is no `desc`; put examples in `placeholder`.
- Explanations for developers go in code comments, not in the UI.

## Project

- Quickshell (QML) dock for Hyprland. The running dock may come from a different checkout: `systemctl --user cat
  quickdock` shows which. Don't touch it or restart it while testing this repo.
- Personal widgets live in `~/.config/quickdock/widgets/`, outside the repo, and stay private. Never copy them, their
  ids, hosts or credentials into the repo, its docs or commit messages. A widget there with the same id as one in
  `widgets/` is a personal customised copy.
- Config: `config/dock.json` (git-ignored, user-owned) falls back to `config/dock.default.json` (tracked defaults). Read
  and write it only through the `Dock` singleton (`core/Dock.qml`).
- Changes to the widget list rebuild the bar. Use `Dock.saveSafely(...)`, which closes dropdowns and waits first.
  Hyprland 0.55 can crash if the dock destroys a layer surface while a dropdown is open. Hot reload is off for the same reason;
  restart with `Dock.restart()` / `systemctl --user restart quickdock`.
- Settings window: `core/Settings.qml` (sidebar + lazy Loaders), with one file per page: `core/Page{General,Bar,Quick,
  Theme,Extensions,Accounts}.qml`. Shared controls: `SetCard`, `SetRow`, `PillButton`, `Field`, `TextBox`, `Toggle`,
  `Stepper`, `Segmented`. Colours come from `Theme` / `QsStyle`, which derive from `Themes` (presets + user themes).
- Glass (`Dock.glass`): `core/GlassBackdrop.qml` (one blurred picture of what is behind a window: wallpaper, snapshot or
  live window captures) and `core/GlassPanel.qml` (one glass shape). The shader is `core/glass/liquidglass.frag`; after
  editing it, rebuild the `.qsb` with `scripts/build-shaders.sh` and commit both. Glass off must look exactly as before.
- Helpers: `scripts/extensions.py` (widget list / customise / create) and `scripts/accounts.py` (sign-ins and
  credentials), run through `core/Job.qml`.
- Open apps, files, URLs, user commands and `wl-copy` with `Dock.launch(cmd)` / `Dock.launchEntry(entry)`, never
  `Quickshell.execDetached` or `entry.execute()`. Those stay inside `quickdock.service`, and a dock restart then kills
  the app. A `Process` the dock tracks (running, output) that may start an app gets `command: Dock.scoped(cmd)`.
- Secrets go on stdin as one JSON line (`Job`), never in argv. Credential files are
  `~/.config/quickdock/credentials/<name>.json`, mode 0600.
- Widgets: `widgets/<id>/{manifest.json,Widget.qml}`; see `docs/WRITING_WIDGETS.md`.

## Testing

- Run the Python and JavaScript tests with `tests/run.py` (about 6 s; one after another they take 46 s). While you work on one
  part, pass words from the test ids: `tests/run.py History notes`.
- Open the settings window standalone from this checkout: `scripts/open-builder.sh [page|widget-id]` (runs
  `builders.qml`). Watch stderr for QML errors.
- Suites on the test VM: `tests/vm/vm.sh sync`, then `tests/vm/<suite>.sh`, with `QUICKDOCK_VM=<user@host>` set. While you
  work on one thing, wait for a condition (`W <tenths> <cmd>` in the suites) instead of a fixed `sleep`.
- For a scratch run that must not touch your real config, copy the repo elsewhere and set `HOME` / `XDG_CONFIG_HOME`
  to a temp dir.
- QML trap: `//` comments out the rest of the line. Never put a comment in the middle of a line that has more
  properties after it.
