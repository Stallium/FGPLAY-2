#!/bin/bash
# Builds FGplay 2 for the Mac App Store: a signed .pkg on disk. Nothing is sent
# to Apple; the package is uploaded later, by hand, with Transporter or Xcode.
#
# It is the same code as the direct download (release-mac.sh) with the build
# setting FGPLAY_MAC_CHANNEL=store: the App Sandbox, the bundle identifier of
# the iPhone and iPad app (one App Store record) and helpers that inherit the
# app's sandbox. Xcode signs everything again when it exports, and Apple once
# more when it distributes the app, so the helpers are known by the fingerprint
# of their code (executableCodeSHA256) and not of the whole file.
#
# Usage: Scripts/dev/release-mac-store.sh --build N [--version X.Y.Z] [--check FILE.pkg]
#   --build    CFBundleVersion. Each upload of a version needs a higher one.
#   --version  CFBundleShortVersionString (default: MARKETING_VERSION in project.yml)
#   --check    only checks a package made before
# Output: $FGPLAY_KEEP/mac-store/<version>-<build>/ with the .pkg, its .sha256,
#         the archive (dSYMs) and the logs.
set -euo pipefail
source "$(dirname "$0")/env.sh"
TEAM_ID=LW2LT28Z7R
APP_NAME="FGplay 2"
BUNDLE_ID=com.alvarito.fgplay2.ios
BUILD=""
VERSION=""
PACKAGE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) BUILD="${2:?--build needs a build number}"; shift 2 ;;
    --version) VERSION="${2:?--version needs X.Y.Z}"; shift 2 ;;
    --check) PACKAGE="${2:?--check needs a package}"; shift 2 ;;
    -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 64 ;;
  esac
done

die() { echo "release-mac-store: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
cd "$FGPLAY_REPO"
VERSION="${VERSION:-$(sed -n 's/^ *MARKETING_VERSION: *//p' project.yml | head -1)}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "invalid version: $VERSION"
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || die "--build is required, for example --build 44"

plist_value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2> /dev/null || true; }
macho_files() {
  local file
  find "$1" -type f -print | while IFS= read -r file; do
    case "$(file -b "$file")" in *Mach-O*) printf '%s\n' "$file" ;; esac
  done
}
entitlements() { codesign -d --entitlements - --xml "$1" 2> /dev/null; }
# The entitlements of a signature and of a file, as sorted JSON.
same_entitlements() {
  ruby -rjson -ropen3 -e '
    read = ->(path) { JSON.parse(Open3.capture2("plutil", "-convert", "json", "-o", "-", path).first) }
    exit(read.call(ARGV[0]) == read.call(ARGV[1]))' "$1" "$2"
}

# The App Store turns the package away if a bundle inside the app names a program
# that is not there or two of them share an identifier.
check_nested_bundles() {
  local app="$1" info contents program identifiers
  while IFS= read -r info; do
    program="$(plist_value "$info" CFBundleExecutable)"
    [[ -n "$program" ]] || continue
    contents="$(dirname "$info")"
    [[ -f "$contents/MacOS/$program" ]] || die "$info names a program that is not there: $program"
  done < <(find "$app" -path '*/Contents/Info.plist')
  identifiers="$(find "$app" -path '*/Contents/Info.plist' -exec plutil -extract CFBundleIdentifier raw -o - {} \; | sort | uniq -d)"
  [[ -z "$identifiers" ]] || die "bundles with the same identifier: $identifiers"
}

