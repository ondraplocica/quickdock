#!/bin/bash
# Notes dropdown check on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/notes-dropdown.sh
# Stops the dock from ~/quickdock on the VM (closeAll first, then that one quickshell by PID), gives the VM's
# config/dock.json a bar with only the notes tile and no widgetConfig.notes (the file is put back when the script
# ends), empties the default notes folder (~/.local/share/quickdock/notes) and the pending folders, writes the old
# single notes file (~/.local/share/quickdock/notes.md) = "old text", starts the dock and drives it with
# `ipc call dock action notes ...`, `toggle notes`, wtype and ydotool. Prints "PASS <case>" or "FAIL <case>: <detail>"
# for each case, then checks the dock's log (~/dock.log on the VM). Exits 1 if anything failed. Stops the dock at the
# end.
# Screenshots: the dot on the tile is found by comparing the bars (layer surfaces from `hyprctl layers`) before and
# after; the dropdown by comparing the screen with it closed and open; the list in it is read with tesseract. The
# title field is clicked with `hyprctl dispatch movecursor` and `sudo -n ydotool click`. Assumes monitors at scale 1.
# Needs on the VM: wtype, ydotool (ydotoold running); on the desktop: python3 with Pillow, tesseract.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default `vm` on PATH
#   OUT=<dir>       also save crops of the open dropdown there (notes-dropdown.png, notes-dropdown-search.png)
set -uo pipefail
VM=${VM:-vm}
failed=0
tmp=$(mktemp -d)

