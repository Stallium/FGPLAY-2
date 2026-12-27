#!/bin/bash
# Rough A/B helper: installs an app on the simulator, auto-launches a game
# folder through the Debug fixture hook, lets it settle and reports the app's
# CPU use over a window. Simulator CPU is not device CPU; compare builds only.
# Usage: Scripts/dev/measure-sim-cpu.sh <App.app> <game-folder> [settle-s] [window-s]
set -uo pipefail
source "$(dirname "$0")/env.sh"
APP="${1:?App.app}"; GAME="${2:?game folder}"; SETTLE="${3:-20}"; WINDOW="${4:-15}"
UDID="${UDID:-$FGPLAY_PHONE_UDID}"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl terminate "$UDID" "$FGPLAY_BUNDLE_ID" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP" || exit 2
DC="$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" data)" || exit 2
F="$DC/Documents/RPGMR-Automation/$(basename "$GAME")"
mkdir -p "$(dirname "$F")"; rm -rf "$F"; cp -cR "$GAME" "$F" 2>/dev/null || cp -R "$GAME" "$F"
pid="$(SIMCTL_CHILD_RPGMR_IOS_FIXTURE_GAME_PATH="$F" xcrun simctl launch --terminate-running-process "$UDID" "$FGPLAY_BUNDLE_ID" | awk -F': ' '{print $2}')"
sleep "$SETTLE"
cpu_seconds() { ps -p "$pid" -o time= | awk -F'[:.]' '{ if (NF==4) print $1*3600+$2*60+$3+$4/100; else print $1*60+$2+$3/100 }'; }
a="$(cpu_seconds)"; sleep "$WINDOW"; b="$(cpu_seconds)"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")"
python3 -c "import sys; a,b,w=map(float,sys.argv[1:4]); print(f'build=$build game=$(basename "$GAME") cpu={(b-a)/w*100:.1f}% of one core over {w:.0f}s')" "$a" "$b" "$WINDOW"
xcrun simctl io "$UDID" screenshot "$FGPLAY_WORK/cpu-$build-$(date +%H%M%S).png" >/dev/null 2>&1
