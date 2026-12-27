#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
fixture="$repo_root/Tests/Fixtures/Uranium/FileTests-v17-string-input.rb"
ruby_executable=${RPGMR_RUBY_FIXTURE_EXECUTABLE:-$(command -v ruby)}

[ -f "$fixture" ] || {
    echo "Falta el fixture real de FileTests v17: $fixture" >&2
    exit 2
}
[ -x "$ruby_executable" ] || {
    echo "No hay un Ruby ejecutable para validar FileTests v17." >&2
    exit 3
}

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-uranium-input.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

"$ruby_executable" -w "$fixture" > "$tmp_dir/stdout" 2> "$tmp_dir/stderr"
grep -Fqx 'uranium-string-input-fixture: PASS' "$tmp_dir/stdout" || {
    echo "El fixture de FileTests v17 no conservó sus contratos." >&2
    exit 4
}
[ ! -s "$tmp_dir/stderr" ] || {
    echo "El fixture de FileTests v17 produjo avisos síncronos:" >&2
    sed -n '1,40p' "$tmp_dir/stderr" >&2
    exit 5
}

echo "Fixture FileTests v17 verificado sin avisos."
