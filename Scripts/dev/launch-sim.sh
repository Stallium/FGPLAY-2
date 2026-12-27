#!/bin/bash
# Installs a packaged simulator app over the existing one (the data container
# is kept), launches it, takes a screenshot and collects the app log.
# Usage: Scripts/dev/launch-sim.sh <path/to/App.app> [udid] [wait-seconds]
set -uo pipefail
source "$(dirname "$0")/env.sh"
APP="${1:?path to .app}"
UDID="${2:-$FGPLAY_PHONE_UDID}"
WAIT="${3:-8}"
BID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
OUT="$FGPLAY_WORK/launch-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP" || exit 2
before="$(date '+%Y-%m-%d %H:%M:%S')"
xcrun simctl launch "$UDID" "$BID" ${LAUNCH_ARGS:-} | tee "$OUT/launch.txt"
pid="$(awk -F': ' '{print $2}' "$OUT/launch.txt")"
sleep "$WAIT"
xcrun simctl io "$UDID" screenshot "$OUT/screenshot.png" >/dev/null 2>&1
if ps -p "$pid" >/dev/null 2>&1; then echo "ALIVE pid=$pid" | tee "$OUT/status.txt"; else echo "NOT RUNNING pid=$pid" | tee "$OUT/status.txt"; fi
xcrun simctl spawn "$UDID" log show --start "$before" --style compact \
  --predicate "process == \"$EXE\"" > "$OUT/app-log.txt" 2>&1
echo "errors/faults: $(grep -cE '^\S+ \S+ (E|F) ' "$OUT/app-log.txt")"
echo "OUT=$OUT"
