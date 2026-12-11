# System stats memory dropdown: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A click on the `sysstats` tile opens a dropdown with RAM, swap, history and the top apps (Close, Lower), and
the tile warns (amber, red, one notification) while memory is low.

**Architecture:** The tile keeps reading `/proc/stat` and `/proc/meminfo` every 1.5 s; the warning rules live in a
`.pragma library` JS file so Node can test them. A stdlib Python helper (`sysstats.py`) works out per-app figures from
`/proc` and the user manager's cgroups, and does Close / Lower / Restore through `systemctl --user`. It runs only while
the dropdown is open (every 2 s) and once when a warning starts.

**Tech Stack:** Quickshell 0.3.0 QML (Qt 6.10), Python 3 stdlib, Node 22 `node:test`, the Fedora test VM.

**Spec:** `docs/superpowers/specs/2026-12-11-sysstats-monitor-design.md`

## Global Constraints

- Work in the worktree `quickdock-sysstats`, branch `sysstats-monitor`. Never push; never deploy to the running dock.
- Test only on the test VM, never on the desktop (no quickshell, test windows or screenshots there). Leave the VM's
  dock stopped.
- No private data in the repo: no personal widget ids, hosts, IPs, home paths, or the VM helper's path.
- UI strings, all of them: `RAM`, `Swap`, `CPU`, `Memory`, `free`, `used`, `cache`, `Other`, `Lower`, `Restore`,
  `Close`, `Close?`, `Couldn't close`, `Couldn't change`, `Couldn't read apps`. No helper text (CLAUDE.md).
- Notification: `notify-send -a "System Stats" "<summary>" "<app> uses <n> GB"`, summary `Memory low` or
  `Memory almost full`, through `Quickshell.execDetached` (allowed for short helper calls, `core/Dock.qml:122`).
- Manifest options, exactly: `{ "key": "notify", "type": "bool", "label": "Notify", "default": true }`,
  `{ "key": "lowAt", "type": "number", "label": "Low below % free", "default": 15 }`,
  `{ "key": "criticalAt", "type": "number", "label": "Critical below % free", "default": 10 }`.
- Levels: low = available < `lowAt` % of total and (swap > 50 % used or no swap); critical = available <
  `criticalAt` % and (swap > 80 % used or no swap). A level starts after 2 samples in a row and ends only when
  available is ≥ 3 points clear of that level's threshold for 2 samples.
- A level already notified in the last 30 minutes isn't notified again (`$XDG_RUNTIME_DIR/quickdock/sysstats-warned.json`
  = `{"level", "time"}`). With several screens the dock still sends one notification (`claim` in `sysstats.js`).
- History: 200 samples at 1.5 s; the tile's sparkline draws the last 30.
- Dropdown refresh: `sysstats.py apps` every 2 s while open, up to 8 rows plus `Other`. Close needs a second click within
  3 s.
- Helper: `python3 -I sysstats.py …`, stdlib only, runtime files under `$XDG_RUNTIME_DIR/quickdock/`
  (`sysstats-cpu.json`, `sysstats-lowered.json`). `systemctl` gets unit names as single arguments after `--`; nothing
  passes through a shell. Test seams: `QUICKDOCK_PROC_ROOT` (default `/proc`), `QUICKDOCK_CGROUP_ROOT` (default
  `/sys/fs/cgroup`), `QUICKDOCK_SYSTEMCTL` (default `systemctl`), `QUICKDOCK_UID` (default `os.getuid()`).
- Lower = `CPUWeight=10` with `--runtime` on transient scopes only; Restore = `CPUWeight=` on the scopes the record lists.
  No IOWeight.
- QML trap: `//` comments out the rest of the line; never put a comment mid-line before more properties.

## Review Focus

- A process exits while the helper reads it (`/proc/<pid>` vanishes between two reads): it is skipped, the run still
  answers `ok`. Test in Task 2.
- A kernel thread or a zombie (no `RssAnon` line in `status`): it counts as 0, not as an error. Test in Task 2.
- No swap at all (`SwapTotal: 0`): the swap conditions count as met, and the swap bar is hidden. Tests in Task 1 and 4.
- The app quits on its own between the list and the second click on Close: `systemctl stop` of a unit that no longer
  exists answers `{"ok": true}` (the row is going anyway), not an error. Test in Task 3.
- The helper fails (crash, bad JSON, python missing): the list shows one `Couldn't read apps` row; RAM, swap, history
  and the warnings keep working. Test in Task 4.

