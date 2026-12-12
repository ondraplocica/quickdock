#!/usr/bin/env python3
"""Peripheral battery helper (stdlib, read-only).
  periph.py solaar    -> Logitech devices read from the receiver over HID++ (`--force`: from `solaar show`, slow, ~6 s)
  periph.py system    -> upower devices + connected Bluetooth devices + a wired Keychron row when it has no battery source
Output: {"ok":true,"devices":[{"id","name","kind","pct":0-100|null,"state":"charging|discharging|full|wired|asleep|unknown","source","stale"?,"ts"?}]}
A Logitech device that is asleep has no battery reading; its last known reading is kept in a private cache and returned with "stale":true.
Names come from hardware: the widget renders them PlainText.
"""
import glob, json, os, re, select, stat, subprocess, sys, time
def sh(cmd, timeout=20):
    try: return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except Exception: return ""
def clean(n): return re.sub(r"\b(\w+) \1\b", r"\1", n).strip()
def valid_name(n): return isinstance(n, str) and bool(n.strip()) and n.isprintable()
def norm_state(s):
    s = (s or "").lower().replace("fully-charged", "full").replace("fully charged", "full").replace("pending-charge", "charging")
    for k in ("discharging", "charging", "full"):        # "discharging" must win: it contains "charging"
        if k in s: return k
    return "unknown"

KNOWN_KINDS = {"mouse", "keyboard", "headset", "headphones", "gaming-input", "touchpad", "trackball", "numpad", "phone", "tablet", "device"}
def guess_kind(name):
    n = name.lower()
    if re.search(r"master|anywhere|mouse|mx ergo|lift|trackball|g\d{3}", n): return "mouse"
    if re.search(r"keys|keyboard|k\d{3}|craft", n): return "keyboard"
    return "device"

def parse_solaar(text):
    devs, cur = [], None
    for line in text.splitlines():
        m = re.match(r"^  (\d+): (.+)$", line)
        if m: cur = {"id": "solaar:" + m.group(1) + ":" + m.group(2), "name": clean(m.group(2)), "kind": "mouse", "pct": None, "state": "unknown", "source": "solaar"}; devs.append(cur); continue
        if cur is None: continue
        k = re.match(r"^\s+Kind\s*:\s*(\w+)", line)
        if k: cur["kind"] = k.group(1).lower()
        b = re.match(r"^\s+Battery:\s*(\d+)%(?:,\s*(?:BatteryStatus\.)?(\w+))?", line)
        if b: cur["pct"] = int(b.group(1)); cur["state"] = norm_state(b.group(2))
    for d in devs:                                            # Solaar sometimes prints "Kind: none" while a device is idle
        if d["kind"] not in KNOWN_KINDS or d["kind"] == "device": d["kind"] = guess_kind(d["name"])
    return devs        # entries without a reading = asleep / offline; see with_last_known()

CACHE_MAX_AGE = 14 * 86400
# `solaar show` starts a second Solaar process that talks to the same receiver and REWRITES ~/.config/solaar/config.yaml;
# that is suspected of making the running Solaar app miss the mouse waking up. So readings come from hidpp_devices(),
# and `periph.py solaar --force` is the only way to run `solaar show`.
def _cache_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    d = os.path.join(base, "quickdock")
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        st = os.lstat(d)
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022: return None
    except OSError: return None
    return d

def _load_cache(d):
    f = os.path.join(d, "periph-last.json")
    try:
        st = os.lstat(f)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_size > 65536: return {}
        data = json.load(open(f))
        # drops entries saved under a garbage name (a battery reply read as a name, before SWID moved off 0x0B)
        return {k: v for k, v in data.items() if k == "_meta" or valid_name(k)} if isinstance(data, dict) else {}
    except (OSError, ValueError): return {}

def _save_cache(d, data):
    f = os.path.join(d, "periph-last.json"); tmp = "%s.%d.tmp" % (f, os.getpid())
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as fh: json.dump(data, fh)
        os.replace(tmp, f)
    except OSError:
        try: os.unlink(tmp)
        except OSError: pass

