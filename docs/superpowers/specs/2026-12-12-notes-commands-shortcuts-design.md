# Notes widget: Commands and Shortcuts

## Why

Terminal commands and keyboard shortcuts kept as plain notes are hard to scan and to reuse: to run a command you
select it, copy it, open a terminal and paste it. The user wants both inside the notes widget, as views of their own,
apart from the notes.

## Goals

- **Commands:** each has a name, the command and an explanation. One click opens a terminal with the command typed in
  and not yet run. Commands can be copied, searched, added, edited and deleted in the dropdown.
- **Shortcuts:** key combinations shown as keycaps, grouped in sections, each with what it does. They can be searched,
  added, edited and deleted in the dropdown.
- Both live in Markdown files the user can edit by hand or sync. An edit in the widget changes only the item it edits
  and leaves the rest of the file byte for byte.

## Non-goals

- Reading shortcuts from Hyprland (`hyprctl binds`). Few binds carry a description and many are workspace binds, so the
  list would be crowded and mostly unnamed.
- Running a command without the user pressing Enter in the terminal.
- Placeholders or variables in commands. The user edits the typed command in the terminal.
- Commands or shortcuts in the pop-out window, in Anytype or in the notes search.
- Reordering by dragging.

## Anti-goals

- A hand edit or a synced change lost, reordered or reformatted by the widget. The one exception is an item the user
  edits in the widget, which is written back in the widget's form with none of its text lost.
- A command run by accident, or one whose text reaches a shell as code (it may hold quotes, `$` or `;`).
- Commands or shortcuts appearing as notes.
- Any change to the notes view beyond making room for the switch.

## Approaches (storage)

1. **Two Markdown files** (picked by the user). `commands.md` and `shortcuts.md`, readable and editable in any editor
   and synced like the notes. The widget must read text it did not write, so it parses the files leniently and changes
   only the lines of the item it edits.
2. **Two JSON files.** The simplest and safest to write, but awkward to edit by hand, so in practice only the widget
   edits them.

The user picked 1 because it matches the notes, which are Markdown files they own, and a list of shortcuts kept by hand
reads almost like the format below.

## What the user decided

- The look, from the mockup they approved ("perfect"):
  - a three-way switch at the top left;
  - commands as one list, each row showing name, command and explanation, with Terminal, Copy and Edit buttons;
  - shortcuts as keycaps under section headings.
- The Terminal button opens a new terminal with the command typed in at a bash prompt, not run. I proposed this and the
  user approved it with the rest of the mockup.
- Markdown files (approach 1).
- My calls, stated to the user without objection: the pop-out window stays notes-only.

## Design

### Files

Two options, kept outside the notes folder so these files never show up as notes:
- `commandsFile`, default `~/.local/share/quickdock/commands.md`
- `shortcutsFile`, default `~/.local/share/quickdock/shortcuts.md`

A file that doesn't exist reads as empty. The first add creates it with mode 0600, and its folder with mode 0700 if
missing.

### Commands format

~~~~markdown
## Forward a port

```sh
ssh -L 9000:localhost:3000 myserver
```

Then open http://localhost:9000 in the browser.
~~~~

- **Item:** an item runs from a `## ` heading line to the next `## ` heading or the end of the file. Its **name** is the
  heading text.
- **Command:** the first fenced code block in the item. The fence is ``` or ~~~ (three or more), with any info string,
  and the command may span several lines.
- **Explanation:** the item's other text, trimmed. Blank lines inside it are kept.
- **Not shown, but kept:** an item with no fenced block, and any text before the first `## ` heading (such as a
  `# Commands` title).
- Lines inside a fenced block are never headings.
- The file is read with CRLF and LF alike. A file the widget writes to keeps the line endings it had.

### Shortcuts format

~~~~markdown
## Windows

- Super + Q: Close window
- Super + M, Ctrl + Alt + Del: Task manager
~~~~

- **Section:** a `## ` heading starts one. Shortcuts before the first heading form a section with no name, shown
  without a header.
- **Shortcut:** a list item, `- ` or `* `, that contains `: `.
  - The part before the first `: ` is the **keys**. It is split on `, ` into combinations, and each combination on `+`,
    with the spaces around each key trimmed. Backticks around keys are dropped.
  - The part after it is the **action**.
  - A `+` key is written `Plus`, and a `,` key is written `Comma`.
- Keycaps show each key as written. `Super` is not renamed.
- **Not shown, but kept:** any other line.

### What the widget writes