---

### Task 1: Memory levels and notifications (JS)

**Files:**
- Create: `widgets/sysstats/sysstats.js`
- Test: `tests/js/sysstats.test.mjs` (uses `tests/js/load.mjs`)

**Interfaces:**
- Produces (`.pragma library`; all sizes in kB as `/proc/meminfo` gives them):
  - `parseMeminfo(text) -> { total, available, cached, buffers, sreclaimable, swapTotal, swapFree }`
  - `breakdown(m) -> { used, cache, free }`: used = total − available; cache = min(cached + buffers + sreclaimable,
    available); free = total − used − cache. They add up to `total`.
  - `rawLevel(m, lowAt, criticalAt) -> 0 | 1 | 2`
  - `nextState(state, m, lowAt, criticalAt) -> state`, with `state = { level, pending, count }` (start
    `{ level: 0, pending: 0, count: 0 }`); applies the 2-sample start and the 3-point, 2-sample end.
  - `shouldNotify(prevLevel, level, warned, nowMs) -> bool`, `warned = { level, time }` or `null`.
  - `claim(prevLevel, level, fromFile, nowMs) -> bool` (added in Task 4): `shouldNotify` against the newer of the file's
    record and the dock's own last claim, which the tiles of all screens share; records the claim when it says yes.

- [ ] **Step 1: Write the failing tests** in `tests/js/sysstats.test.mjs`:

```js
test("parse and breakdown add up", () => {
  const m = s.parseMeminfo("MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 300 kB\nBuffers: 20 kB\n" +
    "Cached: 150 kB\nSReclaimable: 30 kB\nSwapTotal: 800 kB\nSwapFree: 0 kB\n");
  assert.deepEqual(m, { total: 1000, available: 300, cached: 150, buffers: 20, sreclaimable: 30, swapTotal: 800, swapFree: 0 });
  const b = s.breakdown(m);
  assert.deepEqual(b, { used: 700, cache: 200, free: 100 });
});
test("swap alone never warns", () => {          // 40 % available, swap full
  assert.equal(s.rawLevel(mem(40, 100), 15, 10), 0);
});
test("low needs swap over half used, or none", () => {
  assert.equal(s.rawLevel(mem(14, 60), 15, 10), 1);
  assert.equal(s.rawLevel(mem(14, 40), 15, 10), 0);
  assert.equal(s.rawLevel(mem(14, null), 15, 10), 1);   // null = no swap
});
test("critical needs swap over 80 % used, or none", () => {
  assert.equal(s.rawLevel(mem(9, 85), 15, 10), 2);
  assert.equal(s.rawLevel(mem(9, 70), 15, 10), 1);
  assert.equal(s.rawLevel(mem(9, null), 15, 10), 2);
});
test("a level starts after 2 samples and ends 3 points clear for 2 samples", () => {
  let st = { level: 0, pending: 0, count: 0 };
  st = s.nextState(st, mem(14, 60), 15, 10); assert.equal(st.level, 0);
  st = s.nextState(st, mem(14, 60), 15, 10); assert.equal(st.level, 1);
  st = s.nextState(st, mem(16, 60), 15, 10); assert.equal(st.level, 1);   // clear by 1 point only
  st = s.nextState(st, mem(18, 60), 15, 10); assert.equal(st.level, 1);   // 3 clear, first sample
  st = s.nextState(st, mem(18, 60), 15, 10); assert.equal(st.level, 0);
});
test("notify on the way up, once per level in 30 minutes", () => {
  const t = 1_000_000_000;
  assert.equal(s.shouldNotify(0, 1, null, t), true);
  assert.equal(s.shouldNotify(1, 2, { level: 1, time: t }, t + 1000), true);
  assert.equal(s.shouldNotify(1, 1, null, t), false);
  assert.equal(s.shouldNotify(2, 1, null, t), false);
  assert.equal(s.shouldNotify(0, 1, { level: 1, time: t }, t + 29 * 60e3), false);
  assert.equal(s.shouldNotify(0, 1, { level: 2, time: t }, t + 29 * 60e3), false);
  assert.equal(s.shouldNotify(0, 1, { level: 1, time: t }, t + 31 * 60e3), true);
});
```

`mem(availPct, swapUsedPct)` is a test helper that builds an `m` with total 1000 and swapTotal 1000 (0 for `null`).

- [ ] **Step 2: Run and see them fail**

