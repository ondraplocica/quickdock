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
  notes.py read <folder>       stdin {"title"}       -> {"ok", "text", "hash"}   hash: md5 hex of the file's bytes;
                                                        "not-a-note" for a link or anything else that isn't a regular
                                                        file, "not-utf8" for text that isn't UTF-8
  notes.py commit <pendingdir> [<key>]               -> one key: {"ok", "hash", "conflict": <title> | null}
                                                        all keys: {"ok", "failed": <keys left with an error>}
NoteBuffer saves an open note by writing <pendingdir>/<key>.<seq>.json = {"folder", "title", "text", "base"} first;
commit then writes them, oldest seq first, holding <key>.lock. key = md5 hex of folder + "/" + title, seq =
<13-digit ms>-<6-digit counter>, base = hash of the version the buffer last read or saved (null: none). For each: a
target that isn't a regular file -> "not-a-note", the pending file is kept and the key stops there; the text already on
disk -> nothing to write; a disk version other than base -> conflict copy of it first; then a temp file in the folder,
fsync, os.replace, and only then the pending file goes. A failed write -> "io", the pending file kept. A pending file
that doesn't parse or doesn't match its key is renamed to *.bad and skipped. pendingdir is created with mode 0700.
A note is {"title", "mtime": unix seconds, "open": unticked checkboxes, "snippet": <= 80 characters}: the first non-blank
line without leading #s, or for search the text around the first match. Lists are newest first.
Notes are the regular *.md files directly in the folder with UTF-8 names. Hidden files, subfolders and symlinks don't
count: a synced folder could hold a link to a private file. Paths must be absolute and may start with ~.
stdin is one JSON line. Failure: {"ok": false, "error": "bad-input" | "missing" | "not-a-note" | "not-utf8" | "io"}.
"""
import codecs, errno, fcntl, hashlib, io, json, os, re, shutil, stat, sys, tempfile, time, unicodedata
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
KEY = re.compile(r"[0-9a-f]{32}")
PENDING = re.compile(r"([0-9a-f]{32})\.([0-9]{13}-[0-9]{6})\.json")       # <key>.<seq>.json
# Invisible or direction-changing characters a title must not hide: zero-width space and non-joiner, LRM, RLM, BOM,
# bidi embeddings, overrides and isolates, line and paragraph separators. U+200D stays: emoji sequences use it.
INVISIBLE = frozenset("​‌‎‏﻿  " + "".join(map(chr, range(0x202A, 0x202F)))
                      + "".join(map(chr, range(0x2066, 0x206A))))


class NotANote(OSError):
    """Something other than a regular file (a link, a folder, a FIFO, ...) has a note's name."""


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


def _title_ok(title):
    """Titles from callers are names, never paths."""
    return isinstance(title, str) and bool(title) and "/" not in title and "\0" not in title \
        and not title.startswith(".") and _utf8(title)


def _name(folder, title):
    if not _title_ok(title):
        fail("bad-input")
    return os.path.join(folder, title + ".md")


def _note(folder, title):
    """Path of an existing note; a link is not a note."""
    p = _name(folder, title)
    try:
        if stat.S_ISREG(os.lstat(p).st_mode):
            return p
    except FileNotFoundError:
        pass
    fail("missing")


def _open_note(path):
    """A note opened for reading: never through a link (O_NOFOLLOW), and never a FIFO or device swapped in after the
    check (O_NONBLOCK, then fstat)."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as e:
        if e.errno == errno.ELOOP:
            raise NotANote(path) from None
        raise
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise NotANote(path)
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


def _copy_new(path, src, mode=None):
    """Copies the open file src to path through a hidden temp file in the same folder (mode 0600, or `mode`), then
    os.replace, which replaces a link at path instead of writing through it."""
    folder = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            if mode is not None:
                os.fchmod(f.fileno(), mode)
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
    try:                               # the rename itself survives a power cut only once the folder is synced
        dfd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    except OSError:
        pass


def _md5(data):
    return hashlib.md5(data, usedforsecurity=False).hexdigest()


def _disk(path):
    """(bytes, permission bits) of the note at path, or None if there is none. NotANote if something else is there."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(st.st_mode):
        raise NotANote(path)
    try:
        with _open_note(path) as f:
            return f.read(), stat.S_IMODE(os.fstat(f.fileno()).st_mode) & 0o777
    except FileNotFoundError:          # gone meanwhile
        return None


