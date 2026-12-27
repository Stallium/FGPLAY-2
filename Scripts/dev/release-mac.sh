#!/bin/bash
# Builds FGplay 2 for Mac as a direct download: a Release archive signed with
# Developer ID, a DMG with an Applications link, both notarized by Apple with
# their tickets stapled, then checked the way Gatekeeper sees a download.
#
# The mkxp-z helpers get their final signature from package_mkxp_helpers.sh
# while the app is archived and are never signed again: the app checks each
# helper's SHA-256 before a game starts. Xcode's export signs the host app and
# brings the provisioning profile (iCloud needs a Developer ID profile, which
# Xcode creates), but it also re-signs everything under Resources, so the
# archived helpers are put back and only the outer app is signed again.
#
# Without a "Developer ID Application" certificate it runs in test mode: the
# same steps signed with Apple Development, nothing is sent to Apple, and
# Gatekeeper is expected to refuse the result.
#
# Usage: Scripts/dev/release-mac.sh --build N [--version X.Y.Z] [--test] [--no-notarize]
#   --build        CFBundleVersion: the iOS build this release matches (35), or
#                  35.1, 35.2... for Mac-only rebuilds. Optional in test mode (0).
#   --version      CFBundleShortVersionString (default: MARKETING_VERSION in project.yml)
#   --test         test mode even when a Developer ID certificate is installed
#   --no-notarize  Developer ID signature without sending anything to Apple
# Env:  FGPLAY_NOTARY_PROFILE  keychain profile saved with
#                              `xcrun notarytool store-credentials` (default fgplay2-notary)
# Output: $FGPLAY_KEEP/mac-release/<version>-<build>[-test]/ with the DMG, its
#         .sha256, the final app, the archive (dSYMs) and the logs.
set -euo pipefail
source "$(dirname "$0")/env.sh"
TEAM_ID=LW2LT28Z7R
APP_NAME="FGplay 2"
MODE=auto
BUILD=""
VERSION=""
NOTARIZE=1
NOTARY_PROFILE="${FGPLAY_NOTARY_PROFILE:-fgplay2-notary}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) BUILD="${2:?--build needs a build number}"; shift 2 ;;
    --version) VERSION="${2:?--version needs X.Y.Z}"; shift 2 ;;
    --test) MODE=test; shift ;;
    --no-notarize) NOTARIZE=0; shift ;;
    -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 64 ;;
  esac
done

die() { echo "release-mac: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
cd "$FGPLAY_REPO"

# A Developer ID identity is used by name (package_mkxp_helpers.sh requires
# it), so there must be exactly one in the keychain.
DEVELOPER_IDS="$(security find-identity -v -p codesigning |
  sed -n "s/.*\"\(Developer ID Application: .*($TEAM_ID)\)\"\$/\1/p")"
DEVELOPER_ID="$(sort -u <<< "$DEVELOPER_IDS")"
if [[ "$MODE" == auto ]]; then
  MODE=test
  [[ -n "$DEVELOPER_ID" ]] && MODE=release
fi
VERSION="${VERSION:-$(sed -n 's/^ *MARKETING_VERSION: *//p' project.yml | head -1)}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "invalid version: $VERSION"
if [[ "$MODE" == release ]]; then
  [[ "$(grep -c . <<< "$DEVELOPER_IDS")" == 1 ]] ||
    die "expected one Developer ID Application certificate for team $TEAM_ID, found: ${DEVELOPER_IDS:-none}"
  # codesign reads a non-ASCII name as Mac Roman and finds no identity
  # ("DOÑORO" arrives as "DO√ëORO"), but it also accepts the beginning of the
  # name, so the name is cut before its first non-ASCII character.
  DEVELOPER_ID="$(LC_ALL=C sed 's/[^ -~].*//' <<< "$DEVELOPER_ID")"
  [[ "$(security find-identity -v -p codesigning | grep -c -F "\"$DEVELOPER_ID")" == 1 ]] ||
    die "\"$DEVELOPER_ID\" does not name a single signing identity"
  [[ -n "$BUILD" ]] || die "--build is required for a release"
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] ||
    die "the checkout has uncommitted changes; a release is built from a commit"
  if [[ "$NOTARIZE" == 1 ]] &&
     ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" > /dev/null 2>&1; then
    die "notarytool cannot use the keychain profile \"$NOTARY_PROFILE\". Save it once with: xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <Apple ID> --team-id $TEAM_ID"
  fi
else
  BUILD="${BUILD:-0}"
  NOTARIZE=0
