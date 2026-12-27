#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/Scripts/rpgmr_pid_ownership.sh"
PROJECT_PATH="$ROOT_DIR/FGplay.xcodeproj"
SCHEME="AppleLauncher"
DERIVED_DATA="/tmp/RPGMakerRunnerDerivedData-gameplay-harness"
SOURCE_APP_SUPPORT="$HOME/Library/Application Support/RPGMakerRunner"
REQUESTED_GAME="all"
REPORT_ROOT=""
APP_BUNDLE_OVERRIDE=""
SEQUENCE_OVERRIDE=""
SEED_SAVES=""
CAMPAIGN_ID=""
CAMPAIGN_CREATED_AT=""
SKIP_BUILD=0
KEEP_SANDBOX=0
LAUNCH_TIMEOUT_SECONDS=90
PHASE_TIMEOUT_SECONDS=180
SELF_TEST=0
ACTIVE_APP_PID=""
ACTIVE_HELPER_PIDS=""
ACTIVE_SANDBOX=""
ACTIVE_KEEP_SANDBOX=0
PHASE_LAUNCH_ID=""
PHASE_BINDING_DIGEST=""
SANDBOX_HOME=""
SANDBOX_TMP=""
SANDBOX_XDG_CONFIG=""
SANDBOX_XDG_CACHE=""
SANDBOX_XDG_DATA=""

GAME_ROWS=(
  "Pokemon Anil|987C702A-313C-4771-BD13-638CF31B35D3"
  "Pokemon Iberia|12331747-D3AB-450A-882B-5A2E03C45834"
  "Pokemon Titan|A6561B99-0CFE-4E66-ABBE-723A123E9F73"
  "Pokemon Opalo|6D22C85B-3132-4BDD-A5E5-289C2DD74F89"
  "Pokemon Z|580E7623-7994-41B1-9F2A-67411B3EAE8C"
)

cleanup() {
  if [[ -n "$ACTIVE_APP_PID" ]] && kill -0 "$ACTIVE_APP_PID" >/dev/null 2>&1; then
    kill -TERM "$ACTIVE_APP_PID" >/dev/null 2>&1 || true
    sleep 0.2
    kill -KILL "$ACTIVE_APP_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$ACTIVE_HELPER_PIDS" ]]; then
    local helper_pid
    local owned_processes
    owned_processes="$(rpgmr_owned_helper_processes "$ACTIVE_HELPER_PIDS")"
    for helper_pid in $owned_processes; do
      kill -TERM "$helper_pid" >/dev/null 2>&1 || true
    done
    sleep 0.2
    owned_processes="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$ACTIVE_HELPER_PIDS")")"
    for helper_pid in $owned_processes; do
      kill -KILL "$helper_pid" >/dev/null 2>&1 || true
    done
  fi
  if [[ -n "$ACTIVE_SANDBOX" && -d "$ACTIVE_SANDBOX" && "$ACTIVE_KEEP_SANDBOX" -eq 0 ]]; then
    rm -rf "$ACTIVE_SANDBOX"
  fi
}

handle_signal() {
  local status="$1"
  trap - EXIT INT TERM
  cleanup
  exit "$status"
}

trap cleanup EXIT
trap 'handle_signal 130' INT
trap 'handle_signal 143' TERM

usage() {
  printf '%s\n' "Usage: $0 [--all | --game NAME_OR_UUID] [--sequence PATH] [--seed-saves PATH] [--campaign-id UUID] [--campaign-created-at ISO8601] [--app-bundle PATH | --skip-build] [--derived-data PATH] [--source-app-support PATH] [--report-root PATH] [--launch-timeout N] [--phase-timeout N] [--keep-sandbox] [--self-test]"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all)
      REQUESTED_GAME="all"
      shift
      ;;
    --game)
      REQUESTED_GAME="${2:?missing value for --game}"
      shift 2
      ;;
    --sequence)
      SEQUENCE_OVERRIDE="${2:?missing value for --sequence}"
      shift 2
      ;;
    --seed-saves)
      SEED_SAVES="${2:?missing value for --seed-saves}"
      shift 2
      ;;
    --campaign-id)
      CAMPAIGN_ID="${2:?missing value for --campaign-id}"
      shift 2
      ;;
    --campaign-created-at)
      CAMPAIGN_CREATED_AT="${2:?missing value for --campaign-created-at}"
      shift 2
      ;;
    --app-bundle)
      APP_BUNDLE_OVERRIDE="${2:?missing app bundle path}"
      SKIP_BUILD=1
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --derived-data)
      DERIVED_DATA="${2:?missing value for --derived-data}"
      shift 2
      ;;
    --source-app-support)
      SOURCE_APP_SUPPORT="${2:?missing value for --source-app-support}"
      shift 2
      ;;
    --report-root)
      REPORT_ROOT="${2:?missing value for --report-root}"
      shift 2
      ;;
    --launch-timeout)
      LAUNCH_TIMEOUT_SECONDS="${2:?missing value for --launch-timeout}"
      shift 2
      ;;
    --phase-timeout)
      PHASE_TIMEOUT_SECONDS="${2:?missing value for --phase-timeout}"
      shift 2
      ;;
    --keep-sandbox)
      KEEP_SANDBOX=1
      shift
      ;;
    --self-test)
      SELF_TEST=1
      shift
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

