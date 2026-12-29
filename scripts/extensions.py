#!/usr/bin/env python3
"""Extension (widget) management for the settings window. Stdlib only. Prints one JSON object or list.

  extensions.py list                 all widgets: built-in (repo/widgets) and yours (~/.config/quickdock/widgets)
  extensions.py customize <id>       copy a built-in widget into your folder so you can edit it (yours then replaces it)
  extensions.py new <id> [name]      new widget of your own from the example template (scripts/new-widget.sh)
  extensions.py shelve <id>          move YOUR copy aside to ~/.config/quickdock/widgets/.shelved/<id>-<time>
                                     (for an override: back to the built-in one; nothing is ever deleted)
"""
import json, os, re, shutil, subprocess, sys, time
from typing import NoReturn

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILTIN = os.path.join(REPO, "widgets")
USER = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "quickdock", "widgets")
ID_RE = re.compile(r"^[a-z][a-z0-9_-]*$")


def out(o) -> NoReturn:
    print(json.dumps(o))
    sys.exit(0)


def fail(e) -> NoReturn:
    out({"ok": False, "error": e})


def manifests(root):
    found = {}
    try:
        names = sorted(os.listdir(root))
    except OSError:
        return found
    for d in names:
        p = os.path.join(root, d)
        if d.startswith(".") or not os.path.isfile(os.path.join(p, "Widget.qml")):
            continue
        m = {"id": d, "name": d, "description": ""}
        try:
            with open(os.path.join(p, "manifest.json")) as f:
                j = json.load(f)
            if isinstance(j, dict):
                m.update(j)
        except Exception:
            m["manifestError"] = True
        m["id"] = d                      # the folder name is what the dock loads
        m["dir"] = p
        m["hasSettingsFile"] = os.path.isfile(os.path.join(p, "Settings.qml"))
        found[d] = m
    return found


def cmd_list():
    b, u = manifests(BUILTIN), manifests(USER)
    res = []
    for i, m in b.items():
        if i in u:
            continue
        m["source"] = "builtin"
        res.append(m)
    for i, m in u.items():
        m["source"] = "override" if i in b else "user"
        if i in b:
            m["builtinDir"] = b[i]["dir"]
            if b[i].get("icon"):
                m.setdefault("icon", b[i]["icon"])
        res.append(m)
    res.sort(key=lambda m: str(m.get("name", m["id"])).lower())
    out(res)


def cmd_customize(wid):
    src = os.path.join(BUILTIN, wid)
    dst = os.path.join(USER, wid)
    if not ID_RE.match(wid) or not os.path.isfile(os.path.join(src, "Widget.qml")):
        fail("not a built-in widget")
    if os.path.exists(dst):
        fail("you already have a copy of this widget")
    os.makedirs(USER, exist_ok=True)
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns("__pycache__"))
    widgets_url = "file://" + BUILTIN + "/"
    scripts_dir = os.path.join(REPO, "scripts")
    for dirpath, _, files in os.walk(dst):
        for fn in files:
            p = os.path.join(dirpath, fn)
            try:
                with open(p) as f:
                    s = f.read()
            except (UnicodeDecodeError, OSError):
                continue
            t = s
            if fn.endswith(".qml"):
                # outside the repo the shared types are "root:/core"; files of other widgets by absolute path
                t = t.replace('import "../../core"', 'import "root:/core"')
                t = t.replace('Qt.resolvedUrl("../', 'Qt.resolvedUrl("' + widgets_url)
            elif fn.endswith(".py"):
                t = t.replace('os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts")', repr(scripts_dir))
            if t != s:
                with open(p, "w") as f:
                    f.write(t)
    out({"ok": True, "path": dst})


def cmd_new(wid, name):
    if not ID_RE.match(wid):
        fail("id: lowercase letters, digits, - and _, starting with a letter")
    r = subprocess.run([os.path.join(REPO, "scripts", "new-widget.sh"), wid, name or wid], capture_output=True, text=True)
    if r.returncode != 0:
        fail((r.stderr or r.stdout).strip().splitlines()[0] if (r.stderr or r.stdout).strip() else "failed")
    out({"ok": True, "path": os.path.join(USER, wid)})


def cmd_shelve(wid):
    src = os.path.join(USER, wid)
    if not ID_RE.match(wid) or not os.path.isdir(src):
        fail("not one of your widgets")
    shelf = os.path.join(USER, ".shelved")
    os.makedirs(shelf, exist_ok=True)
    dst = os.path.join(shelf, "%s-%s" % (wid, time.strftime("%Y%m%d-%H%M%S")))
    shutil.move(src, dst)
    out({"ok": True, "path": dst})


a = sys.argv[1:]
if a[:1] == ["list"]:
    cmd_list()
elif a[:1] == ["customize"] and len(a) == 2:
    cmd_customize(a[1])
elif a[:1] == ["new"] and len(a) in (2, 3):
    cmd_new(a[1], a[2] if len(a) == 3 else "")
elif a[:1] == ["shelve"] and len(a) == 2:
    cmd_shelve(a[1])
else:
    fail("usage")