check_package() {
  local package="$1" work="$2" app payload code info helper key signature
  step "Checking $(basename "$package")"
  signature="$(pkgutil --check-signature "$package")" || die "the package is not signed"
  grep -Eq '1\. (3rd Party Mac Developer Installer|Mac Installer Distribution)' <<< "$signature" ||
    die "the package is not signed with a Mac Installer Distribution certificate"
  pkgutil --expand-full "$package" "$work/package"
  payload="$(find "$work/package" -maxdepth 3 -type d -name "$APP_NAME.app")"
  [[ "$(grep -c . <<< "$payload")" == 1 ]] || die "the package should hold one $APP_NAME.app"
  app="$payload"
  [[ "$(plist_value "$app/Contents/Info.plist" CFBundleIdentifier)" == "$BUNDLE_ID" ]] || die "wrong bundle identifier"
  [[ "$(plist_value "$app/Contents/Info.plist" CFBundleShortVersionString)" == "$VERSION" &&
     "$(plist_value "$app/Contents/Info.plist" CFBundleVersion)" == "$BUILD" ]] || die "Info.plist does not say $VERSION ($BUILD)"
  for key in LSApplicationCategoryType LSMinimumSystemVersion ITSAppUsesNonExemptEncryption; do
    [[ -n "$(plist_value "$app/Contents/Info.plist" "$key")" ]] || die "Info.plist has no $key"
  done
  codesign --verify --deep --strict "$app" || die "the app's signature is not valid"
  check_nested_bundles "$app"

  while IFS= read -r code; do
    [[ "$(lipo -archs "$code")" == arm64 ]] || die "not arm64-only: $code"
    info="$(codesign -dv --verbose=4 "$code" 2>&1)"
    grep -q '^Authority=Apple Distribution:' <<< "$info" || die "not signed with Apple Distribution: $code"
    ! grep -q 'Developer ID' <<< "$info" || die "signed for direct download: $code"
    ! entitlements "$code" | grep -q 'get-task-allow' || die "it allows debugging (get-task-allow): $code"
    case "$code" in */Contents/MacOS/*)
      grep -q 'flags=.*(runtime)' <<< "$info" || die "no hardened runtime: $code"
      entitlements "$code" | grep -q 'com.apple.security.app-sandbox' || die "outside the App Sandbox: $code" ;;
    esac
  done < <(macho_files "$app/Contents")

  # What the app may do is what its entitlements file says and nothing else;
  # Xcode adds the identifiers and the iCloud environment.
  entitlements "$app" > "$work/app.plist"
  [[ "$(plist_value "$work/app.plist" com.apple.application-identifier)" == "$TEAM_ID.$BUNDLE_ID" ]] || die "wrong application identifier"
  [[ "$(plist_value "$work/app.plist" com.apple.developer.icloud-container-environment)" == Production ]] || die "iCloud is not in Production"
  for key in com.apple.application-identifier com.apple.developer.team-identifier com.apple.developer.icloud-container-environment; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$work/app.plist"
  done
  sed "s/\$(AppIdentifierPrefix)/$TEAM_ID./g" MacResources/AppStore.entitlements > "$work/expected.plist"
  same_entitlements "$work/app.plist" "$work/expected.plist" || die "the app's entitlements are not those of MacResources/AppStore.entitlements"
  for helper in "$app"/Contents/Resources/MKXP/ruby{18,19,30}/mkxp-z.app; do
    entitlements "$helper" > "$work/helper.plist"
    same_entitlements "$work/helper.plist" MacResources/AppStoreHelper.entitlements || die "wrong entitlements: $helper"
    [[ "$(plist_value "$helper/Contents/Info.plist" CFBundleIdentifier)" == "$BUNDLE_ID.engine-"* ]] || die "wrong identifier: $helper"
  done
  ruby Scripts/synchronize_embedded_mkxp_metadata.rb --verify-resigned "$app/Contents/Resources/MKXP"

  security cms -D -i "$app/Contents/embedded.provisionprofile" > "$work/profile.plist" 2> /dev/null || die "no provisioning profile"
  [[ "$(plist_value "$work/profile.plist" ProvisionsAllDevices)" != true &&
     -z "$(plist_value "$work/profile.plist" ProvisionedDevices)" ]] || die "the profile is not for the App Store"
  PROFILE_NAME="$(plist_value "$work/profile.plist" Name)"
  [[ -z "$(find "$app" -exec sh -c 'xattr -p com.apple.quarantine "$1" 2> /dev/null' _ {} \;)" ]] || die "a file is in quarantine"
  # Developer ID leaves its own marks: a notarization ticket or its certificates.
  [[ ! -e "$app/Contents/CodeResources" ]] || die "the app carries a notarization ticket"
  echo "PASS: $VERSION ($BUILD), $BUNDLE_ID, profile: $PROFILE_NAME"
}

WORK="$(mktemp -d "$FGPLAY_WORK/mac-store.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
if [[ -n "$PACKAGE" ]]; then
  check_package "$PACKAGE" "$WORK"
  exit 0
fi

[[ -z "$(git status --porcelain --untracked-files=no)" ]] ||
  die "the checkout has uncommitted changes; a release is built from a commit"
security find-identity -v | grep -Eq '"(3rd Party Mac Developer Installer|Mac Installer Distribution): ' ||
  die "there is no Mac Installer Distribution certificate in the keychain"
OUT="$FGPLAY_KEEP/mac-store/$VERSION-$BUILD"
PACKAGE="$OUT/FGplay-2-$VERSION-$BUILD-AppStore.pkg"
[[ ! -e "$PACKAGE" ]] || die "$PACKAGE already exists: use another --build or remove it"
rm -rf "$OUT"
mkdir -p "$OUT/logs"
ARCHIVE="$OUT/FGplay2-store.xcarchive"
echo "FGplay 2 $VERSION ($BUILD) for the Mac App Store, commit $(git rev-parse --short HEAD)"

step "Checking the mkxp-z helpers"
Scripts/package_mkxp_helpers.sh --validate-only --strict --signing-mode dev BuildArtifacts/MKXP
step "Archiving (Release, arm64) into $ARCHIVE"
if ! xcodebuild archive \
    -project FGplay.xcodeproj -scheme AppleLauncher -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
    -derivedDataPath "$WORK/DerivedData" -allowProvisioningUpdates \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES FGPLAY_MAC_CHANNEL=store \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
    > "$OUT/logs/archive.log" 2>&1; then
  grep -E 'error:|\*\* ARCHIVE FAILED' "$OUT/logs/archive.log" | tail -20 >&2
  die "archive failed, see $OUT/logs/archive.log"
fi
step "Exporting the package"
cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>iCloudContainerEnvironment</key><string>Production</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST
if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$WORK/export" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates \
    > "$OUT/logs/export.log" 2>&1; then
  grep -iE 'error|profile' "$OUT/logs/export.log" | tail -10 >&2
  die "export failed, see $OUT/logs/export.log"
fi
mv "$WORK/export/$APP_NAME.pkg" "$PACKAGE"
check_package "$PACKAGE" "$WORK"
(cd "$OUT" && shasum -a 256 "$(basename "$PACKAGE")" > "$(basename "$PACKAGE").sha256")
cat > "$OUT/release.txt" <<SUMMARY
FGplay 2 $VERSION ($BUILD) for the Mac App Store
commit: $(git rev-parse HEAD)
bundle identifier: $BUNDLE_ID
provisioning profile: $PROFILE_NAME (iCloud Production)
package: $(basename "$PACKAGE")
sha256: $(awk '{ print $1 }' "$PACKAGE.sha256")
uploaded: no
SUMMARY
step "Done"
cat "$OUT/release.txt"
echo "Files in $OUT"
