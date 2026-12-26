#!/bin/bash
# Terminal widget, checked on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`:
#   tests/vm/terminal.sh
# Stops the dock from ~/quickdock on the VM (closeAll first, then that one quickshell by PID), gives the VM's
# config/dock.json a bar with only the terminal tile, dropdownScale 1.2 and widgetConfig.terminal {"terminal": "foot"}
# (a copy of dock.json under a new name, dock.json.terminal.XXXXXX, is put back when the script ends), points the
# widget's history at a file of this run's own (QUICKDOCK_TERMINAL_HISTORY in the dock's environment), moves to an empty
# workspace (name:term-test; back to workspace 1 at the end), starts the dock and drives it with `ipc call dock ...`,
# wtype and ydotool. The dropdown is found by comparing the screen with it closed and open, and read with tesseract.
# Prints "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the dock's log. Exits 1 if anything failed.
# Needs on the VM: foot, wtype, ydotool (ydotoold running); on the desktop: python3 with Pillow, tesseract.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default vm.sh here
#   OUT=<dir>       also save crops of the dropdown there (terminal-<case>.png)
set -uo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
failed=0
tmp=$(mktemp -d)

# On the VM: CFG the dock's config, ST this run's own folder (history file, start time); Q = `quickshell ipc ... call
# dock`; W <tenths> <cmd...> waits until cmd succeeds; dock: the PIDs of the dock from ~/quickdock (also one
# Quickshell's crash handler started again: QD_TERM_TEST in its environment); stop: that dock, the safe way; start;
# up: waits until it answers; feet: the PIDs of foot windows; has <text>: a process whose argv holds text.
pre='CFG=$HOME/quickdock/config/dock.json ST=$HOME/.cache/quickdock-terminal-test
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    dock() { for p in $(pgrep -x quickshell); do
            if tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" ||
                tr "\0" "\n" 2>/dev/null < /proc/$p/environ | grep -q "^QD_TERM_TEST=1\$"; then echo $p; fi
        done; true; }
    stop() { Q closeAll > /dev/null 2>&1; sleep 1.5; for p in $(dock); do kill $p; done
        W 50 eval "[ -z \"\$(dock)\" ]"; true; }
    start() { (cd ~; QD_TERM_TEST=1 QUICKDOCK_TERMINAL_HISTORY=$ST/history setsid quickshell -p "$HOME/quickdock" \
        > ~/dock.log 2>&1 < /dev/null &); }
    up() { W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""; }
    feet() { hyprctl clients -j | python3 -c "import json, sys
print(\" \".join(str(c[\"pid\"]) for c in json.load(sys.stdin) if c[\"class\"] == \"foot\"))"; }
    has() { for p in /proc/[0-9]*; do tr "\0" " " < $p/cmdline 2>/dev/null | grep -qF -- "$1" && [ "${p#/proc/}" != $$ ] && return 0; done; return 1; }
    '
r() { "$VM" run "$pre $1"; }
key() { "$VM" run "$pre wtype $(printf '%q ' "$@")" > /dev/null; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

bak=""
cleanup() {
    r "stop
        for p in \$(feet); do kill \$p; done
        pkill -f qdloo[p]
        rm -rf \"\$ST\"
        if [ '$bak' = none ]; then rm -f \"\$CFG\"; elif [ -n '$bak' ]; then mv -f '$bak' \"\$CFG\"; fi
        hyprctl dispatch workspace 1 > /dev/null" > /dev/null
    rm -rf "$tmp"
}
trap cleanup EXIT

# --- set up
bak=$(r 'stop
    if [ -e "$CFG" ]; then b=$(mktemp "$CFG.terminal.XXXXXX") && cp -p "$CFG" "$b" && echo "$b"; else echo none; fi')
if [ -z "$bak" ]; then
    echo "FAIL set up: no copy of dock.json"
    exit 1
fi
r 'python3 - "$CFG" <<"EOF"
import json, os, sys
p = sys.argv[1]
src = p if os.path.exists(p) else os.path.join(os.path.dirname(p), "dock.default.json")
c = json.load(open(src))
c["widgets"] = ["@center", "terminal"]
c["dropdownScale"] = 1.2
c.setdefault("widgetConfig", {})["terminal"] = {"terminal": "foot"}
json.dump(c, open(p + ".tmp", "w"), indent=2)
EOF
    mv -f "$CFG.tmp" "$CFG"
    for p in $(feet); do kill $p; done
    pkill -f qdloo[p]
    rm -rf "$ST" && mkdir -p "$ST" && touch "$ST/begun"
    hyprctl dispatch workspace name:term-test > /dev/null
    start'
if ! r up; then
    echo "FAIL start: the dock does not answer"
    "$VM" run 'tail -5 ~/dock.log'
    exit 1
fi
sleep 5
read -r ox oy px py < <("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)
f = min(m, key=lambda x: (x["x"], x["y"]))
print(min(x["x"] for x in m), min(x["y"] for x in m), f["x"] + 5, f["y"] + f["height"] - 5)')
park() { r "hyprctl dispatch movecursor $px $py > /dev/null"; }
shot() { park; sleep 0.8; "$VM" shot "$tmp/$1.png"; }

# img drop A B -> "x y w h" (layout coordinates) of the biggest change below the bar; img ocr A x y w h -> the text;
# img find A x y w h WORD -> "x y" of the word's middle; img crop A x y w h OUT
img() {
    python3 - "$tmp" "$ox" "$oy" "$@" <<'EOF'
import difflib, os, subprocess, sys, tempfile
from PIL import Image, ImageChops, ImageOps
tmp, ox, oy, mode = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
a = sys.argv[5:]
load = lambda n: Image.open(os.path.join(tmp, n + ".png")).convert("RGB")
box = lambda x, y, w, h: (x - ox, y - oy, x - ox + w, y - oy + h)
if mode == "drop":
    A, B = load(a[0]), load(a[1])
    d = ImageChops.difference(A, B).convert("L").point(lambda v: 255 if v > 12 else 0)
    # the bar is at the top: only what changed below 70 px counts
    d.paste(0, (0, 0, d.width, 70))
    bb = d.getbbox()
    if bb:
        print(bb[0] + ox, bb[1] + oy, bb[2] - bb[0], bb[3] - bb[1])
elif mode == "crop":
    load(a[0]).crop(box(*map(int, a[1:5]))).save(a[5])
else:
    x0, y0 = int(a[1]), int(a[2])
    im = ImageOps.grayscale(load(a[0]).crop(box(*map(int, a[1:5]))))
    v = sorted(im.getdata())
    # dim text too (the command line, Stopped): a quarter of the way from the background to the brightest pixel
    cut = v[len(v) // 2] + (v[-1] - v[len(v) // 2]) // 4
    im = im.point(lambda x: 0 if x > cut else 255).resize((im.width * 3, im.height * 3), Image.LANCZOS)
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        im.save(f.name)
        if mode == "ocr":
            out = subprocess.run(["tesseract", f.name, "-", "--psm", "6"], capture_output=True, text=True).stdout
            print(" ".join(out.split()))
        else:
            out = subprocess.run(["tesseract", f.name, "-", "--psm", "6", "tsv"], capture_output=True, text=True).stdout
            best = (0.6, None)
            for line in out.splitlines()[1:]:
                c = line.split("\t")
                if len(c) == 12 and c[11].strip():
                    q = difflib.SequenceMatcher(None, c[11].strip().lower(), a[5].lower()).ratio()
                    if q >= best[0]:
                        best = (q, tuple(map(int, c[6:10])))
            if best[1]:
                l, t, w, h = best[1]
                print(round(x0 + (l + w / 2) / 3), round(y0 + (t + h / 2) / 3))
EOF
}

shot closed
# look <name>: a screenshot now; sets dx dy dw dh to the dropdown and t to its text, lower case ("" when closed)
look() {
    shot "$1"
    dx="" dy="" dw="" dh="" t=""
    read -r dx dy dw dh < <(img drop closed "$1")
    [ -z "$dh" ] && return
    [ -n "${OUT:-}" ] && mkdir -p "$OUT" && img crop "$1" "$dx" "$dy" "$dw" "$dh" "$OUT/terminal-$1.png"
    t=$(img ocr "$1" "$dx" "$dy" "$dw" "$dh" | tr 'A-Z' 'a-z')
}
# until_reads <tries> <name> <bash test on $t>: look again until the test holds; t is the last text
until_reads() {
    local i
    for i in $(seq "$1"); do
        look "$2"
        eval "$3" && return 0
        sleep 0.5
    done
    return 1
}

# --- output and a failing exit code (through ipc, which opens the dropdown)
r 'Q action terminal "run echo qd-hello; exit 4"' > /dev/null
if until_reads 10 output '[[ $t == *qd-hello* && $t == *"exit 4"* ]]'; then pass "output"
else fail "output" "the dropdown reads [$t]"; fi

# --- typed: the input has the keys when the dropdown opens
r 'Q toggle terminal' > /dev/null
sleep 1
r 'Q toggle terminal' > /dev/null
sleep 1.5
key "echo qd-typed"
key -k Return
if until_reads 10 typed '[[ $t == *qd-typed* && $t != *"exit 4"* ]]'; then pass "typed"
else fail "typed" "the dropdown reads [$t]"; fi

# --- history: Up gives the last command back; the file is private
key -k Up
if until_reads 6 history '[[ $t == *"echo qd-typed"*"echo qd-typed"*"qd-typed"* ]]'
then pass "history up"; else fail "history up" "the dropdown reads [$t]"; fi
out=$(r 'stat -c %a "$ST/history"; cat "$ST/history"')
if [[ $out == 600* && $out == *'"echo qd-typed"'* ]]; then pass "history file"
else fail "history file" "[$out]"; fi
key -M ctrl -k BackSpace -m ctrl
r 'Q action terminal clear' > /dev/null

# --- stop: the whole command ends
r 'Q action terminal "run sleep 77 | cat"' > /dev/null
sleep 1.5
r 'Q action terminal stop' > /dev/null
if until_reads 10 stop '[[ $t == *stopped* ]]'; then pass "stop"
else fail "stop" "the dropdown reads [$t]"; fi
if r 'W 30 eval "! has \"sleep 77\""'; then pass "stop ends the pipeline"
else fail "stop ends the pipeline" "sleep 77 still runs"; fi

# --- a flood of output: the dock keeps answering, and Stop works during one
r 'Q action terminal "run yes | head -n 200000; echo qd-flood-done"' > /dev/null
if until_reads 20 flood '[[ $t == *qd-flood-done* ]]'; then pass "flood"
else fail "flood" "the dropdown reads [$t]"; fi
r 'Q action terminal "run yes"' > /dev/null
sleep 2
if r 'timeout 3 quickshell -p "$HOME/quickdock" ipc call dock action terminal stop'; then pass "answers during a flood"
else fail "answers during a flood" "ipc timed out"; fi
if until_reads 10 floodstop '[[ $t == *stopped* ]]'; then pass "stop during a flood"
else fail "stop during a flood" "the dropdown reads [$t]"; fi

# --- a background job: the command ends at once, the job outlives the dock
r "Q action terminal \"run sh -c 'while :; do echo x; sleep 0.2; done' qdloop &\"" > /dev/null
sleep 2.5
look background
if [[ $t != *stop* && $t == *terminal* ]]; then pass "background command ends"
else fail "background command ends" "the dropdown reads [$t]"; fi
r 'stop; start' > /dev/null
if r up && sleep 3 && r 'has qdloop'; then pass "background job outlives the dock"
else fail "background job outlives the dock" "qdloop is gone"; fi
r 'pkill -f qdloo[p]' > /dev/null
sleep 2

# --- the typed command is in no argv and not in the journal
since=$(r 'date "+%Y-%m-%d %H:%M:%S"')
r 'Q toggle terminal' > /dev/null
sleep 1.5
key "sleep 3 # QDSECRET"
key -k Return
sleep 1
during=$(r 'has QDSECRET && echo seen')
sleep 3
after=$(r "has QDSECRET && echo seen; journalctl --user --since '$since' | grep -c QDSECRE[T]")
if [ -z "$during" ] && [[ $after == 0 ]]; then pass "command kept private"
else fail "command kept private" "during [$during], after [$after]"; fi

# --- Terminal: the typed command opens in foot, unrun; the dropdown closes
key "echo qd-term"
look termbtn
bx="" by=""
[ -n "$dh" ] && read -r bx by < <(img find termbtn "$dx" "$dy" "$dw" 60 terminal)
before=$(r feet)
if [ -n "${by:-}" ]; then
    r "hyprctl dispatch movecursor $bx $by > /dev/null; sleep 0.3; sudo -n ydotool click 0xC0 > /dev/null"
    if r "W 100 eval '[ -n \"\$(feet)\" ] && [ \"\$(feet)\" != \"$before\" ]'"; then pass "terminal button"
    else fail "terminal button" "no foot window"; fi
    r 'for p in $(feet); do kill $p; done' > /dev/null
else
    fail "terminal button" "no Terminal button in [$t]"
fi

# --- a click in the output (to select and copy) leaves the keys with the input line
r 'Q action terminal "run echo qd-click"' > /dev/null
if until_reads 10 click '[[ $t == *qd-click* ]]'; then
    read -r cx cy < <(img find click "$dx" "$((dy + 50))" "$dw" "$((dh - 50))" qd-click)
    if [ -n "${cy:-}" ]; then
        r "hyprctl dispatch movecursor $cx $cy > /dev/null; sleep 0.3; sudo -n ydotool click 0xC0 > /dev/null"
        sleep 0.5
        key "echo qd-back"
        key -k Return
        if until_reads 10 clickback '[[ $t == *"echo"*-back*qd-back* ]]'; then pass "keys after a click in the output"
        else fail "keys after a click in the output" "the dropdown reads [$t]"; fi
    else
        fail "keys after a click in the output" "qd-click not found in [$t]"
    fi
else
    fail "keys after a click in the output" "the dropdown reads [$t]"
fi

# --- a dock restart while a command runs: the command goes on (it is in a scope of its own, and the runner drops
# the output once the dock is gone)
r 'Q action terminal "run sleep 5; touch ~/.cache/quickdock-terminal-test/after"' > /dev/null
sleep 1.5
r 'stop; start' > /dev/null
if r up && r 'W 100 test -e "$ST/after"'; then pass "command outlives a dock restart"
else fail "command outlives a dock restart" "it never finished"; fi

# --- the log
log=$(r 'find ~/.cache/quickshell/crashes -mindepth 1 -maxdepth 1 -newer "$ST/begun" -printf "crash report: %p\n" 2>/dev/null
    grep -E "ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+" ~/dock.log | grep -v -e "widget failed" -e "AccountsService/icons"
    grep -a "widgets/terminal/" ~/dock.log')
if [ -z "$log" ]; then pass "log"; else echo "FAIL log:"; echo "$log"; failed=1; fi

exit $failed
