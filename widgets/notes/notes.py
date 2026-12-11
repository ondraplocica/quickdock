#!/usr/bin/env python3
"""Notes helper: a folder of Markdown notes, one <title>.md each (stdlib only). Run as `python3 -I notes.py <cmd> ...`.
  notes.py list <folder>                    -> {"ok", "notes": [note...]}   (creates the folder, mode 0700, if missing)
  notes.py search <folder>     stdin {"query"}       -> {"ok", "notes": [note...]}   title or text contains it, any case
  notes.py new <folder>        stdin {"title"}       -> {"ok", "title"}   an empty note; the title is made safe and unique
  notes.py rename <folder>     stdin {"from", "to"}  -> {"ok", "title"}
  notes.py trash <folder>      stdin {"title"}       -> {"ok"}   moves it to <folder>/.trash/<title> YYYY-MM-DD HHMMSS.md
  notes.py import <folder> <oldfile>                 -> {"ok", "imported": bool}   the old single notes file -> Scratch.md,
                                                        only while the folder has no notes and no .trash, and the old
                                                        file has text
  notes.py conflict <folder>   stdin {"title"}       -> {"ok", "title"}   copies the file on disk to
                                                        "<title> (conflict YYYY-MM-DD HHMM).md" and returns that title
A note is {"title", "mtime": unix seconds, "open": unticked checkboxes, "snippet": <= 80 characters}: the first non-blank
line without leading #s, or for search the text around the first match. Lists are newest first.
Notes are the regular *.md files directly in the folder with UTF-8 names. Hidden files, subfolders and symlinks don't
count: a synced folder could hold a link to a private file. Paths must be absolute and may start with ~.
stdin is one JSON line. Failure: {"ok": false, "error": "bad-input" | "missing" | "io"}.
"""
import codecs, json, os, re, shutil, stat, sys, tempfile, time, unicodedata
from typing import NoReturn

READ_MAX = 2 * 1024 * 1024        # list and search read at most this much of each file
SNIPPET = 80
TITLE_CHARS = 120
TITLE_BYTES = 200                 # leaves room in the 255-byte file name for " (conflict ...)" or a trash time stamp
NAME_MAX = 255
# A list item with an unticked box: the rule checkboxOnLine in notes.js uses (marker -, *, + or digits then . or ),
# any indent of spaces or tabs, at least one space or tab, then the box). Boxes in fenced code blocks don't count.
OPEN_BOX = re.compile(r"[ \t]*(?:[-*+]|[0-9]+[.)])[ \t]+\[ \]")
# A code fence, as fenceOn in notes.js: up to 3 spaces, 3 or more backticks or tildes, then the rest of the line.
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
# Invisible or direction-changing characters a title must not hide: zero-width space and non-joiner, LRM, RLM, BOM,
# bidi embeddings, overrides and isolates, line and paragraph separators. U+200D stays: emoji sequences use it.
INVISIBLE = frozenset("​‌‎‏﻿  " + "".join(map(chr, range(0x202A, 0x202F)))
                      + "".join(map(chr, range(0x2066, 0x206A))))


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
    """A title that is also a safe file name: / \\, control characters, lone surrogates and invisible or
    direction-changing characters become -; no leading dots or surrounding spaces; at most 120 characters (and 200
    bytes); empty becomes Untitled."""
    t = "".join("-" if c in "/\\" or c in INVISIBLE or unicodedata.category(c) in ("Cc", "Cs") else c for c in t)
    while True:
        s = t.strip().lstrip(".")
        if s == t:
            break
        t = s
    return _fit(t, TITLE_CHARS, TITLE_BYTES) or "Untitled"


def _free(folder, base, tail="", chars=NAME_MAX, own=None):
    """The first of '<base><tail>', '<base><tail> 2', ... whose .md file doesn't exist in folder (`own`, the name of
    the note being renamed, counts as free). base is shortened so the name keeps to `chars` characters and the file
    name to 255 bytes."""
    n = 1
    while True:
        extra = tail + (" %d" % n if n > 1 else "")
        name = _fit(base, chars - len(extra), NAME_MAX - len(os.fsencode(extra + ".md"))) + extra
        if name == own or not os.path.lexists(os.path.join(folder, name + ".md")):
            return name
        n += 1


def unique_title(folder, t, own=None):
    """safe_title(t), with " 2", " 3", ... when a note (or anything else) already has that name. `own`: the title of
    the note being renamed, whose name counts as free."""
    return _free(folder, safe_title(t), chars=TITLE_CHARS, own=own)


def _utf8(name):
    try:
        name.encode("utf-8")
        return True
    except UnicodeEncodeError:         # a file name that isn't UTF-8 comes back from listdir as surrogate escapes
        return False


def _abspath(arg):
    p = os.path.expanduser(arg)
    if not os.path.isabs(p) or "\0" in p:
        fail("bad-input")
    return p


