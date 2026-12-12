#!/bin/bash
# System Stats dropdown and memory warnings on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/sysstats.sh
# Stops the dock from ~/quickdock on the VM (closeAll first, then that one quickshell by PID), gives the VM's
# config/dock.json a bar with only the sysstats tile at scale 1.2 and no widgetConfig.sysstats (a copy under a new name,
# dock.json.sysstats.XXXXXX, is put back when the script ends), adds a headless output if there is only one monitor
# (removed at the end), so two bars sample the same memory and only one may notify, starts a test app that holds 300 MB
# in the scope app-sysstatstest-1.scope, starts the dock and drives it with `ipc call dock action sysstats ...`. The dock reads its
# memory figures from a file the script writes (QUICKDOCK_MEMINFO), and runs with a stub folder first in PATH
# (~/.cache/quickdock-sysstats on the VM, removed at the end): notify-send there adds its arguments to notify.log, and
# python3 there fails `sysstats.py apps` while the file fail-apps exists. Removes the record of the last warning
# ($XDG_RUNTIME_DIR/quickdock/sysstats-warned.json) at the start and the end. Prints "PASS <case>" or
# "FAIL <case>: <detail>" for each case, then checks the dock's log (~/dock.log on the VM). Exits 1 if anything failed.
# Stops the dock and the test app at the end.
# Screenshots: the dropdown is found by comparing the screen with it closed and open, the text in it read with
# tesseract; the tile's RAM figure is found by its "RAM" label, and its colour checked against Theme.warn / Theme.bad.
# Needs on the VM: ydotool (ydotoold running, sudo -n for it); on the desktop: python3 with Pillow, tesseract.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default `vm` on PATH
#   OUT=<dir>       also save crops of the open dropdown there (sysstats.png and sysstats-<case>.png)
set -uo pipefail
VM=${VM:-vm}
failed=0
tmp=$(mktemp -d)

