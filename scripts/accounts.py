#!/usr/bin/env python3
"""Accounts and credentials for quickdock (stdlib only). Used by Settings -> Accounts and by your own widgets.

Secrets are passed on stdin (one JSON line), never in argv, and every file is written with mode 0600.

  Your own credentials: ~/.config/quickdock/credentials/<name>.json   e.g. {"_kind": "url-token", "url": "...", "token": "..."}
    accounts.py get <name> [field]       print one value (default field: "token", else the only field) -- for widget scripts
    accounts.py cred-get <name>          {"ok": true, "name", "kind", "note", "fields": {...}}
    accounts.py cred-set                 stdin {"name", "kind", "note", "fields": {...}, "oldName"?}; an empty field keeps its old value
    accounts.py cred-delete <name>
  Built-in accounts:
    accounts.py status                   Google / Home Assistant state + the list of your credentials (names and field names only)
    accounts.py gh-status                GitHub CLI login (gh auth status)
    accounts.py set-ha                   stdin {"url", "token"} -> ~/.config/quickdock/ha.json (empty token keeps the old one)
    accounts.py test-ha | clear-ha
    accounts.py set-google-client        stdin {"json": "<the downloaded OAuth client file>"} -> google-client.json
    accounts.py google-connect           browser sign-in (scripts/gauth.py), up to 3 minutes
    accounts.py google-disconnect        forget the refresh token
"""
import json, os, re, subprocess, sys
from typing import NoReturn

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
D = os.path.expanduser("~/.config/quickdock")
CRED = os.path.join(D, "credentials")
HA = os.path.join(D, "ha.json")
GCLIENT, GTOKEN = os.path.join(D, "google-client.json"), os.path.join(D, "google-token.json")
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,47}$")
FIELD_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{0,39}$")
KINDS = ("token", "login", "url-token", "custom")


def out(o) -> NoReturn:
    print(json.dumps(o))
    sys.exit(0)


def fail(e) -> NoReturn:
    out({"ok": False, "error": e})


def stdin_json() -> dict:
    try:
        v = json.loads(sys.stdin.readline() or "{}")
        return v if isinstance(v, dict) else {}
    except Exception:
        fail("bad-input")


def load(p):
    try:
        with open(p) as f:
            v = json.load(f)
        return v if isinstance(v, dict) else None
    except Exception:
        return None