Run: `node --test tests/js/*.test.mjs`
Expected: the sysstats tests fail (file missing); glass tests pass.

- [ ] **Step 3: Implement the five functions in `widgets/sysstats/sysstats.js`**

- [ ] **Step 4: Run and see all pass**

Run: `node --test tests/js/*.test.mjs`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add widgets/sysstats/sysstats.js tests/js/sysstats.test.mjs
git commit -m "sysstats: memory levels and when to notify"
```

---

### Task 2: Helper, the app list

**Files:**
- Create: `widgets/sysstats/sysstats.py`
- Test: `tests/py/test_sysstats.py` (create `tests/py/` if missing)

**Interfaces:**
- Produces: `python3 -I sysstats.py apps [--self <cgroup path>]` → one JSON line:
  `{"ok": true, "apps": [row…], "other": {"ram": <bytes>}}` or `{"ok": false, "error": "<code>"}`, where a row is
  `{"id", "units", "scopes", "desktop", "exec", "name", "ram", "swap", "cpu", "close", "lower", "lowered"}`:
  - `id`: the row's main unit (the `app-*` scope if there is one, else the first unit by name);
  - `units`: every unit merged into the row; `scopes`: its transient `app-*` / `run-*` scopes;
  - `desktop`: a desktop-entry id candidate (`app-<id>-<n>.scope`, `app-flatpak-<id>-<n>.scope`, `app-<id>.slice`),
    else `""`; `exec`: the program from a `run-*` scope's `Description` (`[systemd-run] <program> …`), else `""`;
    `name`: fallback text (desktop id, the program's base name, or the unit name for services);
  - `ram`, `swap` in bytes; `cpu` in percent of the whole machine; booleans per the spec.
  - Rows sorted by `ram`, largest first. All rows are returned; the dropdown keeps the top 8.
- `--self` is the dock's own cgroup path (`/proc/self/cgroup` of the dock, the part after `0::`); the unit holding it
  gets `close: false, lower: false`.

- [ ] **Step 1: Write the failing tests**

A fixture builds a fake tree in a temp folder: `<root>/proc/<pid>/{status,stat,cgroup,smaps_rollup}` and
`<root>/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice/<unit>/{cpu.weight}`, plus a
`systemctl` stub script that answers `show -p Description --value -- <unit>…` from a JSON map and records every call.
Tests (each asserts on the parsed output):

```python
def test_scope_rows_and_sizes(self):
    # pid 10 in app-org.example.Editor-77.scope: Pss_Anon 300 MiB, Pss_Shmem 20 MiB, SwapPss 5 MiB
    # → one row, id "app-org.example.Editor-77.scope", desktop "org.example.Editor", ram 320 MiB, swap 5 MiB,
    #   close True, lower True, lowered False
def test_renderers_follow_their_parent(self):
    # pid 20 (main) in app-Chat-5.scope; pids 21, 22 (children of 20) in session-3.scope (outside user@1000.service)
    # → one row "app-Chat-5.scope" whose ram is the sum of 20, 21, 22; session-3.scope adds nothing to other rows
def test_run_scope_merges_into_the_app_its_main_process_moved_to(self):
    # run-p30-i29.scope holds pid 31 (child of 30); pid 30 is in app-org.chromium.Chromium-30.scope;
    # Description of run-p30-i29.scope = "[systemd-run] /usr/local/bin/browser"
    # → one row, units both scopes, scopes both, exec "/usr/local/bin/browser", ram = 30 + 31
def test_tmpfs_isnt_charged(self):
    # cgroup memory.stat says shmem 2 GiB, smaps_rollup Pss_Shmem 10 MiB → row ram uses 10 MiB
def test_services_get_no_close(self):
    # pid 40 in syncer.service → name "syncer.service", close False, lower False
def test_flatpak_scope_desktop_id(self):
    # app-flatpak-app.example.Browser-123.scope → desktop "app.example.Browser"
def test_self_unit_gets_no_buttons(self):
    # --self /user.slice/user-1000.slice/user@1000.service/app.slice/app-ghostty-9.scope → that row close/lower False
def test_lowered_by_someone_else(self):
    # cpu.weight 10 and no record → lower False, lowered False; with a record listing the scope → lowered True
def test_cpu_share_from_the_previous_call(self):
    # first call cpu 0; bump utime+stime by 2 cores' worth of ticks over a faked 1 s (16 CPUs) → cpu ≈ 12.5
