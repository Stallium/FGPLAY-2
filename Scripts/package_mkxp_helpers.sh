#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Scripts/dev/release-mac.sh points MKXP_ARTIFACT_ROOT at a Developer ID
# signed copy, so the shared development artifacts are never re-signed.
ARTIFACT_ROOT="${MKXP_ARTIFACT_ROOT:-$ROOT_DIR/BuildArtifacts/MKXP}"
BUNDLE_PATH=""
MODE="embed"
STRICT_VALIDATE=0
SIGNING_MODE="${MKXP_SIGNING_MODE:-dev}"
SIGNING_IDENTITY="${MKXP_SIGNING_IDENTITY:--}"
# "direct" is the notarized download and "store" the Mac App Store, where the
# helpers run inside the app's sandbox (FGPLAY_MAC_CHANNEL in project.yml).
CHANNEL="${FGPLAY_MAC_CHANNEL:-direct}"
POSITIONAL=()
AUDIT_VARIANTS=()

usage() {
  cat >&2 <<USAGE
Usage:
  $0 [--channel direct|store] [--signing-mode dev|release]
     [--signing-identity IDENTITY] /path/to/App.app
  $0 --validate-only [--strict] [--variant ruby18|ruby19|ruby30]
     [--signing-mode dev|release] [artifact-root]

--validate-only audits mkxp-z helper artifacts without copying, signing, or
rewriting bundles. --strict returns a non-zero status when audit warnings are
found, not only hard errors.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --validate-only) MODE="validate"; shift ;;
    --strict) STRICT_VALIDATE=1; shift ;;
    --signing-mode)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      SIGNING_MODE="$2"; shift 2 ;;
    --channel)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      CHANNEL="$2"; shift 2 ;;
    --signing-identity)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      SIGNING_IDENTITY="$2"; shift 2 ;;
    --variant)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      case "$2" in
        ruby18|ruby19|ruby30) AUDIT_VARIANTS+=("$2") ;;
        *) echo "Unsupported helper variant: $2" >&2; exit 1 ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --*) echo "Unknown option: $1" >&2; usage; exit 1 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

case "$SIGNING_MODE" in
  dev) ;;
  release)
    if [[ "$MODE" == "embed" && ( "$SIGNING_IDENTITY" == "-" || -z "$SIGNING_IDENTITY" ) ]]; then
      echo "Release packaging requires --signing-identity with a Developer ID Application identity." >&2
      exit 1
    fi
    if [[ "$MODE" == "embed" && "$SIGNING_IDENTITY" != "Developer ID Application:"* ]]; then
      echo "Release signing identity must start with 'Developer ID Application:': $SIGNING_IDENTITY" >&2
      exit 1
    fi
    ;;
  *) echo "Unsupported signing mode: $SIGNING_MODE" >&2; exit 1 ;;
esac

case "$CHANNEL" in
  direct) ;;
  store)
    if [[ "$SIGNING_MODE" == "release" ]]; then
      echo "Developer ID helpers are only for the direct download." >&2
      exit 1
    fi
    ;;
  *) echo "Unsupported channel: $CHANNEL" >&2; exit 1 ;;
esac

if [[ "${#POSITIONAL[@]}" -gt 1 ]]; then
  usage
  exit 1
fi
if [[ "$MODE" == "validate" ]]; then
  [[ "${#POSITIONAL[@]}" -eq 0 ]] || ARTIFACT_ROOT="${POSITIONAL[0]}"
else
  [[ "${#POSITIONAL[@]}" -eq 0 ]] || BUNDLE_PATH="${POSITIONAL[0]}"
fi

validation_errors=0
validation_warnings=0
validation_variant_records=""

validation_error() {
  echo "mkxp-helper-audit error: $*" >&2
  validation_errors=$((validation_errors + 1))
}

validation_warning() {
  echo "mkxp-helper-audit warning: $*" >&2
  validation_warnings=$((validation_warnings + 1))
}

json_field() {
  local path="$1"
  local key="$2"
  ruby -rjson -e 'path, key = ARGV; value = JSON.parse(File.read(path))[key]; puts value if value' "$path" "$key"
}

code_signature_info() {
  local code_path="$1"
  codesign -dv --verbose=4 "$code_path" 2>&1
}

