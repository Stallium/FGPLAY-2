#!/bin/sh
# Tests of the native pseudo-3D map renderer (HM7::Native) without the app:
#  1. the pixel core (src/perspective) against its acceptance cases, built plainly and with AddressSanitizer and
#     UndefinedBehaviorSanitizer, plus a fuzzing run and the host timings;
#  2. the postload bridge (scripts/postload/perspective_map_bridge.rb) on
#     every Ruby available here: the host Ruby and, when present, the Ruby
#     1.8 and 3.1 validators in .build/ruby-validators.
# Builds go to a temporary folder of its own, removed at the end.
# PERSPECTIVE_SKIP_PERF=1 skips the timing budget (busy machines).
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
engine="$repo_root/ThirdParty/mkxp-z-apple-mobile"
work=$(mktemp -d "${TMPDIR:-/tmp}/perspective-core-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

cxx() {
    if command -v xcrun >/dev/null 2>&1; then
        xcrun clang++ "$@"
    else
        c++ "$@"
    fi
}

probe_source="$engine/tests/perspective-core/perspective-core-probe.cpp"

echo "== pixel core: acceptance cases"
cxx -std=c++14 -O2 -Wall -Wextra -Werror -I"$engine/src/perspective" \
    "$probe_source" "$engine"/src/perspective/*.cpp -o "$work/probe"
"$work/probe"

echo "== pixel core: acceptance cases and fuzzing under ASan/UBSan"
cxx -std=c++14 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined \
    -I"$engine/src/perspective" "$probe_source" "$engine"/src/perspective/*.cpp \
    -o "$work/probe-sanitized"
"$work/probe-sanitized"
"$work/probe-sanitized" fuzz 3000

if [ "${PERSPECTIVE_SKIP_PERF:-0}" != 1 ]; then
    echo "== pixel core: timings (host)"
    "$work/probe" perf
fi

echo "== postload bridge"
ran=0
for ruby in ruby "$repo_root/.build/ruby-validators/ruby18" "$repo_root/.build/ruby-validators/ruby30"; do
    command -v "$ruby" >/dev/null 2>&1 || [ -x "$ruby" ] || continue
    "$ruby" "$engine/tools/test_perspective_map_bridge.rb"
    ran=$((ran + 1))
done
[ "$ran" -gt 0 ] || { echo "No Ruby interpreter found" >&2; exit 1; }

echo "Perspective renderer tests PASS"
