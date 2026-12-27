#!/bin/bash
# Builds FGplay 2's iOS native dependencies (Ruby 1.8/1.9/3.1, SDL, OpenAL,
# FluidSynth, ANGLE...) with Scripts/ios-engine/bootstrap-native-deps.sh into
# FGplay 2's own folders: sources and objects in $FGPLAY_IOS_ENGINE_WORK, the
# artifacts the app links in $FGPLAY_IOS_ENGINE. No OpenSSL is built or linked.
# The first run downloads every source and takes a long while.
#
# Usage: Scripts/dev/build-ios-deps.sh [all|simulator|device] [bootstrap options...]
set -euo pipefail
source "$(dirname "$0")/env.sh"
PLATFORM="${1:-all}"; [[ $# -gt 0 ]] && shift
STAMP="$(date +%Y%m%d-%H%M%S)"
LOG="$FGPLAY_WORK/logs/ios-deps-$PLATFORM-$STAMP.log"
echo "work=$FGPLAY_IOS_ENGINE_WORK artifacts=$FGPLAY_IOS_ENGINE log=$LOG"
RPGMR_IOS_ENGINE_WORKDIR="$FGPLAY_IOS_ENGINE_WORK" RPGMR_IOS_ENGINE_ARTIFACTS="$FGPLAY_IOS_ENGINE" \
  "$FGPLAY_REPO/Scripts/ios-engine/bootstrap-native-deps.sh" --platform "$PLATFORM" "$@" 2>&1 | tee "$LOG"
