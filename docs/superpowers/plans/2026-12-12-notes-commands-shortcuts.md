# Notes widget: Commands and Shortcuts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The notes dropdown gets two more views, Commands and Shortcuts. They are stored in two Markdown files that the
user can also edit by hand, and the Terminal button opens a terminal with the command typed in but not run.

**Architecture:**
- **Helper:** one stdlib helper, `widgets/notes/lists.py`, parses both files and makes every edit. An edit changes only
  the lines of the edited item, under a lock, to the file as it is on disk at that moment.
- **Store:** `ListStore.qml` (one per kind, held by `NotesCore`) runs the helper and holds the items.
- **Views:** `CommandsPane.qml` and `ShortcutsPane.qml` show the items. `ViewSwitch.qml` switches between the three
  views in the dropdown.
- **Terminal:** the button runs `bash --rcfile term-rc.sh -i -s <file>`. The rc file reads the command from a 0600 file
  and types it in at a real interactive prompt through `bind -x` and a cursor-report request (`\e[5n`). A test on the VM
  showed this works for one line and for several lines (`read -e -i` fails on several lines).

**Tech Stack:** Quickshell 0.3.0 QML (Qt 6.10), Python 3 stdlib, bash, node:test, the test VM (foot, wtype, ydotool,
tesseract on the desktop).

**Spec:** `docs/superpowers/specs/2026-12-12-notes-commands-shortcuts-design.md`, with its mockup
`docs/superpowers/specs/2026-12-12-notes-commands-shortcuts-mockup.html`.

## Global Constraints

### UI copy
- Labels only: no helper text and no success messages. The Copy icon turning into a check for about 1.2 s is the only
  confirmation.
