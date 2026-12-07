#!/bin/zsh
# End-to-end test of an installed Hither on this Mac, with a real Magic
# Keyboard paired here. It drives the app through its URL scheme exactly as
# a person would (hither://release, hither://pull) and checks the result
# with system_profiler, independent of the app.
#
#   Tests/Functional/functional-test.sh [cycles]
#
# Keep using the keyboard lightly (tap Shift now and then) so it stays
# awake: a Magic Keyboard only answers while awake. The built-in keyboard
# and trackpad keep working throughout. Default 3 release/pull cycles.
#
# Checks: the bundle is menu-bar only and signed, with its helper; the app
# runs from /Applications; release forgets the
# keyboard within seconds; pull pairs and connects it again, timed; a pull
# when it's already here changes nothing; an old self-installed copy moves
# itself to Applications and is deleted; the log records every step.
set -u
CYCLES=${1:-3}
BID=com.wwarby.hither
APP=/Applications/Hither.app
[[ -d $APP ]] || APP=$HOME/Applications/Hither.app
OUT=${0:A:h:h:h}/scratch/functional
mkdir -p $OUT
LOG="$HOME/Library/Logs/Hither/Hither.log"

fails=0
pass() { print "PASS $1" }
fail() { print "FAIL $1"; fails=$((fails + 1)) }

