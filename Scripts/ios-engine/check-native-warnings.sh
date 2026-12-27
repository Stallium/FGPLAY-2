#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
baseline=${RPGMR_NATIVE_WARNING_ALLOWLIST:-"$repo_root/Scripts/ios-engine/native-warning-allowlist.tsv"}
bootstrap="$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh"
log=""
report=""
platform=""

usage() {
    cat <<'EOF'
Uso: Scripts/ios-engine/check-native-warnings.sh --log archivo --platform device|simulator [--report archivo]

Valida warnings de dependencias nativas contra una allowlist fijada a los
commits vendorizados. Cualquier warning de mkxp-z-apple-mobile, flag nuevo,
mensaje sin flag nuevo o exceso sobre el baseline provoca un fallo.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --log) log=$2; shift 2 ;;
        --platform) platform=$2; shift 2 ;;
        --report) report=$2; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; usage >&2; exit 2 ;;
    esac
done

[ -f "$log" ] || { echo "Falta el log nativo: $log" >&2; exit 2; }
[ -f "$baseline" ] || { echo "Falta la allowlist nativa: $baseline" >&2; exit 2; }
case "$platform" in device|simulator) ;; *) echo "Plataforma inválida: $platform" >&2; exit 2 ;; esac
[ -n "$report" ] || report="${log%.log}-warnings-report.txt"

tab=$(printf '\t')
schema=$(awk -F '\t' '$1 == "meta" && $2 == "schema" {print $3}' "$baseline")
empo_pin=$(awk -F '\t' '$1 == "meta" && $2 == "empo_commit" {print $3}' "$baseline")
sdl_pin=$(awk -F '\t' '$1 == "meta" && $2 == "sdl_commit" {print $3}' "$baseline")
[ "$schema" = 1 ] && [ -n "$empo_pin" ] && [ -n "$sdl_pin" ] || {
    echo "Metadatos inválidos en $baseline" >&2
    exit 3
}
grep -Fq "empo_keyboard_patch_base=\"$empo_pin\"" "$bootstrap" || {
    echo "La allowlist no coincide con la base empo fijada por el bootstrap." >&2
    exit 3
}
grep -Fq "sdl_keyboard_patch_base=\"$sdl_pin\"" "$bootstrap" || {
    echo "La allowlist no coincide con la base SDL fijada por el bootstrap." >&2
    exit 3
}

work_root=${RPGMR_IOS_ENGINE_WORKDIR:-"$HOME/Library/Caches/RPGMakerRunnerIOS/EngineBuild"}
source_root="$work_root/empo-app"
if [ -d "$source_root/.git" ]; then
    [ "$(git -C "$source_root" rev-parse HEAD)" = "$empo_pin" ] || {
        echo "El checkout empo activo no coincide con la allowlist." >&2
        exit 3
    }
    sdl_source="$source_root/ios/Dependencies/sources/sdl2"
    git -C "$sdl_source" rev-parse --git-dir >/dev/null 2>&1 &&
    [ "$(git -C "$sdl_source" rev-parse HEAD)" = "$sdl_pin" ] || {
        echo "El checkout SDL activo no coincide con la allowlist." >&2
        exit 3
    }
fi

temporary_root=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-native-warnings.XXXXXX")
warning_lines="$temporary_root/warnings.txt"
normalized_warning_lines="$temporary_root/warnings-normalized.txt"
flagged_lines="$temporary_root/flagged.txt"
plain_lines="$temporary_root/plain.txt"
actual_flags="$temporary_root/flags.txt"
actual_plain="$temporary_root/plain-counts.txt"
own_lines="$temporary_root/own.txt"
repository_lines="$temporary_root/repository.txt"
cleanup() {
    rm -f "$warning_lines" "$flagged_lines" "$plain_lines" "$actual_flags" "$actual_plain" \
        "$own_lines" "$repository_lines" "$normalized_warning_lines"
    rmdir "$temporary_root" 2>/dev/null || true
}
trap cleanup EXIT HUP INT TERM

