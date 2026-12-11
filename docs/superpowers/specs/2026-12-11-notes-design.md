# Notes widget: design

## Why

Today the notes widget is a single plain-text scratchpad: a 380×360 dropdown on one file
(`~/.local/share/quickdock/notes.md`), saved 0.7 s after typing stops, with a dot on the icon when it has text.

The user wants it to serve four uses: quick scratch (something to keep for an hour), running to-dos, snippets they copy
out again and again, and longer writing kept for days. Everything about it falls short today: there is only one note,
it is plain text, the dropdown is cramped, and there is no search. So the job is to turn the scratchpad into a small
notes app that lives in the dock. The dock should also reach notes kept in Anytype.

## Goals

- Many notes, each a Markdown file in one folder.
- Search across titles and text of every note, and across Anytype when it is connected.
- Markdown styled as you type, checkboxes you can click, and a copy button on code blocks.
- A quick note stays as fast as today: click the icon (or a key bound to it), type, click away.
- A pop-out window for longer writing that stays open beside other apps.
- Anytype: find, read and copy from any Anytype page, and send a note to Anytype as a new page.

## Non-goals

- Editing Anytype pages (see Anytype below).
- Sync of its own. The notes are plain files; Syncthing or anything else can carry the folder.
- Images, attachments, tags, nested folders.
- Fully formatted editing with no Markdown marks on screen.

## Anti-goals (fail even if it works)

- Losing text: a save that fails without an error, a conflict that overwrites, a bar rebuild that drops unsaved typing.
- Damaging an Anytype page.
- A quick note that takes more steps or more time than today.
- Helper text, taglines or success messages in the UI (CLAUDE.md "UI copy").
- An Anytype API key in argv, logs or the repo.

## Constraints

- Quickshell 0.3.0 on Qt 6.10, QML plus stdlib Python helpers, like the other widgets. Public repo.
- CLAUDE.md rules apply: `Dock.launch` for `xdg-open` and `wl-copy`, secrets on stdin as one JSON line, credential
  files `~/.config/quickdock/credentials/<name>.json` mode 0600, no QML comment in the middle of a line, test in the VM
  (not on the desktop).
- On Hyprland 0.55 the dock can crash Hyprland if it destroys a layer surface while a dropdown is open. The pop-out
  window is a normal window, but anything that rebuilds the bar must still close dropdowns first.
- `kf6-syntax-highlighting` (QML module `org.kde.syntaxhighlighting`) may not be installed
  everywhere. A missing QML import fails the whole file, so the highlighter must live in its own file loaded by
  a `Loader`. Without it the editor shows plain text and everything else works.
- Anytype local API, version `2025-11-08`, `http://localhost:31009`, header `Anytype-Version: 2025-11-08`,
  `Authorization: Bearer <key>`. It only answers while the Anytype desktop app runs. Rate limit: 1 request a second
  sustained, bursts up to 60. Facts used here: `POST /v1/search` (all spaces) and `POST /v1/spaces/{id}/search` take
  `query`, `types`, `sort`; `GET /v1/spaces/{id}/objects/{id}` returns the body as `markdown`; `POST
  /v1/spaces/{id}/objects` creates from `type_key`, `name` and `body` (Markdown); `GET /v1/spaces` lists spaces.
  Reference: https://developers.anytype.io/docs/reference/2025-11-08/anytype-api

## Approaches considered

Storage:

| | Approach | Trade-off |
|---|---|---|
| A | A folder of Markdown files | Works alone, any editor and Syncthing can use the files; no phone access by itself. |
| B | Anytype only, through its local API | Phone sync for free; breaks whenever Anytype is closed, needs a key. |
| C (picked) | A, plus Anytype as an optional second source | Both benefits; about twice the work. |

Where the notes open:

| | Approach | Trade-off |
|---|---|---|
| A (picked) | A wider dropdown, plus a pop-out window | Quick for scratch, room for long writing; two views to keep in step. |
| B | A bigger dropdown only | Simple, but it closes whenever you click away. |
| C | A window only | Always room, but slower for a two-second note. |

What the dock may do with Anytype pages:

| | Approach | Trade-off |
|---|---|---|
| A (picked) | Find, read, copy, create new pages; never overwrite | Nothing in Anytype can break. |
| B | Also edit pages that hold only text | More useful, but "only text" must be detected reliably. |
| C | Edit everything | Saving back as Markdown can drop images, embeds and object links. |

How Markdown gets styled while typing:

| | Approach | Trade-off |
|---|---|---|
| A (picked) | KDE's `SyntaxHighlighter` on an ordinary `TextEdit` | Native undo, selection and input methods; headings bold and coloured but body size; colours from a KDE theme. |
| B | The widget re-renders the note as rich text on each keystroke | Bigger headings and dock colours, but its own undo and cursor handling, more glitches, slower on long notes. |

The user picked the marked option in each table. Bigger headings (B in the last table) could come later.

## Design

### Notes on disk

- Folder: `~/.local/share/quickdock/notes/` by default. The manifest option becomes `{ "key": "folder", "type": "path",
  "label": "Notes folder" }`, replacing `file`.
- One note is one `<title>.md` file; the title is the file name. Renaming a note renames the file. Characters a file
  name can't hold become `-`; a title already taken gets ` 2`, ` 3`, …
- Only `*.md` files directly in the folder count. Hidden files and subfolders are ignored.
- First run, my call: if the folder has no notes and the old single file (`widgetConfig.notes.file`, else the old
  default path) has text, copy it in as `Scratch.md`. The old file stays untouched.
- Saving: as today, 0.7 s after typing stops, and on close or destruction if anything is unsaved. Writes must be
  atomic (temporary file, then rename). A failed write shows an error in the editor header and keeps the text.
