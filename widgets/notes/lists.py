#!/usr/bin/env python3
"""Lists helper for the notes widget: the Commands and Shortcuts files (stdlib only). Run as `python3 -I lists.py ...`.
  lists.py read <kind> <file>                  -> {"ok", "hash", "items", "sections"}   kind: commands | shortcuts
  lists.py add <kind> <file>     stdin {"item"}              -> {"ok"}
  lists.py update <kind> <file>  stdin {"raw", "at", "item"} -> {"ok"}
  lists.py delete <kind> <file>  stdin {"raw", "at"}         -> {"ok"}
  lists.py stage                 stdin {"command", "terminal"} -> {"ok", "argv"}   see cmd_stage
Errors: {"ok": false, "error": "usage" | "not-a-file" | "not-utf8" | "too-big" | "io" | "changed" | "read-only" |
"bad-item" | "hidden" | "no-terminal"}. hidden: the edit would not read back (it lands after a fence the file never
closes); nothing is written.

Commands file: an item runs from a "## " heading line to the next one or the end of the file. Its name is the heading
text, its command the first fenced block in it (``` or ~~~, three or more, any info string; it may span lines), its
explanation the rest of its text, trimmed, with one leading backslash dropped from a line that would be a "## " heading
or a fence opener without its backslashes (the widget writes one more, so such a line can't end the item). An item without a fenced block, and the text before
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
# an explanation line: its indent, its leading backslashes, the rest
LEAD = re.compile(r"^( {0,3})(\\*)(.*)$", re.S)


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


def special(text):
    """A line that would end an explanation: a "## " heading or a fence opener."""
    return HEADING.match(text) is not None or opener(text) is not None


def lead(text):
    m = LEAD.match(text)
    return m.groups() if m else ("", "", text)


def escape(text):
    """An explanation line as the widget writes it: one more backslash before a heading or a fence opener, also one
    that already has backslashes before it, so unescape gives the same line back."""
    indent, bs, rest = lead(text)
    return indent + "\\" + bs + rest if special(indent + rest) else text


def unescape(text):
    indent, bs, rest = lead(text)
    return indent + bs[1:] + rest if bs and special(indent + rest) else text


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
    expl = [unescape(t) for t in expl]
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


# ---------------------------------------------------------------- editing

def runtime_dir():
    r = os.environ.get("XDG_RUNTIME_DIR", "")
    return r if r.startswith("/") else os.path.join(os.path.expanduser("~"), ".local", "state")


def private_dir(path):
    """Makes path (and missing parents) with mode 0700; an existing path is set to 0700. Raises Fail("io")."""
    try:
        missing = []
        p = path
        while p and not os.path.isdir(p):
            missing.append(p)
            p = os.path.dirname(p)
        for d in reversed(missing):
            os.mkdir(d, 0o700)
        os.chmod(path, 0o700)
    except OSError:
        raise Fail("io")


class Locked:
    """flock on the path's lock file under the runtime dir, held while the with-block runs."""
    def __init__(self, path):
        self.path = path
        self.fd = -1

    def __enter__(self):
        d = os.path.join(runtime_dir(), "quickdock", "lists")
        private_dir(d)
        name = hashlib.md5(self.path.encode()).hexdigest() + ".lock"
        try:
            self.fd = os.open(os.path.join(d, name), os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
            fcntl.flock(self.fd, fcntl.LOCK_EX)
        except OSError:
            raise Fail("io")
        return self

    def __exit__(self, *exc):
        if self.fd >= 0:
            os.close(self.fd)
        return False


def one_line(v):
    return " ".join(str(v or "").replace("\r\n", "\n").replace("\r", "\n").split("\n")).strip()


def text_lines(v):
    """The lines of a multi-line field, blank lines at both ends dropped."""
    lines = [t.rstrip() for t in str(v or "").replace("\r\n", "\n").replace("\r", "\n").split("\n")]
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    return lines


def command_block(item, nl):
    """A command item in the widget's form, as lines with nl endings."""
    cmd = text_lines(item.get("command"))
    if not cmd:
        raise Fail("bad-item")
    name = one_line(item.get("name"))
    if not name:
        name = next(t for t in cmd if t.strip()).strip()[:80]
    command = "\n".join(cmd)
    run = max((len(m) for m in re.findall(r"`+", command)), default=0)
    fence = "`" * max(3, run + 1)
    lines = ["## " + name, "", fence + "sh"] + cmd + [fence]
    expl = [escape(t) for t in text_lines(item.get("explanation"))]
    if expl:
        lines += [""] + expl
    return [t + nl for t in lines]


def shortcut_text(item):
    """A shortcut line's text in the widget's form, "- keys: action"."""
    keys, action = one_line(item.get("keys")).replace("`", "").strip(), one_line(item.get("action"))
    if not keys or not action or ": " in keys:
        raise Fail("bad-item")
    for combo in keys.split(", "):
        if not all(k.strip() for k in combo.split("+")):
            raise Fail("bad-item")
    return "- " + keys + ": " + action


def find(cands, raw, at):
    """The candidate (raw, at, ...) whose raw equals raw, the nearest to at among several. Raises Fail("changed")."""
    try:
        at = int(at)
    except (TypeError, ValueError):
        at = 0
    same = [c for c in cands if c[0] == raw]
    if not same:
        raise Fail("changed")
    return min(same, key=lambda c: abs(c[1] - at))


def insert(lines, i, new, nl):
    """new lines in at i; the line before gets a line ending first if it has none."""
    if i > 0 and not lines[i - 1].endswith("\n"):
        lines[i - 1] += nl
    lines[i:i] = new


def blank(line):
    return not content(line).strip()


def add_command(lines, item, nl):
    block = command_block(item, nl)
    sp = spans(lines)
    if sp:
        first = sp[0][0]
        new = block + [nl]
        if first > 0 and not blank(lines[first - 1]):
            new = [nl] + new
        insert(lines, first, new, nl)
        return
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += nl
    if lines and not blank(lines[-1]):
        lines.append(nl)
    lines += block


def command_span(lines, req):
    cands = [("".join(lines[s:e]), s, e) for s, e in spans(lines)]
    _, s, e = find(cands, req.get("raw"), req.get("at"))
    return s, e


def update_command(lines, req, nl):
    block = command_block(req.get("item") or {}, nl)
    s, e = command_span(lines, req)
    k, trailing = e - 1, []
    while k > s and blank(lines[k]):
        trailing.insert(0, lines[k])
        k -= 1
    lines[s:e] = block + trailing


def delete_command(lines, req, nl):
    s, e = command_span(lines, req)
    del lines[s:e]


def add_shortcut(lines, item, nl):
    line = shortcut_text(item) + nl
    section = one_line(item.get("section"))
    heads, _ = structure(lines)
    starts = [i for i, h in enumerate(heads) if h]
    ats = [it["at"] for it in parse("shortcuts", "".join(lines))["items"]]
    if section == "":
        first = starts[0] if starts else len(lines)
        loose = [a for a in ats if a < first]
        if loose:
            insert(lines, loose[-1] + 1, [line], nl)
        elif starts:
            insert(lines, first, ([nl] if first > 0 and not blank(lines[first - 1]) else []) + [line, nl], nl)
        else:
            if lines and not lines[-1].endswith("\n"):
                lines[-1] += nl
            if lines and not blank(lines[-1]) and shortcut_of(content(lines[-1])) is None:
                lines.append(nl)
            lines.append(line)
        return
    h = next((i for i in starts if heading(content(lines[i])) == section), None)
    if h is None:
        if lines and not lines[-1].endswith("\n"):
            lines[-1] += nl
        if lines and not blank(lines[-1]):
            lines.append(nl)
        lines += ["## " + section + nl, nl, line]
        return
    end = next((i for i in starts if i > h), len(lines))
    inside = [a for a in ats if h < a < end]
    if inside:
        insert(lines, inside[-1] + 1, [line], nl)
        return
    pos, new = h + 1, [line]
    if pos < len(lines) and blank(lines[pos]):
        pos += 1
    else:
        new = [nl] + new
    if pos < len(lines) and not blank(lines[pos]):
        new = new + [nl]
    insert(lines, pos, new, nl)


def shortcut_at(lines, req):
    items = parse("shortcuts", "".join(lines))["items"]
    _, at, it = find([(it["raw"], it["at"], it) for it in items], req.get("raw"), req.get("at"))
    return at, it


def update_shortcut(lines, req, nl):
    item = req.get("item") or {}
    text = shortcut_text(item)
    at, it = shortcut_at(lines, req)
    if one_line(item.get("section")) == it["section"]:
        old = lines[at]
        lines[at] = text + old[len(content(old)):]
        return
    del lines[at]
    add_shortcut(lines, item, nl)


def delete_shortcut(lines, req, nl):
    at, _ = shortcut_at(lines, req)
    del lines[at]


EDITS = {("add", "commands"): lambda lines, req, nl: add_command(lines, req.get("item") or {}, nl),
         ("update", "commands"): update_command, ("delete", "commands"): delete_command,
         ("add", "shortcuts"): lambda lines, req, nl: add_shortcut(lines, req.get("item") or {}, nl),
         ("update", "shortcuts"): update_shortcut, ("delete", "shortcuts"): delete_shortcut}


def stdin_json():
    try:
        req = json.loads(sys.stdin.readline() or "null")
    except ValueError:
        raise Fail("usage")
    if not isinstance(req, dict):
        raise Fail("usage")
    return req


def write(path, data, mode):
    """data to path through a temp file in its folder (fsync, os.replace), with mode; the folder made 0700 if missing."""
    folder = os.path.dirname(path)
    if not os.path.isdir(folder):
        private_dir(folder)
    try:
        fd, tmp = tempfile.mkstemp(dir=folder, prefix="." + os.path.basename(path) + ".", suffix=".tmp")
    except OSError:
        raise Fail("io")
    try:
        with os.fdopen(fd, "wb") as f:
            os.fchmod(f.fileno(), mode)
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise Fail("io")
    try:
        dfd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    except OSError:
        pass


def cmd_edit(op, kind, path):
    req = stdin_json()
    with Locked(path):
        data = load(path)
        if data is None:
            if op != "add":
                raise Fail("changed")
            bom, body, mode = "", "", 0o600
        else:
            bom, body = decode(data)
            if not os.access(path, os.W_OK):
                raise Fail("read-only")
            try:
                mode = stat.S_IMODE(os.lstat(path).st_mode)
            except OSError:
                raise Fail("io")
        lines = split_lines(body)
        nl = next(("\r\n" if t.endswith("\r\n") else "\n" for t in lines if t.endswith("\n")), "\n")
        count = len(parse(kind, body)["items"])
        EDITS[(op, kind)](lines, req, nl)
        new = (bom + "".join(lines)).encode("utf-8")
        if new == data:
            out({"ok": True})
        # an item written where it doesn't read back as one (after a fence the file never closes)
        if len(parse(kind, "".join(lines))["items"]) != count + {"add": 1, "update": 0, "delete": -1}[op]:
            raise Fail("hidden")
        if len(new) > LIMIT:
            raise Fail("too-big")
        write(path, new, mode)
    out({"ok": True})


# ---------------------------------------------------------------- the Terminal button

RC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "term-rc.sh")
# a program, and what goes before the command it should run
TERMINALS = (("xdg-terminal-exec", []), ("ghostty", ["-e"]), ("kitty", []), ("foot", []), ("alacritty", ["-e"]),
             ("wezterm", ["start", "--"]), ("konsole", ["-e"]), ("gnome-terminal", ["--"]), ("xterm", ["-e"]))
