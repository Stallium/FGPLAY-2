#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/Scripts/rpgmr_pid_ownership.sh"
PROJECT_PATH="$ROOT_DIR/FGplay.xcodeproj"
SCHEME="AppleLauncher"
DERIVED_DATA="/tmp/RPGMakerRunnerDerivedData-certification-smoke"
SOURCE_APP_SUPPORT="$HOME/Library/Application Support/RPGMakerRunner"
RUNS=3
OBSERVE_SECONDS=30
SUSTAINED_SECONDS=0
STRICT_WARMUP_SECONDS=90
# Warm-up is included in run_observe_seconds. 115 seconds therefore leaves a
# 625-second measurement window, providing enough margin for 5-second pacing
# summaries to prove at least 600 complete seconds after boundary clipping.
STRICT_OBSERVATION_TAIL_SECONDS=115
STRICT_SCROLL_BURST_INTERVAL_SECONDS=6
STRICT_SCROLL_ROUTE_START_SECONDS=$((STRICT_WARMUP_SECONDS + STRICT_SCROLL_BURST_INTERVAL_SECONDS))
SKIP_BUILD=0
REQUESTED_GAME="all"
REPORT_ROOT=""
BEHAVIOR_PARITY_EVIDENCE=""
APP_BUNDLE_OVERRIDE=""
SEED_SAVES=""
CAMPAIGN_ID=""
CAMPAIGN_CREATED_AT=""
CURRENT_APP_PID=""
CURRENT_HELPER_PIDS=""
CURRENT_DIAGNOSTICS_FILE=""
CAFFEINATE_PID=""
CURRENT_ISOLATED_ROOT=""
INPUT_DRIVER=""
CURRENT_SHUTDOWN_LOG=""
HELPER_ROOT=""
SELF_TEST=0
SANDBOX_HOME=""
SANDBOX_TMP=""
SANDBOX_XDG_CONFIG=""
SANDBOX_XDG_CACHE=""
SANDBOX_XDG_DATA=""

cleanup_active_run() {
  if [[ -n "$CAFFEINATE_PID" ]]; then
    kill -TERM "$CAFFEINATE_PID" >/dev/null 2>&1 || true
    wait "$CAFFEINATE_PID" >/dev/null 2>&1 || true
    CAFFEINATE_PID=""
  fi
  if [[ "$(type -t refresh_owned_helpers 2>/dev/null || true)" == "function" && -n "$CURRENT_APP_PID" && -n "$CURRENT_DIAGNOSTICS_FILE" ]] && kill -0 "$CURRENT_APP_PID" >/dev/null 2>&1; then
    refresh_owned_helpers "$CURRENT_APP_PID" "$CURRENT_DIAGNOSTICS_FILE" || true
  fi
  if [[ -n "$CURRENT_APP_PID" ]] && kill -0 "$CURRENT_APP_PID" >/dev/null 2>&1; then
    kill -TERM "$CURRENT_APP_PID" >/dev/null 2>&1 || true
    sleep 0.3
    kill -KILL "$CURRENT_APP_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$CURRENT_HELPER_PIDS" ]]; then
    local helper_pid
    local owned_processes
    owned_processes="$(rpgmr_owned_helper_processes "$CURRENT_HELPER_PIDS")"
    for helper_pid in $owned_processes; do
      kill -TERM "$helper_pid" >/dev/null 2>&1 || true
    done
    sleep 0.3
    owned_processes="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$CURRENT_HELPER_PIDS")")"
    for helper_pid in $owned_processes; do
      kill -KILL "$helper_pid" >/dev/null 2>&1 || true
    done
    if [[ -n "$CURRENT_SHUTDOWN_LOG" ]]; then
      printf '%s\ttrap\tcleanup\tapp=%s helpers=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${CURRENT_APP_PID:-none}" "$(printf '%s' "$CURRENT_HELPER_PIDS" | tr '\n' ',')" >>"$CURRENT_SHUTDOWN_LOG" 2>/dev/null || true
    fi
  fi
  if [[ -n "$CURRENT_ISOLATED_ROOT" && -d "$CURRENT_ISOLATED_ROOT" ]]; then
    rm -rf "$CURRENT_ISOLATED_ROOT"
  fi
}

handle_signal() {
  local status="$1"
  trap - EXIT INT TERM
  cleanup_active_run
  exit "$status"
}

trap cleanup_active_run EXIT
trap 'handle_signal 130' INT
trap 'handle_signal 143' TERM

usage() {
  printf '%s\n' "Usage: $0 [--all | --game NAME_OR_UUID] [--runs N] [--observe-seconds N] [--strict-certification] [--behavior-parity-evidence PATH] [--seed-saves PATH] [--campaign-id UUID] [--campaign-created-at ISO8601] [--skip-build] [--app-bundle PATH] [--derived-data PATH] [--source-app-support PATH] [--report-root PATH] [--self-test]"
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
    --runs)
      RUNS="${2:?missing value for --runs}"
      shift 2
      ;;
    --observe-seconds)
      OBSERVE_SECONDS="${2:?missing value for --observe-seconds}"
      shift 2
      ;;
    --strict-certification)
      SUSTAINED_SECONDS=600
      shift
      ;;
    --behavior-parity-evidence)
      BEHAVIOR_PARITY_EVIDENCE="${2:?missing value for --behavior-parity-evidence}"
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
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --app-bundle)
      APP_BUNDLE_OVERRIDE="${2:?missing app bundle path}"
      SKIP_BUILD=1
      shift 2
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

resolve_game_root() {
  local game_id="$1"
  ruby -rjson -ruri -e '
    library_path, game_id = ARGV
    records = JSON.parse(File.read(library_path))
    record = records.find { |candidate| candidate.fetch("id", "").casecmp?(game_id) }
    abort("Game not found in source library: #{game_id}") unless record
    raw = record["importedURL"] || record["sourceURL"]
    abort("Game root unavailable for #{game_id}") if raw.to_s.empty?
    path = if raw.to_s.start_with?("file:")
             URI.decode_www_form_component(URI.parse(raw).path)
           else
             raw.to_s
           end
    path = File.expand_path(path)
    abort("Game root is not a directory: #{path}") unless File.directory?(path)
    print path
  ' "$SOURCE_LIBRARY" "$game_id"
}

certification_game_title_from_library() {
  local library_path="$1"
  local game_id="$2"
  ruby -rjson -e '
    library_path, game_id = ARGV
    records = JSON.parse(File.read(library_path))
    record = records.find { |candidate| candidate.fetch("id", "").casecmp?(game_id) }
    abort("Game not found in certification library: #{game_id}") unless record
    title = record["title"].to_s
    abort("Certification game title is empty: #{game_id}") if title.strip.empty?
    print title
  ' "$library_path" "$game_id"
}

snapshot_game_artifacts() {
  local game_root="$1"
  local game_id="$2"
  local output="$3"
  ruby -rdigest -rfind -rjson -rpathname -e '
    root, game_id, output = ARGV
    root = File.expand_path(root)
    abort("game root missing: #{root}") unless File.directory?(root)
    relevant_directories = %w[data graphics audio pbs fonts movies scripts plugins]
    canonical_files = %w[game.ini mkxp.json mkxp.conf game.rxproj game.rvproj game.rvproj2]
    children = Dir.children(root).map { |name| File.join(root, name) }
    canonical_roots = children.select do |path|
      name = File.basename(path).downcase
      canonical_files.include?(name) || (relevant_directories.include?(name) && File.directory?(path) && !File.symlink?(path))
    end
    guard_roots = canonical_roots.dup
    children.each do |path|
      name = File.basename(path)
      if name.match?(/\Amkxp.*\.(?:json|conf)\z/i) ||
         name.casecmp?("LastSave.dat") ||
         name.match?(/\.(?:rxdata|rvdata2?|rpgsave|sav|save)\z/i)
        guard_roots << path
      end
    end

    # Ruby labels filesystem paths ASCII-8BIT when the launcher has no locale
    # (the hermetic XCTest environment deliberately exercises this). Validate
    # the same bytes as UTF-8 before NFC sorting and JSON serialization. Raw
    # bytes remain the secondary sort key and the sole digest input.
    valid_utf8 = lambda do |value|
      utf8_value = value.dup.force_encoding(Encoding::UTF_8)
      utf8_value.valid_encoding? ? utf8_value : utf8_value.encode(
        Encoding::UTF_8,
        invalid: :replace,
        undef: :replace,
        replace: "\uFFFD"
      )
    end
    path_sort_key = lambda do |value|
      [valid_utf8.call(value).unicode_normalize(:nfc).b, value.b]
    end

    tree = lambda do |roots, include_missing_last_save|
      nodes = []
      roots.each do |tree_root|
        next unless File.exist?(tree_root) || File.symlink?(tree_root)
        nodes << tree_root
        if File.directory?(tree_root) && !File.symlink?(tree_root)
          Find.find(tree_root) { |path| nodes << path unless path == tree_root }
        end
      end
      unique = nodes.each_with_object({}) { |path, memo| memo[File.expand_path(path)] ||= path }
      entries = unique.values.reject { |path| File.basename(path) == ".DS_Store" }.map do |path|
        relative = Pathname.new(path).relative_path_from(Pathname.new(root)).to_s
        # Foundation exposes filesystem paths in canonical decomposed form on
        # macOS. Hash those exact NFD bytes so this independent Ruby guard
        # matches GameCertificationArtifactHasher for Unicode filenames.
        relative = valid_utf8.call(relative).unicode_normalize(:nfd)
        stat = File.lstat(path)
        if stat.symlink?
          { "relativePath" => relative, "type" => "symlink", "destination" => File.readlink(path), "digestLine" => "L|#{relative}|#{File.readlink(path)}" }
        elsif stat.directory?
          # Foundation preserves the trailing slash of directory URLs in the
          # canonical Swift artifact hasher. Keep that byte in both ordering
          # and digest input so the independent Ruby guard matches exactly.
          relative = "#{relative}/" unless relative.end_with?("/")
          { "relativePath" => relative, "type" => "directory", "digestLine" => "D|#{relative}" }
        elsif stat.file?
          sha = Digest::SHA256.file(path).hexdigest
          { "relativePath" => relative, "type" => "file", "size" => stat.size, "sha256" => sha, "digestLine" => "F|#{relative}|#{sha}" }
        end
      end.compact.sort_by { |entry| path_sort_key.call(entry.fetch("relativePath")) }
      if include_missing_last_save && !entries.any? { |entry| entry["relativePath"].casecmp?("LastSave.dat") }
        entries << { "relativePath" => "LastSave.dat", "type" => "missing", "digestLine" => "M|LastSave.dat" }
        entries.sort_by! { |entry| path_sort_key.call(entry.fetch("relativePath")) }
      end
      digest_bytes = entries.map { |entry| entry.fetch("digestLine").b }.join("\n".b)
      digest = Digest::SHA256.hexdigest(digest_bytes)
      public_entries = entries.map do |entry|
        public_entry = entry.reject { |key, _| key == "digestLine" }
        %w[relativePath destination].each do |key|
          next unless public_entry[key]
          public_entry[key] = valid_utf8.call(public_entry[key])
        end
        public_entry
      end
      [digest, public_entries]
    end

    certification_fingerprint, canonical_entries = tree.call(canonical_roots, false)
    guarded_fingerprint, guarded_entries = tree.call(guard_roots, true)
    payload = {
      "schemaVersion" => 1,
      "gameID" => game_id,
      "gameRootPath" => root,
      "certificationFingerprint" => certification_fingerprint,
      "guardedFingerprint" => guarded_fingerprint,
      "canonicalEntries" => canonical_entries,
      "guardedEntries" => guarded_entries
    }
    File.write(output, JSON.pretty_generate(payload))
  ' "$game_root" "$game_id" "$output"
}