# Address of the managed keyboard, from the app's own settings.
KB=${KEYBOARD:-$(defaults export $BID - 2>/dev/null | python3 -c '
import sys, json, plistlib
try:
    s = json.loads(plistlib.loads(sys.stdin.buffer.read())["settings.v1"])
    print(next(d["address"] for d in s["devices"] if d["kind"] == "keyboard"))
except Exception:
    pass')}
[[ -n $KB ]] || { print "No keyboard in Hither's settings. Pair the Magic Keyboard with this Mac and pick it in Devices first."; exit 1 }
print "keyboard $KB"

# paired+connected / paired / none, straight from system_profiler.
kb_state() {
  system_profiler SPBluetoothDataType -json 2>/dev/null | python3 -c '
import sys, json
kb = sys.argv[1].replace("-", ":").upper()
data = json.load(sys.stdin)["SPBluetoothDataType"][0]
for key, state in (("device_connected", "connected"), ("device_not_connected", "paired")):
    for entry in data.get(key, []) or []:
        for name, d in entry.items():
            if d.get("device_address", "").upper() == kb:
                print(state); sys.exit()
print("none")' $KB
}

wait_state() {  # want timeout -> seconds taken, or fails
  local deadline=$((SECONDS + $2)) start=$EPOCHREALTIME
  while (( SECONDS < deadline )); do
    [[ $(kb_state) == $1 ]] && { printf '%.1f' $((EPOCHREALTIME - start)); return 0 }
    sleep 0.25
  done
  return 1
}

# 1. The bundle
plutil -extract LSUIElement raw "$APP/Contents/Info.plist" 2>/dev/null | grep -q true && pass "menu bar only (LSUIElement)" || fail "menu bar only (LSUIElement)"
[[ -x "$APP/Contents/MacOS/hither-bt" ]] && pass "helper embedded" || fail "helper embedded"
codesign --verify --deep --strict "$APP" 2>/dev/null && pass "signature valid" || fail "signature valid"
[[ ! -e /Applications/Hither.app ]] && pass "nothing in /Applications" || fail "nothing in /Applications"
pgrep -f "$APP/Contents/MacOS/Hither" >/dev/null || { open -g "$APP"; sleep 3 }
pgrep -f "$APP/Contents/MacOS/Hither" >/dev/null && pass "running from Applications" || fail "running from Applications"

# 2. Start from here
if [[ $(kb_state) != connected ]]; then
  open -g "hither://pull"
  wait_state connected 60 >/dev/null || { fail "keyboard here to start with"; exit 1 }
fi
pass "keyboard connected here"

# 3. Release and pull, timed
for i in $(seq 1 $CYCLES); do
  open -g "hither://release"
  if t=$(wait_state none 10); then pass "cycle $i: release forgot the keyboard in $t s"; else fail "cycle $i: release"; fi
  print "  tap Shift on the Magic Keyboard…"
  open -g "hither://pull"
  if t=$(wait_state connected 60); then pass "cycle $i: pull connected it in $t s"; else fail "cycle $i: pull within 60 s"; fi
  sleep 2
done

# 4. Pull when it's already here does nothing
open -g "hither://pull"; sleep 3
[[ $(kb_state) == connected ]] && pass "pull when already here leaves it alone" || fail "pull when already here"

# 5. Moving across: an old self-installed copy (in a scratch "Application
#    Support") moves itself to a scratch "Applications", and the new copy
#    deletes the old one.
osascript -e "tell application id \"$BID\" to quit" >/dev/null 2>&1; sleep 2
TMPHOME=$(mktemp -d); TMPAPPS=$(mktemp -d)
ditto "$APP" "$TMPHOME/Hither.app"
open -g --env HITHER_HOME=$TMPHOME --env HITHER_APPLICATIONS=$TMPAPPS "$TMPHOME/Hither.app"
for _ in {1..60}; do [[ -d $TMPAPPS/Hither.app && ! -d $TMPHOME/Hither.app ]] && break; sleep 0.25; done
sleep 2
[[ -d $TMPAPPS/Hither.app ]] && pass "an old copy moves itself to Applications" || fail "an old copy moves itself to Applications"
[[ ! -d $TMPHOME/Hither.app ]] && pass "the new copy deletes the old one" || fail "the new copy deletes the old one"
pgrep -f "$TMPAPPS/Hither.app/Contents/MacOS/Hither" >/dev/null && pass "the moved copy is running" || fail "the moved copy is running"
pkill -f "$TMPAPPS/Hither.app/Contents/MacOS/Hither" 2>/dev/null; sleep 1
rm -rf $TMPHOME $TMPAPPS
open -g "$APP"; sleep 3 }
pgrep -f "$APP/Contents/MacOS/Hither" >/dev/null && pass "running from Applications" || fail "running from Applications"

# 2. Start from here
if [[ $(kb_state) != connected ]]; then
  open -g "hither://pull"
  wait_state connected 60 >/dev/null || { fail "keyboard here to start with"; exit 1 }
fi
pass "keyboard connected here"

# 3. Release and pull, timed
for i in $(seq 1 $CYCLES); do
  open -g "hither://release"
  if t=$(wait_state none 10); then pass "cycle $i: release forgot the keyboard in $t s"; else fail "cycle $i: release"; fi
  print "  tap Shift on the Magic Keyboard…"
  open -g "hither://pull"
  if t=$(wait_state connected 60); then pass "cycle $i: pull connected it in $t s"; else fail "cycle $i: pull within 60 s"; fi
  sleep 2
done

# 4. Pull when it's already here does nothing
open -g "hither://pull"; sleep 3
[[ $(kb_state) == connected ]] && pass "pull when already here leaves it alone" || fail "pull when already here"

# 5. Self-install: a copy opened from elsewhere installs into a scratch home and quits
osascript -e "tell application id \"$BID\" to quit" >/dev/null 2>&1; sleep 2
TMPHOME=$(mktemp -d); STAGE=$(mktemp -d)
ditto "$APP" "$STAGE/Hither.app"
open -g --env HITHER_HOME=$TMPHOME "$STAGE/Hither.app"
for _ in {1..40}; do [[ -d $TMPHOME/Hither.app ]] && break; sleep 0.25; done
sleep 2
[[ -d $TMPHOME/Hither.app ]] && pass "a copy opened elsewhere installs itself" || fail "a copy opened elsewhere installs itself"
pgrep -f "$STAGE/Hither.app/Contents/MacOS/Hither" >/dev/null && fail "the opened copy quits" || pass "the opened copy quits"
pkill -f "$TMPHOME/Hither.app/Contents/MacOS/Hither" 2>/dev/null; sleep 1
rm -rf $TMPHOME $STAGE
open -g "$APP"; sleep 3
[[ $(kb_state) == connected ]] && pass "keyboard still here after restarting the app" || fail "keyboard still here after restarting the app"

# 6. The log
grep -q "pull Keyboard" "$LOG" && grep -q "released" "$LOG" && pass "log records pulls and releases" || fail "log records pulls and releases"
tail -n 40 "$LOG" > $OUT/hither-tail.log

print "\n$fails failure(s)"
exit $fails
