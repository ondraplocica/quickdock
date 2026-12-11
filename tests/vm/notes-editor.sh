#!/bin/bash
# NoteEditor check on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/notes-editor.sh
# Restarts the dock from ~/quickdock on the VM (closeAll first, then kills that one quickshell by PID), opens the
# notes dropdown on Test in ~/.local/share/quickdock/notes (emptied first; Other and Third removed, and their pending
# saves), types into it with wtype and prints "PASS <case>" or "FAIL <case>: <detail>" for each case, reading the
# note files. Then it checks the dock's log (~/dock.log on the VM) for lines from widgets/notes. Exits 1 if anything
# failed. The dock is left running, with the dropdown open.
# The dropdown must show the note that `ipc call dock action notes "open <title>"` names: Task 4's temporary wiring
# of widgets/notes/Widget.qml, or the notes widget from Task 5 on. Clicks (boxes, Copy, Ctrl+click on a link) are not
# covered here; check those by hand.
# Needs wtype on the VM.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default `vm` on PATH
set -uo pipefail
VM=${VM:-vm}
failed=0

# On the VM: Q = `quickshell ipc ... call dock`; W <tenths> <cmd...> waits until cmd succeeds; is <title> <text>: the
# note holds exactly the text (printf %b: "\n" is a line break); show <title>: the note with line breaks as "\n";
# waitfor <title> <text>: "ok" once the note holds the text (3 s at most), else what it holds.
pre='N=$HOME/.local/share/quickdock/notes
    Q() { quickshell -p "$HOME/quickdock" ipc call dock "$@"; }
    W() { local i; for i in $(seq "$1"); do "${@:2}" && return 0; sleep 0.1; done; return 1; }
    is() { [ "$(cat "$N/$1.md" 2>/dev/null; echo .)" = "$(printf "%b." "$2")" ]; }
    show() { if [ -e "$N/$1.md" ]; then sed -z "s/\n/\\\\n/g" "$N/$1.md"; else echo "(no file)"; fi; }
    waitfor() { if W 30 is "$1" "$2"; then echo ok; else show "$1"; fi; }
    '
# rq <cmd> <args...>: runs one command on the VM after $pre, each argument quoted as it is
rq() { "$VM" run "$pre $(printf '%q ' "$@")"; }
r() { "$VM" run "$pre $1"; }
key() { rq wtype "$@" > /dev/null; }
ctrl() { key -M ctrl "$@" -m ctrl; }
expect() {   # expect <case> <title> <text, "\n" for line breaks>
    local out
    out=$(rq waitfor "$2" "$3")
    if [ "$out" = ok ]; then echo "PASS $1"; else echo "FAIL $1: expected [$3], got [$out]"; failed=1; fi
}

# the dock from ~/quickdock: closeAll, then its quickshell by PID (never a pattern kill)
r 'Q closeAll > /dev/null 2>&1; sleep 1.5
    for p in $(pgrep -x quickshell); do
        tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock \$" && kill $p
    done; true'
r 'mkdir -p "$N" && : > "$N/Test.md" && rm -f "$N/Other.md" "$N/Third.md"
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
key -- "c"
expect "shift+enter is a plain line break" Test '- [ ] milk\n```sh\n- a\nls -l\n```\n- b\nc'

# a change on disk while nothing is unsaved: the editor takes it, the cursor kept as far as the text allows (the end)
sleep 1
r 'printf "abc\ndef" > "$N/.Test.tmp" && mv -T "$N/.Test.tmp" "$N/Test.md"'
sleep 2
key -- "X"
expect "outside change reloads, cursor clamped" Test 'abc\ndefX'

# no write permission: the buffer isn't ready and the editor takes no typing and no undo (a Z it took, or the X it
# undid, would show up with the Y once the note is writable again)
sleep 1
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

# log: nothing from widgets/notes but the one line per editor when org.kde.syntaxhighlighting is missing
log=$("$VM" run 'grep -a "widgets/notes/" ~/dock.log |
    grep -av "Highlight.qml\[2:1\]: module \"org.kde.syntaxhighlighting\" is not installed"')
if [ -z "$log" ]; then echo "PASS log clean"; else echo "FAIL log:"; echo "$log"; failed=1; fi
if "$VM" run 'grep -aq "org.kde.syntaxhighlighting\" is not installed" ~/dock.log'; then
    echo "(highlighter missing: plain text)"
else
    echo "(highlighter loaded)"
fi
exit $failed
