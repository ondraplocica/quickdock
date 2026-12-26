#!/bin/bash
# NoteEditor check on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/notes-editor.sh
# Restarts the dock from ~/quickdock on the VM (closeAll first, then kills that one quickshell by PID), opens the
# notes dropdown on Test in the notes folder (widgetConfig.notes.folder of the VM's dock.json, else
# ~/.local/share/quickdock/notes; Test emptied first, Other and Third removed, and their pending saves), types into it
# with wtype, clicks with ydotool, and prints "PASS <case>" or "FAIL <case>: <detail>" for each case, reading the note
# files and the clipboard. Then it checks the dock's log (~/dock.log on the VM). Exits 1 if anything failed. The dock
# is left running, with the dropdown open.
# The dropdown must show the note that `ipc call dock action notes "open <title>"` names: Task 4's temporary wiring
# of widgets/notes/Widget.qml, or the notes widget from Task 5 on.
# Clicks: the script finds the place to click by writing the note twice from the shell and comparing screenshots (the
# bars' layer surfaces left out), moves the pointer with `hyprctl dispatch movecursor` and clicks with
# `sudo -n ydotool click` (Ctrl held with `ydotool key`). Assumes monitors at scale 1. Without a working
# `sudo -n ydotool` the click cases are skipped. Ctrl+click opens through an xdg-open stub the script puts in
# ~/.local/bin on the VM and removes again (skipped if an xdg-open is already there).
# Needs on the VM: wtype, wl-clipboard, ydotool (ydotoold running); on the desktop: python3 with Pillow.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default vm.sh here
set -uo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
failed=0
tmp=$(mktemp -d)
stub=0
trap '[ $stub = 1 ] && "$VM" run "rm -f ~/.local/bin/xdg-open ~/notes-editor-open.log"; rm -rf "$tmp"' EXIT

