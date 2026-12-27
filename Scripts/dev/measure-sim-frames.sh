#!/bin/bash
# Plays a game folder on the simulator through the Debug fixture hook and
# leaves its frame trace, screenshots, memory and CPU use in a folder.
# Compare builds with it; simulator timing is not device timing.
#
# Usage: Scripts/dev/measure-sim-frames.sh <label> <game-folder> [save-folder]
#   save-folder  copied over the save area every fixture game shares
# Env:  UDID, SEQUENCE (see runAutomationSequence in IOSGamePlayerView),
#       SECONDS_TO_RUN  seconds of play before the clean exit (default 60)
#       SPEED     fast-forward speed in thousandths (default 4000)
#       SHOTS     seconds after launch at which to take screenshots
#       TAIL      seconds of each speed to keep in the summary (default all)
#       OUT       output root (default $FGPLAY_WORK/frames)
#       EXTRA_ENV more variables for the app, as SIMCTL_CHILD_NAME=value
set -uo pipefail
source "$(dirname "$0")/env.sh"
LABEL="${1:?label}"; GAME="${2:?game folder}"; SAVES="${3:-}"
UDID="${UDID:-$FGPLAY_PHONE_UDID}"
RUN="${SECONDS_TO_RUN:-60}"
OUT="${OUT:-$FGPLAY_WORK/frames}/$LABEL"; rm -rf "$OUT"; mkdir -p "$OUT"
FIXTURE_GAME_ID="00000000-0000-4000-8000-000000000001"
DC="$(xcrun simctl get_app_container "$UDID" "$FGPLAY_BUNDLE_ID" data)" || exit 2
xcrun simctl terminate "$UDID" "$FGPLAY_BUNDLE_ID" >/dev/null 2>&1
COPY="$DC/Documents/RPGMR-Automation/$(basename "$GAME")"
mkdir -p "$(dirname "$COPY")"; rm -rf "$COPY"; cp -cR "$GAME" "$COPY" 2>/dev/null || cp -R "$GAME" "$COPY"
for area in "$DC/Documents/GameData" "$DC/Library/Application Support/GameData"; do
  rm -rf "${area:?}/$FIXTURE_GAME_ID"
done
if [[ -n "$SAVES" ]]; then
  mkdir -p "$DC/Documents/GameData/$FIXTURE_GAME_ID/UserData"
  cp -R "$SAVES"/. "$DC/Documents/GameData/$FIXTURE_GAME_ID/UserData/"
fi
env SIMCTL_CHILD_RPGMR_IOS_FIXTURE_GAME_PATH="$COPY" \
  SIMCTL_CHILD_RPGMR_FRAME_TRACE_LIMIT=24000 \
  SIMCTL_CHILD_RPGMR_IOS_AUTOMATION_SEQUENCE="${SEQUENCE:-wait:5}" \
  SIMCTL_CHILD_RPGMR_IOS_AUTOMATION_EXIT_AFTER_SECONDS=1 ${EXTRA_ENV:-} \
  xcrun simctl launch --console-pty --terminate-running-process "$UDID" "$FGPLAY_BUNDLE_ID" \
    -ios.fastForward.speed "${SPEED:-4000}" ${APP_ARGS:-} > "$OUT/console.log" 2>&1 &
CONSOLE=$!
started=$(date +%s); PID=""
while [[ -z "$PID" ]] && (( $(date +%s) - started < 30 )); do
  sleep 1
  PID="$(pgrep -n -f "$UDID/data/Containers/Bundle/Application/.*/FGplay 2.app/FGplay 2")"
done
elapsed=$(( $(date +%s) - started ))
for t in ${SHOTS:-20 40} "$RUN"; do
  (( t > elapsed )) && sleep $(( t - elapsed )); elapsed=$t
  xcrun simctl io "$UDID" screenshot "$OUT/t$(printf '%03d' "$t").png" >/dev/null 2>&1
  footprint "$PID" 2>/dev/null | grep -m1 -oE "Footprint: [0-9.]+ [KMG]B" | sed "s/^/${t}s /" >> "$OUT/memory.txt"
  echo "${t}s cpu-time $(ps -p "$PID" -o time= 2>/dev/null)" >> "$OUT/cpu.txt"
done
for _ in $(seq 1 40); do
  grep -q "RPGMR_AUTOMATION_EXIT_BEGIN" "$OUT/console.log" && break; sleep 1
done
sleep 4
TRACE="$(find "$DC/Library/Application Support/GameData" -name frame-pacing.csv -newer "$OUT/console.log" -print -quit 2>/dev/null)"
[[ -z "$TRACE" ]] && TRACE="$(find "$DC/Library/Application Support/GameData" -name frame-pacing.csv -print -quit)"
[[ -n "$TRACE" ]] && cp "$TRACE" "$OUT/frame-pacing.csv"
xcrun simctl terminate "$UDID" "$FGPLAY_BUNDLE_ID" >/dev/null 2>&1
kill "$CONSOLE" 2>/dev/null
cat "$OUT/memory.txt" 2>/dev/null
[[ -f "$OUT/frame-pacing.csv" ]] && python3 "$(dirname "$0")/analyze-frame-trace.py" ${TAIL:+--tail "$TAIL"} "$OUT/frame-pacing.csv"
echo "OUT=$OUT"