fi
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || die "invalid build number: $BUILD"
# A certified turbo report is bound to the helper bytes of an already signed
# app; rebuilding would invalidate it (see build_release_artifacts.sh).
if find Resources/TurboCertification -maxdepth 1 -type f -name '*.json' -print -quit | grep -q .; then
  die "Resources/TurboCertification holds a turbo certificate: finalize that frozen app instead of rebuilding"
fi

LABEL="$VERSION-$BUILD"
DMG_NAME="FGplay-2-$VERSION-$BUILD-macOS"
if [[ "$MODE" == test ]]; then LABEL+="-test"; DMG_NAME+="-test"; fi
OUT="$FGPLAY_KEEP/mac-release/$LABEL"
WORK="$FGPLAY_WORK/mac-release/$LABEL"
DMG="$OUT/$DMG_NAME.dmg"
APP="$OUT/$APP_NAME.app"
ARCHIVE="$OUT/FGplay2.xcarchive"
LOGS="$OUT/logs"
[[ "$MODE" == release && -e "$DMG" ]] && die "$DMG already exists: use another --build or remove it"
rm -rf "$OUT" "$WORK"
mkdir -p "$LOGS" "$WORK"
MOUNTS=()
detach_all() { local m; for m in ${MOUNTS[@]+"${MOUNTS[@]}"}; do hdiutil detach "$m" -quiet -force 2>/dev/null || true; done; }
trap detach_all EXIT

echo "FGplay 2 $VERSION ($BUILD) for Mac: $MODE mode, commit $(git rev-parse --short HEAD)"
if [[ "$MODE" == test ]]; then
  echo "TEST MODE: Apple Development signature, not notarized. Gatekeeper will refuse it on other Macs."
else
  echo "Signing as $DEVELOPER_ID$([[ "$NOTARIZE" == 1 ]] && echo ", notary profile $NOTARY_PROFILE")"
fi

macho_files() {
  local file
  find "$1" -type f -print | while IFS= read -r file; do
    case "$(file -b "$file")" in *Mach-O*) printf '%s\n' "$file" ;; esac
  done
}

step "Checking the mkxp-z helpers"
Scripts/package_mkxp_helpers.sh --validate-only --strict --signing-mode dev BuildArtifacts/MKXP
HELPER_ENV=()
if [[ "$MODE" == release ]]; then
  # package_mkxp_helpers.sh embeds release helpers only from an artifact root
  # already signed with Developer ID; this copy leaves the shared one as it is.
  # It signs them again, with a secure timestamp, while the app is archived.
  HELPERS="$WORK/MKXP"
  for variant in ruby18 ruby19 ruby30; do
    ditto "BuildArtifacts/MKXP/$variant" "$HELPERS/$variant"
    helper="$HELPERS/$variant/mkxp-z.app"
    while IFS= read -r code; do
      codesign --force --sign "$DEVELOPER_ID" --options runtime --timestamp=none "$code"
    done < <(macho_files "$helper/Contents" | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
    codesign --force --sign "$DEVELOPER_ID" --options runtime --timestamp=none "$helper"
    ruby -rjson -rdigest -e '
      path, executable = ARGV
      metadata = JSON.parse(File.read(path))
      metadata["signingMode"] = "release"
      metadata["executableSHA256"] = Digest::SHA256.file(executable).hexdigest
      File.write(path, JSON.pretty_generate(metadata) + "\n")
    ' "$HELPERS/$variant/metadata.json" "$helper/Contents/MacOS/mkxp-z-arm64"
  done
  Scripts/package_mkxp_helpers.sh --validate-only --strict --signing-mode release "$HELPERS"
  HELPER_ENV=(RPGMR_HELPER_SIGNING_MODE=release "RPGMR_SIGNING_IDENTITY=$DEVELOPER_ID" "MKXP_ARTIFACT_ROOT=$HELPERS")
fi

step "Archiving (Release, arm64) into $ARCHIVE"
if ! env ${HELPER_ENV[@]+"${HELPER_ENV[@]}"} xcodebuild archive \
    -project FGplay.xcodeproj -scheme AppleLauncher -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
    -derivedDataPath "$WORK/DerivedData" -allowProvisioningUpdates \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
    > "$LOGS/archive.log" 2>&1; then
  grep -E 'error:|\*\* ARCHIVE FAILED' "$LOGS/archive.log" | tail -20 >&2
  die "archive failed, see $LOGS/archive.log"
fi
ARCHIVED_APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
[[ -d "$ARCHIVED_APP" ]] || die "the archive has no $APP_NAME.app"

if [[ "$MODE" == release ]]; then
  METHOD=developer-id; ICLOUD_ENVIRONMENT=Production; TIMESTAMP=--timestamp
else
  METHOD=debugging; ICLOUD_ENVIRONMENT=Development; TIMESTAMP=--timestamp=none
fi
step "Exporting the host app ($METHOD)"
cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>$METHOD</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>destination</key><string>export</string>
  <key>iCloudContainerEnvironment</key><string>$ICLOUD_ENVIRONMENT</string>
</dict>
</plist>
PLIST
if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$WORK/export" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates \
    > "$LOGS/export.log" 2>&1; then
  grep -iE 'error|profile' "$LOGS/export.log" | tail -10 >&2
  die "export failed, see $LOGS/export.log (a missing Developer ID profile is created by Xcode when its account is signed in: Xcode > Settings > Accounts)"
fi
ditto "$WORK/export/$APP_NAME.app" "$APP"
# Put back the helpers exactly as package_mkxp_helpers.sh signed them, then
# seal them again with the identity, entitlements and flags of the export.
rm -rf "$APP/Contents/Resources/MKXP"
ditto "$ARCHIVED_APP/Contents/Resources/MKXP" "$APP/Contents/Resources/MKXP"
codesign -d --extract-certificates="$WORK/certificate" "$APP" 2> /dev/null
IDENTITY="$(shasum -a 1 "$WORK/certificate0" | awk '{ print toupper($1) }')"
[[ "$(security find-identity -v -p codesigning)" == *"$IDENTITY"* ]] ||
  die "the export's signing identity $IDENTITY is not in the keychain"
codesign --force --sign "$IDENTITY" --preserve-metadata=entitlements,requirements,flags,runtime \
  "$TIMESTAMP" "$APP"

step "Checking the signed app"
codesign --verify --deep --strict --verbose "$APP"
ruby Scripts/synchronize_embedded_mkxp_metadata.rb --verify "$APP/Contents/Resources/MKXP"
plist_value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2> /dev/null || true; }
[[ "$(plist_value "$APP/Contents/Info.plist" CFBundleShortVersionString)" == "$VERSION" &&
   "$(plist_value "$APP/Contents/Info.plist" CFBundleVersion)" == "$BUILD" ]] ||
  die "Info.plist does not say $VERSION ($BUILD)"
