#!/usr/bin/env python3
"""Notes helper: a folder of Markdown notes, one <title>.md each (stdlib only). Run as `python3 -I notes.py <cmd> ...`.
  notes.py list <folder>                    -> {"ok", "notes": [note...]}   (creates the folder, mode 0700, if missing)
  notes.py search <folder>     stdin {"query"}       -> {"ok", "notes": [note...]}   title or text contains it, any case
  notes.py new <folder>        stdin {"title"}       -> {"ok", "title"}   an empty note; the title is made safe and unique
  notes.py rename <folder> [<pendingdir> [<pendingdir2>]]   stdin {"from", "to", "pause"?, "create"?, "taken"?}
                                                     -> {"ok", "title", "created": bool}   see "A rename" below
  notes.py trash <folder>      stdin {"title"}       -> {"ok"}   moves it to <folder>/.trash/<title> YYYY-MM-DD HHMMSS.md
  notes.py import <folder> <oldfile>                 -> {"ok", "imported": bool}   the old single notes file -> Scratch.md,
                                                        only while the folder has no notes and no .trash, and the old
                                                        file has text
  notes.py conflict <folder>   stdin {"title"}       -> {"ok", "title"}   (tests only) copies the file on disk to
                                                        "<title> (conflict YYYY-MM-DD HHMM).md" and returns that title
  notes.py read <folder>       stdin {"title"}       -> {"ok", "text", "hash", "readonly"}   hash: md5 hex of the
                                                        file's bytes; readonly: no write permission. "not-a-note" for a
                                                        link or anything else that isn't a regular file, "not-utf8" for
                                                        text that isn't UTF-8, "too-big" over 2 MB
  notes.py commit <pendingdir> [<pendingdir2>] [<key>]
                                                     -> one key: {"ok", "hash", "conflict": <title> | null}; a failure
                                                        also has "text", the newest pending text of the note
                                                        all keys: {"ok", "failed": <keys left with an error>}
  notes.py commit-stdin <pendingdir> [<pendingdir2>] <key>   stdin {"folder", "title", "text", "base", "seq"}
                                                     -> as commit for one key, with one more save from stdin: a text
                                                        NoteBuffer couldn't write to a pending file
  notes.py settle <pendingdir> [<pendingdir2>] <key>   stdin {"pause"}   -> {"ok"}   see "A rename" below
NoteBuffer saves an open note by writing <pendingdir>/<key>.<seq>.json = {"folder", "title", "text", "base"} first;
commit then writes them oldest seq first, holding <key>.lock in each folder; a folder that can't take the lock and holds
none of the note's saves is skipped, and with no lock at all nothing is written ("io"). A lock file stays, and holds the
seq of the newest save written for the note. A second folder holds what a buffer saved on destruction while the first
couldn't be written; a folder that doesn't exist and can't be made holds nothing. The save from stdin goes in by its seq
among the pending ones. A save whose seq is at or below the lock file's (a newer save was written before: one from
stdin, or one sent on late after a rename) is kept as a conflict copy instead, unless the note holds its text, so a note
never goes back to an older text. Such a save is still written when its base is the note on disk: it was made from that
very version, so it can't set the note back. That is the case after the clock went back (a new buffer's seqs are then
lower than the lock file's).
key = md5 hex of folder + "/" + title, seq = <13-digit ms>-<6-digit counter>, base = hash of the version the buffer last
read or saved (null: none); a save may also have "pause" (see "A rename"). For each save: a target that isn't a regular
file -> "not-a-note", a note without write permission -> "read-only", and a missing folder while base isn't null (a
volume that isn't mounted?) -> "missing": the pending file is kept and the key stops there; the text already on disk ->
nothing to write; a disk version other than base -> conflict copy of it first (an empty note counts as none when base is
null: there is nothing to keep); then the temp file .<key>.<random>.tmp in the folder (the conflict copy's too; removing
any a killed run left), fsync and os.replace. If the note changed after the check, the save starts again from the check
instead. Only then the pending file goes. A failed write -> "io", the pending file kept. A pending file that doesn't
parse or doesn't match its key is renamed to *.bad and skipped. Pending folders are made with mode 0700, or set to it.
A rename while a NoteBuffer holds the note: the store pauses the buffer with a pause id (md5 hex), commits the note,
then runs rename with the pending folders and that id. A flush of the paused buffer (closing the dropdown, closeAll,
destruction) still writes what was typed to a pending file under the old title, marked {"pause": id}, but never commits
it; such a file may come after the note's file moved, since the dock writes pending files without the lock. So rename,
holding the old key's lock, first records where the note goes in <old key>.moved in each pending folder it locked =
{"pause", "folder", "from", "to", "created", "dev", "ino"}, dev and ino being those of the file it moves (null when
"created"), and only then moves the file. With "create" and no file under the old title (Scratch before anything was
typed) it makes the new title as an empty note instead: "created". A new title that cleans to the old one moves nothing:
the empty note is made under it, with no record. The new title is made safe and unique, and is none of "taken" (the
titles the dock's other buffers hold, also ones not written yet). The move never replaces a file: it links the note
under the new title and then removes the old name, and if something took the new title meanwhile (a commit of that note,
which holds another lock), it picks the next free title, records it, and tries again. Every commit of the old key,
holding its lock, first sends that pause's saves on to the new title (same seq and base; a null base becomes the empty
note's hash when "created") once the rename has happened: it made the note, or the file under the old title, if any,
isn't the one it moved (a new note may have that title now). A commit of one key then commits the new key too; a commit
of all keys first sends on for every key with a record, then commits them all, so each note's saves go in by seq, those
sent on among them. Once the buffer has moved along, the store runs settle, which sends them on the same way and removes
the records; until settle succeeds the store keeps the buffer paused and runs it again. So a save recorded under the old
title never brings the old file back, also after a SIGTERM in between: the next start's commit sends it on. A record
left by a SIGTERM stays, harmless: no later save carries its pause. If the move fails, the records are removed.
A note is {"title", "mtime": unix seconds, "open": unticked checkboxes, "snippet": <= 80 characters}: the first non-blank
line without leading #s, or for search the text around the first match. Lists are newest first.
Notes are the regular *.md files directly in the folder with UTF-8 names. Hidden files, subfolders and symlinks don't
count: a synced folder could hold a link to a private file. Paths must be absolute and may start with ~.
stdin is one JSON line. Failure: {"ok": false, "error": "bad-input" | "missing" | "not-a-note" | "not-utf8" | "too-big"
| "read-only" | "io"}.
Anytype, through the local API of the running app (see the spec's Constraints for what it returns):
  notes.py at-status     (tests only)                 -> {"ok", "state": "ok" | "no-key" | "not-running" | "bad-key"}
  notes.py at-spaces                                  -> {"ok", "spaces": [{"id", "name"}]}
  notes.py at-search   stdin {"query"}                -> {"ok", "results": [{"id", "space", "name", "type", "snippet"}]}
                                                         all spaces, newest change first, at most 20; no archived pages
  notes.py at-get      stdin {"space", "id"}          -> {"ok", "name", "markdown"}   the spaces Anytype puts at the end
                                                         of every line removed; the title isn't in the Markdown;
                                                         "too-big" over 2 MB
  notes.py at-create   stdin {"space", "name", "body"} -> {"ok", "id"}   a new page (type "page"); Anytype shows the
                                                         name as its title, so a first line "# <name>" (and the blank
                                                         lines after it) is left out of the body
The key is the field "token" of ~/.config/quickdock/credentials/anytype.json, as scripts/accounts.py cred-set writes it.
It goes only into the Authorization header of a request to the API's address: no proxy, no redirect, and never into
output or an error. The helper only reads and creates; it never sends PATCH or DELETE. QUICKDOCK_ANYTYPE_URL and
QUICKDOCK_ANYTYPE_TIMEOUT change the address and the 5 s timeout, for tests. Failure: {"ok": false, "error": "no-key" |
"not-running" (nothing listens) | "bad-key" (401; or 403: a key without read and write on all spaces) | "rate-limit"
(429: creates only) | "timeout" | "http-<code>" (an unknown object gets 500, not 404) | "bad-answer" | "io" |
"too-big" | "bad-input" (also for a space or object id that isn't letters, digits, ".", "_" and "-")}.
"""
import codecs, errno, fcntl, hashlib, io, json, os, re, shutil, stat, sys, tempfile, time, unicodedata
from typing import NoReturn, TypeGuard