# the notes folder the widget uses
N=$("$VM" run 'python3 - <<"EOF"
import json, os
c = {}
for f in ("~/quickdock/config/dock.json", "~/quickdock/config/dock.default.json"):
    try:
        c = json.load(open(os.path.expanduser(f)))
        break
    except (OSError, ValueError):
        pass
f = ((c.get("widgetConfig") or {}).get("notes") or {}).get("folder") or "~/.local/share/quickdock/notes"
print(os.path.expanduser(f).rstrip("/"))
EOF')
[ -n "$N" ] || { echo "FAIL start: no notes folder"; exit 1; }

# On the VM: Q = `quickshell ipc ... call dock`; W <tenths> <cmd...> waits until cmd succeeds; is <title> <text>: the
# note holds exactly the text (printf %b: "\n" a line break, "\xc2\xa0" a byte); show <title>: the note with line
# breaks as "\n"; waitfor <title> <text>: "ok" once the note holds the text (3 s at most), else what it holds;
# put <title> <text>: writes the note from the shell (printf %b), renamed into place; clip <text>: into the clipboard
# (wl-copy's server would keep ssh waiting on its output); pasted: the clipboard once it isn't "before" (3 s at most).
pre="N=$(printf %q "$N")"'
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    is() { [ "$(cat "$N/$1.md" 2>/dev/null; echo .)" = "$(printf "%b." "$2")" ]; }
    show() { if [ -e "$N/$1.md" ]; then sed -z "s/\n/\\\\n/g" "$N/$1.md"; else echo "(no file)"; fi; }
    waitfor() { if W 30 is "$1" "$2"; then echo ok; else show "$1"; fi; }
    put() { printf "%b" "$2" > "$N/.$1.tmp" && mv -T "$N/.$1.tmp" "$N/$1.md"; }
    clip() { wl-copy -- "$1" > /dev/null 2>&1 < /dev/null; }
    pasted() { W 30 eval "[ \"\$(wl-paste -n 2>/dev/null)\" != before ]"; wl-paste -n; }
    '
# rq <cmd> <args...>: runs one command on the VM after $pre, each argument quoted as it is
rq() { "$VM" run "$pre $(printf '%q ' "$@")"; }
r() { "$VM" run "$pre $1"; }
key() { rq wtype "$@" > /dev/null; }
ctrl() { key -M ctrl "$@" -m ctrl; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }
expect() {   # expect <case> <title> <text, "\n" for line breaks>
    local out
    out=$(rq waitfor "$2" "$3")
    if [ "$out" = ok ]; then pass "$1"; else fail "$1" "expected [$3], got [$out]"; fi
}
conflicts() {   # conflicts <case>: no "Test (conflict ...).md" in the folder
    local out
    out=$(r 'ls -A "$N" | grep "^Test (conflict" || true')
    if [ -z "$out" ]; then pass "$1"; else fail "$1" "$out"; fi
}

# the dock from ~/quickdock: closeAll, then its quickshell by PID (never a pattern kill)
r 'Q closeAll > /dev/null 2>&1; sleep 1.5
    for p in $(pgrep -x quickshell); do
        tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" && kill $p
    done; true'
r 'mkdir -p "$N" && : > "$N/Test.md" && rm -f "$N/Other.md" "$N/Third.md" "$N/Test (conflict "*
    for t in Test Other Third; do
        k=$(printf %s "$N/$t" | md5sum | cut -c1-32)
        rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/quickdock/notes-pending/$k".*.json \
            "$XDG_RUNTIME_DIR/quickdock/notes-pending/$k".*.json
    done
    cd ~; setsid quickshell -p "$HOME/quickdock" > ~/dock.log 2>&1 < /dev/null &'
if ! r 'W 150 eval "quickshell -p \$HOME/quickdock ipc show 2>/dev/null | grep -q \"target dock\""'; then
    echo "FAIL start: the dock does not answer"
    "$VM" run 'tail -5 ~/dock.log'
    exit 1
fi
# the bars and their widgets render slowly on the VM
sleep 5
r 'Q action notes "open Test"; sleep 1; Q toggle notes; sleep 3' > /dev/null
# A search no note matches empties the note list beside the editor: the list is read again every 60 s while the
# dropdown is open, and a note's first words changing there between two screenshots would move the place to click.
r 'Q action notes "search no note holds this"' > /dev/null

key -- "- [ ] milk"
key -k Return
expect "enter continues the list" Test '- [ ] milk\n- [ ] '

ctrl -k Home
ctrl -k Return
expect "ctrl+enter ticks the box" Test '- [x] milk\n- [ ] '

ctrl z
expect "ctrl+z undoes the tick in one step" Test '- [ ] milk\n- [ ] '

key -M ctrl -M shift z -m shift -m ctrl
expect "ctrl+shift+z redoes it" Test '- [x] milk\n- [ ] '
ctrl z

ctrl -k End
key -k Return
expect "enter on an empty item ends the list" Test '- [ ] milk\n'

key -- '```sh'
key -k Return
key -- "- a"
key -k Return
key -- "ls -l"
key -k Return
key -- '```'
expect "enter in a code block is a plain line break" Test '- [ ] milk\n```sh\n- a\nls -l\n```'

key -k Return
key -- "- b"
key -M shift -k Return -m shift
key -- "cde"
key -M shift -k Left -k Left -m shift
key -M shift -k Return -m shift
key -- "f"
expect "shift+enter is a plain line break, also over a selection" Test '- [ ] milk\n```sh\n- a\nls -l\n```\n- b\nc\nf'

# a change on disk while nothing is unsaved: the editor takes it, the cursor kept as far as the text allows (the end)
sleep 1
rq put Test 'abc\ndef'
sleep 2
key -- "X"
expect "outside change reloads, cursor clamped" Test 'abc\ndefX'
conflicts "outside change makes no conflict copy"

# one keystroke changes one character: U+00A0, U+2028 and an em dash stay as they are
sleep 1
rq put Test 'a\xc2\xa0b \xe2\x80\x94 c\xe2\x80\xa8d\n'
sleep 2
ctrl -k Home
key -- "!"
expect "a keystroke keeps the note's own characters" Test '!a\xc2\xa0b \xe2\x80\x94 c\xe2\x80\xa8d\n'
# "\r\n" and "\r" become "\n" on the first edit; nothing else changes
sleep 1
rq put Test 'x\r\ny\xc2\xa0z\rw\r\n'
sleep 2
ctrl -k Home
key -- "!"
expect "line ends become \\n on the first edit, the rest is kept" Test '!x\ny\xc2\xa0z\nw\n'
conflicts "no conflict copies"

# no write permission: the buffer isn't ready and the editor takes no typing and no undo (a Z it took, or the X it
# undid, would show up with the Y once the note is writable again)
sleep 1
rq put Test 'abc\ndefX'
sleep 2
ctrl -k End
r 'chmod 444 "$N/Test.md"'
sleep 2
key -- "Z"
ctrl z
sleep 1
r 'chmod 644 "$N/Test.md"'
sleep 2
key -- "Y"
expect "read-only while the buffer isn't ready" Test 'abc\ndefXY'

# another note starts its own undo history, also when its text is the same as the one before ("" and "")
r 'Q action notes "open Other"' > /dev/null
sleep 2
ctrl z
key -- "o"
expect "another note: ctrl+z brings nothing over" Other 'o'
key -k BackSpace
expect "backspace empties it" Other ''
r 'Q action notes "open Third"' > /dev/null
sleep 2
ctrl z
key -- "t"
expect "same text, new note: ctrl+z brings nothing over" Third 't'
expect "the first note is unchanged" Test 'abc\ndefXY'
r 'Q action notes "open Test"' > /dev/null
sleep 2

# --- clicks
# layer surfaces (the bars) as x,y,w,h, and the screenshot's origin in layout coordinates
layers=$("$VM" run 'hyprctl layers -j' | python3 -c 'import json, sys
print(" ".join("%d,%d,%d,%d" % (l["x"], l["y"], l["w"], l["h"])
    for m in json.load(sys.stdin).values() for ls in m["levels"].values() for l in ls))')
read -r ox oy px py < <("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)
f = min(m, key=lambda x: (x["x"], x["y"]))
print(min(x["x"] for x in m), min(x["y"] for x in m), f["x"] + 5, f["y"] + f["height"] // 2)')
shot() { "$VM" shot "$tmp/$1.png"; }
# park the pointer away from the dropdown and the bars, and the text cursor at the end of the note (so its blinking
# is below what changes)
park() { r "hyprctl dispatch movecursor $px $py > /dev/null"; ctrl -k End; }
# locate A B: "x y" (layout coordinates) of the middle of the topmost change from shot A to shot B
locate() {
    python3 - "$tmp/$1.png" "$tmp/$2.png" "$ox" "$oy" $layers <<'EOF'
import sys
from PIL import Image, ImageChops, ImageDraw
a, b = (Image.open(p).convert("L") for p in sys.argv[1:3])
ox, oy = int(sys.argv[3]), int(sys.argv[4])
d = ImageChops.difference(a, b).point(lambda v: 255 if v > 40 else 0)
draw = ImageDraw.Draw(d)
for r in sys.argv[5:]:
    x, y, w, h = map(int, r.split(","))
    draw.rectangle([x - ox - 8, y - oy - 8, x - ox + w + 8, y - oy + h + 8], fill=0)
w, h = d.size
data = d.tobytes()
band, gap = None, 0
for y in range(h):
    row = data[y * w:(y + 1) * w]
    if row.strip(b"\0"):
        x0 = len(row) - len(row.lstrip(b"\0"))
        x1 = len(row.rstrip(b"\0")) - 1
        band = [x0, y, x1, y] if band is None else [min(band[0], x0), band[1], max(band[2], x1), y]
        gap = 0
    elif band is not None:
        gap += 1
        if gap > 3:
            break
if band:
    print((band[0] + band[2]) // 2 + ox, (band[1] + band[3]) // 2 + oy)
EOF
}
click() {   # click <x> <y> [ctrl|double]
    local pre_=":" post=":" c="sudo -n ydotool click 0xC0"
    [ "${3:-}" = ctrl ] && pre_="sudo -n ydotool key 29:1" post="sudo -n ydotool key 29:0"
    [ "${3:-}" = double ] && c="sudo -n ydotool click --repeat 2 --next-delay 60 0xC0"
    r "hyprctl dispatch movecursor $1 $2 > /dev/null; sleep 0.3; $pre_ > /dev/null; $c > /dev/null; $post > /dev/null"
}

if ! "$VM" run 'sudo -n ydotool click --help > /dev/null 2>&1'; then
    echo "SKIP clicks: no sudo -n ydotool on the VM"
else
    # the box: its "x" appears where "[ ]" becomes "[x]"
    rq put Test '- [ ] milk and more\n\n\n\nend'
    sleep 3; park; sleep 2; shot box0
    rq put Test '- [x] milk and more\n\n\n\nend'
    sleep 3; park; sleep 2; shot box1
    read -r bx by < <(locate box0 box1)
    if [ -z "${by:-}" ]; then
        fail "find the box" "no change between the screenshots"
    else
        click "$bx" "$by"
        expect "a click on the box unticks it" Test '- [ ] milk and more\n\n\n\nend'
        click $((bx + 80)) "$by"
        sleep 1.5
        expect "a click on the words leaves it" Test '- [ ] milk and more\n\n\n\nend'
        # past the line's end (about 130 px from the box) but inside the editor, which is about 380 px wide beside the
        # dropdown's note list: a click outside the dropdown would close it
        click $((bx + 250)) "$by"
        sleep 1.5
        expect "a click right of the line leaves it" Test '- [ ] milk and more\n\n\n\nend'
        click "$bx" "$by" double
        expect "a double click toggles once" Test '- [x] milk and more\n\n\n\nend'
        ctrl z
        expect "ctrl+z undoes a click in one step" Test '- [ ] milk and more\n\n\n\nend'
    fi

    # a link: where it appears; a plain click doesn't open it, Ctrl+click does
    if "$VM" run '[ ! -e ~/.local/bin/xdg-open ]'; then
        stub=1
        "$VM" run 'mkdir -p ~/.local/bin && rm -f ~/notes-editor-open.log &&
            printf "#!/bin/sh\nprintf \"%%s\\\\n\" \"\$*\" >> \$HOME/notes-editor-open.log\n" > ~/.local/bin/xdg-open &&
            chmod +x ~/.local/bin/xdg-open'
        rq put Test 'see\n\n\n\nend'
        sleep 3; park; sleep 2; shot url0
        rq put Test 'see https://example.com/abc).\n\n\n\nend'
        sleep 3; park; sleep 2; shot url1
        read -r ux uy < <(locate url0 url1)
        if [ -z "${uy:-}" ]; then
            fail "find the link" "no change between the screenshots"
        else
            click "$ux" "$uy"
            sleep 1.5
            click "$ux" "$uy" ctrl
            sleep 2
            out=$("$VM" run 'cat ~/notes-editor-open.log 2>/dev/null')
            if [ "$out" = "https://example.com/abc" ]; then pass "ctrl+click opens the link, a click doesn't"
            else fail "ctrl+click opens the link, a click doesn't" "xdg-open got [$out]"; fi
        fi
    else
        echo "SKIP ctrl+click: ~/.local/bin/xdg-open exists on the VM"
    fi

    # Copy: the button appears with the block's closing fence
    since=$("$VM" run 'date "+%Y-%m-%d %H:%M:%S"')
    tok=tok$RANDOM$RANDOM
    rq put Test "\`\`\`\n-v $tok code\n~~~\n\n\nend"
    sleep 3; park; sleep 2; shot copy0
    rq put Test "\`\`\`\n-v $tok code\n\`\`\`\n\n\nend"
    sleep 3; park; sleep 2; shot copy1
    read -r cx cy < <(locate copy0 copy1)
    if [ -z "${cy:-}" ]; then
        fail "find the Copy button" "no change between the screenshots"
    else
        rq clip before
        click "$cx" "$cy"
        out=$(r pasted)
        if [ "$out" = "-v $tok code" ]; then pass "copy a block that starts with -"
        else fail "copy a block that starts with -" "clipboard [$out]"; fi
        # the wl-copy that holds the clipboard is still running now
        out=$(rq sh -c 'journalctl --user --since "$1" 2>/dev/null | grep -c -- "$2"; pgrep -fc -- "$2"' sh "$since" "$tok")
        if [ "$out" = "$(printf '0\n0')" ]; then pass "the copied text is in neither the journal nor a command line"
        else fail "the copied text is in neither the journal nor a command line" "matches: $(echo $out)"; fi

        # 200 KB, the same fence line first, so the button is in the same place
        big='import sys
sys.stdout.write("```\n" + "\n".join(sys.argv[1] + " %05d " % i + "x" * 40 for i in range(4000)) + "\n```\n\nend")'
        sum=$(python3 -c "$big" "$tok" | sed -n '2,4001p' | head -c -1 | md5sum)
        python3 -c "$big" "$tok" | r 'cat > "$N/.Test.tmp" && mv -T "$N/.Test.tmp" "$N/Test.md"'
        sleep 6
        ctrl -k Home
        r "hyprctl dispatch movecursor $px $py > /dev/null"
        sleep 2
        rq clip before
        click "$cx" "$cy"
        out=$(r 'pasted | md5sum')
        if [ "$out" = "$sum" ]; then pass "copy a 200 KB block"
        else fail "copy a 200 KB block" "clipboard holds $("$VM" run 'wl-paste -n | wc -c') bytes"; fi
    fi
    rq put Test ''
fi

# log: the plan's check, and nothing from widgets/notes but the one line per editor when org.kde.syntaxhighlighting
# is missing
log=$("$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+" ~/dock.log |
    grep -v -e "widget failed" -e "AccountsService/icons"
    grep -a "widgets/notes/" ~/dock.log |
    grep -av "Highlight.qml\[2:1\]: module \"org.kde.syntaxhighlighting\" is not installed"')
if [ -z "$log" ]; then pass "log clean"; else echo "FAIL log:"; echo "$log"; failed=1; fi
if "$VM" run 'grep -aq "org.kde.syntaxhighlighting\" is not installed" ~/dock.log'; then
    echo "(highlighter missing: plain text)"
else
    echo "(highlighter loaded)"
fi
exit $failed
