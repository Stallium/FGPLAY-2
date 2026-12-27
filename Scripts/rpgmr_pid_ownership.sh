#!/usr/bin/env bash

# Shared PID ownership helpers. This file is sourced by the certification
# harnesses and can also be executed directly to exercise the selector.
rpgmr_parent_pid() {
  /bin/ps -o ppid= -p "$1" 2>/dev/null | /usr/bin/tr -d '[:space:]'
}

rpgmr_canonical_existing_path() {
  local path="$1"
  local parent
  local name
  if [[ -d "$path" ]]; then
    (cd "$path" && /bin/pwd -P)
    return
  fi
  parent="$(/usr/bin/dirname "$path")"
  name="$(/usr/bin/basename "$path")"
  [[ -d "$parent" ]] || return 1
  printf '%s/%s\n' "$(cd "$parent" && /bin/pwd -P)" "$name"
}

rpgmr_helper_executable_from_command() {
  local command="$1"
  case "$command" in
    */mkxp-z-arm64*)
      printf '%s/mkxp-z-arm64\n' "${command%%/mkxp-z-arm64*}"
      ;;
    *)
      return 1
      ;;
  esac
}

rpgmr_direct_child_pids() {
  local app_pid="$1"
  local candidates="$2"
  local candidate_pid
  local parent_pid
  for candidate_pid in $candidates; do
    parent_pid="$(rpgmr_parent_pid "$candidate_pid")"
    if [[ "$parent_pid" == "$app_pid" ]]; then
      printf '%s\n' "$candidate_pid"
    fi
  done
}

rpgmr_unique_direct_child_pid() {
  local matches
  matches="$(rpgmr_direct_child_pids "$1" "$2")"
  [[ "$(printf '%s\n' "$matches" | awk 'NF { count += 1 } END { print count + 0 }')" -eq 1 ]] || return 1
  printf '%s\n' "$matches"
}

rpgmr_latest_helper_launch_id() {
  local diagnostics="$1"
  [[ -f "$diagnostics" ]] || return 0
  /usr/bin/ruby -rjson -e '
    events = File.readlines(ARGV[0], chomp: true).map { |line| JSON.parse(line) rescue nil }.compact
    launches = events.select do |event|
      event["source"].to_s == "launch_orchestration" &&
        event["message"].to_s.match?(/\Amkxp-z lanzado con PID [0-9]+ usando /) &&
        !event["launchID"].to_s.empty?
    end
    print launches.last["launchID"] if launches.last
  ' "$diagnostics"
}

rpgmr_helper_pids_for_launch() {
  local diagnostics="$1"
  local launch_id="$2"
  [[ -f "$diagnostics" && -n "$launch_id" ]] || return 0
  /usr/bin/ruby -rjson -e '
    launch_id = ARGV[1]
    events = File.readlines(ARGV[0], chomp: true).map { |line| JSON.parse(line) rescue nil }.compact
    matches = events.select do |event|
      event["launchID"].to_s == launch_id &&
        event["source"].to_s == "launch_orchestration" &&
        event["message"].to_s.match?(/\Amkxp-z lanzado con PID [0-9]+ usando /)
    end
    puts matches.map { |event| event["message"][/\Amkxp-z lanzado con PID ([0-9]+)/, 1] }.compact.uniq
  ' "$diagnostics" "$launch_id"
}

