#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
device_udid=${1:-${RPGMR_DIRECT_TOUCH_SIMULATOR_UDID:-}}

if [ -z "$device_udid" ]; then
  device_udid=$(
    xcrun simctl list devices available --json |
      ruby -rjson -e '
        devices = JSON.parse(STDIN.read).fetch("devices").values.flatten
        candidate = devices.find do |device|
          device["isAvailable"] &&
            device.fetch("name", "").include?("iPad Pro 11-inch") &&
            device.fetch("udid", "") != ""
        end
        candidate ||= devices.find do |device|
          device["isAvailable"] &&
            device.fetch("name", "").start_with?("iPad") &&
            device.fetch("udid", "") != ""
        end
        abort "No hay un simulador iPad disponible." unless candidate
        print candidate.fetch("udid")
      '
  )
fi

device_record=$(
  xcrun simctl list devices available --json |
    ruby -rjson -e '
      udid = ARGV.fetch(0)
      devices = JSON.parse(STDIN.read).fetch("devices").values.flatten
      device = devices.find { |entry| entry["udid"] == udid }
      abort "El UDID no corresponde a un simulador disponible." unless device
      name = device.fetch("name", "")
      abort "La prueba exige un simulador iPhone o iPad." unless
        name.start_with?("iPad") || name.start_with?("iPhone")
      print "#{device.fetch("name")}|#{device.fetch("state")}"
    ' "$device_udid"
)
device_name=${device_record%%|*}
device_state=${device_record#*|}

run_root=$(mktemp -d /tmp/RPGMR-direct-touch-rgss-e2e.XXXXXX)
derived_data="$run_root/DerivedData"
fixture_source="$run_root/RPGMRDirectTouchFixture"
result_bundle="$run_root/DirectTouchRGSS.xcresult"
attachments_directory="$run_root/attachments"
diagnostics_directory="$run_root/diagnostics"
trace_file="$run_root/direct-touch-trace.log"
build_log="$run_root/build.log"
test_log="$run_root/test.log"
diagnostics_export_log="$run_root/diagnostics-export.log"
bundle_identifier="com.alvarito.fgplay2.ios"
app_path="$derived_data/Build/Products/Debug-iphonesimulator/FGplay 2.app"
xctestrun_file=""
fixture_target=""
previous_fixture=""
direct_touch_preference_target=""
previous_direct_touch_preference=""
orientation_preference_target=""
previous_orientation_preference=""
game_runtime_preferences_target=""
previous_game_runtime_preferences=""

cleanup() {
  xcrun simctl terminate "$device_udid" "$bundle_identifier" >/dev/null 2>&1 ||
    true
  current_data_container=$(
    xcrun simctl get_app_container \
      "$device_udid" "$bundle_identifier" data 2>/dev/null || true
  )
  case "$current_data_container" in
    *"/CoreSimulator/Devices/$device_udid/data/Containers/Data/Application/"*)
      fixture_target="$current_data_container/Documents/ImportedGames/RPGMRDirectTouchFixture"
      direct_touch_preference_target="$current_data_container/Library/Application Support/GameInput/00000000-0000-4000-8000-000000000001/direct-touch.json"
      orientation_preference_target="$current_data_container/Library/Application Support/RPGMakerRunner/game-orientation-preferences.json"
      game_runtime_preferences_target="$current_data_container/Library/Application Support/GameRuntime/00000000-0000-4000-8000-000000000001"
      ;;
  esac
  if [ -n "$game_runtime_preferences_target" ] &&
    [ -e "$game_runtime_preferences_target" ]; then
    consumed_game_runtime="$run_root/game-runtime-preferences-removed-from-simulator"
    if [ ! -e "$consumed_game_runtime" ]; then
      mv "$game_runtime_preferences_target" "$consumed_game_runtime"
    fi
  fi
  if [ -n "$previous_game_runtime_preferences" ] &&
    [ -e "$previous_game_runtime_preferences" ]; then
    mkdir -p "$(dirname -- "$game_runtime_preferences_target")"
    mv "$previous_game_runtime_preferences" "$game_runtime_preferences_target"
  fi
  if [ -n "$direct_touch_preference_target" ] &&
    [ -e "$direct_touch_preference_target" ]; then
    consumed_preference="$run_root/direct-touch-preference-removed-from-simulator.json"
    if [ ! -e "$consumed_preference" ]; then
      mv "$direct_touch_preference_target" "$consumed_preference"
    fi
  fi
  if [ -n "$previous_direct_touch_preference" ] &&
    [ -e "$previous_direct_touch_preference" ]; then
    mkdir -p "$(dirname -- "$direct_touch_preference_target")"
    mv "$previous_direct_touch_preference" "$direct_touch_preference_target"
  fi
  if [ -n "$orientation_preference_target" ] &&
    [ -e "$orientation_preference_target" ]; then
    consumed_orientation="$run_root/orientation-preference-removed-from-simulator.json"
    if [ ! -e "$consumed_orientation" ]; then
      mv "$orientation_preference_target" "$consumed_orientation"
    fi
  fi
  if [ -n "$previous_orientation_preference" ] &&
    [ -e "$previous_orientation_preference" ]; then
    mkdir -p "$(dirname -- "$orientation_preference_target")"
    mv "$previous_orientation_preference" "$orientation_preference_target"
  fi
  if [ -n "$fixture_target" ] && [ -e "$fixture_target" ]; then
    consumed_fixture="$run_root/fixture-removed-from-simulator"
    if [ ! -e "$consumed_fixture" ]; then
      mv "$fixture_target" "$consumed_fixture"
    fi
  fi
  if [ -n "$previous_fixture" ] && [ -e "$previous_fixture" ]; then
    mkdir -p "$(dirname -- "$fixture_target")"
    mv "$previous_fixture" "$fixture_target"
  fi
}
trap cleanup EXIT HUP INT TERM

