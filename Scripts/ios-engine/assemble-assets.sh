#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
engine_root="$repo_root/ThirdParty/mkxp-z-apple-mobile"
mkxp_license="$engine_root/assets/LICENSE.mkxp-z-with-https.txt"
default_output_parent=$(CDPATH= cd -- "$repo_root/IOSResources" && pwd -P)
default_output_root="$default_output_parent/Assets.bundle"
output_root=${1:-"$default_output_root"}
dependency_root="$repo_root/.build/ios-engine"
soundfont="$dependency_root/Assets/GeneralUser-GS.sf2"
soundfont_license="$dependency_root/Licenses/GeneralUser-GS-LICENSE.txt"
fluidsynth_license="$dependency_root/Licenses/FluidSynth-LGPL-2.1.txt"
liberation_license="$repo_root/Licenses/Liberation-OFL-1.1.txt"
wqymicrohei_license="$repo_root/Licenses/WenQuanYi-Apache-2.0.txt"
sdl_controller_license="$repo_root/Licenses/SDL-GameControllerDB-zlib.txt"
fgplay_license="$repo_root/Licenses/FGplay-GPL-3.0.txt"
libarchive_license="$repo_root/Licenses/libarchive-BSD.txt"
xz_license="$repo_root/Licenses/XZ-Utils-0BSD.txt"
engine_libraries_license="$repo_root/Licenses/Engine-Libraries.txt"

case "$output_root" in
    /*) ;;
    *)
        echo "El destino de Assets.bundle debe ser una ruta absoluta: $output_root" >&2
        exit 1
        ;;
esac

[ "${output_root##*/}" = "Assets.bundle" ] || {
    echo "Destino rechazado: el último componente debe ser Assets.bundle: $output_root" >&2
    exit 1
}

