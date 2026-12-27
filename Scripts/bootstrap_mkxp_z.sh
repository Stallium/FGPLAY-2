#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM_DIR="$ROOT_DIR/ThirdParty/mkxp-z"
BREWFILE="$UPSTREAM_DIR/macos/Dependencies/Brewfile"

if [[ ! -d "$UPSTREAM_DIR/.git" && ! -f "$UPSTREAM_DIR/README.md" ]]; then
  echo "mkxp-z upstream not found at $UPSTREAM_DIR" >&2
  exit 1
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is required to install mkxp-z build prerequisites." >&2
  exit 1
fi

if [[ ! -f "$BREWFILE" ]]; then
  echo "Brewfile not found: $BREWFILE" >&2
  exit 1
fi

echo "Installing mkxp-z build prerequisites from $BREWFILE"
brew bundle --file="$BREWFILE"