echo "RPGMR direct-touch RGSS E2E"
echo "simulator=$device_name ($device_udid)"
echo "artifacts=$run_root"

"$repo_root/Scripts/ios-engine/make-rgss-fixture.sh" "$fixture_source"

if [ "$device_state" != "Booted" ]; then
  xcrun simctl boot "$device_udid"
fi
xcrun simctl bootstatus "$device_udid" -b

if ! xcodebuild build-for-testing -quiet \
  -project "$repo_root/FGplay.xcodeproj" \
  -scheme RPGMakerRunnerIOS \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$device_udid" \
  -derivedDataPath "$derived_data" \
  CODE_SIGNING_ALLOWED=NO >"$build_log" 2>&1
then
  tail -200 "$build_log"
  echo "Build fallido. Log: $build_log" >&2
  exit 1
fi

test -d "$app_path"
xctestrun_file=$(
  find "$derived_data/Build/Products" \
    -maxdepth 1 \
    -name 'RPGMakerRunnerIOS_*.xctestrun' \
    -print |
    head -1
)
test -f "$xctestrun_file"
/usr/libexec/PlistBuddy \
  -c "Add :RPGMakerRunnerIOSUITests:EnvironmentVariables:RPGMR_RUN_DIRECT_TOUCH_RGSS_E2E string 1" \
  "$xctestrun_file"

xcrun simctl install "$device_udid" "$app_path"
data_container=$(
  xcrun simctl get_app_container \
    "$device_udid" "$bundle_identifier" data
)
case "$data_container" in
  *"/CoreSimulator/Devices/$device_udid/data/Containers/Data/Application/"*)
    ;;
  *)
    echo "Contenedor de simulador inesperado: $data_container" >&2
    exit 1
    ;;
esac

fixture_target="$data_container/Documents/ImportedGames/RPGMRDirectTouchFixture"
mkdir -p "$(dirname -- "$fixture_target")"
if [ -e "$fixture_target" ]; then
  previous_fixture="$run_root/fixture-present-before-test"
  mv "$fixture_target" "$previous_fixture"
fi
/usr/bin/ditto "$fixture_source" "$fixture_target"