def with_last_known(devs, now=None, queried=False):
    """Awake devices update the cache; asleep/offline ones (and ones missing right now) come back from it, stale:true."""
    now = int(now if now is not None else time.time())
    d = _cache_dir(); cache = _load_cache(d) if d else {}
    meta = cache.pop("_meta", None)
    out, seen = [], set()
    for dev in devs:
        key = dev["name"]; seen.add(key)
        if dev["pct"] is not None:
            cache[key] = {"pct": dev["pct"], "state": dev["state"], "kind": dev["kind"] if dev["kind"] in KNOWN_KINDS else guess_kind(key), "ts": now}
            out.append(dev)
        elif isinstance(cache.get(key), dict) and now - int(cache[key].get("ts", 0)) < CACHE_MAX_AGE:
            c = cache[key]
            out.append(dict(dev, pct=int(c.get("pct", 0)), kind=(str(c.get("kind")) if str(c.get("kind")) in KNOWN_KINDS and c.get("kind") != "device" else dev["kind"]), state="asleep", stale=True, ts=int(c.get("ts", 0))))
    for key, c in list(cache.items()):                       # cached but not listed by solaar at all right now
        if key in seen or not isinstance(c, dict): continue
        age = now - int(c.get("ts", 0))
        if age < CACHE_MAX_AGE:
            out.append({"id": "solaar:cached:" + key, "name": key, "kind": (str(c.get("kind")) if str(c.get("kind")) in KNOWN_KINDS and c.get("kind") != "device" else guess_kind(key)), "pct": int(c.get("pct", 0)),
                        "state": "asleep", "source": "solaar", "stale": True, "ts": int(c.get("ts", 0))})
    cache = {k: v for k, v in cache.items() if isinstance(v, dict) and now - int(v.get("ts", 0)) < CACHE_MAX_AGE}
    if queried: meta = {"last_query": now}   # only the time of the last `solaar show`; kept for compatibility
    if isinstance(meta, dict): cache["_meta"] = {"last_query": int(meta.get("last_query", 0))}
    if d: _save_cache(d, dict(list(cache.items())[:50]))
    return out

def parse_upower(blob):
    """`upower -i` output blocks for one device each"""
    d = {"kind": "device", "pct": None, "state": "unknown", "name": "", "source": "upower"}; ps = False
    for line in blob.splitlines():
        s = line.strip()
        if re.match(r"^(mouse|keyboard|headset|headphones|gaming-input|phone|tablet|touchpad|pen|media-player|speakers|monitor|bluetooth-generic|battery|ups)$", s): d["kind"] = s
        m = re.match(r"^(model|native-path|state|percentage|power supply|serial):\s*(.*)$", s)
        if not m: continue
        k, v = m.groups()
        if k == "model": d["name"] = clean(v)
        elif k == "native-path": d.setdefault("path", v)
        elif k == "state": d["state"] = norm_state(v)
        elif k == "percentage":
            n = re.match(r"(\d+)", v); d["pct"] = int(n.group(1)) if n else None
        elif k == "power supply": ps = v.lower() == "yes"
    if ps or d["pct"] is None: return None                # skip the laptop/system battery and meterless rows
    if not d["name"]: d["name"] = d.get("path", "Device")
    d["id"] = "upower:" + d.get("path", d["name"])
    return d

def upower_devices():
    out = []
    for p in sh(["upower", "-e"]).splitlines():
        if "DisplayDevice" in p or "line_power" in p or "battery_BAT" in p: continue
        d = parse_upower(sh(["upower", "-i", p]))
        if d: out.append(d)
    return out

def bluetooth_devices():
    out = []
    for line in sh(["bluetoothctl", "devices", "Connected"], 6).splitlines():
        m = re.match(r"^Device ([0-9A-F:]{17}) (.+)$", line.strip(), re.I)
        if not m: continue
        info = sh(["bluetoothctl", "info", m.group(1)], 6)
        b = re.search(r"Battery Percentage:\s*0x[0-9a-f]+\s*\((\d+)\)", info, re.I)
        if not b: continue
        ic = re.search(r"Icon:\s*(\S+)", info)
        kind = "headset" if ic and ("audio" in ic.group(1) or "headset" in ic.group(1)) else (ic.group(1) if ic else "device")
        out.append({"id": "bt:" + m.group(1), "name": clean(m.group(2)), "kind": kind, "pct": int(b.group(1)), "state": "unknown", "source": "bluetooth"})
    return out

def wired_keychron(have):
    names = set()
    for f in glob.glob("/sys/class/hidraw/hidraw*/device/uevent"):
        try: t = open(f).read()
        except OSError: continue
        m = re.search(r"^HID_NAME=(.*Keychron.*)$", t, re.M)
        if m: names.add(clean(m.group(1)))
    out = []
    for n in sorted(names):
        if not any(n.lower() in h["name"].lower() or h["name"].lower() in n.lower() for h in have):
            out.append({"id": "wired:" + n, "name": n, "kind": "keyboard", "pct": None, "state": "wired", "source": "usb"})
    return out

# Logitech batteries straight from the receiver over HID++ (the kernel has no driver for Bolt receivers, so upower
# never sees them). Read-only requests with our own software id: no second Solaar process, no config rewrite.

