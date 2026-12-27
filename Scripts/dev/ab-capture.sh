#!/bin/bash
# A/B capture for comparing two builds on the same games: launches each game
# through the Debug fixture hook (a fresh copy every time), plays the same
# input sequence and saves screenshots at fixed times plus the app log.
# Run it once with the old build installed and once with the new one, then
# compare the two folders side by side.
#
# Usage: Scripts/dev/ab-capture.sh <label> [udid] [game-folder...]
#   label        folder name for this run, e.g. A-before or B-after
#   game-folder  defaults to the test games in ~/FGplay-TestGames
# Env:  AB_SEQUENCE   input steps (see runAutomationSequence in IOSGamePlayerView)
#       AB_SHOTS      seconds after launch at which to take screenshots
#       AB_OUT        output root (default $FGPLAY_KEEP/ab)
#       AB_CLEAN=1    empty the save area shared by every fixture game before
#                     each launch (fixtures all use the same placeholder game id,
#                     so one game's saves are otherwise seen by the next)
set -uo pipefail
source "$(dirname "$0")/env.sh"
LABEL="${1:?label}"; shift
UDID="${1:-$FGPLAY_PHONE_UDID}"; [[ $# -gt 0 ]] && shift
GAMES=("$@")
if [[ ${#GAMES[@]} -eq 0 ]]; then
  for name in "Pokemon Z V2.18" "Pokemon Anil" "Relict" "NovaV2.0" "Realidea V4.1" \
              "Pokemon Africanvs" "Aventura Generica A" "Aventura Generica B" \
              "Live18" "Live19" "Live31" "RGSS2Smoke" "RGSS3Smoke"; do
    GAMES+=("$HOME/FGplay-TestGames/$name")
  done
fi
SEQUENCE="${AB_SEQUENCE:-wait:5,actionA,wait:4,actionA,wait:4,actionA*3,wait:3,actionA*6,wait:2,down*2,right*2,actionB,wait:2,menu}"
SHOTS="${AB_SHOTS:-6 12 18 24 30 36}"
OUT="${AB_OUT:-$FGPLAY_KEEP/ab}/$LABEL"; mkdir -p "$OUT"
FIXTURE_GAME_ID="00000000-0000-4000-8000-000000000001"
DC="$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" data)" || exit 2
APPDIR="$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" app)" || exit 2
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APPDIR/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APPDIR/Info.plist")"
echo "build $BUILD -> $OUT"
for game in "${GAMES[@]}"; do
  [[ -d "$game" ]] || { echo "skip (missing): $game"; continue; }
  name="$(basename "$game")"; dir="$OUT/${name// /_}"; rm -rf "$dir"; mkdir -p "$dir"
  copy="$DC/Documents/RPGMR-Automation/$name"
  mkdir -p "$(dirname "$copy")"; rm -rf "$copy"; cp -cR "$game" "$copy" 2>/dev/null || cp -R "$game" "$copy"
  if [[ "${AB_CLEAN:-0}" == 1 ]]; then
    xcrun simctl terminate "$UDID" "$FGPLAY_BUNDLE_ID" >/dev/null 2>&1
    rm -rf "$DC/Documents/GameData/$FIXTURE_GAME_ID" "$DC/Library/Application Support/GameData/$FIXTURE_GAME_ID"
  fi
  start="$(date '+%Y-%m-%d %H:%M:%S')"
  SIMCTL_CHILD_RPGMR_IOS_FIXTURE_GAME_PATH="$copy" \
  SIMCTL_CHILD_RPGMR_IOS_AUTOMATION_SEQUENCE="$SEQUENCE" \
    xcrun simctl launch --terminate-running-process "$UDID" "$FGPLAY_BUNDLE_ID" > "$dir/launch.txt"
  pid="$(awk -F': ' '{print $2}' "$dir/launch.txt")"
  elapsed=0
  for t in $SHOTS; do
    sleep $(( t - elapsed )); elapsed=$t
    xcrun simctl io "$UDID" screenshot "$dir/t$(printf '%02d' "$t").png" >/dev/null 2>&1
  done
  alive=no; ps -p "$pid" >/dev/null 2>&1 && alive=yes
  xcrun simctl terminate "$UDID" "$FGPLAY_BUNDLE_ID" >/dev/null 2>&1
  xcrun simctl spawn "$UDID" log show --start "$start" --style compact \
    --predicate "process == \"$EXE\"" > "$dir/app-log.txt" 2>&1
  ruby_errors="$(grep -ciE 'NoMethodError|NameError|TypeError|ArgumentError|SyntaxError|RuntimeError|Exception' "$dir/app-log.txt")"
  printf '%-22s alive=%s ruby-error-lines=%s\n' "$name" "$alive" "$ruby_errors" | tee -a "$OUT/summary.txt"
done
