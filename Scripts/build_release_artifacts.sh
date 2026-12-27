#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT_DIR/FGplay.xcodeproj"
SCHEME="AppleLauncher"
DERIVED_DATA="${RPGMR_RELEASE_DERIVED_DATA:-/tmp/RPGMakerRunnerDerivedData-release-arm64}"
OUTPUT_DIR="${RPGMR_RELEASE_OUTPUT_DIR:-$ROOT_DIR/BuildArtifacts/Release}"
SIGNING_MODE="dev"
SIGNING_IDENTITY="-"
NOTARY_PROFILE=""
VERIFY_ROOT=""
DMG_MOUNT_POINT=""

cleanup_release_verification() {
  if [[ -n "$DMG_MOUNT_POINT" ]] && mount | grep -Fq " on $DMG_MOUNT_POINT "; then
    hdiutil detach "$DMG_MOUNT_POINT" -quiet >/dev/null 2>&1 || true
  fi
  if [[ -n "$VERIFY_ROOT" ]]; then
    rm -rf "$VERIFY_ROOT"
  fi
}

trap cleanup_release_verification EXIT

usage() {
  printf '%s\n' "Usage: $0 [--dev | --release --identity 'Developer ID Application: ...'] [--notary-profile PROFILE] [--output-dir PATH] [--derived-data PATH]"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dev)
      SIGNING_MODE="dev"
      SIGNING_IDENTITY="-"
      shift
      ;;
    --release)
      SIGNING_MODE="release"
      shift
      ;;
    --identity)
      SIGNING_IDENTITY="${2:?missing signing identity}"
      shift 2
      ;;
    --notary-profile)
      NOTARY_PROFILE="${2:?missing notary profile}"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="${2:?missing output directory}"
      shift 2
      ;;
    --derived-data)
      DERIVED_DATA="${2:?missing derived data path}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$SIGNING_MODE" == "release" ]]; then
  if [[ -z "$SIGNING_IDENTITY" || "$SIGNING_IDENTITY" == "-" ]]; then
    printf 'Release mode requires --identity with a Developer ID Application identity.\n' >&2
    exit 2
  fi
  if [[ "$SIGNING_IDENTITY" != "Developer ID Application:"* ]]; then
    printf 'Release identity must start with "Developer ID Application:": %s\n' "$SIGNING_IDENTITY" >&2
    exit 2
  fi
  if ! security find-identity -v -p codesigning | grep -Fq "\"$SIGNING_IDENTITY\""; then
    printf 'Signing identity is not available in the keychain: %s\n' "$SIGNING_IDENTITY" >&2
    exit 2
  fi
fi

# A certified report is bound to the already signed helper bytes exercised by
# its physical campaign. Rebuilding this target would re-run helper packaging
# and silently invalidate that evidence. Reports must be injected into the
# frozen app and followed by an outer-only signature in the certification
# finalization workflow.
if find "$ROOT_DIR/Resources/TurboCertification" \
  -maxdepth 1 -type f -name '*.json' -print -quit | grep -q .
then
  printf '%s\n' \
    'Refusing to rebuild with a turbo certificate: finalize the same frozen app used by the physical campaign and re-sign only its outer container.' >&2
  exit 2
fi

mkdir -p "$OUTPUT_DIR"

# Resource directories are not content-addressed reliably by Xcode's incremental
# copy phase. A clean DerivedData root guarantees that the distributable embeds
# the helper binaries and metadata audited in this checkout, never a stale copy.
HELPER_AUDIT_ARGS=(--validate-only --strict --signing-mode "$SIGNING_MODE")
if [[ "$SIGNING_MODE" == "release" ]]; then
  HELPER_AUDIT_ARGS+=(--signing-identity "$SIGNING_IDENTITY")
fi
"$ROOT_DIR/Scripts/package_mkxp_helpers.sh" \
  "${HELPER_AUDIT_ARGS[@]}" \
  "$ROOT_DIR/BuildArtifacts/MKXP"
rm -rf "$DERIVED_DATA"

RPGMR_HELPER_SIGNING_MODE="$SIGNING_MODE" \
RPGMR_SIGNING_IDENTITY="$SIGNING_IDENTITY" \
xcodebuild -quiet \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED_DATA" \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO \
  build

BUILT_APP="$DERIVED_DATA/Build/Products/Release/FGplay 2.app"
FINAL_APP="$OUTPUT_DIR/FGplay 2.app"
ZIP_PATH="$OUTPUT_DIR/RPG-Maker-Runner-arm64.zip"
DMG_PATH="$OUTPUT_DIR/RPG-Maker-Runner-arm64.dmg"
CHECKSUM_PATH="$OUTPUT_DIR/SHA256SUMS"

if [[ ! -d "$BUILT_APP" ]]; then
  printf 'Release app was not produced: %s\n' "$BUILT_APP" >&2
  exit 1
fi

rm -rf "$FINAL_APP"
ditto "$BUILT_APP" "$FINAL_APP"

sign_path() {
  local path="$1"
  if [[ "$SIGNING_MODE" == "release" ]]; then
    codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp "$path"
  else
    codesign --force --sign - --timestamp=none "$path"
  fi
}

