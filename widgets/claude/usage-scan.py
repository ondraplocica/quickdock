#!/usr/bin/env python3
"""Token and cost totals from Claude Code's session logs, for get-claude-usage (stdlib only, read-only on the logs).

  usage-scan.py <projects dir> <week start> <month start> <today> <day dates, comma-separated> <pricing>

pricing: "family:in:out:cache_read:cache_write,..." in USD per token ("" = no costs).
Prints the KEY=value lines get-claude-usage reads (WEEK_TOKENS, DAILY, WEEK_COST, ...), over the logs changed in the
last 31 days, counting every "assistant" line as the old find | jq | awk pipeline did.

The logs only grow, so each file's per-day totals are cached with the byte offset read so far
(~/.cache/quickdock/claude-usage-scan.json, mode 0600): a run reads only the lines appended since the last one,
instead of the whole month of logs (hundreds of MB) every two minutes.
"""
import json, os, stat, sys, time

MAX_AGE = 31 * 86400
VERSION = 1
SAVE_AFTER = 256 << 20        # bytes read from one log


def cache_path():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    d = os.path.join(base, "quickdock")
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        st = os.lstat(d)
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022: return None
    except OSError: return None
    return os.path.join(d, "claude-usage-scan.json")


def load(path):
    try:
        st = os.lstat(path)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_size > 32 << 20: return {}
        with open(path) as f: data = json.load(f)
        return data.get("files", {}) if isinstance(data, dict) and data.get("v") == VERSION else {}
    except (OSError, ValueError): return {}


def save(path, files):
    tmp = "%s.%d.tmp" % (path, os.getpid())
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as fh: json.dump({"v": VERSION, "files": files}, fh, separators=(",", ":"))
        os.replace(tmp, path)
    except OSError:
        try: os.unlink(tmp)
        except OSError: pass


def family_of(model):
    parts = model.split("-")
    return parts[1] if len(parts) >= 3 and parts[0] == "claude" else model


def new_lines(path, entry):
    """the whole lines after entry["off"], one at a time (a log can be several GB); moves the offset past each"""
    with open(path, "rb") as f:
        f.seek(entry["off"])
        for line in f:
            if not line.endswith(b"\n"): return                          # a half-written last line waits for the next run
            entry["off"] += len(line)
            yield line


def scan(path, entry, st):
    """add the lines appended to `path` since entry["off"] to entry; returns the updated entry"""
    if not entry or entry.get("ino") != st.st_ino or st.st_size < entry.get("off", 0):
        entry = {"ino": st.st_ino, "off": 0, "days": {}, "sess": {}}      # new, replaced or truncated: read it all
    if st.st_size == entry["off"]: return entry
    days, sess = entry["days"], entry["sess"]
    for line in new_lines(path, entry):
        if b'"assistant"' not in line: continue                          # cheap test before parsing
        try: d = json.loads(line)
        except ValueError: continue
        if not isinstance(d, dict) or d.get("type") != "assistant": continue
        ts = d.get("timestamp")
        if not isinstance(ts, str): continue
        date = ts[:10]
        msg = d.get("message")
        msg = msg if isinstance(msg, dict) else {}
        u = msg.get("usage")
        u = u if isinstance(u, dict) else {}
        fam = family_of(str(msg.get("model") or "unknown"))
        row = days.setdefault(date, {}).setdefault(fam, [0, 0, 0, 0, 0])
        for i, k in enumerate(("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")):
            v = u.get(k)
            if isinstance(v, (int, float)): row[i] += int(v)
        row[4] += 1
        s = str(d.get("sessionId") or "unknown")
        ids = sess.setdefault(date, [])
        if s not in ids: ids.append(s)
    return entry


def main(a):
    projects, week_start, month_start, today, day_dates, pricing = (a + [""] * 6)[:6]
    dates = day_dates.split(",")
    price = {}
    for p in filter(None, pricing.split(",")):
        f = p.split(":")
        if len(f) >= 5:
            try: price[f[0]] = [float(x) for x in f[1:5]]
            except ValueError: pass

    cp = cache_path()
    old = load(cp) if cp else {}
    files, now = {}, time.time()
    # like `find`: symlinked folders are not followed (a project folder can be a link to another one,
    # and following it would count the same logs twice)
    paths = [os.path.join(r, n) for r, _, names in os.walk(projects) for n in names if n.endswith(".jsonl")]
    for path in paths:
        try: st = os.stat(path)
        except OSError: continue
        if now - st.st_mtime >= MAX_AGE: continue
        done = old.get(path, {}).get("off", 0)
        try: files[path] = scan(path, old.get(path), st)
        except OSError: continue
        if cp and files[path]["off"] - done > SAVE_AFTER: save(cp, {**old, **files})   # a killed run keeps the big logs it read
    if cp: save(cp, files)

    day, day_cost, week_model, week_sess = {}, {}, {}, set()
    week_tokens = week_msgs = month_tokens = 0
    week_cost = month_cost = 0.0
    for e in files.values():
        for date, fams in e["days"].items():
            for fam, (inp, out, cr, cw, n) in fams.items():
                total = inp + out + cr + cw
                day[date] = day.get(date, 0) + total
                if date >= week_start:
                    week_model[fam] = week_model.get(fam, 0) + total
                    week_tokens += total; week_msgs += n
                if date >= month_start: month_tokens += total
                if fam in price:
                    pi, po, pr, pw = price[fam]
                    cost = inp * pi + out * po + cr * pr + cw * pw
                    day_cost[date] = day_cost.get(date, 0.0) + cost
                    if date >= week_start: week_cost += cost
                    if date >= month_start: month_cost += cost
        for date, ids in e["sess"].items():
            if date >= week_start: week_sess.update(ids)

    print("WEEK_TOKENS=%d" % week_tokens)
    print("WEEK_MESSAGES=%d" % week_msgs)
    print("WEEK_SESSIONS=%d" % len(week_sess))
    print("MONTH_TOKENS=%d" % month_tokens)
    print("DAILY=" + ",".join(str(day.get(d, 0)) for d in dates))
    print("WEEK_MODELS=" + ",".join("%s:%d" % (m, t) for m, t in week_model.items() if t > 0))
    print("DAILY_COSTS=" + ",".join("%.2f" % day_cost.get(d, 0.0) for d in dates))
    print("TODAY_COST=%.2f" % day_cost.get(today, 0.0))
    print("WEEK_COST=%.2f" % week_cost)
    print("MONTH_COST=%.2f" % month_cost)


if __name__ == "__main__":
    main(sys.argv[1:])