READ_MAX = 2 * 1024 * 1024        # list and search read at most this much of each file; read refuses more
TRIES = 5                         # a commit gives up ("io") on a note that changes under it this many times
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
SEQ = re.compile(r"[0-9]{13}-[0-9]{6}")
PENDING = re.compile(r"([0-9a-f]{32})\.([0-9]{13}-[0-9]{6})\.json")       # <key>.<seq>.json
# Invisible or direction-changing characters a title must not hide: zero-width space and non-joiner, LRM, RLM, BOM,
# bidi embeddings, overrides and isolates, line and paragraph separators. U+200D stays: emoji sequences use it.
INVISIBLE = frozenset("​‌‎‏﻿  " + "".join(map(chr, range(0x202A, 0x202F)))
                      + "".join(map(chr, range(0x2066, 0x206A))))


class NotANote(OSError):
    """Something other than a regular file (a link, a folder, a FIFO, ...) has a note's name."""


class TooBig(OSError):
    """A note longer than READ_MAX."""


class Gone(OSError):
    """The folder of a note that was read before is missing."""


class ReadOnly(OSError):
    """A note without write permission."""


def _before_replace(path):
    """Runs right before a commit replaces the note at path. Tests use it to change the note at that moment."""


def _before_move(path):
    """Runs right before a rename moves the note to path. Tests use it to put a file there at that moment."""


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


