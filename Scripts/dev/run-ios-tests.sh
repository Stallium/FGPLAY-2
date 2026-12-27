#!/bin/bash
# iOS Foundation XCTest suite on a simulator (Scripts/run_ios_foundation_tests.sh
# snapshots the repo and regenerates the project from project.yml).
# Usage: Scripts/dev/run-ios-tests.sh [simulator-udid] [extra xcodebuild args...]
set -uo pipefail
source "$(dirname "$0")/env.sh"
UDID="${1:-$FGPLAY_PHONE_UDID}"; shift || true
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$FGPLAY_WORK/tmp" "$FGPLAY_WORK/ios-tests"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
start=$(date +%s)
TMPDIR="$FGPLAY_WORK/tmp" RPGMR_TEST_RESULTS_ROOT="$FGPLAY_WORK/ios-tests" \
RPGMR_IOS_TEST_DESTINATION="platform=iOS Simulator,id=$UDID" \
  "$FGPLAY_REPO/Scripts/run_ios_foundation_tests.sh" "$@" > "$FGPLAY_WORK/logs/ios-tests-$STAMP.log" 2>&1
status=$?
echo "exit=$status elapsed=$(( $(date +%s) - start ))s log=$FGPLAY_WORK/logs/ios-tests-$STAMP.log"
latest="$(ls -td "$FGPLAY_WORK"/ios-tests/*/ 2>/dev/null | head -1)"
[[ -n "$latest" && -f "$latest/summary.json" ]] && python3 "$(dirname "$0")/xcresult_summary.py" "$latest/summary.json"
exit "$status"
