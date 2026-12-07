#!/usr/bin/env python3
"""Who is using the microphone or camera right now? (read-only, stdlib only)

  privacy.py [ignore ...]              {"ok":true,"mic":["Zen"],"cam":["zoom"]}
  privacy.py --watch [ignore ...]      stays running and prints such a line whenever the answer changes

 * mic : PipeWire nodes of class Stream/Input/Audio whose state is "running" (apps recording from a source).
         Streams that only watch a sink's monitor, volume-meter "peak detect" streams and the usual mixer apps are skipped.
 * cam : PipeWire Stream/Input/Video nodes that are running (apps reading a camera through PipeWire) plus any
         process of yours that has /dev/video* open (apps using the camera directly). pipewire/wireplumber
         themselves are ignored: they open the device just to enumerate it.
Extra args are exact executable basenames / absolute paths to treat as harmless (shown dimmed, never hidden).
"""
import json, os, selectors, shutil, subprocess, sys

# Streams are only treated as harmless when the *verified* executable (realpath of /proc/<pid>/exe, with the
# pid taken from the PipeWire client object that owns the node via the daemon's own `pipewire.sec.pid`, never from
# client-set names) is exactly one of these. Names such as application.name / media.name are attacker-controlled and are never used to hide anything.
# STREAM_BINARIES: native PipeWire clients that legitimately read streams (meters, graphs, effects).
#   NOT pipewire / pipewire-pulse / wireplumber: PulseAudio-protocol apps reach the graph *through* pipewire-pulse, so a
#   stream owned by that proxy could be any app and must never be treated as harmless.
# VIDEO_BINARIES: only for the /dev/video* opener check, where /proc/<pid>/exe really is the process holding the
#   device (pipewire / wireplumber open cameras just to enumerate them).
STREAM_BINARIES = ["easyeffects", "helvum", "qpwgraph", "carla", "cava", "quickshell"]
VIDEO_BINARIES = ["wireplumber", "pipewire"]
def _resolve(names):
    out = set()
    for b in names:
        path = shutil.which(b)
        if path: out.add(os.path.realpath(path))
    return out
STREAM_EXES, VIDEO_EXES = _resolve(STREAM_BINARIES), _resolve(VIDEO_BINARIES)
# user-supplied extras (explicit choice in widgetConfig.privacy.ignore): exact executable basenames or absolute paths
WATCH = sys.argv[1:2] == ["--watch"]
extra = set(a for a in sys.argv[1 + WATCH:] if a)

def exe_of(pid):
    try: return os.path.realpath("/proc/%d/exe" % int(pid))
    except Exception: return ""

def harmless(exe, exes):
    return bool(exe) and (exe in exes or exe in extra or os.path.basename(exe) in extra)

def pretty(props):
    for k in ("application.name", "application.process.binary", "node.description", "node.name"):
        v = props.get(k)
        if v and isinstance(v, str): return v.strip()
    return ""

def pw_dump():
    try: return json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=4).stdout or "[]")
    except Exception: return []

def pw_streams(d):
    mic, cam, quiet = [], [], []
    # daemon-set owner pid per client object (props.pipewire.sec.pid comes from the socket's peer credentials)
    clients = {o.get("id"): ((o.get("info") or {}).get("props") or {}).get("pipewire.sec.pid")
               for o in d if o.get("type") == "PipeWire:Interface:Client"}
    for o in d:
        if o.get("type") != "PipeWire:Interface:Node": continue
        info = o.get("info") or {}
        props = info.get("props") or {}
        cls = props.get("media.class", "")
        if info.get("state") != "running" or cls not in ("Stream/Input/Audio", "Stream/Input/Video"): continue
        name = pretty(props) or "Unknown app"
        kind = "cam" if cls == "Stream/Input/Video" else "mic"
        # `stream.capture.sink` is client-set, so it only de-emphasizes the stream, it does not hide it
        monitor = kind == "mic" and str(props.get("stream.capture.sink", "")).lower() == "true"
        # owner = the client object the daemon says created this node (never a client-set property)
        pid = clients.get(props.get("client.id"))
        exe = exe_of(pid) if pid else ""
        if monitor or harmless(exe, STREAM_EXES): quiet.append({"name": name, "kind": kind})
        else: (cam if kind == "cam" else mic).append(name)
    return mic, cam, quiet

