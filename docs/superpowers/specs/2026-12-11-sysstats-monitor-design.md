# System stats: memory monitor dropdown

## Why

The `sysstats` tile shows CPU and RAM use with a CPU sparkline, and a click does nothing (`interactive: false`). The
user's RAM fills up. They want to see what holds the memory and deal with it from the bar, the way
macOS tools such as MemClean do, and to hear about it before the machine gets slow or earlyoom kills something.

## Goals

- A click on the tile opens a dropdown: RAM and swap at a glance, a short history, and the apps that use the most
  memory, each with Close and Lower priority.
- The tile warns while memory is low: the RAM figure turns amber, then red.
- One desktop notification per episode names the app that uses the most memory.
- Nothing new runs while the dropdown is closed and memory is fine.

## Non-goals

- "Cleaning" or "purging" memory. On Linux the page cache is handed back as soon as a program needs it; dropping it
  needs root and only makes things slower.
- Acting on its own: no automatic priority changes, no automatic kills. earlyoom (or systemd-oomd) stays the last
  resort.
- A full task manager: no per-thread view, no disk or network I/O, no GPU (the `gpu` widget covers that).
- Per-process rows. The list is per app.

## Anti-goals (fail even if it works)

- The tile or the dock gets heavier while the dropdown is closed.
- A misclick closes an app, or the dock closes itself or the desktop session.
- A warning that cries wolf: flickering between states, or one notification after another.

## Approaches

1. Launch a monitor app (btop in a terminal, GNOME System Monitor) on click. Least code, but no warning in the bar and
   no per-app Close.
2. **Chosen:** the tile keeps reading `/proc/meminfo` itself (it already does, every 1.5 s), which is all the warnings
   need. A Python helper works out each app's memory and CPU from `/proc` and the systemd cgroups, but only while the
   dropdown is open and once when a warning starts. The peripherals and notes widgets use the same pattern.
3. Everything in QML: read every app's cgroup files from the dock every 1.5 s. No extra process, but the dock does far
   more work all the time, the dropdown closed or not.

The user picked "show it, and warn" over "show only" and over "act on its own", and left the rest of the how to me.

## What the user sees

### Tile

Unchanged, except the RAM figure (and its "RAM" label) takes `Theme.warn` while memory is low and `Theme.bad` while it
is critical. The tile becomes clickable and opens the dropdown.

### Dropdown

About 420 px wide. From top to bottom:

```
RAM    26.1 / 31.3 GB                        4.9 GB free
[████████████████████▒▒▒▒▒░░░]        used ▒ cache ░ free
Swap    8.0 / 8.0 GB
[████████████████████████████]
CPU 12%  RAM 84%   ── 5 min history, two lines ──
[ Memory | CPU ]
T3 Code            8.9 GB    12%      Lower   Close
Browser            2.6 GB     1%      Lower   Close
Chat app           1.5 GB     0%      Lower   Close
…                                       (top 8)
Other              4.2 GB
```

- **RAM bar:** used (MemTotal − MemAvailable), cache (the reclaimable part: Cached + Buffers + SReclaimable, capped so
  the three add up), free. The right-hand figure is MemAvailable.
- **Swap bar:** shown only when there is swap (SwapTotal > 0).
- **History:** CPU and RAM over the last 5 minutes (200 samples at 1.5 s), kept by the tile all the time; the existing
  sparkline uses the last 30 of them.
- **List:**
  - One row per app, sorted by memory or by CPU (`Segmented`: `Memory` / `CPU`). Up to 8 rows, then `Other`, which
    holds everything the rows on show don't.
  - Each row: icon and name, RAM, CPU %, and the buttons.
  - The list refreshes every 2 s while the dropdown is open. While the pointer is on the list, or a Close is armed,
    the rows keep their order: the figures change, and only a row whose app quit goes, so the rows below it move up
    (my call, from the branch review; a click on the row that moved up only arms its Close). CPU % is the share since
    the last refresh; a reading older than 10 s counts as none.
- **Close:** the first click turns the button into `Close?`; a second click within 3 s asks the app to quit. Moving
  away resets it. The button stays disabled until the row goes away. An app that ignores the request is killed by
  systemd after its stop timeout (45 s for scopes).
- **Lower / Restore:** `Lower` gives the app a small share of CPU time when the machine is busy; the button then reads
  `Restore` until clicked again or the app ends.