- Error texts are exactly:
  - "Couldn't save"
  - "Changed elsewhere"
  - "Read-only"
  - "Couldn't read commands.md" or "Couldn't read shortcuts.md" (the file's base name)
  - "No terminal found"
- Placeholders are exactly: "Search", "Name", "Command", "Explanation", "Super + Shift + N", "Action", "Section".
- Switch names: "Notes", "Commands", "Shortcuts". Icons: `sticky_note_2`, `terminal`, `keyboard`.

### Manifest and README
- The manifest version goes to `0.3.0`.
- New options, in the manifest's `{ key, type, label, default?, placeholder? }` form:

  | Key | Type | Label | Default or placeholder |
  |---|---|---|---|
  | `commandsFile` | path | Commands file | default `~/.local/share/quickdock/commands.md` |
  | `shortcutsFile` | path | Shortcuts file | default `~/.local/share/quickdock/shortcuts.md` |
  | `terminal` | text | Terminal | placeholder `ghostty -e` |

- The README row for `notes` mentions commands and shortcuts.

### Launching
- Apps start only through `Dock.launch`.
- `wl-copy` runs as a `Process` with `command: Dock.scoped(["wl-copy"])`, with the text on stdin, as in
  `NoteEditor.qml`.

### Privacy and secrets
- Command text never goes into argv, so it never reaches the journal or `ps`. It reaches the helper as one JSON line on
  stdin.
- The staged file has mode 0600 and its folder mode 0700.
- None of the user's commands, shortcuts or paths go into the repo or into commit messages. Test data is made up.
- No VM helper path, host or IP goes into repo files. Test scripts take `VM=<helper>`.

### Limits
- Files over 1 MB (1048576 bytes) are never written.
- Created files get mode 0600, and created folders mode 0700.

### QML
- The Qt 6.10 crash: never add and delete keys again and again on one long-lived JS object. Use `Map`, `Set` or fresh
  objects.
- `//` comments out the rest of the line, so a comment never sits mid-line before more properties.
- New QML types are registered in `widgets/notes/qmldir`.

### Testing and git
- Python tests run with `python3 -m unittest discover -s tests/py -v`, and JS tests with
  `node --test tests/js/*.test.mjs`.
- VM suites run only on the test VM, after `vm sync`.
- Commit only on the `notes-commands` branch.
- Never stage `widgets/peripherals/periph.py`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Awkward command text:** quotes, `$`, backslashes, tabs, a trailing newline or 5 KB of text. The command must appear
   at the prompt exactly as stored and run only on Enter. Task 3 tests this.
2. **Text that looks like Markdown structure:** an explanation or a name with lines such as `## x`, a ``` or ~~~ fence
   line, or `- a: b`. It must be written so the file reads back as the same items. Task 2 tests this.
3. **Empty or blank fields:**
   - an empty or blank command, or a shortcut with empty keys or an empty action, can't be saved;
   - a name with a newline becomes one line;
   - an empty name becomes the command's first line.

   Task 2 tests the helper and Tasks 7 and 8 the Done button.
4. **CRLF, no newline at the end, or a UTF-8 BOM:** an edit keeps the line endings and the BOM, and the BOM is never part
   of the first heading. Tasks 1 and 2 test this.
5. **Untidy shortcut text:**
   - keys typed as `Ctrl+Alt+Del` or `Super + Shift+N` split into the same keycaps;
   - an action holding `: ` stays whole;
   - keys holding `: ` are refused.

   Tasks 1 and 2 test this.

---

### Task 1: `lists.py read`: parse both formats

**Files:**
- Create: `widgets/notes/lists.py`
- Test: `tests/py/test_lists.py`

**Interfaces:**
- Produces: `python3 -I lists.py read <kind> <file>`, where `kind` is `commands` or `shortcuts`.
  - Success: `{"ok": true, "hash": <md5 hex of the bytes, or null when missing>, "items": [...], "sections": [...]}`
  - Failure: `{"ok": false, "error": "not-a-file" | "not-utf8" | "too-big" | "io"}`
  - A **commands** item is `{"name", "command", "explanation", "raw", "at"}`. `sections` is `[]`.
  - A **shortcuts** item is `{"section", "keys", "combos": [[str]], "action", "raw", "at"}`. `sections` lists the
    heading names in file order, with `""` first when shortcuts stand before the first heading.
  - `raw`: the exact text of the item, CRLF included:
    - for a command, from its heading line up to the next `## ` heading or the end of the file;
    - for a shortcut, its own line.
  - `at`: the item's first line number, counting from 0. A BOM is not part of line 0's text.
- Produces for Task 2, module level in `lists.py`:
  - `parse(kind: str, text: str) -> dict`, returning the `items` and `sections` above;
  - `spans(text: str) -> list[tuple[int, int]]`, returning `(first line, end line)` for every `## ` section of a
    commands file, also those with no fence.

- [ ] **Step 1: Write the failing tests**

  In `tests/py/test_lists.py`, model the class on `tests/py/test_notes.py`: a temp dir that is also HOME, and a
  `cli(*args, stdin=None)` that runs `python3 -I widgets/notes/lists.py`.

  ```python
  CMDS = "# Commands\n\n## Forward a port\n\n```sh\nssh -L 9000:localhost:3000 myserver\n```\n\nThen open http://localhost:9000\n\n## No fence here\n\njust text\n\n## Two lines\n\nabove\n\n~~~bash\ncd /tmp &&\n  ls\n~~~\nbelow\n"
  def test_commands_parse(self):
      o = self.read("commands", CMDS)
      self.assertEqual([i["name"] for i in o["items"]], ["Forward a port", "Two lines"])  # no fence: not shown
      self.assertEqual(o["items"][0]["command"], "ssh -L 9000:localhost:3000 myserver")
      self.assertEqual(o["items"][0]["explanation"], "Then open http://localhost:9000")
      self.assertEqual(o["items"][1]["command"], "cd /tmp &&\n  ls")
      self.assertEqual(o["items"][1]["explanation"], "above\n\nbelow")
      self.assertEqual(o["items"][0]["at"], 2)
      self.assertTrue(o["items"][0]["raw"].startswith("## Forward a port\n") and o["items"][0]["raw"].endswith("9000\n\n"))
  def test_heading_inside_fence_is_not_an_item(self): ...  # "```\n## not a heading\n```" stays in the command
  def test_explanation_escapes_read_back(self): ...        # explanation line "\\## x" reads as "## x"; "\\```" as "```"
  def test_crlf_bom_no_final_newline(self): ...            # "﻿## A\r\n\r\n```\r\nx\r\n```" -> name "A", command "x", raw keeps \r\n
  SC = "- Super + Space: App launcher\n\n## Windows\n\n- Super + Q: Close window\n* `Ctrl+Alt+Del`, Super + M: Task manager\n- Super + Shift+N: Notes: quick\nnot a shortcut\n## Empty\n"
  def test_shortcuts_parse(self):
      o = self.read("shortcuts", SC)
      self.assertEqual(o["sections"], ["", "Windows", "Empty"])
      tm = o["items"][2]
      self.assertEqual((tm["section"], tm["combos"], tm["action"]), ("Windows", [["Ctrl", "Alt", "Del"], ["Super", "M"]], "Task manager"))
      self.assertEqual(o["items"][3]["combos"], [["Super", "Shift", "N"]])
      self.assertEqual(o["items"][3]["action"], "Notes: quick")     # split at the first ": "
      self.assertEqual(len(o["items"]), 4)                          # "not a shortcut" kept, not shown
  def test_missing_file_is_empty(self): ...                         # ok, hash null, items []
  def test_refuses_link_dir_big_and_bad_utf8(self): ...             # not-a-file (symlink, directory), too-big (1048577 bytes), not-utf8
  ```

- [ ] **Step 2: Run them and check they fail**

  Run: `python3 -m unittest tests.py.test_lists -v` from the repo root, or `discover -s tests/py -p 'test_lists.py'`.
  Expected: FAIL or ERROR, because `lists.py` doesn't exist.

- [ ] **Step 3: Write `parse`, `spans` and `cmd_read` in `widgets/notes/lists.py`**

  - Stdlib only. The docstring lists the CLI, as `notes.py`'s does.
  - Fences follow CommonMark:
    - an opener is three or more backticks or tildes, indented 0 to 3 spaces;
    - a closer uses the same character, at least as many, and nothing else on the line.
  - Inside a fence, no line is a heading.
  - The explanation is every line of the item that is neither the heading nor the first fenced block. Trim its blank
    lines at both ends, and drop one leading `\` before `#`, ```` ``` ```` or `~~~`.
  - **Keys:**
    - strip the backticks;
    - split on `, `;
    - split each combination on `+` and trim each key;
    - drop empty keys.
  - Read the file with `O_NOFOLLOW`. Anything but a regular file is `not-a-file`.

- [ ] **Step 4: Run the tests and check they pass**

  Run: as in Step 2. Expected: all `test_lists` tests pass.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/lists.py tests/py/test_lists.py
  git commit -m "notes: lists.py reads commands and shortcuts files"
  ```

### Task 2: `lists.py add | update | delete`

**Files:**
- Modify: `widgets/notes/lists.py`
- Test: `tests/py/test_lists.py`

**Interfaces:**
- Consumes: `parse` and `spans` (Task 1).
- Produces:
  - `python3 -I lists.py add <kind> <file>` with stdin `{"item": {...}}`;
  - `update <kind> <file>` with stdin `{"raw", "at", "item"}`;
  - `delete <kind> <file>` with stdin `{"raw", "at"}`.
  - The item fields are `name`, `command`, `explanation` for commands, and `section`, `keys`, `action` for shortcuts.
  - Success is `{"ok": true}`.
  - Errors are `"changed"`, `"read-only"`, `"not-a-file"`, `"not-utf8"`, `"too-big"`, `"bad-item"` and `"io"`.

- [ ] **Step 1: Write the failing tests**

  Every test checks the whole file's bytes after the edit.

  ```python
  def test_add_command_goes_first_after_preamble(self):
      self.put("c.md", "# Commands\n\n## Old\n\n```sh\nold\n```\n")
      self.ok("add", "commands", {"item": {"name": "New", "command": "echo hi", "explanation": "says hi"}})
      self.assertEqual(self.get("c.md"), "# Commands\n\n## New\n\n```sh\necho hi\n```\n\nsays hi\n\n## Old\n\n```sh\nold\n```\n")
  def test_add_creates_file_and_folder_private(self): ...   # missing parent: folder 0700, file 0600, text "## A\n\n```sh\nx\n```\n"
  def test_update_touches_only_that_item(self): ...         # hand-written neighbours, odd spacing, `* ` bullets: byte for byte
  def test_update_rewrites_hand_item_in_widget_form(self):  # "## T\n\nabove\n\n~~~bash\nx\n~~~\nbelow\n" + new name
      ...  # -> "## T2\n\n```sh\nx\n```\n\nabove\n\nbelow\n"
  def test_changed_when_item_differs(self): ...             # raw no longer in file -> {"ok": false, "error": "changed"}, file untouched
  def test_identical_items_nearest_at_wins(self): ...       # two equal raws at lines 2 and 20, at=19 -> the second changes
  def test_markdown_lookalikes_round_trip(self):            # Review Focus 2
      item = {"name": "## sneaky", "command": "```\n## in\n```", "explanation": "## x\n```\n~~~\n- a: b"}
      ...  # add, then read: one item, fields equal (name "## sneaky", explanation as given), the fence is 4 backticks
  def test_blank_fields(self): ...                          # Review Focus 3: command "  " -> bad-item; name "a\nb" -> "a b"; name "" -> first command line
  def test_crlf_and_bom_kept(self): ...                     # Review Focus 4: CRLF file stays CRLF everywhere, BOM stays first
  def test_shortcut_add_update_move_delete(self):
      self.put("s.md", "## Windows\n\n- Super + Q: Close\n\n## Apps\n\n- Super + T: Terminal\n")
      # add {"section": "Windows", "keys": "Super + W", "action": "Group"} -> after "- Super + Q: Close\n"
      # add to "Media" (new) -> file ends "\n## Media\n\n- XF86AudioPlay: Play\n"
      # update Close's line with section "Apps" -> line removed from Windows, appended after "- Super + T: Terminal\n"
      # delete the last item of Apps -> heading stays
  def test_shortcut_keys_with_colon_space_refused(self): ...  # Review Focus 5: "Super + :: x" -> bad-item; empty keys or action -> bad-item
  def test_read_only_and_mode_kept(self): ...               # 0444 file -> read-only; a 0640 file stays 0640 after update
  def test_lock_serialises(self): ...                       # holding the lock in the test (fcntl.flock) delays add until it is released
  ```

- [ ] **Step 2: Run them and check they fail**

  Run: `python3 -m unittest discover -s tests/py -p 'test_lists.py' -v`. Expected: the new tests fail with an unknown
  command.

- [ ] **Step 3: Write the edits**

  **Command items as the widget writes them:**
  - the form is `## <name>\n\n<fence>sh\n<command>\n<fence>\n`, followed by `\n<explanation>\n` when there is one;
  - the fence is backticks, one longer than the longest run of backticks in the command, and at least 3;
  - an explanation line starting (after up to 3 spaces) with `#`, ```` ``` ```` or `~~~` gets a leading `\`;
  - newlines in the name become spaces, and the name is trimmed. An empty name becomes the command's first non-blank
    line, cut to 80 characters;
  - a command that is blank after trimming is `bad-item`, and so is any shortcut with blank keys or a blank action;
  - the trailing newline of the command is trimmed.

  **Shortcut lines:** `- <keys>: <action>`. Newlines become spaces and both parts are trimmed. Keys containing `: ` are
  `bad-item`.

  **Placement:**
  - A replaced span keeps its original trailing blank lines.
  - A new command goes just before the first `## ` heading. The text before it is kept, and gets a separating blank line
    when it isn't blank and doesn't already end in one. The new item ends with one blank line when another item
    follows.
  - A new shortcut goes after the last shortcut line of its section, or right after the heading and one blank line when
    the section has none.
  - A new section goes at the end of the file: `\n## <name>\n\n<line>\n`, starting with a single newline when the file
    already ends in a blank line.
  - Section `""` means the part before the first heading.
  - Line endings follow the file's first line ending, LF when there is none.

  **Locking:** `fcntl.flock` on `$XDG_RUNTIME_DIR/quickdock/lists/<md5 of the absolute path>.lock`. The folder gets mode
  0700. Without `XDG_RUNTIME_DIR`, use `~/.local/state/quickdock/lists`.

  **Writing:**
  - Under the lock, read the file again, find the item (equal `raw`, the nearest `at` among several), and build the new
    text.
  - Write a temp file `.<name>.<random>.tmp` in the same folder, `fchmod` it to the old mode (0600 for a new file),
    fsync it and `os.replace` it.
  - `os.access(W_OK)` fails → `read-only`. Any other OSError → `io`.

- [ ] **Step 4: Run all the Python tests and check they pass**

  Run: `python3 -m unittest discover -s tests/py -v`. Expected: all pass, including the notes tests.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/lists.py tests/py/test_lists.py
  git commit -m "notes: lists.py edits one item at a time and keeps the rest of the file"
  ```

### Task 3: Terminal: `lists.py stage` and `term-rc.sh`

**Files:**
- Create: `widgets/notes/term-rc.sh`
- Modify: `widgets/notes/lists.py`
- Test: `tests/py/test_lists.py`

**Interfaces:**
- Produces: `python3 -I lists.py stage` with stdin `{"command": str, "terminal": str}`.
  - Success: `{"ok": true, "argv": [*prefix, "bash", "--rcfile", <abs path of term-rc.sh>, "-i", "-s", <staged file>]}`.
  - Failure: `{"ok": false, "error": "no-terminal" | "io"}`.
- `prefix`: `shlex.split(terminal)` when `terminal` isn't blank. Otherwise the first program on PATH of:

  | Program | Prefix |
  |---|---|
  | `xdg-terminal-exec` | `["xdg-terminal-exec"]` |
  | `ghostty` | `["ghostty", "-e"]` |
  | `kitty` | `["kitty"]` |
  | `foot` | `["foot"]` |
  | `alacritty` | `["alacritty", "-e"]` |
  | `wezterm` | `["wezterm", "start", "--"]` |
  | `konsole` | `["konsole", "-e"]` |
  | `gnome-terminal` | `["gnome-terminal", "--"]` |
  | `xterm` | `["xterm", "-e"]` |

  A non-blank `terminal` whose first word isn't on PATH is `no-terminal`.
- The staged file is a new random name in `$XDG_RUNTIME_DIR/quickdock/commands/`, with mode 0600 in a folder with mode
  0700. Without `XDG_RUNTIME_DIR` it goes in `~/.local/state/quickdock/commands/`. Each `stage` first removes files there
  older than 60 s.

- [ ] **Step 1: Write the failing tests**

  ```python
  def test_stage_private_file_and_argv(self): ...      # file mode 0600, dir 0700, content == command, argv ends with
                                                       # ["bash", "--rcfile", <repo>/widgets/notes/term-rc.sh, "-i", "-s", path]
  def test_stage_terminal_option_and_detection(self): ...  # terminal "foot --app-id x" -> prefix ["foot","--app-id","x"];
                                                           # "" with PATH holding only a stub "kitty" -> ["kitty"]; empty PATH -> no-terminal
  def test_stage_removes_old_files(self): ...          # a file with mtime 61 s ago is gone, one 10 s old stays
  def test_term_rc_types_in_without_running(self):     # Review Focus 1; the pty harness below, HOME = temp dir
      for cmd in ['touch M1; echo "it ran $((1+1))"', 'touch M2 &&\n  echo two', 'printf "%s\\n" "a\\"b" \'$HOME\' \\\\\tx; touch M3']:
          ...  # no Enter for 1.5 s: marker absent and the command's first line is in the pty output;
               # after "\r": marker exists; the staged file is gone either way
  ```

  The pty harness is the one that passed on the VM:
  - `pty.fork()` runs `bash --rcfile term-rc.sh -i -s <file>`;
  - when the output contains `\x1b[5n`, the harness writes `\x1b[0n` back, as a terminal would;
  - it reads for 1.5 s, then sends the keys;
  - the child runs with `env={"HOME": tmp, "PATH": os.environ["PATH"], "TERM": "xterm"}` and the temp dir as its
    working directory.

  Mark it to be skipped where `bash` is missing.

- [ ] **Step 2: Run them and check they fail**

  Run: `python3 -m unittest discover -s tests/py -p 'test_lists.py' -v`. Expected: `stage` fails with an unknown command,
  and `term-rc.sh` is missing.

- [ ] **Step 3: Write `cmd_stage` and `widgets/notes/term-rc.sh`**

  `term-rc.sh` is fixed text that never contains a command. This is what was verified:

  ```bash
  # Typed-in command for the notes widget's Terminal button: bash --rcfile term-rc.sh -i -s <file>
  [ -f ~/.bashrc ] && . ~/.bashrc
  __qd_cmd=$(<"$1"); rm -f -- "$1"
  __qd_put() { READLINE_LINE=$__qd_cmd; READLINE_POINT=${#READLINE_LINE}; bind -r '\e[0n'; unset -f __qd_put; unset __qd_cmd; }
  bind -x '"\e[0n": __qd_put'
  printf '\e[5n'
  set --
  ```

  Comments in it explain the trick: the terminal answers the cursor-report request, and the `bind -x` macro on that
  answer puts the command on the first prompt's line.

- [ ] **Step 4: Run the tests and check they pass**

  Run: `python3 -m unittest discover -s tests/py -v`. Expected: all pass.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/lists.py widgets/notes/term-rc.sh tests/py/test_lists.py
  git commit -m "notes: the Terminal button's command goes in through a private file and appears typed in"
  ```

### Task 4: `lists.js`: search and sections

**Files:**
- Create: `widgets/notes/lists.js` (`.pragma library`)
- Test: `tests/js/lists.test.mjs`

**Interfaces:**
- `matches(item: object, query: string, kind: string) -> bool`
  - Every word of the query, ignoring case, must appear somewhere.
  - Commands look in `name`, `command` and `explanation`. Shortcuts look in `keys`, every key of `combos` and `action`.
  - An empty query matches everything.
- `filtered(items: array, query: string, kind: string) -> array`
- `grouped(items: array, sections: array, query: string) -> array` of `{name, items}`
  - The order is that of `sections`.
  - Sections with no matching item are left out.

- [ ] **Step 1: Write the failing tests**

  ```js
  const L = load("widgets/notes/lists.js");
  test("all words, any case, any field", () => {
    const c = { name: "Forward a port", command: "ssh -L 9000:localhost:3000 myserver", explanation: "Then open it" };
    assert.equal(L.matches(c, "SSH open", "commands"), true);
    assert.equal(L.matches(c, "ssh docker", "commands"), false);
    assert.equal(L.matches(c, "  ", "commands"), true);
  });
  test("shortcuts match keys or action", () => { /* {keys:"Super + Q", combos:[["Super","Q"]], action:"Close"}: "super q" true, "close" true, "ctrl" false */ });
  test("grouped hides empty sections, keeps section order", () => { /* sections ["", "Windows", "Empty"] -> names ["", "Windows"] for "", only "Windows" for "close" */ });
  ```

- [ ] **Step 2: Run and check they fail**

  Run: `node --test tests/js/lists.test.mjs`. Expected: fail, because the file is missing.

- [ ] **Step 3: Write the three functions in `widgets/notes/lists.js`**

- [ ] **Step 4: Run all JS tests and check they pass**

  Run: `node --test tests/js/*.test.mjs`. Expected: all pass.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/lists.js tests/js/lists.test.mjs
  git commit -m "notes: search and sections for commands and shortcuts"
  ```

### Task 5: `ListStore.qml`, the options and the store in `NotesCore`

**Files:**
- Create: `widgets/notes/ListStore.qml`
- Modify: `widgets/notes/NotesCore.qml`, `widgets/notes/qmldir`, `widgets/notes/manifest.json`, `README.md`

**Interfaces:**
- Consumes: the `lists.py` commands (Tasks 1 to 3).
- Produces `ListStore`:
  - **Properties:** `string kind`, `string file` (expanded, `""` until started), `var items`, `var sections`,
    `string error`, `bool loaded`.
  - **Functions:**
    - `reload()`
    - `add(item, cb)`, `update(old, item, cb)` and `remove(old, cb)`, where `old` is a read item (its `raw` and `at` are
      sent) and `cb(ok: bool)`
    - `terminal(command: string)`
    - `copy(command: string, cb)`, where `cb()` runs once `wl-copy` exits with 0
  - **Error mapping:**
    - `changed` → "Changed elsewhere", then `reload()`
    - `read-only` → "Read-only"
    - on read, `not-a-file`, `not-utf8`, `too-big` and `io` → "Couldn't read " + the base name
    - any other write failure → "Couldn't save"
    - stage's `no-terminal` → "No terminal found"
  - **Clearing:** the error clears on the next successful call.
  - **Order:** edits run one at a time, in a queue as `NotesStore`'s `d.queue` does.
  - **Reloads:** `reload()` runs when `file` changes and when a `FileView` with `watchChanges: true` and
    `printErrors: false` on `file` reports a change.
- Produces in `NotesCore`:
  - `readonly property alias commands` and `readonly property alias shortcuts`, both `ListStore`s;
  - their files come from the `commandsFile` and `shortcutsFile` options through `expand()`, with the spec's defaults;
  - `readonly property string terminalCmd: config.terminal || ""`;
  - `readonly property string view`: `config.view` if it is `"notes"`, `"commands"` or `"shortcuts"`, else `"notes"`;
  - `function setView(v)`, which calls `Dock.saveWidget(instanceId, { view: v })`, as pins are saved;
  - `action("view <name>")`.
- Command text goes to `stage` only on stdin, with `{command, terminal: core.terminalCmd}`. Its `argv` goes to
  `Dock.launch(argv, core.home)`, so the terminal starts in the home folder.

- [ ] **Step 1: Write the store, the core properties, the qmldir line, the manifest options (version 0.3.0) and the
  README row**

  The `copy` Process is the `copier` component pattern from `NoteEditor.qml`.

- [ ] **Step 2: Load it standalone and check for errors**

  On the VM, after `vm sync`, start the dock as `tests/vm/notes-dropdown.sh` does, then run:

  ```
  Q action notes "view commands"
  grep -iE "error|warn.*notes|ReferenceError|TypeError|not a type" ~/dock.log
  ```

  Expected: no lines from `widgets/notes`, and `widgetConfig.notes.view` in the VM's `dock.json` is `"commands"`.

- [ ] **Step 3: Commit**

  ```bash
  git add widgets/notes/ListStore.qml widgets/notes/NotesCore.qml widgets/notes/qmldir widgets/notes/manifest.json README.md
  git commit -m "notes: a store per list, the view kept in widgetConfig, three options"
  ```

### Task 6: `ViewSwitch` and the three views in the dropdown

**Files:**
- Create: `widgets/notes/ViewSwitch.qml`, `tests/vm/notes-lists.sh`
- Modify: `widgets/notes/Widget.qml`, `widgets/notes/NotesPane.qml`, `widgets/notes/qmldir`

**Interfaces:**
- Consumes: `core.view`, `core.setView` (Task 5).
- Produces:
  - **`ViewSwitch`:** `property string current`, `signal picked(string v)`.
    - It sits at x 12, y 13, width 180, height 30, with radius 15.
    - The selected segment is wider (the mockup's flex 2.3 to 1), has an accent background and shows its icon and its
      name.
    - The other segments show their icon only, in `textDim`.
  - **`NotesPane`:** `property int listTop: 0`. The search field's y is `pad + listTop`, and the list follows it.
    `Widget.qml` sets `listTop: 40`. `NotesWindow` leaves it at 0.
  - **`Widget.qml`:**
    - only the pane of `core.view` is visible;
    - a pane, when it becomes visible, reloads its store (Commands and Shortcuts) and takes focus: the editor for notes,
      the Search field for the others;
    - `flip()` focuses the current view's pane in the same way.
- `tests/vm/notes-lists.sh`:
  - its structure, stop and start helpers, `$pre`, `r`, `rq`, `pass`, `fail` and cleanup are copied from
    `tests/vm/notes-dropdown.sh`, without the Anytype and headless-output parts;
  - a bar with only the notes tile;
  - `widgetConfig.notes` set to `{ "commandsFile": "$HOME/.cache/qd-lists/commands.md", "shortcutsFile": "$HOME/.cache/qd-lists/shortcuts.md" }`;
  - made-up files.
  - The dropdown is found with the screenshot diff and read with tesseract, as in `notes-dropdown.sh`.

- [ ] **Step 1: Write the first cases of `tests/vm/notes-lists.sh`**

  - **"switch":** `Q action notes "view commands"` and `Q toggle notes`. OCR of the top left reads `Commands`, and the
    top row has `Search`.
  - **"view kept":** stop the dock, start it again and `Q toggle notes`. It still reads `Commands`.
  - **"notes view":** `view notes`. The OCR has `Search` below the switch and the note list under it.

- [ ] **Step 2: Run on the VM and check they fail**

  Run: `vm sync && VM=<helper> tests/vm/notes-lists.sh`. Expected: FAIL on "switch".

- [ ] **Step 3: Write `ViewSwitch.qml`, the `listTop` property and the hosting in `Widget.qml`**

- [ ] **Step 4: Run the new suite and the notes suites and check they pass**

  Run: `tests/vm/notes-lists.sh`, `tests/vm/notes-dropdown.sh`, `tests/vm/notes-editor.sh` and
  `tests/vm/notes-buffer.sh`.

  Expected: every case PASS (dropdown 58, editor 27, buffer 43), with no QML errors in the log check.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/ViewSwitch.qml widgets/notes/Widget.qml widgets/notes/NotesPane.qml widgets/notes/qmldir tests/vm/notes-lists.sh
  git commit -m "notes: a switch between Notes, Commands and Shortcuts"
  ```

### Task 7: `CommandsPane`

**Files:**
- Create: `widgets/notes/CommandsPane.qml`
- Modify: `widgets/notes/Widget.qml`, `widgets/notes/qmldir`, `tests/vm/notes-lists.sh`

**Interfaces:**
- Consumes: `ListStore` (Task 5), `L.filtered` (Task 4).
- Produces: `CommandsPane { property ListStore store; function focusSearch() }`.

**Layout and behaviour:** the mockup's Commands frame.
- **Top row:** the Search field at x 204, width 386, and + at the right.
- **Rows:** about 72 px high, with three lines: the name, a monospace chip with `$ ` before the command, and the
  explanation in one dim line. Both the chip and the explanation end in an ellipsis when cut off.
- **Selection:** the selected row has an accent tint and shows Terminal (a primary `PillButton` with the `terminal`
  icon), a Copy `IconButton` (`content_copy`, then `check` for 1.2 s) and an Edit `IconButton` (`edit`). The hovered row
  shows the same, with Terminal not primary.
- **Keys:**
  - Up and Down move the selection;
  - Enter is Terminal;
  - Ctrl+Enter is Copy;
  - Esc clears the search, and when the search is empty the key is not accepted, as in `NotesPane`'s search.
- **Edit row:** replaces the row in place, and + puts one at the top of the list.
  - Fields: Name, a Command `TextEdit` in monospace and an Explanation `TextEdit`.
  - Buttons: Delete (a second click within 3 s reads "Delete?", as in notes) and Done.
  - Done is disabled while the command is blank. Done with nothing changed closes the row without a call.
  - Ctrl+Enter is Done and Esc cancels.
  - **After `changed`:** the row stays open with the typed text, and Done then calls `add`.
- **Errors:** `store.error` in red at y 46, below the top row, in 11 px, as `NotesPane`'s `errorLine`.

- [ ] **Step 1: Add the commands cases to `tests/vm/notes-lists.sh`**

  The files are made up. `commands.md` starts with two commands, "List files" (`ls -la`) and "Marker"
  (`touch $HOME/.cache/qd-lists/ran`).
  - **"commands list":** the OCR has both names and `ls -la`.
  - **"search":** type `mark`. Only "Marker" remains.
  - **"terminal typed, not run":**
    - select "Marker" and press Enter;
    - a `foot` client appears (`hyprctl clients -j`);
    - after 2 s, `~/.cache/qd-lists/ran` is absent, and the OCR of the foot window has `touch`;
    - `wtype -k Return`, and then the file exists;
    - close the foot window.
  - **"copy":** click Copy on "List files". `wl-paste` gives `ls -la`.
  - **"add":** click +, type Name `Echo`, Tab, Command `echo hi`, Ctrl+Enter. The file's first item is `## Echo` with
    `echo hi`.
  - **"edit":** pencil on "Echo", change the name to `Echo 2`, Done. The file has `## Echo 2`, and its other bytes are
    as before.
  - **"hand edit shows":** append `## Hand\n\n```sh\nuptime\n```\n` to the file on the VM. Within 2 s the OCR has `Hand`.
  - **"changed elsewhere":**
    - open the edit row on "Hand";
    - change the file's `uptime` to `uptime -p` behind it;
    - Done. The red "Changed elsewhere" shows;
    - Done again. The file holds both items.
  - **"delete":** Delete twice on "Echo 2". It is gone from the file.

- [ ] **Step 2: Run them and check they fail**

  Run: `tests/vm/notes-lists.sh`. Expected: FAIL from "commands list" on.

- [ ] **Step 3: Write `CommandsPane.qml` and host it in `Widget.qml`**

- [ ] **Step 4: Run the suite and check it passes**

  Run: `tests/vm/notes-lists.sh`. Expected: every case PASS, and a clean log check.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/CommandsPane.qml widgets/notes/Widget.qml widgets/notes/qmldir tests/vm/notes-lists.sh
  git commit -m "notes: Commands view with Terminal, Copy and editing in place"
  ```

### Task 8: `ShortcutsPane`

**Files:**
- Create: `widgets/notes/ShortcutsPane.qml`
- Modify: `widgets/notes/Widget.qml`, `widgets/notes/qmldir`, `tests/vm/notes-lists.sh`

**Interfaces:**
- Consumes: `ListStore` (Task 5), `L.grouped` (Task 4).
- Produces: `ShortcutsPane { property ListStore store; function focusSearch() }`.

**Layout and behaviour:** the mockup's Shortcuts frame.
- **Top row:** the Search field at x 204, width 386, and + at the right (the mockup's Search runs to the edge, but it
  needs room for +).
- **Section headers:** 10 px, letter spacing 1.2, DemiBold, `textDim`, upper case as shown, like the ANYTYPE header.
- **Rows:** 30 px. Keycaps sit in a 230 px column: 11 px, a 1 px border of `text` at 0.22 alpha with a 2 px bottom
  border, radius 5. Combinations are joined by a dim "or". The action follows in 12.5 px, and a hovered row shows Edit.
- **Edit row:** the fields Keys (placeholder `Super + Shift + N`), Action and Section, plus Delete and Done.
  - Section starts as the row's own section, or for + as the first item of `sections`, `""` included.
  - Done is disabled while the keys or the action are blank, or while the keys contain `: `.
  - The keys, Esc, Ctrl+Enter and `changed` work as in `CommandsPane`.

- [ ] **Step 1: Add the shortcuts cases to `tests/vm/notes-lists.sh`**

  `shortcuts.md` holds sections Windows (`Super + Q: Close window`, `Ctrl+Alt+Del, Super + M: Task manager`) and Apps
  (`Super + T: Terminal`).
  - **"sections and keycaps":** the OCR has `WINDOWS`, `APPS`, `Super`, `Task manager` and `or`.
  - **"search shortcuts":** type `task`. `APPS` is gone and `Task manager` stays.
  - **"add shortcut":** +, Keys `Super + B`, Action `Browser`, Section `Apps`, Done. The file has `- Super + B: Browser`
    after `- Super + T: Terminal`.
  - **"move section":** edit `Browser`, set Section to `Web`, Done. The file ends with `## Web\n\n- Super + B: Browser\n`.

- [ ] **Step 2: Run them and check they fail**

  Run: `tests/vm/notes-lists.sh`. Expected: FAIL from "sections and keycaps" on.

- [ ] **Step 3: Write `ShortcutsPane.qml` and host it in `Widget.qml`**

- [ ] **Step 4: Run every suite and check they pass**

  Run:
  - Python: `python3 -m unittest discover -s tests/py -v`
  - JS: `node --test tests/js/*.test.mjs`
  - VM: `notes-lists.sh`, `notes-dropdown.sh`, `notes-editor.sh` and `notes-buffer.sh`

  Expected: everything passes.

- [ ] **Step 5: Commit**

  ```bash
  git add widgets/notes/ShortcutsPane.qml widgets/notes/Widget.qml widgets/notes/qmldir tests/vm/notes-lists.sh
  git commit -m "notes: Shortcuts view with keycaps, sections and editing in place"
  ```

### Task 9: Review, then rollout (only once the user says go)

- [ ] **Step 1: Whole-branch review** by one fresh reviewer, of `git diff notes..notes-commands` against the spec and
  this plan. Fix what it finds, run the suites again and commit.
- [ ] **Step 2: Report to the user** with the test counts. Push, merge and deploy wait for the user's go-ahead.
- [ ] **Step 3: After a go-ahead to deploy:** update the dock the user runs, keeping their local edits, and restart it
  as before: check the service's processes, `closeAll`, then restart.
