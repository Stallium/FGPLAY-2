#!/bin/sh
set -eu

product=${1:?Uso: verify-linked-native-engine.sh APP_BUNDLE}
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
[ -d "$product" ] || {
    echo "No existe el producto iOS: $product" >&2
    exit 2
}

case "${PLATFORM_NAME:-${SDK_NAME:-}}" in
    iphoneos*) sdk=iphoneos ;;
    iphonesimulator*) sdk=iphonesimulator ;;
    *)
        echo "No se puede determinar el SDK del producto enlazado." >&2
        exit 2
        ;;
esac

manifest_dir=${RPGMR_NATIVE_MANIFEST_DIR:-"$repo_root/.build/ios-engine/Dependencies/build-$sdk-arm64/native-engine-manifests"}
manifest_lib_dir=${RPGMR_NATIVE_LIB_DIR:-"$manifest_dir/../lib"}
artifact_fingerprint_script="$repo_root/Scripts/ios-engine/native-artifact-set-fingerprint.sh"
binding_fingerprint_script="$repo_root/Scripts/ios-engine/native-binding-fingerprint.sh"
reference_manifest="$manifest_dir/mkxp31-merged.o.json"
[ -x "$artifact_fingerprint_script" ] &&
[ -x "$binding_fingerprint_script" ] &&
[ -f "$reference_manifest" ] || {
    echo "Faltan manifiestos o verificadores de identidad nativa iOS." >&2
    exit 3
}
linked_artifact_fingerprint=$(
    "$artifact_fingerprint_script" "$manifest_dir" "$manifest_lib_dir"
)
manifest_source_fingerprint=$(
    plutil -extract sourceFingerprint raw -o - "$reference_manifest"
)
for manifest in \
    "$manifest_dir/mkxp18-merged.o.json" \
    "$manifest_dir/mkxp19-merged.o.json" \
    "$reference_manifest"
do
    [ "$(plutil -extract sourceFingerprint raw -o - "$manifest")" = "$manifest_source_fingerprint" ] &&
    [ "$(plutil -extract linkedArtifactSetFingerprint raw -o - "$manifest")" = "$linked_artifact_fingerprint" ] || {
        echo "Los manifiestos enlazados no comparten fuentes y objetos exactos." >&2
        exit 3
    }
done
current_source_fingerprint=$(
    RPGMR_NATIVE_PLATFORM="$sdk" \
    RPGMR_NATIVE_ARCH=arm64 \
    RPGMR_IOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}" \
        "$binding_fingerprint_script"
)
[ "$current_source_fingerprint" = "$manifest_source_fingerprint" ] || {
    echo "El código nativo actual no coincide con los objetos enlazados." >&2
    exit 3
}

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-linked-engine.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM
mach_list="$tmp_dir/mach-files"

find "$product" -type f -print | while IFS= read -r candidate; do
    if file "$candidate" | grep -q 'Mach-O'; then
        printf '%s\n' "$candidate"
    fi
done > "$mach_list"

[ -s "$mach_list" ] || {
    echo "El producto no contiene binarios Mach-O verificables." >&2
    exit 3
}

contains_marker() {
    marker=$1
    while IFS= read -r binary; do
        if strings "$binary" | grep -Fq "$marker"; then
            return 0
        fi
    done < "$mach_list"
    return 1
}

contains_symbol() {
    symbol=$1
    while IFS= read -r binary; do
        if xcrun nm -gU "$binary" 2>/dev/null |
            grep -Eq "[[:space:]]T[[:space:]]_$symbol$"
        then
            return 0
        fi
    done < "$mach_list"
    return 1
}

