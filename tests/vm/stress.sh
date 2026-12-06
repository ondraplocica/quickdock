#!/bin/bash
# Live-glass stress test on the test VM (never on your desktop). Run it on the desktop after `vm sync`.
#   tests/vm/stress.sh
# Writes the VM's ~/quickdock/config/dock.json (config/dock.default.json with glass and live glass on, reserveSpace
# off so windows sit under the bar), starts the dock, opens a dropdown, then ROUNDS times opens COUNT foot windows as
# fast as it can and closes them all (by killing them and by `hyprctl dispatch closewindow`, in turn). Prints the
# dock's PID before and after, whether Hyprland still answers, and the log's "invalid object" lines.
# Needs foot on the VM (`sudo dnf install -y foot`; check that the transaction leaves Hyprland and Quickshell alone).
#   tests/vm/stress.sh stop      stops a dock left running with KEEP=1, and any stress windows
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default `vm` on PATH
#   EXTRA='<json>'  merged into dock.json last
#   DOCK_ENV='K=V'  environment for the dock; QUICKDOCK_GLASS_DEBUG=1 is always set
#   SNAP_WAIT=3000  ms the dock waits for the dropdown's snapshot (GLASS_SNAPSHOT_WAIT; the dock's own 150 ms is too
#                   short for the VM's software rendering, and a dropdown on the plain fill captures no windows)
#   WIDGET=clock    the dropdown to open
#   ROUNDS=3 COUNT=20
#   HOLD=2          seconds the windows stay open before they are closed
#   WAIT=8          seconds between the dock's start and the dropdown
#   KEEP=1          leave the dock running
set -euo pipefail
VM=${VM:-vm}
ROUNDS=${ROUNDS:-3} COUNT=${COUNT:-20} HOLD=${HOLD:-2} WIDGET=${WIDGET:-clock}

dock_pid() {
    "$VM" run 'for p in $(pgrep -x quickshell); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock $" && echo $p;
        done; true'
}
close_windows() {
    # $1 = kill: kill the foot processes; otherwise ask Hyprland to close each window
    "$VM" run "if [ '$1' = kill ]; then
            [ -f ~/stress.pids ] && kill \$(cat ~/stress.pids) 2>/dev/null;
        else
            cmds=\$(hyprctl clients -j | python3 -c 'import json, sys
a = [c[\"address\"] for c in json.load(sys.stdin) if c[\"class\"] == \"qdstress\"]
print(\";\".join(\"dispatch closewindow address:\" + x for x in a))');
            [ -n \"\$cmds\" ] && hyprctl --batch \"\$cmds\" >/dev/null;
        fi; rm -f ~/stress.pids; true"
}
stop_all() {
    close_windows kill
    "$VM" run 'for p in $(pgrep -x foot); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "--app-id=qdstress" && kill $p;
        done; true'
    "$VM" run 'quickshell ipc -p ~/quickdock call dock closeAll >/dev/null 2>&1; sleep 1.5' || true
    local p
    p=$(dock_pid)
    [ -z "$p" ] || "$VM" run "kill $p"
}

if [ "${1:-}" = stop ]; then stop_all; exit 0; fi

patch=$(python3 -c 'import json, sys
p = {"glass": True, "glassLive": True, "reserveSpace": False, "monitor": ""}
p.update(json.loads(sys.argv[1] or "{}"))
print(json.dumps(p))' "${EXTRA:-}")

stop_all
echo "$patch" | "$VM" run 'cd ~/quickdock/config && python3 -c "import json, sys
c = json.load(open(\"dock.default.json\"))
c.update(json.load(sys.stdin))
json.dump(c, open(\"dock.json.tmp\", \"w\"), indent=2)" && mv dock.json.tmp dock.json'
"$VM" run "cd ~; QUICKDOCK_GLASS_DEBUG=1 GLASS_SNAPSHOT_WAIT=${SNAP_WAIT:-3000} ${DOCK_ENV:-} setsid quickshell -p \$HOME/quickdock > ~/dock.log 2>&1 < /dev/null &"
sleep "${WAIT:-8}"
"$VM" run "quickshell ipc -p ~/quickdock call dock toggle $WIDGET"
sleep 2

before=$(dock_pid)
echo "dock PID before: ${before:-none}"
for r in $(seq "$ROUNDS"); do
    "$VM" run "for i in \$(seq $COUNT); do
            setsid foot --app-id=qdstress sleep 600 > /dev/null 2>&1 < /dev/null & echo \$! >> ~/stress.pids;
        done; true"
    sleep "$HOLD"
    mapped=$("$VM" run 'hyprctl clients -j | python3 -c "import json, sys
print(sum(c[\"class\"] == \"qdstress\" for c in json.load(sys.stdin)))"')
    if [ $((r % 2)) -eq 1 ]; then method=kill; else method=closewindow; fi
    close_windows "$method"
    sleep 2
    echo "round $r: $mapped windows mapped, closed by $method; dock PID $(dock_pid | tr '\n' ' ')"
done
sleep 2
after=$(dock_pid)
echo "dock PID after: ${after:-none}"
if "$VM" run 'timeout 5 hyprctl version >/dev/null'; then echo "Hyprland answers"; else echo "Hyprland DOES NOT answer"; fi
echo "invalid object lines:"
"$VM" run 'grep -c "invalid object" ~/dock.log; true'
echo "most captures per backdrop, and the last line of each:"
"$VM" run 'grep -o "glass captures: .*" ~/dock.log | python3 -c "import sys
most, last = {}, {}
for l in sys.stdin:
    name, n = l[16:].rsplit(\" \", 1)
    most[name] = max(most.get(name, 0), int(n)); last[name] = int(n)
for k in most: print(f\"  {k}: most {most[k]}, last {last[k]}\")"'

[ -n "${KEEP:-}" ] || stop_all
"$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|qrc|\.qml:[0-9]+" ~/dock.log | grep -v "widget failed"' || true
[ -n "$before" ] && [ "$before" = "$after" ]
