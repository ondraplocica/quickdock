#!/bin/sh
# Open the quickdock settings window as its own process:  open-builder.sh [page]   (default: general)
#   page: general | bar | quick | theme | extensions | accounts | a widget id (opens its settings)   ("qs" = quick)
# Works even if the running dock's own `ipc call dock config` does not.
page="${1:-general}"
case "$page" in *[!a-z0-9_:-]*|"") echo "usage: $0 [general|bar|quick|theme|extensions|accounts|<widget id>]" >&2; exit 2;; esac
dir="$(cd "$(dirname "$0")/.." && pwd)"
BUILDER="$page" setsid -f quickshell -p "$dir/builders.qml" >/dev/null 2>&1
