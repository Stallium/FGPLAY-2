#!/bin/bash
# Engine smoke test: auto-launches a synthetic RGSS fixture through the Debug
# automation hook RPGMR_IOS_FIXTURE_GAME_PATH (no copyrighted assets).
# Usage: Scripts/dev/smoke-fixture-sim.sh [fixture-dir] [udid] [wait-seconds]
#   fixture-dir defaults to a freshly generated RGSS1Smoke (make-rgss-fixture.sh).
set -uo pipefail
source "$(dirname "$0")/env.sh"
GENERATED="$FGPLAY_WORK/fixtures/RGSS1Smoke"
FIXTURE="${1:-$GENERATED}"
UDID="${2:-$FGPLAY_PHONE_UDID}"
WAIT="${3:-12}"
OUT="$FGPLAY_WORK/fixture-smoke-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"
# Only the default synthetic fixture is generated; a real game folder (which
# may wrap the project one level down) is never written to.
if [[ "$FIXTURE" == "$GENERATED" && ! -f "$FIXTURE/Game.ini" ]]; then
  LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 "$FGPLAY_REPO/Scripts/ios-engine/make-rgss-fixture.sh" "$FIXTURE"
fi
[[ -d "$FIXTURE" ]] || { echo "Missing game folder: $FIXTURE" >&2; exit 2; }
DC="$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" data)" || exit 2
F="$DC/Documents/RPGMR-Automation/$(basename "$FIXTURE")"
mkdir -p "$(dirname "$F")"; rm -rf "$F"; cp -cR "$FIXTURE" "$F" 2>/dev/null || cp -R "$FIXTURE" "$F"
start="$(date '+%Y-%m-%d %H:%M:%S')"
SIMCTL_CHILD_RPGMR_IOS_FIXTURE_GAME_PATH="$F" \
  xcrun simctl launch --terminate-running-process "$UDID" "$FGPLAY_BUNDLE_ID" | tee "$OUT/launch.txt"
pid="$(awk -F': ' '{print $2}' "$OUT/launch.txt")"
sleep "$WAIT"
xcrun simctl io "$UDID" screenshot "$OUT/screenshot.png" >/dev/null 2>&1
if ps -p "$pid" >/dev/null 2>&1; then echo "ALIVE pid=$pid"; else echo "NOT RUNNING pid=$pid"; fi
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" app)/Info.plist")"
xcrun simctl spawn "$UDID" log show --start "$start" --style compact \
  --predicate "process == \"$EXE\"" > "$OUT/app-log.txt" 2>&1
echo "errors/faults: $(grep -cE '^\S+ \S+ (E|F) ' "$OUT/app-log.txt")  OUT=$OUT"
