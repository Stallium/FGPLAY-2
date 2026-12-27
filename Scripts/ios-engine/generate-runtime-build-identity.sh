#!/bin/sh
set -eu

product=${1:?Uso: generate-runtime-build-identity.sh APP_BUNDLE}
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
[ -d "$product" ] || {
    echo "No existe el producto iOS: $product" >&2
    exit 2
}

case "${PLATFORM_NAME:-${SDK_NAME:-}}" in
    iphoneos*) sdk=iphoneos ;;
    iphonesimulator*) sdk=iphonesimulator ;;
    *)
        echo "No se puede determinar el SDK de la identidad iOS." >&2
        exit 2
        ;;
esac

manifest_dir=${RPGMR_NATIVE_MANIFEST_DIR:-"$repo_root/.build/ios-engine/Dependencies/build-$sdk-arm64/native-engine-manifests"}
manifest_lib_dir=${RPGMR_NATIVE_LIB_DIR:-"$manifest_dir/../lib"}
artifact_fingerprint_script="$repo_root/Scripts/ios-engine/native-artifact-set-fingerprint.sh"
binding_fingerprint_script="$repo_root/Scripts/ios-engine/native-binding-fingerprint.sh"
reference_manifest="$manifest_dir/mkxp31-merged.o.json"
for manifest in \
    "$manifest_dir/mkxp18-merged.o.json" \
    "$manifest_dir/mkxp19-merged.o.json" \
    "$reference_manifest"
do
    [ -f "$manifest" ] || {
        echo "Falta el manifiesto nativo: $manifest" >&2
        exit 3
    }
done

[ -x "$artifact_fingerprint_script" ] &&
[ -x "$binding_fingerprint_script" ] || {
    echo "Faltan los verificadores de identidad nativa iOS." >&2
    exit 3
}

engine_commit=$(plutil -extract engineCommit raw -o - "$reference_manifest")
binding_fingerprint=$(plutil -extract sourceFingerprint raw -o - "$reference_manifest")
binding_capabilities=$(plutil -extract capabilities json -o - "$reference_manifest")
linked_artifact_fingerprint=$(
    "$artifact_fingerprint_script" "$manifest_dir" "$manifest_lib_dir"
)
current_binding_fingerprint=$(
    RPGMR_NATIVE_PLATFORM="$sdk" \
    RPGMR_NATIVE_ARCH=arm64 \
    RPGMR_IOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}" \
        "$binding_fingerprint_script"
)
[ "$current_binding_fingerprint" = "$binding_fingerprint" ] || {
    echo "La fuente nativa actual no coincide con los objetos enlazados." >&2
    exit 3
}
for manifest in \
    "$reference_manifest" \
    "$manifest_dir/mkxp18-merged.o.json" \
    "$manifest_dir/mkxp19-merged.o.json"
do
    [ "$(plutil -extract schemaVersion raw -o - "$manifest")" -eq 2 ] &&
    [ "$(plutil -extract engineCommit raw -o - "$manifest")" = "$engine_commit" ] &&
    [ "$(plutil -extract sourceFingerprint raw -o - "$manifest")" = "$binding_fingerprint" ] &&
    [ "$(plutil -extract linkedArtifactSetFingerprint raw -o - "$manifest")" = "$linked_artifact_fingerprint" ] &&
    [ "$(plutil -extract capabilities json -o - "$manifest")" = "$binding_capabilities" ] || {
        echo "Los bindings Ruby enlazados no comparten identidad/artefactos/capacidades." >&2
        exit 3
    }
done

info_plist="$product/Info.plist"
[ -f "$info_plist" ] || {
    echo "El producto iOS no contiene Info.plist." >&2
    exit 3
}
app_version=$(plutil -extract CFBundleShortVersionString raw -o - "$info_plist")
build_number=$(plutil -extract CFBundleVersion raw -o - "$info_plist")
root_commit=$(git -C "$repo_root" rev-parse HEAD)