# Native dependencies compile in parallel, and clang's stderr fragments can
# occasionally be interleaved. In that case a legitimate `In file included
# from ...` context fragment can land immediately after another thread's
# `warning:` prefix. It is not a diagnostic and must not become a new plain
# warning category. All real compiler/autoconf/git warnings retain text after
# the prefix and continue through the strict allowlist below.
grep -E '(^|: )warning:' "$log" \
    | grep -Ev ': warning: In file included from .+:[0-9]+:$' \
    > "$warning_lines" || :

# This repository's mobile engine is never vendor-baselined. Compiler
# diagnostics use absolute source paths, so this also catches its nested
# checkouts and Ruby call sites attributed to binding/*.cpp.
if grep -F 'mkxp-z-apple-mobile/' "$warning_lines" > "$own_lines"; then
    echo "Warnings propios de mkxp-z-apple-mobile (no permitidos):" >&2
    cat "$own_lines" >&2
    exit 4
fi
if grep -F "$repo_root/" "$warning_lines" > "$repository_lines"; then
    echo "Warnings propios del repositorio principal (no permitidos):" >&2
    cat "$repository_lines" >&2
    exit 4
fi

# A clang diagnostic normally carries its `[-W...]` option. A source-position
# line without it is another form of parallel-stderr corruption: the actual
# message/flag has been emitted on an adjacent fragment. Keep ownership checks
# above conservative, then exclude only these incomplete vendor fragments from
# baseline accounting. Autoconf, make and git warnings do not have a column
# position and remain covered as strict plain-message categories.
grep -Ev ':[0-9]+:[0-9]+: warning: [^[]*$' "$warning_lines" \
    > "$normalized_warning_lines" || :
mv "$normalized_warning_lines" "$warning_lines"

grep '\[-W[^]]*\]' "$warning_lines" > "$flagged_lines" || :
grep -v '\[-W[^]]*\]' "$warning_lines" > "$plain_lines" || :
sed -E 's/^.*(\[-W[^]]+\]).*$/\1/' "$flagged_lines" | sort | uniq -c > "$actual_flags"
sed -E 's/^.*: warning: //' "$plain_lines" | sort | uniq -c > "$actual_plain"

status=0
while read -r count flag; do
    [ -n "${flag:-}" ] || continue
    key=${flag#\[}
    key=${key%\]}
    maximum=$(awk -F '\t' -v key="$key" '$1 == "flag" && $2 == key {print $3}' "$baseline")
    if [ -z "$maximum" ]; then
        echo "Flag nativo no permitido: $key ($count)" >&2
        status=1
    elif [ "$count" -gt "$maximum" ]; then
        echo "El flag $key excede el baseline: $count > $maximum" >&2
        status=1
    fi
done < "$actual_flags"

while IFS= read -r row; do
    [ -n "$row" ] || continue
    count=$(printf '%s\n' "$row" | awk '{print $1}')
    message=$(printf '%s\n' "$row" | sed -E 's/^ *[0-9]+ //')
    maximum=$(awk -F '\t' -v message="$message" '$1 == "plain" && $2 == message {print $3}' "$baseline")
    if [ -z "$maximum" ]; then
        echo "Warning nativo sin flag no permitido: $message ($count)" >&2
        status=1
    elif [ "$count" -gt "$maximum" ]; then
        echo "El warning '$message' excede el baseline: $count > $maximum" >&2
        status=1
    fi
done < "$actual_plain"

total=$(wc -l < "$warning_lines" | tr -d ' ')
{
    echo "Native warning allowlist schema: $schema"
    echo "Platform: $platform"
    echo "empo-app: $empo_pin"
    echo "SDL2: $sdl_pin"
    echo "Vendor warnings observed: $total"
    echo "Own mkxp-z-apple-mobile warnings observed: 0"
    echo "Flag counts:"
    cat "$actual_flags"
    echo "Unflagged warning counts:"
    cat "$actual_plain"
} > "$report"

[ "$status" -eq 0 ] || exit 5
echo "Baseline nativo vendor aceptado: $total warnings conocidos; 0 warnings propios inesperados."
echo "Reporte: $report"