# The fixture UUID is stable across runs. Isolate all runtime preferences for
# that UUID so a consent or Turbo identity created by an older build cannot
# surface a migration alert over the RGSS frame and turn a direct-touch failure
# into a false negative. The previous directory is restored in cleanup.
game_runtime_preferences_target="$data_container/Library/Application Support/GameRuntime/00000000-0000-4000-8000-000000000001"
if [ -e "$game_runtime_preferences_target" ]; then
  previous_game_runtime_preferences="$run_root/game-runtime-preferences-before-test"
  mv "$game_runtime_preferences_target" "$previous_game_runtime_preferences"
fi

# The fixture identity is intentionally stable and ephemeral. Enable its
# per-game direct-touch preference before launch so the live SDL session never
# needs an accessibility query to open SwiftUI settings. Preserve and restore
# any simulator value that existed before this isolated run.
direct_touch_preference_target="$data_container/Library/Application Support/GameInput/00000000-0000-4000-8000-000000000001/direct-touch.json"
mkdir -p "$(dirname -- "$direct_touch_preference_target")"
if [ -e "$direct_touch_preference_target" ]; then
  previous_direct_touch_preference="$run_root/direct-touch-preference-before-test.json"
  mv "$direct_touch_preference_target" "$previous_direct_touch_preference"
fi
printf '%s\n' '{"isEnabled":true,"schemaVersion":1}' \
  >"$direct_touch_preference_target"

# Keep the iPhone E2E in a physical portrait coordinate space. An iPad run can
# request the same real per-game portrait path with
# RPGMR_DIRECT_TOUCH_FORCE_PORTRAIT=1. The preference is isolated to the
# fixture UUID and is restored on every exit.
case "$device_name" in
  iPhone*)
    force_portrait=1
    ;;
  iPad*)
    force_portrait=${RPGMR_DIRECT_TOUCH_FORCE_PORTRAIT:-0}
    ;;
  *)
    force_portrait=0
    ;;
esac
if [ "$force_portrait" = "1" ]; then
    orientation_preference_target="$data_container/Library/Application Support/RPGMakerRunner/game-orientation-preferences.json"
    mkdir -p "$(dirname -- "$orientation_preference_target")"
    if [ -e "$orientation_preference_target" ]; then
      previous_orientation_preference="$run_root/orientation-preference-before-test.json"
      mv "$orientation_preference_target" "$previous_orientation_preference"
    fi
    printf '%s\n' \
      '{"games":{"00000000-0000-4000-8000-000000000001":"preferPortrait"},"schemaVersion":1}' \
      >"$orientation_preference_target"
fi

if ! xcodebuild test-without-building -quiet \
    -xctestrun "$xctestrun_file" \
    -destination "platform=iOS Simulator,id=$device_udid" \
    -only-testing:RPGMakerRunnerIOSUITests/IOSDirectTouchRGSSE2EUITests/testTapAndDragReachRGSSAtTheTransformedCoordinates \
    -resultBundlePath "$result_bundle" \
    CODE_SIGNING_ALLOWED=NO >"$test_log" 2>&1
then
  tail -250 "$test_log"
  echo "E2E fallido. Resultados: $result_bundle" >&2
  exit 1
fi

summary=$(
  xcrun xcresulttool get test-results summary \
    --path "$result_bundle" --compact
)
echo "$summary"
printf '%s' "$summary" |
  ruby -rjson -e '
    summary = JSON.parse(STDIN.read)
    abort "La E2E no ejecutó exactamente una prueba aprobada." unless
      summary["result"] == "Passed" &&
      summary["passedTests"] == 1 &&
      summary["failedTests"] == 0 &&
      summary["skippedTests"] == 0
  '
if ! xcrun xcresulttool export attachments \
  --path "$result_bundle" \
  --output-path "$attachments_directory" >/dev/null 2>&1
then
  echo "No se pudieron exportar los adjuntos visuales RGSS." >&2
  exit 1
fi
ruby -rjson -e '
  manifest = JSON.parse(File.read(ARGV.fetch(0)))
  names = manifest.flat_map { |entry| entry.fetch("attachments") }
                  .map { |entry| entry.fetch("suggestedHumanReadableName") }
  required = [
    "RGSS direct touch tap · before",
    "RGSS direct touch tap · after",
    "RGSS direct touch tap · coordinates",
    "RGSS direct touch drag · before",
    "RGSS direct touch drag · after",
    "RGSS direct touch drag · coordinates"
  ]
  missing = required.reject do |fragment|
    names.any? { |name| name.include?(fragment) }
  end
  abort "Faltan adjuntos E2E: #{missing.join(", ")}" unless missing.empty?