# Our software id: replies are matched on it, so traffic for other HID++ clients (or from them) is skipped.
# Solaar >= 1.1.20 always uses 0x0B (base.py SOLAAR_SOFTWARE_ID, which also lists 0x07 OpenRGB, 0x0A LGSTrayEx,
# 0x0D G HUB, 0x0F firmware). Sharing 0x0B made each side take the other's replies: a battery reply read as the
# device name gave ghost devices that mirrored the mouse's reading.
SWID = 0x0C
KINDS = {0: "keyboard", 2: "numpad", 3: "mouse", 4: "touchpad", 5: "trackball", 8: "headset"}

def hidpp_nodes():
    """Logitech receivers / devices whose hidraw node carries HID++ long reports (vendor page 0xFF00, report id 0x11)"""
    out = []
    for h in sorted(glob.glob("/sys/class/hidraw/hidraw*")):
        try:
            if ":0000046D:" not in open(h + "/device/uevent").read().upper(): continue
            rd = open(h + "/device/report_descriptor", "rb").read()
        except OSError: continue
        if b"\x06\x00\xff" in rd and b"\x85\x11" in rd: out.append("/dev/" + os.path.basename(h))
    return out

class Dev:
    def __init__(self, fd, idx): self.fd, self.idx = fd, idx
    def call(self, feat, fn, params=b"", timeout=1.0):
        """one HID++ 2.0 request; returns the reply params, or None (error, asleep, no reply)"""
        msg = bytes([0x11, self.idx, feat, (fn << 4) | SWID]) + params
        os.write(self.fd, msg.ljust(20, b"\0"))
        end = time.monotonic() + timeout
        while (left := end - time.monotonic()) > 0:
            if not select.select([self.fd], [], [], left)[0]: break
            r = os.read(self.fd, 64)
            if len(r) < 7 or r[1] != self.idx: continue
            if r[0] == 0x10 and r[2] == 0x8F and r[3] == feat: return None        # HID++ 1.0 error: unpaired or asleep
            if r[0] != 0x11: continue
            if r[2] == 0xFF and r[3] == feat and r[4] == ((fn << 4) | SWID): return None   # HID++ 2.0 error
            if r[2] == feat and r[3] == ((fn << 4) | SWID): return r[4:]
        return None
    def feature(self, fid):
        r = self.call(0, 0, bytes([fid >> 8, fid & 0xFF]))
        return r[0] if r and r[0] else None
    def name(self):
        f = self.feature(0x0005)
        if f is None: return None
        r = self.call(f, 0)
        if not r: return None
        n, s = r[0], b""
        while len(s) < n:
            part = self.call(f, 1, bytes([len(s)]))
            if not part: break
            s += part[: n - len(s)]
        name = s.decode("utf-8", "replace").strip("\0 ")
        if not valid_name(name): return None                          # someone else's reply, not a name
        k = self.call(f, 2)
        return name, KINDS.get(k[0], "device") if k else "device"
    def battery(self):
        f = self.feature(0x1004)                                       # UNIFIED_BATTERY
        if f is not None:
            r = self.call(f, 1)
            if r and r[0] <= 100: return r[0], {0: "discharging", 1: "charging", 2: "charging", 3: "full"}.get(r[2], "unknown")
        f = self.feature(0x1000)                                       # BATTERY_STATUS
        if f is not None:
            r = self.call(f, 0)
            if r and 0 < r[0] <= 100: return r[0], {0: "discharging", 1: "charging", 2: "charging", 3: "full"}.get(r[2], "unknown")
        return None

def hidpp_devices():
    """[{name, kind, pct|None, state}] for every paired HID++ 2.0 device that answers; asleep ones come back with pct None"""
    out = []
    for node in hidpp_nodes():
        try: fd = os.open(node, os.O_RDWR | os.O_NONBLOCK)
        except OSError: continue
        try:
            for idx in range(1, 7):
                d = Dev(fd, idx)
                nk = d.name()
                if not nk: continue
                b = d.battery()
                out.append({"id": "solaar:%d:%s" % (idx, nk[0]), "name": clean(nk[0]), "kind": nk[1], "pct": b[0] if b else None,
                             "state": b[1] if b else "unknown", "source": "solaar"})
        except OSError: pass
        finally: os.close(fd)
    return out

def dedupe(devs):
    seen, out = set(), []
    for d in devs:
        k = d["name"].lower()
        if k in seen: continue
        seen.add(k); out.append(d)
    return out

if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["solaar"]:
        now = int(time.time())
        if "--force" in a: devs = with_last_known(parse_solaar(sh(["solaar", "show"], 25)), now, queried=True)
        else: devs = with_last_known(hidpp_devices(), now)    # asleep devices come back from the cache, stale:true
        print(json.dumps({"ok": True, "devices": devs}))
    elif a[:1] == ["system"]:
        devs = dedupe(upower_devices() + bluetooth_devices())
        print(json.dumps({"ok": True, "devices": devs + wired_keychron(devs)}))
    else: print(json.dumps({"ok": False, "error": "usage"}))
