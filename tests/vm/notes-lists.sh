#!/bin/bash
# Notes widget's Commands and Shortcuts views, checked on the test VM (never on your desktop). Run it on the desktop
# after `tests/vm/vm.sh sync`:
#   tests/vm/notes-lists.sh
# Stops the dock from ~/quickdock on the VM (closeAll first, then that one quickshell by PID), gives the VM's
# config/dock.json a bar with only the notes tile, dropdownScale 1.2 (small text reads badly) and widgetConfig.notes
# pointing both lists at made-up files in ~/.cache/qd-lists (a copy of dock.json under a new name,
# dock.json.notes-lists.XXXXXX, is put back when the script ends), moves to an empty workspace (name:lists-test; back
# to workspace 1 at the end), starts the dock and drives it with `ipc call dock ...`, wtype and ydotool.
# The dropdown is found by comparing the screen with it closed and open, and read with tesseract; buttons are clicked
# with `hyprctl dispatch movecursor` and `sudo -n ydotool click`. Assumes monitors at scale 1.
# Prints "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the dock's log. Exits 1 if anything failed.
# Needs on the VM: foot, wtype, ydotool (ydotoold running), wl-paste; on the desktop: python3 with Pillow, tesseract.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default vm.sh here
#   OUT=<dir>       also save crops of the three views there (lists-notes.png, lists-commands.png, lists-shortcuts.png)
set -uo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
failed=0
tmp=$(mktemp -d)