def cameras_asleep():
    """True when every camera is a USB device the kernel has suspended. A camera can't send a frame without being
    resumed, so then nobody is using one and the /proc scan below (about 100 ms of CPU, every few seconds) can be
    skipped. Any doubt (no USB parent, unreadable state, a camera that is awake or never suspends) means scan."""
    try: devs = [d for d in os.listdir("/sys/class/video4linux") if d.startswith("video")]
    except OSError: return False
    if not devs: return False
    for d in devs:
        try:
            usb = os.path.dirname(os.path.realpath("/sys/class/video4linux/%s/device" % d))   # interface -> USB device
            if not os.path.exists(os.path.join(usb, "idVendor")): return False
            with open(os.path.join(usb, "power", "runtime_status")) as f:
                if f.read().strip() != "suspended": return False
        except OSError: return False
    return True

def video_openers():
    res, quiet, me = [], [], os.getuid()
    if cameras_asleep(): return res, quiet
    try: pids = [p for p in os.listdir("/proc") if p.isdigit()]
    except Exception: return res, quiet
    for pid in pids:
        try:
            if os.stat("/proc/" + pid).st_uid != me: continue
            fds = os.listdir("/proc/%s/fd" % pid)
        except Exception: continue
        hit = False
        for fd in fds:
            try:
                if os.readlink("/proc/%s/fd/%s" % (pid, fd)).startswith("/dev/video"): hit = True; break
            except Exception: continue
        if not hit: continue
        try: comm = open("/proc/%s/comm" % pid).read().strip()
        except Exception: comm = "Unknown app"
        # pipewire/wireplumber open the device just to enumerate it: recognised by exact verified exe, shown dimmed
        if harmless(exe_of(pid), VIDEO_EXES): quiet.append({"name": comm, "kind": "cam"})
        else: res.append(comm)
    return res, quiet

def uniq(l): return sorted(set(x for x in l if x), key=str.lower)

def answer(objs):
    mic, cam, quiet = pw_streams(objs)
    vcam, vquiet = video_openers()
    cam += vcam
    quiet += vquiet
    seen, q = set(), []
    for x in quiet:
        k = (x["kind"], x["name"])
        if k not in seen: seen.add(k); q.append(x)
    return json.dumps({"ok": True, "mic": uniq(mic), "cam": uniq(cam), "quiet": q})

def watch():
    """`pw-dump -m` prints the whole graph once, then each changed object (whole, with every info field) as it
    changes, and {"id": N, "info": null} when one goes away. Keeping that graph here means a stream starting or
    stopping is seen at once without polling. Cameras used directly (not through PipeWire) have no such event, so
    they are checked every 3 s, which costs a few sysfs reads while every camera is asleep. Exits when the dock
    closes stdin or pw-dump dies; the widget starts it again."""
    graph, buf, last, dec = {}, "", None, json.JSONDecoder()
    try: mon = subprocess.Popen(["pw-dump", "-m", "-N"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError: mon = None
    sel = selectors.DefaultSelector()
    sel.register(sys.stdin, selectors.EVENT_READ, "in")
    if mon: sel.register(mon.stdout, selectors.EVENT_READ, "pw")
    while True:
        for key, _ in sel.select(3):
            if key.data == "in":
                if not os.read(sys.stdin.fileno(), 4096): return
                continue
            chunk = os.read(mon.stdout.fileno(), 1 << 16)
            if not chunk: return
            buf += chunk.decode("utf-8", "replace")
            if len(buf) > 64 << 20: return     # not JSON we understand; let the widget start over
            while "\n]" in buf:                # each update is one array whose closing bracket starts a line
                try: objs, end = dec.raw_decode(buf.lstrip())
                except ValueError: break
                buf = buf.lstrip()[end:]
                for o in objs if isinstance(objs, list) else []:
                    if not isinstance(o, dict) or "id" not in o: continue
                    if o.get("info") is None and "type" not in o: graph.pop(o["id"], None)
                    else: graph[o["id"]] = o
        now = answer(list(graph.values()))
        if now != last:
            print(now, flush=True)
            last = now

if WATCH:
    try: watch()
    except (BrokenPipeError, KeyboardInterrupt): pass
else:
    print(answer(pw_dump()))
