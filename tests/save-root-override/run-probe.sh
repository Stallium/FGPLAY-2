#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROBE_SOURCE="$ROOT_DIR/tests/save-root-override/save-root-override-probe.cpp"
PROBE_BINARY="$(mktemp /tmp/mkxp-z-save-root-override.XXXXXX)"
trap 'rm -f "$PROBE_BINARY"' EXIT

"${CXX:-c++}" \
  -std=c++14 \
  -Wall \
  -Wextra \
  -Werror \
  -I "$ROOT_DIR/src" \
  "$PROBE_SOURCE" \
  -o "$PROBE_BINARY"

"$PROBE_BINARY"
