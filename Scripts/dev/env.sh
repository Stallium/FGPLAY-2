#!/bin/bash
# Shared settings for the FGplay development scripts in this folder.
# FGPLAY_WORK is where snapshots, cores, derived data and logs go. Its path must
# not contain spaces, ':' , '#' or '$' (the session builder and Swift .d files
# reject them), so it cannot live inside this repository ("IOS:MAC").
# It defaults to /private/tmp because Xcode reports that folder as /tmp: the
# builder puts HostProducts inside the snapshot, and assemble-assets.sh only
# accepts that while the two spellings differ. Anywhere else the asset step
# fails with "La raíz autorizada externa no puede ... estar dentro del repositorio".
# FGPLAY_KEEP holds what should survive a reboot: the Ruby cores and the iOS
# native dependencies (Scripts/dev/build-ios-deps.sh), built without OpenSSL
# in FGplay 2's own folders. The "-16" folders target iOS 16.0, the app's
# minimum; the session build refuses inputs built for a newer iOS.
FGPLAY_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FGPLAY_WORK="${FGPLAY_WORK:-/private/tmp/fgplay2-work}"
FGPLAY_KEEP="${FGPLAY_KEEP:-$HOME/FGplay2Work}"
FGPLAY_IOS_ENGINE_WORK="${RPGMR_IOS_ENGINE_WORKDIR:-$FGPLAY_KEEP/EngineBuild-16}"
FGPLAY_IOS_DEPS="${FGPLAY_IOS_DEPS:-$FGPLAY_IOS_ENGINE_WORK/empo-app/ios/Dependencies}"
FGPLAY_IOS_ENGINE="${FGPLAY_IOS_ENGINE:-$FGPLAY_KEEP/ios-engine-16}"
FGPLAY_BUNDLE_ID="${FGPLAY_BUNDLE_ID:-com.alvarito.fgplay2.ios}"
# Default simulators: iPhone 18 Pro and iPad Pro 13-inch (M5), iOS 27.0.
FGPLAY_PHONE_UDID="${FGPLAY_PHONE_UDID:-B516FE0A-5C19-4415-959A-11A2F21C32AC}"
FGPLAY_PAD_UDID="${FGPLAY_PAD_UDID:-63AF0F22-ECA6-4617-831A-79EC9C926621}"
case "$FGPLAY_WORK" in
  *[[:space:]]*|*:*|*#*|*\$*) echo "FGPLAY_WORK must not contain spaces, ':', '#' or '\$': $FGPLAY_WORK" >&2; exit 64 ;;
esac
mkdir -p "$FGPLAY_WORK/logs"
