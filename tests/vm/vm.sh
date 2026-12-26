#!/bin/bash
# The helper the suites in this folder use to reach the test VM (never your desktop).
#   tests/vm/vm.sh sync            copy this checkout to ~/quickdock on the VM; its config/dock.json stays
#   tests/vm/vm.sh run '<cmd>'     run a command inside the VM's Hyprland session
#   tests/vm/vm.sh shot <out.png>  screenshot the VM's screen
# QUICKDOCK_VM=<user@host> names the VM (needs an SSH key login).
# All calls share one SSH connection, which closes after 5 idle minutes: a call takes about 0.1 s instead of 0.4 s, and
# a suite makes 50 to 400 of them.
host=${QUICKDOCK_VM:?set it to user@host of the test VM}
ssh=(ssh -o ControlMaster=auto -o ControlPersist=300 -o "ControlPath=${XDG_RUNTIME_DIR:-$HOME/.ssh}/quickdock-vm-%C")
env='export XDG_RUNTIME_DIR=/run/user/$(id -u) WAYLAND_DISPLAY=wayland-1; export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr/ | head -1);'
case "$1" in
    sync)
        rsync -a --delete -e "${ssh[*]}" --exclude .git --exclude config/dock.json --exclude __pycache__ \
            "$(cd "$(dirname "$0")/../.." && pwd)/" "$host:quickdock/" || exit
        # Quickshell leaves a folder behind for every instance that was killed, and `quickshell ipc -p` looks through all
        # of them: with 900 of them each call took twice as long.
        "${ssh[@]}" "$host" 'cd "/run/user/$(id -u)/quickshell/by-pid" 2>/dev/null || exit 0
            for l in *; do
                [ -L "$l" ] && ! [ -e "/proc/$l" ] || continue
                d=$(readlink "$l"); case "$d" in */quickshell/by-id/?*) rm -rf "$d" "$l" ../by-shell/*/"${d##*/}";; esac
            done' ;;
    run) shift; "${ssh[@]}" "$host" "$env $*" ;;
    shot) "${ssh[@]}" "$host" "$env grim -" > "$2" ;;
    *) sed -n '2,8s/^# \?//p' "$0"; exit 2 ;;
esac
