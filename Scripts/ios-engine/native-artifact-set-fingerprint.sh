#!/bin/sh
set -eu

manifest_dir=${1:?Uso: native-artifact-set-fingerprint.sh MANIFEST_DIR [LIB_DIR]}
lib_dir=${2:-"$(CDPATH= cd -- "$manifest_dir/.." && pwd)/lib"}

entries=$(mktemp "${TMPDIR:-/tmp}/rpgmr-native-artifacts.XXXXXX")
trap 'rm -f "$entries"' EXIT HUP INT TERM

declared_set_fingerprint=
declared_source_fingerprint=
for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
    manifest="$manifest_dir/$object.json"
    artifact="$lib_dir/$object"
    [ -f "$manifest" ] || {
        echo "native-artifact-set-fingerprint: falta $manifest" >&2
        exit 1
    }
    [ -f "$artifact" ] || {
        echo "native-artifact-set-fingerprint: falta $artifact" >&2
        exit 1
    }

    schema=$(plutil -extract schemaVersion raw -o - "$manifest")
    artifact_name=$(plutil -extract artifactName raw -o - "$manifest")
    expected_sha=$(plutil -extract sha256 raw -o - "$manifest")
    source_fingerprint=$(
        plutil -extract sourceFingerprint raw -o - "$manifest"
    )
    manifest_set_fingerprint=$(
        plutil -extract linkedArtifactSetFingerprint raw -o - "$manifest"
    )

    [ "$schema" -eq 2 ] || {
        echo "native-artifact-set-fingerprint: esquema no compatible en $manifest" >&2
        exit 1
    }
    [ "$artifact_name" = "$object" ] || {
        echo "native-artifact-set-fingerprint: artifactName no coincide en $manifest" >&2
        exit 1
    }
    case "$expected_sha" in
        *[!a-f0-9]*|'')
            echo "native-artifact-set-fingerprint: SHA-256 inválido en $manifest" >&2
            exit 1
            ;;
    esac
    [ "${#expected_sha}" -eq 64 ] || {
        echo "native-artifact-set-fingerprint: SHA-256 truncado en $manifest" >&2
        exit 1
    }
    case "$source_fingerprint" in
        *[!a-f0-9]*|'')
            echo "native-artifact-set-fingerprint: sourceFingerprint inválida en $manifest" >&2
            exit 1
            ;;
    esac
    [ "${#source_fingerprint}" -eq 64 ] || {
        echo "native-artifact-set-fingerprint: sourceFingerprint truncada en $manifest" >&2
        exit 1
    }
    actual_sha=$(shasum -a 256 "$artifact" | awk '{print $1}')
    [ "$actual_sha" = "$expected_sha" ] || {
        echo "native-artifact-set-fingerprint: $object no coincide con su manifiesto" >&2
        exit 1
    }

    if [ -z "$declared_set_fingerprint" ]; then
        declared_set_fingerprint=$manifest_set_fingerprint
        declared_source_fingerprint=$source_fingerprint
        printf '%s  %s\n' \
            "$source_fingerprint" sourceFingerprint >> "$entries"
    elif [ "$manifest_set_fingerprint" != "$declared_set_fingerprint" ]; then
        echo "native-artifact-set-fingerprint: los manifiestos no comparten conjunto" >&2
        exit 1
    elif [ "$source_fingerprint" != "$declared_source_fingerprint" ]; then
        echo "native-artifact-set-fingerprint: los manifiestos no comparten fuentes" >&2
        exit 1
    fi
    printf '%s  %s\n' "$expected_sha" "$object" >> "$entries"
done

computed_set_fingerprint=$(shasum -a 256 "$entries" | awk '{print $1}')
[ "$computed_set_fingerprint" = "$declared_set_fingerprint" ] || {
    echo "native-artifact-set-fingerprint: la huella del conjunto no coincide" >&2
    exit 1
}

printf '%s\n' "$computed_set_fingerprint"
