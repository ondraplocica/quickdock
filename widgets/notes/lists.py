#!/usr/bin/env python3
"""Lists helper for the notes widget: the Commands and Shortcuts files (stdlib only). Run as `python3 -I lists.py ...`.
  lists.py read <kind> <file>                  -> {"ok", "hash", "items", "sections"}   kind: commands | shortcuts
  lists.py add <kind> <file>     stdin {"item"}              -> {"ok"}
  lists.py update <kind> <file>  stdin {"raw", "at", "item"} -> {"ok"}
  lists.py delete <kind> <file>  stdin {"raw", "at"}         -> {"ok"}
  lists.py stage                 stdin {"command", "terminal"} -> {"ok", "argv"}   see "The Terminal button" below
Errors: {"ok": false, "error": "usage" | "not-a-file" | "not-utf8" | "too-big" | "io" | "changed" | "read-only" |
"bad-item" | "no-terminal"}.

Commands file: an item runs from a "## " heading line to the next one or the end of the file. Its name is the heading
text, its command the first fenced block in it (``` or ~~~, three or more, any info string; it may span lines), its
explanation the rest of its text, trimmed, with one leading backslash dropped before #, ``` and ~~~ (the widget writes
that backslash so such a line can't become a heading or a fence). An item without a fenced block, and the text before
the first heading, are kept but not listed. Lines inside a fence are never headings.
  item: {"name", "command", "explanation", "raw", "at"}
Shortcuts file: "## " headings start sections; "- keys: action" (or "* ") lines are shortcuts. Keys are split on ", "
into combinations and each on "+" (backticks dropped); the action is everything after the first ": ". Other lines are
kept but not listed.
  item: {"section", "keys", "combos": [[key...]], "action", "raw", "at"};  "sections": the headings in file order, with ""
  first when shortcuts stand before the first heading
raw: the item's exact text (its lines, line endings included); at: its first line, from 0 (a BOM is not counted).
hash: md5 hex of the file's bytes, null when it doesn't exist (which reads as empty). Files over 1 MB, links and
anything but a regular file are never read nor written.

Edits (add, update, delete) hold a lock (flock on $XDG_RUNTIME_DIR/quickdock/lists/<md5 of the path>.lock), read the
file as it is now and change only the lines of one item, so hand edits and synced changes elsewhere in the file stay
byte for byte. update and delete find the item by raw (the nearest to at when several are equal); none -> "changed",
nothing written. The widget writes an item in its own form: a command as "## name", a blank line, the command fenced
with backticks (longer than any run of backticks in it), and the explanation after a blank line; a shortcut as
"- keys: action". A new command goes first (before the first heading), a new shortcut at the end of its section, a new
section at the end of the file. The file is written through a temp file in its folder (fsync, os.replace) and keeps its
mode, its line endings and its BOM; a new one is made 0600 in a folder made 0700.
"""
import errno, fcntl, hashlib, json, os, re, shlex, shutil, stat, sys, tempfile, time
from typing import NoReturn

LIMIT = 1048576
KINDS = ("commands", "shortcuts")

OPENER = re.compile(r"^( {0,3})(`{3,}|~{3,})(.*)$")
HEADING = re.compile(r"^ {0,3}##(?:[ \t]+(.*?))?[ \t]*$")
BULLET = re.compile(r"^[ \t]*[-*][ \t]+(.*)$")
UNESCAPE = re.compile(r"^( {0,3})\\(#|```|~~~)")
ESCAPE = re.compile(r"^( {0,3})(#|```|~~~)")


class Fail(Exception):
    def __init__(self, error):
        super().__init__(error)
        self.error = error


def out(obj) -> NoReturn:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
    sys.exit(0)


# ---------------------------------------------------------------- reading

def split_lines(body):
    """The lines of body, each with its line ending ("\\n" or "\\r\\n"; the last may have none)."""
    return re.findall(r"[^\n]*\n|[^\n]+\Z", body)


def content(line):
    if line.endswith("\r\n"):
        return line[:-2]
    if line.endswith("\n"):
        return line[:-1]
    return line


def opener(text):
    """(indent, char, length) of a fence opener, else None. A backtick fence's info string has no backticks."""
    m = OPENER.match(text)
    if not m:
        return None
    ch = m.group(2)[0]
    if ch == "`" and "`" in m.group(3):
        return None
    return len(m.group(1)), ch, len(m.group(2))


def closes(text, ch, n):
    m = re.match(r"^ {0,3}(" + re.escape(ch) + r"{" + str(n) + r",})[ \t]*$", text)
    return m is not None


def heading(text):
    """The name of a "## " heading line, else None."""
    m = HEADING.match(text)
    return None if m is None else (m.group(1) or "")