is_embedded_mkxp_helper_path() {
  case "$1" in
    "$FINAL_APP"/Contents/Resources/MKXP/*/mkxp-z.app | \
    "$FINAL_APP"/Contents/Resources/MKXP/*/mkxp-z.app/*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# package_mkxp_helpers.sh has already signed, verified and fingerprinted each
# nested helper with its final identity. Re-signing any byte beneath MKXP here
# would invalidate both executableSHA256 and a future per-game turbo
# engineSourceFingerprint. Only sign the surrounding host code in this pass.
while IFS= read -r path; do
  if is_embedded_mkxp_helper_path "$path"; then
    continue
  fi
  if file "$path" | grep -q 'Mach-O'; then
    sign_path "$path"
  fi
done < <(find "$FINAL_APP/Contents" -type f -print | LC_ALL=C sort)

while IFS= read -r framework; do
  if is_embedded_mkxp_helper_path "$framework"; then
    continue
  fi
  sign_path "$framework"
done < <(find "$FINAL_APP/Contents" -type d -name '*.framework' -print | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)

while IFS= read -r nested_app; do
  if is_embedded_mkxp_helper_path "$nested_app"; then
    continue
  fi
  sign_path "$nested_app"
done < <(find "$FINAL_APP/Contents" -type d -name '*.app' -print | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)

ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
  --verify "$FINAL_APP/Contents/Resources/MKXP"
sign_path "$FINAL_APP"
codesign --verify --deep --strict --verbose=2 "$FINAL_APP"
ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
  --verify "$FINAL_APP/Contents/Resources/MKXP"

if [[ "$SIGNING_MODE" == "release" ]]; then
  if ! codesign -dv --verbose=4 "$FINAL_APP" 2>&1 | grep -Fq 'Authority=Developer ID Application:'; then
    printf 'Release app is not signed by a Developer ID Application identity: %s\n' "$FINAL_APP" >&2
    exit 1
  fi
fi

while IFS= read -r macho; do
  if file "$macho" | grep -q 'Mach-O'; then
    archs="$(lipo -archs "$macho")"
    if [[ "$archs" != "arm64" ]]; then
      printf 'Non-arm64 Mach-O in Release bundle: %s [%s]\n' "$macho" "$archs" >&2
      exit 1
    fi
  fi
done < <(find "$FINAL_APP/Contents" -type f -print)

create_zip() {
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$FINAL_APP" "$ZIP_PATH"
}

create_dmg() {
  rm -f "$DMG_PATH"
  hdiutil create -quiet -volname "FGplay 2" -srcfolder "$FINAL_APP" -ov -format UDZO "$DMG_PATH"
  if [[ "$SIGNING_MODE" == "release" ]]; then
    codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG_PATH"
    codesign --verify --strict --verbose=2 "$DMG_PATH"
  fi
}

verify_zip_artifact() {
  local extracted_root="$VERIFY_ROOT/zip"
  local extracted_app="$extracted_root/$(basename "$FINAL_APP")"
  rm -rf "$extracted_root"
  mkdir -p "$extracted_root"
  ditto -x -k "$ZIP_PATH" "$extracted_root"
  if [[ ! -d "$extracted_app" ]]; then
    printf 'ZIP does not contain the expected app: %s\n' "$extracted_app" >&2
    return 1
  fi
  codesign --verify --deep --strict --verbose=2 "$extracted_app"
  ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
    --verify "$extracted_app/Contents/Resources/MKXP"
  if [[ "$SIGNING_MODE" == "release" && -n "$NOTARY_PROFILE" ]]; then
    xcrun stapler validate "$extracted_app"
    spctl --assess --type execute --verbose=4 "$extracted_app"
  fi
}

verify_dmg_artifact() {
  local mounted_app
  DMG_MOUNT_POINT="$VERIFY_ROOT/dmg"
  rm -rf "$DMG_MOUNT_POINT"
  mkdir -p "$DMG_MOUNT_POINT"
  hdiutil attach "$DMG_PATH" -mountpoint "$DMG_MOUNT_POINT" -nobrowse -readonly -quiet
  mounted_app="$DMG_MOUNT_POINT/$(basename "$FINAL_APP")"
  if [[ ! -d "$mounted_app" ]]; then
    printf 'DMG does not contain the expected app: %s\n' "$mounted_app" >&2
    return 1
  fi
  codesign --verify --deep --strict --verbose=2 "$mounted_app"
  ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
    --verify "$mounted_app/Contents/Resources/MKXP"
  if [[ "$SIGNING_MODE" == "release" && -n "$NOTARY_PROFILE" ]]; then
    xcrun stapler validate "$mounted_app"
    spctl --assess --type execute --verbose=4 "$mounted_app"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG_PATH"
  fi
  hdiutil detach "$DMG_MOUNT_POINT" -quiet
  DMG_MOUNT_POINT=""
}

rm -f "$ZIP_PATH" "$DMG_PATH" "$CHECKSUM_PATH"
create_zip

if [[ "$SIGNING_MODE" == "release" && -n "$NOTARY_PROFILE" ]]; then
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$FINAL_APP"
  xcrun stapler validate "$FINAL_APP"
  # The ZIP used as the notarization transport predates the stapled ticket.
  # Recreate the distributable so its embedded app is the stapled app.
  create_zip
fi

create_dmg

if [[ "$SIGNING_MODE" == "release" && -n "$NOTARY_PROFILE" ]]; then
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  codesign --verify --strict --verbose=2 "$DMG_PATH"
  spctl --assess --type execute --verbose=4 "$FINAL_APP"
else
  spctl --assess --type execute --verbose=4 "$FINAL_APP" || true
fi

VERIFY_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-release-verify.XXXXXX")"
verify_zip_artifact
verify_dmg_artifact

(
  cd "$OUTPUT_DIR"
  LC_ALL=C shasum -a 256 "$(basename "$ZIP_PATH")" "$(basename "$DMG_PATH")"
) | tee "$CHECKSUM_PATH"

printf 'Release app: %s\nZIP: %s\nDMG: %s\nSHA-256: %s\n' "$FINAL_APP" "$ZIP_PATH" "$DMG_PATH" "$CHECKSUM_PATH"
