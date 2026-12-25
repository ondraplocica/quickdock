#!/bin/bash
# Bar screenshot on the test VM (never on your desktop). Run it on the desktop after `tests/vm/vm.sh sync`.
#   tests/vm/bar-shots.sh STYLE POSITION OUT.png
# Writes the VM's ~/quickdock/config/dock.json (config/dock.default.json with glass on and that style and position),
# starts the dock, waits, saves a shot of the strip along the bar's screen edge to OUT.png and stops the dock.
#   tests/vm/bar-shots.sh stop      stops a dock left running with KEEP=1
# Environment:
#   VM=<helper>     the test-VM helper (`run '<cmd>'` inside the VM's Hyprland session); default vm.sh here
#   EXTRA='<json>'  merged into dock.json last, e.g. '{"glass": false, "scale": 0.8}'
#   DOCK_ENV='K=V'  environment for the dock, e.g. QUICKDOCK_GLASS_NEUTRAL=1
#   WAIT=6          seconds between start and shot
#   GEOM='x,y wxh'  shot region (default: a 160 px strip along the bar's edge)
#   KEEP=1          leave the dock running
# The dock's log is ~/dock.log on the VM; the script prints its error lines (none means "log clean").
set -euo pipefail
VM=${VM:-$(dirname "$0")/vm.sh}

stop_dock() {
    "$VM" run 'quickshell ipc -p ~/quickdock call dock closeAll >/dev/null 2>&1; sleep 1.5;
        for p in $(pgrep -x quickshell); do
            tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $HOME/quickdock $" && kill $p;
        done; true'
}
log_check() {
    "$VM" run 'grep -E "ReferenceError|TypeError|Cannot|Unable|qrc|\.qml:[0-9]+" ~/dock.log | grep -v "widget failed"' || true
}

if [ "${1:-}" = stop ]; then stop_dock; log_check; exit 0; fi
[ $# -eq 3 ] || { sed -n 2,14p "$0"; exit 2; }
style=$1 pos=$2 out=$3

patch=$(python3 -c 'import json, sys
p = {"glass": True, "style": sys.argv[1], "position": sys.argv[2], "monitor": ""}
p.update(json.loads(sys.argv[3] or "{}"))
print(json.dumps(p))' "$style" "$pos" "${EXTRA:-}")

stop_dock
echo "$patch" | "$VM" run 'cd ~/quickdock/config && python3 -c "import json, sys
c = json.load(open(\"dock.default.json\"))
c.update(json.load(sys.stdin))
json.dump(c, open(\"dock.json.tmp\", \"w\"), indent=2)" && mv dock.json.tmp dock.json'
"$VM" run "cd ~; ${DOCK_ENV:-} setsid quickshell -p \$HOME/quickdock > ~/dock.log 2>&1 < /dev/null &"
sleep "${WAIT:-6}"

geom=${GEOM:-$("$VM" run 'hyprctl monitors -j' | python3 -c 'import json, sys
m = json.load(sys.stdin)[0]
w, h = round(m["width"] / m["scale"]), round(m["height"] / m["scale"])  # grim -g takes logical pixels
print(f"0,0 {w}x160" if sys.argv[1] == "top" else f"0,{h - 160} {w}x160")' "$pos")}
"$VM" run "timeout 60 grim -g '$geom' -" > "$out"
echo "shot $out ($geom)"

[ -n "${KEEP:-}" ] || stop_dock
log_check
