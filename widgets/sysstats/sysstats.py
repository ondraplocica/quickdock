#!/usr/bin/env python3
"""System stats helper: memory and CPU per app, and Close / Lower / Restore (stdlib only).
Run as `python3 -I sysstats.py <cmd> ...`; prints one JSON line.
  sysstats.py apps [--self <cgroup>]   -> {"ok", "apps": [row...], "other": {"ram"}}
      row = {"id", "units", "scopes", "desktop", "exec", "name", "ram", "swap", "cpu", "close", "lower", "lowered"}
      (ram, swap in bytes; cpu in % of the whole machine since the last call; rows by ram, largest first)
  sysstats.py close|lower|restore [--self <cgroup>] -- <unit>...   -> {"ok"} or {"ok": false, "error": "refused"|"failed"}
--self is the dock's own cgroup (the path after "0::" in its /proc/self/cgroup). That unit, and the units of the
helper's parent (the dock) and its ancestors, count as the dock's own: their rows get no buttons, and the actions refuse
them. (A dock started from a terminal would end with it.)

Actions only touch transient app scopes (app-*.scope, run-*.scope) directly under the user's app.slice, checked again
right before acting; anything else is refused before systemctl runs. A scope that is already gone is skipped (the app
quit on its own), so closing it is no error.
- close: `systemctl --user stop --no-block -- <scopes>`: SIGTERM to every process in them, SIGKILL after the stop
  timeout. A Chromium or Electron main process takes its renderers with it, wherever they live.
- lower: `systemctl --user set-property --runtime -- <scope> CPUWeight=10` for each scope, unless someone else already
  changed its weight; the scopes go into sysstats-lowered.json. A transient unit's runtime drop-ins go away with it.
- restore: `CPUWeight=` (the default again) for the scopes that record lists, skipping the others; refused if it
  lists none of them.

Apps are the direct children of the user manager's app.slice: app[-<launcher>]-<id>-<random>.scope (a desktop entry's
app, as systemd's desktop-environment naming has it: app-org.gnome.Nautilus-4242.scope, app-flatpak-<id>-<n>.scope,
app-Hyprland-firefox-a1b2c3d4.scope; the launcher goes when it is a known one or the desktop's own name
($XDG_CURRENT_DESKTOP), since not every launcher escapes a `-` inside the id as \x2d: app-ghostty-surface-transient-
<pid>.scope is the id ghostty-surface-transient), run-*.scope (started by the dock's Dock.launch, through systemd-run), app-<name>.slice and services. Figures come from processes, not cgroups:
- Chromium and Electron apps move only their main process into their own scope; their renderers stay where the app was
  started (a run-*.scope, or Hyprland's session-N.scope). A process outside app.slice counts for the app of its nearest
  ancestor inside it, and a run-p<PID>-*.scope whose process <PID> moved to an app-* scope joins that app's row.
- A cgroup's memory.stat charges tmpfs pages (files in /tmp) to whichever app wrote them, and closing the app doesn't
  free them. RssAnon + RssShmem from /proc/<pid>/status counts only what the process maps. (smaps_rollup's Pss would
  count pages shared between processes once, but reading it walks every page table: over a second a run on a busy
  desktop with swap in use, against 60 ms for status, and per app the two differed by 1 to 3 %.)
Rows whose units name the same desktop entry merge. Processes of other users, and those no app claims, count under
"other": used memory (MemTotal - MemAvailable) minus the rows.

Test seams: QUICKDOCK_PROC_ROOT (default /proc), QUICKDOCK_CGROUP_ROOT (/sys/fs/cgroup), QUICKDOCK_SYSTEMCTL
(systemctl), QUICKDOCK_UID (the real uid), QUICKDOCK_PPID (the dock's pid: the helper's parent; 0 for none). State lives in $XDG_RUNTIME_DIR/quickdock/: sysstats-cpu.json (the last
CPU readings) and sysstats-lowered.json (the scopes this helper lowered).
"""
import json, os, re, subprocess, sys, tempfile, time

PROC = os.environ.get("QUICKDOCK_PROC_ROOT", "/proc")
CGROUP = os.environ.get("QUICKDOCK_CGROUP_ROOT", "/sys/fs/cgroup")
SYSTEMCTL = os.environ.get("QUICKDOCK_SYSTEMCTL", "systemctl")
UID = int(os.environ.get("QUICKDOCK_UID", os.getuid()))
PPID = int(os.environ.get("QUICKDOCK_PPID", os.getppid()))
STATE = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % UID, "quickdock")
CPU_FILE = os.path.join(STATE, "sysstats-cpu.json")
LOWERED_FILE = os.path.join(STATE, "sysstats-lowered.json")
MANAGER = "/user.slice/user-%d.slice/user@%d.service" % (UID, UID)
APP_SLICE = MANAGER + "/app.slice"
DEFAULT_WEIGHT = 100

