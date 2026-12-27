#!/bin/sh
# Letters of a hardware keyboard reach UIKit while the game asks for text.
# Compiles src/hardware_key_presses.h against UIKit (Mac Catalyst) and runs it here.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
engine="$root/ThirdParty/mkxp-z-apple-mobile/src"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
grep -q 'mkxp_handOnHardwareKeyPresses(NSClassFromString(@"SDL_uikitview")' "$engine/angle_native_layer.mm" || {
    echo "FAIL the engine does not hand on the presses of SDL's view" >&2; exit 1; }
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -target "$(uname -m)-apple-ios17.0-macabi" \
    -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" \
    -I "$engine" "$root/Tests/Fixtures/HardwareKeyPresses/main.mm" -framework UIKit -framework Foundation -o "$work/test"
"$work/test"
echo "hardware key presses: PASS"