def structure(lines):
    """For each line: is it a heading (outside any fence)? Also which lines are inside fences (or fence lines)."""
    heads, fenced, fence = [], [], None
    for line in lines:
        c = content(line)
        if fence is not None:
            fenced.append(True)
            heads.append(False)
            if closes(c, fence[1], fence[2]):
                fence = None
            continue
        f = opener(c)
        if f is not None:
            fence = f
            fenced.append(True)
            heads.append(False)
            continue
        fenced.append(False)
        heads.append(heading(c) is not None)
    return heads, fenced


def spans(lines):
    """(first line, end line) of every "## " section of a commands file, those without a fence too."""
    heads, _ = structure(lines)
    starts = [i for i, h in enumerate(heads) if h]
    return [(s, starts[k + 1] if k + 1 < len(starts) else len(lines)) for k, s in enumerate(starts)]


def command_item(lines, start, end):
    """The command item of a span, or None when it has no fenced block."""
    name = heading(content(lines[start]))
    command, expl, i, body = None, [], 0, lines[start + 1:end]
    while i < len(body):
        c = content(body[i])
        f = opener(c) if command is None else None
        if f is None:
            expl.append(c)
            i += 1
            continue
        indent, ch, n = f
        inner, j = [], i + 1
        while j < len(body) and not closes(content(body[j]), ch, n):
            t = content(body[j])
            k = 0
            while k < indent and k < len(t) and t[k] == " ":
                k += 1
            inner.append(t[k:])
            j += 1
        command = "\n".join(inner)
        i = j + 1
    if command is None:
        return None
    expl = [UNESCAPE.sub(r"\1\2", t) for t in expl]
    while expl and not expl[0].strip():
        expl.pop(0)
    while expl and not expl[-1].strip():
        expl.pop()
    return {"name": name, "command": command, "explanation": "\n".join(expl),
            "raw": "".join(lines[start:end]), "at": start}


def shortcut_of(text):
    """(keys, combos, action) of a shortcut line's text, else None."""
    m = BULLET.match(text)
    if not m or ": " not in m.group(1):
        return None
    keys, action = m.group(1).split(": ", 1)
    keys, action = keys.replace("`", "").strip(), action.strip()
    combos = [c for c in ([k.strip() for k in combo.split("+") if k.strip()] for combo in keys.split(", ")) if c]
    if not combos or not action:
        return None
    return keys, combos, action


def parse(kind, text):
    """{"items", "sections"} of a file's text (without its BOM)."""
    lines = split_lines(text)
    if kind == "commands":
        items = [it for it in (command_item(lines, s, e) for s, e in spans(lines)) if it is not None]
        return {"items": items, "sections": []}
    heads, fenced = structure(lines)
    items, sections, section, seen = [], [], "", False
    for i, line in enumerate(lines):
        if heads[i]:
            section, seen = heading(content(line)), True
            sections.append(section)
            continue
        if fenced[i]:
            continue
        s = shortcut_of(content(line))
        if s is None:
            continue
        if not seen and "" not in sections:
            sections.insert(0, "")
        items.append({"section": section, "keys": s[0], "combos": s[1], "action": s[2], "raw": line, "at": i})
    return {"items": items, "sections": sections}


def load(path):
    """The file's bytes, or None when it doesn't exist. Raises Fail."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except FileNotFoundError:
        return None
    except OSError as e:
        raise Fail("not-a-file" if e.errno in (errno.ELOOP, errno.EISDIR) else "io")
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise Fail("not-a-file")
        if st.st_size > LIMIT:
            raise Fail("too-big")
        chunks, size = [], 0
        while True:
            b = os.read(fd, 65536)
            if not b:
                break
            chunks.append(b)
            size += len(b)
            if size > LIMIT:
                raise Fail("too-big")
        return b"".join(chunks)
    except OSError:
        raise Fail("io")
    finally:
        os.close(fd)


def decode(data):
    """(bom, body) of the file's bytes."""
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        raise Fail("not-utf8")
    return ("﻿", text[1:]) if text.startswith("﻿") else ("", text)


def cmd_read(kind, path):
    data = load(path)
    if data is None:
        out({"ok": True, "hash": None, "items": [], "sections": []})
    _, body = decode(data)
    res = parse(kind, body)
    out({"ok": True, "hash": hashlib.md5(data).hexdigest(), "items": res["items"], "sections": res["sections"]})


# ---------------------------------------------------------------- main

def main(argv):
    try:
        if len(argv) == 3 and argv[0] == "read" and argv[1] in KINDS:
            cmd_read(argv[1], os.path.abspath(argv[2]))
        out({"ok": False, "error": "usage"})
    except Fail as e:
        out({"ok": False, "error": e.error})


if __name__ == "__main__":
    main(sys.argv[1:])
