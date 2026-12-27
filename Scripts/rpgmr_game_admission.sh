#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
profile=
game_root=
platform=both
output=

usage() {
    echo "Usage: $0 --profile IDENTIFIER --game-root PATH [--platform ios|macos|both] [--output REPORT.json]" >&2
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --profile) profile=${2:?}; shift 2 ;;
        --game-root) game_root=${2:?}; shift 2 ;;
        --platform) platform=${2:?}; shift 2 ;;
        --output) output=${2:?}; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
done

case "$platform" in ios|macos|both) ;; *) usage; exit 2 ;; esac
case "$profile" in
    pokemon_z|pokemon_anil|pokemon_iberia|pokemon_opalo|pokemon_titan|\
    pokemon_africanvs|pokemon_uranium|pokemon_rejuvenation|pokemon_nova|\
    pokemon_realidea|pokemon_relict) ;;
    *) echo "Perfil no registrado: $profile" >&2; exit 2 ;;
esac

[ -d "$game_root" ] || { echo "No existe el juego: $game_root" >&2; exit 2; }
command -v ruby >/dev/null 2>&1 || { echo "Falta Ruby para generar JSON." >&2; exit 3; }

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-admission.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM
checks="$tmp_dir/checks.tsv"
: > "$checks"

add_check() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$checks"
}

native_state=passed
native_summary="Contrato nativo no aplicable a macOS"
if [ "$platform" = ios ] || [ "$platform" = both ]; then
    if "$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh" \
        --platform all --verify-only >/dev/null 2>&1; then
        native_summary="Bindings iOS de dispositivo y simulador verificados"
    else
        native_state=failed
        native_summary="Bindings iOS ausentes, obsoletos o sin capacidades"
    fi
fi
add_check native_engine "$native_state" "$native_summary"

if find "$game_root" -maxdepth 2 -type f \( -iname '*.ini' -o -iname '*.rgssad' -o -iname 'Scripts.rxdata' \) -print -quit | grep -q .; then
    add_check engine_detection passed "Descriptor RGSS localizable"
else
    add_check engine_detection failed "No se encontró INI, RGSSAD ni Scripts.rxdata"
fi

add_check script_compatibility pending "Ejecutar fixtures con la variante Ruby seleccionada"
add_check warning_floods pending "Exigir cero avisos repetidos en el recorrido"

windows_count=$(find "$game_root" -maxdepth 5 -type f \( -iname '*.dll' -o -iname '*.exe' \) -print | wc -l | tr -d ' ')
if [ "$windows_count" -gt 0 ]; then
    add_check windows_dependencies pending "$windows_count dependencias Windows requieren política o shim"
else
    add_check windows_dependencies passed "Sin binarios Windows visibles"
fi

add_check text_input passed "Política de texto obligatoria en GameCompatibilityPreset"
add_check audio pending "Probar BGM, SE, MIDI, teclado y cambio de ruta"
add_check frame_pacing passed "Objetivo FPS obligatorio en el preset"

case_collisions=$(find "$game_root" -maxdepth 6 -type f -print | \
    LC_ALL=C sort -f | uniq -di | wc -l | tr -d ' ')
if [ "$case_collisions" -gt 0 ]; then
    add_check resources failed "$case_collisions colisiones de ruta sin distinguir mayúsculas"
else
    add_check resources pending "Completar fuentes, GIF, tilemaps y lectura de recursos"
fi

add_check saves pending "Guardar, cargar, backup y restauración"
add_check lifecycle pending "Captura, primera tecla, fondo, bloqueo y reanudación"
add_check shutdown pending "Cierre limpio y retorno a biblioteca"
add_check controls passed "GameInputPreset obligatorio y versionado"
add_check external_services pending "Auditar red, Discord y actualizadores"

if [ -f "$repo_root/ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_input.rb" ]; then
    add_check bootstrap pending "Preload/postload presentes; falta recorrido sin errores"
else
    add_check bootstrap failed "Falta el paquete de compatibilidad del motor móvil"
fi
add_check performance pending "Medir CPU, RAM, FPS, audio y procesos residuales"

target=${output:-/dev/stdout}
PROFILE="$profile" PLATFORM="$platform" CHECKS="$checks" ruby -rjson -rtime -e '
  checks = File.readlines(ENV.fetch("CHECKS"), chomp: true).map do |line|
    category, state, summary = line.split("\t", 3)
    { category: category, state: state, summary: summary }
  end
  state = checks.any? { |item| item[:state] == "failed" } ? "blocked" : "candidate"
  report = {
    schemaVersion: 1,
    profileIdentifier: ENV.fetch("PROFILE"),
    platform: ENV.fetch("PLATFORM"),
    createdAt: Time.now.utc.iso8601,
    state: state,
    certificationClaim: false,
    checks: checks
  }
  puts JSON.pretty_generate(report)
' > "$target"

[ -z "$output" ] || echo "Informe de admisión escrito en $output"