output_parent_input=${output_root%/*}
[ -d "$output_parent_input" ] || {
    echo "No existe el directorio padre del destino: $output_parent_input" >&2
    exit 1
}
output_parent=$(CDPATH= cd -- "$output_parent_input" && pwd -P)
output_root="$output_parent/Assets.bundle"

if [ "$output_root" != "$default_output_root" ]; then
    allowed_root_input=${RPGMR_ASSET_OUTPUT_ALLOWED_ROOT:-}
    [ -n "$allowed_root_input" ] || {
        echo "Destino externo rechazado: define RPGMR_ASSET_OUTPUT_ALLOWED_ROOT con su directorio padre autorizado." >&2
        exit 1
    }
    case "$allowed_root_input" in
        /*) ;;
        *)
            echo "RPGMR_ASSET_OUTPUT_ALLOWED_ROOT debe ser una ruta absoluta: $allowed_root_input" >&2
            exit 1
            ;;
    esac
    [ -d "$allowed_root_input" ] || {
        echo "No existe la raíz autorizada para Assets.bundle: $allowed_root_input" >&2
        exit 1
    }
    allowed_root=$(CDPATH= cd -- "$allowed_root_input" && pwd -P)
    case "$allowed_root" in
        /|"$repo_root"|"$repo_root"/*)
            echo "La raíz autorizada externa no puede ser / ni estar dentro del repositorio: $allowed_root" >&2
            exit 1
            ;;
    esac
    [ "$output_parent" = "$allowed_root" ] || {
        echo "Destino externo fuera de la raíz autorizada: $output_parent (autorizada: $allowed_root)" >&2
        exit 1
    }
fi
[ ! -L "$output_root" ] || {
    echo "Destino de Assets.bundle rechazado porque es un enlace simbólico: $output_root" >&2
    exit 1
}
[ ! -e "$output_root" ] || [ -d "$output_root" ] || {
    echo "Destino de Assets.bundle rechazado porque no es un directorio: $output_root" >&2
    exit 1
}

for required_file in \
    "$engine_root/assets/liberation.ttf" \
    "$engine_root/assets/wqymicrohei.ttf" \
    "$engine_root/assets/gamecontrollerdb.txt" \
    "$engine_root/assets/icon.png" \
    "$mkxp_license" \
    "$soundfont" \
    "$soundfont_license" \
    "$fluidsynth_license" \
    "$liberation_license" \
    "$wqymicrohei_license" \
    "$sdl_controller_license" \
    "$libarchive_license" \
    "$xz_license" \
    "$engine_libraries_license"; do
    [ -f "$required_file" ] || {
        echo "Falta un recurso requerido para la distribución: $required_file" >&2
        echo "Restaura el archivo del repositorio o ejecuta Scripts/ios-engine/bootstrap-native-deps.sh si pertenece a las dependencias generadas." >&2
        exit 1
    }
done

asset_digest=$(
    {
        find "$engine_root/shader" -maxdepth 1 -type f \
            \( -name '*.frag' -o -name '*.vert' -o -name '*.h' \) -print
        find "$engine_root/scripts/preload" -maxdepth 1 -type f -name '*.rb' -print
        find "$engine_root/scripts/postload" -maxdepth 1 -type f -name '*.rb' -print
        printf '%s\n' \
            "$engine_root/assets/liberation.ttf" \
            "$engine_root/assets/wqymicrohei.ttf" \
            "$engine_root/assets/gamecontrollerdb.txt" \
            "$engine_root/assets/icon.png" \
            "$mkxp_license" \
            "$soundfont" \
            "$soundfont_license" \
            "$fluidsynth_license" \
            "$liberation_license" \
            "$wqymicrohei_license" \
            "$sdl_controller_license" \
            "$fgplay_license" \
            "$libarchive_license" \
            "$xz_license" \
            "$engine_libraries_license" \
            "$repo_root/THIRD_PARTY_NOTICES.md"
    } | LC_ALL=C sort | while IFS= read -r source_file; do
        shasum -a 256 "$source_file"
    done | shasum -a 256 | awk '{print $1}'
)
digest_file="$output_root/.rpgmr-assets-digest"

directory_file_names_match() {
    destination_dir=$1
    expected_names=$2
    [ -d "$destination_dir" ] || return 1
    actual_names=$(find "$destination_dir" -mindepth 1 -maxdepth 1 -type f \
        -exec basename {} \; | LC_ALL=C sort)
    [ "$actual_names" = "$expected_names" ]
}

flat_directory_matches() {
    source_dir=$1
    destination_dir=$2
    asset_kind=$3
    [ -d "$source_dir" ] && [ -d "$destination_dir" ] || return 1

    case "$asset_kind" in
        shaders)
            source_names=$(find "$source_dir" -maxdepth 1 -type f \
                \( -name '*.frag' -o -name '*.vert' -o -name '*.h' \) \
                -exec basename {} \; | LC_ALL=C sort)
            ;;
        ruby)
            source_names=$(find "$source_dir" -maxdepth 1 -type f -name '*.rb' \
                -exec basename {} \; | LC_ALL=C sort)
            ;;
        *) return 1 ;;
    esac
    [ -n "$source_names" ] || return 1
    directory_file_names_match "$destination_dir" "$source_names" || return 1

    printf '%s\n' "$source_names" | while IFS= read -r filename; do
        [ -n "$filename" ] || exit 1
        cmp -s "$source_dir/$filename" "$destination_dir/$filename" || exit 1
    done
}

fixed_asset_matches() {
    source_file=$1
    relative_destination=$2
    [ -f "$output_root/$relative_destination" ] &&
        cmp -s "$source_file" "$output_root/$relative_destination"
}

assembled_assets_match_sources() {
    [ -z "$(find "$output_root" -type l -print -quit)" ] || return 1

    expected_root_dirs=$(printf '%s\n' Fonts Licenses Postload Preload Shaders SoundFonts | LC_ALL=C sort)
    actual_root_dirs=$(find "$output_root" -mindepth 1 -maxdepth 1 -type d \
        -exec basename {} \; | LC_ALL=C sort)
    [ "$actual_root_dirs" = "$expected_root_dirs" ] || return 1

    expected_root_files=$(printf '%s\n' .rpgmr-assets-digest gamecontrollerdb.txt icon.png | LC_ALL=C sort)
    directory_file_names_match "$output_root" "$expected_root_files" || return 1
    directory_file_names_match "$output_root/Fonts" \
        "$(printf '%s\n' liberation.ttf wqymicrohei.ttf | LC_ALL=C sort)" || return 1
    directory_file_names_match "$output_root/SoundFonts" "GeneralUser-GS.sf2" || return 1
    directory_file_names_match "$output_root/Licenses" \
        "$(printf '%s\n' \
            Engine-Libraries.txt \
            FGplay-GPL-3.0.txt \
            FluidSynth-LGPL-2.1.txt \
            GeneralUser-GS-LICENSE.txt \
            Liberation-OFL-1.1.txt \
            SDL-GameControllerDB-zlib.txt \
            THIRD_PARTY_NOTICES.md \
            WenQuanYi-Apache-2.0.txt \
            XZ-Utils-0BSD.txt \
            libarchive-BSD.txt \
            mkxp-z-GPL-3.0.txt | LC_ALL=C sort)" || return 1

    flat_directory_matches "$engine_root/shader" "$output_root/Shaders" shaders || return 1
    flat_directory_matches "$engine_root/scripts/preload" "$output_root/Preload" ruby || return 1
    flat_directory_matches "$engine_root/scripts/postload" "$output_root/Postload" ruby || return 1

    fixed_asset_matches "$engine_root/assets/liberation.ttf" "Fonts/liberation.ttf" &&
        fixed_asset_matches "$engine_root/assets/wqymicrohei.ttf" "Fonts/wqymicrohei.ttf" &&
        fixed_asset_matches "$engine_root/assets/gamecontrollerdb.txt" "gamecontrollerdb.txt" &&
        fixed_asset_matches "$engine_root/assets/icon.png" "icon.png" &&
        fixed_asset_matches "$mkxp_license" "Licenses/mkxp-z-GPL-3.0.txt" &&
        fixed_asset_matches "$soundfont" "SoundFonts/GeneralUser-GS.sf2" &&
        fixed_asset_matches "$soundfont_license" "Licenses/GeneralUser-GS-LICENSE.txt" &&
        fixed_asset_matches "$fluidsynth_license" "Licenses/FluidSynth-LGPL-2.1.txt" &&
        fixed_asset_matches "$liberation_license" "Licenses/Liberation-OFL-1.1.txt" &&
        fixed_asset_matches "$wqymicrohei_license" "Licenses/WenQuanYi-Apache-2.0.txt" &&
        fixed_asset_matches "$sdl_controller_license" "Licenses/SDL-GameControllerDB-zlib.txt" &&
        fixed_asset_matches "$fgplay_license" "Licenses/FGplay-GPL-3.0.txt" &&
        fixed_asset_matches "$libarchive_license" "Licenses/libarchive-BSD.txt" &&
        fixed_asset_matches "$xz_license" "Licenses/XZ-Utils-0BSD.txt" &&
        fixed_asset_matches "$engine_libraries_license" "Licenses/Engine-Libraries.txt" &&
        fixed_asset_matches "$repo_root/THIRD_PARTY_NOTICES.md" "Licenses/THIRD_PARTY_NOTICES.md"
}

if [ -f "$digest_file" ] &&
    [ "$(cat "$digest_file")" = "$asset_digest" ] &&
    assembled_assets_match_sources; then
    echo "Assets.bundle sin cambios; se conserva el ensamblado existente."
    exit 0
fi

staging=$(mktemp -d "$output_parent/.Assets.bundle.staging.XXXXXX")
trap 'rm -rf "$staging"' EXIT HUP INT TERM
mkdir -p \
    "$staging/Shaders" \
    "$staging/Fonts" \
    "$staging/Preload" \
    "$staging/Postload" \
    "$staging/Licenses" \
    "$staging/SoundFonts"

find "$engine_root/shader" -maxdepth 1 -type f \
    \( -name '*.frag' -o -name '*.vert' -o -name '*.h' \) \
    -exec cp {} "$staging/Shaders/" \;
cp "$engine_root/assets/liberation.ttf" "$staging/Fonts/"
cp "$engine_root/assets/wqymicrohei.ttf" "$staging/Fonts/"
cp "$engine_root/assets/gamecontrollerdb.txt" "$staging/"
cp "$engine_root/assets/icon.png" "$staging/"
cp "$mkxp_license" "$staging/Licenses/mkxp-z-GPL-3.0.txt"
cp "$soundfont" "$staging/SoundFonts/GeneralUser-GS.sf2"
cp "$soundfont_license" "$staging/Licenses/GeneralUser-GS-LICENSE.txt"
cp "$fluidsynth_license" "$staging/Licenses/FluidSynth-LGPL-2.1.txt"
cp "$liberation_license" "$staging/Licenses/Liberation-OFL-1.1.txt"
cp "$wqymicrohei_license" "$staging/Licenses/WenQuanYi-Apache-2.0.txt"
cp "$sdl_controller_license" "$staging/Licenses/SDL-GameControllerDB-zlib.txt"
cp "$fgplay_license" "$staging/Licenses/FGplay-GPL-3.0.txt"
cp "$libarchive_license" "$staging/Licenses/libarchive-BSD.txt"
cp "$xz_license" "$staging/Licenses/XZ-Utils-0BSD.txt"
cp "$engine_libraries_license" "$staging/Licenses/Engine-Libraries.txt"
cp "$repo_root/THIRD_PARTY_NOTICES.md" "$staging/Licenses/THIRD_PARTY_NOTICES.md"
find "$engine_root/scripts/preload" -maxdepth 1 -type f -name '*.rb' \
    -exec cp {} "$staging/Preload/" \;
find "$engine_root/scripts/postload" -maxdepth 1 -type f -name '*.rb' \
    -exec cp {} "$staging/Postload/" \;
printf '%s\n' "$asset_digest" > "$staging/.rpgmr-assets-digest"

[ ! -L "$output_root" ] || {
    echo "El destino cambió a un enlace simbólico durante el ensamblado: $output_root" >&2
    exit 1
}
[ ! -e "$output_root" ] || [ -d "$output_root" ] || {
    echo "El destino cambió a un tipo inseguro durante el ensamblado: $output_root" >&2
    exit 1
}
rm -rf "$output_root"
mv "$staging" "$output_root"
trap - EXIT HUP INT TERM

echo "Assets.bundle ensamblado en $output_root"