def _folder(arg):
    """The folder argument as an absolute path; created with mode 0700 if missing."""
    f = _abspath(arg)
    if not os.path.isdir(f):
        os.makedirs(f, mode=0o700, exist_ok=True)
        os.chmod(f, 0o700)
    return f


def _note(folder, title):
    """Path of an existing note. Titles from callers are names, never paths; a link is not a note."""
    if not isinstance(title, str) or not title or "/" in title or "\0" in title or title.startswith(".") \
            or not _utf8(title):
        fail("bad-input")
    p = os.path.join(folder, title + ".md")
    try:
        if stat.S_ISREG(os.lstat(p).st_mode):
            return p
    except FileNotFoundError:
        pass
    fail("missing")


def _open_note(path):
    """A note opened for reading: never through a link (O_NOFOLLOW), and never a FIFO or device swapped in after the
    check (O_NONBLOCK, then fstat)."""
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError("not a regular file: " + path)
        return os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise


def _stdin(*keys):
    """The string fields `keys` of the one JSON line on stdin."""
    try:
        j = json.loads(sys.stdin.buffer.readline().decode("utf-8"))
    except Exception:                  # also RecursionError from deeply nested input
        fail("bad-input")
    if not isinstance(j, dict) or any(not isinstance(j.get(k), str) for k in keys):
        fail("bad-input")
    return [j[k] for k in keys]


def _copy_new(path, src):
    """Copies the open file src to path through a hidden temp file in the same folder, then os.replace."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            shutil.copyfileobj(src, f)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _has_text(f):
    """Whether the open file holds anything but white space, read in chunks."""
    dec = codecs.getincrementaldecoder("utf-8")("replace")
    while chunk := f.read(1 << 16):
        if dec.decode(chunk).strip():
            return True
    return bool(dec.decode(b"", final=True).strip())


def _notes(folder):
    """[(title, path, mtime)] for the notes in folder, newest first."""
    found = []
    for name in os.listdir(folder):
        if name.startswith(".") or not name.endswith(".md") or not _utf8(name):
            continue
        p = os.path.join(folder, name)
        try:
            st = os.lstat(p)
        except OSError:                # gone meanwhile
            continue
        if stat.S_ISREG(st.st_mode):
            found.append((name[:-3], p, int(st.st_mtime)))
    found.sort(key=lambda n: (-n[2], n[0].casefold()))
    return found


def _read(path):
    try:
        with _open_note(path) as f:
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


def _open_boxes(text):
    """Unticked boxes outside fenced code blocks, by the rules of checkboxOnLine and inFence in notes.js: a backtick
    fence's info string holds no backtick; the closing fence has the same character, is at least as long and has only
    spaces or tabs after it; a fence never closed hides the rest of the note."""
    n, fence = 0, None
    for line in text.replace("\r\n", "\n").split("\n"):
        f = FENCE.match(line)
        if fence:
            if f and f[1][0] == fence[0] and len(f[1]) >= len(fence) and not f[2].strip(" \t"):
                fence = None
        elif f and not (f[1][0] == "`" and "`" in f[2]):
            fence = f[1]
        elif OPEN_BOX.match(line):
            n += 1
    return n


def _item(title, mtime, text, snippet=None):
    return {"title": title, "mtime": mtime, "open": _open_boxes(text),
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
    if new == old:
        out({"ok": True, "title": old})
    title = unique_title(folder, new, own=old)
    if title != old:
        os.rename(src, os.path.join(folder, title + ".md"))
    out({"ok": True, "title": title})


def cmd_trash(folder):
    [title] = _stdin("title")
    src = _note(folder, title)
    trash = os.path.join(folder, ".trash")
    try:
        os.mkdir(trash, 0o700)
    except FileExistsError:
        pass
    if not stat.S_ISDIR(os.lstat(trash).st_mode):          # a link would move the note out of the folder
        raise OSError("not a folder: " + trash)
    name = _free(trash, title, " " + time.strftime("%Y-%m-%d %H%M%S"))
    os.rename(src, os.path.join(trash, name + ".md"))
    out({"ok": True})


def cmd_import(folder, oldfile):
    old = _abspath(oldfile)
    # A .trash means notes were made here and thrown away: a trashed Scratch must not come back.
    if _notes(folder) or os.path.lexists(os.path.join(folder, ".trash")) or not os.path.isfile(old):
        out({"ok": True, "imported": False})
    with open(old, "rb") as f:
        if not _has_text(f):
            out({"ok": True, "imported": False})
        f.seek(0)
        _copy_new(os.path.join(folder, unique_title(folder, "Scratch") + ".md"), f)
    out({"ok": True, "imported": True})


def cmd_conflict(folder):
    [title] = _stdin("title")
    with _open_note(_note(folder, title)) as f:
        name = _free(folder, title, " (conflict %s)" % time.strftime("%Y-%m-%d %H%M"))
        _copy_new(os.path.join(folder, name + ".md"), f)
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
