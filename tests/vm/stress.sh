#!/bin/bash
# Live-glass stress test on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/stress.sh
# Writes the VM's ~/quickdock/config/dock.json (config/dock.default.json with glass and live glass on, reserveSpace
# off so windows sit under the bar), starts the dock, opens a dropdown, then runs ROUNDS rounds of MODE with COUNT foot
# windows. Prints the dock's PID before and after, whether Hyprland still answers, the log's "invalid object" lines and
# how many windows each backdrop captured.
# Needs foot on the VM (`sudo dnf install -y foot`; check that the transaction leaves Hyprland and Quickshell alone).
#   tests/vm/stress.sh stop      stops a dock left running with KEEP=1, and any stress windows
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default vm.sh here
#   MODE=open       open: open the windows as fast as it can, close them all (killed and closewindow in turn)
#                   move: the windows wait on workspace 2 and are moved onto workspace 1 and back (movetoworkspace)
#                   float: open, toggle floating on every window and fullscreen on the active one, then close
#                   switch: half the windows on workspace 1, half on 2; switch between them quickly
#   ANIM=0          run with Hyprland's animations off (`hyprctl keyword animations:enabled 0`, put back after): live
#                   glass must not run then
#   EXTRA='<json>'  merged into dock.json last
#   DOCK_ENV='K=V'  environment for the dock; QUICKDOCK_GLASS_DEBUG=1 is always set
#   SNAP_WAIT=3000  ms the dock waits for the dropdown's snapshot (QUICKDOCK_GLASS_SNAPSHOT_WAIT; the dock's own 150 ms
#                   is too short for the VM's software rendering, and a dropdown on the plain fill captures no windows)
#   WIDGET=clock    the dropdown to open
#   ROUNDS=3 COUNT=20
#   HOLD=2          seconds between the steps of a round (windows opening take a while on the VM)
#   WAIT=8          seconds between the dock's start and the dropdown
#   KEEP=1          leave the dock running
set -euo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}
MODE=${MODE:-open} ROUNDS=${ROUNDS:-3} COUNT=${COUNT:-20} HOLD=${HOLD:-2} WIDGET=${WIDGET:-clock}

