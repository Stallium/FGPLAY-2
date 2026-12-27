#!/bin/bash
# Builds the iOS app for the simulator exactly like a delivery: private MRI
# 1.8/1.9/3.1 cores (Scripts/Support/isolated-mri-prototype/build.py, reused
# when present) and then Scripts/ios-engine/build-session-app.py, which applies
# session-app.patch to a frozen snapshot. Never modifies tracked files.
# Needs the native dependencies from Scripts/dev/build-ios-deps.sh (no OpenSSL).
#
# Usage: Scripts/dev/build-ios-sim.sh [build-number]   (default 59)
# Env:   CORE_DIR=<core dir> reuse a specific core; REBUILD_CORE=1 force a new one;
#        RUN_ID=<suffix> name the snapshot/output folders.
# Prints APP=<path to the packaged .app>.
set -euo pipefail
source "$(dirname "$0")/env.sh"
BUILD_NUMBER="${1:-59}"
RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)}"
# Cores built from the older dependencies link OpenSSL and are refused.
CORE_DIR="${CORE_DIR:-$FGPLAY_KEEP/core-sim-noopenssl-16}"
SNAPSHOT="$FGPLAY_WORK/session${BUILD_NUMBER}-${RUN_ID}-snapshot"
OUTPUT="$FGPLAY_WORK/session${BUILD_NUMBER}-${RUN_ID}-out"
cd "$FGPLAY_REPO"

if [[ "${REBUILD_CORE:-0}" == 1 ]]; then rm -rf "$CORE_DIR"; fi
t0=$(date +%s)
if [[ ! -f "$CORE_DIR/receipt.json" ]]; then
  # ABI3 profile required by build-bindings.py. A device core uses the same
  # options with --platform iphoneos.
  python3 Scripts/Support/isolated-mri-prototype/build.py \
    --dependencies-root "$FGPLAY_IOS_DEPS" --output "$CORE_DIR" \
    --platform iphonesimulator --ruby18-scheduler cooperative \
    --standard-streams private --signal-masks worker --signal-domain private \
    --time-context private --dynamic-loading disabled \
    > "$FGPLAY_WORK/logs/core-sim-$RUN_ID.log" 2>&1
fi
t1=$(date +%s)
echo "core: $CORE_DIR ($(( t1 - t0 ))s)"

python3 Scripts/ios-engine/build-session-app.py \
  --snapshot "$SNAPSHOT" --output "$OUTPUT" \
  --engine-artifacts "$FGPLAY_IOS_ENGINE" \
  --simulator-core "$CORE_DIR" --platform iphonesimulator \
  --bundle-identifier "$FGPLAY_BUNDLE_ID" --build-number "$BUILD_NUMBER" \
  2>&1 | tee "$FGPLAY_WORK/logs/session-build-$BUILD_NUMBER-$RUN_ID.log"
t2=$(date +%s)
echo "session build: $(( t2 - t1 ))s, total $(( t2 - t0 ))s"
APP="$(find "$OUTPUT/packaged/iphonesimulator" -maxdepth 1 -name '*.app' -print -quit)"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' -c 'Print :CFBundleVersion' "$APP/Info.plist"
echo "APP=$APP"