# On the VM: N notes folder, OLD the old single file, CFG the dock's config; Q = `quickshell ipc ... call dock`;
# W <tenths> <cmd...> waits until cmd succeeds; is <title> <text>: the note holds exactly the text (printf %b);
# show <title>: the note with line breaks as "\n"; waitfor <title> <text> [tenths]: "ok" once the note holds the text,
# else what it holds; pinned: widgetConfig.notes.pinned of dock.json as compact JSON; waitpin <json>: pinned once it is
# that (3 s at most); stop: the dock from ~/quickdock, the safe way; start: starts it; up: waits until it answers.
pre='N=$HOME/.local/share/quickdock/notes OLD=$HOME/.local/share/quickdock/notes.md CFG=$HOME/quickdock/config/dock.json
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    is() { [ "$(cat "$N/$1.md" 2>/dev/null; echo .)" = "$(printf "%b." "$2")" ]; }
    show() { if [ -e "$N/$1.md" ]; then sed -z "s/\n/\\\\n/g" "$N/$1.md"; else echo "(no file)"; fi; }
    waitfor() { if W "${3:-30}" is "$1" "$2"; then echo ok; else show "$1"; fi; }
    pinned() { python3 -c "import json, sys
c = json.load(open(sys.argv[1]))
print(json.dumps(((c.get(\"widgetConfig\") or {}).get(\"notes\") or {}).get(\"pinned\"), separators=(\",\", \":\")))" "$CFG"; }
    waitpin() { want=$1; W 30 eval "[ \"\$(pinned)\" = \"\$want\" ]"; pinned; }
    stop() {
        Q closeAll > /dev/null 2>&1; sleep 1.5
        for p in $(pgrep -x quickshell); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" && kill $p
        done; true
    }
    start() { (cd ~; setsid quickshell -p "$HOME/quickdock" > ~/dock.log 2>&1 < /dev/null &); }
    up() { W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""; }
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

cleanup() {
    r 'stop
        if [ -e "$CFG.notes-dropdown" ]; then mv -f "$CFG.notes-dropdown" "$CFG"; fi
        if [ -e "$CFG.notes-dropdown-none" ]; then rm -f "$CFG" "$CFG.notes-dropdown-none"; fi'
    rm -rf "$tmp"
}
trap cleanup EXIT

# --- set up: the dock stopped, a bar with only the notes tile, an empty notes folder and the old single file
r 'stop
    if [ -e "$CFG" ]; then cp -p "$CFG" "$CFG.notes-dropdown"; else : > "$CFG.notes-dropdown-none"; fi
    python3 - "$CFG" <<"EOF"
import json, os, sys
p = sys.argv[1]
src = p if os.path.exists(p) else os.path.join(os.path.dirname(p), "dock.default.json")
c = json.load(open(src))
c["widgets"] = ["@center", "notes"]
(c.get("widgetConfig") or {}).pop("notes", None)
json.dump(c, open(p + ".tmp", "w"), indent=2)
EOF
    mv -f "$CFG.tmp" "$CFG"
    rm -rf "$N" "${XDG_STATE_HOME:-$HOME/.local/state}/quickdock/notes-pending" "$XDG_RUNTIME_DIR/quickdock/notes-pending"
    mkdir -p "$(dirname "$OLD")" && printf "old text" > "$OLD" && touch -d "2026-01-02 03:04:05" "$OLD"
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
layers=$("$VM" run 'hyprctl layers -j' | python3 -c 'import json, sys
print(" ".join("%d,%d,%d,%d" % (l["x"], l["y"], l["w"], l["h"])
    for m in json.load(sys.stdin).values() for ls in m["levels"].values() for l in ls if l["namespace"] == "quickdock"))')
read -r ox oy px py < <("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)
f = min(m, key=lambda x: (x["x"], x["y"]))
print(min(x["x"] for x in m), min(x["y"] for x in m), f["x"] + 5, f["y"] + f["height"] - 5)')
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
# find A x y w h WORD -> "x y left" of the word (its middle and left edge)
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
    im = ImageOps.grayscale(load(a[0]).crop(box(*map(int, a[1:5]))))
    v = sorted(im.getdata())
    if v[len(v) // 2] > 128:
        im = ImageOps.invert(im)
        v = sorted(im.getdata())
    cut = (v[len(v) // 2] + v[-1]) // 2
    im = im.point(lambda x: 0 if x > cut else 255)
    im = im.resize((im.width * 3, im.height * 3), Image.LANCZOS)
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        im.save(f.name)
        if mode == "ocr":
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

# --- import: the old file became Scratch, and is unchanged
out=$(r 'W 50 test -e "$N/Scratch.md"; show Scratch; echo "|$(cat "$OLD")|$(stat -c %Y "$OLD")"')
if [ "$out" = "old text|old text|$(r 'date -d "2026-01-02 03:04:05" +%s')" ]; then pass "import"
else fail "import" "Scratch|old file|mtime: [$out]"; fi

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

# --- rename through the title field: click it, select all, type, Enter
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
    key -k Return
fi
out=$(r 'W 30 eval "[ -e \"\$N/Shop-ping.md\" ] && [ ! -e \"\$N/Shopping.md\" ]"; LC_ALL=C ls -A "$N" | tr "\n" "|"; show Shop-ping')
if [ "$out" = "Scratch.md|Shop-ping.md|- [ ] eggs" ]; then pass "rename"; else fail "rename" "folder|Shop-ping: [$out]"; fi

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
    lw=$(scaled 180) lh=$(scaled 376)
    read -r lx ly < <(at 12 52)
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

# --- close within 700 ms: type, close at once
r 'wtype -M ctrl -k End -m ctrl && wtype " milk" && Q toggle notes' > /dev/null
expect "close within 700 ms" Shop-ping '- [ ] eggs milk'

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

# --- trash the open note: the newest note takes its place, with its cursor where it was
r 'Q action notes "open Shop-ping"' > /dev/null
sleep 1.5
r 'Q action notes "trash Shop-ping"' > /dev/null
sleep 3
key -- "!"
expect "trash the open note: the newest opens" Later 'later!'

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
sleep 2
key -- "s"
expect "no notes left: typing makes Scratch" Scratch 's'

# --- log: the plan's check, and nothing from widgets/notes but the one line per editor when
# org.kde.syntaxhighlighting is missing
log=$("$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+" ~/dock.log |
    grep -v -e "widget failed" -e "AccountsService/icons"
    grep -a "widgets/notes/" ~/dock.log |
    grep -av "Highlight.qml\[2:1\]: module \"org.kde.syntaxhighlighting\" is not installed"')
if [ -z "$log" ]; then pass "log clean"; else echo "FAIL log:"; echo "$log"; failed=1; fi
exit $failed