dock_pid() {
    "$VM" run 'for p in $(pgrep -x quickshell); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock $" && echo $p;
        done; true'
}
# addresses of the stress windows, optionally only those on workspace $1. With 20 windows opening on the VM's
# software rendering Hyprland can stall past hyprctl's timeout ("IPC didn't respond in time", with glass off too), so
# it asks up to ten times.
addresses() {
    "$VM" run "for i in \$(seq 10); do j=\$(hyprctl clients -j); [ \"\${j:0:1}\" = [ ] && break; sleep 1; done
        echo \"\$j\" | python3 -c 'import json, sys
ws = sys.argv[1]
raw = sys.stdin.read()
try:
    clients = json.loads(raw)
except ValueError:
    sys.exit(\"hyprctl clients -j: \" + repr(raw[:300]))
for c in clients:
    if c[\"class\"] == \"qdstress\" and (not ws or str(c[\"workspace\"][\"id\"]) == ws): print(c[\"address\"])' '${1:-}'"
}
# one hyprctl --batch call: "$1" is the dispatcher with {} for each stress window's address (on workspace $2, or all)
batch() {
    local cmds
    cmds=$(addresses "${2:-}" | while read -r a; do printf 'dispatch %s;' "${1//\{\}/address:$a}"; done)
    [ -z "$cmds" ] || "$VM" run "hyprctl --batch '$cmds' >/dev/null"
}
open_windows() {
    # $1 = count, $2 = workspace (empty: the current one, in the foreground)
    if [ -z "${2:-}" ]; then
        "$VM" run "for i in \$(seq $1); do
            setsid foot --app-id=qdstress sleep 600 > /dev/null 2>&1 < /dev/null & done; true"
    else
        local cmds="" i
        for i in $(seq "$1"); do cmds+="dispatch exec [workspace $2 silent] foot --app-id=qdstress sleep 600;"; done
        "$VM" run "hyprctl --batch '$cmds' >/dev/null"
    fi
}
kill_windows() {
    "$VM" run 'for p in $(pgrep -x foot); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "--app-id=qdstress" && kill $p;
        done; true'
}
mapped() { addresses "${1:-}" | grep -c . || true; }
stop_all() {
    kill_windows
    "$VM" run 'quickshell ipc -p ~/quickdock call dock closeAll >/dev/null 2>&1; sleep 1.5' || true
    local p
    p=$(dock_pid)
    [ -z "$p" ] || "$VM" run "kill $p"
    "$VM" run 'hyprctl dispatch workspace 1 >/dev/null; true'
}

if [ "${1:-}" = stop ]; then stop_all; "$VM" run 'hyprctl keyword animations:enabled 1 >/dev/null'; exit 0; fi

patch=$(python3 -c 'import json, sys
p = {"glass": True, "glassLive": True, "reserveSpace": False, "monitor": ""}
p.update(json.loads(sys.argv[1] or "{}"))
print(json.dumps(p))' "${EXTRA:-}")

stop_all
if [ "${ANIM:-1}" = 0 ]; then "$VM" run 'hyprctl keyword animations:enabled 0 >/dev/null'; fi
echo "$patch" | "$VM" run 'cd ~/quickdock/config && python3 -c "import json, sys
c = json.load(open(\"dock.default.json\"))
c.update(json.load(sys.stdin))
json.dump(c, open(\"dock.json.tmp\", \"w\"), indent=2)" && mv dock.json.tmp dock.json'
"$VM" run "cd ~; QUICKDOCK_GLASS_DEBUG=1 QUICKDOCK_GLASS_SNAPSHOT_WAIT=${SNAP_WAIT:-3000} ${DOCK_ENV:-} \
    setsid quickshell -p \$HOME/quickdock > ~/dock.log 2>&1 < /dev/null &"
sleep "${WAIT:-8}"
case $MODE in
    move) open_windows "$COUNT" 2; sleep "$HOLD" ;;
    switch) open_windows $((COUNT / 2)) 2; open_windows $((COUNT - COUNT / 2)); sleep "$HOLD" ;;
esac
"$VM" run "quickshell ipc -p ~/quickdock call dock toggle $WIDGET"
sleep 2

before=$(dock_pid)
echo "dock PID before: ${before:-none} (mode $MODE, animations ${ANIM:-1})"
for r in $(seq "$ROUNDS"); do
    case $MODE in
    open)
        open_windows "$COUNT"
        sleep "$HOLD"
        n=$(mapped)
        if [ $((r % 2)) -eq 1 ]; then kill_windows; how=killed; else batch "closewindow {}"; how=closewindow; fi
        sleep 2
        msg="$n windows mapped, closed by $how" ;;
    move)
        batch "movetoworkspacesilent 1,{}" 2
        sleep "$HOLD"
        n=$(mapped 1)
        batch "movetoworkspacesilent 2,{}" 1
        sleep "$HOLD"
        msg="$n windows moved onto workspace 1 and back" ;;
    float)
        open_windows "$COUNT"
        sleep "$HOLD"
        n=$(mapped)
        batch "togglefloating {}"
        sleep 1
        "$VM" run 'for i in 1 2 3 4; do hyprctl dispatch fullscreen 0 >/dev/null; sleep 0.3; done'
        batch "togglefloating {}"
        sleep 1
        kill_windows
        sleep 2
        msg="$n windows floated and back, 4 fullscreen toggles, killed" ;;
    switch)
        "$VM" run 'for i in $(seq 10); do hyprctl dispatch workspace 2 >/dev/null; sleep 0.15;
            hyprctl dispatch workspace 1 >/dev/null; sleep 0.15; done'
        sleep "$HOLD"
        msg="$(mapped 1) + $(mapped 2) windows, 20 workspace switches" ;;
    esac
    echo "round $r: $msg; dock PID $(dock_pid | tr '\n' ' ')"
done
kill_windows
sleep 2
after=$(dock_pid)
echo "dock PID after: ${after:-none}"
if "$VM" run 'timeout 5 hyprctl version >/dev/null'; then echo "Hyprland answers"; else echo "Hyprland DOES NOT answer"; fi
echo "invalid object / fatal lines:"
"$VM" run 'grep -cE "invalid object|wl_shm_pool.*error|fatal error" ~/dock.log; true'
echo "most captures per backdrop, and the last line of each (none: nothing was captured):"
"$VM" run 'grep -o "glass captures: .*" ~/dock.log | python3 -c "import sys
most, last = {}, {}
for l in sys.stdin:
    name, n = l[16:].rsplit(\" \", 1)
    most[name] = max(most.get(name, 0), int(n)); last[name] = int(n)
for k in most: print(f\"  {k}: most {most[k]}, last {last[k]}\")"'

[ -n "${KEEP:-}" ] || stop_all
if [ "${ANIM:-1}" = 0 ]; then "$VM" run 'hyprctl keyword animations:enabled 1 >/dev/null'; fi
"$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|qrc|\.qml:[0-9]+" ~/dock.log | grep -v "widget failed"' || true
[ -n "$before" ] && [ "$before" = "$after" ]
