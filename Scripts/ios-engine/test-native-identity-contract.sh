#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fingerprint_script="$script_dir/native-binding-fingerprint.sh"
artifact_script="$script_dir/native-artifact-set-fingerprint.sh"
workspace=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-native-identity-test.XXXXXX")
trap 'rm -rf "$workspace"' EXIT HUP INT TERM

engine="$workspace/engine"
dependencies="$workspace/dependencies"
wrapper="$dependencies/multiruby/wrapper.cpp"
recipe="$dependencies/common.make"
mkdir -p \
    "$engine/binding" \
    "$engine/src/audio" \
    "$engine/src/display" \
    "$engine/src/input" \
    "$engine/shader" \
    "$dependencies/multiruby"

printf '%s\n' 'binding' > "$engine/binding/binding.cpp"
printf '%s\n' 'bridge' > "$engine/src/app_bridge.cpp"
printf '%s\n' 'graphics' > "$engine/src/display/graphics.cpp"
printf '%s\n' 'audio' > "$engine/src/audio/audiostream.cpp"
printf '%s\n' 'events' > "$engine/src/eventthread.cpp"
printf '%s\n' 'input' > "$engine/src/input/input.cpp"
printf '%s\n' 'shader' > "$engine/shader/base.frag"
index=1
while [ "$index" -le 14 ]; do
    printf 'header-%s\n' "$index" > "$engine/src/header-$index.h"
    index=$((index + 1))
done
printf '%s\n' 'wrapper' > "$wrapper"
printf '%s\n' 'CXXFLAGS=-O3 -std=c++14' > "$recipe"
printf '%s\n' 'SDK := iphonesimulator' > "$dependencies/iphonesimulator.make"

source_fingerprint() {
    RPGMR_MOBILE_ENGINE_ROOT="$engine" \
    RPGMR_MULTIRUBY_WRAPPER="$wrapper" \
    RPGMR_NATIVE_PLATFORM=iphonesimulator \
    RPGMR_NATIVE_ARCH=arm64 \
    RPGMR_NATIVE_BUILD_RECIPE="$recipe" \
    RPGMR_IOS_DEPLOYMENT_TARGET=18.0 \
        "$fingerprint_script"
}

baseline=$(source_fingerprint)
for relative in \
    src/app_bridge.cpp \
    src/display/graphics.cpp \
    src/audio/audiostream.cpp \
    src/eventthread.cpp \
    src/input/input.cpp \
    src/header-1.h
do
    backup="$workspace/source.backup"
    cp "$engine/$relative" "$backup"
    printf '%s\n' 'dirty-change' >> "$engine/$relative"
    changed=$(source_fingerprint)
    [ "$changed" != "$baseline" ] || {
        echo "La huella no cambió al modificar $relative" >&2
        exit 1
    }
    mv "$backup" "$engine/$relative"
    [ "$(source_fingerprint)" = "$baseline" ] || {
        echo "La huella no volvió al valor original para $relative" >&2
        exit 1
    }
done

cp "$recipe" "$workspace/recipe.backup"
printf '%s\n' 'LDFLAGS=-dead_strip' >> "$recipe"
[ "$(source_fingerprint)" != "$baseline" ] || {
    echo "La huella no cambió al modificar los flags de build." >&2
    exit 1
}
mv "$workspace/recipe.backup" "$recipe"

manifest_dir="$workspace/manifests"
lib_dir="$workspace/lib"
mkdir -p "$manifest_dir" "$lib_dir"
entries="$workspace/artifact-entries"
: > "$entries"
printf '%s  %s\n' "$baseline" sourceFingerprint >> "$entries"
for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
    printf 'artifact-%s\n' "$object" > "$lib_dir/$object"
    digest=$(shasum -a 256 "$lib_dir/$object" | awk '{print $1}')
    printf '%s  %s\n' "$digest" "$object" >> "$entries"
done
artifact_set=$(shasum -a 256 "$entries" | awk '{print $1}')

for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
    digest=$(shasum -a 256 "$lib_dir/$object" | awk '{print $1}')
    printf '%s\n' \
        '{' \
        '  "schemaVersion": 2,' \
        "  \"artifactName\": \"$object\"," \
        "  \"sha256\": \"$digest\"," \
        "  \"sourceFingerprint\": \"$baseline\"," \
        "  \"linkedArtifactSetFingerprint\": \"$artifact_set\"" \
        '}' > "$manifest_dir/$object.json"
done

[ "$("$artifact_script" "$manifest_dir" "$lib_dir")" = "$artifact_set" ] || {
    echo "La huella del conjunto de artefactos no es determinista." >&2
    exit 1
}
printf '%s\n' 'tampered' >> "$lib_dir/mkxp19-merged.o"
if "$artifact_script" "$manifest_dir" "$lib_dir" >/dev/null 2>&1; then
    echo "Se aceptó un objeto cuyo SHA-256 no coincide con el manifiesto." >&2
    exit 1
fi

echo "Contrato de identidad nativa iOS verificado."