def _conflict_name(folder, title):
    return _free(folder, title, " (conflict %s)" % time.strftime("%Y-%m-%d %H%M"))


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
        name = _conflict_name(folder, title)
        _copy_new(os.path.join(folder, name + ".md"), f)
    out({"ok": True, "title": name})


def cmd_read(folder):
    [title] = _stdin("title")
    try:
        found = _disk(_name(folder, title))
    except NotANote:
        fail("not-a-note")
    if found is None:
        fail("missing")
    try:
        text = found[0].decode("utf-8")
    except UnicodeDecodeError:
        fail("not-utf8")
    out({"ok": True, "text": text, "hash": _md5(found[0])})


def _pending(path, key):
    """(folder, title, text as UTF-8 bytes, base) of a pending save; None if it doesn't parse or doesn't match key."""
    with open(path, "rb") as f:
        raw = f.read()
    try:
        j = json.loads(raw.decode("utf-8"))
    except (ValueError, RecursionError):
        return None
    if not isinstance(j, dict):
        return None
    folder, title, text, base = j.get("folder"), j.get("title"), j.get("text"), j.get("base")
    if not (isinstance(folder, str) and os.path.isabs(folder) and "\0" not in folder and _title_ok(title)
            and isinstance(text, str) and (base is None or isinstance(base, str))):
        return None
    try:
        if _md5((folder + "/" + title).encode("utf-8")) != key:
            return None
    except UnicodeEncodeError:
        return None
    return folder, title, text.encode("utf-8", "replace"), base


def _commit_key(pdir, key):
    """Commits the pending saves of one note, oldest first, holding <key>.lock; returns the output object."""
    lock = None
    try:
        lock = os.open(os.path.join(pdir, key + ".lock"), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        fcntl.flock(lock, fcntl.LOCK_EX)
        names = sorted((m[2], n) for n in os.listdir(pdir) if (m := PENDING.fullmatch(n)) and m[1] == key)
        done, conflict = None, None
        for _, name in names:
            p = os.path.join(pdir, name)
            save = _pending(p, key)
            if save is None:
                os.replace(p, p + ".bad")
                continue
            folder, title, data, base = save
            target = os.path.join(folder, title + ".md")
            try:
                found = _disk(target)
            except NotANote:
                return {"ok": False, "error": "not-a-note"}
            h = _md5(data)
            if found is None or _md5(found[0]) != h:
                if found is not None and _md5(found[0]) != base:
                    conflict = _conflict_name(folder, title)
                    _copy_new(os.path.join(folder, conflict + ".md"), io.BytesIO(found[0]))
                if not os.path.isdir(folder):
                    os.makedirs(folder, mode=0o700, exist_ok=True)
                    os.chmod(folder, 0o700)
                _copy_new(target, io.BytesIO(data), found[1] if found else None)
            os.unlink(p)
            done = h
        return {"ok": True, "hash": done, "conflict": conflict}
    except OSError:
        return {"ok": False, "error": "io"}
    finally:
        if lock is not None:
            os.close(lock)


def cmd_commit(pdir, key):
    if key is not None and not KEY.fullmatch(key):
        fail("bad-input")
    if not os.path.isdir(pdir):
        os.makedirs(pdir, mode=0o700, exist_ok=True)
        os.chmod(pdir, 0o700)
    if key is not None:
        out(_commit_key(pdir, key))
    keys = sorted({m[1] for n in os.listdir(pdir) if (m := PENDING.fullmatch(n))})
    out({"ok": True, "failed": sum(not _commit_key(pdir, k)["ok"] for k in keys)})


COMMANDS = {"list": cmd_list, "search": cmd_search, "new": cmd_new, "rename": cmd_rename, "trash": cmd_trash,
            "conflict": cmd_conflict}


def main(a):
    try:
        if len(a) == 3 and a[0] == "import":
            cmd_import(_folder(a[1]), a[2])
        elif len(a) in (2, 3) and a[0] == "commit":
            cmd_commit(_abspath(a[1]), a[2] if len(a) == 3 else None)
        elif len(a) == 2 and a[0] == "read":       # a read never creates the folder
            cmd_read(_abspath(a[1]))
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
