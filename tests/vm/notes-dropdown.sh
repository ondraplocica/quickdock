#!/bin/bash
# Notes dropdown check on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/notes-dropdown.sh
# Stops the dock from ~/quickdock on the VM (closeAll first, then that one quickshell by PID), gives the VM's
# config/dock.json a bar with only the notes tile and no widgetConfig.notes (a copy under a new name,
# dock.json.notes-dropdown.XXXXXX, is put back when the script ends), empties the default notes folder
# (~/.local/share/quickdock/notes), the folders the later cases use and the pending folders, writes the old single notes
# file (~/.local/share/quickdock/notes.md) = "old text", starts the dock and drives it with
# `ipc call dock action notes ...`, `toggle notes`, wtype and ydotool. The dock builds a bar per screen: with one
# monitor the script adds a headless output (removed at the end, after the dock stopped), so there are always two
# notes tiles on one note store; the last case adds one more for a while, as plugging in a screen does. Prints
# "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the dock's log (~/dock.log on the VM). The last
# cases stop the dock with SIGTERM and start it again. Exits 1 if anything failed. Stops the dock at the end.
# The dock runs with a python3 stub first in PATH (~/.cache/quickdock-notes-dropdown on the VM, removed at the end): for
# notes.py, `rename` waits while the flag file hold-rename exists there, and `settle` fails while fail-settle exists and
# adds a line to settles each time; everything else goes straight to python3.
# Screenshots: the dot on the tile is found by comparing the bars (layer surfaces from `hyprctl layers`) before and
# after; the dropdown by comparing the screen with it closed and open; the list in it is read with tesseract. The
# title field is clicked with `hyprctl dispatch movecursor` and `sudo -n ydotool click`. Assumes monitors at scale 1.
# The Anytype cases use the VM's own Anytype (Anytype 0.57.7 from the AppImage in ~/anytype-app, signed in to a
# throwaway local-only account with a page Spike, its key saved as the credential "anytype"): they quit it once and start
# it again, add pages "Send me <n>" to it, and change nothing else there. The key stays in the VM and out of argv.
# Needs on the VM: wtype, ydotool (ydotoold running), curl, wl-paste; on the desktop: python3 with Pillow, tesseract.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default vm.sh here
#   OUT=<dir>       also save crops of the open dropdown and the window there (notes-dropdown.png,
#                   notes-dropdown-search.png, notes-anytype.png, notes-anytype-settings.png, notes-window.png)
set -uo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
failed=0
tmp=$(mktemp -d)