for marker in \
    native_build_manifest_v1 \
    native_text_input_bridge_v2 \
    realidea_audio_utilities_byte_index_v1 \
    realidea_audio_utilities_byte_read_v2 \
    realidea_graphics_directory_probe_v2 \
    realidea_modular_menu_proc_return_v1 \
    realidea_legacy_proc_return_dispatch_v1 \
    realidea_optional_attribute_rescue_v1 \
    realidea_file_mixin_byte_readers_v1 \
    realidea_initial_framebuffer_512x384_v1 \
    uranium_string_input_block_constructor_v1 \
    uranium_user_data_save_root_v1 \
    uranium_native_snapshot_v1 \
    save_directory_constructor_remap_v1 \
    pokemon_opalo_native_tilemap_scroll_v1 \
    native_host_manifest_v1 \
    ios_text_input_session_v2 \
    ios_text_input_session_v3 \
    presentation_submission_gate_v2 \
    presentation_submission_gate_v3 \
    coordinated_engine_shutdown_v1 \
    embedded_surface_transaction_v1 \
    audio_lifecycle_state_v2 \
    ios_direct_pointer_v1 \
    ios_direct_pointer_semantic_v2 \
    runtime_time_scale_v1 \
    audio_turbo_mute_v1 \
    runtime_configuration_attestation_v1 \
    generic_xp_recipe_v1
do
    contains_marker "$marker" || {
        echo "El producto enlazado no contiene la capacidad $marker." >&2
        exit 4
    }
done

for symbol in \
    mkxp_get_script_binding_18 \
    mkxp_get_script_binding_19 \
    mkxp_get_script_binding_31 \
    mkxp_setDebugLogPath \
    mkxp_debugLogEnabled \
    mkxp_getRuntimeConfigurationAttestation \
    mkxp_getFrameTimingSnapshot \
    mkxp_setFrameDiagnosticsEnabled \
    mkxp_setRuntimeDiagnosticContext \
    mkxp_setRuntimeEnvironment \
    mkxp_updateDisplayTiming \
    mkxp_getObservedDisplayRate \
    mkxp_recordRuntimeActivity \
    mkxp_recordRuntimeGCActivity \
    mkxp_takeRuntimeActivityWithCPU \
    mkxp_requestKeyboardVisibility \
    mkxp_setKeyboardPresented \
    mkxp_isKeyboardPresented \
    mkxp_requestPausedFrameCapture \
    mkxp_cancelPausedFrameCapture \
    mkxp_getSnapshotSize \
    mkxp_copySnapshotRGBA \
    mkxp_setNetworkConsentCallback \
    mkxp_answerNetworkConsent \
    mkxp_getSecondsSinceLastFrame \
    mkxp_isWaitingForNetwork \
    mkxp_cancelNetworkWaits
do
    contains_symbol "$symbol" || {
        echo "El producto no exporta el símbolo requerido $symbol." >&2
        exit 4
    }
done

engine_revision=$(git -C "$repo_root/ThirdParty/mkxp-z-apple-mobile" rev-parse HEAD)
contains_marker "$engine_revision" || {
    echo "El producto enlazado no contiene la revisión móvil $engine_revision." >&2
    exit 4
}

identity="$product/RPGMRRuntimeBuildIdentity.json"
[ -f "$identity" ] || {
    echo "El producto no contiene RPGMRRuntimeBuildIdentity.json." >&2
    exit 5
}
plutil -p "$identity" >/dev/null || {
    echo "La identidad de instalación no es JSON/plist válido." >&2
    exit 5
}

root_revision=$(git -C "$repo_root" rev-parse HEAD)
identity_root=$(plutil -extract rootCommit raw -o - "$identity")
identity_schema=$(plutil -extract schemaVersion raw -o - "$identity")
identity_root_source_fingerprint=$(plutil -extract rootSourceFingerprint raw -o - "$identity")
identity_root_source_state=$(plutil -extract rootSourceState raw -o - "$identity")
identity_engine=$(plutil -extract mobileEngineCommit raw -o - "$identity")
identity_fingerprint=$(plutil -extract bindingSourceFingerprint raw -o - "$identity")
identity_artifact_fingerprint=$(
    plutil -extract linkedNativeArtifactSetFingerprint raw -o - "$identity"
)
identity_app_version=$(plutil -extract appVersion raw -o - "$identity")
identity_build_number=$(plutil -extract buildNumber raw -o - "$identity")
product_app_version=$(plutil -extract CFBundleShortVersionString raw -o - "$product/Info.plist")
product_build_number=$(plutil -extract CFBundleVersion raw -o - "$product/Info.plist")