SCOPE_RE = re.compile(r"(?:app-(?P<app>.+)-[^-]+|run-.+)\.scope")
UNIT_CHARS = re.compile(r"[A-Za-z0-9:_.@\\-]+")       # a unit name: no glob, no space, no line break
LAUNCHERS = {"flatpak", "gnome", "kde", "plasma", "xfce", "lxqt", "mate", "cinnamon", "budgie", "cosmic", "hyprland",
             "sway", "niri", "river", "wayfire", "labwc", "uwsm", "app2unit"} | \
    {d.lower() for d in os.environ.get("XDG_CURRENT_DESKTOP", "").split(":") if d}
RUN_RE = re.compile(r"^run-p(?P<pid>\d+)-.*\.scope$")
FRESH = 10                  # seconds: an older CPU reading counts as none


def read(path):
    """A file's text, or None if it can't be read (gone, or not allowed)."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def kb_fields(text, names):
    """{name: kB} for "Name:  123 kB" lines."""
    out = {}
    for line in (text or "").splitlines():
        k, _, v = line.partition(":")
        if k in names:
            try:
                out[k] = int(v.split()[0])
            except (IndexError, ValueError):
                pass
    return out


def unescape(name):
    """systemd's \\xNN escapes in unit names (`-` inside an id is \\x2d)."""
    return re.sub(r"\\x([0-9a-fA-F]{2})", lambda m: chr(int(m.group(1), 16)), name)


def desktop_id(unit):
    """The desktop-entry id a unit name carries, or ""."""
    m = SCOPE_RE.fullmatch(unit)
    if m and m.group("app"):
        first, _, rest = m.group("app").partition("-")
        return unescape(rest if rest and first.lower() in LAUNCHERS else m.group("app"))
    if unit.startswith("app-") and unit.endswith(".slice"):
        return unescape(unit[4:-6])
    return ""


def is_scope(unit):
    """A transient app scope: the only units Close and Lower act on."""
    return bool(SCOPE_RE.fullmatch(unit)) and bool(UNIT_CHARS.fullmatch(unit))


def unit_of(cgroup):
    """The direct child of the user's app.slice a cgroup path is in, or None."""
    if not cgroup.startswith(APP_SLICE + "/"):
        return None
    return cgroup[len(APP_SLICE) + 1:].split("/")[0] or None


def processes():
    """{pid: {"ppid", "cgroup", "ram", "swap", "ticks", "start"}} of the user's processes; ram and swap in bytes."""
    out = {}
    try:
        pids = [int(n) for n in os.listdir(PROC) if n.isdigit()]
    except OSError:
        return out
    for pid in pids:
        d = os.path.join(PROC, str(pid))
        status = read(os.path.join(d, "status"))
        stat = read(os.path.join(d, "stat"))
        cg = read(os.path.join(d, "cgroup"))
        if not status or not stat or cg is None:
            continue                                     # gone while we looked
        uid = re.search(r"^Uid:\s+(\d+)", status, re.M)
        if not uid or int(uid.group(1)) != UID:
            continue
        rest = stat[stat.rfind(")") + 2:].split()
        if len(rest) < 20:
            continue
        st = kb_fields(status, ("RssAnon", "RssShmem", "VmSwap"))           # none for a kernel thread or a zombie
        ram, swap = st.get("RssAnon", 0) + st.get("RssShmem", 0), st.get("VmSwap", 0)
        path = ""
        for line in cg.splitlines():
            if line.startswith("0::"):
                path = line[3:].strip()
        out[pid] = {"ppid": int(rest[1]), "cgroup": path, "ram": ram * 1024, "swap": swap * 1024,
                    "ticks": int(rest[11]) + int(rest[12]), "start": rest[19]}
    return out


