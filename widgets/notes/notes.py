#!/usr/bin/env python3
"""Notes helper: a folder of Markdown notes, one <title>.md each (stdlib only). Run as `python3 -I notes.py <cmd> ...`.
  notes.py list <folder>                    -> {"ok", "notes": [note...]}   (creates the folder, mode 0700, if missing)
  notes.py search <folder>     stdin {"query"}       -> {"ok", "notes": [note...]}   title or text contains it, any case
  notes.py new <folder>        stdin {"title"}       -> {"ok", "title"}   an empty note; the title is made safe and unique
  notes.py rename <folder>     stdin {"from", "to"}  -> {"ok", "title"}
  notes.py trash <folder>      stdin {"title"}       -> {"ok"}   moves it to <folder>/.trash/<title> YYYY-MM-DD HHMMSS.md
  notes.py import <folder> <oldfile>                 -> {"ok", "imported": bool}   the old single notes file -> Scratch.md,
                                                        only while the folder has no notes and the old file has text
  notes.py conflict <folder>   stdin {"title"}       -> {"ok", "title"}   copies the file on disk to
                                                        "<title> (conflict YYYY-MM-DD HHMM).md" and returns that title
A note is {"title", "mtime": unix seconds, "open": unticked checkboxes, "snippet": <= 80 characters}: the first non-blank
line without leading #s, or for search the text around the first match. Lists are newest first.
Notes are the *.md files directly in the folder; hidden files and subfolders don't count. Paths may start with ~.
stdin is one JSON line. Failure: {"ok": false, "error": "bad-input" | "missing" | "io"}.
"""
import json, os, re, stat, sys, tempfile, time, unicodedata
from typing import NoReturn

READ_MAX = 2 * 1024 * 1024        # list and search read at most this much of each file
SNIPPET = 80
TITLE_CHARS = 120
TITLE_BYTES = 200                 # leaves room in the 255-byte file name for " (conflict ...)" or a trash time stamp
NAME_MAX = 255
# A list item with an unticked box: the rule checkboxOnLine in notes.js uses (marker -, *, + or digits then . or ),
# any indent of spaces or tabs, at least one space or tab, then the box).
OPEN_BOX = re.compile(r"^[ \t]*(?:[-*+]|[0-9]+[.)])[ \t]+\[ \]", re.M)


def out(o) -> NoReturn:
    print(json.dumps(o))
    sys.exit(0)


def fail(e) -> NoReturn:
    out({"ok": False, "error": e})


def _fit(s, chars, nbytes):
    """s cut to at most `chars` characters and `nbytes` bytes on disk, without trailing spaces."""
    s = s[:max(chars, 0)]
    while len(os.fsencode(s)) > nbytes:
        s = s[:-1]
    return s.rstrip()


def safe_title(t):
    """A title that is also a safe file name: / \\ and control characters become -, no leading dots or surrounding
    spaces, at most 120 characters (and 200 bytes); empty becomes Untitled. Lone surrogates count as control
    characters."""
    t = "".join("-" if c in "/\\" or unicodedata.category(c) in ("Cc", "Cs") else c for c in t)
    while True:
        s = t.strip().lstrip(".")
        if s == t:
            break
        t = s
    return _fit(t, TITLE_CHARS, TITLE_BYTES) or "Untitled"


def _free(folder, base, tail="", chars=NAME_MAX):
    """The first of '<base><tail>', '<base><tail> 2', ... whose .md file doesn't exist in folder. base is shortened so
    the name keeps to `chars` characters and the file name to 255 bytes."""
    n = 1
    while True:
        extra = tail + (" %d" % n if n > 1 else "")
        name = _fit(base, chars - len(extra), NAME_MAX - len(os.fsencode(extra + ".md"))) + extra
        if not os.path.lexists(os.path.join(folder, name + ".md")):
            return name
        n += 1


def unique_title(folder, t):
    """safe_title(t), with " 2", " 3", ... when a note (or anything else) already has that name."""
    return _free(folder, safe_title(t), chars=TITLE_CHARS)


def _folder(arg):
    """The folder argument as an absolute path; created with mode 0700 if missing."""
    f = os.path.expanduser(arg)
    if not os.path.isabs(f) or "\0" in f:
        fail("bad-input")
    if not os.path.isdir(f):
        os.makedirs(f, mode=0o700, exist_ok=True)
        os.chmod(f, 0o700)
    return f


def _note(folder, title):
    """Path of an existing note. Titles from callers are names, never paths."""
    if not isinstance(title, str) or not title or "/" in title or "\0" in title or title.startswith("."):
        fail("bad-input")
    p = os.path.join(folder, title + ".md")
    if not os.path.isfile(p):
        fail("missing")
    return p


