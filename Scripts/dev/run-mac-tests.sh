#!/bin/bash
# macOS hermetic XCTest suite (Scripts/run_hermetic_tests.sh). Needs current
# helpers in BuildArtifacts/MKXP (Scripts/build_mkxp_helpers.sh) unless
# HELPERS=skip, which passes RPGMR_SKIP_HELPER_EMBED=1 (compile-only embed).
# Usage: [HELPERS=embed|skip] Scripts/dev/run-mac-tests.sh [extra xcodebuild args...]
set -uo pipefail
source "$(dirname "$0")/env.sh"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
EXTRA=(); [[ "${HELPERS:-embed}" == "skip" ]] && EXTRA=(RPGMR_SKIP_HELPER_EMBED=1)
mkdir -p "$FGPLAY_WORK/tmp" "$FGPLAY_WORK/mac-tests"
start=$(date +%s)
TMPDIR="$FGPLAY_WORK/tmp" RPGMR_TEST_RESULTS_ROOT="$FGPLAY_WORK/mac-tests" \
  "$FGPLAY_REPO/Scripts/run_hermetic_tests.sh" ${EXTRA[@]+"${EXTRA[@]}"} "$@" \
  > "$FGPLAY_WORK/logs/mac-tests-$STAMP.log" 2>&1
status=$?
echo "exit=$status elapsed=$(( $(date +%s) - start ))s log=$FGPLAY_WORK/logs/mac-tests-$STAMP.log"
latest="$(ls -td "$FGPLAY_WORK"/mac-tests/*/ 2>/dev/null | head -1)"
[[ -n "$latest" && -f "$latest/summary.json" ]] && python3 "$(dirname "$0")/xcresult_summary.py" "$latest/summary.json"
exit "$status"