def descriptions(units):
    """{unit: Description} from one `systemctl --user show` call; {} if it fails."""
    if not units:
        return {}
    try:
        p = subprocess.run([SYSTEMCTL, "--user", "show", "-p", "Id", "-p", "Description", "--"] + sorted(units),
                           capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return {}
    out, uid = {}, None
    for line in p.stdout.splitlines():
        if line.startswith("Id="):
            uid = line[3:]
        elif line.startswith("Description=") and uid:
            out[uid] = line[12:]
    return out


def program(description):
    """The program of a systemd-run Description ("[systemd-run] /usr/bin/app --flag" -> "/usr/bin/app")."""
    parts = description.split()
    if len(parts) >= 2 and parts[0] == "[systemd-run]":
        return parts[1]
    return ""


def load_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save_json(path, value):
    """Written whole or not at all, mode 0600, in a folder only the user can read; nothing if that fails."""
    tmp = None
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix=".sysstats.", dir=os.path.dirname(path))
        with os.fdopen(fd, "w") as f:
            json.dump(value, f)
        os.replace(tmp, path)
    except OSError:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def cpu_count():
    return len(re.findall(r"^cpu\d+ ", read(os.path.join(PROC, "stat")) or "", re.M)) or os.cpu_count() or 1


def cpu_shares(procs):
    """{pid: % of the whole machine} since the last call (0 for a process that call didn't see); saves this call's."""
    now = time.time()
    last = load_json(CPU_FILE, {})
    last = last if isinstance(last, dict) else {}
    then, prev = last.get("time"), last.get("procs")
    elapsed = now - then if isinstance(then, (int, float)) else 0.0
    if not (0 < elapsed <= FRESH and isinstance(prev, dict)):
        elapsed, prev = 0.0, {}
    scale = 100.0 / (os.sysconf("SC_CLK_TCK") * elapsed * cpu_count()) if elapsed > 0 else 0
    shares, keep = {}, {}
    for pid, p in procs.items():
        key = "%d:%s" % (pid, p["start"])
        keep[key] = p["ticks"]
        before = prev.get(key)
        shares[pid] = max(0.0, (p["ticks"] - before) * scale) if isinstance(before, int) else 0.0
    save_json(CPU_FILE, {"time": now, "procs": keep})
    return shares


def weight(unit):
    try:
        return int((read(CGROUP + APP_SLICE + "/" + unit + "/cpu.weight") or "").strip())
    except ValueError:
        return DEFAULT_WEIGHT


def exists(unit):
    return os.path.isdir(CGROUP + APP_SLICE + "/" + unit)


def lowered_record():
    """The scopes this helper lowered that still exist; drops the others from the file."""
    rec = load_json(LOWERED_FILE, [])
    rec = [u for u in rec if isinstance(u, str)] if isinstance(rec, list) else []
    live = [u for u in rec if is_scope(u) and exists(u)]
    if live != rec:
        save_json(LOWERED_FILE, live)
    return live


def self_units(self_cgroup):
    """The units that count as the dock's own: --self, and those of the helper's parent (the dock) and its ancestors."""
    out = {unit_of(self_cgroup)} if self_cgroup else set()
    pid, seen = PPID, set()
    while pid > 1 and pid not in seen:
        seen.add(pid)
        cg, stat = read(os.path.join(PROC, str(pid), "cgroup")), read(os.path.join(PROC, str(pid), "stat"))
        if cg is None or not stat:
            break
        for line in cg.splitlines():
            if line.startswith("0::"):
                out.add(unit_of(line[3:].strip()))
        try:
            pid = int(stat[stat.rfind(")") + 2:].split()[1])
        except (IndexError, ValueError):
            break
    out.discard(None)
    return out


def meminfo_used():
    m = kb_fields(read(os.path.join(PROC, "meminfo")), ("MemTotal", "MemAvailable"))
    return max(0, m.get("MemTotal", 0) - m.get("MemAvailable", 0)) * 1024