audit_code_signature() {
  local code_path="$1"
  local label="$2"
  local expected_mode="$3"
  local signature_info

  if ! signature_info="$(code_signature_info "$code_path")"; then
    validation_error "$label is not code signed or cannot be inspected: $code_path"
    return
  fi

  if [[ "$expected_mode" == "release" ]]; then
    if grep -Eq 'Signature=adhoc|flags=.*adhoc' <<< "$signature_info"; then
      validation_error "$label is ad hoc signed but release signing is required: $code_path"
    fi
    if grep -Eq '^TeamIdentifier=(not set)?$' <<< "$signature_info"; then
      validation_error "$label has no signing team in release mode: $code_path"
    fi
    if ! grep -Fq 'Authority=Developer ID Application:' <<< "$signature_info"; then
      validation_error "$label is not signed by a Developer ID Application identity: $code_path"
    fi
  fi

  if ! codesign --verify --deep --strict --verbose=2 "$code_path" >/dev/null 2>&1; then
    validation_error "$label fails strict codesign verification: $code_path"
  fi
}

audit_macho_archs() {
  local binary_path="$1"
  local label="$2"
  local archs

  archs="$(lipo -archs "$binary_path" 2>/dev/null || true)"
  if [[ -z "$archs" ]]; then
    validation_error "$label has no readable Mach-O architectures: $binary_path"
    return
  fi

  if [[ "$archs" != "arm64" ]]; then
    validation_error "$label must be honestly thin arm64: $binary_path archs=[$archs]"
  fi
}

list_macho_files() {
  local root="$1"
  local candidate
  while IFS= read -r candidate; do
    if file -b "$candidate" 2>/dev/null | grep -q 'Mach-O'; then
      printf '%s\n' "$candidate"
    fi
  done < <(find "$root" -type f -print)
}

