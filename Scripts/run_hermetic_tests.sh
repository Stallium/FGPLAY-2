#!/bin/bash
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REAL_SUPPORT_ROOT="$HOME/Library/Application Support/RPGMakerRunner"
HOST_TMPDIR="${TMPDIR:-/tmp}"
HOST_TMPDIR="${HOST_TMPDIR%/}"
SANDBOX_ROOT="$(mktemp -d "$HOST_TMPDIR/rpgmr-xctest.XXXXXX")"
GUARD_MARKER="$(mktemp "$HOST_TMPDIR/rpgmr-xctest-guard.XXXXXX")"
SOURCE_SNAPSHOT="$SANDBOX_ROOT/SourceSnapshot"
RESULTS_PARENT="${RPGMR_TEST_RESULTS_ROOT:-$HOST_TMPDIR/RPGMakerRunner-TestResults}"
RESULTS_ROOT="$RESULTS_PARENT/$(date -u '+%Y%m%dT%H%M%SZ')-$$"
RESULT_BUNDLE="$RESULTS_ROOT/Tests.xcresult"
BUILD_LOG="$RESULTS_ROOT/xcodebuild.log"
MUTATION_REPORT="$RESULTS_ROOT/real-support-mutations.txt"
DERIVED_DATA_PATH="${RPGMR_TEST_DERIVED_DATA_PATH:-$SANDBOX_ROOT/DerivedData}"

cleanup() {
    rm -f "$GUARD_MARKER"
    if [[ "${RPGMR_KEEP_TEST_SANDBOX:-0}" != "1" ]]; then
        rm -rf "$SANDBOX_ROOT"
    else
        echo "Test sandbox retained: $SANDBOX_ROOT"
    fi
    echo "Persistent test results: $RESULTS_ROOT"
}
trap cleanup EXIT INT TERM

copy_tree() {
    local relative_path="$1"
    local excluded_name="${2:-}"
    local source_path="$ROOT_DIR/$relative_path"
    local destination_path="$SOURCE_SNAPSHOT/$relative_path"

    if [[ ! -d "$source_path" ]]; then
        echo "ERROR: Required source snapshot directory is missing: $source_path" >&2
        return 1
    fi
    mkdir -p "$destination_path"
    if [[ -n "$excluded_name" ]]; then
        /usr/bin/rsync -a --delete --exclude '.DS_Store' --exclude "$excluded_name" \
            "$source_path/" "$destination_path/"
    else
        /usr/bin/rsync -a --delete --exclude '.DS_Store' "$source_path/" "$destination_path/"
    fi
}

copy_file() {
    local relative_path="$1"
    local source_path="$ROOT_DIR/$relative_path"
    local destination_path="$SOURCE_SNAPSHOT/$relative_path"

    if [[ ! -f "$source_path" ]]; then
        echo "ERROR: Required source snapshot file is missing: $source_path" >&2
        return 1
    fi
    mkdir -p "$(dirname "$destination_path")"
    /bin/cp -p "$source_path" "$destination_path"
}