def cmd_apps(self_cgroup):
    used = meminfo_used()
    if not os.path.isdir(CGROUP + APP_SLICE):
        return {"ok": True, "apps": [], "other": {"ram": used}}
    procs = processes()
    shares = cpu_shares(procs)
    unit = {pid: unit_of(p["cgroup"]) for pid, p in procs.items()}

    # a run-p<PID> scope whose process <PID> moved to an app-* scope joins that scope
    joined = {}
    for u in set(filter(None, unit.values())):
        m = RUN_RE.match(u)
        target = unit.get(int(m.group("pid"))) if m else None
        if target and target.startswith("app-") and target.endswith(".scope"):
            joined[u] = target

    def owner(pid):
        """The app unit a process counts for: its own, else its nearest ancestor's."""
        seen = set()
        while pid in procs and pid not in seen:
            seen.add(pid)
            if unit[pid]:
                return joined.get(unit[pid], unit[pid])
            pid = procs[pid]["ppid"]
        return None

    rows = {}
    for pid, p in procs.items():
        u = owner(pid)
        if u is None:
            continue
        r = rows.setdefault(u, {"units": {u}, "ram": 0, "swap": 0, "cpu": 0.0})
        r["ram"] += p["ram"]
        r["swap"] += p["swap"]
        r["cpu"] += shares.get(pid, 0.0)
        if unit[pid]:
            r["units"].add(unit[pid])

    # rows of one desktop entry merge
    by_desktop = {}
    for u in sorted(rows):
        d = desktop_id(u) if u.endswith(".scope") else ""
        if d and d in by_desktop:
            first = rows[by_desktop[d]]
            first["units"] |= rows[u]["units"]
            for k in ("ram", "swap", "cpu"):
                first[k] += rows[u][k]
            del rows[u]
        elif d:
            by_desktop[d] = u

    runs = {u for r in rows.values() for u in r["units"] if u.startswith("run-")}
    desc = descriptions(runs)
    lowered = set(lowered_record())
    mine_units = self_units(self_cgroup)
    out = []
    for u, r in rows.items():
        units = sorted(r["units"])
        scopes = [x for x in units if is_scope(x)]
        main = next((x for x in units if x.startswith("app-") and x.endswith(".scope")), u)
        exe = next((program(desc[x]) for x in units if x.startswith("run-") and program(desc.get(x, ""))), "")
        desktop = desktop_id(main)
        if exe:
            name = os.path.basename(exe)
        elif desktop:
            name = desktop.rsplit(".", 1)[-1] if "." in desktop else desktop
        else:
            name = main
        mine = bool(mine_units & r["units"])
        is_lowered = any(x in lowered for x in scopes)
        out.append({"id": main, "units": units, "scopes": scopes, "desktop": desktop, "exec": exe, "name": name,
                    "ram": r["ram"], "swap": r["swap"], "cpu": round(r["cpu"], 1),
                    "close": bool(scopes) and not mine,
                    "lower": bool(scopes) and not mine and not is_lowered
                    and all(weight(x) == DEFAULT_WEIGHT for x in scopes),
                    "lowered": is_lowered and not mine})
    out.sort(key=lambda r: (-r["ram"], r["id"]))
    return {"ok": True, "apps": out, "other": {"ram": max(0, used - sum(r["ram"] for r in out))}}


def systemctl(*args):
    """True if `systemctl --user <args>` succeeded."""
    try:
        return subprocess.run([SYSTEMCTL, "--user"] + list(args), capture_output=True, timeout=10).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def cmd_action(cmd, units, self_cgroup):
    mine = self_units(self_cgroup)
    if not units or any(not is_scope(u) or u in mine for u in units):
        return {"ok": False, "error": "refused"}
    record = lowered_record()
    live = [u for u in units if exists(u)]
    if cmd == "close":
        return {"ok": True} if not live or systemctl("stop", "--no-block", "--", *live) else \
            {"ok": False, "error": "failed"}
    if cmd == "lower":
        if any(weight(u) != DEFAULT_WEIGHT and u not in record for u in live):
            return {"ok": False, "error": "refused"}
        ok = True
        for u in live:
            if systemctl("set-property", "--runtime", "--", u, "CPUWeight=10"):
                record = record + [u] if u not in record else record
            else:
                ok = False
        save_json(LOWERED_FILE, record)
        return {"ok": True} if ok else {"ok": False, "error": "failed"}
    # restore: what the record lists, which may be only some of a row's scopes (a second instance started later)
    mine = [u for u in live if u in record]
    if live and not mine:
        return {"ok": False, "error": "refused"}
    ok = True
    for u in mine:
        if systemctl("set-property", "--runtime", "--", u, "CPUWeight="):
            record = [x for x in record if x != u]
        else:
            ok = False
    save_json(LOWERED_FILE, record)
    return {"ok": True} if ok else {"ok": False, "error": "failed"}


def main(argv):
    args = argv[1:]
    self_cgroup = ""
    if "--self" in args:
        i = args.index("--self")
        self_cgroup = args[i + 1] if i + 1 < len(args) else ""
        del args[i:i + 2]
    cmd = args[0] if args else ""
    if cmd == "apps":
        return cmd_apps(self_cgroup)
    if cmd in ("close", "lower", "restore"):
        units = args[1:]
        if units[:1] == ["--"]:
            units = units[1:]
        return cmd_action(cmd, units, self_cgroup)
    return {"ok": False, "error": "bad-input"}


if __name__ == "__main__":
    print(json.dumps(main(sys.argv)))