def _free(folder, base, tail="", chars=NAME_MAX, own=None, taken=()):
    """The first of '<base><tail>', '<base><tail> 2', ... whose .md file doesn't exist in folder and that isn't in
    `taken` (`own`, the name of the note being renamed, counts as free). base is shortened so the name keeps to `chars`
    characters and the file name to 255 bytes."""
    n = 1
    while True:
        extra = tail + (" %d" % n if n > 1 else "")
        name = _fit(base, chars - len(extra), NAME_MAX - len(os.fsencode(extra + ".md"))) + extra
        if name == own or name not in taken and not os.path.lexists(os.path.join(folder, name + ".md")):
            return name
        n += 1


def unique_title(folder, t, own=None, taken=()):
    """safe_title(t), with " 2", " 3", ... when a note (or anything else) already has that name, or it is in `taken`.
    `own`: the title of the note being renamed, whose name counts as free."""
    return _free(folder, safe_title(t), chars=TITLE_CHARS, own=own, taken=taken)


def _move(src, dst):
    """Moves the file src to dst, never replacing what is at dst (FileExistsError then): a hard link of src itself (not
    what a link there points to), then src goes. On a file system without hard links (vfat, some FUSE mounts) it
    renames after a check, which a file made in between would still lose to."""
    try:
        os.link(src, dst, follow_symlinks=False)
    except FileExistsError:
        raise
    except OSError as e:
        if e.errno not in (errno.EPERM, errno.EOPNOTSUPP, errno.ENOTSUP, errno.ENOSYS):
            raise
        if os.path.lexists(dst):
            raise FileExistsError(errno.EEXIST, os.strerror(errno.EEXIST), dst) from None
        os.rename(src, dst)
        return
    os.unlink(src)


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


def _title_ok(title) -> TypeGuard[str]:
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


def _json():
    """The one JSON line on stdin, an object."""
    try:
        j = json.loads(sys.stdin.buffer.readline().decode("utf-8"))
    except Exception:                  # also RecursionError from deeply nested input
        fail("bad-input")
    if not isinstance(j, dict):
        fail("bad-input")
    return j


def _stdin(*keys):
    """The string fields `keys` of the one JSON line on stdin."""
    j = _json()
    if any(not isinstance(j.get(k), str) for k in keys):
        fail("bad-input")
    return [j[k] for k in keys]


def _copy_new(path, src, mode=None, prefix=".", ready=None):
    """Copies the open file src to path through a hidden temp file <prefix><random>.tmp in the same folder (mode 0600,
    or `mode`), then os.replace, which replaces a link at path instead of writing through it. `ready` runs right
    before the replace; if it returns False, path stays as it is and so does the result, False."""
    folder = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=prefix, suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            if mode is not None:
                os.fchmod(f.fileno(), mode)
            shutil.copyfileobj(src, f)
            f.flush()
            os.fsync(f.fileno())
        if ready is not None and not ready():
            os.unlink(tmp)
            return False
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
    return True


def _md5(data):
    return hashlib.md5(data, usedforsecurity=False).hexdigest()


def _disk(path, limit=None):
    """(bytes, permission bits) of the note at path, or None if there is none. NotANote if something else is there,
    TooBig if it is longer than `limit` bytes."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(st.st_mode):
        raise NotANote(path)
    try:
        with _open_note(path) as f:
            if limit is not None and os.fstat(f.fileno()).st_size > limit:
                raise TooBig(path)
            data = f.read() if limit is None else f.read(limit + 1)
            if limit is not None and len(data) > limit:          # grew meanwhile
                raise TooBig(path)
            return data, stat.S_IMODE(os.fstat(f.fileno()).st_mode) & 0o777
    except FileNotFoundError:          # gone meanwhile
        return None


def _seen(path):
    """What shows that the file at path changed: (inode, size, mtime, ctime), or None while it is missing."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    return st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns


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


