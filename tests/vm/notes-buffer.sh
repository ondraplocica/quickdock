#!/bin/bash
# NoteBuffer check on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/notes-buffer.sh
# Starts tests/vm/notes-buffer on the VM (buffers 0 and 1 on T.md in a new, empty notes folder), drives it over ipc and
# from the shell, and prints "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the scene's log
# (~/notes-buffer.log on the VM). Exits 1 if anything failed. Only the scene's own quickshell is started and stopped.
# The scene runs with a python3 stub first in PATH that sleeps 3 s while the flag file $SLOW exists. Cases that make the
# pending folder read-only leave FileView warnings in the log; the log check allows those.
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

# B: everything of this run; D: the notes folder; P: the pending folder (the helper creates it); R: the runtime one
B=$("$VM" run 'mkdir -p "$HOME/.cache" && mktemp -d "$HOME/.cache/notes-buffer.XXXXXX"')
[ -n "$B" ] || { echo "FAIL start: no temp folder on the VM"; exit 1; }
D=$B/notes P=$B/pending R=$B/run
trap 'kill_scene; "$VM" run "chmod -R u+rwx \"$B\"; rm -rf \"$B\""' EXIT
py=$("$VM" run 'command -v python3')
"$VM" run "mkdir -p '$D' '$B/bin' && cat > '$B/bin/python3' && chmod +x '$B/bin/python3'" <<EOF
#!/bin/sh
[ -e "\$NB_SLOW" ] && sleep 3
exec $py "\$@"
EOF
"$VM" run "cat > '$B/hold' && chmod +x '$B/hold'" <<EOF
#!$py
# hold <lock file> <flag>: takes the flock, creates the flag, and keeps the lock until the flag is removed
import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o600)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
while os.path.exists(sys.argv[2]):
    time.sleep(0.01)
EOF