def write_private(p, obj):
    os.makedirs(os.path.dirname(p), mode=0o700, exist_ok=True)
    tmp = p + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f, indent=2)
        f.write("\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)


def cred_path(name):
    if not NAME_RE.match(name or ""):
        fail("name: lowercase letters, digits, - and _ (max 48)")
    return os.path.join(CRED, name + ".json")


def split(c):
    fields = {k: v for k, v in c.items() if not k.startswith("_")}
    return str(c.get("_kind") or "custom"), str(c.get("_note") or ""), fields


# ---------------- your own credentials ----------------
def creds():
    res = []
    try:
        names = sorted(os.listdir(CRED))
    except OSError:
        return res
    for fn in names:
        if not fn.endswith(".json") or fn.startswith("."):
            continue
        c = load(os.path.join(CRED, fn))
        if c is None:
            continue
        kind, note, fields = split(c)
        res.append({"name": fn[:-5], "kind": kind, "note": note, "fields": list(fields.keys()),
                    "updated": int(os.path.getmtime(os.path.join(CRED, fn)))})
    return res


def cmd_get(name, field):
    c = load(cred_path(name))
    if c is None:
        sys.exit(1)
    _, _, fields = split(c)
    if not field:
        field = "token" if "token" in fields else (next(iter(fields)) if len(fields) == 1 else "")
    v = fields.get(field)
    if v is None:
        sys.exit(1)
    sys.stdout.write(str(v))


def cmd_cred_get(name):
    c = load(cred_path(name))
    if c is None:
        fail("not-found")
    kind, note, fields = split(c)
    out({"ok": True, "name": name, "kind": kind, "note": note, "fields": fields})


def cmd_cred_set():
    j = stdin_json()
    name, old = str(j.get("name") or "").strip(), str(j.get("oldName") or "").strip()
    p = cred_path(name)
    kind = j.get("kind") if j.get("kind") in KINDS else "custom"
    fields = j.get("fields") if isinstance(j.get("fields"), dict) else {}
    prev = load(cred_path(old)) if old else load(p)
    if old != name and os.path.exists(p):
        fail("a credential with this name already exists")
    _, _, prev_fields = split(prev or {})
    clean = {}
    for k, v in fields.items():
        if not FIELD_RE.match(str(k)):
            fail("field names: letters, digits and _ (start with a letter)")
        v = "" if v is None else str(v)
        if v == "" and k in prev_fields:
            v = str(prev_fields[k])          # left empty in the form = keep the stored secret
        clean[k] = v
    if not clean:
        fail("add at least one field")
    obj = {"_kind": kind}
    # the editor has no note field; keep a note set by hand in the file (or by an older version)
    note = str((j.get("note") if "note" in j else (prev or {}).get("_note")) or "").strip()
    if note:
        obj["_note"] = note[:200]
    obj.update(clean)
    write_private(p, obj)
    if old and old != name:
        try:
            os.remove(cred_path(old))
        except OSError:
            pass
    out({"ok": True, "name": name})


def cmd_cred_delete(name):
    try:
        os.remove(cred_path(name))
    except FileNotFoundError:
        pass
    out({"ok": True})


# ---------------- built-in accounts ----------------
def cmd_status():
    g = load(GCLIENT)
    gc = (g or {}).get("installed") or (g or {}).get("web") or g or {}
    cid = str(gc.get("client_id") or "")
    ha = load(HA) or {}
    out({"ok": True,
         "google": {"client": bool(cid), "clientId": (cid[:12] + "…") if cid else "", "token": os.path.isfile(GTOKEN)},
         "ha": {"configured": bool(ha.get("url") and ha.get("token")), "url": str(ha.get("url") or "")},
         "credentials": creds(),
         "credentialsDir": CRED})


def cmd_gh_status():
    try:
        r = subprocess.run(["gh", "auth", "status", "--hostname", "github.com"], capture_output=True, text=True, timeout=12)
    except FileNotFoundError:
        out({"ok": True, "installed": False, "loggedIn": False})
    except subprocess.TimeoutExpired:
        out({"ok": False, "error": "timeout"})
    text = (r.stdout + r.stderr)
    m = re.search(r"account (\S+)", text) or re.search(r"Logged in to \S+ as (\S+)", text)
    out({"ok": True, "installed": True, "loggedIn": r.returncode == 0, "user": m.group(1) if m else ""})


def cmd_set_ha():
    j = stdin_json()
    url = str(j.get("url") or "").strip().rstrip("/")
    token = str(j.get("token") or "").strip()
    if not re.match(r"^https?://[^\s]+$", url):
        fail("the URL should look like http://homeassistant.local:8123")
    prev = load(HA) or {}
    if not token:
        token = str(prev.get("token") or "")
    if not token:
        fail("paste a long-lived access token (HA profile -> Security)")
    obj = dict(prev)
    obj.update(url=url, token=token)
    write_private(HA, obj)
    out({"ok": True})


def cmd_test_ha():
    try:
        r = subprocess.run([sys.executable, "-I", os.path.join(REPO, "widgets", "home", "ha.py"), "status"],
                           capture_output=True, text=True, timeout=15)
        print(r.stdout.strip() or json.dumps({"ok": False, "error": "no-output"}))
    except subprocess.TimeoutExpired:
        fail("timeout")


def cmd_clear_ha():
    try:
        os.remove(HA)
    except FileNotFoundError:
        pass
    out({"ok": True})


def cmd_set_google_client():
    j = stdin_json()
    try:
        c = json.loads(str(j.get("json") or ""))
    except Exception:
        fail("that is not valid JSON")
    inner = (c.get("installed") or c.get("web") or c) if isinstance(c, dict) else {}
    for k in ("client_id", "client_secret", "auth_uri", "token_uri"):
        if not inner.get(k):
            fail("missing %s: download the OAuth client of type 'Desktop app'" % k)
    write_private(GCLIENT, c)
    out({"ok": True})


def cmd_google_connect():
    sys.path.insert(0, HERE)
    import gauth
    gauth.auth()                    # prints {"ok": ...} and exits


def cmd_google_disconnect():
    try:
        os.remove(GTOKEN)
    except FileNotFoundError:
        pass
    out({"ok": True})


a = sys.argv[1:]
cmd = a[0] if a else ""
if cmd == "get" and len(a) in (2, 3):
    cmd_get(a[1], a[2] if len(a) == 3 else "")
elif cmd == "cred-get" and len(a) == 2:
    cmd_cred_get(a[1])
elif cmd == "cred-set":
    cmd_cred_set()
elif cmd == "cred-delete" and len(a) == 2:
    cmd_cred_delete(a[1])
elif cmd == "status":
    cmd_status()
elif cmd == "gh-status":
    cmd_gh_status()
elif cmd == "set-ha":
    cmd_set_ha()
elif cmd == "test-ha":
    cmd_test_ha()
elif cmd == "clear-ha":
    cmd_clear_ha()
elif cmd == "set-google-client":
    cmd_set_google_client()
elif cmd == "google-connect":
    cmd_google_connect()
elif cmd == "google-disconnect":
    cmd_google_disconnect()
else:
    fail("usage")