STAGE_AGE = 60


def terminal_prefix(option):
    """The words that start a terminal running a command: the option's, or the first terminal installed; else None."""
    try:
        words = shlex.split(option)
    except ValueError:
        return None
    if words:
        return words if shutil.which(words[0]) else None
    return next(([prog] + rest for prog, rest in TERMINALS if shutil.which(prog)), None)


def cmd_stage():
    """The Terminal button: the command goes into a new 0600 file in a 0700 folder under the runtime dir, and the argv
    to launch names only that file; term-rc.sh reads it, removes it and types the command in. Files a launch that never
    started left behind go after STAGE_AGE seconds, at the next stage."""
    req = stdin_json()
    command = req.get("command")
    if not isinstance(command, str) or not command.strip():
        raise Fail("bad-item")
    prefix = terminal_prefix(str(req.get("terminal") or ""))
    if prefix is None:
        raise Fail("no-terminal")
    d = os.path.join(runtime_dir(), "quickdock", "commands")
    private_dir(d)
    now = time.time()
    try:
        for name in os.listdir(d):
            p = os.path.join(d, name)
            try:
                st = os.lstat(p)
                if stat.S_ISREG(st.st_mode) and now - st.st_mtime > STAGE_AGE:
                    os.unlink(p)
            except OSError:
                pass
        fd, path = tempfile.mkstemp(dir=d, prefix="cmd-")
        with os.fdopen(fd, "wb") as f:
            f.write(command.encode("utf-8"))
    except OSError:
        raise Fail("io")
    out({"ok": True, "argv": prefix + ["bash", "--rcfile", RC, "-i", "-s", path]})


# ---------------------------------------------------------------- main

def main(argv):
    try:
        if len(argv) == 3 and argv[0] == "read" and argv[1] in KINDS:
            cmd_read(argv[1], os.path.abspath(argv[2]))
        if len(argv) == 3 and argv[0] in ("add", "update", "delete") and argv[1] in KINDS:
            cmd_edit(argv[0], argv[1], os.path.abspath(argv[2]))
        if argv == ["stage"]:
            cmd_stage()
        out({"ok": False, "error": "usage"})
    except Fail as e:
        out({"ok": False, "error": e.error})


if __name__ == "__main__":
    main(sys.argv[1:])
