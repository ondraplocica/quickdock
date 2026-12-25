#!/bin/bash
# Dropdown screenshot on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/drop-shot.sh WIDGET[,WIDGET...] OUT.png
# Writes the VM's ~/quickdock/config/dock.json (config/dock.default.json with glass on), starts the dock, waits,
# toggles each listed widget's dropdown in turn (GAP seconds apart), waits AFTER seconds, saves a shot of the lower
# part of the screen (upper part for a top bar) to OUT.png and stops the dock.
#   tests/vm/drop-shot.sh stop      stops a dock (and wallpaper) left running with KEEP=1
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default vm.sh here
#   EXTRA='<json>'  merged into dock.json last, e.g. '{"glass": false, "dropdownScale": 0.8}'
#   DOCK_ENV='K=V'  environment for the dock, e.g. QUICKDOCK_GLASS_NEUTRAL=1
#   SNAP_WAIT=3000  ms the dock waits for a dropdown's snapshot before the plain fill (QUICKDOCK_GLASS_SNAPSHOT_WAIT;
#                   the dock's own 150 ms is too short for the VM's software rendering)
#   WALL=<path>     an image (path on the VM) on the wallpaper layer (tests/vm/wall-layer, from `vm.sh sync`), also
#                   used as the dock's wallpaper
#   WAIT=6          seconds between start and the first toggle
#   GAP=0.3         seconds between toggles
#   AFTER=3         seconds between the last toggle and the shot (software rendering takes about a second per frame)
#   GEOM='x,y wxh'  shot region (default: the 1000 px along the bar's screen edge)
#   KEEP=1          leave the dock (and wallpaper) running
#   REUSE=1         use the dock that is running (KEEP=1 before): no config change, no restart
# The dock's log is ~/dock.log on the VM; the script prints its error lines (none means "log clean").
set -euo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}

# kills the quickshell processes whose command line ends in "-p <dir>"
kill_shell() {
    "$VM" run "for p in \$(pgrep -x quickshell); do
            tr '\\0' ' ' < /proc/\$p/cmdline | grep -q -- \"-p \$HOME/$1 \$\" && kill \$p;
        done; true"
}
stop_dock() {
    "$VM" run 'quickshell ipc -p ~/quickdock call dock closeAll >/dev/null 2>&1; sleep 1.5' || true
    kill_shell quickdock
    kill_shell quickdock/tests/vm/wall-layer
}
log_check() {
    "$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|qrc|\.qml:[0-9]+" ~/dock.log | grep -v "widget failed"' || true
}

if [ "${1:-}" = stop ]; then stop_dock; log_check; exit 0; fi
[ $# -eq 2 ] || { sed -n 2,22p "$0"; exit 2; }
widgets=$1 out=$2

if [ -z "${REUSE:-}" ]; then
    patch=$(python3 -c 'import json, sys
p = {"glass": True, "monitor": ""}
if sys.argv[1]: p["glassWallpaper"] = sys.argv[1]
p.update(json.loads(sys.argv[2] or "{}"))
print(json.dumps(p))' "${WALL:-}" "${EXTRA:-}")

    stop_dock
    echo "$patch" | "$VM" run 'cd ~/quickdock/config && python3 -c "import json, sys
c = json.load(open(\"dock.default.json\"))
c.update(json.load(sys.stdin))
json.dump(c, open(\"dock.json.tmp\", \"w\"), indent=2)" && mv dock.json.tmp dock.json'
    if [ -n "${WALL:-}" ]; then
        "$VM" run "cd ~; WALL='$WALL' \
            setsid quickshell -p \$HOME/quickdock/tests/vm/wall-layer > ~/wall.log 2>&1 < /dev/null &"
    fi
    "$VM" run "cd ~; QUICKDOCK_GLASS_SNAPSHOT_WAIT=${SNAP_WAIT:-3000} ${DOCK_ENV:-} \
        setsid quickshell -p \$HOME/quickdock > ~/dock.log 2>&1 < /dev/null &"
    sleep "${WAIT:-6}"
fi

# each toggle goes out GAP seconds after the one before, without waiting for it (an ipc call takes about half a
# second on the VM)
"$VM" run "for w in $(echo "$widgets" | tr , ' '); do
        quickshell ipc -p ~/quickdock call dock toggle \$w & sleep ${GAP:-0.3};
    done; wait"
sleep "${AFTER:-3}"

pos=$("$VM" run 'python3 -c "import json; print(json.load(open(\"$HOME/quickdock/config/dock.json\")).get(\"position\", \"bottom\"))"')
geom=${GEOM:-$("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)[0]
w, h = round(m["width"] / m["scale"]), round(m["height"] / m["scale"])  # grim -g takes logical pixels
print(f"0,0 {w}x1000" if sys.argv[1] == "top" else f"0,{h - 1000} {w}x1000")' "$pos")}
"$VM" run "timeout 90 grim -g '$geom' -" > "$out"
echo "shot $out ($geom)"

[ -n "${KEEP:-}" ] || stop_dock
log_check