# On the VM: N notes folder, OLD the old single file, CFG the dock's config, M and RO the folders of the option cases,
# PD the pending folder, ST the stub's folder; Q = `quickshell ipc ... call dock`;
# W <tenths> <cmd...> waits until cmd succeeds; is <title> <text>: the note holds exactly the text (printf %b);
# show <title>: the note with line breaks as "\n"; waitfor <title> <text> [tenths]: "ok" once the note holds the text,
# else what it holds; pinned: widgetConfig.notes.pinned of dock.json as compact JSON; waitpin <json>: pinned once it is
# that (3 s at most); setfolder <folder>: widgetConfig.notes.folder ("" removes it), written in place as the dock
# would; dock: the PIDs of the dock from ~/quickdock, also of the one start() made after Quickshell's crash handler
# started it again (no -p in its command line, the stub first in its PATH); stop: that dock, the safe way; start:
# starts it (with the stub); up: waits until it answers.
# Anytype: atstate prints what notes.py at-status says; atquit quits Anytype (SIGTERM to its main process, the one
# without --type=); atstart starts it and puts its window back on workspace 1.
pre='N=$HOME/.local/share/quickdock/notes OLD=$HOME/.local/share/quickdock/notes.md CFG=$HOME/quickdock/config/dock.json
    M=$HOME/.local/share/quickdock/notes-moved RO=$HOME/.local/share/quickdock/notes-ro
    PD=${XDG_STATE_HOME:-$HOME/.local/state}/quickdock/notes-pending ST=$HOME/.cache/quickdock-notes-dropdown
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    is() { [ "$(cat "$N/$1.md" 2>/dev/null; echo .)" = "$(printf "%b." "$2")" ]; }
    show() { if [ -e "$N/$1.md" ]; then sed -z "s/\n/\\\\n/g" "$N/$1.md"; else echo "(no file)"; fi; }
    waitfor() { if W "${3:-30}" is "$1" "$2"; then echo ok; else show "$1"; fi; }
    pinned() { python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
print(json.dumps(((c.get(\"widgetConfig\") or {}).get(\"notes\") or {}).get(\"pinned\"), separators=(\",\", \":\")))" "$CFG"; }
    waitpin() { want=$1; W 30 eval "[ \"\$(pinned)\" = \"\$want\" ]"; pinned; }
    setfolder() { python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
w = c.setdefault(\"widgetConfig\", {}).setdefault(\"notes\", {})
if sys.argv[2]: w[\"folder\"] = sys.argv[2]
else: w.pop(\"folder\", None)
s = json.dumps(c, indent=2) + \"\\n\"
with open(sys.argv[1], \"r+\") as f:
    f.truncate(0)
    f.write(s)" "$CFG" "$1"; }
    dock() { for p in $(pgrep -x quickshell); do
            if tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" ||
                tr "\0" "\n" 2>/dev/null < /proc/$p/environ | grep -q -- "^PATH=$ST:"; then echo $p; fi
        done; true; }
    stop() { Q closeAll > /dev/null 2>&1; sleep 1.5; for p in $(dock); do kill $p; done; true; }
    start() { (cd ~; PATH="$ST:$PATH" setsid quickshell -p "$HOME/quickdock" > ~/dock.log 2>&1 < /dev/null &); }
    up() { W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""; }
    atstate() { python3 -I "$HOME/quickdock/widgets/notes/notes.py" at-status < /dev/null |
        python3 -c "import json, sys; print(json.load(sys.stdin).get(\"state\"))"; }
    atquit() { for p in $(pgrep -x anytype); do tr "\0" " " < /proc/$p/cmdline | grep -q -- "--type=" || kill $p; done; }
    atstart() {
        (cd ~; setsid "$HOME/anytype-app/squashfs-root/AppRun" --ozone-platform=wayland --disable-gpu > ~/anytype.log 2>&1 < /dev/null &)
        W 300 eval "hyprctl clients -j | grep -q anytype" &&
            hyprctl dispatch movetoworkspacesilent "1,class:^(anytype)\$" > /dev/null; }
    '
# rq <cmd> <args...>: runs one command on the VM after $pre, each argument quoted as it is
rq() { "$VM" run "$pre $(printf '%q ' "$@")"; }
r() { "$VM" run "$pre $1"; }
key() { rq wtype "$@" > /dev/null; }
ctrl() { key -M ctrl "$@" -m ctrl; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }
expect() {   # expect <case> <title> <text, "\n" for line breaks> [tenths]
    local out
    out=$(rq waitfor "$2" "$3" "${4:-30}")
    if [ "$out" = ok ]; then pass "$1"; else fail "$1" "expected [$3], got [$out]"; fi
}

# bak: the copy of dock.json to put back ("none": there was none); output, late: the headless outputs this script added
bak="" output="" late=""
cleanup() {
    r "stop
        chmod -R u+rwx \"\$N\" \"\$RO\" 2>/dev/null
        K=\$ST/home/.config/quickdock/credentials/anytype.json
        [ -e \"\$K\" ] && cp -p \"\$K\" \"\$HOME/.config/quickdock/credentials/anytype.json\"
        pgrep -x anytype > /dev/null || atstart
        rm -rf \"\$ST\"
        if [ '$bak' = none ]; then rm -f \"\$CFG\"; elif [ -n '$bak' ]; then mv -f '$bak' \"\$CFG\"; fi
        for o in $output $late; do hyprctl output remove \$o > /dev/null; done"
    rm -rf "$tmp"
}
trap cleanup EXIT

# --- set up: the dock stopped, two screens at least, a bar with only the notes tile, an empty notes folder and the
# old single file. The copy of dock.json gets a name of its own, so an earlier run's copy is never overwritten.
bak=$(r 'stop
    if [ -e "$CFG" ]; then b=$(mktemp "$CFG.notes-dropdown.XXXXXX") && cp -p "$CFG" "$b" && echo "$b"; else echo none; fi')
if [ -z "$bak" ]; then
    echo "FAIL set up: no copy of dock.json"
    exit 1
fi
if [ "$("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys; print(len(json.load(sys.stdin)))')" -lt 2 ]; then
    output=NOTES-TEST
    "$VM" run "hyprctl output create headless $output" > /dev/null
fi
r 'python3 - "$CFG" <<"EOF"
import json, os, sys
p = sys.argv[1]
src = p if os.path.exists(p) else os.path.join(os.path.dirname(p), "dock.default.json")
c = json.load(open(src))
c["widgets"] = ["@center", "notes"]
(c.get("widgetConfig") or {}).pop("notes", None)
json.dump(c, open(p + ".tmp", "w"), indent=2)
EOF
    mv -f "$CFG.tmp" "$CFG"
    chmod -R u+rwx "$N" "$RO" 2>/dev/null
    rm -rf "$N" "$M" "$RO" "$PD" "$XDG_RUNTIME_DIR/quickdock/notes-pending" "$ST"
    mkdir -p "$(dirname "$OLD")" && printf "old text" > "$OLD" && touch -d "2026-01-02 03:04:05" "$OLD"
    mkdir -p "$ST" && touch "$ST/begun" && sed -e "s|@ST@|$ST|g" -e "s|@PY@|$(command -v python3)|" > "$ST/python3" <<"STUB"
#!/bin/sh
if [ "${2##*/}" = notes.py ]; then
    case "$3" in
        rename) while [ -e "@ST@/hold-rename" ]; do sleep 0.1; done;;
        settle) echo >> "@ST@/settles"
            if [ -e "@ST@/fail-settle" ]; then read -r _; echo "{\"ok\": false, \"error\": \"io\"}"; exit 0; fi;;
    esac
fi
exec @PY@ "$@"
STUB
    chmod +x "$ST/python3"
    start'
if ! r up; then
    echo "FAIL start: the dock does not answer"
    "$VM" run 'tail -5 ~/dock.log'
    exit 1
fi
# the bars and their widgets render slowly on the VM
sleep 5

# --- screenshots
# layer surfaces of the dock (the bars) as x,y,w,h, and the screenshot's origin in layout coordinates
getlayers() {
    "$VM" run 'hyprctl layers -j' | python3 -c 'import json, sys
print(" ".join("%d,%d,%d,%d" % (l["x"], l["y"], l["w"], l["h"])
    for m in json.load(sys.stdin).values() for ls in m["levels"].values() for l in ls if l["namespace"] == "quickdock"))'
}
getorigin() {
    "$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)
f = min(m, key=lambda x: (x["x"], x["y"]))
print(min(x["x"] for x in m), min(x["y"] for x in m), f["x"] + 5, f["y"] + f["height"] - 5)'
}
layers=$(getlayers)
read -r ox oy px py < <(getorigin)
# the dropdown's scale (Dock.dropScale)
s=$(r 'python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
u = max(0.7, min(1.6, c.get(\"scale\") or 1))
print(max(0.7, min(1.8, c[\"dropdownScale\"] if \"dropdownScale\" in c else u)))" "$CFG"')
shot() { "$VM" shot "$tmp/$1.png"; }
# the pointer to the bottom-left corner of the first monitor, away from the bars and the dropdown
park() { r "hyprctl dispatch movecursor $px $py > /dev/null"; }
click() {   # click <x> <y>
    r "hyprctl dispatch movecursor $1 $2 > /dev/null; sleep 0.3; sudo -n ydotool click 0xC0 > /dev/null"
}
# img <mode> <args...>: bars A B -> "<changed pixels> <w> <h>" of the largest change inside one bar; drop A B ->
# "x y w h" (layout coordinates) of what changed outside the bars; crop A x y w h OUT; ocr A x y w h -> the text;
# ocr-r, ocr-g: the same, read from the red or green channel only (red text: ocr-r; light text on a red button:
# ocr-g); find A x y w h WORD -> "x y left" of the word (its middle and left edge)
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
if mode == "bars":
    A, B = load(a[0]), load(a[1])
    best = (0, 0, 0)
    for x, y, w, h in rects:
        d = ImageChops.difference(A.crop(box(x, y, w, h)), B.crop(box(x, y, w, h))).convert("L")
        d = d.point(lambda v: 255 if v > 30 else 0)
        bb = d.getbbox()
        if bb:
            n = sum(1 for v in d.getdata() if v)
            best = max(best, (n, bb[2] - bb[0], bb[3] - bb[1]))
    print(*best)
elif mode == "drop":
    A, B = load(a[0]), load(a[1])
    d = ImageChops.difference(A, B).convert("L").point(lambda v: 255 if v > 12 else 0)
    draw = ImageDraw.Draw(d)
    for x, y, w, h in rects:
        draw.rectangle([x - ox - 8, y - oy - 8, x - ox + w + 8, y - oy + h + 8], fill=0)
    bb = d.getbbox()
    if bb:
        print(bb[0] + ox, bb[1] + oy, bb[2] - bb[0], bb[3] - bb[1])
elif mode == "crop":
    load(a[0]).crop(box(*map(int, a[1:5]))).save(a[5])
else:
    # tesseract on the area, dark text on white, three times the size: the text is what is brighter (on a dark theme)
    # than the middle between the background and the brightest pixel, which keeps a highlighted row's title
    x0, y0 = int(a[1]), int(a[2])
    im = load(a[0]).crop(box(*map(int, a[1:5])))
    im = im.getchannel(mode[-1].upper()) if mode in ("ocr-r", "ocr-g") else ImageOps.grayscale(im)
    v = sorted(im.getdata())
    if v[len(v) // 2] > 128:
        im = ImageOps.invert(im)
        v = sorted(im.getdata())
    cut = (v[len(v) // 2] + v[-1]) // 2
    im = im.point(lambda x: 0 if x > cut else 255)
    im = im.resize((im.width * 3, im.height * 3), Image.LANCZOS)
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        im.save(f.name)
        if mode != "find":
            out = subprocess.run(["tesseract", f.name, "-", "--psm", "6"], capture_output=True, text=True).stdout
            print(" ".join(out.split()))
        else:
            # find: "x y left" of the word most like a[5] (any case; small text is often read a letter off)
            out = subprocess.run(["tesseract", f.name, "-", "--psm", "6", "tsv"], capture_output=True, text=True).stdout
            best = (0.6, None)
            for line in out.splitlines()[1:]:
                c = line.split("\t")
                if len(c) == 12 and c[11].strip():
                    r = difflib.SequenceMatcher(None, c[11].strip().lower(), a[5].lower()).ratio()
                    if r >= best[0]:
                        best = (r, tuple(map(int, c[6:10])))
            if best[1]:
                l, t, w, h = best[1]
                print(round(x0 + (l + w / 2) / 3), round(y0 + (t + h / 2) / 3), round(x0 + l / 3))
EOF
}
# at <x> <y> (dropdown pixels at scale 1) -> screen coordinates inside the dropdown at dx, dy
at() { python3 -c "import sys; s = float(sys.argv[5]); print(round(int(sys.argv[1]) + float(sys.argv[3]) * s), round(int(sys.argv[2]) + float(sys.argv[4]) * s))" "$dx" "$dy" "$1" "$2" "$s"; }
# the room above the dropdown's search field, where its view switch sits (Widget.qml: NotesPane's listTop)
lt=40
# scaled <n> -> round(n * dropScale)
scaled() { python3 -c "import sys; print(round(float(sys.argv[1]) * float(sys.argv[2])))" "$1" "$s"; }

# logcheck <case>: no crash report from Quickshell since the set up (~/.cache/quickshell/crashes), the plan's check of
# the dock's log, and nothing from widgets/notes but the one line per editor when
# org.kde.syntaxhighlighting is missing
logcheck() {
    local log
    log=$(r 'find ~/.cache/quickshell/crashes -mindepth 1 -maxdepth 1 -newer "$ST/begun" -printf "crash report: %p\n" \
            2>/dev/null
        grep -E "ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+" ~/dock.log |
        grep -v -e "widget failed" -e "AccountsService/icons"
        grep -a "widgets/notes/" ~/dock.log |
        grep -av "Highlight.qml\[2:1\]: module \"org.kde.syntaxhighlighting\" is not installed"')
    if [ -z "$log" ]; then pass "$1"; else echo "FAIL $1:"; echo "$log"; failed=1; fi
}

# --- import: the old file became Scratch, and is unchanged; the bars share one store, so it is imported once
bars=$(wc -w <<< "$layers")
if [ "$bars" -ge 2 ]; then pass "bars: $bars"; else fail "bars" "$bars, expected two at least"; fi
out=$(r 'W 50 test -e "$N/Scratch.md"; sleep 2; LC_ALL=C ls -A "$N" | tr "\n" "|"; show Scratch; echo "|$(cat "$OLD")|$(stat -c %Y "$OLD")"')
if [ "$out" = "Scratch.md|old text|old text|$(r 'date -d "2026-01-02 03:04:05" +%s')" ]; then pass "import"
else fail "import" "folder|Scratch|old file|mtime: [$out]"; fi

# --- new and type: the note is on disk 1.5 s after typing; the dot shows on the tile
park
sleep 2
shot bar0
r 'Q toggle notes' > /dev/null
sleep 2
r 'Q action notes "new Shopping"' > /dev/null
sleep 2
key -- "- [ ] eggs"
expect "new and type" Shopping '- [ ] eggs' 15
sleep 2
# closed again: the dot is the only change on the bars
r 'Q toggle notes' > /dev/null
park
sleep 3
shot bar1
read -r n bw bh < <(img bars bar0 bar1)
if [ "${n:-0}" -gt 0 ] && [ "$bw" -le 16 ] && [ "$bh" -le 16 ]; then pass "dot"
else fail "dot" "change on the bars: ${n:-0} pixels, ${bw:-0}x${bh:-0}"; fi

# --- several bars: each bar's tile opens its dropdown on the same note, so what is typed in each lands there
typed="" i=0
for rect in $layers; do
    i=$((i + 1))
    IFS=, read -r lx ly lw lh <<< "$rect"
    click $((lx + lw / 2)) $((ly + lh / 2))
    sleep 2
    key -- "$i"
    typed=$typed$i
    sleep 0.5
    r 'Q closeAll' > /dev/null
    sleep 1.5
done
park
expect "several bars: one note" Shopping "- [ ] eggs$typed"
out=$(rq show Scratch)
[ "$out" = "old text" ] || fail "several bars: one note" "Scratch holds [$out]"

# --- `toggle notes` reaches one bar's Widget (the one loaded last). With any bar's dropdown open it closes that one and
# opens none.
i=0
for rect in $layers; do
    i=$((i + 1))
    IFS=, read -r lx ly lw lh <<< "$rect"
    click $((lx + lw / 2)) $((ly + lh / 2))
    sleep 2
    park
    sleep 0.5
    shot "tg${i}a"
    r 'Q toggle notes' > /dev/null
    sleep 1.5
    shot "tg${i}b"
    read -r ax _ < <(img drop bar1 "tg${i}a")
    read -r bx by bw bh < <(img drop bar1 "tg${i}b")
    if [ -z "${ax:-}" ]; then fail "toggle closes the open dropdown, bar $i" "the tile's click opened nothing"
    elif [ -n "${bx:-}" ]; then fail "toggle closes the open dropdown, bar $i" "one is open at $bx,$by, ${bw}x$bh"
    else pass "toggle closes the open dropdown, bar $i"; fi
    r 'Q closeAll' > /dev/null
    sleep 1.5
done

# --- rename through the title field: click it, select all, type, Enter; keys typed right after Enter land in the
# renamed note
r 'Q toggle notes' > /dev/null
sleep 3
park
sleep 1
shot open1
read -r dx dy dw dh < <(img drop bar1 open1)
ew=$(scaled 640) eh=$(scaled 440)
geo=1
if [ -z "${dh:-}" ] || [ $((dw - ew)) -gt 6 ] || [ $((ew - dw)) -gt 6 ] || [ $((dh - eh)) -gt 6 ] || [ $((eh - dh)) -gt 6 ]; then
    fail "find the dropdown" "changed area ${dw:-0}x${dh:-0} at ${dx:-?},${dy:-?}, expected ${ew}x${eh}"
    geo=0
fi
if [ $geo = 1 ]; then
    read -r tx ty < <(at 260 28)
    click "$tx" "$ty"
    sleep 0.5
    ctrl a
    key -- "Shop/ping"
    r 'wtype -k Return; wtype " now"' > /dev/null
fi
out=$(r 'W 30 eval "[ -e \"\$N/Shop-ping.md\" ] && [ ! -e \"\$N/Shopping.md\" ]"; LC_ALL=C ls -A "$N" | tr "\n" "|"')
if [ "$out" = "Scratch.md|Shop-ping.md|" ]; then pass "rename"; else fail "rename" "folder: [$out]"; fi
expect "type right after rename" Shop-ping "- [ ] eggs$typed now"

# --- pin
r 'Q action notes "pin Scratch"' > /dev/null
out=$(rq waitpin '["Scratch"]')
if [ "$out" = '["Scratch"]' ]; then pass "pin"; else fail "pin" "pinned = $out"; fi

# --- search: before it the list holds both notes, after it only Shop-ping
sleep 2
park
sleep 1
shot list0
r 'Q action notes "search eggs"' > /dev/null
sleep 3
park
sleep 1
shot list1
if [ $geo = 1 ]; then
    lw=$(scaled 180) lh=$(scaled $((376 - lt)))
    read -r lx ly < <(at 12 $((52 + lt)))
    before=$(img ocr list0 "$lx" "$ly" "$lw" "$lh" | tr 'A-Z' 'a-z')
    after=$(img ocr list1 "$lx" "$ly" "$lw" "$lh" | tr 'A-Z' 'a-z')
    if [[ $before != *scratch* || $before != *shop* ]]; then fail "search" "the list before the search reads [$before]"
    elif [[ $after == *shop* && $after != *scratch* ]]; then pass "search"
    else fail "search" "the list reads [$after]"; fi
else
    fail "search" "no dropdown to read"
fi
if [ -n "${OUT:-}" ] && [ $geo = 1 ]; then
    mkdir -p "$OUT"
    img crop list0 "$dx" "$dy" "$dw" "$dh" "$OUT/notes-dropdown.png"
    img crop list1 "$dx" "$dy" "$dw" "$dh" "$OUT/notes-dropdown-search.png"
fi

# --- trash: the action skips the second click; the note goes to .trash and off the pins
r 'Q action notes "trash Scratch"' > /dev/null
out=$(r 'W 30 eval "[ ! -e \"\$N/Scratch.md\" ]"; LC_ALL=C ls -A "$N" | tr "\n" "|"; ls -A "$N/.trash" 2>/dev/null |
    grep -cE "^Scratch [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{6}\.md\$"; cat "$N/.trash/"Scratch* 2>/dev/null')
if [ "$out" = "$(printf '.trash|Shop-ping.md|1\nold text')" ]; then pass "trash"; else fail "trash" "[$out]"; fi
out=$(rq waitpin '[]')
if [ "$out" = '[]' ]; then pass "trash unpins"; else fail "trash unpins" "pinned = $out"; fi

# --- close within 700 ms: type, close at once. The note has the text sooner than the save 700 ms after the last key
# could give it, so only the close can have saved it.
out=$(r 'wtype -M ctrl -k End -m ctrl && wtype " milk"; s=$(date +%s%N); Q toggle notes
    want="- [ ] eggs'"$typed"' now milk"
    while ! is Shop-ping "$want" && [ $(( ($(date +%s%N) - s) / 1000000 )) -lt 550 ]; do sleep 0.02; done
    ms=$(( ($(date +%s%N) - s) / 1000000 ))
    if is Shop-ping "$want"; then echo "ok $ms"; else echo "$(show Shop-ping) after $ms ms"; fi')
read -r st ms <<< "$out"
if [ "$st" = ok ] && [ "$ms" -lt 650 ]; then pass "close within 700 ms ($ms ms)"; else fail "close within 700 ms" "[$out]"; fi

# --- + makes a note with its title selected; Enter names it and goes to the editor
r 'Q toggle notes' > /dev/null
sleep 3
park
sleep 1
shot head0
hw=$(scaled 424) hh=$(scaled 32)
read -r hx hy < <(at 204 12)
read -r _ pcy pleft < <(img find head0 "$hx" "$hy" "$hw" "$hh" pin)
if [ $geo = 0 ] || [ -z "${pleft:-}" ]; then
    fail "+ makes a note named in its title" "no Pin button found"
else
    # the + button: 30 px wide, 4 px left of the Pin pill, whose text has 10 px on each side
    click "$(python3 -c "import sys; print(round(int(sys.argv[1]) - 29 * float(sys.argv[2])))" "$pleft" "$s")" "$pcy"
    sleep 1.5
    key -- "Later"
    key -k Return
    sleep 1.5
    key -- "later"
    expect "+ makes a note named in its title" Later 'later'
    out=$(r 'ls "$N" | grep -c "^Untitled"')
    [ "$out" = 0 ] || fail "+ leaves no Untitled" "$out Untitled notes"
fi

# --- trash the open note: the newest note takes its place, with its cursor where it was, also when an older pinned
# note heads the list
r 'printf aged > "$N/Aged.md" && touch -d "2020-01-01" "$N/Aged.md"; Q action notes "pin Aged"' > /dev/null
rq waitpin '["Aged"]' > /dev/null
r 'Q action notes "open Shop-ping"' > /dev/null
sleep 1.5
r 'Q action notes "trash Shop-ping"' > /dev/null
sleep 3
key -- "!"
expect "trash the open note: the newest opens" Later 'later!'
out=$(rq show Aged)
[ "$out" = aged ] || fail "trash the open note: the newest opens" "Aged holds [$out]"

# --- Delete asks again; the second click (within 3 s) trashes the note
park
sleep 1
shot head1
read -r dcx dcy _ < <(img find head1 "$hx" "$hy" "$hw" "$hh" delete)
if [ $geo = 0 ] || [ -z "${dcy:-}" ]; then
    fail "Delete asks again" "no Delete button found"
else
    click "$dcx" "$dcy"
    sleep 0.5
    out=$(r '[ -e "$N/Later.md" ] && echo kept')
    click "$dcx" "$dcy"
    out=$out$(r 'W 30 eval "[ ! -e \"\$N/Later.md\" ]" && echo " trashed"; ls -A "$N/.trash" | grep -c "^Later "')
    if [ "$out" = "$(printf 'kept trashed\n1')" ]; then pass "Delete asks again"; else fail "Delete asks again" "[$out]"; fi
fi

# --- no notes left: the dropdown is on Scratch, which typing writes
r 'Q action notes "trash Aged"' > /dev/null
sleep 3
key -- "s"
expect "no notes left: typing makes Scratch" Scratch 's'

# --- a note deleted outside the dock gives way to another note before the dropdown takes keys, so the deleted file
# stays gone. First while the dropdown shows it (no list is read then), then while the dropdown is closed, with keys
# typed as soon as it opens.
r 'Q action notes "new Gone"' > /dev/null
sleep 1.5
key -- "g"
out=$(rq waitfor Gone g)
sleep 1
r 'rm "$N/Gone.md"' > /dev/null
sleep 2
key -- "q"
out="$out $(r 'sleep 2; echo "Gone.md=$(show Gone) Scratch=$(show Scratch)"')"
if [ "$out" = "ok Gone.md=(no file) Scratch=sq" ]; then pass "a note deleted outside gives way, open"
else fail "a note deleted outside gives way, open" "[$out]"; fi
r 'Q action notes "new Gone"' > /dev/null
sleep 1.5
key -- "h"
out=$(rq waitfor Gone h)
r 'Q toggle notes' > /dev/null
sleep 1.5
r 'rm "$N/Gone.md"' > /dev/null
sleep 2
r 'Q toggle notes; wtype w' > /dev/null
out="$out $(r 'sleep 2; echo "Gone.md=$(show Gone) Scratch=$(show Scratch)"')"
if [ "$out" = "ok Gone.md=(no file) Scratch=sqw" ]; then pass "a note deleted outside gives way, closed"
else fail "a note deleted outside gives way, closed" "[$out]"; fi

# --- a save that couldn't be written holds rename and trash back: neither moves the note, and the pane says Couldn't
# save. The note turns read-only right after a key (before its save), but the folder doesn't, so the file could be
# moved: only the store holds it. Once the note can be written, the save goes in by itself (5 s after the failure at
# first), and the error goes with it while the dropdown stays open.
n0=$(r 'ls -A "$N/.trash" | grep -c "^Scratch "')
r 'wtype x; chmod 444 "$N/Scratch.md"' > /dev/null
sleep 2.5
if [ $geo = 1 ]; then
    read -r tx ty < <(at 260 28)
    click "$tx" "$ty"
    sleep 0.5
    ctrl a
    key -- "Held"
    key -k Return
fi
r 'Q action notes "trash Scratch"' > /dev/null
sleep 1
park
sleep 0.5
shot held
read -r ex ey < <(at 208 44)
ew2=$(scaled 300) eh2=$(scaled 20)
err=$(img ocr held "$ex" "$ey" "$ew2" "$eh2" | tr 'A-Z' 'a-z')
out=$(r 'LC_ALL=C ls -A "$N" | tr "\n" "|"; ls -A "$N/.trash" | grep -c "^Scratch "')
if [ "$out" = ".trash|Scratch.md|$n0" ] && [[ $err == *save* ]]; then pass "rename and trash wait for a held save"
else fail "rename and trash wait for a held save" "folder|trashed: [$out], error line: [$err]"; fi
r 'chmod 644 "$N/Scratch.md"' > /dev/null
expect "the held save goes in" Scratch 'sqwx' 150
sleep 1
park
sleep 0.5
shot held2
err=$(img ocr held2 "$ex" "$ey" "$ew2" "$eh2" | tr 'A-Z' 'a-z')
if [[ $err == *save* ]]; then fail "the error goes once the save is in" "error line: [$err]"
else pass "the error goes once the save is in"; fi

# --- the folder option changed while the dock runs: the list and the dropdown move to the new folder
r 'setfolder "~/.local/share/quickdock/notes-moved"' > /dev/null
sleep 3
key -- "m"
out=$(r 'N=$M; waitfor Scratch m')
r 'Q action notes "new Moved"' > /dev/null
out="$out $(r 'W 30 test -e "$M/Moved.md"; LC_ALL=C ls -A "$M" | tr "\n" "|"; show Scratch')"
if [ "$out" = "ok Moved.md|Scratch.md|sqwx" ]; then pass "folder changed while running"
else fail "folder changed while running" "[$out]"; fi

# --- a rename whose settle fails: the note stays paused, so nothing of it is committed, and the pane says Couldn't save
# while settle runs again (1, 2, 4 ... s apart). The stub holds `rename` back until the keys typed meanwhile were
# flushed under the old title (by closing the dropdown). Once settle gets through, all the text lands in the renamed
# note, in order: no conflict copy, and the old file stays gone.
r 'Q action notes "new Paused"' > /dev/null
sleep 1.5
key -- "t0"
out=$(r 'N=$M; waitfor Paused t0')
r 'touch "$ST/hold-rename" "$ST/fail-settle"; : > "$ST/settles"' > /dev/null
if [ $geo = 1 ]; then
    read -r tx ty < <(at 260 28)
    click "$tx" "$ty"
    sleep 0.5
    ctrl a
    key -- "Renamed"
    r 'wtype -k Return; wtype " t1"' > /dev/null
fi
sleep 1
r 'Q toggle notes' > /dev/null
sleep 1.5
r 'Q toggle notes' > /dev/null
sleep 2
key -- " t2"
r 'rm "$ST/hold-rename"' > /dev/null
sleep 5
park
sleep 0.5
shot unsettled
err=$(img ocr unsettled "$ex" "$ey" "$ew2" "$eh2" | tr 'A-Z' 'a-z')
# runs: settle ran 3 times at least (at once, 1 s and 3 s later)
out="$out $(r 'N=$M; n=$(ls "$N" | grep -c " (conflict ")
    echo "Paused.md=$(show Paused) Renamed.md=$(show Renamed) conflicts=$n runs=$(grep -c "" "$ST/settles")"')"
runs=${out##*runs=}
out=${out% runs=*}
if [ "$out" = "ok Paused.md=(no file) Renamed.md=t0 conflicts=0" ] && [ "$runs" -ge 3 ] && [[ $err == *save* ]]; then
    pass "a failed settle keeps the note paused"
else
    fail "a failed settle keeps the note paused" "[$out] settle runs: $runs, error line: [$err]"
fi
r 'rm "$ST/fail-settle"' > /dev/null
out=$(r 'N=$M; W 300 is Renamed "t0 t1 t2"; n=$(ls "$N" | grep -c " (conflict ")
    echo "Paused.md=$(show Paused) Renamed.md=$(show Renamed) conflicts=$n"')
sleep 1
park
sleep 0.5
shot settled
err=$(img ocr settled "$ex" "$ey" "$ew2" "$eh2" | tr 'A-Z' 'a-z')
if [ "$out" = "Paused.md=(no file) Renamed.md=t0 t1 t2 conflicts=0" ] && [[ $err != *save* ]]; then
    pass "once settle gets through, the text lands in order"
else
    fail "once settle gets through, the text lands in order" "[$out], error line: [$err]"
fi
r 'Q action notes "open Moved"' > /dev/null
sleep 1.5

# --- Anytype, against the VM's own Anytype (a throwaway local-only account with a page Spike, its key in the VM's
# credential file). The key never leaves the VM and never reaches argv: atq reads it there into a shell variable
# (accounts.py get), and atc gives curl the headers through a file descriptor; the settings case types it with
# `wtype -` from stdin. The settings case moves the credential file aside first (to $ST/home, mode 0700), which the
# clean-up puts back. atq also defines atpage <name>: "<space> <id>" of the Anytype page with that name.
# setwin: "x y w h" of the settings window (sx sy sw sh: it has a fixed size, so the notes page's parts have fixed
# places in it); badge <shot>: the Anytype badge in it, read; crumb <shot>: the breadcrumb at the top of Anytype's
# window (on workspace 1, which the first monitor shows), the name of the page it shows; row <shot> <y>: the list's row
# at that y (dropdown pixels), read.
atq='k=$(python3 ~/quickdock/scripts/accounts.py get anytype 2>/dev/null)
    atc() { curl -s -m 10 -H @<(printf "Authorization: Bearer %s\nAnytype-Version: 2025-11-08\n" "$k") "$@"; }
    atpage() { atc -X POST -H "Content-Type: application/json" "http://127.0.0.1:31009/v1/search?limit=20" \
        -d "$(python3 -c "import json, sys; print(json.dumps({\"query\": sys.argv[1]}))" "$1")" |
        python3 -c "import json, sys
for o in json.load(sys.stdin).get(\"data\") or []:
    if o.get(\"name\") == sys.argv[1]:
        print(o[\"space_id\"], o[\"id\"])
        break" "$1"; }
    CRED=$HOME/.config/quickdock/credentials/anytype.json KEPT=$ST/home/.config/quickdock/credentials/anytype.json'
setwin() {
    "$VM" run 'hyprctl clients -j' | python3 -c 'import json, sys
for c in json.load(sys.stdin):
    if c["title"] == "quickdock settings":
        print(*c["at"], *c["size"])'
}
badge() {
    img ocr "$1" "$((${sx:-0} + 600))" "$((${sy:-0} + 210))" 300 38 | tr 'A-Z' 'a-z'
}
row() {
    local x y
    read -r x y < <(at 12 $(($2 + lt)))
    img ocr "$1" "$x" "$y" "$(scaled 180)" "$(scaled "$3")" | tr 'A-Z' 'a-z'
}
crumb() {
    local x y w
    read -r x y w _ < <("$VM" run 'hyprctl clients -j' | python3 -c 'import json, sys
for c in json.load(sys.stdin):
    if c["class"] == "anytype":
        print(*c["at"], *c["size"])')
    shot "$1"
    img ocr "$1" "$((${x:-0} + 700))" "$((${y:-0} + 30))" "$((${w:-1700} - 1000))" 60 | tr 'A-Z' 'a-z'
}
atok=1
if [ "$(r "$atq; atstate")" != ok ]; then
    fail "Anytype in the VM" "notes.py at-status doesn't say ok: start Anytype there, signed in, with the key saved"
    atok=0
fi
ws=$("$VM" run 'hyprctl activeworkspace -j' | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')

# --- settings key: the notes widget's settings say No key without the credential, Key rejected for a wrong key and
# Connected for the right one, which goes to the credential file (mode 0600); then the space for new pages is picked
r 'Q closeAll' > /dev/null
sleep 1.5
if [ $atok = 1 ]; then
    r "$atq"'; install -d -m 700 "$ST/home" && mkdir -p "$(dirname "$KEPT")" && cp -p "$CRED" "$KEPT" && rm "$CRED"' > /dev/null
    r 'Q config notes' > /dev/null
    sleep 4
    park
    sleep 0.5
    read -r sx sy sw sh < <(setwin)
    shot set0
    t0=$(badge set0)
    # the key field (a fixed place in the window). Keys go there only once the badge shows the card is there, and the
    # real key only once the wrong one got there.
    kx=$((${sx:-0} + 1000)) ky=$((${sy:-0} + 271))
    t1="" t2=""
    if [[ $t0 != *"no key"* ]]; then
        fail "settings key" "no Anytype card, or a badge other than No key: [$t0]"
        fail "settings: the space for new pages" "no Anytype card"
    else
        click "$kx" "$ky"
        sleep 0.5
        key -- "not-a-key"
        key -k Return
        sleep 3
        park
        sleep 0.5
        shot set1
        t1=$(badge set1)
        if [[ $t1 == *rejected* ]]; then
            click "$kx" "$ky"
            sleep 0.5
            r "$atq"'; k=$(HOME=$ST/home python3 ~/quickdock/scripts/accounts.py get anytype); printf %s "$k" | wtype -' > /dev/null
            key -k Return
            sleep 3
            park
            sleep 0.5
            shot set2
            t2=$(badge set2)
        fi
        same=$(r "$atq"'; python3 -c "import json, os, sys
a, b = (json.load(open(p)).get(\"token\") for p in sys.argv[1:])
print(\"same\" if a == b else \"differs\", oct(os.stat(sys.argv[1]).st_mode & 0o777))" "$CRED" "$KEPT"')
        if [[ $t0 == *"no key"* && $t1 == *rejected* && $t2 == *connected* ]] && [ "$same" = "same 0o600" ]; then
            pass "settings key"
        else
            fail "settings key" "badges: [$t0] [$t1] [$t2], credential: [$same]"
        fi
        read -r gx gy _ < <(img find set2 "$((sx + 590))" "$((sy + 300))" 720 80 Started)
        space=$(r "$atq"'; python3 -I ~/quickdock/widgets/notes/notes.py at-spaces < /dev/null |
            python3 -c "import json, sys; print(((json.load(sys.stdin).get(\"spaces\") or [{}])[0]).get(\"id\", \"\"))"')
        [ -n "${gy:-}" ] && click "$gx" "$gy"
        sleep 1.5
        if [ -n "${OUT:-}" ]; then
            mkdir -p "$OUT"
            park
            sleep 0.5
            shot set4
            img crop set4 "$((sx + 584))" "$((sy + 170))" 700 210 "$OUT/notes-anytype-settings.png"
        fi
        got=$(r 'python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
print(((c.get(\"widgetConfig\") or {}).get(\"notes\") or {}).get(\"anytypeSpace\"))" "$CFG"')
        if [ -n "$space" ] && [ "$got" = "$space" ]; then pass "settings: the space for new pages"
        else fail "settings: the space for new pages" "anytypeSpace = [$got], the first space [$space]"; fi
    fi
    # the key is back in any case
    r "$atq"'; [ -e "$KEPT" ] && cp -p "$KEPT" "$CRED"' > /dev/null
    r 'hyprctl dispatch closewindow "title:^quickdock settings\$" > /dev/null' > /dev/null
    sleep 1.5
fi

# --- search both: with a query the list ends in an ANYTYPE section with the matching pages, under the local notes
r 'Q action notes "new Spike notes"' > /dev/null
sleep 1
r 'Q toggle notes' > /dev/null
sleep 2
r 'Q action notes "search Spike"' > /dev/null
sleep 3
park
sleep 1
shot at1
# the rows: the local note (52 to 92), the section's header (94 to 120), the page (122 to 162)
t="$(row at1 52 40) | $(row at1 94 26) | $(row at1 122 40)"
# (tesseract reads the small header a letter off at times)
if [ $atok = 1 ] && [ $geo = 1 ] && [[ $t =~ ^spike.?\ notes\ \|\ a.ytype\ \|\ spike ]]; then pass "search both"
else fail "search both" "the rows read [$t]"; fi
if [ -n "${OUT:-}" ] && [ $geo = 1 ]; then
    mkdir -p "$OUT"
    img crop at1 "$dx" "$dy" "$dw" "$dh" "$OUT/notes-anytype.png"
fi

# --- read-only: the Anytype row shows the page's Markdown in the editor, read-only, with its name as the title and the
# buttons Open in Anytype and Copy all. Keys change nothing: not the page, not a note. Copy all copies the Markdown.
read -r hx hy hw hh < <(echo "$(at 204 12) $(scaled 424) $(scaled 32)")
if [ $atok = 1 ] && [[ $t =~ \|\ spike ]]; then
    read -r ax ay < <(at 100 $((142 + lt)))
    click "$ax" "$ay"
    sleep 2
    park
    sleep 0.5
    shot at2
    head=$(img ocr at2 "$hx" "$hy" "$hw" "$hh" | tr 'A-Z' 'a-z')
    key -- "zzz"
    r 'wtype -k Return' > /dev/null
    sleep 2
    out=$(r "$atq"'; read -r sp id < <(atpage Spike)
        atc "http://127.0.0.1:31009/v1/spaces/$sp/objects/$id" | python3 -c "import json, sys
print(json.dumps(json.load(sys.stdin)[\"object\"][\"markdown\"].replace(\"   \\n\", \"\\n\")))"
        echo "notes with zzz: $(grep -l zzz "$M"/*.md 2>/dev/null | wc -l), Spike notes: [$(N=$M show "Spike notes")]"')
    # (what the editor shows: Copy all below copies it)
    if [[ $head =~ ^spike\ open\ .n\ anytype\ copy\ all ]] &&
        [ "$out" = "$(printf '"# Spike\\n- [ ] a\\n"\nnotes with zzz: 0, Spike notes: []')" ]; then
        pass "read-only"
    else
        fail "read-only" "header [$head], page and notes: [$out]"
    fi
    read -r cx cy _ < <(img find at2 "$hx" "$hy" "$hw" "$hh" all)
    [ -n "${cy:-}" ] && click "$cx" "$cy"
    sleep 1
    out=$(r 'wl-paste -n 2>&1')
    if [ "$out" = "$(printf '# Spike\n- [ ] a')" ]; then pass "Copy all"; else fail "Copy all" "the clipboard holds [$out]"; fi
    # Open in Anytype: Anytype goes from another page (Playground Page, opened with gio first) to Spike
    r "$atq"'; read -r sp id < <(atpage "Playground Page")
        gio open "anytype://object?objectId=$id&spaceId=$sp" > /dev/null 2>&1' > /dev/null
    sleep 3
    r 'Q closeAll' > /dev/null
    sleep 1.5
    c0=$(crumb at5)
    r "hyprctl dispatch workspace $ws > /dev/null; Q toggle notes" > /dev/null
    sleep 2
    park
    sleep 0.5
    shot at6
    read -r ox2 oy2 _ < <(img find at6 "$hx" "$hy" "$hw" "$hh" Open)
    [ -n "${oy2:-}" ] && click "$ox2" "$oy2"
    sleep 3
    r 'Q closeAll' > /dev/null
    sleep 1.5
    c1=$(crumb at7)
    if [[ $c0 == *playground* && $c1 == *spike* && $c1 != *playground* ]]; then pass "Open in Anytype"
    else fail "Open in Anytype" "Anytype showed [$c0], then [$c1]"; fi
    r "hyprctl dispatch workspace $ws > /dev/null" > /dev/null
    sleep 1
else
    fail "read-only" "no ANYTYPE section to pick from"
fi

# --- picking the note the dropdown is on goes back to editing it
r 'Q closeAll' > /dev/null
sleep 1.5
r 'Q toggle notes' > /dev/null
sleep 2
if [ $geo = 1 ]; then
    read -r nx ny < <(at 100 $((72 + lt)))
    click "$nx" "$ny"
    sleep 1
    key -- "ok"
fi
out=$(r 'N=$M; waitfor "Spike notes" ok')
if [ "$out" = ok ]; then pass "back to the note"; else fail "back to the note" "Spike notes holds [$out]"; fi

# --- send: a note's Send to Anytype makes a page of it, with the note's title as the page's name and without the
# first line that repeats it; the note stays. A new page takes up to 8 s to show in Anytype's search.
nm="Send me $RANDOM"
r "Q action notes \"new $nm\"" > /dev/null
sleep 1.5
key -- "# $nm"
key -k Return
key -- "- [ ] sent"
out=$(r 'N=$M; waitfor "'"$nm"'" "# '"$nm"'\n- [ ] sent"')
park
sleep 0.5
shot at3
read -r sx2 sy2 _ < <(img find at3 "$hx" "$hy" "$hw" "$hh" Anytype)
if [ $atok = 1 ] && [ -n "${sy2:-}" ] && [ "$out" = ok ]; then
    click "$sx2" "$sy2"
    out=$(r "$atq"'; for i in $(seq 40); do read -r sp id < <(atpage "'"$nm"'"); [ -n "$id" ] && break; sleep 0.5; done
        [ -n "$id" ] && atc "http://127.0.0.1:31009/v1/spaces/$sp/objects/$id" | python3 -c "import json, sys
print(json.dumps(json.load(sys.stdin)[\"object\"][\"markdown\"].replace(\"   \\n\", \"\\n\")))"
        N=$M; is "'"$nm"'" "# '"$nm"'\n- [ ] sent" && echo "note kept"')
    if [ "$out" = "$(printf '"- [ ] sent\\n"\nnote kept')" ]; then pass "send"; else fail "send" "[$out]"; fi
else
    fail "send" "no Send to Anytype button, or the note isn't on disk: [$out]"
fi

# --- send while Anytype is stopped: Anytype quits with the dropdown open on the note (so nothing asked Anytype since);
# Send to Anytype shows the error in the button for 4 s, then goes, as Anytype isn't there to send to.
# --- not running: a search lists the local matches and one error row; the settings say Not running. Anytype then
# starts again.
if [ $atok = 1 ]; then
    out=$(r "$atq"'; atquit; W 150 eval "[ \"\$(atstate)\" = not-running ]"; atstate')
    h0="" h1="" h2=""
    if [ -n "${sy2:-}" ]; then
        park
        sleep 0.5
        shot at8
        h0=$(img ocr at8 "$hx" "$hy" "$hw" "$hh" | tr 'A-Z' 'a-z')
        click "$sx2" "$sy2"
        sleep 1.5
        park
        sleep 0.3
        shot at9
        h1=$(img ocr-g at9 "$hx" "$hy" "$hw" "$hh" | tr 'A-Z' 'a-z')
        sleep 4
        shot at10
        h2=$(img ocr at10 "$hx" "$hy" "$hw" "$hh" | tr 'A-Z' 'a-z')
    fi
    # (after the click: the button names Anytype, but isn't Send to Anytype; tesseract reads words a letter off at
    # times, Anytype as "anytypa" too)
    if [ "$out" = not-running ] && [[ $h0 == *"send to anyty"* && $h1 == *anyty* && $h1 != *"send to"* &&
        $h2 == *"send me"* && $h2 != *anyty* ]]; then
        pass "send while Anytype is stopped"
    else
        fail "send while Anytype is stopped" "state [$out], the header [${h0:-}], after the click [$h1], 5 s on [$h2]"
    fi
    r 'Q action notes "search x"' > /dev/null
    sleep 0.5
    r 'Q action notes "search Spike"' > /dev/null
    sleep 3
    park
    sleep 0.5
    shot at4
    t="$(row at4 52 40) | $(row at4 94 26) | $(row at4 122 40)"
    r 'Q closeAll' > /dev/null
    sleep 1.5
    r 'Q config notes' > /dev/null
    sleep 4
    park
    sleep 0.5
    read -r sx sy sw sh < <(setwin)
    shot set3
    t3=$(badge set3)
    r 'hyprctl dispatch closewindow "title:^quickdock settings\$" > /dev/null' > /dev/null
    if [ "$out" = not-running ] && [[ $t =~ ^spike.?\ notes\ \|\ a.ytype\ \|\ anytype\ isn.?t\ running$ ]] &&
        [[ $t3 == *"not running"* ]]; then
        pass "not running"
    else
        fail "not running" "state [$out], the rows [$t], the badge [$t3]"
    fi
    out=$(r "$atq"'; atstart; W 900 eval "[ \"\$(atstate)\" = ok ]"; atstate')
    [ "$out" = ok ] || fail "Anytype starts again" "at-status: [$out]"
    r "hyprctl dispatch workspace $ws > /dev/null" > /dev/null
    sleep 1
fi

# --- space not found: a space for new pages that Anytype doesn't have (deleted, or another account's) hides Send to
# Anytype, and the settings say Space not found
if [ $atok = 1 ]; then
    r 'python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
c.setdefault(\"widgetConfig\", {}).setdefault(\"notes\", {})[\"anytypeSpace\"] = \"bafyreinotaspace.0000\"
s = json.dumps(c, indent=2) + \"\\n\"
with open(sys.argv[1], \"r+\") as f:
    f.truncate(0)
    f.write(s)" "$CFG"' > /dev/null
    sleep 2
    r 'Q closeAll' > /dev/null
    sleep 1.5
    r 'Q toggle notes' > /dev/null
    sleep 1
    r "Q action notes \"open $nm\"" > /dev/null
    sleep 3
    park
    sleep 0.5
    shot at11
    head=$(img ocr at11 "$hx" "$hy" "$hw" "$hh" | tr 'A-Z' 'a-z')
    r 'Q closeAll' > /dev/null
    sleep 1.5
    r 'Q config notes' > /dev/null
    sleep 4
    park
    sleep 0.5
    read -r sx sy sw sh < <(setwin)
    shot set5
    t5="$(badge set5) | $(img ocr-r set5 "$((sx + 584))" "$((sy + 170))" 700 210 | tr 'A-Z' 'a-z')"
    r 'hyprctl dispatch closewindow "title:^quickdock settings\$" > /dev/null' > /dev/null
    sleep 1.5
    if [[ $head == *"send me"* && $head != *anyty* && $t5 == *connected*"|"*"space not found"* ]]; then
        pass "space not found"
    else
        fail "space not found" "the header [$head], the settings [$t5]"
    fi
fi
# as before: no search, no space for new pages, none of these notes, the dropdown open on Moved
r 'Q action notes search' > /dev/null
r 'python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
((c.get(\"widgetConfig\") or {}).get(\"notes\") or {}).pop(\"anytypeSpace\", None)
s = json.dumps(c, indent=2) + \"\\n\"
with open(sys.argv[1], \"r+\") as f:
    f.truncate(0)
    f.write(s)" "$CFG"' > /dev/null
r "Q action notes \"trash Spike notes\"; Q action notes \"trash $nm\"" > /dev/null
sleep 2
r 'Q closeAll' > /dev/null
sleep 1.5
r 'Q toggle notes' > /dev/null
sleep 2
r 'Q action notes "open Moved"' > /dev/null
sleep 1.5

# --- the pop-out window: the notes instance has one, on a buffer of its own, and each note is in one view at a time.
# The pop-out moves the dropdown's note to the window and closes the dropdown, here right after typing (well within
# the 700 ms after the last key): the text is in the note, with no conflict copy. To see that the dropdown closed, the
# screen with the window open is compared with the screen after closeAll: only the editor's blinking cursor may differ.
# win: "x y w h" of the window (layout coordinates), nothing while there is none; winplace: "floating dx dy", floating
# 1 or 0 and how far the window's middle is from its monitor's
win() {
    "$VM" run 'hyprctl clients -j' | python3 -c 'import json, sys
for c in json.load(sys.stdin):
    if c["title"] == "quickdock notes":
        print(*c["at"], *c["size"])'
}
winplace() {
    "$VM" run 'hyprctl clients -j; echo ---; hyprctl monitors -j' | python3 -c 'import json, sys
c, m = sys.stdin.read().split("---\n", 1)
for w in json.loads(c):
    if w["title"] == "quickdock notes":
        o = next(x for x in json.loads(m) if x["id"] == w["monitor"])
        dx = w["at"][0] + w["size"][0] / 2 - (o["x"] + o["width"] / o["scale"] / 2)
        dy = w["at"][1] + w["size"][1] / 2 - (o["y"] + o["height"] / o["scale"] / 2)
        print(int(w["floating"]), round(abs(dx)), round(abs(dy)))'
}
# conflicts: how many conflict copies the moved folder holds
conflicts='n=$(ls "$M" | grep -c " (conflict "); echo "conflicts=$n"'
r 'Q action notes "new Long"' > /dev/null
sleep 1.5
r 'wtype long; Q action notes popout' > /dev/null
out=$(r 'N=$M; echo "$(waitfor Long long) $('"$conflicts"')"')
sleep 3
park
sleep 0.5
read -r wx wy ww wh < <(win)
read -r fl fdx fdy < <(winplace)
shot pop0
r 'Q closeAll' > /dev/null
sleep 1.5
shot pop1
read -r _ _ cw ch < <(img drop pop0 pop1)
if [ -n "${wh:-}" ] && [ "${cw:-0}" -lt 40 ] && [ "${ch:-0}" -lt 40 ]; then pass "pop-out"
else fail "pop-out" "window: [${wh:+$wx $wy $ww $wh}], change after closeAll: ${cw:-0}x${ch:-0}"; fi
if [ "$out" = "ok conflicts=0" ]; then pass "pop-out right after typing"
else fail "pop-out right after typing" "Long: [$out]"; fi
if [ -n "${OUT:-}" ] && [ -n "${wh:-}" ]; then
    mkdir -p "$OUT"
    img crop pop1 "$wx" "$wy" "$ww" "$wh" "$OUT/notes-window.png"
fi
# floating, 900x640 (give or take a pixel), centred on its monitor (the bars' space may shift it a little)
if [ "${fl:-0}" = 1 ] && [ $(( ${ww:-0} - 900 )) -ge -2 ] && [ $(( ${ww:-0} - 900 )) -le 2 ] &&
    [ $(( ${wh:-0} - 640 )) -ge -2 ] && [ $(( ${wh:-0} - 640 )) -le 2 ] && [ "${fdx:-999}" -le 80 ] &&
    [ "${fdy:-999}" -le 80 ]; then
    pass "the window floats at 900x640, centred"
else
    fail "the window floats at 900x640, centred" "floating: [${fl:-}], size: ${ww:-?}x${wh:-?}, off centre by ${fdx:-?},${fdy:-?}"
fi
# and it can be resized: larger, then smaller than it opened
r 'hyprctl dispatch resizewindowpixel "exact 1000 700,title:^quickdock notes\$" > /dev/null' > /dev/null
sleep 1
read -r _ _ rw1 rh1 < <(win)
r 'hyprctl dispatch resizewindowpixel "exact 700 500,title:^quickdock notes\$" > /dev/null' > /dev/null
sleep 1
read -r _ _ rw2 rh2 < <(win)
r 'hyprctl dispatch resizewindowpixel "exact 900 640,title:^quickdock notes\$" > /dev/null; hyprctl dispatch centerwindow > /dev/null' > /dev/null
sleep 1
if [ "${rw1:-}x${rh1:-}" = 1000x700 ] && [ "${rw2:-}x${rh2:-}" = 700x500 ]; then pass "the window resizes"
else fail "the window resizes" "to 1000x700: ${rw1:-?}x${rh1:-?}, to 700x500: ${rw2:-?}x${rh2:-?}"; fi

# --- the key opens the dropdown beside the window, on another note: what is typed lands there
r 'Q toggle notes' > /dev/null
sleep 2
key -- "quick"
out=$(r 'N=$M; W 30 eval "grep -lq quick \"\$N\"/*.md"
    echo "Long.md=$(show Long) in=$(grep -l quick "$N"/*.md | xargs -r -n1 basename | tr "\n" " ")"')
dropnote=${out##*in=}
dropnote=${dropnote% }
dropnote=${dropnote%.md}
if [[ $out == "Long.md=long in="* ]] && [ -n "$dropnote" ] && [ "$dropnote" != Long ] && [[ $dropnote != *" "* ]]; then
    pass "the dropdown beside the window"
else
    fail "the dropdown beside the window" "[$out]"
fi
r 'Q toggle notes' > /dev/null
sleep 1.5

# --- the dropdown asked for the window's note brings the window forward instead (from another workspace) and keeps
# its own note
ws=$("$VM" run 'hyprctl activeworkspace -j' | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')
r 'hyprctl dispatch workspace 9 > /dev/null' > /dev/null
sleep 1
r 'Q action notes "open Long"' > /dev/null
sleep 1.5
act=$("$VM" run 'hyprctl activewindow -j' |
    python3 -c 'import json, sys; print((json.load(sys.stdin) or {}).get("title", ""))')
r "hyprctl dispatch workspace $ws > /dev/null" > /dev/null
r 'Q toggle notes' > /dev/null
sleep 2
park
sleep 0.5
shot same
t=""
if [ $geo = 1 ]; then
    read -r qx qy < <(at 204 12)
    t=$(img ocr same "$qx" "$qy" "$(scaled 200)" "$(scaled 32)" | tr 'A-Z' 'a-z')
fi
r 'Q toggle notes' > /dev/null
sleep 1.5
lower=$(tr 'A-Z' 'a-z' <<< "$dropnote")
if [ "$act" = "quickdock notes" ] && [[ $t == *"$lower"* ]] && [[ $t != *long* ]]; then
    pass "the window's note brings the window forward"
else
    fail "the window's note brings the window forward" "active window: [$act], the dropdown's title reads [$t]"
fi

# --- a rename (from the window's title field) and a trash (the action: the way the dropdown's Delete takes, through
# the store) of the window's note: the window follows. After the rename, keys land in the renamed note; after the
# trash, in the newest note the dropdown isn't on.
read -r wx wy ww wh < <(win)
if [ -n "${wh:-}" ]; then
    click $((wx + 260)) $((wy + 28))
    sleep 0.5
    ctrl a
    key -- "Longer"
    r 'wtype -k Return; wtype " w"' > /dev/null
fi
out=$(r 'N=$M; W 30 is Longer "long w"; echo "Long.md=$(show Long) Longer.md=$(show Longer)"')
if [ "$out" = "Long.md=(no file) Longer.md=long w" ]; then pass "a rename moves the window along"
else fail "a rename moves the window along" "[$out]"; fi
r 'Q action notes "trash Longer"' > /dev/null
sleep 3
key -- "wintrash"
out=$(r 'N=$M; W 30 eval "grep -lq wintrash \"\$N\"/*.md"; n=$(ls -A "$N/.trash" | grep -c "^Longer ")
    echo "trashed=$n Longer.md=$(show Longer) in=$(grep -l wintrash "$N"/*.md | xargs -r -n1 basename | tr "\n" " ")"')
winnote=${out##*in=}
winnote=${winnote% }
winnote=${winnote%.md}
read -r _ _ _ wh2 < <(win)
if [[ $out == "trashed=1 Longer.md=(no file) in="* ]] && [ -n "$winnote" ] && [ "$winnote" != "$dropnote" ] &&
    [ "$winnote" != Longer ] && [[ $winnote != *" "* ]] && [ -n "${wh2:-}" ]; then
    pass "a trash moves the window to another note"
else
    fail "a trash moves the window to another note" "[$out], the dropdown's note: $dropnote, window: [${wh2:-none}]"
fi

# --- type in the window and close it at once: the note has the text sooner than the save 700 ms after the last key
# could give it
out=$(r 'wtype " end"; s=$(date +%s%N); hyprctl dispatch closewindow "title:^quickdock notes\$" > /dev/null
    t() { grep -qs "wintrash end" "$M/'"$winnote"'.md"; }
    while ! t && [ $(( ($(date +%s%N) - s) / 1000000 )) -lt 550 ]; do sleep 0.02; done
    ms=$(( ($(date +%s%N) - s) / 1000000 ))
    if t; then echo "ok $ms"; else echo "not there after $ms ms"; fi')
read -r st ms <<< "$out"
sleep 1
read -r _ _ _ wh3 < <(win)
if [ "$st" = ok ] && [ "$ms" -lt 650 ] && [ -z "${wh3:-}" ]; then pass "window close saves ($ms ms)"
else fail "window close saves" "[$out], window: [${wh3:-none}]"; fi

# --- the window asked for the dropdown's note takes it, and the dropdown moves to the newest note the window isn't
# on. A pop-out opens the window again (on the dropdown's note), and the dropdown gets a new note, Lefty; the window
# then picks Lefty from its list, which the search narrows to it.
r 'Q action notes popout' > /dev/null
sleep 3
r 'Q action notes "new Lefty"' > /dev/null
sleep 1.5
r 'Q action notes "search Lefty"' > /dev/null
sleep 1.5
read -r wx wy ww wh < <(win)
r 'Q toggle notes' > /dev/null
sleep 2
# typed in the dropdown, then at once the dropdown closes and the window picks Lefty: well within 700 ms
if [ -n "${wh:-}" ]; then
    r "wtype lefty; Q toggle notes; hyprctl dispatch movecursor $((wx + 100)) $((wy + 72)) > /dev/null; sleep 0.2
        sudo -n ydotool click 0xC0 > /dev/null" > /dev/null
    sleep 1
fi
r 'Q action notes "search "' > /dev/null
sleep 0.5
key -- " moved"
r 'Q toggle notes' > /dev/null
sleep 2
key -- "righty"
out=$(r 'N=$M; W 30 eval "grep -lq righty \"\$N\"/*.md"; W 30 is Lefty "lefty moved"
    echo "Lefty.md=$(show Lefty) $('"$conflicts"') in=$(grep -l righty "$N"/*.md | xargs -r -n1 basename | tr "\n" " ")"')
r 'Q toggle notes' > /dev/null
sleep 1.5
rightnote=${out##*in=}
rightnote=${rightnote% }
rightnote=${rightnote%.md}
if [[ $out == "Lefty.md=lefty moved conflicts=0 in="* ]] && [ -n "$rightnote" ] && [ "$rightnote" != Lefty ] &&
    [[ $rightnote != *" "* ]]; then
    pass "the dropdown's note goes to the window"
else
    fail "the dropdown's note goes to the window" "[$out]"
fi

# --- a rename never takes the title of the other view's note, also one never written: the dropdown is on Fresh,
# which isn't on disk yet, and the window's note is renamed to Fresh. It becomes Fresh 2; the dropdown keeps Fresh.
r 'Q action notes "open Fresh"' > /dev/null
sleep 1.5
read -r wx wy ww wh < <(win)
if [ -n "${wh:-}" ]; then
    click $((wx + 260)) $((wy + 28))
    sleep 0.5
    ctrl a
    key -- "Fresh"
    r 'wtype -k Return; wtype " w"' > /dev/null
fi
sleep 1.5
r 'Q toggle notes' > /dev/null
sleep 2
key -- "fresh"
r 'Q toggle notes' > /dev/null
out=$(r 'N=$M; W 30 test -e "$N/Fresh.md"; sleep 1
    echo "Lefty.md=$(show Lefty) Fresh.md=$(show Fresh) Fresh 2.md=$(show "Fresh 2") $('"$conflicts"')"')
sleep 1
if [ "$out" = "Lefty.md=(no file) Fresh.md=fresh Fresh 2.md=lefty moved w conflicts=0" ]; then
    pass "a rename doesn't take the other view's title"
else
    fail "a rename doesn't take the other view's title" "[$out]"
fi

# --- a window request that waits for a rename goes when the window closes. The window's note is renamed while settle
# fails (the note stays paused), the window picks the dropdown's note, Fresh (that waits), and the window closes. Once
# settle gets through, the dropdown still has Fresh: what is typed there lands in it.
r 'touch "$ST/fail-settle"; : > "$ST/settles"' > /dev/null
read -r wx wy ww wh < <(win)
if [ -n "${wh:-}" ]; then
    click $((wx + 260)) $((wy + 28))
    sleep 0.5
    ctrl a
    key -- "Held"
    key -k Return
    sleep 2
    r 'Q action notes "search Fresh"' > /dev/null
    sleep 1.5
    click $((wx + 100)) $((wy + 72))
    sleep 0.5
    r 'Q action notes "search "' > /dev/null
fi
r 'hyprctl dispatch closewindow "title:^quickdock notes\$" > /dev/null' > /dev/null
sleep 1
runs=$(r 'grep -c "" "$ST/settles"')
r 'rm "$ST/fail-settle"' > /dev/null
r 'W 300 eval "[ \$(grep -c \"\" \"\$ST/settles\") -gt '"${runs:-0}"' ]"' > /dev/null
sleep 2
r 'Q toggle notes' > /dev/null
sleep 2
key -- " stays"
r 'Q toggle notes' > /dev/null
out=$(r 'N=$M; W 30 is Fresh "fresh stays"; W 30 is Held "lefty moved w"
    echo "Fresh.md=$(show Fresh) Held.md=$(show Held) Fresh 2.md=$(show "Fresh 2") $('"$conflicts"')"')
read -r _ _ _ wh4 < <(win)
sleep 1
if [ "$out" = "Fresh.md=fresh stays Held.md=lefty moved w Fresh 2.md=(no file) conflicts=0" ] && [ -z "${wh4:-}" ] &&
    [ "${runs:-0}" -ge 1 ]; then
    pass "a window's waiting request goes with the window"
else
    fail "a window's waiting request goes with the window" "[$out], settle runs before: ${runs:-0}, window: [${wh4:-none}]"
fi

# --- a bar rebuild while the window is open, right after typing: the widget list gets a clock beside notes, then
# loses it again. The text is on disk, the log stays clean, and the window outlives the rebuild (the core is destroyed
# only a second after its last Widget, unless a new one takes it) and still takes keys.
r 'Q action notes popout' > /dev/null
sleep 3
r 'cp "$CFG" "$ST/dock.json"' > /dev/null
r 'wtype " rebuilt"; python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
w = c[\"widgets\"]
w.insert(w.index(\"notes\") + 1, \"clock\")
s = json.dumps(c, indent=2) + \"\\n\"
with open(sys.argv[1], \"r+\") as f:
    f.truncate(0)
    f.write(s)" "$CFG"' > /dev/null
out=$(r 'N=$M; W 50 is Fresh "fresh stays rebuilt"; echo "Fresh.md=$(show Fresh) $('"$conflicts"')"')
sleep 3
read -r _ _ _ wh5 < <(win)
want="fresh stays rebuilt"
how=closed
if [ -n "${wh5:-}" ]; then
    r 'wtype " after"' > /dev/null
    want="fresh stays rebuilt after"
    how=kept
fi
after=$(r 'N=$M; W 30 is Fresh "'"$want"'"; show Fresh')
r 'cat "$ST/dock.json" > "$CFG"; rm "$ST/dock.json"' > /dev/null
sleep 5
if [ "$out" = "Fresh.md=fresh stays rebuilt conflicts=0" ] && [ "$after" = "$want" ] && [ "$how" = kept ]; then
    pass "a bar rebuild with the window open saves (window $how)"
else
    fail "a bar rebuild with the window open saves" "[$out], then [$after], window: [${wh5:-none}]"
fi

logcheck "log clean"

# --- type in the window, closeAll, then SIGTERM at once: closeAll's flush of the window's buffer (no dropdown closes
# to save it) puts the text on disk, in the note or as a pending save the next start writes. The pop-out opens the
# window on the dropdown's note, whichever it is after the rebuild.
r 'Q action notes popout' > /dev/null
sleep 3
out=$(r 'wtype " winkept"; Q closeAll; for p in $(dock); do kill -TERM $p; done; sleep 1
    if grep -qs winkept "$M"/*.md; then echo note; elif grep -qs winkept "$PD"/*.json; then echo pending
    else echo none; fi')
case $out in
    note|pending) pass "window closeAll, then SIGTERM: on disk ($out)";;
    *) fail "window closeAll, then SIGTERM: on disk" "[$out]";;
esac
r 'W 30 eval "[ -z \"\$(dock)\" ]"; start' > /dev/null
if ! r up; then
    fail "start after the window's SIGTERM" "the dock does not answer"
else
    sleep 5
    out=$(r 'W 30 eval "grep -qs winkept \"\$M\"/*.md" && echo ok')
    if [ "$out" = ok ]; then pass "the next start writes the window's text"
    else fail "the next start writes the window's text" "no note holds it"; fi
    r 'Q toggle notes' > /dev/null
    sleep 2
    r 'Q action notes "new Kept"' > /dev/null
    sleep 1.5
fi

# --- closeAll, then SIGTERM at once, as a restart does: the text is on disk, in the note or as a pending save the next
# start writes
sleep 1.5
out=$(r 'wtype "kept"; Q closeAll; for p in $(dock); do kill -TERM $p; done; sleep 1
    if N=$M is Kept kept; then echo note; elif grep -qs "\"text\":\"kept\"" "$PD"/*.json; then echo pending; else echo none; fi')
case $out in
    note|pending) pass "closeAll, then SIGTERM: on disk ($out)";;
    *) fail "closeAll, then SIGTERM: on disk" "[$out] $(r 'N=$M; show Kept')";;
esac

# --- start again with a read-only, empty notes folder and the old file: the import fails and the pane says so
r 'W 30 eval "[ -z \"\$(dock)\" ]"; mkdir -p "$RO" && chmod 500 "$RO"; setfolder "~/.local/share/quickdock/notes-ro"; start' > /dev/null
if ! r up; then
    fail "start again" "the dock does not answer"
else
    sleep 5
    out=$(r 'N=$M; waitfor Kept kept')
    if [ "$out" = ok ]; then pass "the next start writes it"; else fail "the next start writes it" "Kept holds [$out]"; fi
    r 'Q toggle notes' > /dev/null
    sleep 3
    park
    sleep 1
    shot ro
    err=$(img ocr ro "$ex" "$ey" "$ew2" "$eh2" | tr 'A-Z' 'a-z')
    if [[ $err == *open* ]]; then pass "a failed import shows"; else fail "a failed import shows" "error line: [$err]"; fi
    r 'Q toggle notes' > /dev/null
    sleep 1.5
    # --- a bar made later (a screen plugged in) shows the search the other bars filter by. Last: shell.qml forgets
    # the Widget `toggle notes` reaches when that bar goes, so no ipc call reaches the notes until the next start.
    r 'Q action notes "search eggs"' > /dev/null
    late=NOTES-LATE
    "$VM" run "hyprctl output create headless $late" > /dev/null
    sleep 5
    layers0=$layers
    layers=$(getlayers)
    read -r ox oy _ _ < <(getorigin)
    park
    sleep 0.5
    shot late0
    # the Widget loaded last: the new bar's
    r 'Q toggle notes' > /dev/null
    sleep 3
    park
    sleep 1
    shot late1
    read -r dx dy dw dh < <(img drop late0 late1)
    if [ -z "${dh:-}" ]; then
        fail "a later bar shows the search" "no dropdown opened"
    else
        read -r qx qy < <(at 12 $((12 + lt)))
        q=$(img ocr late1 "$qx" "$qy" "$(scaled 180)" "$(scaled 32)" | tr 'A-Z' 'a-z')
        if [[ $q == *eggs* ]]; then pass "a later bar shows the search"; else fail "a later bar shows the search" "the field reads [$q]"; fi
    fi
    r 'Q toggle notes' > /dev/null
    sleep 1
    r 'Q closeAll' > /dev/null
    sleep 1.5
    "$VM" run "hyprctl output remove $late" > /dev/null
    late=""
    layers=$layers0
    sleep 2
    logcheck "log clean after the restart"
fi
exit $failed