verify_game_artifacts_after_run() {
  local game_root="$1"
  local game_id="$2"
  local run_dir="$3"
  local game_name="$4"
  local run_index="$5"
  local before="$run_dir/game-artifacts-before.json"
  local after="$run_dir/game-artifacts-after.json"
  if [[ ! -f "$before" ]]; then
    printf 'FAIL %s run %s: game-artifacts-before.json is missing\n' "$game_name" "$run_index" >&2
    return 1
  fi
  if ! snapshot_game_artifacts "$game_root" "$game_id" "$after"; then
    printf 'FAIL %s run %s: game artifact after-run snapshot could not be created\n' "$game_name" "$run_index" >&2
    return 1
  fi
  if ! cmp -s "$before" "$after"; then
    printf 'FAIL %s run %s: relevant game assets or root LastSave.dat changed during certification smoke\n' "$game_name" "$run_index" >&2
    return 1
  fi
}

verify_external_state_after_run() {
  local game_id="$1"
  local run_dir="$2"
  local game_name="$3"
  local run_index="$4"
  local before="$run_dir/external-state-before.json"
  local after="$run_dir/external-state-after.json"
  if [[ ! -f "$before" ]]; then
    printf 'FAIL %s run %s: external-state-before.json is missing\n' "$game_name" "$run_index" >&2
    return 1
  fi
  if ! snapshot_external_state "$SOURCE_APP_SUPPORT" "$game_id" "$after"; then
    printf 'FAIL %s run %s: external state after-run snapshot could not be created\n' "$game_name" "$run_index" >&2
    return 1
  fi
  if ! cmp -s "$before" "$after"; then
    printf 'FAIL %s run %s: external library, diagnostics, or saves changed during isolated certification smoke\n' "$game_name" "$run_index" >&2
    return 1
  fi
}

verify_run_guards_after_run() {
  local game_root="$1"
  local game_id="$2"
  local run_dir="$3"
  local game_name="$4"
  local run_index="$5"
  local failed=0
  verify_external_state_after_run "$game_id" "$run_dir" "$game_name" "$run_index" || failed=1
  verify_game_artifacts_after_run "$game_root" "$game_id" "$run_dir" "$game_name" "$run_index" || failed=1
  return "$failed"
}

pid_directed_cooperative_terminate() {
  local app_pid="$1"
  osascript -l JavaScript -e '
    function run(argv) {
      ObjC.import("AppKit");
      const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(parseInt(argv[0], 10));
      if (app.isNil()) return "absent";
      return app.terminate ? "requested" : "rejected";
    }
  ' "$app_pid"
}

process_is_running() {
  local pid="$1"
  local state
  kill -0 "$pid" >/dev/null 2>&1 || return 1
  state="$(ps -o stat= -p "$pid" 2>/dev/null | awk 'NF { print $1; exit }')"
  [[ -n "$state" && "$state" != Z* ]]
}

helper_pid_for_launch() {
  local candidates="$1"
  [[ "$(printf '%s\n' "$candidates" | awk 'NF { count += 1 } END { print count + 0 }')" -eq 1 ]] || return 1
  printf '%s\n' "$candidates"
}

refresh_owned_helpers() {
  local app_pid="$1"
  local diagnostics="$2"
  local launch_id
  local captured
  launch_id="$(rpgmr_latest_helper_launch_id "$diagnostics")"
  [[ -n "$launch_id" ]] || return 0
  captured="$(rpgmr_capture_launch_helper_pids "$diagnostics" "$launch_id" "$app_pid" "$HELPER_ROOT")" || return 2
  CURRENT_HELPER_PIDS="$(printf '%s\n%s\n' "$CURRENT_HELPER_PIDS" "$captured" | awk 'NF && !seen[$1]++ { print $1 }')"
}

shutdown_run_processes() {
  local app_pid="$1"
  local log_file="$2"
  local require_cooperative="${3:-0}"
  local attempts=0
  local cooperative_result="absent"
  local forced_shutdown=0
  local helper_pid
  local helper_roots
  local helper_count
  local owned_processes=""
  local remaining_helpers=""
  if process_is_running "$app_pid" && [[ -n "$CURRENT_DIAGNOSTICS_FILE" ]]; then
    refresh_owned_helpers "$app_pid" "$CURRENT_DIAGNOSTICS_FILE" || true
  fi
  helper_roots="$CURRENT_HELPER_PIDS"
  helper_count="$(printf '%s\n' "$helper_roots" | awk 'NF { count += 1 } END { print count + 0 }')"
  mkdir -p "$(dirname "$log_file")"
  if process_is_running "$app_pid"; then
    cooperative_result="$(pid_directed_cooperative_terminate "$app_pid" 2>/dev/null || printf 'error')"
    printf '%s\tapp\tcooperative\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$cooperative_result" >>"$log_file"
    while process_is_running "$app_pid" && [[ "$attempts" -lt 30 ]]; do
      sleep 0.1
      attempts=$((attempts + 1))
    done
  else
    printf '%s\tapp\tcooperative\tabsent\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
  fi
  if process_is_running "$app_pid"; then
    forced_shutdown=1
    printf '%s\tapp\tTERM\trequested\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
    kill -TERM "$app_pid" >/dev/null 2>&1 || true
    attempts=0
    while process_is_running "$app_pid" && [[ "$attempts" -lt 10 ]]; do
      sleep 0.1
      attempts=$((attempts + 1))
    done
  else
    printf '%s\tapp\tTERM\tnot-needed\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
  fi
  if process_is_running "$app_pid"; then
    forced_shutdown=1
    printf '%s\tapp\tKILL\trequested\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
    kill -KILL "$app_pid" >/dev/null 2>&1 || true
  else
    printf '%s\tapp\tKILL\tnot-needed\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
  fi
  wait "$app_pid" >/dev/null 2>&1 || true
  [[ "$CURRENT_APP_PID" == "$app_pid" ]] && CURRENT_APP_PID=""

  if [[ -n "$helper_roots" ]]; then
    attempts=0
    remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$helper_roots")")"
    while [[ -n "$remaining_helpers" && "$attempts" -lt 30 ]]; do
      sleep 0.1
      attempts=$((attempts + 1))
      remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$helper_roots")")"
    done
    if [[ -n "$remaining_helpers" ]]; then
      forced_shutdown=1
      printf '%s\thelpers\tTERM\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(printf '%s' "$remaining_helpers" | tr '\n' ',')" >>"$log_file"
      for helper_pid in $remaining_helpers; do kill -TERM "$helper_pid" >/dev/null 2>&1 || true; done
      sleep 0.5
    fi
    remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$helper_roots")")"
    if [[ -n "$remaining_helpers" ]]; then
      forced_shutdown=1
      printf '%s\thelpers\tKILL\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(printf '%s' "$remaining_helpers" | tr '\n' ',')" >>"$log_file"
      for helper_pid in $remaining_helpers; do kill -KILL "$helper_pid" >/dev/null 2>&1 || true; done
      sleep 0.2
    else
      remaining_helpers=""
      printf '%s\thelpers\tcleanup\tabsent\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
    fi
  fi

  remaining_helpers="$(rpgmr_live_pids "$(rpgmr_owned_helper_processes "$helper_roots")")"
  if process_is_running "$app_pid" || [[ -n "$(printf '%s' "$remaining_helpers" | tr -d '[:space:]')" ]]; then
    printf '%s\tresult\tFAIL\tapp_or_helpers_alive\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
    return 1
  fi
  if [[ "$require_cooperative" == "1" && "$forced_shutdown" -ne 0 ]]; then
    printf '%s\tresult\tFAIL\tforced_shutdown_required\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
    return 1
  fi
  if [[ "$helper_count" -ne 1 ]]; then
    printf '%s\tresult\tFAIL\thelper_ownership_count=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$helper_count" >>"$log_file"
    return 1
  fi
  printf '%s\tresult\tPASS\tapp_and_helpers_absent\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log_file"
  CURRENT_HELPER_PIDS=""
}

strict_probe_key_for_elapsed() {
  local elapsed="$1"
  local observation_seconds="$2"
  local game_id="${3:-}"
  local burst_index
  local full_cycle_bursts

  # The legacy games below load into verified, obstacle-free horizontal
  # corridors. Alternate short bursts throughout the strict window so player
  # traversal, frame pacing and visible-input latency are measured together.
  # Pokemon Z deliberately does not use this route: its independently verified
  # sparse route below must remain byte-for-byte equivalent in behaviour.
  case "$game_id" in
    12331747-D3AB-450A-882B-5A2E03C45834|A6561B99-0CFE-4E66-ABBE-723A123E9F73|6D22C85B-3132-4BDD-A5E5-289C2DD74F89)
      full_cycle_bursts=$((((observation_seconds - STRICT_SCROLL_ROUTE_START_SECONDS - 4) / (STRICT_SCROLL_BURST_INTERVAL_SECONDS * 10)) * 10))
      if [[ "$elapsed" -ge "$STRICT_SCROLL_ROUTE_START_SECONDS" &&
            $(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) % STRICT_SCROLL_BURST_INTERVAL_SECONDS)) -eq 0 ]]; then
        burst_index=$(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) / STRICT_SCROLL_BURST_INTERVAL_SECONDS))
        if [[ "$burst_index" -ge "$full_cycle_bursts" ]]; then
          return 1
        fi
        # Each ten-burst cycle keeps walk and dash displacement independent.
        # Six equal walk pulses stay on the verified left side of the seed and
        # return to centre, followed by four equal dash pulses that do the
        # same. Equal holds avoid timing-dependent overshoot into nearby map
        # events while still spanning several 40 FPS input polls.
        case $((burst_index % 10)) in
          0|1|4|6|7) printf 'left\n' ;;
          2|3|5|8|9) printf 'right\n' ;;
        esac
        return 0
      fi
      # Legacy corridor routes are composed exclusively of full ten-burst
      # cycles. Do not fall through to the sparse route's final probes.
      return 1
      ;;
  esac
  case "$elapsed" in
    90)  printf 'right\n'; return 0 ;;
    210) printf 'left\n'; return 0 ;;
    330) printf 'up\n'; return 0 ;;
    450)
      # Pokemon Z's seeded certification map has a verified horizontal path
      # at y=7. Turning right here reaches a fourth distinct coordinate
      # instead of retracing the preceding upward movement.
      if [[ "$game_id" == "580E7623-7994-41B1-9F2A-67411B3EAE8C" ]]; then
        printf 'right\n'
      else
        printf 'down\n'
      fi
      return 0
      ;;
    570) printf 'left\n'; return 0 ;;
  esac
  if [[ "$observation_seconds" -ge 10 && "$elapsed" -eq $((observation_seconds - 4)) ]]; then
    printf 'left\n'
    return 0
  fi
  if [[ "$observation_seconds" -ge 10 && "$elapsed" -eq $((observation_seconds - 2)) ]]; then
    printf 'right\n'
    return 0
  fi
  return 1
}

