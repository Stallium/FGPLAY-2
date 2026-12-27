#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
manifest=${1:-"$repo_root/Resources/OnlineSnapshots/Uranium/manifest.json"}
output_root=${2:-"$repo_root/BuildArtifacts/UraniumOnlineSnapshots"}

if [[ ! -f "$manifest" ]]; then
  echo "Manifest not found: $manifest" >&2
  exit 2
fi

manifest_hash=$(shasum -a 256 "$manifest" | awk '{print $1}')
snapshot="$output_root/snapshot-$manifest_hash"
if [[ -d "$snapshot" ]]; then
  echo "$snapshot"
  exit 0
fi

mkdir -p "$output_root"
staging=$(mktemp -d "$output_root/.staging.XXXXXX")
cleanup() {
  if [[ -n "${staging:-}" && -d "$staging" ]]; then
    rm -rf -- "$staging"
  fi
}
trap cleanup EXIT

ruby -rjson -e '
  manifest = JSON.parse(File.read(ARGV.fetch(0)))
  abort "unsupported manifest" unless manifest["schemaVersion"] == 1
  abort "unverified host" unless manifest["sourceHost"] == "pokemonuranium.org"
  abort "redistribution license is not verified" unless manifest["redistributionLicenseVerified"] == true
  manifest.fetch("entries").each do |entry|
    name = entry.fetch("name")
    abort "unsafe resource name" unless name.match?(/\A[A-Za-z0-9_.-]+\z/)
    puts [name, entry.fetch("url"), entry.fetch("sha256"), entry.fetch("byteCount")].join("\t")
  end
' "$manifest" | while IFS=$'\t' read -r name url expected_hash expected_bytes; do
  destination="$staging/$name"
  curl --fail --silent --show-error --location \
    --proto '=https' --tlsv1.2 --max-time 30 \
    "$url" -o "$destination"
  actual_hash=$(shasum -a 256 "$destination" | awk '{print $1}')
  actual_bytes=$(stat -f '%z' "$destination")
  if [[ "$actual_hash" != "$expected_hash" || "$actual_bytes" != "$expected_bytes" ]]; then
    echo "Snapshot verification failed for $name" >&2
    exit 3
  fi
done

cp "$manifest" "$staging/manifest.json"
mv "$staging" "$snapshot"
staging=""
echo "$snapshot"
