#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
results_root=${RPGMR_WARNING_RESULTS_DIR:-"$repo_root/.build/warning-audit"}
derived_root=${RPGMR_WARNING_DERIVED_DATA_DIR:-"${TMPDIR:-/tmp}/RPGMakerRunnerWarningAudit"}
platform=device
configuration=all
rebuild_native=0

usage() {
    cat <<'EOF'
Uso: Scripts/ios-engine/audit-warnings.sh [opciones]

Opciones:
  --platform device|simulator   Destino genérico; por defecto device.
  --configuration all|Debug|Release
  --rebuild-native              Reconstruye dependencias nativas desde cero.
  --help

La auditoría falla si el xcresult contiene un error, un warning del analizador
o un warning de compilación. Los resultados quedan en .build/warning-audit/.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --platform)
            [ "$#" -ge 2 ] || { echo "Falta el valor de --platform" >&2; exit 2; }
            platform=$2
            shift 2
            ;;
        --configuration)
            [ "$#" -ge 2 ] || { echo "Falta el valor de --configuration" >&2; exit 2; }
            configuration=$2
            shift 2
            ;;
        --rebuild-native)
            rebuild_native=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            echo "Opción desconocida: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$platform" in
    device)
        bootstrap_platform=device
        destination='generic/platform=iOS'
        ;;
    simulator)
        bootstrap_platform=simulator
        destination='generic/platform=iOS Simulator'
        ;;
    *) echo "Plataforma no válida: $platform" >&2; exit 2 ;;
esac

case "$configuration" in
    all) configurations='Debug Release' ;;
    Debug|Release) configurations=$configuration ;;
    *) echo "Configuración no válida: $configuration" >&2; exit 2 ;;
esac

mkdir -p "$results_root" "$derived_root"

if [ "$rebuild_native" -eq 1 ]; then
    native_log="$results_root/native-$platform.log"
    if ! "$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh" \
        --platform "$bootstrap_platform" --clean-work > "$native_log" 2>&1; then
        cat "$native_log" >&2
        exit 1
    fi
    cat "$native_log"
    "$repo_root/Scripts/ios-engine/check-native-warnings.sh" \
        --log "$native_log" \
        --platform "$platform" \
        --report "$results_root/native-$platform-warnings-report.txt"
else
    "$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh" \
        --platform "$bootstrap_platform" --verify-only
fi

for config in $configurations; do
    # Swift dependency files use Make syntax and Xcode does not escape the
    # colon in this repository's `IOS:MAC` path reliably. Keep DerivedData in
    # a neutral external directory; result bundles remain in the repository.
    derived_data="$derived_root/DerivedData-$platform-$config"
    result_bundle="$results_root/$platform-$config.xcresult"
    summary_json="$results_root/$platform-$config.json"
    build_log="$results_root/$platform-$config.log"

    rm -rf "$derived_data" "$result_bundle"
    xcodebuild build \
        -project "$repo_root/FGplay.xcodeproj" \
        -scheme RPGMakerRunnerIOS \
        -configuration "$config" \
        -destination "$destination" \
        -derivedDataPath "$derived_data" \
        -resultBundlePath "$result_bundle" \
        CODE_SIGNING_ALLOWED=NO \
        2>&1 | tee "$build_log"

    xcrun xcresulttool get build-results \
        --path "$result_bundle" --compact > "$summary_json"

    warning_count=$(/usr/bin/plutil -extract warningCount raw -o - "$summary_json" 2>/dev/null || echo 0)
    analyzer_count=$(/usr/bin/plutil -extract analyzerWarningCount raw -o - "$summary_json" 2>/dev/null || echo 0)
    error_count=$(/usr/bin/plutil -extract errorCount raw -o - "$summary_json" 2>/dev/null || echo 0)

    if [ "$warning_count" -ne 0 ] || [ "$analyzer_count" -ne 0 ] || [ "$error_count" -ne 0 ]; then
        echo "$config: $warning_count warnings, $analyzer_count analyzer warnings, $error_count errors." >&2
        exit 1
    fi

    echo "$config: xcresult limpio (warningCount == 0)."
done