audit_macho_linkage() {
  local helper_app="$1"
  local binary_path="$2"
  local label="$3"
  local dep
  local resolved

  while IFS= read -r dep; do
    dep="${dep#${dep%%[![:space:]]*}}"
    dep="${dep%% (*}"
    [[ -n "$dep" ]] || continue
    case "$dep" in
      /System/*|/usr/lib/*) ;;
      @rpath/*)
        resolved="$helper_app/Contents/Frameworks/${dep#@rpath/}"
        if [[ ! -e "$resolved" ]]; then
          validation_error "$label has unresolved bundled dependency: $dep"
        fi
        ;;
      @loader_path/*)
        resolved="$(dirname "$binary_path")/${dep#@loader_path/}"
        if [[ ! -e "$resolved" ]]; then
          validation_error "$label has unresolved bundled dependency: $dep"
        fi
        ;;
      @executable_path/*)
        resolved="$helper_app/Contents/MacOS/${dep#@executable_path/}"
        if [[ ! -e "$resolved" ]]; then
          validation_error "$label has unresolved bundled dependency: $dep"
        fi
        ;;
      *) validation_error "$label links outside the app bundle: $dep" ;;
    esac
  done < <(otool -L -arch arm64 "$binary_path" 2>/dev/null | tail -n +2)
}

audit_executable_rpaths() {
  local executable="$1"
  local variant="$2"
  local rpaths
  rpaths="$(otool -l "$executable" | awk '/LC_RPATH/{seen=1;next} seen && /path /{print $2;seen=0}')"
  if ! grep -Fxq '@executable_path/../Frameworks' <<< "$rpaths"; then
    validation_error "$variant helper lacks @executable_path/../Frameworks LC_RPATH."
  fi
  if grep -Ev '^(@executable_path/\.\./Frameworks)?$' <<< "$rpaths" | grep -q .; then
    validation_error "$variant helper contains an unexpected LC_RPATH: [$rpaths]"
  fi
}

audit_probe_strings() {
  local helper_executable="$1"
  local variant_name="$2"
  local helper_strings_file
  local missing=()
  local required_probe_strings=(
    "compat_native_frame_probe"
    "render_ms="
    "swap_ms="
    "sleep_ms="
    "oversleep_ms="
    "sleep_margin_ms="
    "script_gap_ms="
    "hitch="
    "hitch33="
    "late_present_skip="
    "deadline_abs_skip_late"
    "coarse_wait="
    "final_wait="
    "spin_cap_ms="
    "[[MKXPZ_TELEMETRY_DROPPED]]"
    "[[MKXPZ_TELEMETRY_END]]"
    "[[MKXPZ_TELEMETRY_END_FAILED]]"
    "telemetry_dropped="
    "producer_mono_us="
    "telemetry_seq="
    "p50="
    "p95="
    "p99="
    "RPGMR_HELPER_CAPABILITY discord_offline_v2"
    "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_index_v1"
    "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_read_v2"
    "RPGMR_HELPER_CAPABILITY realidea_optional_attribute_rescue_v1"
    "RPGMR_HELPER_CAPABILITY realidea_file_mixin_byte_readers_v1"
    "realidea_savestate_invalid_next_to_return_v1"
    "RPGMR_HELPER_CAPABILITY audio_quality_policy_v1"
    "RPGMR_HELPER_CAPABILITY runtime_config_attestation_v1"
    "rpgmr-native-runtime-config-v1"
    "MKXPZ_CERTIFIED_RUNTIME_PROFILE"
  )

  helper_strings_file="$(mktemp)"
  if ! strings "$helper_executable" > "$helper_strings_file"; then
    rm -f "$helper_strings_file"
    validation_error "mkxp-z helper for $variant_name cannot be scanned for performance probes."
    return
  fi

  for needle in "${required_probe_strings[@]}"; do
    if ! grep -Fq "$needle" "$helper_strings_file"; then
      missing+=("$needle")
    fi
  done

  rm -f "$helper_strings_file"

  if [[ "${#missing[@]}" -gt 0 ]]; then
    validation_error "mkxp-z helper for $variant_name is missing required performance probe strings: ${missing[*]}"
  fi
}

validate_helper_artifact() {
  local variant_dir="$1"
  local variant_name
  local helper_app
  local metadata_path
  local artifact_source_stamp
  local requested_runtime
  local embedded_ruby_dylib
  local actual_executable
  local helper_executable
  local soundfont_path
  local ruby_dylib_path
  local artifact_architecture
  local artifact_signing_mode
  local artifact_executable_sha256
  local actual_executable_sha256
  local macho_path
  local plist_executable

  variant_name="$(basename "$variant_dir")"
  helper_app="$variant_dir/mkxp-z.app"
  metadata_path="$variant_dir/metadata.json"

  if [[ ! -d "$helper_app" ]]; then
    validation_error "Missing mkxp-z helper app for $variant_name: $helper_app"
    return
  fi

  if [[ ! -f "$metadata_path" ]]; then
    validation_error "Missing metadata for mkxp-z helper artifact: $variant_name"
    return
  fi

  artifact_source_stamp="$(json_field "$metadata_path" "sourceStamp")"
  requested_runtime="$(json_field "$metadata_path" "requestedRuntime")"
  embedded_ruby_dylib="$(json_field "$metadata_path" "embeddedRubyDylib")"
  actual_executable="$(json_field "$metadata_path" "actualExecutable")"
  artifact_architecture="$(json_field "$metadata_path" "architecture")"
  artifact_signing_mode="$(json_field "$metadata_path" "signingMode")"
  artifact_executable_sha256="$(json_field "$metadata_path" "executableSHA256")"

  if [[ -z "$artifact_source_stamp" ]]; then
    validation_error "mkxp-z helper artifact for $variant_name is missing sourceStamp metadata."
  else
    validation_variant_records+="$variant_name:$artifact_source_stamp"$'\n'
  fi

  if [[ -z "$actual_executable" ]]; then
    validation_error "mkxp-z helper artifact for $variant_name is missing actualExecutable metadata."
    return
  fi

  if [[ "$actual_executable" != "mkxp-z-arm64" ]]; then
    validation_error "Helper executable name is not honest arm64 naming for $variant_name: $actual_executable"
  fi
  if [[ "$artifact_architecture" != "arm64" ]]; then
    validation_error "Artifact metadata architecture must be arm64 for $variant_name: $artifact_architecture"
  fi
  if [[ "$artifact_signing_mode" != "$SIGNING_MODE" ]]; then
    validation_error "Artifact signing mode mismatch for $variant_name: metadata=$artifact_signing_mode requested=$SIGNING_MODE"
  fi

  helper_executable="$helper_app/Contents/MacOS/$actual_executable"
  if [[ ! -x "$helper_executable" ]]; then
    validation_error "Helper executable not found or not executable for $variant_name: $helper_executable"
    return
  fi
  actual_executable_sha256="$(shasum -a 256 "$helper_executable" | awk '{print $1}')"
  if [[ -z "$artifact_executable_sha256" || "$artifact_executable_sha256" != "$actual_executable_sha256" ]]; then
    validation_error "Helper executable SHA-256 metadata mismatch for $variant_name."
  fi
  for capability in discord_offline_v2 win32_constant_mapper_v2 \
    realidea_savestate_v1 realidea_audio_utilities_byte_index_v1 \
    realidea_audio_utilities_byte_read_v2 \
    realidea_optional_attribute_rescue_v1 \
    realidea_file_mixin_byte_readers_v1 \
    audio_quality_policy_v1 runtime_time_scale_v1 audio_turbo_mute_v1 \
    runtime_config_attestation_v1
  do
    if ! ruby -rjson -e '
      payload = JSON.parse(File.read(ARGV.fetch(0)))
      exit(Array(payload["capabilities"]).include?(ARGV.fetch(1)) ? 0 : 1)
    ' "$metadata_path" "$capability"; then
      validation_error "Helper metadata for $variant_name is missing capability $capability."
    fi
  done
  plist_executable="$(plutil -extract CFBundleExecutable raw -o - "$helper_app/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$plist_executable" != "$actual_executable" ]]; then
    validation_error "CFBundleExecutable does not match metadata for $variant_name: plist=$plist_executable metadata=$actual_executable"
  fi

  case "$variant_name:$requested_runtime:$embedded_ruby_dylib" in
    ruby18:1.8.7:libruby.1.8.7.dylib|ruby19:1.9.3:libruby.1.9.1.dylib|ruby30:3.0-compat:libruby.3.1.dylib)
      ;;
    *)
      validation_warning "Runtime metadata for $variant_name looks unexpected: requestedRuntime=$requested_runtime embeddedRubyDylib=$embedded_ruby_dylib"
      ;;
  esac

  audit_executable_rpaths "$helper_executable" "$variant_name"
  audit_probe_strings "$helper_executable" "$variant_name"

  win32_wrapper="$(find "$helper_app/Contents" -type f -path '*/preload/win32_wrap.rb' -print -quit)"
  if [[ -z "$win32_wrapper" ]] || ! grep -Fq 'rpgmr_win32_constant_name' "$win32_wrapper"; then
    validation_error "mkxp-z helper for $variant_name lacks the deterministic Win32 DLL constant mapper."
  fi

  while IFS= read -r macho_path; do
    audit_macho_archs "$macho_path" "$variant_name Mach-O"
    audit_macho_linkage "$helper_app" "$macho_path" "$variant_name Mach-O $(basename "$macho_path")"
    audit_code_signature "$macho_path" "$variant_name Mach-O $(basename "$macho_path")" "$artifact_signing_mode"
  done < <(list_macho_files "$helper_app/Contents")
  audit_code_signature "$helper_app" "$variant_name helper app" "$artifact_signing_mode"

  soundfont_path="$helper_app/Contents/Game/soundfont.sf2"
  if [[ ! -s "$soundfont_path" ]]; then
    validation_error "mkxp-z helper for $variant_name is missing soundfont.sf2; rebuild the helper."
  fi

  if [[ -n "$embedded_ruby_dylib" ]]; then
    ruby_dylib_path="$helper_app/Contents/Frameworks/$embedded_ruby_dylib"
    if [[ ! -f "$ruby_dylib_path" ]]; then
      validation_error "mkxp-z helper for $variant_name is missing embedded Ruby dylib: $embedded_ruby_dylib"
    else
      if ! otool -D "$ruby_dylib_path" 2>/dev/null | tail -n +2 | grep -Fxq "@rpath/$embedded_ruby_dylib"; then
        validation_error "$variant_name embedded Ruby dylib has an invalid install name: $embedded_ruby_dylib"
      fi
    fi
  fi

  if ! ruby -rjson -e '
      path = ARGV.fetch(0)
      payload = JSON.parse(File.read(path))
      exit(payload["midiSoundFont"] == "soundfont.sf2" ? 0 : 1)
    ' "$helper_app/Contents/Game/mkxp.json"; then
    validation_error "mkxp-z helper for $variant_name does not configure soundfont.sf2."
  fi
}