# r '<cmd>': runs cmd on the VM in the notes folder and prints its output. There: Q = `quickshell ipc ... call nb`;
# W <tenths> <cmd...> waits until cmd succeeds; K <title> = the note's pending key; H <lock> <flag> holds the lock
# until the flag file is removed; $P, $R, $SLOW, $FLAG, $OPEN, $SAVE.
pre="Q() { quickshell ipc -p \$HOME/$SCENE call nb \"\$@\" 2>&1; }
    W() { local i; for i in \$(seq \"\$1\"); do \"\${@:2}\" && return 0; sleep 0.1; done; return 1; }
    K() { printf %s \"$D/\$1\" | md5sum | cut -c1-32; }
    H() { '$B/hold' \"\$1\" \"\$2\" > /dev/null 2>&1 < /dev/null & W 50 test -e \"\$2\"; }
    P='$P'; R='$R'; SLOW='$B/slow'; FLAG='$B/flag'; OPEN=\"Couldn't open\"; SAVE=\"Couldn't save\"; cd '$D' || exit 1;"
r() { "$VM" run "$pre $1" 2>&1; }
check() {   # check <case> <expected> <got>
    if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected [$2], got [$3]"; failed=1; fi
}

kill_scene
"$VM" run "cd ~; NB_DIR='$D' NB_PENDING='$P' NB_RUNTIME='$R' NB_SLOW='$B/slow' PATH='$B/bin':\$PATH \
    setsid quickshell -p \$HOME/$SCENE > ~/$LOG 2>&1 < /dev/null &"
if ! r 'up() { [ "$(Q ready 0)" = true ] && [ "$(Q ready 1)" = true ]; }; W 150 up' >/dev/null; then
    echo "FAIL start: the scene does not answer"
    "$VM" run "tail -5 ~/$LOG"
    exit 1
fi

check "md5" "same" "$(r 't="žluťoučký kůň 🐎"; a=$(Q md5 "$t"); b=$(printf %s "$t" | md5sum | cut -c1-32)
    [ "$a" = "$b" ] && echo same || echo "Qt $a, Python $b"')"

check "pending folder" "700" "$(r 'stat -c %a "$P"')"

check "save after pause" "one false" "$(r 'Q edit 0 one; sleep 1
    t() { [ "$(cat T.md 2>/dev/null)" = one ] && [ "$(Q dirty 0)" = false ]; }; W 20 t; echo "$(cat T.md) $(Q dirty 0)"')"

# the drop must land before the 700 ms save timer would fire
check "destroy right after edit" "two in time" "$(r 's=$(date +%s%N); Q edit 0 two; Q drop 0; ms=$(( ($(date +%s%N) - s) / 1000000 ))
    t() { [ "$(cat T.md)" = two ]; }; W 30 t; [ $ms -lt 700 ] && m="in time" || m="too slow ($ms ms)"; echo "$(cat T.md) $m"')"

# the text of a failed save survives the buffer: the pending file stays for the next commit (the store's on start)
check "destroy after a failed save" "error=Couldn't save F.md=kept" "$(r 'Q make 0 F; t() { [ "$(Q ready 0)" = true ]; }; W 30 t
    chmod 500 .; Q edit 0 kept; t() { [ "$(Q error 0)" = "$SAVE" ]; }; W 30 t; e=$(Q error 0); Q drop 0; sleep 1; chmod 700 .
    python3 -I ~/quickdock/widgets/notes/notes.py commit "$P" >/dev/null; echo "error=$e F.md=$(cat F.md)"')"

# an editor writing in place
check "outside change, clean" "ext" "$(r 'printf ext > T.md; t() { [ "$(Q text 1)" = ext ]; }; W 30 t; Q text 1')"

# Syncthing: a temp file renamed over the note
check "outside change, dirty" "T.md=mine conflicts=1 copy=theirs" "$(r 'Q edit 1 mine; printf theirs > .sync.tmp; mv .sync.tmp T.md
    sleep 2; t() { [ "$(cat T.md)" = mine ]; }; W 20 t; set -- T\ \(conflict\ *\).md
    echo "T.md=$(cat T.md) conflicts=$(ls | grep -c "^T (conflict ") copy=$(cat "$1")"')"

check "outside delete, dirty" "T.md=keep conflicts=1" "$(r 'Q edit 1 keep; rm T.md; sleep 2
    t() { [ "$(cat T.md 2>/dev/null)" = keep ]; }; W 20 t; echo "T.md=$(cat T.md) conflicts=$(ls | grep -c "^T (conflict ")"')"

check "save fails" "error=Couldn't save text=x" "$(r 'chmod 500 .; Q edit 1 x; sleep 1
    t() { [ "$(Q error 1)" = "$SAVE" ]; }; W 20 t; echo "error=$(Q error 1) text=$(Q text 1)"')"

# flush() commits what is pending, and a good commit clears the error
check "error clears" "T.md=x error= dirty=false" "$(r 'chmod 700 .; Q flush 1
    t() { [ "$(cat T.md)" = x ] && [ -z "$(Q error 1)" ] && [ "$(Q dirty 1)" = false ]; }; W 30 t
    echo "T.md=$(cat T.md) error=$(Q error 1) dirty=$(Q dirty 1)"')"

check "switch after a failed save" "text=kept T.md=kept error=" "$(r 'chmod 500 .; Q edit 1 kept
    t() { [ "$(Q error 1)" = "$SAVE" ]; }; W 30 t; Q open 1 U; chmod 700 .; Q open 1 T
    t() { [ "$(Q ready 1)" = true ] && [ "$(Q text 1)" = kept ]; }; W 30 t
    echo "text=$(Q text 1) T.md=$(cat T.md) error=$(Q error 1)"')"

# a new title saves the old note first; title "" is no note
check "switch note" "text= T.md=left U.md=u text= ready=false" "$(r 'Q edit 1 left; Q open 1 U; a="text=$(Q text 1)"
    t() { [ "$(cat T.md)" = left ] && [ "$(Q ready 1)" = true ]; }; W 30 t; a="$a T.md=$(cat T.md)"
    Q edit 1 u; t() { [ "$(cat U.md 2>/dev/null)" = u ]; }; W 30 t; b="U.md=$(cat U.md)"
    Q open 1 ""; echo "$a $b text=$(Q text 1) ready=$(Q ready 1)"')"

# links renamed over the open note: the file outside the folder never changes, and the buffer won't show it
check "symlink, clean" "decoy=DECOY error=Couldn't open ready=false text=l0" "$(r 'printf DECOY > ../decoy.txt; printf l0 > L.md
    Q open 1 L; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; ln -s ../decoy.txt .l; mv .l L.md
    t() { [ "$(Q error 1)" = "$OPEN" ]; }; W 30 t; Q edit 1 "DECOY edited"; sleep 1.5
    echo "decoy=$(cat ../decoy.txt) error=$(Q error 1) ready=$(Q ready 1) text=$(Q text 1)"')"

check "symlink, dirty" "decoy=DECOY link=yes error=set pending=1" "$(r 'printf m0 > M.md
    Q open 1 M; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; Q edit 1 mine; ln -s ../decoy.txt .l; mv .l M.md; sleep 2
    case "$(Q error 1)" in "$SAVE"|"$OPEN") e=set;; *) e="[$(Q error 1)]";; esac
    echo "decoy=$(cat ../decoy.txt) link=$([ -L M.md ] && echo yes) error=$e pending=$(ls "$P" | grep -c "^$(K M)\..*\.json$")"')"

check "symlink, dangling" "planted=no error=set" "$(r 'printf n0 > N.md
    Q open 1 N; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; Q edit 1 planted; ln -s ../planted.txt .l; mv .l N.md; sleep 2
    case "$(Q error 1)" in "$SAVE"|"$OPEN") e=set;; *) e="[$(Q error 1)]";; esac
    echo "planted=$([ -e ../planted.txt ] && echo yes || echo no) error=$e"')"

# once the links are gone, the saves they blocked go in: failed commits are tried again every 5 s
check "links gone" "M.md=mine N.md=planted unsaved=0 error= ready=true" "$(r 'rm M.md N.md
    t() { [ "$(cat M.md 2>/dev/null)" = mine ] && [ "$(cat N.md 2>/dev/null)" = planted ] && [ "$(Q unsaved 1)" = 0 ]; }
    W 100 t; echo "M.md=$(cat M.md) N.md=$(cat N.md) unsaved=$(Q unsaved 1) error=$(Q error 1) ready=$(Q ready 1)"')"

# a title that isn't a plain name opens nothing
check "bad title" "error=Couldn't open ready=false outside=no" "$(r 'Q open 1 ../x; Q edit 1 planted; sleep 1
    echo "error=$(Q error 1) ready=$(Q ready 1) outside=$([ -e ../x.md ] && echo yes || echo no)"')"

# with a slow helper the first read takes seconds; edits before it are refused
check "ready" "false [] true [r0] R.md=r0" "$(r 'printf r0 > R.md; touch "$SLOW"; Q open 1 R; Q edit 1 early
    a="$(Q ready 1) [$(Q text 1)]"; t() { [ "$(Q ready 1)" = true ]; }; W 150 t; rm -f "$SLOW"
    echo "$a $(Q ready 1) [$(Q text 1)] R.md=$(cat R.md)"')"

# flush, a switch and a drop while the helper is slow: the jobs die with the buffer, the commit launched on
# destruction finishes both saves, in order and without a conflict copy (the second save's base is Qt.md5 of the first)
check "slow helper" "pending after flush=1 S.md=s2 ž left=0 conflicts=0" "$(r 'Q open 1 S; t() { [ "$(Q ready 1)" = true ]; }; W 30 t
    touch "$SLOW"; Q edit 1 "s1 ž"; Q flush 1; n=$(ls "$P" | grep -c "^$(K S)\..*\.json$")
    Q edit 1 "s2 ž"; Q open 1 V; Q drop 1
    t() { [ "$(cat S.md 2>/dev/null)" = "s2 ž" ] && ! ls "$P" | grep -q "^$(K S)\..*\.json$"; }; W 200 t; rm -f "$SLOW"
    echo "pending after flush=$n S.md=$(cat S.md) left=$(ls "$P" | grep -c "^$(K S)\..*\.json$") conflicts=$(ls | grep -c "^S (conflict ")"')"

# Saves while a commit waits for the note's lock, the last one back to the first text: the note ends with the last
# text, and dirty clears only once that is in it (a commit that started for an older save must not clear it).
check "newer saves while a commit waits" "A.md=a text=a dirty=false" "$(r 'Q make 0 A; t() { [ "$(Q ready 0)" = true ]; }
    W 30 t; H "$P/$(K A).lock" "$FLAG"; Q edit 0 a; Q flush 0; Q edit 0 ab; Q flush 0; Q edit 0 a; rm "$FLAG"
    t() { [ "$(cat A.md 2>/dev/null)" = a ] && [ "$(Q dirty 0)" = false ]; }; W 50 t
    echo "A.md=$(cat A.md) text=$(Q text 0) dirty=$(Q dirty 0)"')"

# the pending folder won't take the text of the note left behind: it goes to the note through commit-stdin
check "pending folder read-only, switch" "W.md=w1 error= unsaved=0" "$(r 'printf w0 > W.md; Q make 1 W
    t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 "$P"; Q edit 1 w1; Q open 1 U
    t() { [ "$(cat W.md)" = w1 ] && [ "$(Q unsaved 1)" = 0 ]; }; W 50 t; chmod 700 "$P"
    echo "W.md=$(cat W.md) error=$(Q error 1) unsaved=$(Q unsaved 1)"')"

# neither folder takes it: the text is held in memory, shown again when the note reopens, and written once the notes
# folder can be written
check "held text, reopened" "error=Couldn't save unsaved=1 text=h1 dirty=true H.md=h1 unsaved=0 dirty=false error=" "$(r 'printf h0 > H.md
    Q open 1 H; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 "$P" .; Q edit 1 h1; Q open 1 U
    t() { [ "$(Q error 1)" = "$SAVE" ] && [ "$(Q ready 1)" = true ]; }; W 30 t; a="error=$(Q error 1) unsaved=$(Q unsaved 1)"
    Q open 1 H; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; a="$a text=$(Q text 1) dirty=$(Q dirty 1)"; chmod 700 .
    t() { [ "$(cat H.md)" = h1 ] && [ "$(Q unsaved 1)" = 0 ] && [ "$(Q dirty 1)" = false ]; }; W 100 t; chmod 700 "$P"
    echo "$a H.md=$(cat H.md) unsaved=$(Q unsaved 1) dirty=$(Q dirty 1) error=$(Q error 1)"')"

# a failed commit of a note no longer open still counts, and is tried again until it lands
check "notes folder read-only, switch" "error=Couldn't save unsaved=1 C.md=c1 error= unsaved=0" "$(r 'printf c0 > C.md
    Q open 1 C; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 .; Q edit 1 c1
    t() { [ "$(Q error 1)" = "$SAVE" ]; }; W 30 t; Q open 1 U; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; sleep 1
    a="error=$(Q error 1) unsaved=$(Q unsaved 1)"; chmod 700 .
    t() { [ "$(cat C.md)" = c1 ] && [ "$(Q unsaved 1)" = 0 ]; }; W 100 t
    echo "$a C.md=$(cat C.md) error=$(Q error 1) unsaved=$(Q unsaved 1)"')"

# on destruction a text the pending folder won't take goes to the runtime folder, and the launched commit writes it
check "destroy, pending folder read-only" "X.md=x1 runtime=0" "$(r 'printf x0 > X.md; Q drop 0; Q make 0 X
    t() { [ "$(Q ready 0)" = true ]; }; W 30 t; chmod 500 "$P"; Q edit 0 x1; Q drop 0
    t() { [ "$(cat X.md)" = x1 ] && ! ls "$R" 2>/dev/null | grep -q "\.json$"; }; W 50 t; chmod 700 "$P"
    echo "X.md=$(cat X.md) runtime=$(ls "$R" 2>/dev/null | grep -c "\.json$")"')"

kill_scene
sleep 1
# allowed: FileView's own warning for a write into the read-only pending folder
errs=$("$VM" run "grep -E 'WARN|ERROR|ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+' ~/$LOG |
    grep -vE 'Write of \"?$P/[0-9a-f]{32}\.[0-9]{13}-[0-9]{6}\.json\"? failed: Unknown error when opening file'" 2>&1)
if [ -n "$errs" ]; then echo "FAIL scene log:"; echo "$errs"; failed=1; else echo "PASS scene log clean"; fi
exit $failed