# On the VM: L the lists' folder, C and S the two files, CFG the dock's config, ST this run's own folder (its start
# time, for the crash check); Q = `quickshell ipc ... call dock`; W <tenths> <cmd...> waits until cmd succeeds;
# view: widgetConfig.notes.view of dock.json; dock: the PIDs of the dock from ~/quickdock (also one Quickshell's crash
# handler started again: QD_LISTS_TEST in its environment); stop: that dock, the safe way; start; up: waits until it
# answers; feet: the PIDs of foot windows.
pre='L=$HOME/.cache/qd-lists CFG=$HOME/quickdock/config/dock.json ST=$HOME/.cache/quickdock-notes-lists
    C=$HOME/.cache/qd-lists/commands.md S=$HOME/.cache/qd-lists/shortcuts.md
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    view() { python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
print(((c.get(\"widgetConfig\") or {}).get(\"notes\") or {}).get(\"view\"))" "$CFG"; }
    dock() { for p in $(pgrep -x quickshell); do
            if tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" ||
                tr "\0" "\n" 2>/dev/null < /proc/$p/environ | grep -q "^QD_LISTS_TEST=1\$"; then echo $p; fi
        done; true; }
    stop() { Q closeAll > /dev/null 2>&1; sleep 1.5; for p in $(dock); do kill $p; done
        W 50 eval "[ -z \"\$(dock)\" ]"; true; }
    start() { (cd ~; QD_LISTS_TEST=1 setsid quickshell -p "$HOME/quickdock" > ~/dock.log 2>&1 < /dev/null &); }
    up() { W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""; }
    feet() { hyprctl clients -j | python3 -c "import json, sys
print(\" \".join(str(c[\"pid\"]) for c in json.load(sys.stdin) if c[\"class\"] == \"foot\"))"; }
    '
# rq <cmd> <args...>: runs one command on the VM after $pre, each argument quoted as it is
rq() { "$VM" run "$pre $(printf '%q ' "$@")"; }
r() { "$VM" run "$pre $1"; }
key() { rq wtype "$@" > /dev/null; }
ctrl() { key -M ctrl "$@" -m ctrl; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

# bak: the copy of dock.json to put back ("none": there was none)
bak=""
cleanup() {
    r "stop
        for p in \$(feet); do kill \$p; done
        rm -rf \"\$ST\" \"\$L\"
        if [ '$bak' = none ]; then rm -f \"\$CFG\"; elif [ -n '$bak' ]; then mv -f '$bak' \"\$CFG\"; fi
        hyprctl dispatch workspace 1 > /dev/null" > /dev/null
    rm -rf "$tmp"
}
trap cleanup EXIT

# --- set up: the dock stopped, a bar with only the notes tile, the two made-up lists, an empty workspace
bak=$(r 'stop
    if [ -e "$CFG" ]; then b=$(mktemp "$CFG.notes-lists.XXXXXX") && cp -p "$CFG" "$b" && echo "$b"; else echo none; fi')
if [ -z "$bak" ]; then
    echo "FAIL set up: no copy of dock.json"
    exit 1
fi
r 'python3 - "$CFG" "$C" "$S" <<"EOF"
import json, os, sys
p = sys.argv[1]
src = p if os.path.exists(p) else os.path.join(os.path.dirname(p), "dock.default.json")
c = json.load(open(src))
c["widgets"] = ["@center", "notes"]
c["dropdownScale"] = 1.2
c.setdefault("widgetConfig", {})["notes"] = {"commandsFile": sys.argv[2], "shortcutsFile": sys.argv[3]}
json.dump(c, open(p + ".tmp", "w"), indent=2)
EOF
    mv -f "$CFG.tmp" "$CFG"
    for p in $(feet); do kill $p; done
    rm -rf "$L" "$ST" && mkdir -p "$L" "$ST" && touch "$ST/begun"
    printf "%s\n" "# Commands" "" "## List files" "" "\`\`\`sh" "ls -la" "\`\`\`" "" "Long listing, hidden files too" "" \
        "## Marker" "" "\`\`\`sh" "touch \$HOME/.cache/qd-lists/ran" "\`\`\`" > "$C"
    printf "%s\n" "## Windows" "" "- Super + Q: Close window" "- Ctrl+Alt+Del, Super + M: Task manager" "" "## Apps" "" \
        "- Super + T: Terminal" > "$S"
    hyprctl dispatch workspace name:lists-test > /dev/null
    start'
if ! r up; then
    echo "FAIL start: the dock does not answer"
    "$VM" run 'tail -5 ~/dock.log'
    exit 1
fi
# the bar and its widgets render slowly on the VM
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
# scaled <n> -> round(n * dropScale)
scaled() { python3 -c "import sys; print(round(float(sys.argv[1]) * float(sys.argv[2])))" "$1" "$s"; }

layers=$(getlayers)
read -r ox oy px py < <(getorigin)
# opendrop <case>: opens the dropdown (toggle) and sets dx dy dw dh from the change on screen; geo=1 when that is the
# dropdown's size
geo=0
opendrop() {
    park
    sleep 1
    shot closed
    r 'Q toggle notes' > /dev/null
    sleep 2.5
    park
    sleep 1
    shot open
    read -r dx dy dw dh < <(img drop closed open)
    local ew eh
    ew=$(scaled 640) eh=$(scaled 440)
    geo=1
    if [ -z "${dh:-}" ] || [ $((dw - ew)) -gt 8 ] || [ $((ew - dw)) -gt 8 ] || [ $((dh - eh)) -gt 8 ] || [ $((eh - dh)) -gt 8 ]; then
        fail "$1" "changed area ${dw:-0}x${dh:-0} at ${dx:-?},${dy:-?}, expected ${ew}x${eh}"
        geo=0
    fi
}
# read <png> <x> <y> <w> <h> (dropdown pixels at scale 1) -> the text there, lower case
readat() {
    local x y
    read -r x y < <(at "$2" "$3")
    img ocr "$1" "$x" "$y" "$(scaled "$4")" "$(scaled "$5")" | tr 'A-Z' 'a-z'
}
# switchreads <png> <view>: the name on the switch's selected segment (dark text on the accent; the segment of view v
# spans 2.3 of 4.3 parts of the 180 px switch, after the others' 1 part each), lower case
switchreads() {
    local off
    case "$2" in notes) off=0;; commands) off=42;; *) off=84;; esac
    readat "$1" $((12 + off + 8)) 17 80 22
}
# now <name>: a screenshot of the open dropdown as it is now (the pointer parked)
now() { park; sleep 0.8; shot "$1"; }

# logcheck <case>: no crash report from Quickshell since the set up, nothing in the dock's log that looks like a QML
# error, and nothing at all from widgets/notes but the one line per editor when org.kde.syntaxhighlighting is missing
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

# --- the view is kept in widgetConfig.notes.view
r 'Q action notes "view commands"' > /dev/null
out=$(r 'W 30 eval "[ \"\$(view)\" = commands ]"; view')
if [ "$out" = commands ]; then pass "view kept in the config"; else fail "view kept in the config" "view = $out"; fi
r 'Q action notes "view notes"' > /dev/null

# --- the switch: the dropdown opens on the view picked last, also after a restart; Notes keeps its search below it
r 'Q action notes "view commands"' > /dev/null
opendrop "find the dropdown"
if [ $geo = 1 ]; then
    t=$(switchreads open commands) q=$(readat open 12 52 180 32)
    if [[ $t == *command* && $q != *search* ]]; then pass "switch"
    else fail "switch" "the switch reads [$t], below it [$q]"; fi
    r 'Q toggle notes' > /dev/null
    sleep 1
    r 'stop; start' > /dev/null
    if r up; then
        sleep 5
        opendrop "find the dropdown after the restart"
        t=$(switchreads open commands)
        if [ $geo = 1 ] && [[ $t == *command* ]]; then pass "view kept after a restart"
        else fail "view kept after a restart" "the switch reads [$t]"; fi
        r 'Q action notes "view notes"' > /dev/null
        sleep 1.5
        now notesview
        t=$(readat notesview 12 52 180 32) n=$(switchreads notesview notes)
        if [[ $t == *search* && $n == *notes* ]]; then pass "notes view"
        else fail "notes view" "the switch reads [$n], below it [$t]"; fi
        [ -n "${OUT:-}" ] && mkdir -p "$OUT" && img crop notesview "$dx" "$dy" "$dw" "$dh" "$OUT/lists-notes.png"
        r 'Q toggle notes' > /dev/null
        sleep 1
    else
        fail "view kept after a restart" "the dock does not answer"
    fi
fi

# tap <x> <y> (dropdown pixels at scale 1): the pointer there, a moment for the hover, then a click
tap() {
    local x y
    read -r x y < <(at "$1" "$2")
    click "$x" "$y"
    sleep 0.6
}
# readm <mode> <png> <x> <y> <w> <h>: readat with another img mode (ocr-r: red text)
readm() {
    local x y
    read -r x y < <(at "$3" "$4")
    img "$1" "$2" "$x" "$y" "$(scaled "$5")" "$(scaled "$6")" | tr 'A-Z' 'a-z'
}
# filecheck <case> <file: C or S> <python on t, the file's text, that is true when it passes>
filecheck() {
    local out
    out=$(r "W 30 python3 -c 'import sys; t = open(sys.argv[1]).read(); sys.exit(0 if ($3) else 1)' \"\$$2\" && echo ok
        cat \"\$$2\" | tr '\n' '|'")
    if [[ $out == ok* ]]; then pass "$1"; else fail "$1" "the file reads [${out#ok}]"; fi
}

# --- Commands. The list starts at y 54 (66 below an error); a row with an explanation is 72 px high, one without 56,
# 4 px apart. The selected or hovered row's tools end 8 px from its right edge: Edit at x 605, Copy at x 571.
r 'Q action notes "view commands"' > /dev/null
sleep 1
opendrop "find the commands"
if [ $geo = 1 ]; then
    now cmds
    # the first row's chip read on its own (in the whole list, "ls" reads as "1s")
    t=$(readat cmds 12 54 616 140) c=$(readat cmds 18 82 200 22)
    if [[ $t == *"list files"* && $t == *marker* && $c == *"ls -la"* ]]; then pass "commands list"
    else fail "commands list" "the list reads [$t], the chip [$c]"; fi
    [ -n "${OUT:-}" ] && img crop cmds "$dx" "$dy" "$dw" "$dh" "$OUT/lists-commands.png"

    # the search has the keys when the view shows
    key mark
    sleep 1
    now cmds2
    t=$(readat cmds2 12 54 616 140)
    if [[ $t == *marker* && $t != *"list files"* ]]; then pass "search"; else fail "search" "the list reads [$t]"; fi

    # Enter: a terminal with the command typed in, not run; the dropdown closes
    before=$(r feet)
    key -k Return
    tw=$(r "W 100 eval '[ -n \"\$(feet)\" ] && [ \"\$(feet)\" != \"$before\" ]' && hyprctl clients -j | python3 -c 'import json, sys
c = [c for c in json.load(sys.stdin) if c[\"class\"] == \"foot\"][-1]
print(c[\"at\"][0], c[\"at\"][1], c[\"size\"][0], c[\"size\"][1])'")
    if [ -z "$tw" ]; then
        fail "terminal typed, not run" "no foot window"
    else
        sleep 2
        ran=$(r 'test -e "$L/ran" && echo ran')
        read -r tx ty tww twh <<< "$tw"
        shot term
        t=$(img ocr term "$tx" "$ty" "$tww" "$twh" | tr 'A-Z' 'a-z')
        key -k Return
        ran2=$(r 'W 30 test -e "$L/ran" && echo ran')
        if [ -z "$ran" ] && [[ $t == *touch* ]] && [ "$ran2" = ran ]; then pass "terminal typed, not run"
        else fail "terminal typed, not run" "ran before Enter [$ran], after [$ran2], the terminal reads [$t]"; fi
    fi
    r 'for p in $(feet); do kill $p; done' > /dev/null
    sleep 1

    # Copy on the first row ("List files": the search cleared, Esc)
    opendrop "find the commands again"
    key -k Escape
    r 'wl-copy none > /dev/null 2>&1 < /dev/null' > /dev/null
    sleep 1
    tap 571 90
    out=$(r 'wl-paste -n 2>&1')
    if [ "$out" = "ls -la" ]; then pass "copy"; else fail "copy" "the clipboard holds [$out]"; fi

    # + : Name, Tab, Command, Ctrl+Enter; a new command goes first
    tap 613 28
    key Echo
    key -k Tab
    key "echo hi"
    ctrl -k Return
    filecheck "add" C '[l for l in t.split(chr(10)) if l.startswith("## ")][0] == "## Echo" and t.index("## Echo") < t.index("echo hi") < t.index("## List files")'

    # Edit on "Echo" (row 0, 56 px): " 2" at the end of the name, Done; nothing else in the file changes
    r 'cp "$C" "$L/before.md"' > /dev/null
    sleep 1
    tap 605 82
    key " 2"
    ctrl -k Return
    filecheck "edit" C '"## Echo 2\n" in t and t == open(sys.argv[1].replace("commands.md", "before.md")).read().replace("## Echo\n", "## Echo 2\n", 1)'

    # a command added by hand shows within 2 s
    r 'printf "%s\n" "" "## Hand" "" "\`\`\`sh" "uptime" "\`\`\`" >> "$C"' > /dev/null
    sleep 2
    now cmds3
    t=$(readat cmds3 12 54 616 374)
    if [[ $t == *hand* ]]; then pass "hand edit shows"; else fail "hand edit shows" "the list reads [$t]"; fi

    # Edit on "Hand" (Echo 2 56, List files 72, Marker 56, then Hand at y 250), the file changed behind it, Done:
    # "Changed elsewhere", and Done again adds what was typed as a new command
    tap 605 278
    key " x"
    r 'sed -i "s/^uptime\$/uptime -p/" "$C"' > /dev/null
    sleep 1
    ctrl -k Return
    sleep 1.5
    now cmds4
    t=$(readm ocr-r cmds4 12 46 616 20)
    if [[ $t == *changed* ]]; then
        ctrl -k Return
        filecheck "changed elsewhere" C '"## Hand x\n" in t and "## Hand\n" in t and "uptime -p\n" in t and "\nuptime\n" in t'
    else
        fail "changed elsewhere" "the error line reads [$t]"
        key -k Escape
    fi

    # Delete twice on "Echo 2" (now row 1, below "Hand x": y 114, 56 px). Its edit row: three 30 px fields 6 px apart
    # from y 122, then the buttons, centred at y 244 and ending at x 620: Done, and Delete at about x 538 (the small
    # pill's text is too faint to find by OCR next to Done).
    sleep 1
    tap 605 142
    now cmds5
    tap 538 244
    tap 538 244
    filecheck "delete" C '"## Echo 2" not in t and "## List files" in t and "## Hand x" in t'
    if [ $failed = 1 ] && [ -n "${OUT:-}" ]; then now cmds6; cp "$tmp/cmds5.png" "$tmp/cmds6.png" "$OUT/"; fi
    r 'Q toggle notes' > /dev/null
    sleep 1
fi

# --- Shortcuts. The list starts at y 50; a section header is 26 px high, a shortcut 30, 2 px apart. A hovered row's
# Edit is at x 612.
r 'Q action notes "view shortcuts"' > /dev/null
sleep 1
opendrop "find the shortcuts"
if [ $geo = 1 ]; then
    now keys
    # the dim headers and the "or" between Ctrl Alt Del and Super M read on their own (in the whole list the bright
    # text sets the cut, and they come out garbled); headers at y 50 and 142, the "or" at x 142
    t=$(readat keys 12 50 616 200) h="$(readat keys 12 50 200 26) $(readat keys 12 142 200 26)" o=$(readat keys 136 110 26 30)
    if [[ $h == *windows*apps* && $t == *super* && $t == *"task manager"* && $o == or ]]; then pass "sections and keycaps"
    else fail "sections and keycaps" "the list reads [$t], the headers [$h], between the combinations [$o]"; fi
    [ -n "${OUT:-}" ] && img crop keys "$dx" "$dy" "$dw" "$dh" "$OUT/lists-shortcuts.png"

    key task
    sleep 1
    now keys2
    t=$(readat keys2 12 50 616 200)
    if [[ $t == *"task manager"* && $t != *apps* ]]; then pass "search shortcuts"
    else fail "search shortcuts" "the list reads [$t]"; fi
    key -k Escape
    sleep 1

    # + : Keys, Tab, Action, Tab, Section (it starts as the first one, Windows), Ctrl+Enter
    tap 613 28
    key "Super + B"
    key -k Tab
    key Browser
    key -k Tab
    ctrl a
    key Apps
    ctrl -k Return
    filecheck "add shortcut" S '"- Super + T: Terminal\n- Super + B: Browser\n" in t'

    # Edit on Browser (WINDOWS 26, two shortcuts, APPS 26, Terminal, then Browser at y 202), Section Web, Done
    sleep 1
    tap 612 217
    key -k Tab
    key -k Tab
    ctrl a
    key Web
    ctrl -k Return
    filecheck "move section" S 't.endswith("## Web\n\n- Super + B: Browser\n") and t.count("Browser") == 1'

    # Esc with the search empty (the keys are back in it) closes the dropdown
    sleep 1
    key -k Escape
    sleep 1.5
    now esc
    read -r ex _ < <(img drop closed esc)
    if [ -z "${ex:-}" ]; then pass "esc closes"
    else fail "esc closes" "the dropdown is still there"; r 'Q toggle notes' > /dev/null; sleep 1; fi
fi

logcheck "log clean"
exit $failed
