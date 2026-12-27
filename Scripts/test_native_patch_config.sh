#!/usr/bin/env bash
set -euo pipefail
task_root="$(cd "$(dirname "$0")/.." && pwd)"
deps="${RPGMR_NATIVE_TEST_DEPS:-$HOME/Library/Caches/RPGMakerRunner/mkxp-z/shared-core/build-macosx-arm64}"
src="$task_root/ThirdParty/mkxp-z-apple-mobile/src"
fixture="$task_root/Tests/Fixtures/NativePatches"
work="$(mktemp -d "${TMPDIR:-/tmp}/RPGMR-native-patch-config.XXXXXX")"
# Deliberately retain the isolated fixture and executable for review/reproduction.
printf 'Fixture directory: %s\n' "$work"
compile_fixture() {
clang++ -std=c++17 -Wall -Wextra \
    -I"$src" -I"$deps/include" -I"$deps/include/uchardet" \
    $(pkg-config --cflags sdl2) \
    "$fixture/patch_config_overlay_test.cpp" "$1" \
    "$src/util/iniconfig.cpp" \
    "$deps/lib/libphysfs.a" "$deps/lib/libuchardet.a" \
    $(pkg-config --libs sdl2) -liconv \
    -framework Foundation -framework CoreFoundation -framework IOKit \
    -o "$2"
}
compile_fixture "$src/config.cpp" "$work/patch-config-test"
"$work/patch-config-test" "$work/cases" "$fixture/rejuvenation-14-mkxp.json"
if [[ "${1:-}" == "--verify-regression" ]]; then
    # Negative control in a temporary source copy: production stays untouched.
    sed 's/^    resolvePatchEntries(patchPaths, patches);$/    \/\/ regression control: classification disabled/' \
        "$src/config.cpp" > "$work/config-without-classification.cpp"
    compile_fixture "$work/config-without-classification.cpp" "$work/patch-config-regression"
    if "$work/patch-config-regression" "$work/regression-cases" "$fixture/rejuvenation-14-mkxp.json" \
        > "$work/regression-result.txt" 2>&1; then
        printf 'FAIL negative control unexpectedly passed\n' >&2
        exit 1
    fi
    grep -F 'FAIL real Rejuvenation 14 config resolves empty patch directory as overlay' "$work/regression-result.txt"
    printf 'PASS negative control fails behavioral assertion when classification is disabled\n'
fi
