#!/bin/bash
# NoteBuffer check on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/notes-buffer.sh
# Starts tests/vm/notes-buffer on the VM (buffers 0 and 1 on T.md in a new, empty notes folder), drives it over ipc and
# from the shell, and prints "PASS <case>" or "FAIL <case>: <detail>" for each case, then checks the scene's log
# (~/notes-buffer.log on the VM). Exits 1 if anything failed. Only the scene's own quickshell is started and stopped.
# The scene runs with a python3 stub first in PATH that logs every helper run to $RUNS, sleeps 3 s before a run while
# the flag file $SLOW exists, and 3 s before handing over its output while $SLOW.after exists. Cases that make the
# pending folder read-only leave FileView warnings in the log; the log check allows those.
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default vm.sh here
set -uo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
SCENE=quickdock/tests/vm/notes-buffer
LOG=notes-buffer.log
failed=0

# kills the quickshell whose command line ends in "-p ~/$SCENE", and every quickshell with this run's NB_DIR (the scene
# started again by Quickshell's crash handler has no -p in its command line); never the dock
kill_scene() {
    "$VM" run "for p in \$(pgrep -x quickshell); do
            tr '\\0' ' ' < /proc/\$p/cmdline | grep -q -- \"-p \$HOME/$SCENE \$\" && kill \$p;
            [ -n '${D:-}' ] && tr '\\0' '\\n' 2>/dev/null < /proc/\$p/environ | grep -qx -- 'NB_DIR=${D:-}' && kill \$p;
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
echo "\$*" >> "\$NB_RUNS"
[ -e "\$NB_SLOW" ] && sleep 3
if [ -e "\$NB_SLOW.after" ]; then o=\$($py "\$@"); s=\$?; sleep 3; printf '%s\n' "\$o"; exit \$s; fi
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
# until the flag file is removed; RD <i> waits until buffer i is ready. A rename as the store runs it, around
# `Q pause <i> true <pause>` ... `Q moved ...; Q pause <i> false ""`: S <title> commits the note, MV <pause> <from> <to>
# [true] renames it (true: makes <to> if <from> was never written), SE <pause> <from> sends on what the buffer recorded
# meanwhile. $P, $R, $SLOW, $FLAG, $RUNS, $OPEN, $SAVE.
pre="Q() { quickshell ipc -p \$HOME/$SCENE call nb \"\$@\" 2>&1; }
    W() { local i; for i in \$(seq \"\$1\"); do \"\${@:2}\" && return 0; sleep 0.1; done; return 1; }
    K() { printf %s \"$D/\$1\" | md5sum | cut -c1-32; }
    H() { '$B/hold' \"\$1\" \"\$2\" > /dev/null 2>&1 < /dev/null & W 50 test -e \"\$2\"; }
    RD() { local i; for i in \$(seq 30); do [ \"\$(Q ready \$1)\" = true ] && return 0; sleep 0.1; done; return 1; }
    NPY=~/quickdock/widgets/notes/notes.py
    S() { python3 -I \$NPY commit \"\$P\" \"\$R\" \"\$(K \"\$1\")\" > /dev/null < /dev/null; }
    MV() { printf '{\"from\": \"%s\", \"to\": \"%s\", \"pause\": \"%s\", \"create\": %s}\n' \"\$2\" \"\$3\" \"\$1\" \"\${4:-false}\" |
        python3 -I \$NPY rename \"\$PWD\" \"\$P\" \"\$R\" > /dev/null; }
    SE() { printf '{\"pause\": \"%s\"}\n' \"\$1\" | python3 -I \$NPY settle \"\$P\" \"\$R\" \"\$(K \"\$2\")\" > /dev/null; }
    P='$P'; R='$R'; SLOW='$B/slow'; FLAG='$B/flag'; RUNS='$B/runs'; OPEN=\"Couldn't open\"; SAVE=\"Couldn't save\"; cd '$D' || exit 1;"
r() { "$VM" run "$pre $1" 2>&1; }
check() {   # check <case> <expected> <got>
    if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected [$2], got [$3]"; failed=1; fi
}

kill_scene
"$VM" run "cd ~; NB_DIR='$D' NB_PENDING='$P' NB_RUNTIME='$R' NB_SLOW='$B/slow' NB_RUNS='$B/runs' PATH='$B/bin':\$PATH \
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

# once the links are gone, the saves they blocked go in (flush() tries again at once; by itself, later and later)
check "links gone" "M.md=mine N.md=planted unsaved=0 error= ready=true" "$(r 'rm M.md N.md; Q flush 1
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

# neither the pending folder nor the note takes the text: it goes to the runtime folder at once, not only on
# destruction (a restart's SIGTERM skips that), and the commit writes it once the note can be written
check "pending folder read-only, the runtime folder takes the text" "runtime=1 V.md=v1 runtime=0" "$(r 'printf v0 > V.md
    Q open 1 V; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 "$P" .; Q edit 1 v1; Q flush 1
    t() { ls "$R" 2>/dev/null | grep -q "^$(K V)\..*\.json$"; }; W 30 t
    a="runtime=$(ls "$R" 2>/dev/null | grep -c "^$(K V)\..*\.json$")"; chmod 700 "$P" .; Q flush 1
    t() { [ "$(cat V.md)" = v1 ] && ! ls "$R" 2>/dev/null | grep -q "^$(K V)\..*\.json$"; }; W 100 t
    echo "$a V.md=$(cat V.md) runtime=$(ls "$R" 2>/dev/null | grep -c "^$(K V)\..*\.json$")"')"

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

# A held text goes into the pending folder (flush) while the commit on open runs; that commit's result must not count
# for it: the text gets its own commit.
check "held text saved during the commit on open" "Y.md=y1 dirty=false unsaved=0 pending=0" "$(r 'printf y0 > Y.md
    Q open 1 Y; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 "$P" .; Q edit 1 y1; Q open 1 U
    t() { [ "$(Q unsaved 1)" = 1 ] && [ "$(Q ready 1)" = true ]; }; W 30 t
    touch "$SLOW.after"; Q open 1 Y; sleep 0.5; chmod 700 "$P" .; Q flush 1; rm -f "$SLOW.after"
    t() { [ "$(cat Y.md)" = y1 ] && [ "$(Q unsaved 1)" = 0 ] && [ "$(Q dirty 1)" = false ] && [ "$(Q ready 1)" = true ]; }
    W 150 t; echo "Y.md=$(cat Y.md) dirty=$(Q dirty 1) unsaved=$(Q unsaved 1) pending=$(ls "$P" | grep -c "^$(K Y)\..*\.json$")"')"

# A held text on its way to the note when a newer text comes and the pending folder can be written again: the newer
# one goes after it, even when another commit (the store's) runs between them. With the pending folder shut, the
# text goes through the runtime folder and `commit`, not `commit-stdin`. The case says $NPY, not the path: pgrep -f also
# sees the shell that runs it, and "notes.py commit" in its text would match until the wait gives up.
check "newer text while a held one is on its way" "Z.md=z2 copies=0 text=z2 dirty=false unsaved=0" "$(r 'printf z0 > Z.md
    Q open 1 Z; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 500 "$P"; touch "$SLOW"; Q edit 1 z1
    t() { pgrep -f "notes[.]py commit" > /dev/null; }; W 150 t; chmod 700 "$P"; Q edit 1 z2; Q flush 1; rm -f "$SLOW"
    python3 -I $NPY commit "$P" "$R" > /dev/null
    t() { [ "$(cat Z.md)" = z2 ] && [ "$(Q dirty 1)" = false ] && ! pgrep -f "notes[.]py commit" > /dev/null; }; W 150 t
    echo "Z.md=$(cat Z.md) copies=$(ls | grep -c "^Z (conflict ") text=$(Q text 1) dirty=$(Q dirty 1) unsaved=$(Q unsaved 1)"')"

# a text over 2 MB is not saved (the note could not be opened again): held, until it is trimmed
check "too big to save" "error=Couldn't save unsaved=1 BIG.md=b0 pending=0 BIG.md=small unsaved=0" "$(r 'printf b0 > BIG.md
    Q open 1 BIG; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; Q fill 1 2097153; sleep 1.5
    a="error=$(Q error 1) unsaved=$(Q unsaved 1) BIG.md=$(head -c 20 BIG.md) pending=$(ls "$P" | grep -c "^$(K BIG)\..*\.json$")"
    Q edit 1 small; t() { [ "$(cat BIG.md)" = small ] && [ "$(Q unsaved 1)" = 0 ]; }; W 30 t
    echo "$a BIG.md=$(head -c 20 BIG.md) unsaved=$(Q unsaved 1)"')"

# a failure that won't go away by itself (a link) is tried again after 5, 10, 20 s ... (2 min at most), not every
# 5 s; flush() tries at once
check "retries back off" "runs<=3 LK.md=mine unsaved=0" "$(r 'printf k0 > LK.md; Q make 0 LK; t() { [ "$(Q ready 0)" = true ]; }
    W 30 t; Q edit 0 mine; ln -s ../decoy.txt .l; mv .l LK.md; t() { [ "$(Q unsaved 0)" = 1 ]; }; W 30 t
    : > "$RUNS"; sleep 30; n=$(grep -c "commit .*$(K LK)\$" "$RUNS")
    rm LK.md; Q flush 0; t() { [ "$(cat LK.md 2>/dev/null)" = mine ] && [ "$(Q unsaved 0)" = 0 ]; }; W 30 t
    echo "$([ "$n" -le 3 ] && echo "runs<=3" || echo "runs=$n") LK.md=$(cat LK.md) unsaved=$(Q unsaved 0)"')"

# a note without write permission opens read-only
check "read-only note" "ready=false error=Couldn't open text=r0 RO.md=r0 pending=0" "$(r 'printf r0 > RO.md; chmod 444 RO.md
    Q open 1 RO; t() { [ "$(Q error 1)" = "$OPEN" ]; }; W 30 t; Q edit 1 r1; sleep 1.2
    echo "ready=$(Q ready 1) error=$(Q error 1) text=$(Q text 1) RO.md=$(cat RO.md) pending=$(ls "$P" | grep -c "^$(K RO)\..*\.json$")"')"

# made read-only while open: the editor turns read-only instead of piling up a pending file per pause
check "note made read-only while open" "ready=false error=set RO2.md=s0 piled=no" "$(r 'printf s0 > RO2.md; Q open 1 RO2
    t() { [ "$(Q ready 1)" = true ]; }; W 30 t; chmod 444 RO2.md; Q edit 1 a; sleep 1; Q edit 1 ab; sleep 1; Q edit 1 abc
    sleep 1.2; n=$(ls "$P" | grep -c "^$(K RO2)\..*\.json$")
    case "$(Q error 1)" in "$SAVE"|"$OPEN") e=set;; *) e="[$(Q error 1)]";; esac
    echo "ready=$(Q ready 1) error=$e RO2.md=$(cat RO2.md) piled=$([ "$n" -gt 1 ] && echo yes || echo no)"; chmod 644 RO2.md')"

# A link renamed over the open note, then a regular file renamed back: the watcher followed the link, so only a read
# on the back-off (5 s first) notices; every read points the watcher at the note again (without a read of its own),
# and later changes come in.
check "link over the note, then a file back" "error=Couldn't open ready=true text=back text=in place text=renamed idle reads=0" "$(r 'printf s0 > SL.md
    Q flush 1; t() { [ "$(Q unsaved 1)" = 0 ]; }; W 50 t
    Q open 1 SL; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; ln -s ../decoy.txt .l; mv .l SL.md
    t() { [ "$(Q error 1)" = "$OPEN" ]; }; W 30 t; a="error=$(Q error 1)"; printf back > .f; mv .f SL.md
    t() { [ "$(Q ready 1)" = true ] && [ "$(Q text 1)" = back ]; }; W 100 t; a="$a ready=$(Q ready 1) text=$(Q text 1)"
    printf "in place" > SL.md; t() { [ "$(Q text 1)" = "in place" ]; }; W 30 t; a="$a text=$(Q text 1)"
    printf renamed > .f; mv .f SL.md; t() { [ "$(Q text 1)" = renamed ]; }; W 30 t; a="$a text=$(Q text 1)"
    : > "$RUNS"; sleep 3; echo "$a idle reads=$(grep -c "notes[.]py read" "$RUNS")"')"

# frozen (the store trashes the note): edits refused and no save of its own, flush() still saves what was typed
# before; unfrozen, edits work again
check "frozen" "ready=false text=f1 FZ.md=f0 pending=0 FZ.md=f1 ready=true FZ.md=f2" "$(r 'printf f0 > FZ.md
    Q open 1 FZ; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; Q edit 1 f1; Q freeze 1 true; Q edit 1 typed; sleep 1.5
    a="ready=$(Q ready 1) text=$(Q text 1) FZ.md=$(cat FZ.md) pending=$(ls "$P" | grep -c "^$(K FZ)\..*\.json$")"
    Q flush 1; t() { [ "$(cat FZ.md)" = f1 ]; }; W 30 t; a="$a FZ.md=$(cat FZ.md)"; Q freeze 1 false
    t() { [ "$(Q ready 1)" = true ]; }; W 30 t; a="$a ready=$(Q ready 1)"; Q edit 1 f2
    t() { [ "$(cat FZ.md)" = f2 ]; }; W 30 t; echo "$a FZ.md=$(cat FZ.md)"')"

# paused (the store renames the note): edits are taken, and flush() writes the text to a pending file marked with the
# pause, but nothing of the note is committed under its old title; the store commits it before the file moves
check "paused: a flush commits nothing" "PZ.md=p0 pending=1 marked=1 PZ.md=p1" "$(r 'printf p0 > PZ.md; T=$(K pause-pz)
    Q open 1 PZ; RD 1; Q edit 1 p1; Q pause 1 true "$T"; Q flush 1; sleep 1.5
    a="PZ.md=$(cat PZ.md) pending=$(ls "$P" | grep -c "^$(K PZ)\..*\.json$")"
    a="$a marked=$(grep -l "\"pause\": *\"$T\"" "$P/$(K PZ)".*.json 2>/dev/null | wc -l)"; S PZ; echo "$a PZ.md=$(cat PZ.md)"')"

# Keys typed while notes.py rename runs, flushed after it moved the file (closing the dropdown, closeAll): the save goes
# to the renamed note, also through a commit of all notes meanwhile (the store's), and the old name never comes back.
# moved() takes the buffer along (text and ready stay), settle sends on the rest, and unpaused it saves into the new file.
check "a flush after the file moved" "PZ.md=none QZ.md=p1 more PZ.md=none title=QZ text=p1 more ready=true QZ.md=p1 more! PZ.md=none conflicts=0" "$(r 'T=$(K pause-pz)
    Q edit 1 "p1 more"; MV "$T" PZ QZ; Q flush 1; sleep 1.5; a="PZ.md=$(cat PZ.md 2>/dev/null || echo none)"
    python3 -I $NPY commit "$P" "$R" > /dev/null; a="$a QZ.md=$(cat QZ.md) PZ.md=$(cat PZ.md 2>/dev/null || echo none)"
    Q moved 1 PZ QZ false; SE "$T" PZ; Q pause 1 false ""; a="$a title=$(Q title 1) text=$(Q text 1) ready=$(Q ready 1)"
    Q edit 1 "p1 more!"; t() { [ "$(cat QZ.md)" = "p1 more!" ] && [ "$(Q dirty 1)" = false ]; }; W 30 t
    echo "$a QZ.md=$(cat QZ.md) PZ.md=$(cat PZ.md 2>/dev/null || echo none) conflicts=$(ls | grep -c "^[PQ]Z (conflict ")"')"

# A title asked for while paused opens once the pause ends; the text typed meanwhile goes to the renamed note, and the
# old name never comes back.
check "title asked for while paused" "title=B1 text=a1 typed A2.md=a1 typed A1.md=none text=b" "$(r 'printf a0 > A1.md; printf b > B1.md
    T=$(K pause-a1); Q open 1 A1; RD 1; Q pause 1 true "$T"; Q edit 1 "a1 typed"; Q open 1 B1
    a="title=$(Q title 1) text=$(Q text 1)"; S A1; MV "$T" A1 A2; Q moved 1 A1 A2 false; SE "$T" A1; Q pause 1 false ""
    t() { [ "$(cat A2.md)" = "a1 typed" ] && [ "$(Q text 1)" = b ]; }; W 30 t; sleep 1
    echo "$a A2.md=$(cat A2.md) A1.md=$(cat A1.md 2>/dev/null || echo none) text=$(Q text 1)"')"

# A note never written, renamed: notes.py rename makes the new name as a new, empty file and moved() gets `created`.
# Keys typed during the rename, flushed before and after the file was made, go into it without a conflict copy of the
# empty file.
check "never written, moved to a new file" "NN2.md=typed more conflicts=0 NN1.md=none" "$(r 'T=$(K pause-nn); Q open 1 NN1; RD 1
    Q pause 1 true "$T"; S NN1; Q edit 1 typed; Q flush 1; MV "$T" NN1 NN2 true; Q edit 1 "typed more"; Q flush 1
    Q moved 1 NN1 NN2 true; SE "$T" NN1; Q pause 1 false ""
    t() { [ "$(cat NN2.md)" = "typed more" ] && [ "$(Q dirty 1)" = false ]; }; W 30 t
    echo "NN2.md=$(cat NN2.md) conflicts=$(ls | grep -c "^NN2 (conflict ") NN1.md=$(cat NN1.md 2>/dev/null || echo none)"')"

# The same with a new name that cleans to the old one (".NS"): rename makes the empty file under the same title, with
# no record, and moved() gets `created` for the note the buffer is on, so the next save builds on the empty file. The
# notes folder is read-only for that save, so its pending file stays to show the base.
check "never written, made under the same title" "records=0 base=$(printf '' | md5sum | cut -c1-32) NS.md=typed conflicts=0" "$(r 'T=$(K pause-ns); Q open 1 NS; RD 1
    Q pause 1 true "$T"; S NS; Q edit 1 typed; MV "$T" NS .NS true; a="records=$(ls "$P" "$R" | grep -c "\.moved$")"
    Q moved 1 NS NS true; chmod 500 .; Q pause 1 false ""; t() { [ "$(Q error 1)" = "$SAVE" ]; }; W 30 t
    a="$a base=$(python3 -c "import json, sys; print(json.load(open(sys.argv[1]))[\"base\"])" "$P/$(K NS)".*.json)"
    chmod 700 .; Q flush 1; t() { [ "$(cat NS.md)" = typed ] && [ "$(Q dirty 1)" = false ]; }; W 30 t
    echo "$a NS.md=$(cat NS.md) conflicts=$(ls | grep -c "^NS (conflict ")"')"

# Destroyed while paused, after the file moved (the last bar goes away during a rename): the commit launched on
# destruction sends the text to the renamed note, and the old name never comes back.
check "destroyed while paused" "DB.md=d1 more DA.md=none conflicts=0" "$(r 'T=$(K pause-da); printf d0 > DA.md
    Q drop 0; Q make 0 DA; RD 0; Q edit 0 d1; Q pause 0 true "$T"; Q flush 0; S DA; Q edit 0 "d1 more"; MV "$T" DA DB
    Q drop 0; t() { [ "$(cat DB.md 2>/dev/null)" = "d1 more" ]; }; W 50 t
    echo "DB.md=$(cat DB.md) DA.md=$(cat DA.md 2>/dev/null || echo none) conflicts=$(ls | grep -c "^D[AB] (conflict ")"')"

# existed: the note was on disk while open; lost: it was, and a read found it missing (deleted or renamed elsewhere).
# A save brings it back. A note never written is neither.
check "existed and lost" "existed=true lost=false lost=true LT.md=back lost=false existed=false lost=false" "$(r 'printf l0 > LT.md
    Q open 1 LT; t() { [ "$(Q ready 1)" = true ]; }; W 30 t; a="existed=$(Q existed 1) lost=$(Q lost 1)"
    rm LT.md; Q recheck 1; t() { [ "$(Q lost 1)" = true ]; }; W 30 t; a="$a lost=$(Q lost 1)"
    Q edit 1 back; t() { [ "$(cat LT.md 2>/dev/null)" = back ] && [ "$(Q lost 1)" = false ]; }; W 30 t
    a="$a LT.md=$(cat LT.md) lost=$(Q lost 1)"; Q open 1 NEVER; t() { [ "$(Q ready 1)" = true ]; }; W 30 t
    echo "$a existed=$(Q existed 1) lost=$(Q lost 1)"')"

# One buffer opens 20 notes in turn, ten times over, then saves the last. Qt 6.10's JS engine crashes on an object that
# has had keys added and deleted about 130 times, taking turns among 14 or more keys, as the buffer's runs and saves
# had: the scene must neither crash nor be started again by Quickshell's crash handler. The scene opens the notes itself
# (tour): 400 ipc calls take two minutes.
check "20 notes in turn" "M20.md=last crashes=0 scene=same" "$(r 'c0=$(ls ~/.cache/quickshell/crashes 2>/dev/null | wc -l)
    p0=$(quickshell list -p "$HOME/'"$SCENE"'" -j 2>/dev/null | md5sum); Q make 0 M01 > /dev/null; RD 0
    Q tour 0 20 10 > /dev/null; t() { [ "$(Q touring)" = 0 ] && [ "$(Q ready 0)" = true ]; }; W 300 t
    Q edit 0 last > /dev/null; Q flush 0 > /dev/null; t() { [ "$(cat M20.md 2>/dev/null)" = last ]; }; W 50 t
    c=$(( $(ls ~/.cache/quickshell/crashes 2>/dev/null | wc -l) - c0 ))
    [ "$(quickshell list -p "$HOME/'"$SCENE"'" -j 2>/dev/null | md5sum)" = "$p0" ] && s=same || s=other
    echo "M20.md=$(cat M20.md 2>/dev/null) crashes=$c scene=$s"')"

# SIGTERM while paused, after the file moved and a flush (closeAll) recorded the keys typed meanwhile: the next start's
# commit of all notes (the store's) writes them into the renamed note, and the old name never comes back
r 'T=$(K pause-sa); printf s0 > SA.md; Q open 1 SA; RD 1; Q edit 1 s1; Q pause 1 true "$T"; Q flush 1; S SA
    Q edit 1 "s1 typed"; MV "$T" SA SB; Q flush 1; sleep 0.5' > /dev/null
kill_scene
sleep 1
check "SIGTERM while paused" "SB.md=s1 typed SA.md=none conflicts=0" "$(r 'python3 -I $NPY commit "$P" "$R" > /dev/null
    echo "SB.md=$(cat SB.md) SA.md=$(cat SA.md 2>/dev/null || echo none) conflicts=$(ls | grep -c "^S[AB] (conflict ")"')"

# allowed: FileView's own warning for a write into the read-only pending folder
errs=$("$VM" run "grep -E 'WARN|ERROR|ReferenceError|TypeError|Cannot|Unable|\.qml:[0-9]+' ~/$LOG |
    grep -vE 'Write of \"?$P/[0-9a-f]{32}\.[0-9]{13}-[0-9]{6}\.json\"? failed: Unknown error when opening file'" 2>&1)
if [ -n "$errs" ]; then echo "FAIL scene log:"; echo "$errs"; failed=1; else echo "PASS scene log clean"; fi
exit $failed