case "$app_version:$build_number" in
    *[!A-Za-z0-9.+:-]*)
        echo "La versión/build contiene caracteres no verificables." >&2
        exit 3
        ;;
esac
case "$root_commit:$engine_commit:$binding_fingerprint:$linked_artifact_fingerprint" in
    *[!a-f0-9:]*)
        echo "La identidad Git/bindings/artefactos contiene caracteres inesperados." >&2
        exit 3
        ;;
esac
[ "${#root_commit}" -eq 40 ] &&
[ "${#engine_commit}" -eq 40 ] &&
[ "${#binding_fingerprint}" -eq 64 ] &&
[ "${#linked_artifact_fingerprint}" -eq 64 ] || {
    echo "La identidad Git/bindings/artefactos tiene una longitud inválida." >&2
    exit 3
}

identity_scope=':(top)Sources :(top)Scripts :(top)Tests :(top)project.yml :(top)IOSResources'
status=$(
    git -C "$repo_root" status --porcelain --untracked-files=normal -- \
        $identity_scope \
        ':(exclude,glob)**/xcuserdata/**'
)
if [ -n "$status" ]; then
    root_source_state=dirty
else
    root_source_state=clean
fi
root_source_fingerprint=$(
    {
        printf '%s\n' "$root_commit"
        git -C "$repo_root" diff --binary HEAD -- \
            $identity_scope \
            ':(exclude,glob)**/xcuserdata/**'
        git -C "$repo_root" ls-files --others --exclude-standard -- \
            $identity_scope \
            ':(exclude,glob)**/xcuserdata/**' |
        LC_ALL=C sort |
        while IFS= read -r relative; do
            [ -f "$repo_root/$relative" ] || continue
            digest=$(shasum -a 256 "$repo_root/$relative" | awk '{print $1}')
            printf '%s  %s\n' "$digest" "$relative"
        done
    } | shasum -a 256 | awk '{print $1}'
)

identity="$product/RPGMRRuntimeBuildIdentity.json"
temporary="$identity.tmp"
trap 'rm -f "$temporary"' EXIT HUP INT TERM
plutil -create xml1 "$temporary"
plutil -insert schemaVersion -integer 2 "$temporary"
plutil -insert appVersion -string "$app_version" "$temporary"
plutil -insert buildNumber -string "$build_number" "$temporary"
plutil -insert rootCommit -string "$root_commit" "$temporary"
plutil -insert rootSourceFingerprint -string "$root_source_fingerprint" "$temporary"
plutil -insert rootSourceState -string "$root_source_state" "$temporary"
plutil -insert mobileEngineCommit -string "$engine_commit" "$temporary"
plutil -insert bindingSourceFingerprint -string "$binding_fingerprint" "$temporary"
plutil -insert linkedNativeArtifactSetFingerprint \
    -string "$linked_artifact_fingerprint" "$temporary"
plutil -insert nativeCapabilities -json "$binding_capabilities" "$temporary"

capability_index=$(plutil -extract nativeCapabilities raw -o - "$temporary")
for capability in \
    native_host_manifest_v1 \
    ios_text_input_session_v2 \
    ios_text_input_session_v3 \
    presentation_suspension_v1 \
    presentation_submission_gate_v2 \
    presentation_submission_gate_v3 \
    coordinated_engine_shutdown_v1 \
    embedded_surface_transaction_v1 \
    realidea_initial_framebuffer_512x384_v1 \
    audio_lifecycle_state_v2 \
    audio_quality_policy_v1 \
    ios_direct_pointer_v1 \
    runtime_time_scale_v1 \
    audio_turbo_mute_v1 \
    runtime_configuration_attestation_v1
do
    plutil -insert "nativeCapabilities.$capability_index" \
        -string "$capability" "$temporary"
    capability_index=$((capability_index + 1))
done

plutil -convert json "$temporary"
mv "$temporary" "$identity"
trap - EXIT HUP INT TERM

echo "Identidad iOS generada: app $app_version ($build_number), raíz $(printf '%.7s' "$root_commit"), motor $(printf '%.7s' "$engine_commit")."