strict_probe_hid_input_for_elapsed() {
  local elapsed="$1"
  local game_id="$2"
  local analysis_mode="$3"
  local direction="$4"
  local burst_index

  # Exercise both walking and running in balanced per-mode subcycles.
  # This is strict-only and limited to the three verified legacy corridors.
  if [[ "$analysis_mode" == "strict" &&
        "$elapsed" -ge "$STRICT_SCROLL_ROUTE_START_SECONDS" &&
        $(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) % STRICT_SCROLL_BURST_INTERVAL_SECONDS)) -eq 0 ]]; then
    case "$game_id" in
      12331747-D3AB-450A-882B-5A2E03C45834|A6561B99-0CFE-4E66-ABBE-723A123E9F73|6D22C85B-3132-4BDD-A5E5-289C2DD74F89)
        burst_index=$(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) / STRICT_SCROLL_BURST_INTERVAL_SECONDS))
        if [[ $((burst_index % 10)) -ge 6 ]]; then
          printf 'shift+%s\n' "$direction"
          return 0
        fi
        ;;
    esac
  fi
  printf '%s\n' "$direction"
}

strict_probe_hold_seconds_for_elapsed() {
  local elapsed="$1"
  local game_id="$2"
  local analysis_mode="$3"
  local burst_index

  # Walk and dash use equal per-mode holds. This makes every return pulse
  # physically symmetric and prevents a long walk pulse from crossing the
  # event immediately outside Pokemon Opalo's narrow corridor.
  if [[ "$analysis_mode" == "strict" &&
        "$elapsed" -ge "$STRICT_SCROLL_ROUTE_START_SECONDS" &&
        $(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) % STRICT_SCROLL_BURST_INTERVAL_SECONDS)) -eq 0 ]]; then
    case "$game_id" in
      12331747-D3AB-450A-882B-5A2E03C45834|A6561B99-0CFE-4E66-ABBE-723A123E9F73|6D22C85B-3132-4BDD-A5E5-289C2DD74F89)
        burst_index=$(((elapsed - STRICT_SCROLL_ROUTE_START_SECONDS) / STRICT_SCROLL_BURST_INTERVAL_SECONDS))
        case $((burst_index % 10)) in
          0|1|2|3|4|5) printf '0.20\n' ;;
          6|7|8|9) printf '0.15\n' ;;
        esac
        return 0
        ;;
    esac
  fi
  printf '0.55\n'
}

strict_scroll_corridor_for_game() {
  case "$1" in
    12331747-D3AB-450A-882B-5A2E03C45834) printf '17\t6\t11\n' ;;
    A6561B99-0CFE-4E66-ABBE-723A123E9F73) printf '12\t3\t10\n' ;;
    6D22C85B-3132-4BDD-A5E5-289C2DD74F89) printf '2\t29\t33\n' ;;
    *) return 1 ;;
  esac
}

strict_measurement_should_start() {
  local analysis_mode="$1"
  local already_started="$2"
  local elapsed="$3"

  [[ "$analysis_mode" == "strict" && "$already_started" -eq 0 &&
     "$elapsed" -ge "$STRICT_WARMUP_SECONDS" ]]
}

write_strict_measurement_window() {
  local output="$1"
  local warmup_seconds="$2"
  local observed_elapsed_seconds="$3"
  ruby -rjson -rtime -e '
    output, warmup_seconds, observed_elapsed_seconds = ARGV
    File.write(output, JSON.pretty_generate({
      "schemaVersion" => 2,
      "startedAt" => Time.now.utc.iso8601(6),
      "producerStartedMicroseconds" => Process.clock_gettime(Process::CLOCK_MONOTONIC_RAW, :microsecond),
      "warmupSeconds" => Integer(warmup_seconds),
      "startedElapsedSeconds" => Integer(warmup_seconds),
      "observedStartedElapsedSeconds" => Integer(observed_elapsed_seconds)
    }))
  ' "$output" "$warmup_seconds" "$observed_elapsed_seconds"
}

finish_strict_measurement_window() {
  local path="$1"
  local ended_elapsed_seconds="$2"
  ruby -rjson -rtime -e '
    path, ended_elapsed_seconds = ARGV
    window = JSON.parse(File.read(path))
    abort("unsupported strict measurement window") unless window["schemaVersion"] == 2
    window["endedAt"] = Time.now.utc.iso8601(6)
    window["producerEndedMicroseconds"] = Process.clock_gettime(Process::CLOCK_MONOTONIC_RAW, :microsecond)
    window["endedElapsedSeconds"] = Integer(ended_elapsed_seconds)
    File.write(path, JSON.pretty_generate(window))
  ' "$path" "$ended_elapsed_seconds"
}

