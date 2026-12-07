#!/bin/zsh
# Installs a built Hither.app (or the app inside a release dmg or zip) and launches
# it. Hither lives in ~/Library/Application Support/Hither, not
# /Applications: opened from anywhere else it moves itself there, so this
# just quits any running copy and opens the new one.
#
#   scripts/install.sh scratch/release/Hither.dmg
#   scripts/install.sh scratch/release/Hither.zip
#   scripts/install.sh path/to/Hither.app
set -euo pipefail
SRC=${1:?usage: scripts/install.sh <Hither.dmg|Hither.zip|Hither.app>}
SRC=${SRC:A}
TMP=""
cleanup() { [[ -n $TMP ]] && rm -rf $TMP || true }
trap cleanup EXIT

if [[ $SRC == *.dmg ]]; then
  TMP=$(mktemp -d)
  hdiutil attach -nobrowse -readonly -mountpoint $TMP/mnt $SRC -quiet
  ditto $TMP/mnt/Hither.app $TMP/Hither.app
  hdiutil detach $TMP/mnt -quiet
  APP=$TMP/Hither.app
elif [[ $SRC == *.zip ]]; then
  TMP=$(mktemp -d)
  ditto -x -k $SRC $TMP
  APP=$TMP/Hither.app
else
  APP=$SRC
fi
[[ -d $APP ]] || { echo "no Hither.app at $APP" >&2; exit 1; }

if pgrep -xq Hither; then
  osascript -e 'tell application id "com.wwarby.hither" to quit' || pkill -TERM -x Hither || true
  for _ in {1..20}; do pgrep -xq Hither || break; sleep 0.25; done
fi

# Copy to a neutral place first: the app relocates itself from there.
STAGE=$(mktemp -d)/Hither.app
ditto $APP $STAGE
open $STAGE
DEST="$HOME/Library/Application Support/Hither/Hither.app"
for _ in {1..40}; do [[ -d $DEST ]] && pgrep -xq Hither && break; sleep 0.25; done
print "Installed $(defaults read "$DEST/Contents/Info" CFBundleShortVersionString) to $DEST"
