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
- Anytype local API, checked against Anytype 0.57.7 in the test VM (Task 7). Reference:
  https://developers.anytype.io/docs/reference/2025-11-08/anytype-api
  - Base `http://127.0.0.1:31009`: the app listens on that IPv4 address only, so the dock names it rather than
    `localhost`, and the key never goes where a resolver points. Send `Anytype-Version: 2025-11-08` and
    `Authorization: Bearer <key>`. It answers only while the app runs; closing the app's window doesn't stop it. With
    the app stopped, the connection is refused at once.
  - Ids: a space id is a CID, a dot and a short suffix (`bafyrei<…>.<suffix>`); an object id is a CID. Both are
    letters and digits; the helper refuses any id that isn't `[A-Za-z0-9._-]{1,200}`.
  - Version: the app speaks `2025-11-08` and names it in the `Anytype-Version` response header. It refuses no version:
    an unknown, older or missing request header still gets 200 and the same shapes.
  - Key: `/v1` takes only a key with read and write access to all spaces. A key limited to some spaces, or to reading,
    gets 403 with code `v1_not_available_for_scoped_keys` on every `/v1` route. In the app, keys live in Settings →
    Local API: "Create new" makes a usable key only with "Allow access to all spaces" ticked and "Read and write"
    chosen, and each key's menu has "Copy Key". The app also has a `/v2` API with other shapes; the dock uses `/v1`.
  - A program can ask for a key itself: `POST /v1/auth/challenges` `{"app_name"}` → 201 `{"challenge_id"}`. The app
    opens a window that names the app and the calling program and asks for spaces and access; after "Allow" it shows a
    4-digit code. `POST /v1/auth/api_keys` `{"challenge_id", "code"}` → 201 `{"api_key", "grant"}`, where `grant` is
    `{"all_spaces": true, "space_ids": [], "permission": "readwrite"}`. "Deny" blocks the app until Anytype restarts.
    The dock doesn't use this; the user pastes a key.
  - Spaces: `GET /v1/spaces` → `data[].id`, `data[].name`; `pagination` `{total, offset, limit, has_more}` (limit 100).
  - Search: `POST /v1/search?limit=20` with `{"query", "sort": {"property_key": "last_modified_date", "direction":
    "desc"}}` looks in titles and text of all spaces; `POST /v1/spaces/{id}/search` takes the same body. Each `data[]`
    has `id`, `space_id`, `name`, `type.name` (and `type.key`), `snippet`, `layout`, `archived`, `icon`, `properties`,
    but no `markdown`. `snippet` is plain text: Markdown marks gone, lines joined by `\n` (`"Spike\na"`). A new page
    took 2 to 8 s to show up in search.
  - Read: `GET /v1/spaces/{space}/objects/{id}` → `object.name` and `object.markdown`. The title is not in `markdown`,
    and every line ends in three spaces: `"# Spike   \n- [ ] a   \n"`. Checkboxes come back as `- [ ]` and `- [x]`,
    toggles as `<details>` HTML, tables as pipe tables with `<br>`, links to other objects as `anytype://object?…`,
    images as `http://127.0.0.1:<port>/image/<id>`.
  - Create: `POST /v1/spaces/{space}/objects` with `{"type_key": "page", "name", "body"}` → 201, `object.id` (plus the
    read fields, `markdown` too). `page` is the plain page (`GET /v1/spaces/{id}/types`: key `page`, name `Page`,
    layout `basic`). The app shows `name` as the title and `body` under it, so a body that starts with `# <name>`
    shows the title twice.
  - Deep link: `anytype://object?objectId=<id>&spaceId=<space>` opens the page in the running app; the app's own
    Markdown links use the same form. The AppImage registers the link in `~/.local/share/applications/anytype.desktop`
    with the program path in double quotes. Under Hyprland, xdg-open (xdg-utils 1.2.1) finds no desktop environment,
    can't run that line and fails with "no method available"; `gio open` works, and so does xdg-open without the quotes.
  - Errors, all with the body `{"object": "error", "status", "code", "message"}` (403 lacks `object`): no key or a
    wrong key → 401 `unauthorized` ("missing authorization header", "invalid api key"); a limited key → 403 as above;
    an unknown object id → 500 `internal_server_error` "failed to retrieve object", not 404; an unknown space id →
    500 only after about 15 s, so a 5 s timeout fires first; no `type_key` → 400 `bad_request`.
  - Rate limit: creates are limited, searches and reads are not. Creates may burst to 60, then one a second, and a
    create that fails with 400 still counts. Past that: 429 `rate_limit_exceeded`, "You have reached maximum request
    limit.". Create answers carry `Ratelimit-Limit: 1`, `Ratelimit-Remaining`, `Ratelimit-Reset: 1` and
    `X-Rate-Limit-*` headers. Searches and reads carry none, and 70 searches in a row all got 200.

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
  `wl-copy`, the text on its stdin (never in argv); its label reads "Copied" for a moment.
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
    placeholder says where the key comes from ("Anytype → Settings → Local API"), since no helper text is allowed;
  - a space choice for new pages, filled from `GET /v1/spaces`; a chosen space Anytype no longer lists reads "Space not
    found", and Send to Anytype stays hidden until another is chosen;
  - a state badge: connected, not running, or bad key.
- Search: with text in the search field and a key set, a section "ANYTYPE" lists matches from `POST /v1/search` (all
  spaces, newest change first, at most ~20) below the local notes. Typing waits 300 ms before searching, and only one
  request runs at a time. With an empty search field, no Anytype rows show.
- Opening an Anytype row shows its Markdown read-only in the editor area: styled, selectable, code-block Copy buttons
  work, checkboxes don't toggle. Header buttons: "Open in Anytype" (deep link, see Constraints) and "Copy all".
- Sending: a local note's menu has "Send to Anytype", which creates a page (`type_key` `page`) with the note's title
  and Markdown. The local note stays. The button reads "Sent" for a moment. An error shows in place.
- Errors (not running, bad key, rate limit) show as a single row in the Anytype section. No retries in a loop.
- All Anytype calls go through a Python helper. The key is read from the credential file inside the helper; request
  bodies come on stdin. Nothing secret goes in argv.
- Testing (the user's choice): install Anytype in the test VM with a separate throwaway account, so nothing touches a
  real account or device. Before building the Anytype part, a short spike there checks search, read, create and
  the deep link against that version (done: see Constraints). Never call the desktop's Anytype.
- The test VM runs Anytype 0.57.7 from the AppImage, unpacked with `--appimage-extract` (the VM has no FUSE 2) and
  started with `--ozone-platform=wayland --disable-gpu`, on a throwaway account with the "Local-only" network. The app
  keeps its sign-in in the Secret Service, so the VM runs gnome-keyring with a blank-password keyring; without one,
  each restart asks for the recovery phrase. The window can stay hidden at start; starting the app again shows it.
  The key came from the challenge flow and went straight into `scripts/accounts.py cred-set` inside the VM.

### Helpers

A `widgets/notes/notes.py` (stdlib) next to the widget, run through `Job`/`Process` like the other widgets' helpers.
At least: list notes (title, mtime, open-checkbox count), search (title and text, case-insensitive, with a short
snippet), rename, trash, first-run import, and the Anytype calls. Reading and writing the open note can stay in QML
`FileView` if it writes atomically; the builder decides.

## Left to the builder

Exact sizes and spacing, the list row layout, which KDE themes, the helper's command names and JSON shapes, file and
component split, whether the window survives a bar rebuild, and how to test the local part (VM, scratch `HOME`).