def cmd_rename(folder, pdirs):
    j = _json()
    old, new, pause, create = j.get("from"), j.get("to"), j.get("pause"), j.get("create", False)
    taken = j.get("taken", [])
    if not isinstance(new, str) or not (pause is None or isinstance(pause, str) and KEY.fullmatch(pause)) \
            or not isinstance(create, bool) or not isinstance(taken, list) or any(not isinstance(t, str) for t in taken):
        fail("bad-input")
    taken = set(taken) - {old}
    src = _name(folder, old)
    key = _md5((folder + "/" + old).encode("utf-8"))
    locks = []
    try:
        # a commit of the note that holds the lock writes before the file moves; one that comes later sends on
        held = _lock(_pdirs(pdirs), key, locks) if pdirs else []
        try:
            st = os.lstat(src)
        except FileNotFoundError:
            st = None
        there = st is not None and stat.S_ISREG(st.st_mode)
        if not there and not create:
            fail("missing")
        if there and new == old:
            out({"ok": True, "title": old, "created": False})
        while True:
            title = unique_title(folder, new, own=old if there else None, taken=taken)
            if there and title == old:
                out({"ok": True, "title": old, "created": False})
            dst = os.path.join(folder, title + ".md")
            records = []
            try:
                # a new note under the old title (a name that cleans to it) moves nothing: no record
                if held and pause is not None and title != old:
                    record = json.dumps({"pause": pause, "folder": folder, "from": old, "to": title,
                                         "created": not there, "dev": st.st_dev if st and there else None,
                                         "ino": st.st_ino if st and there else None}).encode("utf-8")
                    for pdir in held:
                        records.append(os.path.join(pdir, key + ".moved"))
                        _copy_new(records[-1], io.BytesIO(record), prefix="." + key + ".")
                _before_move(dst)
                if there:
                    _move(src, dst)
                else:
                    os.close(os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
                break
            except BaseException as e:
                for record in records:
                    try:
                        os.unlink(record)
                    except OSError:
                        pass
                # something took the title after the pick (a commit of that note holds another lock): the next free one
                if isinstance(e, FileExistsError) and os.path.lexists(dst):
                    continue
                raise
    finally:
        for lock in locks:
            os.close(lock)
    out({"ok": True, "title": title, "created": not there})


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
        found = _disk(_name(folder, title), READ_MAX)
    except NotANote:
        fail("not-a-note")
    except TooBig:
        fail("too-big")
    if found is None:
        fail("missing")
    try:
        text = found[0].decode("utf-8")
    except UnicodeDecodeError:
        fail("not-utf8")
    out({"ok": True, "text": text, "hash": _md5(found[0]), "readonly": not os.access(_name(folder, title), os.W_OK)})


def _save(j):
    """(key, folder, title, text as UTF-8 bytes, base) of a save {"folder", "title", "text", "base"}; None if it isn't
    one."""
    if not isinstance(j, dict):
        return None
    folder, title, text, base = j.get("folder"), j.get("title"), j.get("text"), j.get("base")
    if not (isinstance(folder, str) and os.path.isabs(folder) and "\0" not in folder and _title_ok(title)
            and isinstance(text, str) and (base is None or isinstance(base, str))):
        return None
    try:
        key = _md5((folder + "/" + title).encode("utf-8"))
    except UnicodeEncodeError:
        return None
    return key, folder, title, text.encode("utf-8", "replace"), base


def _pending(path, key):
    """(save, pause) of a pending file: the save as _save gives it, and the pause it was recorded in (None: none); None
    if it doesn't parse or doesn't match key."""
    with open(path, "rb") as f:
        raw = f.read()
    try:
        j = json.loads(raw.decode("utf-8"))
    except (ValueError, RecursionError):
        return None
    save = _save(j)
    if not save or save[0] != key:
        return None
    pause = j.get("pause")
    return (save, pause) if pause is None or isinstance(pause, str) and KEY.fullmatch(pause) else None


def _sweep(folder, key):
    """Removes the temp files a killed commit of this note left behind."""
    for n in os.listdir(folder):
        if n.startswith("." + key + ".") and n.endswith(".tmp"):
            try:
                os.unlink(os.path.join(folder, n))
            except OSError:
                pass


def _write(key, folder, title, data, base):
    """Writes one save by the rules above; returns the title of the conflict copy it made, or None."""
    target = os.path.join(folder, title + ".md")
    conflict = None
    for _ in range(TRIES):
        seen = _seen(target)
        found = _disk(target)
        if found is not None and _md5(found[0]) == _md5(data):
            return conflict
        if found is None and not os.path.isdir(folder):
            if base is not None:
                raise Gone(folder)
            os.makedirs(folder, mode=0o700, exist_ok=True)
            os.chmod(folder, 0o700)
        if found is not None and not os.access(target, os.W_OK):
            raise ReadOnly(target)
        _sweep(folder, key)
        if found is not None and _md5(found[0]) != base and (found[0] or base is not None):
            conflict = _conflict_name(folder, title)
            _copy_new(os.path.join(folder, conflict + ".md"), io.BytesIO(found[0]), prefix="." + key + ".")

        def unchanged():
            _before_replace(target)
            return _seen(target) == seen
        if _copy_new(target, io.BytesIO(data), found[1] if found else None, "." + key + ".", unchanged):
            return conflict
    raise OSError(errno.EAGAIN, "the note keeps changing", target)


def _made_from_disk(save):
    """Whether a save's base is the version of the note on disk now."""
    _, folder, title, _, base = save
    found = _disk(os.path.join(folder, title + ".md"))
    return base is not None and found is not None and _md5(found[0]) == base


def _keep(key, folder, title, data, base):
    """A save older than one already written: kept as a conflict copy unless the note holds its text; returns the
    copy's title or None."""
    found = _disk(os.path.join(folder, title + ".md"))
    if found is not None and _md5(found[0]) == _md5(data):
        return None
    if not os.path.isdir(folder):
        raise Gone(folder)
    name = _conflict_name(folder, title)
    _copy_new(os.path.join(folder, name + ".md"), io.BytesIO(data), prefix="." + key + ".")
    return name


def _last(locks):
    """The seq of the newest save written for a note, as its lock files record it; "" for none."""
    last = ""
    for fd in locks:
        v = os.pread(fd, 64, 0).decode("ascii", "replace").strip()
        if SEQ.fullmatch(v) and v > last:
            last = v
    return last


def _mark(locks, seq):
    for fd in locks:
        os.ftruncate(fd, 0)
        os.pwrite(fd, seq.encode("ascii"), 0)


def _keys(pdir, key=None):
    """[(seq, name)] of the pending files in pdir for key, or for every key if None; oldest first."""
    return sorted((m[2], n) for n in os.listdir(pdir) if (m := PENDING.fullmatch(n)) and key in (None, m[1]))


def _saves(pdirs, key, aside=True):
    """[(seq, folder index, path, save, pause)] of one note's pending saves in all folders, oldest first; a file that
    doesn't hold one is renamed to *.bad (`aside`) or skipped."""
    found = []
    for i, pdir in enumerate(pdirs):
        found += [(seq, i, os.path.join(pdir, name)) for seq, name in _keys(pdir, key)]
    saves = []
    for seq, i, p in sorted(found):
        sp = _pending(p, key)
        if sp is not None:
            saves.append((seq, i, p) + sp)
        elif aside:
            os.replace(p, p + ".bad")
    return saves


def _record(j, key):
    """Whether j is a rename record of the note with this key (see "A rename")."""
    if not isinstance(j, dict):
        return False
    pause, folder, old, created = j.get("pause"), j.get("folder"), j.get("from"), j.get("created")
    if not (isinstance(pause, str) and KEY.fullmatch(pause) and isinstance(folder, str) and os.path.isabs(folder)
            and "\0" not in folder and _title_ok(old) and _title_ok(j.get("to")) and isinstance(created, bool)
            and (created or type(j.get("dev")) is int and type(j.get("ino")) is int)):
        return False
    try:
        return _md5((folder + "/" + old).encode("utf-8")) == key
    except UnicodeEncodeError:
        return False


def _records(pdirs, key):
    """[(path, record)] of the renames recorded for a note; a record that doesn't parse or doesn't match key is renamed
    to *.bad."""
    found = []
    for pdir in pdirs:
        p = os.path.join(pdir, key + ".moved")
        try:
            with open(p, "rb") as f:
                j = json.loads(f.read().decode("utf-8"))
        except FileNotFoundError:
            continue
        except (ValueError, RecursionError):
            j = None
        if _record(j, key):
            found.append((p, j))
        else:
            os.replace(p, p + ".bad")
    return found


def _moved(r):
    """Whether the recorded rename happened: it made the new title, or the file it moved no longer has the old title
    (a new note may have it now)."""
    if r["created"]:
        return True
    try:
        st = os.lstat(os.path.join(r["folder"], r["from"] + ".md"))
    except FileNotFoundError:
        return True
    return (st.st_dev, st.st_ino) != (r["dev"], r["ino"])


def _forward(pdirs, key, dests):
    """Sends the note's saves that a recorded rename paused on to the new title, once that rename happened: each
    becomes a pending file of the new key with the same seq, then the old one goes. Adds the new keys to `dests`.
    Called holding key's lock."""
    recs = {r["pause"]: r for _, r in _records(pdirs, key)}
    if not recs:
        return
    for seq, i, p, save, pause in _saves(pdirs, key):
        r = recs.get(pause)
        if r is None or not _moved(r):
            continue
        with open(p, "rb") as f:
            j = json.loads(f.read().decode("utf-8"))
        j["title"] = r["to"]
        if j.get("base") is None and r["created"]:
            j["base"] = _md5(b"")
        del j["pause"]
        dest = _md5((r["folder"] + "/" + r["to"]).encode("utf-8"))
        _copy_new(os.path.join(pdirs[i], "%s.%s.json" % (dest, seq)), io.BytesIO(json.dumps(j).encode("utf-8")),
                  prefix="." + dest + ".")
        os.unlink(p)
        dests.add(dest)


def _newest(pdirs, key):
    """The newest pending text of a note, or None."""
    try:
        saves = _saves(pdirs, key, aside=False)
        return saves[-1][3][3].decode("utf-8") if saves else None
    except OSError:
        return None


def _lock(pdirs, key, locks):
    """Takes <key>.lock in each pending folder, always in the same order (two runs can't deadlock), adding the open
    files to `locks`; returns the folders locked. A folder that can't take the lock and holds none of the note's saves
    is skipped (read-only: no run can lock it, nor leave a save of the note in it); with no lock at all, OSError."""
    held = []
    for pdir in pdirs:
        try:
            locks.append(os.open(os.path.join(pdir, key + ".lock"), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600))
        except OSError:
            if _keys(pdir, key):
                raise
            continue
        held.append(pdir)
        fcntl.flock(locks[-1], fcntl.LOCK_EX)
    if not held:
        raise OSError(errno.EACCES, "no folder takes the lock", key)
    return held


def _commit_key(pdirs, key, sent=None, dests=None):
    """Commits the pending saves of one note in all folders, and `sent` = (seq, save) from stdin, oldest first, holding
    <key>.lock in each folder; returns the output object. Saves a recorded rename paused go on to the new title first;
    their keys are added to `dests`."""
    locks = []
    try:
        if sent is None and not any(_keys(pdir, key) for pdir in pdirs):
            return {"ok": True, "hash": None, "conflict": None}
        _lock(pdirs, key, locks)
        _forward(pdirs, key, set() if dests is None else dests)
        last = _last(locks)
        saves = _saves(pdirs, key)                           # listed again: a run this one waited for took some
        if sent is not None:
            saves = sorted(saves + [(sent[0], len(pdirs), None, sent[1], None)], key=lambda s: s[:2])
        done, conflict = None, None
        for seq, _, p, save, _ in saves:
            if seq <= last and not _made_from_disk(save):   # a newer save is in already, or this one is
                conflict = _keep(*save) or conflict
            else:
                conflict = _write(*save) or conflict
                done = _md5(save[3])
                last = max(last, seq)
                _mark(locks, last)
            if p is not None:
                os.unlink(p)
        return {"ok": True, "hash": done, "conflict": conflict}
    except OSError as e:
        r = {"ok": False, "error": "not-a-note" if isinstance(e, NotANote) else "missing" if isinstance(e, Gone)
             else "read-only" if isinstance(e, ReadOnly) else "io"}
        newest = _newest(pdirs, key)
        return r if newest is None else dict(r, text=newest)
    finally:
        for lock in locks:
            os.close(lock)


def _private(pdir):
    """(device, inode) of a pending folder, created with mode 0700 if missing and made 0700 if others can read it; None
    if it is missing and can't be made."""
    if not os.path.isdir(pdir):
        try:
            os.makedirs(pdir, mode=0o700, exist_ok=True)
            os.chmod(pdir, 0o700)
        except OSError:
            return None
    st = os.stat(pdir)
    if st.st_mode & 0o077:
        try:
            os.chmod(pdir, 0o700)
        except OSError:
            pass
    return st.st_dev, st.st_ino


def _pdirs(pdirs):
    """The pending folders that are there or could be made (see _private)."""
    ids = [_private(pdir) for pdir in pdirs]
    if len(set(ids) - {None}) < len(ids) - ids.count(None):      # one folder twice: its lock would block itself
        fail("bad-input")
    return [pdir for pdir, i in zip(pdirs, ids) if i is not None]


def _send_on(pdirs, key, pause=None):
    """Holding key's lock, sends on what its recorded renames paused (_forward); then drops the records of `pause`."""
    locks = []
    try:
        _lock(pdirs, key, locks)
        _forward(pdirs, key, set())
        for p, r in _records(pdirs, key):
            if r["pause"] == pause:
                os.unlink(p)
    finally:
        for lock in locks:
            os.close(lock)


def cmd_commit(pdirs, key, sent=None):
    pdirs = _pdirs(pdirs)
    if key is not None:
        dests = set()
        r = _commit_key(pdirs, key, sent, dests)
        for k in sorted(dests - {key}):
            _commit_key(pdirs, k)
        out(r)
    # Every note with a recorded rename sends on first, so each note's saves, those sent on among them, then go in by
    # seq. One that fails here tries again in its own commit below, which reports it.
    for k in sorted({n[:-6] for pdir in pdirs for n in os.listdir(pdir) if n.endswith(".moved")
                     and KEY.fullmatch(n[:-6])}):
        try:
            _send_on(pdirs, k)
        except OSError:
            pass
    keys = sorted({m[1] for pdir in pdirs for n in os.listdir(pdir) if (m := PENDING.fullmatch(n))})
    out({"ok": True, "failed": sum(not _commit_key(pdirs, k)["ok"] for k in keys)})


def cmd_settle(pdirs, key):
    [pause] = _stdin("pause")
    if not KEY.fullmatch(pause):
        fail("bad-input")
    _send_on(_pdirs(pdirs), key, pause)
    out({"ok": True})


def _sent(key):
    """(seq, save) of the save on stdin for key."""
    try:
        j = json.loads(sys.stdin.buffer.readline().decode("utf-8"))
    except Exception:                  # also RecursionError from deeply nested input
        fail("bad-input")
    save = _save(j)
    seq = j.get("seq") if isinstance(j, dict) else None
    if save is None or save[0] != key or not isinstance(seq, str) or not SEQ.fullmatch(seq):
        fail("bad-input")
    return seq, save


AT_URL = "http://127.0.0.1:31009"    # where Anytype listens; not "localhost", which a resolver could point elsewhere
AT_VERSION = "2025-11-08"
AT_TIMEOUT = 5.0
AT_LIMIT = 16 * 1024 * 1024       # the most of an answer the helper reads
AT_KEY = re.compile(r"[\x21-\x7e]+")  # what a header can carry as is
AT_SORT = {"property_key": "last_modified_date", "direction": "desc"}
AT_ID = re.compile(r"[A-Za-z0-9._-]{1,200}")  # what an Anytype id is made of


class AtError(Exception):
    """An Anytype call failed; code is the error the command answers with."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


def _at_key():
    """The Anytype key from its credential file. AtError "no-key" without one, "bad-key" for one no header can carry
    (checked here, so it never ends up in an exception message)."""
    path = os.path.join(os.path.expanduser("~"), ".config", "quickdock", "credentials", "anytype.json")
    try:
        with open(path, encoding="utf-8") as f:
            j = json.load(f)
    except (OSError, ValueError, RecursionError):
        raise AtError("no-key") from None
    key = j.get("token") if isinstance(j, dict) else None
    if not isinstance(key, str) or not key.strip():
        raise AtError("no-key")
    key = key.strip()
    if not AT_KEY.fullmatch(key):
        raise AtError("bad-key")
    return key


def _net(e):
    """The error code of a failed connection."""
    if isinstance(e, TimeoutError):
        return "timeout"
    return "not-running" if isinstance(e, ConnectionRefusedError) else "io"


def _at(method, path, body=None):
    """The JSON object Anytype's local API answers a request with; AtError if it fails. urllib is imported here, as
    only these commands need it."""
    import http.client, urllib.error, urllib.request

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *a, **k):
            return None                # a 3xx is an error: the key never goes to another address

    key = _at_key()
    try:
        timeout = float(os.environ.get("QUICKDOCK_ANYTYPE_TIMEOUT") or AT_TIMEOUT)
    except ValueError:
        timeout = AT_TIMEOUT
    headers = {"Anytype-Version": AT_VERSION, "Authorization": "Bearer " + key, "Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    # ProxyHandler({}): a proxy set in the environment never sees the key.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)
    try:
        req = urllib.request.Request((os.environ.get("QUICKDOCK_ANYTYPE_URL") or AT_URL) + path, data=data,
                                     headers=headers, method=method)
        with opener.open(req, timeout=timeout) as r:
            raw = r.read(AT_LIMIT + 1)
    except urllib.error.HTTPError as e:
        e.close()
        raise AtError("bad-key" if e.code in (401, 403) else "rate-limit" if e.code == 429 else "http-%d" % e.code) \
            from None
    except urllib.error.URLError as e:
        raise AtError(_net(e.reason)) from None
    except (OSError, http.client.HTTPException, ValueError) as e:
        raise AtError(_net(e)) from None
    try:
        j = json.loads(raw) if len(raw) <= AT_LIMIT else None
    except (ValueError, RecursionError):
        j = None
    if not isinstance(j, dict):
        raise AtError("bad-answer")
    return j


def _str(v):
    return v if isinstance(v, str) else ""


def _seg(*ids):
    """Anytype ids as path segments. An id that isn't AT_ID, or is "." or "..", is refused: none can be more of the
    path than one segment, and none needs escaping."""
    if any(not isinstance(i, str) or not AT_ID.fullmatch(i) or i in (".", "..") for i in ids):
        fail("bad-input")
    return ids


def _list(j, key):
    """The list j[key] of an answer, its objects only."""
    v = j.get(key)
    if not isinstance(v, list):
        raise AtError("bad-answer")
    return [o for o in v if isinstance(o, dict)]


def cmd_at_status():
    try:
        _at("GET", "/v1/spaces")
    except AtError as e:
        if e.code not in ("no-key", "not-running", "bad-key"):
            raise
        out({"ok": True, "state": e.code})
    out({"ok": True, "state": "ok"})


def cmd_at_spaces():
    out({"ok": True, "spaces": [{"id": s["id"], "name": _str(s.get("name"))}
                                for s in _list(_at("GET", "/v1/spaces"), "data") if isinstance(s.get("id"), str)]})


def cmd_at_search():
    query, = _stdin("query")
    res = []
    for o in _list(_at("POST", "/v1/search?limit=20", {"query": query, "sort": AT_SORT}), "data"):
        if o.get("archived") is True or not _str(o.get("id")) or not _str(o.get("space_id")):
            continue
        t = o.get("type")
        res.append({"id": o["id"], "space": o["space_id"], "name": _str(o.get("name")),
                    "type": _str(t.get("name")) if isinstance(t, dict) else "",
                    "snippet": " ".join(_str(o.get("snippet")).split())[:SNIPPET]})
    out({"ok": True, "results": res})


def cmd_at_get():
    j = _json()
    space, oid = _seg(j.get("space"), j.get("id"))
    o = _at("GET", "/v1/spaces/%s/objects/%s" % (space, oid)).get("object")
    if not isinstance(o, dict) or not isinstance(o.get("markdown"), str):
        raise AtError("bad-answer")
    md = "\n".join(line.rstrip(" ") for line in o["markdown"].split("\n"))
    if len(md.encode("utf-8", "replace")) > READ_MAX:
        raise AtError("too-big")               # the same limit as a note on disk: more would stall the editor
    out({"ok": True, "name": _str(o.get("name")), "markdown": md})


def cmd_at_create():
    j = _json()
    space, = _seg(j.get("space"))
    name, body = j.get("name"), j.get("body")
    if not isinstance(name, str) or not isinstance(body, str):
        fail("bad-input")
    lines = body.split("\n")
    m = re.fullmatch(r"#[ \t]+(.*?)[ \t\r]*", lines[0])
    if m and m.group(1) == name.strip():
        lines.pop(0)
        while lines and not lines[0].strip():
            lines.pop(0)
        body = "\n".join(lines)
    o = _at("POST", "/v1/spaces/%s/objects" % space, {"type_key": "page", "name": name, "body": body}).get("object")
    if not isinstance(o, dict) or not _str(o.get("id")):
        raise AtError("bad-answer")
    out({"ok": True, "id": o["id"]})


COMMANDS = {"list": cmd_list, "search": cmd_search, "new": cmd_new, "trash": cmd_trash, "conflict": cmd_conflict}
AT_COMMANDS = {"at-status": cmd_at_status, "at-spaces": cmd_at_spaces, "at-search": cmd_at_search,
               "at-get": cmd_at_get, "at-create": cmd_at_create}


def main(a):
    try:
        if len(a) == 3 and a[0] == "import":
            cmd_import(_folder(a[1]), a[2])
        elif len(a) >= 2 and a[0] in ("commit", "commit-stdin", "settle"):
            dirs, key = (a[1:-1], a[-1]) if KEY.fullmatch(a[-1]) else (a[1:], None)
            if not 1 <= len(dirs) <= 2 or (a[0] != "commit" and key is None):
                fail("bad-input")
            dirs = [_abspath(d) for d in dirs]
            if a[0] == "settle":
                cmd_settle(dirs, key)
            cmd_commit(dirs, key, _sent(key) if a[0] == "commit-stdin" else None)
        elif 2 <= len(a) <= 4 and a[0] == "rename":
            cmd_rename(_folder(a[1]), [_abspath(d) for d in a[2:]])
        elif len(a) == 2 and a[0] == "read":       # a read never creates the folder
            cmd_read(_abspath(a[1]))
        elif len(a) == 2 and a[0] in COMMANDS:
            COMMANDS[a[0]](_folder(a[1]))
        elif len(a) == 1 and a[0] in AT_COMMANDS:
            AT_COMMANDS[a[0]]()
        else:
            fail("bad-input")
    except AtError as e:
        fail(e.code)
    except OSError:
        fail("io")
    except ValueError:                 # a name the file system can't encode
        fail("bad-input")


if __name__ == "__main__":
    main(sys.argv[1:])