if [[ "$SELF_TEST" -eq 0 ]]; then
  if [[ -n "$CAMPAIGN_ID" || -n "$CAMPAIGN_CREATED_AT" ]]; then
    if [[ -z "$CAMPAIGN_ID" || -z "$CAMPAIGN_CREATED_AT" ]]; then
      printf 'campaign-id and campaign-created-at must be supplied together\n' >&2
      exit 2
    fi
  else
    CAMPAIGN_ID="$(uuidgen)"
    CAMPAIGN_CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  if ! ruby -rtime -e '
    id, created_at = ARGV
    abort("invalid campaign UUID") unless id.match?(/\A[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[1-5][0-9A-Fa-f]{3}-[89ABab][0-9A-Fa-f]{3}-[0-9A-Fa-f]{12}\z/)
    Time.iso8601(created_at)
  ' "$CAMPAIGN_ID" "$CAMPAIGN_CREATED_AT"; then
    printf 'invalid certification campaign identity or timestamp\n' >&2
    exit 2
  fi
fi

is_positive_integer() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
    *) [[ "$1" -gt 0 ]] ;;
  esac
}

session_screen_is_locked_from_text() {
  local session_text="${1-}"
  if [[ "$#" -eq 0 ]]; then
    session_text="$(/bin/cat)"
  fi
  /usr/bin/grep -Eq '"CGSSessionScreenIsLocked"[[:space:]]*=[[:space:]]*Yes' <<<"$session_text"
}

interactive_session_is_locked() {
  local session_state
  session_state="$(/usr/sbin/ioreg -n Root -d1 2>/dev/null)" || return 1
  session_screen_is_locked_from_text "$session_state"
}