audit_variant_source_drift() {
  local ruby30_stamp
  local legacy
  local legacy_stamp

  ruby30_stamp="$(awk -F: '$1 == "ruby30" { print $2; exit }' <<< "$validation_variant_records")"
  if [[ -z "$ruby30_stamp" ]]; then
    return
  fi

  for legacy in ruby18 ruby19; do
    legacy_stamp="$(awk -F: -v variant="$legacy" '$1 == variant { print $2; exit }' <<< "$validation_variant_records")"
    if [[ -n "$legacy_stamp" && "$legacy_stamp" != "$ruby30_stamp" ]]; then
      validation_error "$legacy sourceStamp differs from ruby30. $legacy=$legacy_stamp ruby30=$ruby30_stamp"
    fi
  done
}

validate_all_artifacts() {
  local strict="$1"
  local required_variant
  local variant_dir
  local found_any=0

  validation_errors=0
  validation_warnings=0
  validation_variant_records=""

  if [[ "${#AUDIT_VARIANTS[@]}" -eq 0 ]]; then
    AUDIT_VARIANTS=(ruby18 ruby19 ruby30)
  fi

  if [[ ! -d "$ARTIFACT_ROOT" ]]; then
    validation_error "No mkxp-z helper artifacts found at $ARTIFACT_ROOT"
  else
    for required_variant in "${AUDIT_VARIANTS[@]}"; do
      if [[ ! -d "$ARTIFACT_ROOT/$required_variant/mkxp-z.app" ]]; then
        validation_error "Required mkxp-z helper variant is missing: $required_variant"
      fi
    done

    for variant_dir in "$ARTIFACT_ROOT"/*; do
      [[ -d "$variant_dir" ]] || continue
      required_variant="$(basename "$variant_dir")"
      if [[ " ${AUDIT_VARIANTS[*]} " != *" $required_variant "* ]]; then
        continue
      fi
      found_any=1
      validate_helper_artifact "$variant_dir"
    done

    if [[ "$found_any" -eq 0 ]]; then
      validation_error "No mkxp-z helper variant directories found at $ARTIFACT_ROOT"
    fi
  fi

  audit_variant_source_drift

  local current_source_stamp
  current_source_stamp="$("$ROOT_DIR/Scripts/mkxp_source_stamp.sh" "$ROOT_DIR/ThirdParty/mkxp-z")"
  while IFS=: read -r required_variant variant_stamp; do
    [[ -n "$required_variant" ]] || continue
    if [[ "$variant_stamp" != "$current_source_stamp" ]]; then
      validation_error "$required_variant was not built from the current mkxp-z tree: artifact=$variant_stamp current=$current_source_stamp"
    fi
  done <<< "$validation_variant_records"

  echo "mkxp-helper-audit summary: errors=$validation_errors warnings=$validation_warnings artifact_root=$ARTIFACT_ROOT"

  if [[ "$validation_errors" -gt 0 ]]; then
    return 1
  fi

  if [[ "$strict" -eq 1 && "$validation_warnings" -gt 0 ]]; then
    return 2
  fi

  return 0
}

if [[ "$MODE" == "validate" ]]; then
  validate_all_artifacts "$STRICT_VALIDATE"
  exit $?
fi

if [[ -z "$BUNDLE_PATH" ]]; then
  usage
  exit 1
fi

if [[ ! -d "$BUNDLE_PATH" ]]; then
  echo "App bundle not found: $BUNDLE_PATH" >&2
  exit 1
fi

if [[ "$BUNDLE_PATH" != *.app ]]; then
  echo "Target bundle is not an .app bundle: $BUNDLE_PATH" >&2
  exit 1
fi

if [[ -d "$BUNDLE_PATH/Contents" ]]; then
  RESOURCE_ROOT="$BUNDLE_PATH/Contents/Resources"
else
  echo "Skipping mkxp-z embed for non-macOS bundle: $BUNDLE_PATH"
  exit 0
fi

DEST_ROOT="$RESOURCE_ROOT/MKXP"
mkdir -p "$DEST_ROOT"
embed_stamp_file="$DEST_ROOT/.embed-stamp"
: > "$embed_stamp_file"

PRELOAD_SOURCE_ROOT="$ROOT_DIR/ThirdParty/mkxp-z/scripts/preload"
PRELOAD_DEST_ROOT="$RESOURCE_ROOT/MKXPPreloads"
if [[ ! -d "$PRELOAD_SOURCE_ROOT" ]]; then
  echo "Vendored mkxp-z preload scripts not found: $PRELOAD_SOURCE_ROOT" >&2
  exit 1
fi
mkdir -p "$PRELOAD_DEST_ROOT"
for preload_name in ruby_classic_wrap.rb mkxp_wrap.rb win32_wrap.rb fgplay_network_compat.rb portable_script_loader.rb save_folder.rb; do
  if [[ ! -s "$PRELOAD_SOURCE_ROOT/$preload_name" ]]; then
    echo "Missing vendored mkxp-z preload script: $PRELOAD_SOURCE_ROOT/$preload_name" >&2
    exit 1
  fi
  cp "$PRELOAD_SOURCE_ROOT/$preload_name" "$PRELOAD_DEST_ROOT/$preload_name"
done

# Network layer shared with the iOS engine, used as it is there.
SHARED_SCRIPT_ROOT="$ROOT_DIR/ThirdParty/mkxp-z-apple-mobile/scripts"
for shared_script in preload/http_compat.rb postload/pokemon_online_stubs.rb; do
  if [[ ! -s "$SHARED_SCRIPT_ROOT/$shared_script" ]]; then
    echo "Missing shared engine script: $SHARED_SCRIPT_ROOT/$shared_script" >&2
    exit 1
  fi
  cp "$SHARED_SCRIPT_ROOT/$shared_script" "$PRELOAD_DEST_ROOT/$(basename "$shared_script")"
done

# The iOS app's rbconfig.rb for the same Ruby 3.1: a game's own RubyGems needs it.
RUBY_CONFIG_SOURCE="$ROOT_DIR/IOSResources/Ruby/3.1.0/rbconfig.rb"
if [[ ! -s "$RUBY_CONFIG_SOURCE" ]]; then
  echo "Missing shared Ruby configuration: $RUBY_CONFIG_SOURCE" >&2
  exit 1
fi
mkdir -p "$RESOURCE_ROOT/MKXPRuby/3.1.0"
cp "$RUBY_CONFIG_SOURCE" "$RESOURCE_ROOT/MKXPRuby/3.1.0/rbconfig.rb"

LICENSE_SOURCE="$ROOT_DIR/ThirdParty/mkxp-z/assets/LICENSE.mkxp-z-with-https.txt"
NOTICE_SOURCE="$ROOT_DIR/THIRD_PARTY_NOTICES.md"
SDL_CONTROLLER_LICENSE_SOURCE="$ROOT_DIR/Licenses/SDL-GameControllerDB-zlib.txt"
FLUIDSYNTH_LICENSE_SOURCE="$ROOT_DIR/Licenses/FluidSynth-LGPL-2.1.txt"
GENERALUSER_LICENSE_SOURCE="$ROOT_DIR/Licenses/GeneralUser-GS-LICENSE.txt"
LIBERATION_LICENSE_SOURCE="$ROOT_DIR/Licenses/Liberation-OFL-1.1.txt"
FGPLAY_LICENSE_SOURCE="$ROOT_DIR/Licenses/FGplay-GPL-3.0.txt"
LIBARCHIVE_LICENSE_SOURCE="$ROOT_DIR/Licenses/libarchive-BSD.txt"
XZ_LICENSE_SOURCE="$ROOT_DIR/Licenses/XZ-Utils-0BSD.txt"
ENGINE_LIBRARIES_LICENSE_SOURCE="$ROOT_DIR/Licenses/Engine-Libraries.txt"
LICENSE_DEST_ROOT="$RESOURCE_ROOT/Licenses"
if [[ ! -s "$LICENSE_SOURCE" ]]; then
  echo "Missing mkxp-z distribution license: $LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$NOTICE_SOURCE" ]]; then
  echo "Missing third-party notices: $NOTICE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$SDL_CONTROLLER_LICENSE_SOURCE" ]]; then
  echo "Missing SDL_GameControllerDB license: $SDL_CONTROLLER_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$FLUIDSYNTH_LICENSE_SOURCE" ]]; then
  echo "Missing FluidSynth license: $FLUIDSYNTH_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$GENERALUSER_LICENSE_SOURCE" ]]; then
  echo "Missing GeneralUser GS license: $GENERALUSER_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$LIBERATION_LICENSE_SOURCE" ]]; then
  echo "Missing Liberation font license: $LIBERATION_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$FGPLAY_LICENSE_SOURCE" ]]; then
  echo "Missing FGplay license: $FGPLAY_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$LIBARCHIVE_LICENSE_SOURCE" ]]; then
  echo "Missing libarchive license: $LIBARCHIVE_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$XZ_LICENSE_SOURCE" ]]; then
  echo "Missing XZ Utils license: $XZ_LICENSE_SOURCE" >&2
  exit 1
fi
if [[ ! -s "$ENGINE_LIBRARIES_LICENSE_SOURCE" ]]; then
  echo "Missing engine library licenses: $ENGINE_LIBRARIES_LICENSE_SOURCE" >&2
  exit 1
fi
mkdir -p "$LICENSE_DEST_ROOT"
cp "$LICENSE_SOURCE" "$LICENSE_DEST_ROOT/mkxp-z-GPL-3.0.txt"
cp "$NOTICE_SOURCE" "$LICENSE_DEST_ROOT/THIRD_PARTY_NOTICES.md"
cp "$SDL_CONTROLLER_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/SDL-GameControllerDB-zlib.txt"
cp "$FLUIDSYNTH_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/FluidSynth-LGPL-2.1.txt"
cp "$GENERALUSER_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/GeneralUser-GS-LICENSE.txt"
cp "$LIBERATION_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/Liberation-OFL-1.1.txt"
cp "$FGPLAY_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/FGplay-GPL-3.0.txt"
cp "$LIBARCHIVE_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/libarchive-BSD.txt"
cp "$XZ_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/XZ-Utils-0BSD.txt"
cp "$ENGINE_LIBRARIES_LICENSE_SOURCE" "$LICENSE_DEST_ROOT/Engine-Libraries.txt"

sign_helper_app() {
  local app_path="$1"
  local sign_args=(--force --sign "$SIGNING_IDENTITY")
  local code_path

  if [[ ! -d "$app_path" ]]; then
    echo "Helper app not found for signing: $app_path" >&2
    exit 1
  fi

  xattr -dr com.apple.quarantine "$app_path" 2>/dev/null || true
  if [[ "$SIGNING_MODE" == "release" ]]; then
    sign_args+=(--timestamp --options runtime)
  elif [[ "$CHANNEL" == "store" ]]; then
    sign_args+=(--options runtime)
  fi
  while IFS= read -r code_path; do
    [[ -n "$code_path" ]] || continue
    codesign "${sign_args[@]}" "$code_path"
  done < <(list_macho_files "$app_path/Contents" | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
  if [[ "$CHANNEL" == "store" ]]; then
    # Only the two permissions that make it inherit the app's sandbox: with any
    # other the system closes the helper as soon as it starts.
    sign_args+=(--entitlements "$ROOT_DIR/MacResources/AppStoreHelper.entitlements")
  fi
  codesign "${sign_args[@]}" "$app_path"
  codesign --verify --deep --strict --verbose=2 "$app_path"
}

# The App Store wants every bundle to have its own identifier and version, and
# takes no bundle that names a program it does not have, as the engine's folder of
# pictures and fonts does. The engine opens that folder by its path.
identify_helper_app() {
  local variant_name="$1"
  local info_plist="$DEST_ROOT/$variant_name/mkxp-z.app/Contents/Info.plist"
  local assets_info_plist="$DEST_ROOT/$variant_name/mkxp-z.app/Contents/Resources/Assets.bundle/Contents/Info.plist"
  local app_info_plist="$BUNDLE_PATH/Contents/Info.plist"
  local app_identifier
  local key

  app_identifier="$(plutil -extract CFBundleIdentifier raw -o - "$app_info_plist")"
  plutil -replace CFBundleIdentifier -string "$app_identifier.engine-$variant_name" "$info_plist"
  for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw -o - "$app_info_plist")" "$info_plist"
  done
  plutil -replace CFBundleIdentifier -string "$app_identifier.engine-$variant_name.assets" "$assets_info_plist"
  plutil -remove CFBundleExecutable "$assets_info_plist"
}

# The three helpers bring the same soundbank and graphics libraries (some 44 MB
# each). The app keeps the ones in SHARED_VARIANT and the others use them from
# there: libraries through an extra rpath that stays inside the app, the
# soundbank because the app passes its path. Files that differ are left alone.
SHARED_VARIANT="ruby30"

share_repeated_files() {
  local variant_name="$1"
  local helper_app="$DEST_ROOT/$variant_name/mkxp-z.app"
  local shared_app="$DEST_ROOT/$SHARED_VARIANT/mkxp-z.app"
  local shared_rpath="@executable_path/../../../../$SHARED_VARIANT/mkxp-z.app/Contents/Frameworks"
  local file_path
  local relative_path
  local shares_library=0
  local executable
  local shared=()

  [[ "$variant_name" != "$SHARED_VARIANT" ]] || return 0
  for file_path in "$helper_app"/Contents/Game/soundfont.sf2 "$helper_app"/Contents/Frameworks/*.dylib; do
    relative_path="${file_path#"$helper_app"/}"
    [[ -f "$file_path" ]] && cmp -s "$file_path" "$shared_app/$relative_path" || continue
    rm -f "$file_path"
    shared+=("$relative_path")
    [[ "$relative_path" != *.dylib ]] || shares_library=1
  done
  [[ "${#shared[@]}" -gt 0 ]] || return 0

  if [[ "$shares_library" -eq 1 ]]; then
    while IFS= read -r executable; do
      if ! otool -l "$executable" | grep -Fq "path $shared_rpath "; then
        install_name_tool -add_rpath "$shared_rpath" "$executable" 2>/dev/null
      fi
    done < <(list_macho_files "$helper_app/Contents/MacOS")
  fi

  # The final step records their SHA-256, so a helper's identity still covers them.
  ruby -rjson -e '
    path, variant, *files = ARGV
    metadata = JSON.parse(File.read(path))
    metadata["sharedVariant"] = variant
    metadata["sharedFiles"] = files.sort.to_h { |file| [file, nil] }
    File.write(path, JSON.pretty_generate(metadata) + "\n")
  ' "$DEST_ROOT/$variant_name/metadata.json" "$SHARED_VARIANT" "${shared[@]}"
  echo "$variant_name uses ${#shared[@]} files from $SHARED_VARIANT"
}

if [[ ! -d "$ARTIFACT_ROOT" ]]; then
  echo "No mkxp-z helper artifacts found at $ARTIFACT_ROOT; skipping embed."
  exit 0
fi

validate_all_artifacts "$STRICT_VALIDATE"

embedded_variants=()
for variant_dir in "$ARTIFACT_ROOT"/*; do
  [[ -d "$variant_dir" ]] || continue
  variant_name="$(basename "$variant_dir")"
  helper_app="$variant_dir/mkxp-z.app"
  metadata_path="$variant_dir/metadata.json"
  [[ -d "$helper_app" ]] || continue

  if [[ ! -f "$metadata_path" ]]; then
    echo "Missing metadata for mkxp-z helper artifact: $variant_name" >&2
    exit 1
  fi

  artifact_source_stamp="$(ruby -rjson -e 'path = ARGV.fetch(0); puts JSON.parse(File.read(path)).fetch("sourceStamp")' "$metadata_path")"
  if [[ -z "$artifact_source_stamp" ]]; then
    echo "mkxp-z helper artifact for $variant_name is missing sourceStamp metadata." >&2
    exit 1
  fi

  printf '%s:%s\n' "$variant_name" "$artifact_source_stamp" >> "$embed_stamp_file"

  helper_executable="$(find "$helper_app/Contents/MacOS" -type f -print -quit)"
  if [[ -z "$helper_executable" ]]; then
    echo "Helper executable not found for $variant_name" >&2
    exit 1
  fi

  helper_strings_file="$(mktemp)"
  strings "$helper_executable" > "$helper_strings_file"

  if ! grep -q 'compat_native_frame_probe' "$helper_strings_file"; then
    rm -f "$helper_strings_file"
    echo "mkxp-z helper for $variant_name does not expose native frame probes; rebuild the helper." >&2
    exit 1
  fi

  if ! grep -q 'render_ms=' "$helper_strings_file" || \
     ! grep -q 'swap_ms=' "$helper_strings_file" || \
     ! grep -q 'sleep_ms=' "$helper_strings_file" || \
     ! grep -q 'oversleep_ms=' "$helper_strings_file" || \
     ! grep -q 'sleep_margin_ms=' "$helper_strings_file" || \
     ! grep -q 'script_gap_ms=' "$helper_strings_file" || \
     ! grep -q 'late_present_skip=' "$helper_strings_file" || \
     ! grep -q 'deadline_abs_skip_late' "$helper_strings_file" || \
     ! grep -q 'coarse_wait=' "$helper_strings_file" || \
     ! grep -q 'final_wait=' "$helper_strings_file" || \
     ! grep -q '\[\[MKXPZ_TELEMETRY_DROPPED\]\]' "$helper_strings_file" || \
     ! grep -q '\[\[MKXPZ_TELEMETRY_END\]\]' "$helper_strings_file" || \
     ! grep -q '\[\[MKXPZ_TELEMETRY_END_FAILED\]\]' "$helper_strings_file" || \
     ! grep -q 'telemetry_dropped=' "$helper_strings_file" || \
     ! grep -q 'producer_mono_us=' "$helper_strings_file" || \
     ! grep -q 'telemetry_seq=' "$helper_strings_file"; then
    rm -f "$helper_strings_file"
    echo "mkxp-z helper for $variant_name does not expose split pacing metrics and ordered telemetry transport; rebuild the helper." >&2
    exit 1
  fi

  rm -f "$helper_strings_file"

  soundfont_path="$helper_app/Contents/Game/soundfont.sf2"
  if [[ ! -s "$soundfont_path" ]]; then
    echo "mkxp-z helper for $variant_name is missing soundfont.sf2; rebuild the helper." >&2
    exit 1
  fi

  mkdir -p "$DEST_ROOT/$variant_name"
  ditto "$helper_app" "$DEST_ROOT/$variant_name/mkxp-z.app"
  cp "$metadata_path" "$DEST_ROOT/$variant_name/metadata.json"
  embedded_variants+=("$variant_name")
done

for variant_name in "${embedded_variants[@]}"; do
  share_repeated_files "$variant_name"
  [[ "$CHANNEL" != "store" ]] || identify_helper_app "$variant_name"
  sign_helper_app "$DEST_ROOT/$variant_name/mkxp-z.app"
done

# Apple signs the App Store's helpers again, so there the app also needs a
# fingerprint of their code that does not depend on the signature.
if [[ "$CHANNEL" == "store" ]]; then
  ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
    --update-resignable "$DEST_ROOT"
else
  ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
    --update "$DEST_ROOT"
fi
ruby "$ROOT_DIR/Scripts/synchronize_embedded_mkxp_metadata.rb" \
  --verify "$DEST_ROOT"

echo "Embedded mkxp-z helpers into $DEST_ROOT"