' "$attachments_directory/manifest.json"

if ! xcrun xcresulttool export diagnostics \
  --path "$result_bundle" \
  --output-path "$diagnostics_directory" \
  >"$diagnostics_export_log" 2>&1
then
  tail -100 "$diagnostics_export_log"
  echo "No se pudieron exportar las trazas nativas/RGSS." >&2
  exit 1
fi
app_stdout=$(
  find "$diagnostics_directory" \
    -name 'StandardOutputAndStandardError-com.alvarito.fgplay2.ios.txt' \
    -type f \
    -print \
    -quit
)
if [ -z "$app_stdout" ] || [ ! -f "$app_stdout" ]; then
  echo "El xcresult no contiene stdout de la app bajo prueba." >&2
  exit 1
fi
ruby -e '
  log = File.read(ARGV.fetch(0))
  trace_path = ARGV.fetch(1)
  trace = log.lines.select { |line| line.start_with?("RPGMR_") }.join
  File.write(trace_path, trace)

  def near?(actual_x, actual_y, expected_x, expected_y)
    (actual_x - expected_x).abs <= 1 &&
      (actual_y - expected_y).abs <= 1
  end

  def has_rgss_point?(log, expected_x, expected_y, left)
    log.lines.any? do |line|
      next false unless line.include?("RPGMR_DIRECT_POINTER_RGSS")
      match = line.match(/rgss=\((-?\d+),(-?\d+)\).*left=(\d)/)
      match &&
        match[3].to_i == left &&
        near?(
          match[1].to_i,
          match[2].to_i,
          expected_x,
          expected_y
        )
    end
  end

  def has_fixture_point?(log, expected_x, expected_y)
    log.lines.any? do |line|
      next false unless line.include?("RPGMR_FIXTURE_DIRECT_TOUCH")
      match = line.match(/x=(-?\d+) y=(-?\d+)/)
      match &&
        near?(
          match[1].to_i,
          match[2].to_i,
          expected_x,
          expected_y
        )
    end
  end

  requirements = {
    "resume nativo" => log.include?("RPGMR_NATIVE_RESUMED"),
    "geometría admitida" =>
      log.include?(
        "RPGMR_DIRECT_POINTER_GEOMETRY_ADMITTED enabled=1"
      ) ||
      log.include?(
        "RPGMR_DIRECT_POINTER_HOST enabled=1 geometry=1"
      ),
    "tap comenzó" =>
      log.include?(
        "RPGMR_DIRECT_POINTER_GESTURE phase=began sequence=1"
      ),
    "tap terminó" =>
      log.include?(
        "RPGMR_DIRECT_POINTER_GESTURE phase=ended sequence=1"
      ),
    "tap alcanzó RGSS" => has_rgss_point?(log, 320, 168, 1),
    "tap alcanzó el fixture Ruby" =>
      has_fixture_point?(log, 320, 168),
    "drag comenzó" =>
      log.include?(
        "RPGMR_DIRECT_POINTER_GESTURE phase=began sequence=2"
      ),
    "drag terminó" =>
      log.include?(
        "RPGMR_DIRECT_POINTER_GESTURE phase=ended sequence=2"
      ),
    "drag empezó en RGSS" => has_rgss_point?(log, 282, 202, 1),
    "drag llegó al fixture Ruby" =>
      has_fixture_point?(log, 371, 298),
    "drag liberó en RGSS" => has_rgss_point?(log, 371, 298, 0)
  }
  missing = requirements.reject { |_name, present| present }.keys
  abort "Faltan pruebas de traza E2E: #{missing.join(", ")}" unless
    missing.empty?
' "$app_stdout" "$trace_file"

echo "capturas=$attachments_directory"
echo "traza=$trace_file"
echo "diagnósticos=$diagnostics_directory"
echo "xcresult=$result_bundle"
