#!/bin/bash
# Draws Hither's windows in the given languages (default: the longest ones,
# plus right-to-left, tall and wide scripts) into scratch/windows/<code>/, to
# look for clipped or badly wrapped text after changing wording or layout.
# Needs a Debug build in scratch/DerivedData.
#
#   scripts/render-windows.sh [code ...]
set -euo pipefail
cd "$(dirname "$0")/.."
app=scratch/DerivedData/Build/Products/Debug/Hither.app/Contents/MacOS/Hither
[[ $# -gt 0 ]] || set -- de fi hu el ru ta ar he th ja
home=$PWD/scratch/windows/.home
for code in "$@"; do
    out=$PWD/scratch/windows/$code
    mkdir -p "$out" "$home"
    HITHER_HOME=$home "$app" -AppleLanguages "($code)" --render-windows "$out"
    echo "$code: $(ls "$out" | wc -l | tr -d ' ') windows in $out"
done