# On the VM: CFG the dock's config, ST the stub folder, MI the meminfo the dock reads, U the test app's scope;
# Q = `quickshell ipc ... call dock`; W <tenths> <cmd...> waits until cmd succeeds;
# mem <available %> <swap used %|none>: writes MI (16 GiB, 8 GiB swap), in one rename;
# notes: the lines notify-send got; weight: the test app's CPUWeight; dock: the PIDs of the dock from ~/quickdock,
# also of the one Quickshell's crash handler started again (the stub first in its PATH); stop: that dock, the safe way;
# start: starts it (with the stub and MI); up: waits until it answers.
pre='CFG=$HOME/quickdock/config/dock.json ST=$HOME/.cache/quickdock-sysstats U=app-sysstatstest-1.scope
    MI=$HOME/.cache/quickdock-sysstats/meminfo RT=$XDG_RUNTIME_DIR/quickdock
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    mem() { python3 -c "import sys
t, s = 16777216, 8388608
a = t * int(sys.argv[1]) // 100
sf = s if sys.argv[2] == \"none\" else s - s * int(sys.argv[2]) // 100
if sys.argv[2] == \"none\": s = sf = 0
print(\"MemTotal: %d kB\nMemFree: %d kB\nMemAvailable: %d kB\nBuffers: %d kB\nCached: %d kB\nSReclaimable: %d kB\nSwapTotal: %d kB\nSwapFree: %d kB\" % (t, a // 2, a, a // 8, a // 4, a // 16, s, sf))" "$1" "$2" > "$MI.tmp" && mv -f "$MI.tmp" "$MI"; }
    notes() { cat "$ST/notify.log" 2>/dev/null; true; }
    weight() { systemctl --user show -p CPUWeight --value "$U"; }
    dock() { for p in $(pgrep -x quickshell); do
            if tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" ||
                tr "\0" "\n" 2>/dev/null < /proc/$p/environ | grep -q -- "^PATH=$ST:"; then echo $p; fi
        done; true; }
    stop() { Q closeAll > /dev/null 2>&1; sleep 1.5; for p in $(dock); do kill $p; done
        W 50 eval "[ -z \"\$(dock)\" ]"; true; }
    start() { (cd ~; PATH="$ST:$PATH" QUICKDOCK_MEMINFO="$MI" setsid quickshell -p "$HOME/quickdock" > ~/dock.log 2>&1 < /dev/null &); }
    up() { W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""; }
    '
r() { "$VM" run "$pre $1"; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

# bak: the copy of dock.json to put back ("none": there was none); output: the headless output this script added;
# ws: the workspace to go back to (the run uses an empty one, so no window changes between two screenshots)
bak="" output="" ws=""
cleanup() {
    r "stop
        systemctl --user stop \"\$U\" 2>/dev/null; systemctl --user reset-failed \"\$U\" 2>/dev/null
        rm -rf \"\$ST\" \"\$RT/sysstats-warned.json\" \"\$RT/sysstats-lowered.json\"
        if [ '$bak' = none ]; then rm -f \"\$CFG\"; elif [ -n '$bak' ]; then mv -f '$bak' \"\$CFG\"; fi
        for o in $output; do hyprctl output remove \$o > /dev/null; done
        [ -n '$ws' ] && hyprctl dispatch workspace '$ws' > /dev/null"
    rm -rf "$tmp"
}
trap cleanup EXIT

# --- set up: the dock stopped, a bar with only the sysstats tile, the stubs, memory at 50 % free, the test app
bak=$(r 'stop
    if [ -e "$CFG" ]; then b=$(mktemp "$CFG.sysstats.XXXXXX") && cp -p "$CFG" "$b" && echo "$b"; else echo none; fi')
if [ -z "$bak" ]; then
    echo "FAIL set up: no copy of dock.json"
    exit 1
fi
if [ "$("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys; print(len(json.load(sys.stdin)))')" -lt 2 ]; then
    output=SYSSTATS-TEST
    # a rule first, so it sits right of the other screens: a catch-all monitor rule would put it on top of them at 0x0,
    # and clicks would land on the wrong bar (the rule stays in the running Hyprland, for that name only)
    right=$("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys; print(max(m["x"] + m["width"] for m in json.load(sys.stdin)))')
    "$VM" run "hyprctl keyword monitor $output,1920x1080@60,${right}x0,1 && hyprctl output create headless $output" > /dev/null
fi
ws=$("$VM" run 'hyprctl activeworkspace -j' | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')
"$VM" run 'hyprctl dispatch workspace name:sysstats-test' > /dev/null
r 'python3 - "$CFG" <<"EOF"
import json, os, sys
p = sys.argv[1]
src = p if os.path.exists(p) else os.path.join(os.path.dirname(p), "dock.default.json")
c = json.load(open(src))
c["widgets"] = ["@center", "sysstats"]
c["scale"] = 1.2
(c.get("widgetConfig") or {}).pop("sysstats", None)
json.dump(c, open(p + ".tmp", "w"), indent=2)
EOF
    mv -f "$CFG.tmp" "$CFG"
    systemctl --user stop "$U" 2>/dev/null; systemctl --user reset-failed "$U" 2>/dev/null
    rm -rf "$ST" "$RT/sysstats-warned.json" "$RT/sysstats-lowered.json"
    mkdir -p "$ST" && touch "$ST/begun"
    printf "#!/bin/sh\nprintf \"%%s|\" \"\$@\" >> \"%s/notify.log\"\necho >> \"%s/notify.log\"\n" "$ST" "$ST" > "$ST/notify-send"
    sed -e "s|@ST@|$ST|g" -e "s|@PY@|$(command -v python3)|" > "$ST/python3" <<"STUB"
#!/bin/sh
if [ "${2##*/}" = sysstats.py ] && [ "$3" = apps ] && [ -e "@ST@/fail-apps" ]; then exit 1; fi
exec @PY@ "$@"
STUB
    chmod +x "$ST/notify-send" "$ST/python3"
    mem 50 10
    (setsid systemd-run --user --scope --unit="$U" python3 -c "import time
b = b\"\\x01\" * (300 << 20)
time.sleep(900)" > /dev/null 2>&1 < /dev/null &)
    W 50 systemctl --user is-active --quiet "$U"
    start'
if ! r up; then
    echo "FAIL start: the dock does not answer"
    "$VM" run 'tail -5 ~/dock.log'
    exit 1
fi
# the bar renders slowly on the VM
sleep 5

# --- screenshots
# layer surfaces of the dock (the bars) as x,y,w,h, and the screenshot's origin in layout coordinates
layers=$("$VM" run 'hyprctl layers -j' | python3 -c 'import json, sys
print(" ".join("%d,%d,%d,%d" % (l["x"], l["y"], l["w"], l["h"])
    for m in json.load(sys.stdin).values() for ls in m["levels"].values() for l in ls if l["namespace"] == "quickdock"))')
read -r ox oy < <("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)
print(min(x["x"] for x in m), min(x["y"] for x in m))')
# the dropdown's scale (Dock.dropScale)
s=$(r 'python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
u = max(0.7, min(1.6, c.get(\"scale\") or 1))
print(max(0.7, min(1.8, c[\"dropdownScale\"] if \"dropdownScale\" in c else u)))" "$CFG"')
shot() { "$VM" shot "$tmp/$1.png"; }
click() {   # click <x> <y>: the pointer there (layout coordinates), then a left click; it stays there
    r "hyprctl dispatch movecursor $1 $2 > /dev/null; sleep 0.3; sudo -n ydotool click 0xC0 > /dev/null"
}
# img <mode> <args...>: drop A B -> "x y w h" (layout coordinates) of what changed outside the bars; ocr A x y w h ->
# the text; find A WORD -> "x y left" of the word inside the bars; findin A x y w h WORD -> the same inside that area;
# crop A x y w h OUT;
# tint A x y w h COLOR -> how many pixels there are within 40 of COLOR (#rrggbb) in each channel
img() {
    python3 - "$tmp" "$ox" "$oy" "$layers" "$@" <<'EOF'
import difflib, os, subprocess, sys, tempfile
from PIL import Image, ImageChops, ImageDraw, ImageOps
tmp, ox, oy, layers, mode = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4].split(), sys.argv[5]
a = sys.argv[6:]
rects = [tuple(map(int, r.split(","))) for r in layers]
load = lambda n: Image.open(os.path.join(tmp, n + ".png")).convert("RGB")
def box(x, y, w, h):
    return (x - ox, y - oy, x - ox + w, y - oy + h)
def tesseract(im, *args):
    # dark text on white, three times the size: the text is what is brighter (on a dark theme) than a cut between the
    # background and the brightest pixel. Two cuts: halfway for the bright text, a fifth of the way for the dim and the
    # red text; the results are joined
    im = ImageOps.grayscale(im)
    v = sorted(im.getdata())
    if v[len(v) // 2] > 128:
        im = ImageOps.invert(im)
        v = sorted(im.getdata())
    out = []
    for share in (0.5, 0.2):
        cut = v[len(v) // 2] + (v[-1] - v[len(v) // 2]) * share
        b = im.point(lambda x: 0 if x > cut else 255).resize((im.width * 3, im.height * 3), Image.LANCZOS)
        with tempfile.NamedTemporaryFile(suffix=".png") as f:
            b.save(f.name)
            out.append(subprocess.run(["tesseract", f.name, "-", "--psm", "6", *args], capture_output=True,
                                      text=True).stdout)
    if args:   # tsv: one header
        return out[0].rstrip("\n") + "\n" + "\n".join(out[1].splitlines()[1:])
    return out[0] + "\n" + out[1]
if mode == "drop":
    A, B = load(a[0]), load(a[1])
    d = ImageChops.difference(A, B).convert("L").point(lambda v: 255 if v > 12 else 0)
    draw = ImageDraw.Draw(d)
    for x, y, w, h in rects:
        draw.rectangle([x - ox - 8, y - oy - 8, x - ox + w + 8, y - oy + h + 8], fill=0)
    bb = d.getbbox()
    if bb:
        print(bb[0] + ox, bb[1] + oy, bb[2] - bb[0], bb[3] - bb[1])
elif mode == "ocr":
    print(" ".join(tesseract(load(a[0]).crop(box(*map(int, a[1:5])))).split()))
elif mode in ("find", "findin"):
    # the word most like the one asked for (any case; small text is often read a letter off): "x y left" of it
    areas, word = (rects, a[1]) if mode == "find" else ([tuple(map(int, a[1:5]))], a[5])
    best = (0.6, None)
    for x, y, w, h in areas:
        for line in tesseract(load(a[0]).crop(box(x, y, w, h)), "tsv").splitlines()[1:]:
            c = line.split("\t")
            if len(c) == 12 and c[11].strip():
                q = difflib.SequenceMatcher(None, c[11].strip().lower(), word.lower()).ratio()
                if q >= best[0]:
                    l, t, ww, hh = map(int, c[6:10])
                    best = (q, (round(x + (l + ww / 2) / 3), round(y + (t + hh / 2) / 3), round(x + l / 3)))
    if best[1]:
        print(*best[1])
elif mode == "crop":
    load(a[0]).crop(box(*map(int, a[1:5]))).save(a[5])
else:
    want = tuple(int(a[5][i:i + 2], 16) for i in (1, 3, 5))
    im = load(a[0]).crop(box(*map(int, a[1:5])))
    print(sum(1 for p in im.getdata() if all(abs(p[i] - want[i]) <= 40 for i in range(3))))
EOF
}

# logcheck <case>: no crash report from Quickshell since the set up, and none of the plan's error lines in the log
logcheck() {
    local log
    log=$(r 'find ~/.cache/quickshell/crashes -mindepth 1 -maxdepth 1 -newer "$ST/begun" -printf "crash report: %p\n" \
            2>/dev/null
        grep -E "ReferenceError|TypeError|Cannot|Unable|widget failed|\.qml:[0-9]+" ~/dock.log |
            grep -v "AccountsService/icons"; true')
    if [ -z "$log" ]; then pass "$1"; else fail "$1" "$log"; fi
}
# opened <name>: opens the dropdown, waits for it to draw, saves the shot as <name>; box: where it is (x y w h)
box=""
opened() {
    r 'Q action sysstats toggle > /dev/null'
    sleep 4
    shot "$1"
    box=$(img drop closed "$1")
    [ -n "${OUT:-}" ] && [ -n "$box" ] && img crop "$1" $box "$OUT/sysstats-$1.png"
}
closed() { r 'Q closeAll > /dev/null'; sleep 2; }
# readdrop <shot>: the dropdown's text
readdrop() { [ -n "$box" ] && img ocr "$1" $box; }
# wantin <case> <shot> <words...>: each word (a grep pattern, any case) is in the dropdown's text
wantin() {
    local c=$1 t miss=""
    t=$(readdrop "$2")
    shift 2
    for w in "$@"; do grep -qi -- "$w" <<< "$t" || miss="$miss $w"; done
    if [ -z "$miss" ]; then pass "$c"; else fail "$c" "no$miss in [$t]"; fi
}

# --- the tile at rest: where its RAM label is, and no warning colour on it
shot closed
read -r rx ry rl < <(img find closed RAM)
if [ -z "${rl:-}" ]; then
    fail "tile" "no RAM label on the bar"
    rx=0 ry=0 rl=0
fi
ramtint() {   # ramtint <shot> <#rrggbb>: pixels of that colour on the RAM line
    img tint "$1" "$rl" "$((ry - 8))" 90 18 "$2"
}
n=$(ramtint closed "#ffb74d"); m=$(ramtint closed "#ef5350")
if [ "$n" -lt 8 ] && [ "$m" -lt 8 ]; then pass "tile at rest"; else fail "tile at rest" "amber $n, red $m pixels"; fi

# --- opens: about 420 px wide, the RAM and Swap lines and the test app
opened open
if [ -z "$box" ]; then
    fail "opens" "nothing changed on the screen"
else
    read -r _ _ bw _ <<< "$box"
    lo=$(python3 -c "print(round(400 * $s))"); hi=$(python3 -c "print(round(470 * $s))")
    if [ "$bw" -ge "$lo" ] && [ "$bw" -le "$hi" ]; then pass "opens"; else fail "opens" "width $bw, not $lo..$hi"; fi
    [ -n "${OUT:-}" ] && img crop open $box "$OUT/sysstats.png"
fi
wantin "lists the test app" open RAM Swap free CPU sysstatstest Other

# --- lower and restore (the dropdown stays open, so the list is fresh)
r 'Q action sysstats "lower $U" > /dev/null'
got=$(r 'W 50 eval "[ \"\$(weight)\" = 10 ]"; weight')
lowered=$got
if [ "$got" = 10 ]; then pass "lower"; else fail "lower" "CPUWeight $got"; fi
sleep 4
shot lowered
wantin "lower shows Restore" lowered "R[ae]st[oe]r"
r 'Q action sysstats "lower $U" > /dev/null'
got=$(r 'W 50 eval "[ \"\$(weight)\" != 10 ]"; weight')
if [ "$lowered" != 10 ]; then fail "restore" "nothing to restore"
else case "$got" in 100|"[not set]"|"") pass "restore";; *) fail "restore" "CPUWeight $got";; esac; fi
sleep 3

closed

# --- warnings: amber with one notification, red with a second, nothing new after a restart
r 'mem 12 60'
got=$(r 'W 100 eval "notes | grep -q \"Memory low\""; sleep 4; notes')
if [ "$(grep -c 'Memory low' <<< "$got")" = 1 ] && grep -q '^-a|System Stats|Memory low|.* uses [0-9.]* GB|$' <<< "$got"; then
    pass "amber notifies once"
else
    fail "amber notifies once" "[$got]"
fi
sleep 1
shot amber
n=$(ramtint amber "#ffb74d")
if [ "$n" -ge 8 ]; then pass "amber"; else fail "amber" "$n amber pixels on the RAM line"; fi
r 'mem 8 85'
got=$(r 'W 100 eval "notes | grep -q \"Memory almost full\""; sleep 4; notes')
if [ "$(wc -l <<< "$got")" = 2 ] && grep -q '|Memory almost full|' <<< "$got"; then
    pass "red notifies"
else
    fail "red notifies" "[$got]"
fi
sleep 1
shot red
n=$(ramtint red "#ef5350")
if [ "$n" -ge 8 ]; then pass "red"; else fail "red" "$n red pixels on the RAM line"; fi
r 'stop; start' > /dev/null
r up || fail "restart" "the dock does not answer"
sleep 10
got=$(r 'notes')
if [ "$(wc -l <<< "$got")" = 2 ]; then pass "quiet after restart"; else fail "quiet after restart" "[$got]"; fi
shot red2
n=$(ramtint red2 "#ef5350")
if [ "$n" -ge 8 ]; then pass "red after restart"; else fail "red after restart" "$n red pixels on the RAM line"; fi

# --- no swap: the dropdown has no Swap line
r 'mem 50 none'
sleep 8
shot closed
n=$(ramtint closed "#ffb74d"); m=$(ramtint closed "#ef5350")
if [ "$n" -lt 8 ] && [ "$m" -lt 8 ]; then pass "back to normal"; else fail "back to normal" "amber $n, red $m pixels"; fi
opened noswap
t=$(readdrop noswap)
if grep -q RAM <<< "$t" && ! grep -qi swap <<< "$t"; then pass "no swap"; else fail "no swap" "[$t]"; fi
[ -n "${OUT:-}" ] && [ -n "$box" ] && img crop noswap $box "$OUT/sysstats-noswap.png"
closed

# --- the helper fails: one error row, the rest still there; the list comes back once it works again
r 'touch "$ST/fail-apps"'
opened failing
wantin "helper fails" failing "read apps" RAM free
r 'rm -f "$ST/fail-apps"'
sleep 5
shot recovered
box=$(img drop closed recovered)
t=$(readdrop recovered)
if grep -qi "read apps" <<< "$t" || ! grep -q Other <<< "$t"; then fail "list comes back" "[$t]"; else pass "list comes back"; fi
closed

# --- close needs two clicks on the button within 3 s; the rows hold still under the pointer meanwhile
opened closing
read -r tx ty _ < <(img findin closing $box sysstatstest)
read -r bx by bw _ <<< "$box"
if [ -z "${ty:-}" ]; then
    fail "close" "no test app row in the dropdown"
else
    read -r cx cy _ < <(img findin closing "$bx" "$((ty - 16))" "$bw" 32 Close)
    if [ -z "${cx:-}" ]; then
        fail "close" "no Close button on the test app row"
    else
        # Close disarms after 3 s: the two clicks, the shot and the check in between run in one go on the VM (about
        # 1.5 s apart); the shot is read after the second click
        running=$(r "hyprctl dispatch movecursor $cx $cy > /dev/null; sleep 0.3; sudo -n ydotool click 0xC0 > /dev/null
            sleep 1; grim \"\$ST/armed.png\"; systemctl --user is-active \"\$U\"; sudo -n ydotool click 0xC0 > /dev/null")
        r 'cat "$ST/armed.png"' > "$tmp/armed.png"
        read -r _ ay _ < <(img findin armed $box sysstatstest)
        t=$(img ocr armed "$bx" "$((ty - 16))" "$bw" 32)
        if [ "$running" = active ] && [ "${ay:-0}" = "$ty" ] && grep -q "Cl[oa]se?" <<< "$t"; then
            pass "one click arms Close, the app runs and the row stays"
        else
            fail "one click arms Close, the app runs and the row stays" "$running, row at ${ay:-none} (was $ty), [$t]"
        fi
        if r 'W 50 eval "! systemctl --user is-active --quiet \"\$U\""'; then pass "close"; else fail "close" "the scope still runs"; fi
    fi
fi
r "hyprctl dispatch movecursor $bx $((by - 40)) > /dev/null"
sleep 4
shot gone
box=$(img drop closed gone)
t=$(readdrop gone)
if grep -qi sysstatstest <<< "$t" || ! grep -q Other <<< "$t"; then fail "the row goes" "[$t]"; else pass "the row goes"; fi
closed

logcheck "log clean"
exit $failed