- **Which rows get buttons:** Close and Lower only appear on apps that have their own transient scope (see "Names and
  units" below). Services, `Other`, and apps that live only in the session's scope get no buttons. Lower doesn't
  appear on an app whose scope someone else already lowered, and Restore only undoes what the dock did.
- **Errors** show in place of the button that failed (`Couldn't close`). There are no success messages; the row going
  away is the confirmation.

UI strings, all of them: `RAM`, `Swap`, `CPU`, `Memory`, `free`, `used`, `cache`, `Other`, `Lower`, `Restore`, `Close`,
`Close?`, `Couldn't close`, `Couldn't change`. No helper text (CLAUDE.md). A `Couldn't read apps` row replaces the
list if the helper fails.

### Warnings

Swap alone never raises a warning. zram swap fills with cold pages and can stay full for days while the machine runs
fine (it does on the user's machine), so a "swap full" warning would never go away. Low RAM matters only while swap
can no longer take the overflow.

- **Low (amber):** MemAvailable below `lowAt` % of MemTotal (default 15) and swap more than 50 % used, or no swap.
- **Critical (red):** MemAvailable below `criticalAt` % (default 10) and swap more than 80 % used, or no swap. That
  is just before earlyoom acts, both with its upstream defaults (kills below 10 % available with swap over 90 % used)
  and with Fedora-style settings such as `-m 6 -s 20` (below 6 % available with swap over 80 % used).
- **No flicker:** a state starts after 2 samples in a row (3 s) and ends only when available memory is 3 percentage
  points clear of the threshold for 2 samples.
- **Notification:** `notify-send -a "System Stats"` once when a low or critical episode starts, and once more if a low
  episode turns critical.
  - Summary: `Memory low` or `Memory almost full`.
  - Body: `<app> uses <n> GB`. The helper runs once for it.
  - The last notification (level and time) is kept in `$XDG_RUNTIME_DIR/quickdock/sysstats-warned.json`. A level
    already notified in the last 30 minutes isn't notified again, so a dock restart during an episode stays quiet.
  - Every screen's bar has its own tile, but the dock sends one notification, not one per screen (my call, found in
    the VM test with two screens).
- **Options** in the manifest:
  - `notify` (bool, default true, label `Notify`);
  - `lowAt` (number, default 15, label `Low below % free`);
  - `criticalAt` (number, default 10, label `Critical below % free`).

  The swap figures stay fixed.

## How it works

### Apps and their numbers (helper)

`widgets/sysstats/sysstats.py`, stdlib only, run as `python3 -I sysstats.py <cmd>` through a `Process`. Commands:

- `apps [--self <cgroup>]` → `{"ok", "apps": [{"id", "units", "scopes", "desktop", "exec", "name", "ram", "swap",
  "cpu", "close", "lower", "lowered"}], "other": {"ram"}}`. The dock looks up icons and names in the desktop entries.
- `close|lower|restore [--self <cgroup>] -- <unit>...` → `{"ok"}` or `{"ok": false, "error"}`.

**Why per process, not per cgroup.** Chromium and Electron apps move only their main process into their own
`app-<id>-<n>.scope`. Their renderers stay in whatever scope launched them: the dock's `run-*.scope`, or Hyprland's
`session-N.scope` for apps started from Hyprland's `exec-once`. A cgroup's `memory.stat` also charges tmpfs pages
(files in `/tmp`) to whichever app wrote them, and closing the app doesn't free those. So the helper counts processes
and uses cgroups only to name them and to act on them.

**Which app a process belongs to.**
1. List the user's processes (`/proc/<pid>`, owned by the user's uid).
2. A process whose cgroup is a direct child of the user manager's `app.slice`
   (`/sys/fs/cgroup/user.slice/user-<uid>.slice/user@<uid>.service/app.slice/<unit>`) belongs to that unit.
3. A process anywhere else (a `session-N.scope`, `session.slice`, `background.slice`), or in a `run-*.scope` whose
   `p<PID>` names a process that has moved to an `app-*` scope, belongs to the app of its nearest ancestor process that
   step 2 placed in an app unit. With no such ancestor it counts under `Other`.
4. Units that end up on one app (by the rule above, or because they resolve to the same desktop entry) merge into one
   row; `units` lists them.

**Figures, per process,** summed per row:
- `ram` = `RssAnon + RssShmem` from `/proc/<pid>/status`. Only mapped shmem counts, so `/tmp` files don't.
- `swap` = `VmSwap` from the same file.
- Not `smaps_rollup`'s Pss, which counts pages shared between processes once: reading it walks every page table, and
  on the user's desktop (about 700 processes, swap in use) one run took 1.3 s against 0.1 s with `status`. Per app the
  two differed by 1 to 3 %.
- `cpu` = `utime + stime` from `/proc/<pid>/stat`, as a share of the whole machine since the last call. The previous
  readings, keyed by pid and start time, are kept in `$XDG_RUNTIME_DIR/quickdock/sysstats-cpu.json`. The first call
  reports 0.
- `other.ram` = used (MemTotal − MemAvailable) minus the sum of the rows, floored at 0. It covers the kernel, system
  services, other users and everything step 3 left over.

### Names and units