prepare_sandbox_environment() {
  local sandbox="$1"
  local environment_root
  SANDBOX_HOME="$sandbox/Environment/home"
  SANDBOX_TMP="$sandbox/Environment/tmp"
  SANDBOX_XDG_CONFIG="$sandbox/Environment/xdg-config"
  SANDBOX_XDG_CACHE="$sandbox/Environment/xdg-cache"
  SANDBOX_XDG_DATA="$sandbox/Environment/xdg-data"
  mkdir -p "$SANDBOX_HOME" "$SANDBOX_TMP" "$SANDBOX_XDG_CONFIG" "$SANDBOX_XDG_CACHE" "$SANDBOX_XDG_DATA"
  for environment_root in "$SANDBOX_HOME" "$SANDBOX_TMP" "$SANDBOX_XDG_CONFIG" "$SANDBOX_XDG_CACHE" "$SANDBOX_XDG_DATA"; do
    case "$environment_root" in
      "$sandbox"/*) ;;
      *)
        printf 'Refusing unsafe environment root outside sandbox: %s\n' "$environment_root" >&2
        return 1
        ;;
    esac
  done
}

snapshot_external_state() {
  local source_root="$1"
  local game_id="$2"
  local output="$3"
  ruby -rdigest -rfind -rjson -e '
    source_root, game_id, output = ARGV
    entries = []
    capture = lambda do |path, scope, relative|
      begin
        stat = File.lstat(path)
      rescue Errno::ENOENT
        entries << { "scope" => scope, "relativePath" => relative, "type" => "missing" }
        next
      end
      base = {
        "scope" => scope,
        "relativePath" => relative,
        "mtimeNanoseconds" => (stat.mtime.to_r * 1_000_000_000).to_i
      }
      if stat.symlink?
        entries << base.merge("type" => "symlink", "destination" => File.readlink(path))
      elsif stat.directory?
        entries << base.merge("type" => "directory")
      elsif stat.file?
        entries << base.merge(
          "type" => "file",
          "size" => stat.size,
          "sha256" => Digest::SHA256.file(path).hexdigest
        )
      else
        entries << base.merge("type" => "other", "mode" => stat.mode)
      end
    end

    library = File.join(source_root, "library.json")
    diagnostics = File.join(source_root, "Diagnostics", "#{game_id}.ndjson")
    saves = File.join(source_root, "Saves", game_id)
    capture.call(library, "library", "library.json")
    capture.call(diagnostics, "diagnostics", "Diagnostics/#{game_id}.ndjson")
    if File.directory?(saves) && !File.symlink?(saves)
      capture.call(saves, "saves", "Saves/#{game_id}")
      Find.find(saves) do |path|
        next if path == saves
        relative = path.sub(%r{\A#{Regexp.escape(source_root)}/?}, "")
        capture.call(path, "saves", relative)
        Find.prune if File.symlink?(path)
      end
    else
      capture.call(saves, "saves", "Saves/#{game_id}")
    end
    File.write(output, JSON.pretty_generate(entries.sort_by { |entry| [entry["scope"], entry["relativePath"]] }))
  ' "$source_root" "$game_id" "$output"
}

seed_save_root() {
  local game_id="$1"
  local save_root="$2"
  local manifest="$3"
  local source="$SEED_SAVES/$game_id"
  [[ -z "$SEED_SAVES" ]] && return 0

  if [[ ! -d "$source" ]]; then
    if [[ "$REQUESTED_GAME" == "all" ]]; then
      printf 'Seed save directory for %s not found beneath %s\n' "$game_id" "$SEED_SAVES" >&2
      return 1
    fi
    source="$SEED_SAVES"
  fi

  ruby "$ROOT_DIR/Scripts/rpgmr_seed_save_copy.rb" \
    "$source" \
    "$save_root" \
    "$manifest" \
    "$game_id"
}

if ! is_positive_integer "$LAUNCH_TIMEOUT_SECONDS" || ! is_positive_integer "$PHASE_TIMEOUT_SECONDS"; then
  printf 'launch-timeout and phase-timeout must be positive integers\n' >&2
  exit 2
fi

run_self_test() {
  local temp_driver
  local temp_driver_error
  local sequence
  local environment_fixture
  local external_fixture
  local external_before
  local external_after
  local seed_fixture_root
  local seed_destination
  local seed_manifest
  /bin/bash -n "$0"
  session_screen_is_locked_from_text '"CGSSessionScreenIsLocked" = Yes' || {
    printf 'FAIL: locked interactive session fixture was not detected\n' >&2
    return 1
  }
  if session_screen_is_locked_from_text '"CGSSessionScreenIsLocked" = No'; then
    printf 'FAIL: unlocked interactive session fixture was rejected\n' >&2
    return 1
  fi
  ruby "$ROOT_DIR/Scripts/rpgmr_gameplay_report.rb" --self-test
  ruby "$ROOT_DIR/Scripts/rpgmr_seed_save_copy.rb" --self-test
  for sequence in "$ROOT_DIR"/Scripts/gameplay_sequences/*.sequence; do
    ruby "$ROOT_DIR/Scripts/rpgmr_gameplay_report.rb" --validate-sequence "$sequence" >/dev/null
  done
  temp_driver="$(mktemp /tmp/rpgmr-hid-input-self-test.XXXXXX)"
  rm -f "$temp_driver"
  xcrun swiftc "$ROOT_DIR/Scripts/rpgmr_hid_input.swift" -o "$temp_driver"
  "$temp_driver" 999999 return >/dev/null 2>&1 && {
    printf 'FAIL: input driver accepted a missing PID\n' >&2
    rm -f "$temp_driver"
    return 1
  }
  temp_driver_error="$(mktemp /tmp/rpgmr-hid-input-chord-self-test.XXXXXX)"
  if "$temp_driver" 999999 shift+right >/dev/null 2>"$temp_driver_error"; then
    printf 'FAIL: input driver accepted a missing PID for a Shift chord\n' >&2
    rm -f "$temp_driver" "$temp_driver_error"
    return 1
  fi
  if ! grep -q 'No running application for PID 999999' "$temp_driver_error"; then
    printf 'FAIL: input driver did not parse shift+right as a valid chord\n' >&2
    rm -f "$temp_driver" "$temp_driver_error"
    return 1
  fi
  rm -f "$temp_driver_error"
  rm -f "$temp_driver"
  environment_fixture="$(mktemp -d /tmp/rpgmr-gameplay-env-self-test.XXXXXX)"
  prepare_sandbox_environment "$environment_fixture"
  for sequence in "$SANDBOX_HOME" "$SANDBOX_TMP" "$SANDBOX_XDG_CONFIG" "$SANDBOX_XDG_CACHE" "$SANDBOX_XDG_DATA"; do
    case "$sequence" in
      "$environment_fixture"/*) [[ -d "$sequence" ]] ;;
      *)
        printf 'FAIL: environment root escaped sandbox: %s\n' "$sequence" >&2
        rm -rf "$environment_fixture"
        return 1
        ;;
    esac
  done
  env \
    "HOME=$SANDBOX_HOME" \
    "USERPROFILE=$SANDBOX_HOME" \
    "HOMEPATH=$SANDBOX_HOME" \
    "RPGMR_REAL_HOME=$SANDBOX_HOME" \
    "CFFIXED_USER_HOME=$SANDBOX_HOME" \
    "TMPDIR=$SANDBOX_TMP" \
    "TEMP=$SANDBOX_TMP" \
    "TMP=$SANDBOX_TMP" \
    "XDG_CONFIG_HOME=$SANDBOX_XDG_CONFIG" \
    "XDG_CACHE_HOME=$SANDBOX_XDG_CACHE" \
    "XDG_DATA_HOME=$SANDBOX_XDG_DATA" \
    ruby -e '
      sandbox = ARGV.fetch(0) + "/"
      keys = %w[HOME USERPROFILE HOMEPATH RPGMR_REAL_HOME CFFIXED_USER_HOME TMPDIR TEMP TMP XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME]
      escaped = keys.reject { |key| ENV.fetch(key, "").start_with?(sandbox) }
      abort("environment roots escaped sandbox: #{escaped.join(",")}") unless escaped.empty?
    ' "$environment_fixture"
  external_fixture="$environment_fixture/external"
  mkdir -p "$external_fixture/Saves/fixture" "$external_fixture/Diagnostics"
  printf '[]\n' >"$external_fixture/library.json"
  printf '{}\n' >"$external_fixture/Diagnostics/fixture.ndjson"
  printf 'save-v1\n' >"$external_fixture/Saves/fixture/Game.rxdata"
  external_before="$environment_fixture/external-before.json"
  external_after="$environment_fixture/external-after.json"
  snapshot_external_state "$external_fixture" fixture "$external_before"
  printf 'save-v2\n' >"$external_fixture/Saves/fixture/Game.rxdata"
  snapshot_external_state "$external_fixture" fixture "$external_after"
  if cmp -s "$external_before" "$external_after"; then
    printf 'FAIL: external-state snapshot did not detect mutation\n' >&2
    rm -rf "$environment_fixture"
    return 1
  fi
  seed_fixture_root="$environment_fixture/seed-saves"
  seed_destination="$environment_fixture/isolated/Saves/fixture"
  seed_manifest="$environment_fixture/report/seed-saves.json"
  mkdir -p "$seed_fixture_root/fixture"
  printf 'seed-v1\n' >"$seed_fixture_root/fixture/Game.rxdata"
  SEED_SAVES="$seed_fixture_root"
  REQUESTED_GAME="fixture"
  seed_save_root fixture "$seed_destination" "$seed_manifest"
  ruby -rjson -e '
    destination, manifest = ARGV
    payload = JSON.parse(File.read(manifest))
    abort("seed manifest game mismatch") unless payload.fetch("gameID") == "fixture"
    abort("seed manifest artifact mismatch") unless payload.fetch("saveArtifactCount") == 1
    abort("seed was not copied") unless File.binread(File.join(destination, "Game.rxdata")) == "seed-v1\n"
  ' "$seed_destination" "$seed_manifest"
  REQUESTED_GAME="all"
  if seed_save_root missing-game "$environment_fixture/missing/Saves" "$environment_fixture/missing/seed-saves.json" >/dev/null 2>&1; then
    printf 'FAIL: multi-game seed lookup fell back to the shared root\n' >&2
    rm -rf "$environment_fixture"
    return 1
  fi
  rm -rf "$environment_fixture"
  printf 'PASS rpgmr_gameplay_harness self-test (parser=%s, sandbox env roots, external mutation guard, validated seed copy, sequences, analyzer, HID driver)\n' "$BASH_VERSION"
}

if [[ "$SELF_TEST" -eq 1 ]]; then
  run_self_test
  exit 0
fi

if [[ -n "$SEQUENCE_OVERRIDE" && "$REQUESTED_GAME" == "all" ]]; then
  printf -- '--sequence requires one explicit --game\n' >&2
  exit 2
fi

SOURCE_LIBRARY="$SOURCE_APP_SUPPORT/library.json"
if [[ ! -f "$SOURCE_LIBRARY" ]]; then
  printf 'Source library not found: %s\n' "$SOURCE_LIBRARY" >&2
  exit 1
fi
if [[ -n "$SEED_SAVES" && ! -d "$SEED_SAVES" ]]; then
  printf 'Seed save directory not found: %s\n' "$SEED_SAVES" >&2
  exit 1
fi
if interactive_session_is_locked; then
  printf 'interactive_session_locked: macOS is locked, so HID events cannot reach the game. Unlock the session before running the gameplay harness. No game profile was evaluated.\n' >&2
  exit 78
fi
if [[ -z "$REPORT_ROOT" ]]; then
  REPORT_ROOT="$ROOT_DIR/BuildArtifacts/GameplayHarness/$(date -u +%Y%m%dT%H%M%SZ)"
fi
mkdir -p "$REPORT_ROOT/tools"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  xcodebuild -quiet build \
    -project "$PROJECT_PATH" \
    -scheme "$SCHEME" \
    -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_IDENTITY=-
fi

APP_BUNDLE="${APP_BUNDLE_OVERRIDE:-$DERIVED_DATA/Build/Products/Debug/FGplay 2.app}"
APP_BUNDLE="$(cd "$(dirname "$APP_BUNDLE")" && pwd -P)/$(basename "$APP_BUNDLE")"
APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/FGplay 2"
HELPER_ROOT="$APP_BUNDLE/Contents/Resources/MKXP"
if [[ ! -x "$APP_EXECUTABLE" ]]; then
  printf 'App executable not found: %s\n' "$APP_EXECUTABLE" >&2
  exit 1
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Contents/Info.plist")"
EXISTING_LAUNCHER_PIDS="$(pgrep -f "$APP_EXECUTABLE" 2>/dev/null || true)"
if [[ -n "$(printf '%s' "$EXISTING_LAUNCHER_PIDS" | tr -d '[:space:]')" ]]; then
  printf 'Refusing to start: this app bundle is already running (PID(s): %s). Close it first so normal quit cannot affect another session.\n' "$EXISTING_LAUNCHER_PIDS" >&2
  exit 1
fi
INPUT_DRIVER="$REPORT_ROOT/tools/rpgmr-hid-input"
xcrun swiftc "$ROOT_DIR/Scripts/rpgmr_hid_input.swift" -o "$INPUT_DRIVER"

request_exact_pid_focus() {
  local target_pid="$1"
  local owner_pid="$2"
  rpgmr_validate_new_helper_pid "$target_pid" "$owner_pid" "$HELPER_ROOT" || return 76
  /usr/bin/perl -e 'my $seconds = shift @ARGV; alarm $seconds; exec @ARGV or exit 127' \
    3 /usr/bin/osascript - "$target_pid" <<'APPLESCRIPT'
on run arguments
  set targetPID to item 1 of arguments as integer
  with timeout of 2 seconds
    tell application "System Events"
      set frontmost of first application process whose unix id is targetPID to true
    end tell
  end timeout
end run
APPLESCRIPT
}

matches_requested_game() {
  local name="$1"
  local game_id="$2"
  local requested_lower
  local name_lower
  local requested_upper
  requested_lower="$(printf '%s' "$REQUESTED_GAME" | tr '[:upper:]' '[:lower:]')"
  name_lower="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  requested_upper="$(printf '%s' "$REQUESTED_GAME" | tr '[:lower:]' '[:upper:]')"
  [[ "$REQUESTED_GAME" == "all" ]] ||
    [[ "$requested_lower" == *"$name_lower"* ]] ||
    [[ "$requested_upper" == "$game_id" ]]
}

create_isolated_library() {
  local sandbox="$1"
  local game_id="$2"
  mkdir -p "$sandbox"
  ruby -rjson -e '
    source_path, destination_path, requested_id = ARGV
    source = JSON.parse(File.read(source_path))
    game = source.find { |candidate| candidate.fetch("id", "").casecmp?(requested_id) }
    abort("Game not found in source library: #{requested_id}") unless game
    root = game["importedURL"] || game["sourceURL"]
    abort("Game root unavailable for #{requested_id}") if root.to_s.empty?
    isolated = Marshal.load(Marshal.dump(game))
    isolated["sourceMode"] = "external"
    isolated["sourceURL"] = root
    isolated.delete("importedURL")
    isolated["runtimeBackend"] = "nativeMKXP"
    isolated["normalizationStatus"] = "notRequired"
    isolated["certificationState"] = "candidate"
    File.write(destination_path, JSON.pretty_generate([isolated]))
  ' "$SOURCE_LIBRARY" "$sandbox/library.json" "$game_id"
}

snapshot_saves() {
  local save_root="$1"
  local output="$2"
  ruby -rdigest -rjson -e '
    root, output = ARGV
    entries = []
    if Dir.exist?(root)
      Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).sort.each do |path|
        next unless File.file?(path)
        next unless File.basename(path).match?(/\.(?:rxdata|rvdata|rvdata2|rpgsave|sav|save)\z/i)
        relative = path.sub(%r{\A#{Regexp.escape(root)}/?}, "")
        next if relative.empty?
        entries << {
          "relativePath" => relative,
          "size" => File.size(path),
          "sha256" => Digest::SHA256.file(path).hexdigest
        }
      end
    end
    File.write(output, JSON.pretty_generate(entries))
  ' "$save_root" "$output"
}

newest_first_frame_launch_id() {
  local diagnostics="$1"
  if [[ ! -f "$diagnostics" ]]; then
    return 0
  fi
  ruby -rjson -e '
    events = File.readlines(ARGV[0], chomp: true).map { |line| JSON.parse(line) rescue nil }.compact
    event = events.reverse.find do |candidate|
      !candidate["launchID"].to_s.empty? && candidate["source"].to_s == "startup_milestone" &&
        candidate["message"].to_s.include?("first_frame_presented")
    end
    print event["launchID"] if event
  ' "$diagnostics"
}

helper_pid_for_launch() {
  local candidates="$1"
  [[ "$(printf '%s\n' "$candidates" | awk 'NF { count += 1 } END { print count + 0 }')" -eq 1 ]] || return 1
  printf '%s\n' "$candidates"
}

wait_for_exit() {
  local pid="$1"
  local attempts="$2"
  local index=0
  while kill -0 "$pid" >/dev/null 2>&1 && [[ "$index" -lt "$attempts" ]]; do
    sleep 0.1
    index=$((index + 1))
  done
  ! kill -0 "$pid" >/dev/null 2>&1
}

log_execution() {
  local execution_file="$1"
  local phase="$2"
  local action="$3"
  local value="$4"
  local status="$5"
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$phase" "$action" "$value" "$status" >>"$execution_file"
}

certification_binding_digest() {
  local binding_directory="$1"
  ruby -rjson -rdigest -rtime -e '
    seed_path = File.join(ARGV[0], "certification-seed.json")
    profile_path = File.join(ARGV[0], "profile-payload.json")
    exit 2 unless File.file?(seed_path) && File.file?(profile_path)
    seed = JSON.parse(File.read(seed_path))
    fingerprint = seed["expectedFingerprint"]
    exit 2 unless seed["schemaVersion"] == 2 && fingerprint.is_a?(Hash)
    exit 2 unless seed["campaignID"].to_s.match?(/\A[0-9A-Fa-f-]{36}\z/)
    Time.iso8601(seed["createdAt"].to_s)
    exit 2 if seed["appVersion"].to_s.empty? || seed["appBuild"].to_s.empty?
    exit 2 unless %w[game profile helper app].all? { |key| fingerprint[key].to_s.match?(/\A[0-9a-f]{64}\z/) }
    profile_sha = Digest::SHA256.file(profile_path).hexdigest
    exit 2 unless profile_sha == fingerprint["profile"]
    print "#{Digest::SHA256.file(seed_path).hexdigest}:#{profile_sha}"
  ' "$binding_directory"
}

wait_for_certification_binding() {
  local binding_directory="$1"
  local attempt=0
  local digest=""
  while [[ "$attempt" -lt 300 ]]; do
    digest="$(certification_binding_digest "$binding_directory" 2>/dev/null || true)"
    if [[ -n "$digest" ]]; then
      printf '%s' "$digest"
      return 0
    fi
    sleep 0.1
    attempt=$((attempt + 1))
  done
  return 1
}

run_phase_actions() {
  local phase="$1"
  local helper_pid="$2"
  local sequence="$3"
  local execution_file="$4"
  local input_log="$5"
  local started_at
  local action_phase
  local action
  local arg1
  local arg2
  local arg3
  local arg4
  local arg5
  local extra
  local status
  local driver_status
  local line
  started_at="$(date +%s)"
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      ''|'#'*) continue ;;
    esac
    IFS='|' read -r action_phase action arg1 arg2 arg3 arg4 arg5 extra <<EOF
$line
EOF
    if [[ "$action_phase" != "$phase" && "$action_phase" != "both" ]]; then
      continue
    fi
    if [[ $(($(date +%s) - started_at)) -ge "$PHASE_TIMEOUT_SECONDS" ]]; then
      log_execution "$execution_file" "$phase" "timeout" "$PHASE_TIMEOUT_SECONDS" "failed"
      return 1
    fi
    case "$action" in
      wait)
        sleep "$arg1"
        log_execution "$execution_file" "$phase" "wait" "$arg1" "ok"
        ;;
      key)
        arg2="${arg2:-0.12}"
        arg3="${arg3:-1}"
        arg4="${arg4:-0.20}"
        arg5="${arg5:-0.50}"
        status="ok"
        if "$INPUT_DRIVER" "$helper_pid" "$arg1" "$arg2" "$arg3" "$arg4" >>"$input_log" 2>&1; then
          driver_status=0
        else
          driver_status=$?
        fi
        if [[ "$driver_status" -eq 75 ]]; then
          log_execution "$execution_file" "$phase" "focus-retry" "$arg1" "started"
          if ! request_exact_pid_focus "$helper_pid" "$ACTIVE_APP_PID" >>"$input_log" 2>&1; then
            log_execution "$execution_file" "$phase" "focus-system-events" "$arg1" "failed"
            driver_status=76
          else
            sleep 0.25
            if "$INPUT_DRIVER" "$helper_pid" "$arg1" "$arg2" "$arg3" "$arg4" >>"$input_log" 2>&1; then
              driver_status=0
            else
              driver_status=$?
            fi
          fi
        fi
        [[ "$driver_status" -eq 0 ]] || status="failed"
        log_execution "$execution_file" "$phase" "key" "$arg1" "$status"
        sleep "$arg5"
        if [[ "$status" != "ok" ]]; then
          return 1
        fi
        ;;
      checkpoint)
        log_execution "$execution_file" "$phase" "checkpoint" "$arg1" "ok"
        ;;
      expect-scene|expect-audio|note)
        :
        ;;
    esac
  done <"$sequence"
}

run_phase() {
  local phase="$1"
  local game_id="$2"
  local sandbox="$3"
  local sequence="$4"
  local game_report_dir="$5"
  local binding_directory="$6"
  local diagnostics="$sandbox/Diagnostics/$game_id.ndjson"
  local process_log="$game_report_dir/$phase-process.log"
  local execution_file="$game_report_dir/execution.tsv"
  local input_log="$game_report_dir/input-driver.log"
  local status_file="$game_report_dir/shutdown.tsv"
  local baseline_launch
  local app_pid
  local helper_pids=""
  local helper_pid=""
  local helper_launch_id=""
  local launch_id=""
  local launch_ok=0
  local actions_ok=0
  local elapsed=0
  local quit_requested=0
  local app_exit=0
  local normal_shutdown=0
  local remaining_helpers=""
  local orphan_count=0
  local forced_helper_cleanup=0
  local binding_digest=""

  PHASE_BINDING_DIGEST=""
  rm -f "$binding_directory/certification-seed.json" "$binding_directory/profile-payload.json"

  baseline_launch="$(newest_first_frame_launch_id "$diagnostics")"
  if ! prepare_sandbox_environment "$sandbox"; then
    log_execution "$execution_file" "$phase" "environment" "sandbox_roots_invalid" "failed"
    printf '%s\t0\t0\t0\n' "$phase" >>"$status_file"
    PHASE_LAUNCH_ID=""
    return 1
  fi
  {
    printf '%s\tHOME\t%s\n' "$phase" "$SANDBOX_HOME"
    printf '%s\tRPGMR_REAL_HOME\t%s\n' "$phase" "$SANDBOX_HOME"
    printf '%s\tTMPDIR\t%s\n' "$phase" "$SANDBOX_TMP"
    printf '%s\tXDG_CONFIG_HOME\t%s\n' "$phase" "$SANDBOX_XDG_CONFIG"
    printf '%s\tXDG_CACHE_HOME\t%s\n' "$phase" "$SANDBOX_XDG_CACHE"
    printf '%s\tXDG_DATA_HOME\t%s\n' "$phase" "$SANDBOX_XDG_DATA"
  } >>"$game_report_dir/environment-roots.tsv"
  env \
    "RPGMR_APP_SUPPORT_ROOT=$sandbox" \
    "HOME=$SANDBOX_HOME" \
    "USERPROFILE=$SANDBOX_HOME" \
    "HOMEPATH=$SANDBOX_HOME" \
    "RPGMR_REAL_HOME=$SANDBOX_HOME" \
    "CFFIXED_USER_HOME=$SANDBOX_HOME" \
    "TMPDIR=$SANDBOX_TMP" \
    "TEMP=$SANDBOX_TMP" \
    "TMP=$SANDBOX_TMP" \
    "XDG_CONFIG_HOME=$SANDBOX_XDG_CONFIG" \
    "XDG_CACHE_HOME=$SANDBOX_XDG_CACHE" \
    "XDG_DATA_HOME=$SANDBOX_XDG_DATA" \
    "RPGMR_AUTOLAUNCH_GAME_ID=$game_id" \
    "RPGMR_CERTIFICATION_SEED_DIR=$binding_directory" \
    "RPGMR_CERTIFICATION_CAMPAIGN_ID=$CAMPAIGN_ID" \
    "RPGMR_CERTIFICATION_CAMPAIGN_CREATED_AT=$CAMPAIGN_CREATED_AT" \
    "RPGMR_AUTOLAUNCH_DELAY_MS=300" \
    "RPGMR_GAMEPLAY_HARNESS=1" \
    "RPGMR_CERTIFICATION_INPUT_PROBE=1" \
    "MKXPZ_RGSS_TELEMETRY=1" \
    "MKXPZ_RGSS_TELEMETRY_LEVEL=summary" \
    "MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY=1" \
    "$APP_EXECUTABLE" >"$process_log" 2>&1 &
  app_pid="$!"
  ACTIVE_APP_PID="$app_pid"

  while [[ "$elapsed" -lt "$LAUNCH_TIMEOUT_SECONDS" ]]; do
    if ! kill -0 "$app_pid" >/dev/null 2>&1; then
      break
    fi
    launch_id="$(newest_first_frame_launch_id "$diagnostics")"
    helper_launch_id="$(rpgmr_latest_helper_launch_id "$diagnostics")"
    if [[ -n "$helper_launch_id" && "$helper_launch_id" != "$baseline_launch" ]]; then
      if ! helper_pids="$(rpgmr_capture_launch_helper_pids "$diagnostics" "$helper_launch_id" "$app_pid" "$HELPER_ROOT")"; then
        log_execution "$execution_file" "$phase" "helper-ownership" "invalid_pid_or_process_group" "failed"
        break
      fi
      ACTIVE_HELPER_PIDS="$(printf '%s\n%s\n' "$ACTIVE_HELPER_PIDS" "$helper_pids" | awk 'NF && !seen[$1]++ { print $1 }')"
    fi
    helper_pid="$(helper_pid_for_launch "$helper_pids" || true)"
    if [[ -n "$launch_id" && "$launch_id" != "$baseline_launch" && "$launch_id" == "$helper_launch_id" && -n "$helper_pid" ]]; then
      launch_ok=1
      break
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  PHASE_LAUNCH_ID="$launch_id"
  if [[ "$launch_ok" -eq 1 ]]; then
    if binding_digest="$(wait_for_certification_binding "$binding_directory")"; then
      PHASE_BINDING_DIGEST="$binding_digest"
      log_execution "$execution_file" "$phase" "campaign-binding" "$binding_digest" "ok"
      if run_phase_actions "$phase" "$helper_pid" "$sequence" "$execution_file" "$input_log"; then
        actions_ok=1
      fi
    else
      log_execution "$execution_file" "$phase" "campaign-binding" "missing_or_invalid" "failed"
    fi
  else
    log_execution "$execution_file" "$phase" "launch" "first_frame_or_helper_missing" "failed"
  fi

  helper_launch_id="$(rpgmr_latest_helper_launch_id "$diagnostics")"
  if [[ -n "$helper_launch_id" ]] &&
     helper_pids="$(rpgmr_capture_launch_helper_pids "$diagnostics" "$helper_launch_id" "$app_pid" "$HELPER_ROOT")"; then
    ACTIVE_HELPER_PIDS="$(printf '%s\n%s\n' "$ACTIVE_HELPER_PIDS" "$helper_pids" | awk 'NF && !seen[$1]++ { print $1 }')"
  else
    helper_pids=""
  fi
  if [[ "$(printf '%s\n' "$helper_pids" | awk 'NF { count += 1 } END { print count + 0 }')" -ne 1 ]] ||
     [[ "$helper_pids" != "$helper_pid" ]]; then
    actions_ok=0
    log_execution "$execution_file" "$phase" "helper-ownership" "changed_or_ambiguous" "failed"
  fi

  if osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1; then
    quit_requested=1
  else
    kill -TERM "$app_pid" >/dev/null 2>&1 || true
  fi
  if wait_for_exit "$app_pid" 50; then
    app_exit=1
  else
    kill -TERM "$app_pid" >/dev/null 2>&1 || true
    sleep 0.3
    kill -KILL "$app_pid" >/dev/null 2>&1 || true
    wait_for_exit "$app_pid" 10 || true
  fi
  wait "$app_pid" >/dev/null 2>&1 || true
  ACTIVE_APP_PID=""

  elapsed=0
  while [[ "$elapsed" -lt 30 ]]; do
    remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$ACTIVE_HELPER_PIDS")")"
    if [[ -z "$(printf '%s' "$remaining_helpers" | tr -d '[:space:]')" ]]; then
      break
    fi
    sleep 0.1
    elapsed=$((elapsed + 1))
  done
  remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$ACTIVE_HELPER_PIDS")")"
  orphan_count="$(printf '%s\n' "$remaining_helpers" | awk 'NF { count += 1 } END { print count + 0 }')"
  if [[ "$orphan_count" -gt 0 ]]; then
    forced_helper_cleanup=1
    for helper_pid in $remaining_helpers; do
      kill -TERM "$helper_pid" >/dev/null 2>&1 || true
    done
    sleep 0.3
    for helper_pid in $remaining_helpers; do
      kill -KILL "$helper_pid" >/dev/null 2>&1 || true
    done
  fi
  remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$ACTIVE_HELPER_PIDS")")"
  orphan_count="$(printf '%s\n' "$remaining_helpers" | awk 'NF { count += 1 } END { print count + 0 }')"
  if [[ "$orphan_count" -eq 0 ]]; then
    ACTIVE_HELPER_PIDS=""
  fi
  if [[ "$quit_requested" -eq 1 && "$app_exit" -eq 1 && "$forced_helper_cleanup" -eq 0 && "$orphan_count" -eq 0 ]]; then
    normal_shutdown=1
  fi
  printf '%s\t%s\t%s\t%s\n' "$phase" "$normal_shutdown" "$app_exit" "$orphan_count" >>"$status_file"
  [[ "$launch_ok" -eq 1 && "$actions_ok" -eq 1 && "$normal_shutdown" -eq 1 ]]
}

run_game() {
  local game_name="$1"
  local game_id="$2"
  local sequence="$ROOT_DIR/Scripts/gameplay_sequences/$game_id.sequence"
  local game_report_dir="$REPORT_ROOT/$game_id"
  local sandbox
  local save_root
  local diagnostics
  local save_launch_id=""
  local reload_launch_id=""
  local analyzer_exit=0
  local external_mutated=0
  local binding_directory
  local save_binding_digest=""
  local reload_binding_digest=""

  if [[ -n "$SEQUENCE_OVERRIDE" ]]; then
    sequence="$SEQUENCE_OVERRIDE"
  fi
  ruby "$ROOT_DIR/Scripts/rpgmr_gameplay_report.rb" --validate-sequence "$sequence" >/dev/null || return 2
  mkdir -p "$game_report_dir" || return 2
  binding_directory="$game_report_dir/binding"
  rm -rf "$binding_directory"
  mkdir -p "$binding_directory" || return 2
  sandbox="$(mktemp -d "/tmp/rpgmr-gameplay-${game_id}.XXXXXX")" || return 2
  ACTIVE_SANDBOX="$sandbox"
  ACTIVE_KEEP_SANDBOX="$KEEP_SANDBOX"
  create_isolated_library "$sandbox" "$game_id" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  save_root="$sandbox/Saves/$game_id"
  mkdir -p "$save_root" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  seed_save_root "$game_id" "$save_root" "$game_report_dir/seed-saves.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  snapshot_saves "$save_root" "$game_report_dir/saves-before.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  snapshot_external_state "$SOURCE_APP_SUPPORT" "$game_id" "$game_report_dir/external-state-before.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }

  if ! run_phase "save" "$game_id" "$sandbox" "$sequence" "$game_report_dir" "$binding_directory"; then
    printf 'WARN %s: save phase did not satisfy launch/input/shutdown checks\n' "$game_name" >&2
  fi
  save_launch_id="$PHASE_LAUNCH_ID"
  save_binding_digest="$PHASE_BINDING_DIGEST"
  snapshot_saves "$save_root" "$game_report_dir/saves-after-save.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  snapshot_saves "$save_root" "$game_report_dir/saves-before-reload.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  snapshot_external_state "$SOURCE_APP_SUPPORT" "$game_id" "$game_report_dir/external-state-after-save.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  if ! cmp -s "$game_report_dir/external-state-before.json" "$game_report_dir/external-state-after-save.json"; then
    external_mutated=1
    printf 'FAIL %s: external state changed during save phase; reload is cancelled and no automatic restoration will be attempted.\n' "$game_name" >&2
    log_execution "$game_report_dir/execution.tsv" "reload" "external-guard" "external_state_modified" "failed"
    printf 'reload\t0\t0\t0\n' >>"$game_report_dir/shutdown.tsv"
  fi

  if [[ "$external_mutated" -eq 0 ]]; then
    if ! run_phase "reload" "$game_id" "$sandbox" "$sequence" "$game_report_dir" "$binding_directory"; then
      printf 'WARN %s: reload phase did not satisfy launch/input/shutdown checks\n' "$game_name" >&2
    fi
    reload_launch_id="$PHASE_LAUNCH_ID"
    reload_binding_digest="$PHASE_BINDING_DIGEST"
  fi
  if [[ "$external_mutated" -eq 1 ]]; then
    cp "$game_report_dir/external-state-after-save.json" "$game_report_dir/external-state-after.json"
  else
    snapshot_external_state "$SOURCE_APP_SUPPORT" "$game_id" "$game_report_dir/external-state-after.json" || {
      [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
      ACTIVE_SANDBOX=""
      return 2
    }
  fi
  snapshot_saves "$save_root" "$game_report_dir/saves-after-reload.json" || {
    [[ "$KEEP_SANDBOX" -eq 1 ]] || rm -rf "$sandbox"
    ACTIVE_SANDBOX=""
    return 2
  }
  diagnostics="$sandbox/Diagnostics/$game_id.ndjson"
  if [[ -f "$diagnostics" ]]; then
    cp "$diagnostics" "$game_report_dir/diagnostics.ndjson"
  else
    : >"$game_report_dir/diagnostics.ndjson"
  fi
  cp "$sequence" "$game_report_dir/sequence.snapshot"

  if ruby "$ROOT_DIR/Scripts/rpgmr_gameplay_report.rb" \
    "$game_report_dir/diagnostics.ndjson" \
    "$game_report_dir/sequence.snapshot" \
    "$game_report_dir/execution.tsv" \
    "$game_report_dir/shutdown.tsv" \
    "$game_report_dir/saves-before.json" \
    "$game_report_dir/saves-after-save.json" \
    "$game_report_dir/saves-before-reload.json" \
    "$game_report_dir/saves-after-reload.json" \
    "$game_report_dir/external-state-before.json" \
    "$game_report_dir/external-state-after.json" \
    "$game_report_dir/gameplay-report.json" \
    "$game_id" \
    "$game_name" \
    "$save_launch_id" \
    "$reload_launch_id" \
    "$binding_directory/certification-seed.json" \
    "$save_binding_digest" \
    "$reload_binding_digest"; then
    printf 'PASS %s gameplay harness (no certification claim)\n' "$game_name"
  else
    analyzer_exit=1
    printf 'FAIL %s gameplay harness; inspect %s\n' "$game_name" "$game_report_dir/gameplay-report.json" >&2
  fi

  if [[ "$KEEP_SANDBOX" -eq 1 ]]; then
    printf 'Persistent isolated sandbox retained: %s\n' "$sandbox"
  else
    rm -rf "$sandbox"
  fi
  ACTIVE_SANDBOX=""
  return "$analyzer_exit"
}

selected_count=0
failed_count=0
for row in "${GAME_ROWS[@]}"; do
  IFS='|' read -r game_name game_id <<EOF
$row
EOF
  if ! matches_requested_game "$game_name" "$game_id"; then
    continue
  fi
  selected_count=$((selected_count + 1))
  if ! run_game "$game_name" "$game_id"; then
    failed_count=$((failed_count + 1))
  fi
done

if [[ "$selected_count" -eq 0 ]]; then
  printf 'No configured game matched: %s\n' "$REQUESTED_GAME" >&2
  exit 2
fi
printf 'Gameplay harness reports: %s\n' "$REPORT_ROOT"
if [[ "$failed_count" -gt 0 ]]; then
  printf '%s of %s gameplay harness runs failed (no certification state changed)\n' "$failed_count" "$selected_count" >&2
  exit 1
fi
