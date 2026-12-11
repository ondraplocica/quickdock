#!/bin/bash
# NoteBuffer check on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/notes-buffer.sh
# Starts tests/vm/notes-buffer on the VM (buffers 0 and 1 on T.md in a new, empty folder), drives it over ipc and from
# the shell, and prints "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the scene's log
# (~/notes-buffer.log on the VM). Exits 1 if anything failed. Only the scene's own quickshell is started and stopped.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default `vm` on PATH
set -uo pipefail
VM=${VM:-vm}
SCENE=quickdock/tests/vm/notes-buffer
LOG=notes-buffer.log
failed=0

# kills the quickshell whose command line ends in "-p ~/$SCENE" (never the dock)
kill_scene() {
    "$VM" run "for p in \$(pgrep -x quickshell); do
            tr '\\0' ' ' < /proc/\$p/cmdline | grep -q -- \"-p \$HOME/$SCENE \$\" && kill \$p;
        done; true"
}

D=$("$VM" run 'mkdir -p "$HOME/.cache" && mktemp -d "$HOME/.cache/notes-buffer.XXXXXX"')
trap 'kill_scene; "$VM" run "chmod 700 \"$D\" && rm -rf \"$D\""' EXIT

# r '<cmd>': runs cmd on the VM inside the test folder, with Q = `quickshell ipc ... call nb`; prints its output
pre="Q() { quickshell ipc -p \$HOME/$SCENE call nb \"\$@\" 2>&1; }; cd '$D' || exit 1;"
r() { "$VM" run "$pre $1" 2>&1; }
check() {   # check <case> <expected> <got>
    if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected [$2], got [$3]"; failed=1; fi
}

kill_scene
"$VM" run "cd ~; NB_DIR='$D' setsid quickshell -p \$HOME/$SCENE > ~/$LOG 2>&1 < /dev/null &"
r 'for i in $(seq 30); do [ "$(Q dirty 1)" = false ] && exit 0; sleep 0.5; done; exit 1' >/dev/null \
    || echo "the scene does not answer; its log is ~/$LOG on the VM"
sleep 0.5

check "save after pause" "one false" "$(r 'Q edit 0 one; sleep 1; echo "$(cat T.md) $(Q dirty 0)"')"

# the drop must land before the 700 ms save timer would fire
check "destroy right after edit" "two in time" "$(r 's=$(date +%s%N); Q edit 0 two; Q drop 0; ms=$(( ($(date +%s%N) - s) / 1000000 ))
    sleep 1; [ $ms -lt 700 ] && t="in time" || t="too slow ($ms ms)"; echo "$(cat T.md) $t"')"

# an editor writing in place
check "outside change, clean" "ext" "$(r 'printf ext > T.md; sleep 1; Q text 1')"

# Syncthing: a temp file renamed over the note
check "outside change, dirty" "T.md=mine conflicts=1 copy=theirs" "$(r 'Q edit 1 mine; printf theirs > .sync.tmp; mv .sync.tmp T.md
    sleep 2; set -- T\ \(conflict\ *\).md
    echo "T.md=$(cat T.md) conflicts=$(ls | grep -c "^T (conflict ") copy=$(cat "$1")"')"

check "outside delete, dirty" "T.md=keep conflicts=1" "$(r 'Q edit 1 keep; rm T.md; sleep 2
    echo "T.md=$(cat T.md) conflicts=$(ls | grep -c "^T (conflict ")"')"

check "save fails" "error=Couldn't save text=x" "$(r 'chmod 500 .; Q edit 1 x; sleep 1; echo "error=$(Q error 1) text=$(Q text 1)"')"

# flush() saves at once, and a good save clears the error
check "error clears" "T.md=x error= dirty=false" "$(r 'chmod 700 .; Q flush 1; t=$(cat T.md); sleep 0.5
    echo "T.md=$t error=$(Q error 1) dirty=$(Q dirty 1)"')"

# a new title saves the old note first; title "" is no note
check "switch note" "T.md=left text= U.md=u text=" "$(r 'Q edit 1 left; Q open 1 U; a="T.md=$(cat T.md) text=$(Q text 1)"
    Q edit 1 u; sleep 1; b="U.md=$(cat U.md)"; Q open 1 ""; echo "$a $b text=$(Q text 1)"')"

kill_scene
sleep 1
# the failed write in "save fails" warns by design (FileView logs write errors even with printErrors off)
errs=$("$VM" run "grep -E 'WARN|ERROR|ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+' ~/$LOG \
    | grep -v 'Write of .*/T\.md failed'" 2>&1)
if [ -n "$errs" ]; then echo "FAIL scene log:"; echo "$errs"; failed=1; else echo "PASS scene log clean"; fi
exit $failed