- Outside changes (another editor, Syncthing), my call: if the open note has no unsaved edits, reload it. If it has,
  save ours and keep theirs as `<title> (conflict YYYY-MM-DD HHMM).md`.
- Delete, my call: a second click confirms ("Delete?" in the button's own label), then the file moves to
  `<folder>/.trash/` with a time stamp. No restore UI; the file manager can bring it back.
- Pins, my call: `widgetConfig.notes.pinned`, a list of titles, saved with `Dock.saveWidget`.

### The dropdown

About 640×440 (the builder may tune it). Left: a search field over the note list. Right: the open note's title and
editor.

```
┌──────────────────────────────────────────────────────┐
│ Search                                  [+]  [⤢]     │
├───────────────┬──────────────────────────────────────┤
│ 📌 Scratch    │ Today                                │
│   Today       │ ## Today                             │
│   Commands    │ - [x] call the bank                  │
│   Ideas       │ - [ ] order filament                 │
│               │ ```                          [Copy]  │
│ ANYTYPE       │ systemctl --user restart quickdock   │
│   Trip plan   │ ```                                  │
└───────────────┴──────────────────────────────────────┘
```

- List order: pinned, then most recently changed. Each row shows the title; a second line with the first words is the
  builder's call.
- Opening the dropdown shows the last open note with the cursor where it was, focused for typing. `[+]` makes a new
  note and focuses its title. `[⤢]` opens the pop-out window on the same note and closes the dropdown.
- Quick capture: `quickshell ipc call dock toggle notes` already opens the dropdown; binding it to a key needs no new
  code. `docs` gets one line on it.
- The icon dot, my call: shown while any note has an unticked checkbox, so it means "to-dos left".

### The editor

- A plain-text `TextEdit`. The highlighter (own file, loaded by a `Loader`) uses the `Markdown` definition and a dark
  or light KDE theme to match the dock theme's brightness.
- Checkboxes: clicking the `[ ]` or `[x]` of a list item toggles it (`positionAt`). Ctrl+Enter toggles the checkbox on
  the cursor's line.
- Enter at the end of a list item starts the next one (`- `, `- [ ] `, `1. `); Enter on an empty item ends the list.
- Code blocks: a Copy button at the right end of each opening ```` ``` ```` line copies the block's text with
  `Dock.launch(["wl-copy", text])`; its label reads "Copied" for a moment.
- Ctrl+click on a URL opens it with `Dock.launch(["xdg-open", url])`.
- Undo and redo are the `TextEdit`'s own.

### The pop-out window

- A normal resizable window titled "Notes" with the same list and editor.
- The two views each keep their own open note (the user's choice). While the window is open, the icon and the key still
  open the dropdown on its own note, so a quick scratch never disturbs the long note in the window.
- One note is never edited in two places: picking, in the dropdown, the note the window has open brings the window
  forward instead. Opening the window from the dropdown (`[⤢]`) moves that note to the window. So each open note has
  one buffer (text, unsaved state, save timer, conflict check), and it belongs to one view at a time.
- If a bar rebuild destroys the widget and the window with it, pending text is saved first (anti-goal: losing text).
  Whether the window should survive a rebuild is the builder's call.

### Anytype

- Connecting: the notes widget gets a `Settings.qml` (manifest `"settings": true`) with an Anytype card:
  - an API key field, stored through `scripts/accounts.py cred-set` as the credential `anytype`, kind `token`; its
    placeholder says where the key comes from ("Anytype → Settings → API Keys"), since no helper text is allowed;
  - a space choice for new pages, filled from `GET /v1/spaces`;
  - a state badge: connected, not running, or bad key.
- Search: with text in the search field and a key set, a section "ANYTYPE" lists matches from `POST /v1/search` (all
  spaces, newest change first, at most ~20) below the local notes. Typing waits 300 ms before searching, and only one
  request runs at a time. With an empty search field, no Anytype rows show.
- Opening an Anytype row shows its Markdown read-only in the editor area: styled, selectable, code-block Copy buttons
  work, checkboxes don't toggle. Header buttons: "Open in Anytype" (deep link; the builder confirms the URL form against
  the running app) and "Copy all".
- Sending: a local note's menu has "Send to Anytype", which creates a page (`type_key` `page`, unless the chosen space
  uses another key for plain pages: builder checks) with the note's title and Markdown. The local note stays. The
  button reads "Sent" for a moment. An error shows in place.
- Errors (not running, bad key, rate limit) show as a single row in the Anytype section. No retries in a loop.
- All Anytype calls go through a Python helper. The key is read from the credential file inside the helper; request
  bodies come on stdin. Nothing secret goes in argv.
- Testing (the user's choice): install Anytype in the test VM with a separate throwaway account, so nothing touches a
  real account or device. Before building the Anytype part, a short spike there checks search, read, create and
  the deep link against that version. Setting up the account and the API key in the VM may need the user once (the
  app's sign-up and key screens); ask for the key through a private secret card, never in chat. Never call the
  desktop's Anytype.

### Helpers

A `widgets/notes/notes.py` (stdlib) next to the widget, run through `Job`/`Process` like the other widgets' helpers.
At least: list notes (title, mtime, open-checkbox count), search (title and text, case-insensitive, with a short
snippet), rename, trash, first-run import, and the Anytype calls. Reading and writing the open note can stay in QML
`FileView` if it writes atomically; the builder decides.

## Left to the builder

Exact sizes and spacing, the list row layout, which KDE themes, the helper's command names and JSON shapes, file and
component split, whether the window survives a bar rebuild, and how to test the local part (VM, scratch `HOME`).