- `app[-<launcher>]-<id>-<random>.scope` (systemd's naming for desktop apps: `app-org.gnome.Nautilus-4242.scope`,
  `app-flatpak-<id>-<n>.scope`, `app-Hyprland-firefox-a1b2c3d4.scope`): `<id>` is a desktop-entry id, with `-`
  escaped as `\x2d`, so a bare `-` before it ends a launcher. Look it up for the name and icon (in QML,
  `DesktopEntries.byId`); fall back to the id.
- `run-*.scope`: started by `Dock.launch`. Name = the desktop entry whose `Exec` program matches the program in the
  unit's `Description` (`[systemd-run] /path/to/program`, from `systemctl --user show -p Description`), else the
  program's base name. Only when exactly one entry starts with that program, and never for a shell, an interpreter or
  a launcher (`sh`, `python3`, `env`, `xdg-open`, `flatpak`, ...): a wrong match would merge two apps into one row,
  and one Close would stop both (my call, from the branch review).
- `app-<name>.slice`: a launcher's own slice holding several scopes. Name = `<name>`, or a desktop entry of that id.
- `*.service`: user services, listed by unit name.
- The dock's own unit, and the units of the dock's parent processes (a dock started from a terminal), get no buttons
  and are refused by every action (my call, from the branch review).
- `close` is true when the row has at least one transient `app-*` or `run-*` scope. `lower` is true when it has such
  a scope and none of them has a CPUWeight set by someone else.

### Actions

- `close <id>`: `systemctl --user stop --no-block -- <unit>` for each transient `app-*` / `run-*` scope of the row.
  systemd sends SIGTERM to every process in them and SIGKILL after the stop timeout. A Chromium or Electron main
  process takes its renderers with it, wherever they live. Services, slices and session scopes are never stopped.
  Everything in the scope ends, also a daemon started from that app (a tmux server or `emacs --daemon` started in a
  terminal), which closing its window would leave running.
- `lower <id>`: `systemctl --user set-property --runtime -- <scope> CPUWeight=10` on each of the row's transient
  scopes, and record the scopes in `$XDG_RUNTIME_DIR/quickdock/sysstats-lowered.json`. Transient units keep runtime
  drop-ins under `/run/user/<uid>/systemd/transient/`, which go away with the unit, so nothing outlives the app.
- `restore <id>`: `CPUWeight=` (back to the default) on the recorded scopes, and drop the record. A row's other
  scopes (a second instance started after Lower) are skipped; it is refused only if the record lists none of them.
- `lowered` is true when the record lists one of the row's scopes and that scope still exists.
- Renderers that live outside the app's scope (in a session scope) aren't slowed by Lower. Changing their nice value
  can't be undone without privileges, so the dock doesn't.
- No IOWeight: it has no effect on disks with the `none` scheduler, which most NVMe disks use.

### Safety rules

- Every action checks again, right before acting, that each unit is a transient `app-*` or `run-*` scope directly
  under the user's `app.slice`, and refuses anything else. A stale or crafted id can't reach a service, the session
  or the system. Hyprland runs in a `session-N.scope` outside the user manager, so it is out of reach anyway.
- Never close or lower the scope holding the dock's own process. The dock reads its cgroup from `/proc/self/cgroup`
  and passes it to the helper, which leaves that unit's row without buttons. (Under `quickdock.service` this is
  already true, since services get no buttons; it matters when the dock runs from a terminal.)
- Unit names go to `systemctl` as single arguments after `--`. Nothing passes through a shell.

### Cost

- Closed dropdown: the tile's existing `/proc/stat` and `/proc/meminfo` reads, plus the threshold checks in JS. The
  helper runs only when an episode starts.
- Open dropdown: one helper run every 2 s. It reads three small files per process (about 700 on the user's busy
  desktop) and takes about 0.1 s, Python's start included.

## Constraints

- cgroup v2 with systemd's user manager: standard on Fedora and most systemd desktops. Without a user `app.slice`,
  every process counts under `Other` and no row has buttons; RAM, swap, history, the tile and the warnings work as
  before.
- Apps started some other way (not under an `app-*` or `run-*` scope, nor started by a process that is) count under
  `Other`.
- Colours from `Theme` only; glass works through `Popover` as in the other widgets.
- No new dependencies: `notify-send` (libnotify) is already used by `focustimer`.
- Tests:
  - Python unit tests for the helper against a fake `/proc` and cgroup tree in a temp folder; the helper takes them
    from `QUICKDOCK_PROC_ROOT` and `QUICKDOCK_CGROUP_ROOT`, and `systemctl` from `QUICKDOCK_SYSTEMCTL` (a stub
    that records its arguments).
  - A Node test for the threshold and hysteresis logic, kept in a `.pragma library` JS file.
  - A VM check: the dropdown opens and lists a test app; Close and Lower act on it; a `stress-ng` or Python memory
    hog makes the tile turn amber, then red, with one notification.

## Left to the builder

- Exact layout, spacing and the graph's look, within the sketch and the dock's style.
- Merging rules beyond "same desktop entry".