- **A command it writes:** `## <name>`, a blank line, the fenced command, a blank line, then the explanation if there is
  one. Items are separated by one blank line.
  - The fence is ```` ```sh ````. It is made longer when the command itself holds a run of backticks.
  - A newline in a name becomes a space.
  - An empty name takes the command's first line.
  - An empty command can't be saved.
- **A shortcut it writes:** `- <keys>: <action>`. The keys are written as typed, after a check that they hold no `: `.
- **Where new items go:**
  - A new command becomes the first item: right after the text before the first heading.
  - A new shortcut goes at the end of its section. A section that doesn't exist yet gets a new `## ` heading at the end
    of the file.
  - Changing a shortcut's section moves it, in one write.
  - Deleting the last shortcut of a section leaves its heading, which the view hides while the section is empty.
- **Editing an item written by hand (my call):** the widget writes the edited item back in the form above. A command
  keeps all its text: whatever stood outside the fenced block, above or below it, becomes the explanation, after the
  command. A shortcut written with `*` or backticks comes back as `- keys: action`. Done with nothing changed writes
  nothing.

### Edits are safe against hand edits and sync

A new stdlib helper, `widgets/notes/lists.py`, does every read and write. It runs as `python3 -I`, takes the edit as
JSON on stdin and returns JSON.
- `read` returns:
  - the parsed items;
  - for each item, its exact source text (`raw`) and its position;
  - the file's hash.
- `add`, `update` and `delete` each run under a lock. Each one:
  - reads the file as it is on disk at that moment;
  - finds the item whose source text equals the `raw` the view last read (the one nearest its old position when
    several match);
  - replaces, inserts or removes only that item's lines;
  - writes through a temp file in the same folder, with fsync and `os.replace`, keeping the file's mode.
- If no item matches, because it was changed or removed elsewhere, the helper writes nothing and answers `changed`.
- A file that is a link or not a regular file, isn't UTF-8 or is over 1 MB is never written. The view shows an error and
  no items.
- A file without write permission answers `read-only`.
- **After `changed` (my call):** nothing was written and the view reloads, so the list shows the file as it is now.
  - **Update:** the edit row stays open with what was typed, and Done then adds it as a new item. The widget never
    writes over a version the user hasn't seen. The worst case is a duplicate the user can see and delete.
  - **Delete:** nothing is deleted, and the user can delete the reloaded item.
- **Reloads:** a view reloads its file when it is shown (the dropdown opens on it, or the switch moves to it) and when
  the file changes on disk.

### UI

The approved mockup, at the dropdown's current size of 640 by 440. It is in
`docs/superpowers/specs/2026-12-12-notes-commands-shortcuts-mockup.html`, with made-up data. That copy sets the switch
to 180 px in all three views (it was 200 px in Commands and Shortcuts as shown to the user), so it sits over the notes
list column.
- **Switch:** at the top left in all three views, with three segments and the icons `sticky_note_2`, `terminal` and
  `keyboard`. Only the selected segment shows its name: Notes, Commands or Shortcuts.
  - Each instance remembers its view, also across restarts.
  - The toggle key opens the dropdown on the remembered view.
  - In the notes view the left column starts below the switch. Nothing else there changes.
- **Commands view:**
  - **Top row:** the switch, a Search field and +.
  - **Rows:** the name; the command as one monospace line, cut off with an ellipsis; the explanation as one dim line, cut
    off the same way.
  - **Row buttons:** the selected row (accent tint) has Terminal (primary), Copy (an icon that turns into a check for
    about a second) and Edit. A row under the mouse shows the same buttons, with Terminal not primary.
  - **Search** matches the name, the command and the explanation, in any case, every word.
  - **Keys:** Up and Down move the selection. Enter is Terminal and Ctrl+Enter is Copy. Esc clears the search, and with
    the search empty it closes the dropdown.
  - **Edit row:** Edit or + opens the row in place (+ puts a new one at the top). It has the fields Name, Command
    (several lines, monospace) and Explanation (several lines), with those words as placeholders, plus Delete (a second
    click confirms, as in notes) and Done. Ctrl+Enter is Done and Esc cancels.
- **Shortcuts view:**
  - **Top row:** the switch, Search and +.
  - **Sections:** each heading is styled like the notes list's ANYTYPE header.
  - **Rows:** the keycaps of each combination, with "or" between combinations, then the action. A row under the mouse
    shows Edit.
  - **Edit row:** the fields Keys (placeholder `Super + Shift + N`), Action and Section, plus Delete and Done. Section
    starts as the row's own section, or for + as the first section, and a new name makes a new section.
  - **Search** matches the keys or the action, and sections with no match are hidden.