resolve_seed_save_source() {
  local seed_root="$1"
  local game_id="$2"
  local request_mode="$3"
  ruby -rfind -e '
    root, game_id, request_mode = ARGV
    save_pattern = /\.(?:rxdata|rvdata2?|rpgsave|sav|save)\z/i
    uuid_pattern = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i
    abort("seed root is not a directory: #{root}") unless File.directory?(root) && !File.symlink?(root)
    uuid_directories = Dir.children(root).select do |name|
      path = File.join(root, name)
      name.match?(uuid_pattern) && File.directory?(path) && !File.symlink?(path)
    end
    direct_artifacts = []
    Find.find(root) do |path|
      next if path == root
      relative = path.sub(%r{\A#{Regexp.escape(root)}/?}, "")
      first = relative.split(File::SEPARATOR, 2).first
      if first.match?(uuid_pattern) && File.directory?(path)
        Find.prune
        next
      end
      direct_artifacts << relative if File.file?(path) && relative.match?(save_pattern)
    end
    collection_source = File.join(root, game_id)
    if File.directory?(collection_source) && !File.symlink?(collection_source)
      abort("seed root mixes collection and direct save artifacts") unless direct_artifacts.empty?
      print "collection\t#{collection_source}"
    else
      abort("seed collection has no directory for #{game_id}") if request_mode == "all" || !uuid_directories.empty?
      abort("direct seed root contains no recognized save artifact") if direct_artifacts.empty?
      print "direct\t#{root}"
    end
  ' "$seed_root" "$game_id" "$request_mode"
}

validate_certification_binding_after_run() {
  local binding_directory="$1"
  local game_id="$2"
  local game_root="$3"
  local game_snapshot="$4"
  local launch_started_epoch="$5"
  local output="$6"
  local expected_game_title="$7"
  local smoke_report="$8"
  local measurement_window="$9"
  ruby -rdigest -rjson -rtime -e '
    binding, game_id, game_root, game_snapshot_path, launch_started_epoch, output, expected_game_title, smoke_report_path, measurement_window_path = ARGV
    launch_started_epoch = launch_started_epoch.to_f
    seed_path = File.join(binding, "certification-seed.json")
    profile_path = File.join(binding, "profile-payload.json")
    abort("certification seed missing") unless File.file?(seed_path)
    abort("profile payload missing") unless File.file?(profile_path)
    abort("smoke report missing") unless File.file?(smoke_report_path)
    abort("strict measurement window missing") unless File.file?(measurement_window_path)
    seed = JSON.parse(File.read(seed_path))
    game_snapshot = JSON.parse(File.read(game_snapshot_path))
    smoke = JSON.parse(File.read(smoke_report_path))
    measurement = JSON.parse(File.read(measurement_window_path))
    abort("unsupported certification seed schema") unless seed["schemaVersion"] == 2
    expected_smoke_schema = game_id.casecmp?("580E7623-7994-41B1-9F2A-67411B3EAE8C") ? 13 : 12
    abort("unsupported strict smoke schema") unless smoke["schemaVersion"] == expected_smoke_schema
    abort("unsupported strict measurement schema") unless measurement["schemaVersion"] == 2
    producer_started = measurement["producerStartedMicroseconds"]
    producer_ended = measurement["producerEndedMicroseconds"]
    abort("strict producer measurement bounds missing") unless
      producer_started.is_a?(Integer) && producer_ended.is_a?(Integer) &&
        producer_started >= 0 && producer_ended > producer_started
    abort("strict smoke producer measurement start mismatch") unless
      smoke["measurementProducerStartedMicroseconds"] == producer_started
    abort("strict smoke producer measurement end mismatch") unless
      smoke["measurementProducerEndedMicroseconds"] == producer_ended
    abort("certification seed gameID mismatch") unless seed["gameID"].to_s.casecmp?(game_id)
    abort("certification seed gameTitle mismatch") unless seed["gameTitle"] == expected_game_title
    campaign_id = seed["campaignID"].to_s
    campaign_created_at = seed["createdAt"].to_s
    abort("certification campaign ID missing") unless campaign_id.match?(/\A[0-9A-Fa-f-]{36}\z/)
    campaign_time = Time.iso8601(campaign_created_at)
    abort("certification app identity missing") if seed["appVersion"].to_s.empty? || seed["appBuild"].to_s.empty?
    fingerprint = seed["expectedFingerprint"]
    abort("certification fingerprint missing") unless fingerprint.is_a?(Hash)
    %w[game profile helper app].each do |key|
      abort("invalid certification fingerprint #{key}") unless fingerprint[key].to_s.match?(/\A[0-9a-f]{64}\z/)
    end
    expected_game = game_snapshot.fetch("certificationFingerprint")
    abort("certification game fingerprint is stale") unless fingerprint["game"] == expected_game
    profile_sha = Digest::SHA256.file(profile_path).hexdigest
    abort("profile fingerprint mismatch") unless fingerprint["profile"] == profile_sha
    seed_mtime = File.mtime(seed_path).to_f
    profile_mtime = File.mtime(profile_path).to_f
    abort("certification binding predates this launch") if seed_mtime < launch_started_epoch || profile_mtime < launch_started_epoch
    launch_id = smoke["launchID"].to_s
    abort("strict smoke launchID missing") if launch_id.empty?
    abort("strict smoke belongs to another game") unless smoke["gameID"].to_s.casecmp?(game_id) && smoke["gameTitle"] == expected_game_title
    measurement_started_at = smoke["measurementWindowStartedAt"].to_s
    measurement_ended_at = smoke["measurementWindowEndedAt"].to_s
    abort("strict smoke measurement start mismatch") unless measurement_started_at == measurement["startedAt"].to_s
    abort("strict smoke measurement end mismatch") unless measurement_ended_at == measurement["endedAt"].to_s
    measurement_started = Time.iso8601(measurement_started_at)
    measurement_ended = Time.iso8601(measurement_ended_at)
    abort("strict measurement predates campaign") if measurement_started < campaign_time
    abort("strict measurement is shorter than 600 seconds") if measurement_ended - measurement_started < 600
    artifact_root = seed.dig("artifacts", "gameRootPath").to_s
    abort("certification seed game root mismatch") unless File.expand_path(artifact_root) == File.expand_path(game_root)
    payload = {
      "schemaVersion" => 2,
      "campaignID" => campaign_id,
      "campaignCreatedAt" => campaign_created_at,
      "gameID" => game_id,
      "gameTitle" => expected_game_title,
      "gameRootPath" => File.expand_path(game_root),
      "launchStartedEpoch" => launch_started_epoch,
      "seedMtimeEpoch" => seed_mtime,
      "profileMtimeEpoch" => profile_mtime,
      "seedSHA256" => Digest::SHA256.file(seed_path).hexdigest,
      "profileSHA256" => profile_sha,
      "expectedFingerprint" => fingerprint,
      "launchID" => launch_id,
      "measurementStartedAt" => measurement_started_at,
      "measurementEndedAt" => measurement_ended_at,
      "measurementProducerStartedMicroseconds" => producer_started,
      "measurementProducerEndedMicroseconds" => producer_ended,
      "smokeReportSHA256" => Digest::SHA256.file(smoke_report_path).hexdigest,
      "passed" => true
    }
    File.write(output, JSON.pretty_generate(payload))
  ' "$binding_directory" "$game_id" "$game_root" "$game_snapshot" "$launch_started_epoch" "$output" "$expected_game_title" "$smoke_report" "$measurement_window"
}

publish_certification_binding() {
  local source_directory="$1"
  local destination_directory="$2"
  ruby -rfileutils -rjson -e '
    source, destination = ARGV
    source_seed_path = File.join(source, "certification-seed.json")
    source_profile_path = File.join(source, "profile-payload.json")
    abort("per-run certification seed missing") unless File.file?(source_seed_path)
    abort("per-run profile payload missing") unless File.file?(source_profile_path)
    source_seed = JSON.parse(File.read(source_seed_path))

    destination_seed_path = File.join(destination, "certification-seed.json")
    if File.file?(destination_seed_path)
      destination_seed = JSON.parse(File.read(destination_seed_path))
      abort("certification binding changed between strict runs") unless
        destination_seed["gameID"] == source_seed["gameID"] &&
        destination_seed["gameTitle"] == source_seed["gameTitle"] &&
        destination_seed["campaignID"] == source_seed["campaignID"] &&
        destination_seed["createdAt"] == source_seed["createdAt"] &&
        destination_seed["appVersion"] == source_seed["appVersion"] &&
        destination_seed["appBuild"] == source_seed["appBuild"] &&
        destination_seed["expectedFingerprint"] == source_seed["expectedFingerprint"]
    end

    FileUtils.mkdir_p(File.dirname(destination))
    staging = "#{destination}.tmp-#{Process.pid}"
    FileUtils.rm_rf(staging)
    FileUtils.mkdir_p(staging)
    FileUtils.cp(source_seed_path, File.join(staging, "certification-seed.json"))
    FileUtils.cp(source_profile_path, File.join(staging, "profile-payload.json"))
    FileUtils.rm_rf(destination)
    File.rename(staging, destination)
  ' "$source_directory" "$destination_directory"
}

capture_current_gameplay_state() {
  local diagnostics="$1"
  local output="$2"
  local requirement="$3"
  [[ -f "$diagnostics" ]] || return 1
  ruby -rjson -e '
    diagnostics, output, requirement = ARGV
    events = File.readlines(diagnostics, chomp: true).map { |line| JSON.parse(line) rescue nil }.compact
    launch_id = events.reverse_each.lazy.map { |event| event["launchID"] }.find { |id| !id.to_s.empty? }
    session = launch_id ? events.select { |event| event["launchID"] == launch_id } : []
    records = session.map do |event|
      message = event["message"].to_s
      if message.include?("[[RPGMR_GAMEPLAY_SCENE]]")
        scene = message[/\bscene\s*=\s*([^\s]+)/, 1].to_s
        map = message[/\bmap\s*=\s*([0-9]+)/, 1].to_i
        player = message[/\bplayer\s*=\s*([^\s]+)/, 1].to_s
        source = "scene_probe"
      elsif message.include?("compat_player_movement_probe")
        map = message[/\bmap\s*=\s*([0-9]+)/, 1].to_i
        player_match = message.match(/\bplayer\s*=\s*(-?[0-9]+),(-?[0-9]+),-?[0-9]+,-?[0-9]+/)
        coordinates = player_match && player_match.captures
        next unless map > 0 && coordinates && coordinates.length == 2
        scene = "Scene_Map(inferred:movement)"
        player = coordinates.join(",")
        source = "movement_probe"
      else
        next
      end
      { "scene" => scene, "map" => map, "player" => player, "timestamp" => event["timestamp"], "source" => source }
    end.compact
    latest = records.last
    map_ready = latest && latest["scene"].include?("Scene_Map") && latest["map"] > 0
    coordinates = if map_ready
                    records.select { |record| record["scene"].include?("Scene_Map") && record["map"] == latest["map"] }
                      .map { |record| record["player"] }
                      .select { |player| player.match?(/\A-?[0-9]+,-?[0-9]+\z/) }
                      .uniq
                  else
                    []
                  end
    payload = {
      "schemaVersion" => 1,
      "launchID" => launch_id,
      "latestScene" => latest,
      "mapReady" => !!map_ready,
      "distinctPlayerCoordinates" => coordinates,
      "movementProven" => coordinates.length >= 2,
      "sceneProbeCount" => records.length,
      "evidenceSources" => records.map { |record| record["source"] }.uniq
    }
    File.write(output, JSON.pretty_generate(payload))
    passed = map_ready && (requirement == "map" || coordinates.length >= 2)
    exit(passed ? 0 : 1)
  ' "$diagnostics" "$output" "$requirement"
}

input_visible_serial() {
  local diagnostics="$1"
  [[ -f "$diagnostics" ]] || {
    printf '0\n'
    return 0
  }
  ruby -rjson -e '
    events = File.readlines(ARGV[0], chomp: true).map { |line| JSON.parse(line) rescue nil }.compact
    launch_id = events.reverse_each.lazy.map { |event| event["launchID"] }.find { |id| !id.to_s.empty? }
    serials = events.select { |event| event["launchID"] == launch_id }
      .map { |event| event["message"].to_s[/\[\[MKXPZ_INPUT_VISIBLE\]\].*\bserial=([0-9]+)/, 1] }
      .compact.map(&:to_i)
    puts(serials.max || 0)
  ' "$diagnostics"
}

run_self_test() {
  local fixture
  local external
  local before
  local expected
  local game_fixture
  local guard_pid
  local launch_epoch
  local report

  [[ $((600 + STRICT_OBSERVATION_TAIL_SECONDS - STRICT_WARMUP_SECONDS)) -ge 620 ]] || {
    printf 'FAIL: strict observation tail lacks pacing-window boundary margin\n' >&2
    return 1
  }
  local input_ack_fixture
  local seed_fixture
  /bin/bash -n "$0"
  session_screen_is_locked_from_text '"CGSSessionScreenIsLocked" = Yes' || {
    printf 'FAIL: locked interactive session fixture was not detected\n' >&2
    return 1
  }
  if session_screen_is_locked_from_text '"CGSSessionScreenIsLocked" = No'; then
    printf 'FAIL: unlocked interactive session fixture was rejected\n' >&2
    return 1
  fi
  fixture="$(mktemp -d /tmp/rpgmr-certification-smoke-self-test.XXXXXX)"
  input_ack_fixture="$fixture/input-acks.ndjson"
  printf '%s\n' \
    '{"launchID":"old","message":"[[MKXPZ_INPUT_VISIBLE]] serial=9 latencyFrames=1"}' \
    '{"launchID":"current","message":"[[MKXPZ_INPUT_VISIBLE]] serial=1 latencyFrames=1"}' \
    '{"launchID":"current","message":"[[MKXPZ_INPUT_VISIBLE]] serial=1 latencyFrames=1"}' \
    '{"launchID":"current","message":"[[MKXPZ_INPUT_VISIBLE]] serial=3 latencyFrames=1"}' \
    >"$input_ack_fixture"
  [[ "$(input_visible_serial "$input_ack_fixture")" == "3" ]] || {
    printf 'FAIL: visible input serial did not scope itself to the current launch\n' >&2
    rm -rf "$fixture"
    return 1
  }
  prepare_sandbox_environment "$fixture"
  for expected in "$SANDBOX_HOME" "$SANDBOX_TMP" "$SANDBOX_XDG_CONFIG" "$SANDBOX_XDG_CACHE" "$SANDBOX_XDG_DATA"; do
    case "$expected" in
      "$fixture"/*) [[ -d "$expected" ]] ;;
      *)
        printf 'FAIL: certification environment escaped sandbox: %s\n' "$expected" >&2
        rm -rf "$fixture"
        return 1
        ;;
    esac
  done
  external="$fixture/external"
  mkdir -p "$external/Saves/fixture" "$external/Diagnostics"
  printf '[]\n' >"$external/library.json"
  printf '{}\n' >"$external/Diagnostics/fixture.ndjson"
  printf 'save-v1\n' >"$external/Saves/fixture/Game.rxdata"
  report="$fixture/report"
  mkdir -p "$report"
  printf '[{"id":"fixture","title":"Fixture V2-fixture"}]\n' >"$fixture/title-library.json"
  [[ "$(certification_game_title_from_library "$fixture/title-library.json" fixture)" == "Fixture V2-fixture" ]] || {
    printf 'FAIL: exact certification title was not read from the launched library\n' >&2
    rm -rf "$fixture"
    return 1
  }
  before="$report/external-state-before.json"
  SOURCE_APP_SUPPORT="$external"
  snapshot_external_state "$external" fixture "$before"
  verify_external_state_after_run fixture "$report" Fixture 1 || {
    printf 'FAIL: unchanged external state was rejected\n' >&2
    rm -rf "$fixture"
    return 1
  }
  printf 'save-v2\n' >"$external/Saves/fixture/Game.rxdata"
  if verify_external_state_after_run fixture "$report" Fixture 1 >/dev/null 2>&1; then
    printf 'FAIL: external mutation guard did not detect a changed save\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  [[ "$(strict_probe_key_for_elapsed 450 700)" == "down" ]] || {
    printf 'FAIL: default certification movement route changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_key_for_elapsed 450 700 580E7623-7994-41B1-9F2A-67411B3EAE8C)" == "right" ]] || {
    printf 'FAIL: Pokemon Z certification route did not select its verified fourth coordinate\n' >&2
    rm -rf "$fixture"
    return 1
  }
  local z_route
  z_route="$(
    for elapsed in $(seq 0 700); do
      probe="$(strict_probe_key_for_elapsed "$elapsed" 700 580E7623-7994-41B1-9F2A-67411B3EAE8C || true)"
      [[ -z "$probe" ]] || printf '%s:%s\n' "$elapsed" "$probe"
    done
  )"
  [[ "$z_route" == $'90:right\n210:left\n330:up\n450:right\n570:left\n696:left\n698:right' ]] || {
    printf 'FAIL: Pokemon Z strict movement route was altered\n' >&2
    rm -rf "$fixture"
    return 1
  }
  local scroll_game_id
  local scroll_route
  local scroll_hid_route
  local strict_observation_seconds=$((600 + STRICT_OBSERVATION_TAIL_SECONDS))
  for scroll_game_id in \
    12331747-D3AB-450A-882B-5A2E03C45834 \
    A6561B99-0CFE-4E66-ABBE-723A123E9F73 \
    6D22C85B-3132-4BDD-A5E5-289C2DD74F89; do
    scroll_route="$(
      for elapsed in $(seq 0 "$strict_observation_seconds"); do
        probe="$(strict_probe_key_for_elapsed "$elapsed" "$strict_observation_seconds" "$scroll_game_id" || true)"
        [[ -z "$probe" ]] || printf '%s:%s\n' "$elapsed" "$probe"
      done
    )"
    [[ "$(printf '%s\n' "$scroll_route" | awk -F: '$2 == "right" { count += 1 } END { print count + 0 }')" -eq 50 &&
       "$(printf '%s\n' "$scroll_route" | awk -F: '$2 == "left" { count += 1 } END { print count + 0 }')" -eq 50 ]] || {
      printf 'FAIL: continuous strict scroll cadence is not ten complete balanced cycles for %s\n' "$scroll_game_id" >&2
      rm -rf "$fixture"
      return 1
    }
    [[ "$(printf '%s\n' "$scroll_route" | sed -n '1p')" == "96:left" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '2p')" == "102:left" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '3p')" == "108:right" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '4p')" == "114:right" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '5p')" == "120:left" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '6p')" == "126:right" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '7p')" == "132:left" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '8p')" == "138:left" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '9p')" == "144:right" &&
       "$(printf '%s\n' "$scroll_route" | sed -n '10p')" == "150:right" &&
       "$(printf '%s\n' "$scroll_route" | tail -n 1)" == "690:right" ]] || {
      printf 'FAIL: continuous strict scroll directions are not deterministic for %s\n' "$scroll_game_id" >&2
      rm -rf "$fixture"
      return 1
    }
    [[ "$(strict_probe_hid_input_for_elapsed 96 "$scroll_game_id" strict left)" == "left" &&
       "$(strict_probe_hid_input_for_elapsed 102 "$scroll_game_id" strict left)" == "left" &&
       "$(strict_probe_hid_input_for_elapsed 108 "$scroll_game_id" strict right)" == "right" &&
       "$(strict_probe_hid_input_for_elapsed 114 "$scroll_game_id" strict right)" == "right" &&
       "$(strict_probe_hid_input_for_elapsed 120 "$scroll_game_id" strict left)" == "left" &&
       "$(strict_probe_hid_input_for_elapsed 126 "$scroll_game_id" strict right)" == "right" &&
       "$(strict_probe_hid_input_for_elapsed 132 "$scroll_game_id" strict left)" == "shift+left" &&
       "$(strict_probe_hid_input_for_elapsed 138 "$scroll_game_id" strict left)" == "shift+left" &&
       "$(strict_probe_hid_input_for_elapsed 144 "$scroll_game_id" strict right)" == "shift+right" &&
       "$(strict_probe_hid_input_for_elapsed 150 "$scroll_game_id" strict right)" == "shift+right" &&
       "$(strict_probe_hid_input_for_elapsed 156 "$scroll_game_id" strict left)" == "left" ]] || {
      printf 'FAIL: strict walk/dash cadence is not balanced per-mode subcycles for %s\n' "$scroll_game_id" >&2
      rm -rf "$fixture"
      return 1
    }
    [[ "$(strict_probe_hold_seconds_for_elapsed 96 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 102 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 108 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 114 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 120 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 126 "$scroll_game_id" strict)" == "0.20" &&
       "$(strict_probe_hold_seconds_for_elapsed 132 "$scroll_game_id" strict)" == "0.15" &&
       "$(strict_probe_hold_seconds_for_elapsed 138 "$scroll_game_id" strict)" == "0.15" &&
       "$(strict_probe_hold_seconds_for_elapsed 144 "$scroll_game_id" strict)" == "0.15" &&
       "$(strict_probe_hold_seconds_for_elapsed 150 "$scroll_game_id" strict)" == "0.15" ]] || {
      printf 'FAIL: strict corridor pulse durations do not preserve four stable positions for %s\n' "$scroll_game_id" >&2
      rm -rf "$fixture"
      return 1
    }
    scroll_hid_route="$(
      while IFS=: read -r elapsed direction; do
        [[ -z "$elapsed" ]] || printf '%s:%s\n' \
          "$elapsed" \
          "$(strict_probe_hid_input_for_elapsed "$elapsed" "$scroll_game_id" strict "$direction")"
      done <<EOF
$scroll_route
EOF
    )"
    [[ "$(printf '%s\n' "$scroll_hid_route" | awk -F: '$2 ~ /^shift\+/ { count += 1 } END { print count + 0 }')" -eq 40 &&
       "$(printf '%s\n' "$scroll_hid_route" | awk -F: '$2 !~ /^shift\+/ { count += 1 } END { print count + 0 }')" -eq 60 ]] || {
      printf 'FAIL: strict walk/dash evidence is not the expected 60 walk and 40 dash probes for %s\n' "$scroll_game_id" >&2
      rm -rf "$fixture"
      return 1
    }
  done
  [[ "$(strict_probe_hid_input_for_elapsed 102 580E7623-7994-41B1-9F2A-67411B3EAE8C strict right)" == "right" ]] || {
    printf 'FAIL: Pokemon Z received a strict Shift chord\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_hold_seconds_for_elapsed 102 580E7623-7994-41B1-9F2A-67411B3EAE8C strict)" == "0.55" ]] || {
    printf 'FAIL: Pokemon Z received a legacy corridor pulse duration\n' >&2
    rm -rf "$fixture"
    return 1
  }
  if strict_measurement_should_start strict 0 89 ||
     ! strict_measurement_should_start strict 0 91 ||
     strict_measurement_should_start strict 1 91 ||
     strict_measurement_should_start smoke 0 91; then
    printf 'FAIL: strict measurement crossing gate does not tolerate a skipped 90-second tick\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  [[ "$(strict_probe_hid_input_for_elapsed 102 12331747-D3AB-450A-882B-5A2E03C45834 smoke right)" == "right" ]] || {
    printf 'FAIL: non-strict smoke received a Shift chord\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_scroll_corridor_for_game 12331747-D3AB-450A-882B-5A2E03C45834)" == $'17\t6\t11' &&
     "$(strict_scroll_corridor_for_game A6561B99-0CFE-4E66-ABBE-723A123E9F73)" == $'12\t3\t10' &&
     "$(strict_scroll_corridor_for_game 6D22C85B-3132-4BDD-A5E5-289C2DD74F89)" == $'2\t29\t33' ]] || {
    printf 'FAIL: strict scroll corridor metadata changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  if strict_probe_key_for_elapsed 96 700 580E7623-7994-41B1-9F2A-67411B3EAE8C >/dev/null 2>&1; then
    printf 'FAIL: Pokemon Z received a legacy continuous-scroll burst\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  [[ "$(strict_probe_key_for_elapsed 570 700)" == "left" ]] || {
    printf 'FAIL: scheduled certification movement at 570s changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_key_for_elapsed 696 700)" == "left" ]] || {
    printf 'FAIL: first final-window movement probe changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_key_for_elapsed 698 700)" == "right" ]] || {
    printf 'FAIL: second final-window movement probe changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_key_for_elapsed 41 45)" == "left" ]] || {
    printf 'FAIL: short observation first final-window probe changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  [[ "$(strict_probe_key_for_elapsed 43 45)" == "right" ]] || {
    printf 'FAIL: short observation second final-window probe changed unexpectedly\n' >&2
    rm -rf "$fixture"
    return 1
  }
  if strict_probe_key_for_elapsed 687 690 >/dev/null 2>&1; then
    printf 'FAIL: late certification input fired before the final probe window\n' >&2
    rm -rf "$fixture"
    return 1
  fi

  game_fixture="$fixture/game"
  mkdir -p "$game_fixture/Data" "$game_fixture/Graphics" "$game_fixture/PBS/Shadow Pokémon backup"
  printf 'data-v1\n' >"$game_fixture/Data/Actors.rxdata"
  printf 'unicode-v1\n' >"$game_fixture/Graphics/Trovão.png"
  printf 'unicode-ordering-v1\n' >"$game_fixture/Graphics/muñecos.png"
  printf 'ordering-v1\n' >"$game_fixture/Graphics/musico.png"
  printf 'unicode-nfc-v1\n' >"$game_fixture/PBS/Shadow Pokémon backup/shadow.txt"
  ln -s 'Trovão.png' "$game_fixture/Graphics/Trovao.png"
  printf '[Game]\nTitle=Fixture\n' >"$game_fixture/Game.ini"
  printf 'slot=1\n' >"$game_fixture/LastSave.dat"
  snapshot_game_artifacts "$game_fixture" fixture "$report/game-artifacts-before.json"
  ruby -rjson -e '
    snapshot = JSON.parse(File.read(ARGV[0]))
    entries = snapshot.fetch("canonicalEntries")
    abort("directory URL slash was lost") unless entries.any? do |entry|
      entry["type"] == "directory" && entry["relativePath"] == "Graphics/"
    end
    unicode_name = "Graphics/Trova\u0303o.png"
    abort("decomposed Unicode filename was lost") unless entries.any? do |entry|
      entry["type"] == "file" && entry["relativePath"] == unicode_name
    end
    nfd_directory = "PBS/Shadow Poke\u0301mon backup/"
    abort("NFC filesystem path was not hashed as Foundation NFD bytes") unless entries.any? do |entry|
      entry["type"] == "directory" && entry["relativePath"] == nfd_directory
    end
    abort("Unicode symlink destination was lost") unless entries.any? do |entry|
      entry["type"] == "symlink" && entry["relativePath"] == "Graphics/Trovao.png" &&
        entry["destination"] == "Trova\u0303o.png"
    end
    ordered_paths = entries.map { |entry| entry.fetch("relativePath") }
    abort("canonical Unicode ordering drifted") unless
      ordered_paths.index("Graphics/musico.png") < ordered_paths.index("Graphics/mun\u0303ecos.png")
    fingerprint = snapshot.fetch("certificationFingerprint")
    abort("canonical game fingerprint contract drifted") unless fingerprint == "25353e772d6dc9285a4df0373bbd3457162ca118ad450e559968c4cb56431f03"
  ' "$report/game-artifacts-before.json"
  snapshot_game_artifacts "$game_fixture" fixture "$report/game-artifacts-after.json"
  cmp -s "$report/game-artifacts-before.json" "$report/game-artifacts-after.json" || {
    printf 'FAIL: unchanged game artifact snapshots differ\n' >&2
    rm -rf "$fixture"
    return 1
  }
  printf 'data-v2\n' >"$game_fixture/Data/Actors.rxdata"
  snapshot_game_artifacts "$game_fixture" fixture "$report/game-artifacts-after.json"
  if cmp -s "$report/game-artifacts-before.json" "$report/game-artifacts-after.json"; then
    printf 'FAIL: game artifact mutation was not detected\n' >&2
    rm -rf "$fixture"
    return 1
  fi

  seed_fixture="$fixture/direct-seed"
  mkdir -p "$seed_fixture"
  printf 'direct\n' >"$seed_fixture/Game.rxdata"
  [[ "$(resolve_seed_save_source "$seed_fixture" fixture fixture)" == $'direct\t'"$seed_fixture" ]]
  seed_fixture="$fixture/collection-seed"
  mkdir -p "$seed_fixture/00000000-0000-0000-0000-000000000001"
  printf 'collection\n' >"$seed_fixture/00000000-0000-0000-0000-000000000001/Game.rxdata"
  [[ "$(resolve_seed_save_source "$seed_fixture" 00000000-0000-0000-0000-000000000001 all)" == $'collection\t'"$seed_fixture/00000000-0000-0000-0000-000000000001" ]]
  printf 'mixed\n' >"$seed_fixture/Game.rxdata"
  if resolve_seed_save_source "$seed_fixture" 00000000-0000-0000-0000-000000000001 fixture >/dev/null 2>&1; then
    printf 'FAIL: mixed direct/collection seed root was accepted\n' >&2
    rm -rf "$fixture"
    return 1
  fi

  ruby -rjson -e '
    path = ARGV[0]
    events = [
      { "launchID" => "old", "message" => "[[RPGMR_GAMEPLAY_SCENE]] scene=Scene_Map map=9 player=9,9" },
      { "launchID" => "current", "source" => "compat_player_movement_probe", "message" => "RGSS Ruby telemetry: compat_player_movement_probe map=1 player=2,3,256,384" },
      { "launchID" => "current", "source" => "compat_player_movement_probe", "message" => "RGSS Ruby telemetry: compat_player_movement_probe map=1 player=3,3,384,384" }
    ]
    File.write(path, events.map(&:to_json).join("\n") + "\n")
  ' "$fixture/diagnostics.ndjson"
  capture_current_gameplay_state "$fixture/diagnostics.ndjson" "$report/gameplay-state.json" movement

  mkdir -p "$fixture/binding"
  launch_epoch="$(date +%s)"
  printf '{"profile":"fixture"}\n' >"$fixture/binding/profile-payload.json"
  ruby -rdigest -rjson -e '
    binding, snapshot, game_root = ARGV
    profile = File.join(binding, "profile-payload.json")
    game = JSON.parse(File.read(snapshot)).fetch("certificationFingerprint")
    digest = Digest::SHA256.file(profile).hexdigest
    File.write(File.join(binding, "certification-seed.json"), JSON.generate({
      "schemaVersion" => 2,
      "campaignID" => "11111111-1111-4111-8111-111111111111",
      "createdAt" => "2026-01-01T00:00:00Z",
      "appVersion" => "1.0", "appBuild" => "1",
      "gameID" => "fixture", "gameTitle" => "Fixture V2-fixture",
      "expectedFingerprint" => { "game" => game, "profile" => digest, "helper" => "b" * 64, "app" => "c" * 64 },
      "artifacts" => { "gameRootPath" => game_root }
    }))
    File.write(File.join(binding, "smoke-report.json"), JSON.generate({
      "schemaVersion" => 12, "gameID" => "fixture", "gameTitle" => "Fixture V2-fixture",
      "launchID" => "fixture-launch", "measurementWindowStartedAt" => "2026-01-01T00:01:00.000000Z",
      "measurementWindowEndedAt" => "2026-01-01T00:11:00.000000Z",
      "measurementProducerStartedMicroseconds" => 1_000_000_000_000,
      "measurementProducerEndedMicroseconds" => 1_000_600_000_000
    }))
    File.write(File.join(binding, "measurement-window.json"), JSON.generate({
      "schemaVersion" => 2, "startedAt" => "2026-01-01T00:01:00.000000Z",
      "endedAt" => "2026-01-01T00:11:00.000000Z",
      "producerStartedMicroseconds" => 1_000_000_000_000,
      "producerEndedMicroseconds" => 1_000_600_000_000
    }))
  ' "$fixture/binding" "$report/game-artifacts-before.json" "$game_fixture"
  validate_certification_binding_after_run "$fixture/binding" fixture "$game_fixture" "$report/game-artifacts-before.json" "$launch_epoch" "$report/binding-validation.json" "Fixture V2-fixture" "$fixture/binding/smoke-report.json" "$fixture/binding/measurement-window.json"
  cp "$fixture/binding/smoke-report.json" "$fixture/binding/mismatched-producer-smoke-report.json"
  ruby -rjson -e '
    path = ARGV.fetch(0)
    report = JSON.parse(File.read(path))
    report["measurementProducerStartedMicroseconds"] += 1
    File.write(path, JSON.generate(report))
  ' "$fixture/binding/mismatched-producer-smoke-report.json"
  if validate_certification_binding_after_run "$fixture/binding" fixture "$game_fixture" "$report/game-artifacts-before.json" "$launch_epoch" "$report/mismatched-producer-binding.json" "Fixture V2-fixture" "$fixture/binding/mismatched-producer-smoke-report.json" "$fixture/binding/measurement-window.json" >/dev/null 2>&1; then
    printf 'FAIL: certification binding accepted mismatched producer measurement bounds\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  if validate_certification_binding_after_run "$fixture/binding" fixture "$game_fixture" "$report/game-artifacts-before.json" "$launch_epoch" "$report/wrong-title-binding.json" "Fixture short label" "$fixture/binding/smoke-report.json" "$fixture/binding/measurement-window.json" >/dev/null 2>&1; then
    printf 'FAIL: certification binding accepted a title different from the launched library\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  publish_certification_binding "$fixture/binding" "$fixture/canonical-binding"
  cmp -s "$fixture/binding/profile-payload.json" "$fixture/canonical-binding/profile-payload.json" || {
    printf 'FAIL: validated per-run binding was not published canonically\n' >&2
    rm -rf "$fixture"
    return 1
  }
  cp -R "$fixture/binding" "$fixture/binding-next"
  ruby -rjson -e '
    path = ARGV.fetch(0)
    seed = JSON.parse(File.read(path))
    seed.fetch("expectedFingerprint")["app"] = "d" * 64
    File.write(path, JSON.generate(seed))
  ' "$fixture/binding-next/certification-seed.json"
  if publish_certification_binding "$fixture/binding-next" "$fixture/canonical-binding" >/dev/null 2>&1; then
    printf 'FAIL: inconsistent per-run certification binding replaced the canonical binding\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  ruby -e 'path = ARGV[0]; File.utime(Time.at(1), Time.at(1), path)' "$fixture/binding/certification-seed.json"
  if validate_certification_binding_after_run "$fixture/binding" fixture "$game_fixture" "$report/game-artifacts-before.json" "$launch_epoch" "$report/stale-binding.json" "Fixture V2-fixture" "$fixture/binding/smoke-report.json" "$fixture/binding/measurement-window.json" >/dev/null 2>&1; then
    printf 'FAIL: stale certification binding was accepted\n' >&2
    rm -rf "$fixture"
    return 1
  fi

  /bin/sleep 30 &
  guard_pid="$!"
  CURRENT_APP_PID="$guard_pid"
  HELPER_ROOT=""
  if shutdown_run_processes "$guard_pid" "$report/shutdown.tsv" 1; then
    printf 'FAIL: forced shutdown was accepted as cooperative\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  if kill -0 "$guard_pid" >/dev/null 2>&1 || [[ -n "$CURRENT_APP_PID" ]]; then
    printf 'FAIL: guard app stop left its process alive\n' >&2
    rm -rf "$fixture"
    return 1
  fi
  grep -q $'app\tcooperative\t' "$report/shutdown.tsv"
  grep -q $'app\tTERM\t' "$report/shutdown.tsv"
  grep -q $'app\tKILL\t' "$report/shutdown.tsv"
  grep -q $'result\tFAIL\tforced_shutdown_required' "$report/shutdown.tsv"
  rm -rf "$fixture"
  printf 'PASS rpgmr_certification_smoke self-test (sandbox, external/game guards, seed modes, current movement, binding freshness, reversible visual input, PID shutdown)\n'
}

if [[ "$SELF_TEST" -eq 1 ]]; then
  run_self_test
  exit 0
fi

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

if ! [[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || ! [[ "$OBSERVE_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
  printf 'runs and observe-seconds must be positive integers\n' >&2
  exit 2
fi
if [[ "$OBSERVE_SECONDS" -lt 15 ]]; then
  printf 'observe-seconds must be at least 15 to prove stable pacing and visual progression\n' >&2
  exit 2
fi
if [[ "$SUSTAINED_SECONDS" -gt 0 && "$RUNS" -lt 3 ]]; then
  printf 'strict-certification requires at least three cold launches\n' >&2
  exit 2
fi
if [[ -n "$SEED_SAVES" && ! -d "$SEED_SAVES" ]]; then
  printf 'Seed save directory not found: %s\n' "$SEED_SAVES" >&2
  exit 2
fi
if [[ -n "$BEHAVIOR_PARITY_EVIDENCE" ]]; then
  if [[ ! -f "$BEHAVIOR_PARITY_EVIDENCE" ]]; then
    printf 'Behavior parity evidence not found: %s\n' "$BEHAVIOR_PARITY_EVIDENCE" >&2
    exit 2
  fi
  BEHAVIOR_PARITY_EVIDENCE="$(cd "$(dirname "$BEHAVIOR_PARITY_EVIDENCE")" && pwd -P)/$(basename "$BEHAVIOR_PARITY_EVIDENCE")"
  export RPGMR_BEHAVIOR_PARITY_EVIDENCE="$BEHAVIOR_PARITY_EVIDENCE"
fi

SOURCE_LIBRARY="$SOURCE_APP_SUPPORT/library.json"
if [[ ! -f "$SOURCE_LIBRARY" ]]; then
  printf 'Source library not found: %s\n' "$SOURCE_LIBRARY" >&2
  exit 1
fi

if [[ "$SUSTAINED_SECONDS" -gt 0 ]] && interactive_session_is_locked; then
  printf 'interactive_session_locked: macOS is locked, so strict HID/gameplay evidence cannot be collected. Unlock the session before strict certification. No game profile was evaluated.\n' >&2
  exit 78
fi

if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
  /usr/bin/caffeinate -disu -t 7200 &
  CAFFEINATE_PID="$!"
fi

if [[ -z "$REPORT_ROOT" ]]; then
  REPORT_ROOT="$ROOT_DIR/BuildArtifacts/CertificationSmoke/$(date -u +%Y%m%dT%H%M%SZ)"
fi
mkdir -p "$REPORT_ROOT"

GAME_ROWS=(
  "Pokemon Anil|987C702A-313C-4771-BD13-638CF31B35D3|60"
  "Pokemon Iberia|12331747-D3AB-450A-882B-5A2E03C45834|40"
  "Pokemon Titan|A6561B99-0CFE-4E66-ABBE-723A123E9F73|40"
  "Pokemon Opalo|6D22C85B-3132-4BDD-A5E5-289C2DD74F89|40"
  "Pokemon Z|580E7623-7994-41B1-9F2A-67411B3EAE8C|60"
  "Pokemon Africanvs|46432146-6B5F-4060-B2F0-6E70641E8C64|40"
)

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
  printf 'Built app executable not found: %s\n' "$APP_EXECUTABLE" >&2
  exit 1
fi

# A strict run is intentionally non-interactive once it starts, but launching a
# second copy of the same macOS application can still deliver lifecycle events
# to an already-running manual session. Never "make room" by quitting another
# launcher. Refuse the run before compiling the input driver or creating any
# app/helper process, and let the user keep ownership of the active session.
EXISTING_LAUNCHER_PIDS="$(pgrep -f '/FGplay 2\.app/Contents/MacOS/FGplay 2($| )' 2>/dev/null || true)"
EXISTING_HELPER_PIDS="$(pgrep -f '/FGplay 2\.app/Contents/Resources/MKXP/.*/mkxp-z\.app/Contents/MacOS/mkxp-z-arm64($| )' 2>/dev/null || true)"
if [[ -n "$(printf '%s%s' "$EXISTING_LAUNCHER_PIDS" "$EXISTING_HELPER_PIDS" | tr -d '[:space:]')" ]]; then
  printf 'Refusing strict certification: an interactive FGplay 2 session is already active (launcher PID(s): %s; helper PID(s): %s). No process was terminated.\n' \
    "${EXISTING_LAUNCHER_PIDS:-none}" "${EXISTING_HELPER_PIDS:-none}" >&2
  exit 79
fi

if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
  INPUT_DRIVER="$REPORT_ROOT/rpgmr-hid-input"
  xcrun swiftc "$ROOT_DIR/Scripts/rpgmr_hid_input.swift" -o "$INPUT_DRIVER"
fi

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

run_pid_directed_input() {
  local output_log="$1"
  local status
  shift
  if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
    if ! rpgmr_validate_new_helper_pid "$1" "$CURRENT_APP_PID" "$HELPER_ROOT"; then
      printf '%s\tbackground-pid-validation-failed\tpid=%s key=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-unknown}" "${2:-unknown}" >>"$output_log"
      return 76
    fi
    if "$INPUT_DRIVER" --allow-background-pid-directed "$@" >>"$output_log" 2>&1; then
      return 0
    else
      return $?
    fi
  fi
  if "$INPUT_DRIVER" "$@" >>"$output_log" 2>&1; then
    return 0
  else
    status=$?
  fi
  [[ "$status" -eq 75 ]] || return "$status"
  printf '%s\tfocus-retry\tpid=%s key=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-unknown}" "${2:-unknown}" >>"$output_log"
  if ! request_exact_pid_focus "$1" "$CURRENT_APP_PID" >>"$output_log" 2>&1; then
    printf '%s\tfocus-system-events-failed\tpid=%s key=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-unknown}" "${2:-unknown}" >>"$output_log"
    return 76
  fi
  sleep 0.25
  "$INPUT_DRIVER" "$@" >>"$output_log" 2>&1
}

sample_processes() {
  local elapsed="$1"
  local app_pid="$2"
  local helper_pid="$3"
  local output="$4"
  local pid_list
  local totals
  pid_list="$(printf '%s\n%s\n' "$app_pid" "$helper_pid" | awk 'NF && !seen[$1]++ { printf "%s%s", separator, $1; separator="," }')"
  [[ -n "$pid_list" ]] || return 0
  totals="$(ps -o rss= -o %cpu= -p "$pid_list" 2>/dev/null | awk '{ rss += $1; cpu += $2 } END { printf "%d\t%.3f", rss + 0, cpu + 0 }')"
  printf '%s\t%s\t%s\n' "$elapsed" "$totals" "$helper_pid" >>"$output"
}

run_gameplay_entry_sequence() {
  local helper_pid="$1"
  local sequence="$2"
  local line
  local phase
  local action
  local arg1
  local arg2
  local arg3
  local arg4
  local arg5
  [[ -f "$sequence" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in ''|'#'*) continue ;; esac
    IFS='|' read -r phase action arg1 arg2 arg3 arg4 arg5 _ <<EOF
$line
EOF
    [[ "$phase" == "save" || "$phase" == "both" ]] || continue
    case "$action" in
      wait) sleep "$arg1" ;;
      key)
        if ! run_pid_directed_input /dev/null "$helper_pid" "$arg1" "${arg2:-0.12}" "${arg3:-1}" "${arg4:-0.20}"; then
          printf 'HID input failed during gameplay entry: key=%s helperPID=%s\n' "$arg1" "$helper_pid" >&2
          return 1
        fi
        sleep "${arg5:-0.50}"
        ;;
      checkpoint)
        if [[ "$arg1" == "movement_requested" ]]; then
          return 0
        fi
        ;;
    esac
  done <"$sequence"
  return 1
}

prove_controlled_movement() {
  local helper_pid="$1"
  local diagnostics="$2"
  local output="$3"
  local input_log="$4"
  local direction
  for direction in left right up down; do
    printf '%s\tmovement-proof\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$direction" >>"$input_log"
    if ! run_pid_directed_input "$input_log" "$helper_pid" "$direction" 0.20 1 0.20; then
      printf 'HID input failed during controlled movement proof: key=%s helperPID=%s\n' "$direction" "$helper_pid" >&2
      return 1
    fi
    sleep 6
    if capture_current_gameplay_state "$diagnostics" "$output" movement; then
      return 0
    fi
  done
  return 1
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
  local isolated_root="$1"
  local game_id="$2"
  mkdir -p "$isolated_root"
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
  ' "$SOURCE_LIBRARY" "$isolated_root/library.json" "$game_id"
}

seed_save_root() {
  local game_id="$1"
  local save_root="$2"
  local manifest="$3"
  local resolution
  local mode
  local source
  [[ -z "$SEED_SAVES" ]] && return 0
  resolution="$(resolve_seed_save_source "$SEED_SAVES" "$game_id" "$REQUESTED_GAME")" || return 1
  IFS=$'\t' read -r mode source <<EOF
$resolution
EOF
  [[ "$mode" == "collection" || "$mode" == "direct" ]] || return 1
  ruby -rjson -e '
    mode, source, output, game_id = ARGV
    File.write(output, JSON.pretty_generate({
      "schemaVersion" => 1, "gameID" => game_id, "mode" => mode, "sourcePath" => File.expand_path(source)
    }))
  ' "$mode" "$source" "$(dirname "$manifest")/seed-source.json" "$game_id"

  ruby "$ROOT_DIR/Scripts/rpgmr_seed_save_copy.rb" \
    "$source" \
    "$save_root" \
    "$manifest" \
    "$game_id"
}

archive_failed_state() {
  local isolated_root="$1"
  local run_dir="$2"
  if [[ -d "$isolated_root" ]]; then
    mkdir -p "$run_dir/isolated-state"
    cp -R "$isolated_root/." "$run_dir/isolated-state/" 2>/dev/null || true
  fi
}

run_one_smoke() {
  local name="$1"
  local game_id="$2"
  local target_fps="$3"
  local run_index="$4"
  local game_report_dir="$REPORT_ROOT/$game_id"
  local run_dir="$game_report_dir/run-$run_index"
  local isolated_root
  local process_log="$run_dir/process.log"
  local diagnostics_file
  local app_pid
  local process_samples="$run_dir/process-samples.tsv"
  local run_observe_seconds="$OBSERVE_SECONDS"
  local analysis_mode="smoke"
  local strict_environment=0
  local certification_seed_directory=""
  local probe_key=""
  local probe_hid_input=""
  local probe_movement_mode="walk"
  local walk_probe_attempts=0
  local walk_probe_visible_acks=0
  local dash_probe_attempts=0
  local dash_probe_visible_acks=0
  local game_root
  local gameplay_state="$run_dir/gameplay-state.json"
  local launch_started_epoch=0
  local shutdown_log="$run_dir/shutdown.tsv"
  local hid_failed=0
  local helper_pid=""
  local observed_helper_pids=""
  local input_ack_before=0
  local input_ack_after=0
  local input_ack_observed=0
  local input_serial_expected=""
  local input_serial_delta=0
  local input_serial_target=0
  local gameplay_ready=0
  local measurement_window=""
  local certification_game_title=""

  mkdir -p "$run_dir"
  : >"$shutdown_log"
  CURRENT_SHUTDOWN_LOG="$shutdown_log"
  CURRENT_HELPER_PIDS=""
  CURRENT_DIAGNOSTICS_FILE=""
  game_root="$(resolve_game_root "$game_id")" || return 1
  isolated_root="$(mktemp -d "/tmp/rpgmr-cert-${game_id}-run${run_index}.XXXXXX")"
  CURRENT_ISOLATED_ROOT="$isolated_root"
  prepare_sandbox_environment "$isolated_root"
  create_isolated_library "$isolated_root" "$game_id"
  certification_game_title="$(certification_game_title_from_library "$isolated_root/library.json" "$game_id")" || {
    printf 'FAIL %s run %s: exact certification title could not be resolved from the launched library\n' "$name" "$run_index" >&2
    archive_failed_state "$isolated_root" "$run_dir"
    return 1
  }
  if ! seed_save_root "$game_id" "$isolated_root/Saves/$game_id" "$run_dir/seed-saves.json"; then
    printf 'FAIL %s run %s: seed saves could not be copied into the isolated save root\n' "$name" "$run_index" >&2
    archive_failed_state "$isolated_root" "$run_dir"
    return 1
  fi
  diagnostics_file="$isolated_root/Diagnostics/$game_id.ndjson"
  CURRENT_DIAGNOSTICS_FILE="$diagnostics_file"
  if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
    # Allow startup/warm-up outside the required 600-second stable window.
    # Ten extra seconds ensure that only fully-contained pacing windows can
    # still provide at least 600 seconds after the explicit warm-up boundary.
    run_observe_seconds=$((SUSTAINED_SECONDS + STRICT_OBSERVATION_TAIL_SECONDS))
    analysis_mode="strict"
    strict_environment=1
    measurement_window="$run_dir/measurement-window.json"
    certification_seed_directory="$run_dir/seed"
    rm -rf "$certification_seed_directory"
    mkdir -p "$certification_seed_directory"
  fi
  printf 'elapsedSeconds\ttotalRSSKB\ttotalCPUPercent\thelperPIDs\n' >"$process_samples"
  snapshot_external_state "$SOURCE_APP_SUPPORT" "$game_id" "$run_dir/external-state-before.json"
  snapshot_game_artifacts "$game_root" "$game_id" "$run_dir/game-artifacts-before.json"
  launch_started_epoch="$(date +%s)"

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
    "RPGMR_APP_SUPPORT_ROOT=$isolated_root" \
    "RPGMR_AUTOLAUNCH_GAME_ID=$game_id" \
    "RPGMR_AUTOLAUNCH_DELAY_MS=300" \
    "RPGMR_CERTIFICATION_SMOKE=1" \
    "RPGMR_CERTIFICATION_INPUT_PROBE=1" \
    "RPGMR_CERTIFICATION_STRICT=$strict_environment" \
    "MKXPZ_RGSS_TELEMETRY=$strict_environment" \
    "RPGMR_CERTIFICATION_SEED_DIR=$certification_seed_directory" \
    "RPGMR_CERTIFICATION_CAMPAIGN_ID=$CAMPAIGN_ID" \
    "RPGMR_CERTIFICATION_CAMPAIGN_CREATED_AT=$CAMPAIGN_CREATED_AT" \
    "$APP_EXECUTABLE" >"$process_log" 2>&1 &
  app_pid="$!"
  CURRENT_APP_PID="$app_pid"

  for _ in $(seq 1 45); do
    if ! refresh_owned_helpers "$app_pid" "$diagnostics_file"; then
      printf 'FAIL %s run %s: helper PID failed executable, parent, or process-group validation\n' "$name" "$run_index" >&2
      break
    fi
    helper_pid="$(helper_pid_for_launch "$CURRENT_HELPER_PIDS" || true)"
    [[ -n "$helper_pid" ]] && break
    process_is_running "$app_pid" || break
    sleep 1
  done
  if [[ -z "$helper_pid" ]]; then
    printf 'FAIL %s run %s: launcher did not create exactly one attributable helper\n' "$name" "$run_index" >&2
    shutdown_run_processes "$app_pid" "$shutdown_log" || true
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    return 1
  fi

  if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
    if ! run_gameplay_entry_sequence "$helper_pid" "$ROOT_DIR/Scripts/gameplay_sequences/$game_id.sequence"; then
      printf 'FAIL %s run %s: gameplay entry sequence could not be executed\n' "$name" "$run_index" >&2
      shutdown_run_processes "$app_pid" "$shutdown_log" || true
      verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
      archive_failed_state "$isolated_root" "$run_dir"
      return 1
    fi
    gameplay_ready=0
    for _ in $(seq 1 60); do
      if capture_current_gameplay_state "$diagnostics_file" "$gameplay_state" map; then
        gameplay_ready=1
        break
      fi
      sleep 1
    done
    if [[ "$gameplay_ready" -ne 1 ]]; then
      printf 'FAIL %s run %s: sequence did not reach a nonzero Scene_Map\n' "$name" "$run_index" >&2
      shutdown_run_processes "$app_pid" "$shutdown_log" || true
      verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
      archive_failed_state "$isolated_root" "$run_dir"
      return 1
    fi
    if ! capture_current_gameplay_state "$diagnostics_file" "$gameplay_state" movement; then
      if ! process_is_running "$helper_pid" || ! prove_controlled_movement "$helper_pid" "$diagnostics_file" "$gameplay_state" "$run_dir/input-probe.log"; then
        printf 'FAIL %s run %s: current launch did not prove two distinct player coordinates in Scene_Map\n' "$name" "$run_index" >&2
        shutdown_run_processes "$app_pid" "$shutdown_log" || true
        verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
        archive_failed_state "$isolated_root" "$run_dir"
        return 1
      fi
    fi
  fi

  local elapsed=0
  local last_elapsed=-1
  local observation_started_seconds=$SECONDS
  local measurement_window_started=0
  local probe_hold_seconds
  while [[ "$elapsed" -lt "$run_observe_seconds" ]] && process_is_running "$app_pid"; do
    # SECONDS is monotonic for the lifetime of this bash process. Derive the
    # schedule from an absolute origin so the HID hold and ACK polling
    # do not stretch a nominal 610-second measurement into a much longer wall
    # interval. Re-anchor naturally by skipping duplicate ticks after a late
    # iteration; any missed scheduled input remains visible as incomplete
    # evidence instead of being fired in a burst.
    elapsed=$((SECONDS - observation_started_seconds))
    if [[ "$elapsed" -le "$last_elapsed" ]]; then
      sleep 0.1
      continue
    fi
    last_elapsed="$elapsed"
    if [[ "$elapsed" -ge "$run_observe_seconds" ]]; then
      break
    fi
    observed_helper_pids="$CURRENT_HELPER_PIDS"
    if ! refresh_owned_helpers "$app_pid" "$diagnostics_file" || [[ "$observed_helper_pids" != "$CURRENT_HELPER_PIDS" ]]; then
      printf 'FAIL %s run %s: helper ownership changed during the launch\n' "$name" "$run_index" >&2
      hid_failed=1
      break
    fi
    if (( elapsed % 5 == 0 )); then
      sample_processes "$elapsed" "$app_pid" "$helper_pid" "$process_samples"
    fi
    probe_key=""
    if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then
      probe_key="$(strict_probe_key_for_elapsed "$elapsed" "$run_observe_seconds" "$game_id" || true)"
    fi
    if strict_measurement_should_start "$analysis_mode" "$measurement_window_started" "$elapsed"; then
      # Record the contractual 90-second boundary even if a late iteration
      # observes the crossing one tick afterwards. The report still requires
      # at least 600 seconds of timestamped gameplay after this marker.
      # Bind the current raw SDL serial before publishing that boundary. Any
      # keydown from this point until the first scheduled legacy probe must
      # therefore fail the exact-before comparison instead of being absorbed
      # as a new baseline at 96 seconds.
      input_serial_expected="$(input_visible_serial "$diagnostics_file")"
      write_strict_measurement_window "$measurement_window" "$STRICT_WARMUP_SECONDS" "$elapsed"
      printf 'measurementBaselineSerial=%s\n' "$input_serial_expected" >>"$run_dir/input-probe.log"
      measurement_window_started=1
    fi
    if [[ -n "$probe_key" ]]; then
      if ! process_is_running "$helper_pid"; then
        printf 'FAIL %s run %s: helper disappeared before scheduled HID input at %ss\n' "$name" "$run_index" "$elapsed" >&2
        hid_failed=1
        break
      fi
      probe_hid_input="$(strict_probe_hid_input_for_elapsed "$elapsed" "$game_id" "$analysis_mode" "$probe_key")"
      probe_movement_mode="walk"
      if [[ "$probe_hid_input" == shift+* ]]; then
        probe_movement_mode="dash"
        dash_probe_attempts=$((dash_probe_attempts + 1))
      else
        walk_probe_attempts=$((walk_probe_attempts + 1))
      fi
      probe_hold_seconds="$(strict_probe_hold_seconds_for_elapsed "$elapsed" "$game_id" "$analysis_mode")"
      printf 'elapsed=%s key=%s mode=%s\n' \
        "$elapsed" "$probe_hid_input" "$probe_movement_mode" >>"$run_dir/input-probe.log"
      printf 'elapsed=%s holdSeconds=%s\n' \
        "$elapsed" "$probe_hold_seconds" >>"$run_dir/input-probe.log"
      input_ack_before="$(input_visible_serial "$diagnostics_file")"
      if [[ -n "$input_serial_expected" && "$input_ack_before" -ne "$input_serial_expected" ]]; then
        printf 'FAIL %s run %s: unexpected external keydown between probes at %ss expectedSerial=%s actualSerial=%s\n' \
          "$name" "$run_index" "$elapsed" "$input_serial_expected" "$input_ack_before" >&2
        hid_failed=1
        break
      fi
      if [[ "$probe_movement_mode" == "dash" ]]; then
        input_serial_delta=2
      else
        input_serial_delta=1
      fi
      input_serial_target=$((input_ack_before + input_serial_delta))
      # Legacy Essentials movement polling needs a sustained key-down to move
      # reliably. The visible-input latency probe still timestamps the first
      # frame that observes the press, independently of this release delay.
      if ! run_pid_directed_input "$run_dir/input-probe.log" "$helper_pid" "$probe_hid_input" "$probe_hold_seconds" 1 0; then
        printf 'FAIL %s run %s: scheduled HID input failed at %ss\n' "$name" "$run_index" "$elapsed" >&2
        hid_failed=1
        break
      fi
      input_ack_observed=0
      for _ in $(seq 1 60); do
        input_ack_after="$(input_visible_serial "$diagnostics_file")"
        if [[ "$input_ack_after" -gt "$input_serial_target" ]]; then
          printf 'FAIL %s run %s: unexpected external keydown during probe at %ss expectedSerial=%s actualSerial=%s\n' \
            "$name" "$run_index" "$elapsed" "$input_serial_target" "$input_ack_after" >&2
          hid_failed=1
          break
        fi
        if [[ "$input_ack_after" -eq "$input_serial_target" ]]; then
          input_ack_observed=1
          input_serial_expected="$input_ack_after"
          if [[ "$probe_movement_mode" == "dash" ]]; then
            dash_probe_visible_acks=$((dash_probe_visible_acks + 1))
          else
            walk_probe_visible_acks=$((walk_probe_visible_acks + 1))
          fi
          printf 'elapsed=%s visibleAckBefore=%s visibleAckAfter=%s mode=%s\n' \
            "$elapsed" "$input_ack_before" "$input_ack_after" "$probe_movement_mode" >>"$run_dir/input-probe.log"
          break
        fi
        sleep 0.05
      done
      if [[ "$hid_failed" -ne 0 ]]; then
        break
      fi
      if [[ "$input_ack_observed" -ne 1 ]]; then
        printf 'FAIL %s run %s: scheduled HID input lacked a new visible-frame ACK at %ss\n' "$name" "$run_index" "$elapsed" >&2
        hid_failed=1
        break
    fi
    fi
  done

  if [[ "$analysis_mode" == "strict" && -n "$input_serial_expected" ]]; then
    input_ack_after="$(input_visible_serial "$diagnostics_file")"
    if [[ "$input_ack_after" -ne "$input_serial_expected" ]]; then
      printf 'FAIL %s run %s: unexpected external keydown after final probe expectedSerial=%s actualSerial=%s\n' \
        "$name" "$run_index" "$input_serial_expected" "$input_ack_after" >&2
      hid_failed=1
    fi
  fi

  printf 'summary walkAttempts=%s walkVisibleAcks=%s dashAttempts=%s dashVisibleAcks=%s\n' \
    "$walk_probe_attempts" "$walk_probe_visible_acks" "$dash_probe_attempts" "$dash_probe_visible_acks" \
    >>"$run_dir/input-probe.log"

  if [[ "$hid_failed" -ne 0 ]]; then
    shutdown_run_processes "$app_pid" "$shutdown_log" || true
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    return 1
  fi

  if [[ "$analysis_mode" == "strict" ]]; then
    if [[ ! -s "$measurement_window" ]]; then
      printf 'FAIL %s run %s: strict measurement boundary was not recorded\n' "$name" "$run_index" >&2
      shutdown_run_processes "$app_pid" "$shutdown_log" || true
      archive_failed_state "$isolated_root" "$run_dir"
      return 1
    fi
    finish_strict_measurement_window "$measurement_window" "$elapsed"
  fi

  if ! process_is_running "$app_pid"; then
    printf 'FAIL %s run %s: launcher exited early\n' "$name" "$run_index" >&2
    shutdown_run_processes "$app_pid" "$shutdown_log" || true
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    rm -rf "$isolated_root"
    return 1
  fi

  if ! shutdown_run_processes "$app_pid" "$shutdown_log" 1; then
    printf 'FAIL %s run %s: shutdown was forced or left the launcher/helper alive\n' "$name" "$run_index" >&2
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    rm -rf "$isolated_root"
    return 1
  fi

  if ! verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index"; then
    archive_failed_state "$isolated_root" "$run_dir"
    rm -rf "$isolated_root"
    return 1
  fi

  if [[ ! -s "$diagnostics_file" ]]; then
    printf 'FAIL %s run %s: no isolated diagnostics\n' "$name" "$run_index" >&2
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    rm -rf "$isolated_root"
    return 1
  fi

  ruby "$ROOT_DIR/Scripts/rpgmr_smoke_report.rb" \
    "$diagnostics_file" \
    "$run_dir/smoke-report.json" \
    "$game_id" \
    "$certification_game_title" \
    "$run_index" \
    "$target_fps" \
    "$process_samples" \
    "$analysis_mode" \
    "$measurement_window" \
    "$run_dir/input-probe.log" || {
    cp "$diagnostics_file" "$run_dir/diagnostics.ndjson" 2>/dev/null || true
    verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
    archive_failed_state "$isolated_root" "$run_dir"
    return 1
  }

  if [[ -n "$certification_seed_directory" ]]; then
    if ! validate_certification_binding_after_run \
      "$certification_seed_directory" \
      "$game_id" \
      "$game_root" \
      "$run_dir/game-artifacts-before.json" \
      "$launch_started_epoch" \
      "$run_dir/binding-validation.json" \
      "$certification_game_title" \
      "$run_dir/smoke-report.json" \
      "$measurement_window"; then
      printf 'FAIL %s run %s: certification seed/profile is missing, stale, or fingerprint-invalid\n' "$name" "$run_index" >&2
      verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
      archive_failed_state "$isolated_root" "$run_dir"
      return 1
    fi
    if ! publish_certification_binding "$certification_seed_directory" "$game_report_dir/seed"; then
      printf 'FAIL %s run %s: certification binding differs from another strict run\n' "$name" "$run_index" >&2
      verify_run_guards_after_run "$game_root" "$game_id" "$run_dir" "$name" "$run_index" || true
      archive_failed_state "$isolated_root" "$run_dir"
      return 1
    fi
  fi

  cp "$diagnostics_file" "$run_dir/diagnostics.ndjson"
  rm -rf "$isolated_root"
  CURRENT_ISOLATED_ROOT=""
  CURRENT_APP_PID=""
  CURRENT_HELPER_PIDS=""
  CURRENT_DIAGNOSTICS_FILE=""
  CURRENT_SHUTDOWN_LOG=""
  printf 'PASS %s cold launch %s/%s\n' "$name" "$run_index" "$RUNS"
}

selected_count=0
for row in "${GAME_ROWS[@]}"; do
  IFS='|' read -r game_name game_id target_fps <<< "$row"
  if ! matches_requested_game "$game_name" "$game_id"; then
    continue
  fi
  selected_count=$((selected_count + 1))
  for run_index in $(seq 1 "$RUNS"); do
    run_one_smoke "$game_name" "$game_id" "$target_fps" "$run_index"
  done
done

if [[ "$selected_count" -eq 0 ]]; then
  printf 'No configured game matched: %s\n' "$REQUESTED_GAME" >&2
  exit 2
fi

printf 'Certification smoke reports: %s\n' "$REPORT_ROOT"