[ "$identity_schema" -eq 2 ] || {
    echo "La identidad usa un esquema anterior sin objetos enlazados exactos." >&2
    exit 5
}
[ "$identity_root" = "$root_revision" ] || {
    echo "La identidad no pertenece al commit raíz $root_revision." >&2
    exit 5
}
[ "$identity_engine" = "$engine_revision" ] || {
    echo "La identidad no pertenece al motor móvil $engine_revision." >&2
    exit 5
}
[ "$identity_artifact_fingerprint" = "$linked_artifact_fingerprint" ] || {
    echo "La identidad no corresponde al conjunto exacto de objetos enlazados." >&2
    exit 5
}
[ "${#identity_root_source_fingerprint}" -eq 64 ] || {
    echo "La identidad no contiene una huella válida del código raíz." >&2
    exit 5
}
case "$identity_root_source_state" in
    clean|dirty) ;;
    *)
        echo "La identidad no declara si el árbol raíz estaba limpio." >&2
        exit 5
        ;;
esac
contains_marker "$identity_fingerprint" || {
    echo "El producto no contiene la huella de bindings declarada." >&2
    exit 5
}
[ "$identity_fingerprint" = "$manifest_source_fingerprint" ] || {
    echo "La identidad declara una fuente distinta a los objetos enlazados." >&2
    exit 5
}
[ "$identity_app_version" = "$product_app_version" ] &&
[ "$identity_build_number" = "$product_build_number" ] || {
    echo "La versión/build de la identidad no coincide con Info.plist." >&2
    exit 5
}

capability_count=$(plutil -extract nativeCapabilities raw -o - "$identity")
[ "$capability_count" -ge 23 ] || {
    echo "La identidad no declara todas las capacidades nativas." >&2
    exit 5
}
for marker in \
    native_build_manifest_v1 \
    native_text_input_bridge_v2 \
    realidea_audio_utilities_byte_index_v1 \
    realidea_audio_utilities_byte_read_v2 \
    realidea_graphics_directory_probe_v2 \
    realidea_modular_menu_proc_return_v1 \
    realidea_legacy_proc_return_dispatch_v1 \
    realidea_optional_attribute_rescue_v1 \
    realidea_file_mixin_byte_readers_v1 \
    realidea_initial_framebuffer_512x384_v1 \
    uranium_string_input_block_constructor_v1 \
    uranium_user_data_save_root_v1 \
    uranium_native_snapshot_v1 \
    save_directory_constructor_remap_v1 \
    pokemon_opalo_native_tilemap_scroll_v1 \
    native_host_manifest_v1 \
    ios_text_input_session_v2 \
    ios_text_input_session_v3 \
    presentation_suspension_v1 \
    presentation_submission_gate_v2 \
    presentation_submission_gate_v3 \
    coordinated_engine_shutdown_v1 \
    embedded_surface_transaction_v1 \
    audio_lifecycle_state_v2 \
    audio_quality_policy_v1 \
    ios_direct_pointer_v1 \
    ios_direct_pointer_semantic_v2 \
    runtime_time_scale_v1 \
    audio_turbo_mute_v1 \
    runtime_configuration_attestation_v1 \
    generic_xp_recipe_v1
do
    plutil -p "$identity" | grep -Fq "\"$marker\"" || {
        echo "La identidad no declara la capacidad $marker." >&2
        exit 5
    }
done

echo "Producto iOS enlazado con manifiesto/capacidades nativas verificadas."