def test_other_is_used_minus_rows(self):
    # meminfo total 1000 MiB, available 400 MiB, rows sum 450 MiB → other.ram 150 MiB; floored at 0
def test_vanished_process_is_skipped(self):        # Review Focus
    # pid 50 listed but its files are gone (or smaps_rollup empty) → no error, ok True
def test_unreadable_smaps_falls_back_to_status(self):   # Review Focus
    # smaps_rollup mode 000 → ram = RssAnon + RssShmem, swap = VmSwap from status
def test_no_app_slice(self):
    # the user manager has no app.slice → apps [], other.ram = used, ok True
```

- [ ] **Step 2: Run and see them fail**

Run: `python3 -m unittest discover -s tests/py -v`
Expected: the sysstats tests fail (no helper).

- [ ] **Step 3: Implement `apps` in `widgets/sysstats/sysstats.py`**

Follow the spec's "Which app a process belongs to" steps 1–4 and "Figures, per process" (`status` only, no
`smaps_rollup`). One `systemctl show` call
for all `run-*` scopes. CPU state keyed by `"<pid>:<starttime>"` in `sysstats-cpu.json`, written atomically.

- [ ] **Step 4: Run and see all pass**, then time a real run on the VM:

Run: `python3 -m unittest discover -s tests/py -v`, then on the VM `time python3 -I ~/quickdock/widgets/sysstats/sysstats.py apps > /dev/null`
Expected: all pass; the VM run under 150 ms.

- [ ] **Step 5: Commit**

```bash
git add widgets/sysstats/sysstats.py tests/py/test_sysstats.py
git commit -m "sysstats: helper lists apps with their memory and CPU"
```

---

### Task 3: Helper, Close, Lower and Restore

**Files:**
- Modify: `widgets/sysstats/sysstats.py`
- Test: `tests/py/test_sysstats.py`

**Interfaces:**
- Consumes: Task 2's tree reading and `--self`.
- Produces: `sysstats.py close|lower|restore [--self <path>] -- <unit>…` → `{"ok": true}` or
  `{"ok": false, "error": "refused" | "failed"}`.
  - Every unit must be a transient `app-*.scope` or `run-*.scope` directly under the user's `app.slice` that exists
    in the cgroup tree now, and must not hold `--self`; otherwise `refused` and nothing runs.
  - `close`: `systemctl --user stop --no-block -- <units>`.
  - `lower`: refused for a scope whose `cpu.weight` isn't 100 and that the record doesn't list; else
    `systemctl --user set-property --runtime -- <scope> CPUWeight=10` per scope, then add the scopes to
    `sysstats-lowered.json`.
  - `restore`: only scopes the record lists; `set-property --runtime -- <scope> CPUWeight=`; drop them from the record.
  - Records of scopes that no longer exist are dropped on every run.

- [ ] **Step 1: Write the failing tests**

```python
def test_close_stops_the_scopes(self):          # stub records: ["--user", "stop", "--no-block", "--", "app-Chat-5.scope"]
def test_close_refuses_services_slices_and_session(self):
    # "syncer.service", "app-launcher.slice", "session-3.scope", "../x" → {"ok": False, "error": "refused"}, no call
def test_close_refuses_the_dock_own_scope(self):
def test_close_of_a_unit_that_just_went_is_ok(self):   # Review Focus: unit not in the tree any more → ok True, no call
def test_lower_and_restore(self):
    # lower → set-property --runtime -- <scope> CPUWeight=10, record lists it; apps shows lowered True;
    # restore → CPUWeight=, record empty
def test_lower_refuses_a_scope_someone_else_lowered(self):   # cpu.weight 10, no record → refused
def test_systemctl_failure(self):   # stub exits 1 → {"ok": False, "error": "failed"}
```

"A unit that just went" means: refused only if the name isn't an `app-*`/`run-*` scope; a well-formed scope name that
no longer exists is a no-op success.

- [ ] **Step 2: Run and see them fail**

Run: `python3 -m unittest discover -s tests/py -v`
Expected: the new tests fail.

- [ ] **Step 3: Implement the three commands**

- [ ] **Step 4: Run and see all pass**

Run: `python3 -m unittest discover -s tests/py -v`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add widgets/sysstats/sysstats.py tests/py/test_sysstats.py
git commit -m "sysstats: helper closes and lowers apps, only their own scopes"
```

---

### Task 4: Tile warnings and the dropdown

