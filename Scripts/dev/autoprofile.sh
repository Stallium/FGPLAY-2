#!/bin/bash
# Builds and runs the GameAutoProfile dump tool on macOS.
# Usage: Scripts/dev/autoprofile.sh <game folder>...
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/fgplay-autoprofile"
mkdir -p "$OUT"
P="$REPO/Sources/PlayerCore"
xcrun swiftc -O -o "$OUT/autoprofile" \
  "$P/CoreModels.swift" "$P/GameMakerExecutable.swift" "$P/EngineDetector.swift" "$P/RGSSArchiveReader.swift" \
  "$P/RGSSScriptArchiveReader.swift" "$P/GameAutoProfiler.swift" \
  "$REPO/Scripts/dev/autoprofile/main.swift"
"$OUT/autoprofile" "$@"