- **Errors** show in red under the top row, in a few words: "Couldn't save", "Changed elsewhere", "Read-only",
  "Couldn't read commands.md" (or shortcuts.md) and "No terminal found". There are no success messages.
- **No helper text.** Following the copy rules in CLAUDE.md, an empty list shows nothing but +.

### Terminal

- **Option `terminal`** (text, placeholder `ghostty -e`): the start of the command line that runs a program in a new
  terminal. When it is empty, the widget uses the first one installed of xdg-terminal-exec, `ghostty -e`, `kitty`,
  `foot`, `alacritty -e`, `wezterm start --`, `konsole -e`, `gnome-terminal --` and `xterm -e`. The builder checks each
  one's syntax.
- **Launch:** through `Dock.launch`, so a dock restart doesn't kill the terminal.
- **The command never goes in argv.** A stored command may hold a token, and the journal logs a scope's command line,
  which `ps` also shows. CLAUDE.md keeps secrets out of argv, and `NoteEditor.qml` sends copied text to `wl-copy` on
  stdin for the same reason.
  - The widget writes the command to a new file with mode 0600 in a folder with mode 0700 under `$XDG_RUNTIME_DIR`.
  - Only the file's path is an argument: `<terminal...> bash <flags> -c <script> bash <path>`.
  - The script reads the file and removes it before the prompt shows.
  - The command is never part of the script's text.
  - Files that a launch which failed to start left behind are removed by the next launch.
- **Copy** sends the command to `wl-copy` on stdin, as `NoteEditor.qml` does.
- **What the user sees:**
  - a new terminal in the home folder, at a bash prompt with the command typed in and the cursor at its end;
  - nothing runs yet, and the command can be edited first;
  - Enter runs it in an interactive bash with the user's `~/.bashrc`, so aliases and functions work;
  - afterwards the terminal stays at an interactive bash prompt;
  - Ctrl+C at the first prompt drops the command and leaves the shell open;
  - a command of several lines arrives whole.
- **Mechanism:** the builder picks it (for example readline's `read -e -i`, or an rcfile that preloads the line) and
  proves it in the VM with foot.
- If no terminal is found, the view shows "No terminal found".

### Structure

- **Shared per instance:** as the notes are, one store per instance, held in `NotesCore`, serves every bar, and all bars
  show the same view.
- **New QML files:** for example `CommandsPane.qml`, `ShortcutsPane.qml` and a store that runs `lists.py`. They are
  registered in the widget's `qmldir`.
- **Manifest:**
  - the new options are `commandsFile` ("Commands file"), `shortcutsFile` ("Shortcuts file") and `terminal`
    ("Terminal");
  - the version goes to 0.3.0;
  - the README row changes to match.
- `action()` gains what the tests need, at least `view notes|commands|shortcuts`.

## Constraints

- **CLAUDE.md:** labels only, with no helper text and no success messages. Apps start through `Dock.launch`. In QML, a
  `//` comment never sits mid-line before more properties.
- **Qt 6.10 crash:** the JS engine crashes when keys are added to and deleted from one long-lived object many times. Use
  `Map` and `Set`, or fresh objects (see `NoteBuffer.qml`).
- **Privacy:** none of the user's commands, shortcuts or file paths go into the repo, its tests or commit messages. Test
  data is made up.
- **Testing:** in the test VM only, never on the user's desktop.

## Testing

- **Python unit tests for `lists.py`:**
  - both formats, including hand-written variants: `~~~` fences, `*` bullets, backticks around keys, text outside items,
    headings inside fences, CRLF and no newline at the end;
  - every edit leaves the rest of the file byte for byte;
  - `changed` when the item was edited elsewhere, and nearest-match when two items are identical;
  - mode kept, read-only, over 1 MB, not UTF-8, and a link.
- **Node tests** for any JS logic: search and splitting keys into combinations and keycaps.
- **VM tests** (a new suite in `tests/vm/`), checked against the mockup:
  - the switch moves between views, and the dropdown comes back on the same view after a restart;
  - add, edit and delete a command with real clicks;
  - a hand edit of the file shows up;
  - Terminal opens foot with the command typed in and not run: a marker file the command would create is still absent,
    and after Enter it exists;
  - shortcuts show their sections and keycaps;
  - search works in both views;
  - the notes suites still pass.

## Rollout

- **Branch:** `notes-commands`, on top of `notes`, which isn't merged yet.
- **After review, and only once the user says go:** deploy to the user's dock.

## Left to the builder

- Pixel layout within the mockup.
- How the command gets typed in at the prompt.
- Where the lock lives.
- What triggers a reload.
- Where the remembered view is stored.
- How the QML is split into files.
- Keys beyond those listed.
