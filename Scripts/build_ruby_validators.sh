#!/bin/bash
# Build test CLIs against packaged MRI libraries; never download a toolchain.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output_root="${1:-$repo_root/.build/ruby-validators}"
mkdir -p "$output_root"
for variant in ruby18 ruby30; do
    case "$variant" in
        ruby18) version=1.8.7 ;;
        ruby30) version=3.1 ;;
    esac
    library="$repo_root/BuildArtifacts/MKXP/$variant/mkxp-z.app/Contents/Frameworks/libruby.$version.dylib"
    [[ -f "$library" ]] || { echo "Missing packaged MRI: $library" >&2; exit 2; }
    xcrun clang -Wall -Wextra -Werror \
        "-DRPGMR_RUBY_LIBRARY=\"$library\"" \
        "$repo_root/Scripts/Support/ruby-validator.c" -o "$output_root/$variant"
    "$output_root/$variant" -e 'require "zlib"; puts "MRI #{RUBY_VERSION}, Zlib #{Zlib::VERSION}"'
    shasum -a 256 "$library" > "$output_root/$variant.library.sha256"
done