def _stdin(*keys):
    """The string fields `keys` of the one JSON line on stdin."""
    try:
        j = json.loads(sys.stdin.buffer.readline().decode("utf-8"))
    except ValueError:
        fail("bad-input")
    if not isinstance(j, dict) or any(not isinstance(j.get(k), str) for k in keys):
        fail("bad-input")
    return [j[k] for k in keys]


def _write_new(path, data):
    """Writes a file through a hidden temp file in the same folder, then os.replace."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _notes(folder):
    """[(title, path, mtime)] for the notes in folder, newest first."""
    found = []
    for name in os.listdir(folder):
        if name.startswith(".") or not name.endswith(".md"):
            continue
        p = os.path.join(folder, name)
        try:
            st = os.stat(p)
        except OSError:                # gone meanwhile, or a dangling link
            continue
        if stat.S_ISREG(st.st_mode):
            found.append((name[:-3], p, int(st.st_mtime)))
    found.sort(key=lambda n: (-n[2], n[0].casefold()))
    return found


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read(READ_MAX).decode("utf-8", "replace")
    except OSError:                    # unreadable: still listed, without text
        return ""


def _first_line(text):
    for line in text.split("\n"):
        s = re.sub(r"^[#\s]+", "", line).rstrip()
        if s:
            return s[:SNIPPET]
    return ""


def _around(text, m):
    """Up to 80 characters of the match's line, starting a little before the match."""
    ls = text.rfind("\n", 0, m.start()) + 1
    le = text.find("\n", m.start())
    le = len(text) if le < 0 else le
    start = max(ls, min(m.start() - 20, le - SNIPPET))
    return text[start:min(le, start + SNIPPET)].strip()


def _item(title, mtime, text, snippet=None):
    return {"title": title, "mtime": mtime, "open": len(OPEN_BOX.findall(text)),
            "snippet": _first_line(text) if snippet is None else snippet}


def cmd_list(folder):
    out({"ok": True, "notes": [_item(t, mt, _read(p)) for t, p, mt in _notes(folder)]})


def cmd_search(folder):
    [query] = _stdin("query")
    q = re.compile(re.escape(query.strip()), re.I)
    found = []
    for t, p, mt in _notes(folder):
        text = _read(p)
        m = q.search(text) if query.strip() else None
        if m or q.search(t):
            found.append(_item(t, mt, text, _around(text, m) if m else None))
    out({"ok": True, "notes": found})


def cmd_new(folder):
    [title] = _stdin("title")
    title = unique_title(folder, title)
    os.close(os.open(os.path.join(folder, title + ".md"), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
    out({"ok": True, "title": title})


def cmd_rename(folder):
    old, new = _stdin("from", "to")
    src = _note(folder, old)
    if safe_title(new) == old:
        out({"ok": True, "title": old})
    title = unique_title(folder, new)
    os.rename(src, os.path.join(folder, title + ".md"))
    out({"ok": True, "title": title})


def cmd_trash(folder):
    [title] = _stdin("title")
    src = _note(folder, title)
    trash = os.path.join(folder, ".trash")
    if not os.path.isdir(trash):
        os.mkdir(trash, 0o700)
    name = _free(trash, title, " " + time.strftime("%Y-%m-%d %H%M%S"))
    os.rename(src, os.path.join(trash, name + ".md"))
    out({"ok": True})


def cmd_import(folder, oldfile):
    old = os.path.expanduser(oldfile)
    if _notes(folder) or not os.path.isfile(old):
        out({"ok": True, "imported": False})
    with open(old, "rb") as f:
        data = f.read()
    if not data.decode("utf-8", "replace").strip():
        out({"ok": True, "imported": False})
    _write_new(os.path.join(folder, unique_title(folder, "Scratch") + ".md"), data)
    out({"ok": True, "imported": True})


def cmd_conflict(folder):
    [title] = _stdin("title")
    with open(_note(folder, title), "rb") as f:
        data = f.read()
    name = _free(folder, title, " (conflict %s)" % time.strftime("%Y-%m-%d %H%M"))
    _write_new(os.path.join(folder, name + ".md"), data)
    out({"ok": True, "title": name})


COMMANDS = {"list": cmd_list, "search": cmd_search, "new": cmd_new, "rename": cmd_rename, "trash": cmd_trash,
            "conflict": cmd_conflict}


def main(a):
    try:
        if len(a) == 3 and a[0] == "import":
            cmd_import(_folder(a[1]), a[2])
        elif len(a) == 2 and a[0] in COMMANDS:
            COMMANDS[a[0]](_folder(a[1]))
        else:
            fail("bad-input")
    except OSError:
        fail("io")
    except ValueError:                 # a name the file system can't encode
        fail("bad-input")


if __name__ == "__main__":
    main(sys.argv[1:])
