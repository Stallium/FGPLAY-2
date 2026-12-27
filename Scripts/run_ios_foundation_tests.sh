#!/bin/bash
# Hostless UIKit/Foundation tests: no native engine bootstrap and no user library.
set -uo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
work_root="$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-ios-foundation.XXXXXX")"
source_root="$work_root/SourceSnapshot"
results_parent="${RPGMR_TEST_RESULTS_ROOT:-${TMPDIR:-/tmp}/RPGMakerRunner-iOS-TestResults}"
results_root="$results_parent/$(date -u '+%Y%m%dT%H%M%SZ')-$$"
mkdir -p "$source_root" "$results_root"
cleanup() {
    if [[ "${RPGMR_KEEP_TEST_SANDBOX:-0}" != "1" ]]; then
        rm -rf "$work_root"
    else
        echo "Test sandbox retained: $work_root"
    fi
    echo "Persistent test results: $results_root"
}
trap cleanup EXIT
for directory in Sources Tests Scripts Patches Resources MacResources Licenses IOSResources FGplay.xcodeproj ThirdParty/libarchive ThirdParty/xz ThirdParty/mkxp-z ThirdParty/mkxp-z-apple-mobile; do
    mkdir -p "$source_root/$directory"
    /usr/bin/rsync -a --exclude '.git' --exclude 'xcuserdata' \
        "$repo_root/$directory/" "$source_root/$directory/" || exit 2
done
cp -p "$repo_root/project.yml" "$source_root/project.yml" || exit 2
cp -p "$repo_root/THIRD_PARTY_NOTICES.md" "$source_root/THIRD_PARTY_NOTICES.md" || exit 2
for file in LICENSE LICENSING.md AUTHORS; do
    cp -p "$repo_root/$file" "$source_root/$file" || exit 2
done
# Refresh file membership in the disposable snapshot. New Foundation sources
# and tests must participate even when the developer's Xcode project is stale.
(cd "$source_root" && xcodegen generate) > "$results_root/xcodegen.log" 2>&1 || exit 2
# Keep the snapshot outside the checkout: ':' in IOS:MAC breaks Swift .d paths.
destination="${RPGMR_IOS_TEST_DESTINATION:-}"
if [[ -z "$destination" ]]; then
    simulator_id="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group
           if d.get("isAvailable") and d.get("name", "").startswith("iPhone")]
if not devices:
    sys.exit("No available iPhone simulator; set RPGMR_IOS_TEST_DESTINATION explicitly.")
devices.sort(key=lambda d: d.get("state") != "Booted")
print(devices[0]["udid"])
')" || exit 2
    destination="platform=iOS Simulator,id=$simulator_id"
fi
printf '%s\n' "$destination" > "$results_root/destination.txt"
xcodebuild -quiet test \
    -project "$source_root/FGplay.xcodeproj" \
    -scheme IOSFoundation -configuration Debug \
    -collect-test-diagnostics never \
    -destination "$destination" \
    -derivedDataPath "$work_root/DerivedData" \
    -resultBundlePath "$results_root/Tests.xcresult" \
    CODE_SIGNING_ALLOWED=NO "$@" > "$results_root/xcodebuild.log" 2>&1
result=$?
printf '%s\n' "$result" > "$results_root/exit-code.txt"
if [[ -d "$results_root/Tests.xcresult" ]]; then
    xcrun xcresulttool get test-results summary --path "$results_root/Tests.xcresult" \
        --compact > "$results_root/summary.json" 2> "$results_root/summary-error.txt" || true
fi
if [[ "$result" != "0" ]]; then
    tail -80 "$results_root/xcodebuild.log"
fi
exit "$result"
