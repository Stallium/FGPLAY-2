#!/bin/bash
# The engine's network layer (HTTP, HTTPS) with a server that never answers:
# closing the game and the player's "No esperar" must end the wait at once.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
engine="$root/ThirdParty/mkxp-z-apple-mobile/src"
work="$(mktemp -d "${TMPDIR:-/tmp}/fgplay-network-wait.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun clang++ -std=c++17 -fobjc-arc -g -fsanitize=address,undefined -fno-sanitize-recover=all \
    -I"$engine" -I"$engine/net" -include cstring \
    "$root/Tests/Fixtures/NetworkWait/main.cpp" "$engine/net/net.cpp" "$engine/net/LUrlParser.cpp" \
    -x objective-c++ "$engine/net/net-apple.mm" \
    -framework Foundation -o "$work/network-wait"
"$work/network-wait"