prepare_source_snapshot() {
    mkdir -p "$SOURCE_SNAPSHOT/BuildArtifacts"
    copy_tree "Sources" || return 1
    copy_tree "Tests" || return 1
    copy_tree "Scripts" || return 1
    copy_tree "MacResources" || return 1
    copy_tree "Resources" || return 1
    copy_tree "Licenses" || return 1
    copy_tree "FGplay.xcodeproj" "xcuserdata/" || return 1
    copy_tree "ThirdParty/libarchive" || return 1
    copy_tree "ThirdParty/xz" || return 1
    copy_tree "ThirdParty/mkxp-z" || return 1
    copy_tree "ThirdParty/mkxp-z-apple-mobile" ".git" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb" || return 1
    copy_file "IOSResources/Ruby/3.1.0/rbconfig.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/preload/platform_compat.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/preload/pokemon_compat.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/preload/realidea_warning_policy.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_input.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_graphics_compat.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/scripts/postload/realidea_legacy_proc_return.rb" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/binding/input-binding.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/binding/rpgmr-script-normalizer.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/binding/script-bootstrap.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/angle_native_layer.mm" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/binding.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/config.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/audio/alstream.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.h" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/display/bitmap.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/filesystem/filesystem.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/main.cpp" || return 1
    copy_file "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp" || return 1
    copy_tree "BuildArtifacts/MKXP" || return 1
    copy_file ".gitmodules" || return 1
    copy_file "project.yml" || return 1
    copy_file "THIRD_PARTY_NOTICES.md" || return 1

    # Nested repository metadata is both unnecessary for XCTest and large.
    # Removing it after rsync preserves the exact source bytes under test while
    # keeping the disposable snapshot bounded.
    rm -rf "$SOURCE_SNAPSHOT/ThirdParty/mkxp-z/.git"

    local relative_path
    for relative_path in \
        "FGplay.xcodeproj/project.pbxproj" \
        "MacResources/Info.plist" \
        "Resources/Brand/AppLogo-1024.png" \
        "Resources/OnlineSnapshots/Uranium/manifest.json" \
        "Tests/RPGMakerRunnerTests/EngineDetectorTests.swift" \
        "Tests/RPGMakerRunnerTests/LibraryViewModelTests.swift" \
        "Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift" \
        "Scripts/rpgmr_certification_smoke.sh" \
        "ThirdParty/mkxp-z/src/display/graphics.cpp" \
        "ThirdParty/mkxp-z/binding/binding-mri.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/preload/platform_compat.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/preload/pokemon_compat.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/preload/realidea_warning_policy.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_input.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_graphics_compat.rb" \
        "ThirdParty/mkxp-z-apple-mobile/scripts/postload/realidea_legacy_proc_return.rb" \
        "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/binding/input-binding.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/binding/rpgmr-script-normalizer.h" \
        "ThirdParty/mkxp-z-apple-mobile/binding/script-bootstrap.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/angle_native_layer.mm" \
        "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/binding.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/config.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/audio/alstream.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.h" \
        "ThirdParty/mkxp-z-apple-mobile/src/display/bitmap.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/filesystem/filesystem.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/main.cpp" \
        "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp" \
        "BuildArtifacts/MKXP/ruby18/metadata.json"
    do
        if [[ ! -f "$SOURCE_SNAPSHOT/$relative_path" ]]; then
            echo "ERROR: Source snapshot is incomplete: $relative_path" >&2
            return 1
        fi
        if ! /usr/bin/cmp -s "$ROOT_DIR/$relative_path" "$SOURCE_SNAPSHOT/$relative_path"; then
            echo "ERROR: Source snapshot differs from checkout: $relative_path" >&2
            return 1
        fi
    done
}