while IFS= read -r code; do
  [[ "$(lipo -archs "$code")" == arm64 ]] || die "not arm64-only: $code"
  info="$(codesign -dv --verbose=4 "$code" 2>&1)"
  # Development helpers are signed without the hardened runtime.
  case "$MODE:$code" in
    test:*/Resources/MKXP/*) ;;
    *:*/Contents/MacOS/*)
      grep -q 'flags=.*(runtime)' <<< "$info" || die "no hardened runtime: $code" ;;
  esac
  if [[ "$MODE" == release ]]; then
    grep -q '^Authority=Developer ID Application:' <<< "$info" || die "not signed with Developer ID: $code"
    grep -q '^Timestamp=' <<< "$info" || die "no secure timestamp: $code"
  fi
done < <(macho_files "$APP/Contents")
codesign -d --entitlements - --xml "$APP" > "$WORK/entitlements.plist" 2> /dev/null
[[ "$(plist_value "$WORK/entitlements.plist" com.apple.security.get-task-allow)" != true ]] ||
  die "the app allows debugging (get-task-allow)"
PROFILE="$APP/Contents/embedded.provisionprofile"
PROFILE_NAME="none"
if [[ -n "$(plist_value "$WORK/entitlements.plist" com.apple.developer.icloud-container-identifiers)" ]]; then
  # Without a profile that grants them, macOS kills an app with iCloud
  # entitlements as soon as it starts.
  [[ -f "$PROFILE" ]] || die "iCloud entitlements but no provisioning profile: the app would not open"
  security cms -D -i "$PROFILE" > "$WORK/profile.plist" 2> /dev/null
  PROFILE_NAME="$(plist_value "$WORK/profile.plist" Name)"
  [[ "$(plist_value "$WORK/entitlements.plist" com.apple.developer.icloud-container-environment)" == "$ICLOUD_ENVIRONMENT" ]] ||
    die "iCloud environment is not $ICLOUD_ENVIRONMENT"
  if [[ "$MODE" == release ]]; then
    [[ "$(plist_value "$WORK/profile.plist" ProvisionsAllDevices)" == true ]] ||
      die "the embedded profile is not a Developer ID profile: $PROFILE_NAME"
  fi
fi
echo "Signed by $(codesign -dv --verbose=4 "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1); profile: $PROFILE_NAME; iCloud: $ICLOUD_ENVIRONMENT"

NOTARY_IDS=""
notarize() {
  local file="$1" name="$2" result id status
  echo "Sending $(basename "$file") to Apple's notary service..."
  result="$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" \
    --wait --output-format json 2> "$LOGS/notary-$name.err")" || true
  printf '%s\n' "$result" > "$LOGS/notary-$name.json"
  id="$(plutil -extract id raw -o - - <<< "$result" 2> /dev/null || true)"
  status="$(plutil -extract status raw -o - - <<< "$result" 2> /dev/null || true)"
  if [[ "$status" != Accepted ]]; then
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" \
      "$LOGS/notary-$name-log.json" > /dev/null 2>&1 || true
    cat "$LOGS/notary-$name.err" >&2
    die "Apple did not accept $name (${status:-no answer}); see $LOGS/notary-$name-log.json"
  fi
  echo "$name: Accepted ($id)"
  NOTARY_IDS+="$name=$id "
}
if [[ "$NOTARIZE" == 1 ]]; then
  step "Notarizing the app"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/app.zip"
  notarize "$WORK/app.zip" app
  # The ticket stays inside the app once it is copied out of the DMG, so it
  # also opens without a network connection.
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

step "Building $(basename "$DMG")"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
hdiutil attach "$WORK/rw.dmg" -quiet -nobrowse -noautoopen -mountpoint "$WORK/rw"
MOUNTS+=("$WORK/rw")
xcrun SetFile -a C "$WORK/rw"
hdiutil detach "$WORK/rw" -quiet
hdiutil convert "$WORK/rw.dmg" -quiet -format ULMO -o "$DMG"
codesign --force --sign "$IDENTITY" "$TIMESTAMP" "$DMG"
codesign --verify --strict --verbose=2 "$DMG"
if [[ "$NOTARIZE" == 1 ]]; then
  notarize "$DMG" dmg
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi

step "Checking the DMG as a download"
# Gatekeeper only judges files that carry the quarantine attribute a browser
# adds; simulate it on a copy and drag the app out like a user would.
DOWNLOAD="$WORK/download"
mkdir -p "$DOWNLOAD"
cp "$DMG" "$DOWNLOAD/"
QUARANTINE="0083;$(printf %x "$(date +%s)");Safari;"
xattr -w com.apple.quarantine "$QUARANTINE" "$DOWNLOAD/$(basename "$DMG")"
GATEKEEPER_FAILURES=0
gatekeeper() {
  if "$@" 2>&1 | sed 's/^/  /'; then return 0; fi
  GATEKEEPER_FAILURES=$((GATEKEEPER_FAILURES + 1))
  [[ "$MODE" == test || "$NOTARIZE" == 0 ]] && echo "  (refused, as expected without notarization)"
  return 0
}
gatekeeper spctl --assess --type open --context context:primary-signature -vv "$DOWNLOAD/$(basename "$DMG")"
hdiutil attach "$DOWNLOAD/$(basename "$DMG")" -quiet -readonly -nobrowse -noautoopen -mountpoint "$WORK/mounted"
MOUNTS+=("$WORK/mounted")
[[ -L "$WORK/mounted/Applications" ]] || die "the DMG has no Applications link"
ditto "$WORK/mounted/$APP_NAME.app" "$DOWNLOAD/$APP_NAME.app"
hdiutil detach "$WORK/mounted" -quiet
xattr -p com.apple.quarantine "$DOWNLOAD/$APP_NAME.app" > /dev/null 2>&1 ||
  xattr -w com.apple.quarantine "$QUARANTINE" "$DOWNLOAD/$APP_NAME.app"
codesign --verify --deep --strict "$DOWNLOAD/$APP_NAME.app"
ruby Scripts/synchronize_embedded_mkxp_metadata.rb --verify "$DOWNLOAD/$APP_NAME.app/Contents/Resources/MKXP" > /dev/null
gatekeeper spctl --assess --type execute -vv "$DOWNLOAD/$APP_NAME.app"
gatekeeper syspolicy_check distribution "$DOWNLOAD/$APP_NAME.app"
if [[ "$NOTARIZE" == 1 ]]; then
  xcrun stapler validate "$DOWNLOAD/$APP_NAME.app"
  [[ "$GATEKEEPER_FAILURES" == 0 ]] || die "Gatekeeper refused the notarized download"
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
cat > "$OUT/release.txt" <<SUMMARY
FGplay 2 $VERSION ($BUILD) for Mac
mode: $MODE
commit: $(git rev-parse HEAD)
signed by: $(codesign -dv --verbose=4 "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)
provisioning profile: $PROFILE_NAME (iCloud $ICLOUD_ENVIRONMENT)
notarization: ${NOTARY_IDS:-not notarized}
dmg: $(basename "$DMG")
sha256: $(awk '{ print $1 }' "$DMG.sha256")
SUMMARY
rm -rf "$WORK"
step "Done"
cat "$OUT/release.txt"
echo "Files in $OUT"
