#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
checker="$repo_root/Scripts/ios-engine/check-native-warnings.sh"
temporary_root=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-warning-allowlist-test.XXXXXX")
cleanup() {
    rm -f "$temporary_root"/*.log "$temporary_root"/*.txt
    rmdir "$temporary_root" 2>/dev/null || true
}
trap cleanup EXIT HUP INT TERM

allowed="$temporary_root/allowed.log"
cat > "$allowed" <<'EOF'
vendor.c:1:1: warning: 'register' storage class specifier is deprecated and incompatible with C++17 [-Wdeprecated-register]
configure.ac:7: warning: The macro 'AC_TRY_COMPILE' is obsolete.
vendor.c:2:1: warning: In file included from /tmp/vendor-header.h:42:
vendor.c:3:2: warning: ct
EOF
"$checker" --log "$allowed" --platform device --report "$temporary_root/allowed-report.txt" >/dev/null
grep -Fq 'Own mkxp-z-apple-mobile warnings observed: 0' "$temporary_root/allowed-report.txt"
grep -Fq 'Vendor warnings observed: 2' "$temporary_root/allowed-report.txt"

own="$temporary_root/own.log"
cat > "$own" <<'EOF'
/tmp/mkxp-z-apple-mobile/src/new-code.cpp:1:1: warning: unused variable 'newWarning' [-Wunused-variable]
EOF
if "$checker" --log "$own" --platform device --report "$temporary_root/own-report.txt" >/dev/null 2>&1; then
    echo "La auditoría aceptó un warning propio del motor." >&2
    exit 1
fi

unknown_flag="$temporary_root/unknown-flag.log"
cat > "$unknown_flag" <<'EOF'
vendor.c:1:1: warning: deliberately unknown diagnostic [-Wrpgmr-unknown]
EOF
if "$checker" --log "$unknown_flag" --platform device --report "$temporary_root/unknown-flag-report.txt" >/dev/null 2>&1; then
    echo "La auditoría aceptó un flag vendor no versionado." >&2
    exit 1
fi

unknown_plain="$temporary_root/unknown-plain.log"
cat > "$unknown_plain" <<'EOF'
configure.ac:7: warning: deliberately unknown Autoconf diagnostic
EOF
if "$checker" --log "$unknown_plain" --platform device --report "$temporary_root/unknown-plain-report.txt" >/dev/null 2>&1; then
    echo "La auditoría aceptó un warning sin flag no versionado." >&2
    exit 1
fi

overflow="$temporary_root/overflow.log"
i=0
while [ "$i" -lt 85 ]; do
    echo "vendor.c:1:1: warning: register vendor diagnostic [-Wdeprecated-register]" >> "$overflow"
    i=$((i + 1))
done
if "$checker" --log "$overflow" --platform device --report "$temporary_root/overflow-report.txt" >/dev/null 2>&1; then
    echo "La auditoría aceptó más warnings que el máximo versionado." >&2
    exit 1
fi

echo "Allowlist nativa: casos positivo, propio, flag nuevo, mensaje nuevo y exceso OK"
