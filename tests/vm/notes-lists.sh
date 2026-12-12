#!/bin/bash
# Notes widget's Commands and Shortcuts views, checked on the test VM (never on your desktop). Run it on the desktop
# after `vm sync`:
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
#   VM=<helper>     the test-VM helper (`run '<cmd>'` and `shot <png>`); default `vm` on PATH
#   OUT=<dir>       also save crops of the three views there (lists-notes.png, lists-commands.png, lists-shortcuts.png)
set -uo pipefail
VM=${VM:-vm}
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

logcheck "log clean"
exit $failed