rpgmr_validate_new_helper_pid() {
  local helper_pid="$1"
  local app_pid="$2"
  local helper_root="$3"
  local parent_pid
  local process_group
  local command
  local command_executable
  local canonical_command_executable
  local canonical_helper_root
  case "$helper_pid" in ''|*[!0-9]*) return 1 ;; esac
  [[ "$helper_pid" -gt 1 ]] || return 1
  kill -0 "$helper_pid" >/dev/null 2>&1 || return 1
  parent_pid="$(rpgmr_parent_pid "$helper_pid")"
  [[ "$parent_pid" == "$app_pid" ]] || return 1
  process_group="$(/bin/ps -o pgid= -p "$helper_pid" 2>/dev/null | /usr/bin/tr -d '[:space:]')"
  [[ "$process_group" == "$helper_pid" ]] || return 1
  command="$(/bin/ps -ww -o command= -p "$helper_pid" 2>/dev/null)"
  command_executable="$(rpgmr_helper_executable_from_command "$command")" || return 1
  [[ -x "$command_executable" ]] || return 1
  canonical_command_executable="$(rpgmr_canonical_existing_path "$command_executable")" || return 1
  canonical_helper_root="$(rpgmr_canonical_existing_path "$helper_root")" || return 1
  case "$canonical_command_executable" in
    "$canonical_helper_root"/*/mkxp-z.app/Contents/MacOS/mkxp-z-arm64) ;;
    *) return 1 ;;
  esac
}

rpgmr_capture_launch_helper_pids() {
  local diagnostics="$1"
  local launch_id="$2"
  local app_pid="$3"
  local helper_root="$4"
  local candidates
  local helper_pid
  candidates="$(rpgmr_helper_pids_for_launch "$diagnostics" "$launch_id")"
  for helper_pid in $candidates; do
    rpgmr_validate_new_helper_pid "$helper_pid" "$app_pid" "$helper_root" || return 2
  done
  printf '%s\n' "$candidates" | /usr/bin/awk 'NF && !seen[$1]++ { print $1 }'
}

rpgmr_process_group_members() {
  local roots="$1"
  [[ -n "$(printf '%s' "$roots" | /usr/bin/tr -d '[:space:]')" ]] || return 0
  /bin/ps -axo pid=,pgid= 2>/dev/null | /usr/bin/awk -v roots="$roots" '
    BEGIN { count = split(roots, values, /[[:space:]]+/); for (i = 1; i <= count; i++) if (values[i] != "") owned[values[i]] = 1 }
    owned[$2] { print $1 }
  '
}

rpgmr_owned_helper_processes() {
  local roots="$1"
  {
    printf '%s\n' "$roots"
    rpgmr_process_group_members "$roots"
  } | /usr/bin/awk 'NF && !seen[$1]++ { print $1 }'
}

rpgmr_live_pids() {
  local pid
  local state
  for pid in $1; do
    state="$(/bin/ps -o stat= -p "$pid" 2>/dev/null | /usr/bin/awk 'NF { print $1; exit }')"
    if kill -0 "$pid" >/dev/null 2>&1 && [[ -n "$state" && "$state" != Z* ]]; then
      printf '%s\n' "$pid"
    fi
  done
}

rpgmr_pid_ownership_self_test() {
  local fixture_root
  local child_file
  local owner_pid=""
  local owned_pid=""
  local second_owned_pid=""
  local foreign_pid=""
  local selected=""
  local ambiguous=""
  local diagnostics
  local parsed_launch
  local parsed_pids
  local canonical_fixture
  local expected_canonical_fixture
  local parsed_helper_executable
  local attempt=0
  fixture_root="$(mktemp -d /tmp/rpgmr-pid-ownership.XXXXXX)"
  child_file="$fixture_root/child.pid"

  /bin/sh -c 'sleep 30 & first=$!; sleep 30 & second=$!; printf "%s\n%s\n" "$first" "$second" >"$1"; wait "$first"; wait "$second"' sh "$child_file" &
  owner_pid="$!"
  sleep 30 &
  foreign_pid="$!"

  while [[ ! -s "$child_file" && "$attempt" -lt 50 ]]; do
    sleep 0.02
    attempt=$((attempt + 1))
  done
  if [[ -s "$child_file" ]]; then
    owned_pid="$(/usr/bin/sed -n '1p' "$child_file")"
    second_owned_pid="$(/usr/bin/sed -n '2p' "$child_file")"
    selected="$(rpgmr_unique_direct_child_pid "$owner_pid" "$foreign_pid $owned_pid" || true)"
    ambiguous="$(rpgmr_unique_direct_child_pid "$owner_pid" "$owned_pid $second_owned_pid" || true)"
  fi

  diagnostics="$fixture_root/diagnostics.ndjson"
  printf '%s\n' \
    '{"launchID":"old","source":"launch_orchestration","message":"mkxp-z lanzado con PID 99 usando ruby18."}' \
    '{"launchID":"current","source":"launch_orchestration","message":"mkxp-z lanzado con PID 100 usando ruby30."}' \
    >"$diagnostics"
  parsed_launch="$(rpgmr_latest_helper_launch_id "$diagnostics")"
  parsed_pids="$(rpgmr_helper_pids_for_launch "$diagnostics" current)"
  canonical_fixture="$(rpgmr_canonical_existing_path "$fixture_root")"
  expected_canonical_fixture="$(cd "$fixture_root" && /bin/pwd -P)"
  parsed_helper_executable="$(rpgmr_helper_executable_from_command "$fixture_root/FGplay 2.app/Contents/Resources/MKXP/ruby30/mkxp-z.app/Contents/MacOS/mkxp-z-arm64 --debug")"

  kill -TERM "$owner_pid" "$owned_pid" "$second_owned_pid" "$foreign_pid" >/dev/null 2>&1 || true
  wait "$owner_pid" >/dev/null 2>&1 || true
  wait "$foreign_pid" >/dev/null 2>&1 || true
  rm -rf "$fixture_root"

  [[ -n "$owned_pid" && -n "$second_owned_pid" && "$selected" == "$owned_pid" && -z "$ambiguous" && "$parsed_launch" == "current" && "$parsed_pids" == "100" && "$canonical_fixture" == "$expected_canonical_fixture" && "$parsed_helper_executable" == "$fixture_root/FGplay 2.app/Contents/Resources/MKXP/ruby30/mkxp-z.app/Contents/MacOS/mkxp-z-arm64" ]] || {
    printf 'PID ownership self-test failed: owner=%s owned=%s second=%s foreign=%s selected=%s ambiguous=%s\n' \
      "$owner_pid" "$owned_pid" "$second_owned_pid" "$foreign_pid" "$selected" "$ambiguous" >&2
    return 1
  }
  if rpgmr_validate_new_helper_pid 1 "$owner_pid" /tmp; then
    printf 'PID ownership self-test accepted PID 1\n' >&2
    return 1
  fi
  printf 'rpgmr_pid_ownership self-test: PASS\n'
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  rpgmr_pid_ownership_self_test
fi
