#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
fixture="$repo_root/Tests/Fixtures/Uranium/EliteBattle-native-snapshot.rb"
postload="$repo_root/ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_graphics_compat.rb"
ruby_executable=${RPGMR_RUBY_FIXTURE_EXECUTABLE:-$(command -v ruby)}

[ -f "$fixture" ] || {
    echo "Falta el fixture de transición de combate de Uranium: $fixture" >&2
    exit 2
}
[ -f "$postload" ] || {
    echo "Falta el postload gráfico móvil: $postload" >&2
    exit 3
}
[ -x "$ruby_executable" ] || {
    echo "No hay un Ruby ejecutable para validar la transición de Uranium." >&2
    exit 4
}

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-uranium-battle.XXXXXX")
trap 'find "$tmp_dir" -depth -delete 2>/dev/null || true' EXIT HUP INT TERM

"$ruby_executable" -w "$fixture" "$postload" > "$tmp_dir/stdout" 2> "$tmp_dir/stderr"
grep -Fqx 'uranium-battle-snapshot-fixture: PASS' "$tmp_dir/stdout" || {
    echo "La transición de combate de Uranium no recibió un Bitmap nativo." >&2
    sed -n '1,60p' "$tmp_dir/stderr" >&2
    exit 5
}

if grep -E "trainer transition|NoMethodError|undefined method.*height" "$tmp_dir/stderr" >/dev/null; then
    echo "El fixture reprodujo el fallo de pantalla negra de Uranium:" >&2
    sed -n '1,60p' "$tmp_dir/stderr" >&2
    exit 6
fi

echo "Fixture de transición de combate de Uranium verificado."