**Files:**
- Create: `widgets/sysstats/SysPanel.qml` (the dropdown's content)
- Modify: `widgets/sysstats/Widget.qml`, `widgets/sysstats/manifest.json` (options per Global Constraints, version
  0.2.0, description `CPU/RAM with a live sparkline; click for memory by app`), `README.md:126`
- Test: `tests/vm/sysstats.sh`

**Interfaces:**
- Consumes: Task 1's functions (`import "sysstats.js" as S`), Task 2's `apps`, Task 3's actions.
- Produces:
  - `Widget.qml`: `interactive` (default), `onClicked` toggles `pop`; `property var hist` (CPU, 200),
    `property var memHist` (RAM %, 200); `property var memState` (Task 1 state); RAM figure and label coloured
    `Theme.warn` (level 1) or `Theme.bad` (level 2); the meminfo path is `Quickshell.env("QUICKDOCK_MEMINFO") ||
    "/proc/meminfo"` (test seam). On a level rise that `shouldNotify` allows: run `apps` once, notify with the top row,
    write `sysstats-warned.json`. `action(arg)` for tests: `toggle`.
  - `Popover` about 420 px wide holding `SysPanel { host: w }`; `apps` runs every 2 s while `pop.open`, with `--self`
    from the dock's `/proc/self/cgroup`.
  - `SysPanel.qml`: RAM line and bar (`used` / `cache` / `free`), Swap line and bar (hidden when `swapTotal` is 0),
    the history graph (CPU and RAM), `Segmented` `Memory` / `CPU`, up to 8 rows (icon and name from
    the entry whose command's program matches `exec` (the program the user launched wins), else
    `DesktopEntries.byId(desktop)`, else `name`; RAM in GB with one decimal, CPU %), `Lower`/`Restore` and
    `Close`/`Close?` per the row's booleans, then `Other`. Rows whose resolved desktop entry is the same merge. After
    the second click `Close?` stays disabled until the row goes; a failed action shows `Couldn't close` or
    `Couldn't change` in place of its button until the next refresh.
  - README row: `` | `sysstats` | CPU/RAM with sparkline; click for memory by app, Close and Lower | | ``.

- [ ] **Step 1: Write the VM check script**

`tests/vm/sysstats.sh` (same shape as other VM scripts: stops the VM's dock the safe way, gives `config/dock.json` a bar
with only `sysstats` under a `mktemp` copy that is put back, starts the dock with `QUICKDOCK_MEMINFO` pointing at a file
the script writes and a `notify-send` stub first in PATH that logs its arguments, stops the dock at the end, checks the
log). Cases, PASS/FAIL each:
- "opens": `action sysstats toggle` → the dropdown appears (screenshot diff) and lists a test app started with
  `systemd-run --user --scope --unit=app-sysstatstest-1.scope python3 -c '<hold 200 MB, sleep>'` (tesseract reads
  `sysstatstest`).
- "lower and restore": click `Lower` on that row → `systemctl --user show -p CPUWeight app-sysstatstest-1.scope` = 10;
  `Restore` → back to the default.
- "close needs two clicks": one click → the scope still runs; second click → the scope is gone within 5 s.
- "amber": write a meminfo with 12 % available and swap 60 % used → within 4 s the tile's RAM figure is amber
  (crop compare), one `notify-send` line with `Memory low`.
- "red": 8 % available, swap 85 % → red, a second notification `Memory almost full`.
- "quiet after restart": restart the dock with the same meminfo → no new notification.
- "no swap": `SwapTotal: 0` → the dropdown has no Swap bar.
- "helper fails": make `sysstats.py` unreadable for a moment (or a python3 stub that exits 1 for it) → one
  `Couldn't read apps` row, the RAM bar still there. (Review Focus)

- [ ] **Step 2: Run it and see it fail**

Run: `vm sync && bash tests/vm/sysstats.sh`
Expected: FAIL lines (the tile isn't clickable yet).

- [ ] **Step 3: Implement `Widget.qml`, `SysPanel.qml`, the manifest and the README row**

- [ ] **Step 4: Run all checks and see them pass**

Run: `vm sync && bash tests/vm/sysstats.sh && python3 -m unittest discover -s tests/py && node --test tests/js/*.test.mjs`
Expected: all PASS, log clean; a screenshot of the open dropdown matches the spec's sketch.

- [ ] **Step 5: Commit**

```bash
git add widgets/sysstats tests/vm/sysstats.sh README.md
git commit -m "sysstats: click for memory by app, and warnings when memory runs low"
```
