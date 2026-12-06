#!/bin/sh
# Compile every core/glass/*.frag to <name>.frag.qsb next to it. Run after changing a shader and commit both files.
# qsb: $QSB, else /usr/lib64/qt6/bin/qsb, else qsb on PATH. Stops at the first failure.
set -e
dir="$(cd "$(dirname "$0")/.." && pwd)"
qsb="${QSB:-}"
if [ -z "$qsb" ]; then
    if [ -x /usr/lib64/qt6/bin/qsb ]; then qsb=/usr/lib64/qt6/bin/qsb
    elif command -v qsb >/dev/null 2>&1; then qsb=qsb
    else echo "build-shaders: qsb not found (set QSB)" >&2; exit 1
    fi
fi
found=0
for f in "$dir"/core/glass/*.frag; do
    [ -e "$f" ] || continue
    found=1
    "$qsb" --qt6 -o "$f.qsb" "$f" || { echo "build-shaders: failed: $f" >&2; exit 1; }
done
[ "$found" = 1 ] || { echo "build-shaders: no shaders in core/glass" >&2; exit 1; }