snapshot_self_test() {
    local probe_source="$SOURCE_SNAPSHOT/source-path-probe.swift"
    local probe_executable="$SANDBOX_ROOT/source-path-probe"
    local embedded_path

    printf '%s\n' 'import Foundation' 'print(#filePath)' > "$probe_source"
    if ! /usr/bin/xcrun swiftc "$probe_source" -o "$probe_executable"; then
        echo "ERROR: Could not compile source snapshot path probe." >&2
        return 1
    fi
    embedded_path="$($probe_executable)"
    case "$embedded_path" in
        "$SOURCE_SNAPSHOT"/*) ;;
        *)
            echo "ERROR: Swift embedded a path outside the source snapshot: $embedded_path" >&2
            return 1
            ;;
    esac

    if ! /usr/bin/grep -q "Source access timed out" \
        "$SOURCE_SNAPSHOT/Tests/RPGMakerRunnerTests/EngineDetectorTests.swift"; then
        echo "ERROR: Source-contract timeout fixture was not copied into the snapshot." >&2
        return 1
    fi

    printf 'Source snapshot self-test: PASS\nSnapshot root: %s\nEmbedded #filePath: %s\n' \
        "$SOURCE_SNAPSHOT" "$embedded_path" | /usr/bin/tee "$RESULTS_ROOT/snapshot-self-test.txt"
}

mkdir -p "$SANDBOX_ROOT/ApplicationSupport" "$SANDBOX_ROOT/tmp" "$RESULTS_ROOT"
if ! prepare_source_snapshot; then
    exit 87
fi

"$SOURCE_SNAPSHOT/Scripts/ios-engine/test-uranium-string-input-fixture.sh" || exit 88
"$SOURCE_SNAPSHOT/Scripts/ios-engine/test-uranium-battle-snapshot-fixture.sh" || exit 88
ruby "$SOURCE_SNAPSHOT/Scripts/test_embedded_mkxp_metadata.rb" || exit 88

"$SOURCE_SNAPSHOT/Scripts/build_ruby_validators.sh" \
    "$SOURCE_SNAPSHOT/BuildArtifacts/RubyValidators" || exit 88
for runtime in ruby18 ruby30; do
    "$SOURCE_SNAPSHOT/BuildArtifacts/RubyValidators/$runtime" \
        "$SOURCE_SNAPSHOT/ThirdParty/mkxp-z-apple-mobile/tools/test_direct_touch_window_arbitration.rb" || exit 88
done
RPGMR_RUBY18_FIXTURE_EXECUTABLE="$SOURCE_SNAPSHOT/BuildArtifacts/RubyValidators/ruby18" \
RPGMR_RUBY30_FIXTURE_EXECUTABLE="$SOURCE_SNAPSHOT/BuildArtifacts/RubyValidators/ruby30" \
    python3 "$SOURCE_SNAPSHOT/Scripts/ios-engine/test-graphics-regressions.py" || exit 88
python3 "$SOURCE_SNAPSHOT/Scripts/ios-engine/test-bootstrap-policy.py" || exit 88
python3 "$SOURCE_SNAPSHOT/Scripts/ios-engine/test-frame-diagnostics.py" || exit 88

if [[ "${1:-}" == "--snapshot-self-test" ]]; then
    snapshot_self_test
    exit $?
fi

export RPGMR_APP_SUPPORT_ROOT="$SANDBOX_ROOT/ApplicationSupport"
export TMPDIR="$SANDBOX_ROOT/tmp"
export RPGMR_TEST_SOURCE_SNAPSHOT="$SOURCE_SNAPSHOT"

# The marker predates xcodebuild. Any later mtime beneath the real application
# root means a test escaped its sandbox. This intentionally fails even when the
# test assertions themselves passed.
touch "$GUARD_MARKER"

set +e
xcodebuild test \
    -project "$SOURCE_SNAPSHOT/FGplay.xcodeproj" \
    -scheme AppleLauncher \
    -destination "platform=macOS,arch=arm64" \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    -resultBundlePath "$RESULT_BUNDLE" \
    CODE_SIGNING_ALLOWED=NO \
    FGPLAY_MAC_BUNDLE_ID=com.alvarito.fgplay2.tests \
    "$@" 2>&1 | /usr/bin/tee "$BUILD_LOG"
test_status=${PIPESTATUS[0]}
set -e

if [[ -d "$RESULT_BUNDLE" ]]; then
    /usr/bin/xcrun xcresulttool get test-results summary \
        --path "$RESULT_BUNDLE" --compact > "$RESULTS_ROOT/summary.json" || true
fi

if [[ -d "$REAL_SUPPORT_ROOT" ]]; then
    find "$REAL_SUPPORT_ROOT" -newer "$GUARD_MARKER" -print > "$MUTATION_REPORT"
else
    : > "$MUTATION_REPORT"
fi

if [[ -s "$MUTATION_REPORT" ]]; then
    echo "ERROR: XCTest modified the real RPGMakerRunner Application Support tree:" >&2
    sed -n '1,100p' "$MUTATION_REPORT" >&2
    echo "Mutation report: $MUTATION_REPORT" >&2
    exit 86
fi

if [[ $test_status -ne 0 ]]; then
    exit "$test_status"
fi

echo "Hermetic XCTest guard: PASS"
echo "Sandbox root: $SANDBOX_ROOT"
echo "Source snapshot: $SOURCE_SNAPSHOT"
echo "Result bundle: $RESULT_BUNDLE"
