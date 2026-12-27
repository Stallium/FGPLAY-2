#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
artifact_root=${RPGMR_IOS_ENGINE_ARTIFACTS:-"$repo_root/.build/ios-engine"}
# FGplay 2 builds in its own folder: the dependency checkout there links this
# repository's engine, so it must not be shared with another checkout.
work_root=${RPGMR_IOS_ENGINE_WORKDIR:-"$HOME/FGplay2Work/EngineBuild-16"}
source_root="$work_root/empo-app"
empo_repository=${RPGMR_EMPO_REPOSITORY:-"https://github.com/mateo-m/empo-app.git"}
empo_commit=${RPGMR_EMPO_COMMIT:-"ee52f743e514f76e02995b7903fc70b8a592b5fe"}
fluidsynth_source="$work_root/fluidsynth"
fluidsynth_repository="https://github.com/FluidSynth/fluidsynth.git"
fluidsynth_commit="2d07b6ba240d5c40c51d42b8a9ccb0373ca9e1e9"
soundfont_commit="684543d5e5efaef08d02be50dcda8d552478fa60"
soundfont_url="https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/$soundfont_commit/GeneralUser-GS.sf2"
soundfont_license_url="https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/$soundfont_commit/documentation/LICENSE.txt"
soundfont_sha256="9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe"
soundfont_license_sha256="7b32efefdf95ce38a043799f0659853ddc00fbaa14d8c50f0aca16b9b8b405be"
# Hard bases for Patches/SDL2-iOS-keyboard.patch. The functional SDL2
# provenance is 030bb728 (keyboard transitions) plus 38c63afd (virtual versus
# hardware key deduplication). The plan's 86a63685 SHA is retained separately
# for traceability; in the public SDL repository it is a CI-only change.
empo_keyboard_patch_base="ee52f743e514f76e02995b7903fc70b8a592b5fe"
sdl_keyboard_patch_base="d3ac4c3742a405e719071fc4f5a7ba8a125c76a1"
sdl_keyboard_plan_reference="86a636852bde164ced70701aa0de91db8f39cb66"
sdl_keyboard_state_upstream="030bb7282a8c93caf15fd023e02de888def7f582"
sdl_keyboard_virtual_upstream="38c63afd64450cab8166485c7f93f2cf6c0fa038"
minimum_ios=${RPGMR_IOS_DEPLOYMENT_TARGET:-"16.0"}
binding_fingerprint_script="$repo_root/Scripts/ios-engine/native-binding-fingerprint.sh"
artifact_set_fingerprint_script="$repo_root/Scripts/ios-engine/native-artifact-set-fingerprint.sh"
mobile_engine="$repo_root/ThirdParty/mkxp-z-apple-mobile"
platform=all
verify_only=0
clean_work=0
bindings_only=0

usage() {
    cat <<'EOF'
Uso: Scripts/ios-engine/bootstrap-native-deps.sh [opciones]

Opciones:
  --platform all|simulator|device  Construye ambas plataformas o sólo una.
  --verify-only                    Verifica los artefactos ya instalados.
  --bindings-only                  Reconstruye sólo mkxp18/19/31-merged.o.
  --clean-work                     Borra únicamente la caché de compilación.
  --help                           Muestra esta ayuda.

Variables útiles:
  RPGMR_IOS_ENGINE_WORKDIR         Caché de fuentes/objetos (fuera del repo);
                                   por defecto ~/FGplay2Work/EngineBuild-16.
  RPGMR_IOS_ENGINE_ARTIFACTS       Destino de los artefactos; por defecto
                                   .build/ios-engine (Scripts/dev usa
                                   ~/FGplay2Work/ios-engine).
  RPGMR_IOS_DEPLOYMENT_TARGET      Mínimo iOS; por defecto 16.0.
  EMPO_DEPS_REPO                   Repo GitHub con el ANGLE precompilado.

La primera ejecución descarga fuentes y tarda bastante. Los resultados se
copian a RPGMR_IOS_ENGINE_ARTIFACTS. No se compila ni se enlaza OpenSSL
(Docs/FGPLAY2_OPENSSL_IOS.md).
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --platform)
            [ "$#" -ge 2 ] || { echo "Falta el valor de --platform" >&2; exit 2; }
            platform=$2
            shift 2
            ;;
        --verify-only)
            verify_only=1
            shift
            ;;
        --clean-work)
            clean_work=1
            shift
            ;;
        --bindings-only)
            bindings_only=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            echo "Opción desconocida: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$platform" in
    all|simulator|device) ;;
    *) echo "Plataforma no válida: $platform" >&2; exit 2 ;;
esac

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "Falta la herramienta requerida: $1" >&2
        exit 3
    }
}

binding_engine_revision() {
    git -C "$mobile_engine" rev-parse HEAD
}

native_source_fingerprint() {
    sdk=$1
    RPGMR_MOBILE_ENGINE_ROOT="$mobile_engine" \
    RPGMR_MULTIRUBY_WRAPPER="$source_root/ios/Dependencies/multiruby/wrapper.cpp" \
    RPGMR_NATIVE_PLATFORM="$sdk" \
    RPGMR_NATIVE_ARCH=arm64 \
    RPGMR_NATIVE_BUILD_RECIPE="$source_root/ios/Dependencies/common.make" \
    RPGMR_IOS_DEPLOYMENT_TARGET="$minimum_ios" \
        "$binding_fingerprint_script"
}

install_binding_build_guard() {
    common_make=$1
    fingerprint_tool="$source_root/ios/Dependencies/tools/binding-fingerprint.sh"

    [ -f "$common_make" ] || {
        echo "Falta el grafo de compilación incremental: $common_make" >&2
        return 1
    }
    [ -x "$binding_fingerprint_script" ] || {
        echo "Falta el generador de huellas: $binding_fingerprint_script" >&2
        return 1
    }

    mkdir -p "$(dirname "$fingerprint_tool")"
    cp "$binding_fingerprint_script" "$fingerprint_tool"
    chmod +x "$fingerprint_tool"

    # Las versiones actuales de empo-app ya enumeran todas las fuentes de los
    # bindings como prerequisitos. Mantener el fallback permite reparar una
    # caché antigua sin descargar nada ni aceptar un merged.o obsoleto.
    # El núcleo de perspectiva (src/perspective/*.cpp) entra en los bindings
    # a través de binding/perspective-core-unit.cpp, así que también es una
    # fuente de los bindings.
    if ! grep -Fq 'MKXPZ_BINDING_SRC_DEPS :=' "$common_make"; then
        perl -0pi -e 's{(# Ruby 3\.1)}{# Every source/header compiled into the merged binding objects.\nMKXPZ_BINDING_SRC_DEPS := \\\n    \$(wildcard \$(ENGINE)/binding/*.cpp) \\\n    \$(wildcard \$(ENGINE)/binding/*.h) \\\n    \$(wildcard \$(ENGINE)/src/perspective/*.cpp) \\\n    \$(wildcard \$(ENGINE)/src/*.h) \\\n    \$(wildcard \$(ENGINE)/src/*/*.h)\n\nMKXPZ_BINDING_FINGERPRINT := \${PWD}/tools/binding-fingerprint.sh\n\n$1}' "$common_make"
    fi
    if ! grep -Fq 'MKXPZ_RUNTIME_SOURCE_DEPS :=' "$common_make"; then
        perl -0pi -e 's{(MKXPZ_BINDING_FINGERPRINT :=)}{MKXPZ_RUNTIME_SOURCE_DEPS := \$(shell find \$(ENGINE)/src \$(ENGINE)/shader -type f -print)\n\n$1}' "$common_make"
    fi
    perl -0pi -e 's{(\$\(MKXPZ_BINDING_SRC_DEPS\))(?! \$\(MKXPZ_RUNTIME_SOURCE_DEPS\))}{$1 \$(MKXPZ_RUNTIME_SOURCE_DEPS)}g' "$common_make"
    perl -0pi -e 's{^MKXPZ_BINDING_FINGERPRINT := .*\n}{MKXPZ_BINDING_FINGERPRINT := RPGMR_MOBILE_ENGINE_ROOT=\$(ENGINE) RPGMR_MULTIRUBY_WRAPPER=\${PWD}/multiruby/wrapper.cpp RPGMR_NATIVE_PLATFORM=\$(SDK) RPGMR_NATIVE_ARCH=\$(ARCH) RPGMR_NATIVE_BUILD_RECIPE=\${PWD}/common.make RPGMR_IOS_DEPLOYMENT_TARGET=\$(MINIMUM_REQUIRED) \${PWD}/tools/binding-fingerprint.sh\n}m' "$common_make"
    grep -Fq 'MKXPZ_BINDING_FINGERPRINT :=' "$common_make" || {
        echo "common.make no contiene el contrato de huella del binding." >&2
        return 1
    }
    [ "$(grep -c 'MKXPZ_RUNTIME_SOURCE_DEPS)' "$common_make")" -eq 3 ] || {
        echo "No se enlazaron las fuentes runtime al grafo de los tres bindings." >&2
        return 1
    }

    if ! grep -Fq 'MKXPZ_BINDING_FINGERPRINT_DEFINE :=' "$common_make"; then
        perl -0pi -e 's{(MKXPZ_BINDING_FINGERPRINT := [^\n]+\n)}{$1MKXPZ_BINDING_FINGERPRINT_DEFINE := -DRPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT=\x27"\$(shell \$(MKXPZ_BINDING_FINGERPRINT))"\x27\n}' "$common_make"
    fi
    if ! grep -Fq 'MKXPZ_BINDING_ENGINE_COMMIT_DEFINE :=' "$common_make"; then
        perl -0pi -e 's{(MKXPZ_BINDING_FINGERPRINT_DEFINE := [^\n]+\n)}{$1MKXPZ_BINDING_ENGINE_COMMIT_DEFINE := -DRPGMR_NATIVE_ENGINE_COMMIT=\x27"\$(shell git -C \$(ENGINE) rev-parse HEAD)"\x27\n}' "$common_make"
    fi
    perl -0pi -e 's{(\$\(MKXPZ_INCLUDES_(18|19|31)\) \$\(MKXPZ_DEFINES_\2\))(?! \$\(MKXPZ_BINDING_FINGERPRINT_DEFINE\))}{$1 \$(MKXPZ_BINDING_FINGERPRINT_DEFINE)}g' "$common_make"
    perl -0pi -e 's{(\$\(MKXPZ_BINDING_FINGERPRINT_DEFINE\))(?! \$\(MKXPZ_BINDING_ENGINE_COMMIT_DEFINE\))}{$1 \$(MKXPZ_BINDING_ENGINE_COMMIT_DEFINE)}g' "$common_make"

    [ "$(grep -c 'MKXPZ_BINDING_FINGERPRINT_DEFINE)' "$common_make")" -eq 3 ] || {
        echo "No se pudo inyectar la huella en las tres variantes del binding." >&2
        return 1
    }
    [ "$(grep -c 'MKXPZ_BINDING_ENGINE_COMMIT_DEFINE)' "$common_make")" -eq 3 ] || {
        echo "No se pudo inyectar la revisión del motor en las tres variantes." >&2
        return 1
    }
}

install_binding_warning_policy() {
    common_make=$1
    perl -0pi -e 's{binding_warnflags=-Wno-compound-token-split-by-macro}{binding_warnflags="-Wno-compound-token-split-by-macro -Wno-deprecated-register"}g; s{(\n\s*echo "  -> \$\$\(basename \$\$obj\)"; \\\n)(?!\s*binding_warnflags=)}{$1\t    binding_warnflags=; case "\$\$src" in */binding/*) binding_warnflags="-Wno-compound-token-split-by-macro -Wno-deprecated-register" ;; esac; \\\n}g; s{\$\(MKXPZ_WARNFLAGS\)(?! \$\$binding_warnflags)}{\$\(MKXPZ_WARNFLAGS\) \$\$binding_warnflags}g' "$common_make"
    [ "$(grep -c 'binding_warnflags=; case' "$common_make")" -eq 3 ] &&
    [ "$(grep -c 'MKXPZ_WARNFLAGS.*binding_warnflags' "$common_make")" -eq 3 ] || {
        echo "No se pudo limitar la supresión de macros Ruby a los bindings." >&2
        return 1
    }
}

install_ruby19_build_guard() {
    common_make=$1

    # El contenido de este parche forma parte de la configuración generada. Si
    # cambia, Make debe volver a limpiar la fuente, aplicarlo y ejecutar
    # autoconf; de otro modo reutilizaría configure/Makefile de una caché vieja.
    perl -0pi -e 's{(\$\(SOURCES\)/ruby19/configure: \$\(SOURCES\)/ruby19/configure\.in)(?! \$\(PATCHES\)/ruby19/rpgmr-host-boolean\.patch)}{$1 \$(PATCHES)/ruby19/rpgmr-host-boolean.patch}' "$common_make"

    # Ruby 1.9 usa el Ruby del host como MINIRUBY durante el cross-build. El
    # valor debe quedar grabado por configure: editar sólo el Makefile generado
    # no sirve porque config.status puede regenerarlo en mitad de la build y
    # volver a activar RubyGems, que intenta cargar el rbconfig 1.9 con Ruby 2.6.
    ruby19_baseruby_count=$(awk '
        /\$\(SOURCES\)\/ruby19\/\.configured-/ { inside = 1 }
        inside && /--with-baseruby=\x27ruby --disable=gems\x27/ { count++ }
        /\$\(SOURCES\)\/ruby19\/configure:/ { inside = 0 }
        END { print count + 0 }
    ' "$common_make")
    if [ "$ruby19_baseruby_count" -eq 0 ]; then
        perl -0pi -e 's{(export CFLAGS="\$\(RUBY19_CFLAGS\).*?\n\texport LDFLAGS=.*?\n\t\./configure \\\n)}{$1\t\t--with-baseruby=\x27ruby --disable=gems\x27 \\\n}s' "$common_make"
    fi

    # Las recetas originales encadenan make/cp con punto y coma. Si Ruby falla,
    # cp también falla pero los mkdir posteriores devuelven éxito y terminamos
    # publicando un archivo que sólo contiene el shim setjmp. Hacer esas dos
    # recetas fail-fast impide que una caché incompleta parezca válida.
    perl -0pi -e 's{(\$\(LIBDIR\)/libruby19-static\.a: \$\(SOURCES\)/ruby19/\.configured-\$\(SDK_TAG\)\n\t)(?!set -e; )}{$1set -e; }; s{(\$\(SOURCES\)/ruby19/\.configured-\$\(SDK_TAG\): \$\(SOURCES\)/ruby19/configure\n\t)(?!set -e; )}{$1set -e; }; s{(\$\(SOURCES\)/ruby19/\.configured-\$\(SDK_TAG\):.*?\n\t)(cd \$\(SOURCES\)/ruby19; \\\n\texport)}{$1set -e; $2}s' "$common_make"

    ruby19_baseruby_count=$(awk '
        /\$\(SOURCES\)\/ruby19\/\.configured-/ { inside = 1 }
        inside && /--with-baseruby=\x27ruby --disable=gems\x27/ { count++ }
        /\$\(SOURCES\)\/ruby19\/configure:/ { inside = 0 }
        END { print count + 0 }
    ' "$common_make")
    [ "$ruby19_baseruby_count" -eq 1 ] || {
        echo "No se pudo fijar el MINIRUBY hermético de Ruby 1.9." >&2
        return 1
    }
    [ "$(grep -c 'ruby19/configure:.*rpgmr-host-boolean.patch' "$common_make")" -eq 1 ] || {
        echo "El parche host de Ruby 1.9 no invalida su configuración." >&2
        return 1
    }
    [ "$(grep -c 'libruby19-static.*configured.*' "$common_make")" -eq 1 ] &&
    [ "$(grep -A1 'libruby19-static.*configured.*' "$common_make" | grep -c 'set -e; cd')" -eq 1 ] &&
    [ "$(grep -A5 'ruby19/.configured.*ruby19/configure' "$common_make" | grep -c 'set -e; cd')" -eq 2 ] || {
        echo "No se pudo hacer fail-fast la compilación de Ruby 1.9." >&2
        return 1
    }
}

# OpenSSL 1.1.1w (licencia OpenSSL/SSLeay) es incompatible con la GPL y no lo
# necesita ningún juego (Docs/FGPLAY2_OPENSSL_IOS.md). La receta deja de
# construir libssl/libcrypto y Ruby 3.1 se configura sin la extensión openssl.
install_no_openssl_recipe() {
    common_make=$1
    perl -0pi -e 's{\n# OpenSSL 1\.1\.x \(static\).*?\n(?=# Freetype)}{\n}s' "$common_make"
    perl -0pi -e 's{^(deps-core:.*) openssl$}{$1}m; s{^ruby: init_dirs openssl }{ruby: init_dirs }m; s{(\$\(SOURCES\)/ruby/\.configured-\$\(SDK_TAG\): \$\(SOURCES\)/ruby/configure) \$\(LIBDIR\)/libcrypto\.a}{$1}; s{\n\t--with-openssl-dir="\$\(BUILD_PREFIX\)" \\}{}; s{(--with-out-ext=fiddle,gdbm,win32ole,win32,pty,syslog,readline,bigdecimal)(?!,openssl)}{$1,openssl}' "$common_make"
    # Sin openssl, la lista de extensiones de exts.mk ocupa menos líneas que
    # las 9-18 que la receta leía; se lee entera hasta su última línea.
    perl -0pi -e 's{sed -n \x279,18p\x27 exts\.mk}{awk \x27/^extensions *=/ { f = 1 } f { print; if (!/\\\\\$\$/) exit }\x27 exts.mk}' "$common_make"
    [ "$(grep -ci 'openssl' "$common_make")" -eq 1 ] &&
    grep -Fq -- '--with-out-ext=fiddle,gdbm,win32ole,win32,pty,syslog,readline,bigdecimal,openssl' "$common_make" &&
    ! grep -Eq 'lssl|lcrypto|libssl|libcrypto' "$common_make" &&
    ! grep -Fq "sed -n '9,18p' exts.mk" "$common_make" || {
        echo "No se pudo retirar OpenSSL de common.make." >&2
        return 1
    }
}

# La receta de empo-app compila también fuentes anidadas del motor
# ($(ENGINE)/<carpeta>/src) que este motor no tiene: los bindings fusionados se
# compilan sólo desde binding/*.cpp, igual que build-bindings.py en la build de
# sesiones.
install_binding_sources_recipe() {
    common_make=$1
    perl -0pi -e 's{ \$\(ENGINE\)/[A-Za-z0-9_]+/src/\*\.cpp; do}{; do}g; s{\n    \$\(wildcard \$\(ENGINE\)/[A-Za-z0-9_]+/src/\*\.(?:cpp|h)\) \\}{}g; s{\n    -I\$\(ENGINE\)/[A-Za-z0-9_]+/src \\}{}g; s{ \\\n    -D[A-Z0-9]+_HAVE_MKXP_BITMAP\n}{\n}g; s{binding/\*\.cpp \+ [A-Za-z0-9_]+/\*\.cpp}{binding/*.cpp}g' "$common_make"
    ! grep -Eq '\$\(ENGINE\)/[A-Za-z0-9_]+/src|_HAVE_MKXP_BITMAP' "$common_make" || {
        echo "No se pudieron retirar de common.make las fuentes anidadas del motor." >&2
        return 1
    }
}

write_tree_manifests() {
    sdk=$1
    tree="$artifact_root/Dependencies/build-$sdk-arm64"
    manifest_dir="$tree/native-engine-manifests"
    fingerprint=$(native_source_fingerprint "$sdk")
    revision=$(binding_engine_revision)
    mkdir -p "$manifest_dir"

    for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
        object_path="$tree/lib/$object"
        [ -f "$object_path" ] || {
            echo "No se puede manifestar el artefacto ausente: $object_path" >&2
            return 1
        }
    done
    artifact_set_fingerprint=$(
        {
            printf '%s  %s\n' "$fingerprint" sourceFingerprint
            for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
                digest=$(shasum -a 256 "$tree/lib/$object" | awk '{print $1}')
                printf '%s  %s\n' "$digest" "$object"
            done
        } | shasum -a 256 | awk '{print $1}'
    )

    for entry in "mkxp18-merged.o:1.8" "mkxp19-merged.o:1.9" "mkxp31-merged.o:3.1"; do
        object=${entry%%:*}
        ruby=${entry#*:}
        object_path="$tree/lib/$object"
        digest=$(shasum -a 256 "$object_path" | awk '{print $1}')
        tmp="$manifest_dir/$object.json.tmp"
        manifest="$manifest_dir/$object.json"
        printf '%s\n' \
            '{' \
            '  "schemaVersion": 2,' \
            "  \"artifactName\": \"$object\"," \
            "  \"platform\": \"$sdk\"," \
            '  "architecture": "arm64",' \
            "  \"minimumIOS\": \"$minimum_ios\"," \
            "  \"rubyVersion\": \"$ruby\"," \
            "  \"engineCommit\": \"$revision\"," \
            '  "sourceFingerprintAlgorithm": "sha256-native-tree-toolchain-v2",' \
            "  \"sourceFingerprint\": \"$fingerprint\"," \
            "  \"linkedArtifactSetFingerprint\": \"$artifact_set_fingerprint\"," \
            "  \"sha256\": \"$digest\"," \
            '  "capabilities": ["native_build_manifest_v1", "native_text_input_bridge_v2", "ios_text_input_session_v3", "ios_direct_pointer_semantic_v2", "realidea_audio_utilities_byte_index_v1", "realidea_audio_utilities_byte_read_v2", "realidea_graphics_directory_probe_v2", "realidea_modular_menu_proc_return_v1", "realidea_legacy_proc_return_dispatch_v1", "realidea_optional_attribute_rescue_v1", "realidea_file_mixin_byte_readers_v1", "save_directory_constructor_remap_v1", "pokemon_opalo_native_tilemap_scroll_v1", "uranium_string_input_block_constructor_v1", "uranium_user_data_save_root_v1", "uranium_native_snapshot_v1", "generic_xp_recipe_v1"]' \
            '}' > "$tmp"
        mv "$tmp" "$manifest"
    done
}

write_requested_manifests() {
    case "$platform" in
        all)
            write_tree_manifests iphoneos
            write_tree_manifests iphonesimulator
            ;;
        simulator) write_tree_manifests iphonesimulator ;;
        device) write_tree_manifests iphoneos ;;
    esac
}

verify_tree() {
    sdk=$1
    tree="$artifact_root/Dependencies/build-$sdk-arm64"
    angle="$artifact_root/ANGLE/$sdk"

    for file in \
        "$tree/lib/mkxp18-merged.o" \
        "$tree/lib/mkxp19-merged.o" \
        "$tree/lib/mkxp31-merged.o" \
        "$tree/lib/libSDL2.a" \
        "$tree/lib/libopenal.a" \
        "$tree/lib/libfluidsynth.a" \
        "$tree/include/fluidsynth.h" \
        "$angle/lib/libANGLE_static.a" \
        "$angle/lib/libEGL_static.a" \
        "$angle/lib/libGLESv2_static.a"
    do
        [ -f "$file" ] || {
            echo "Falta el artefacto: $file" >&2
            return 1
        }
    done

    xcrun nm "$tree/lib/libSDL2.a" | grep -q ' _SDL_SendVirtualKeyboardKey$' || {
        echo "libSDL2.a no contiene el parche de teclado iOS validado." >&2
        return 1
    }

    xcrun nm "$tree/lib/libfluidsynth.a" | grep -q ' _new_fluid_synth$' || {
        echo "libfluidsynth.a no contiene el sintetizador MIDI fijado." >&2
        return 1
    }

    for file in "$tree/lib/libssl.a" "$tree/lib/libcrypto.a" "$tree/include/openssl"; do
        [ ! -e "$file" ] || {
            echo "Quedan restos de OpenSSL en los artefactos: $file" >&2
            return 1
        }
    done
    if xcrun nm "$tree/lib/mkxp31-merged.o" | grep -Eq ' [TtDdSs] _(Init_openssl|OPENSSL_init_crypto|SSL_CTX_new)$'; then
        echo "mkxp31-merged.o contiene la extensión openssl de Ruby." >&2
        return 1
    fi

    [ -x "$binding_fingerprint_script" ] || {
        echo "Falta el verificador ejecutable $binding_fingerprint_script" >&2
        return 1
    }
    wrapper="$source_root/ios/Dependencies/multiruby/wrapper.cpp"
    [ -f "$wrapper" ] || {
        echo "Falta el wrapper MultiRuby usado para verificar los bindings: $wrapper" >&2
        return 1
    }
    expected_fingerprint=$(native_source_fingerprint "$sdk")

    expected_platform=IOS
    [ "$sdk" = "iphonesimulator" ] && expected_platform=IOSSIMULATOR
    expected_revision=$(binding_engine_revision)
    for entry in "mkxp18-merged.o:1.8" "mkxp19-merged.o:1.9" "mkxp31-merged.o:3.1"; do
        object=${entry%%:*}
        ruby=${entry#*:}
        manifest="$tree/native-engine-manifests/$object.json"
        build_info=$(xcrun vtool -show-build "$tree/lib/$object")
        printf '%s\n' "$build_info" | grep -q "platform $expected_platform" || {
            echo "$object no pertenece a $expected_platform" >&2
            return 1
        }
        printf '%s\n' "$build_info" | grep -q "minos $minimum_ios" || {
            echo "$object no declara iOS mínimo $minimum_ios" >&2
            return 1
        }
        xcrun nm "$tree/lib/$object" | grep -Eq ' [tT] _ruby_init$' || {
            echo "$object no contiene el núcleo Ruby fusionado." >&2
            return 1
        }
        xcrun nm "$tree/lib/$object" | grep -Eq ' [tT] _rb_str_new$' || {
            echo "$object no contiene la API Ruby fusionada." >&2
            return 1
        }
        strings "$tree/lib/$object" | grep -Fq "$expected_fingerprint" || {
            echo "$object está obsoleto: no contiene la huella $expected_fingerprint." >&2
            return 1
        }
        strings "$tree/lib/$object" | grep -Fq "$expected_revision" || {
            echo "$object está obsoleto: no contiene la revisión $expected_revision." >&2
            return 1
        }
        for capability in native_build_manifest_v1 native_text_input_bridge_v2 \
            ios_text_input_session_v3 \
            ios_direct_pointer_semantic_v2 \
            realidea_audio_utilities_byte_index_v1 \
            realidea_audio_utilities_byte_read_v2 \
            realidea_graphics_directory_probe_v2 \
            realidea_modular_menu_proc_return_v1 \
            realidea_legacy_proc_return_dispatch_v1 \
            realidea_optional_attribute_rescue_v1 \
            realidea_file_mixin_byte_readers_v1 \
            save_directory_constructor_remap_v1 \
            pokemon_opalo_native_tilemap_scroll_v1 \
            uranium_string_input_block_constructor_v1 \
            uranium_user_data_save_root_v1 uranium_native_snapshot_v1 generic_xp_recipe_v1
        do
            strings "$tree/lib/$object" | grep -Fq "$capability" || {
                echo "$object no contiene la capacidad $capability." >&2
                return 1
            }
        done
        [ -f "$manifest" ] || {
            echo "$object no tiene NativeEngineBuildManifest." >&2
            return 1
        }
        object_sha=$(shasum -a 256 "$tree/lib/$object" | awk '{print $1}')
        for field in \
            '"schemaVersion": 2' \
            "\"artifactName\": \"$object\"" \
            "\"platform\": \"$sdk\"" \
            '"architecture": "arm64"' \
            "\"minimumIOS\": \"$minimum_ios\"" \
            "\"rubyVersion\": \"$ruby\"" \
            "\"engineCommit\": \"$expected_revision\"" \
            '"sourceFingerprintAlgorithm": "sha256-native-tree-toolchain-v2"' \
            "\"sourceFingerprint\": \"$expected_fingerprint\"" \
            "\"sha256\": \"$object_sha\""
        do
            grep -Fq "$field" "$manifest" || {
                echo "Manifiesto inválido para $object: falta $field." >&2
                return 1
            }
        done
    done

    [ -x "$artifact_set_fingerprint_script" ] || {
        echo "Falta el verificador ejecutable $artifact_set_fingerprint_script" >&2
        return 1
    }
    "$artifact_set_fingerprint_script" \
        "$tree/native-engine-manifests" \
        "$tree/lib" >/dev/null

    echo "Dependencias $sdk verificadas (arm64, mínimo iOS $minimum_ios)."
}

verify_requested() {
    case "$platform" in
        all)
            verify_tree iphoneos
            verify_tree iphonesimulator
            ;;
        simulator) verify_tree iphonesimulator ;;
        device) verify_tree iphoneos ;;
    esac
}

sanitize_vendored_debug_maps() {
    sdk=$1
    tree="$artifact_root/Dependencies/build-$sdk-arm64"
    angle="$artifact_root/ANGLE/$sdk"

    # Estos binarios son artefactos vendorizados ya enlazados. Quitar
    # sólo sus mapas DWARF evita UUID/timestamps duplicados en Release sin
    # tocar los símbolos de la app ni los del motor que compila Xcode.
    for file in \
        "$tree/lib/mkxp18-merged.o" \
        "$tree/lib/mkxp19-merged.o" \
        "$tree/lib/mkxp31-merged.o" \
        "$tree/lib/libfluidsynth.a" \
        "$angle/lib/libANGLE_static.a"
    do
        [ -f "$file" ] || {
            echo "No se puede sanear el artefacto ausente: $file" >&2
            return 1
        }
        xcrun strip -S "$file"
    done
}

sanitize_requested() {
    case "$platform" in
        all)
            sanitize_vendored_debug_maps iphoneos
            sanitize_vendored_debug_maps iphonesimulator
            ;;
        simulator) sanitize_vendored_debug_maps iphonesimulator ;;
        device) sanitize_vendored_debug_maps iphoneos ;;
    esac
}

if [ "$verify_only" -eq 1 ]; then
    verify_requested
    exit 0
fi

if [ "$bindings_only" -eq 1 ]; then
    required_commands="git make xcrun rsync perl shasum"
else
    required_commands="git gh make cmake autoconf automake glibtoolize pkg-config xcrun rsync perl curl shasum"
fi
for command_name in $required_commands; do
    require_command "$command_name"
done

patch_file="$repo_root/Patches/mkxp-z-apple-mobile-ios.patch"
sdl_keyboard_patch="$repo_root/Patches/SDL2-iOS-keyboard.patch"
ruby18_host_patch="$repo_root/Patches/Ruby18-host-boolean.patch"
ruby19_host_patch="$repo_root/Patches/Ruby19-host-boolean.patch"
[ -f "$patch_file" ] || { echo "Falta $patch_file" >&2; exit 4; }
[ -f "$sdl_keyboard_patch" ] || { echo "Falta $sdl_keyboard_patch" >&2; exit 4; }
[ -f "$ruby18_host_patch" ] || { echo "Falta $ruby18_host_patch" >&2; exit 4; }
[ -f "$ruby19_host_patch" ] || { echo "Falta $ruby19_host_patch" >&2; exit 4; }
[ -f "$mobile_engine/src/app_bridge.cpp" ] || {
    echo "Inicializa ThirdParty/mkxp-z-apple-mobile antes de continuar." >&2
    exit 4
}

verify_mobile_engine_contracts() {
    grep -Fq 'int fixedFramerate;' "$mobile_engine/src/app_bridge.h" &&
    grep -Fq 'mkxp_setFixedFramerate(config->fixedFramerate);' "$mobile_engine/src/app_bridge.cpp" &&
    grep -Fq 'conf.fixedFramerate = hostFixedFramerate;' "$mobile_engine/src/main.cpp" &&
    grep -Fq 'mkxp_publishRuntimeConfigurationAttestation(' "$mobile_engine/src/main.cpp" &&
    grep -Fq 'runtime_configuration_attestation_v1' "$mobile_engine/src/app_bridge.cpp" &&
    grep -Fq 'teardownANGLE();' "$mobile_engine/src/main.cpp" &&
    ! grep -Fq 'SDL_GL_DeleteContext(persistGLCtx_);' "$mobile_engine/src/main.cpp"
}

if git -C "$mobile_engine" apply --reverse --check "$patch_file" >/dev/null 2>&1; then
    echo "Parche iOS del motor ya aplicado."
elif verify_mobile_engine_contracts; then
    echo "Contratos iOS del motor presentes en el checkout móvil local; se preservan sus cambios integrados."
else
    [ -z "$(git -C "$mobile_engine" status --porcelain)" ] || {
        echo "El submódulo móvil tiene cambios, pero no satisface los contratos del parche iOS." >&2
        exit 5
    }
    git -C "$mobile_engine" apply --check "$patch_file"
    git -C "$mobile_engine" apply "$patch_file"
    echo "Parche iOS del motor aplicado."
fi

if [ "$clean_work" -eq 1 ]; then
    rm -rf "$work_root"
fi
mkdir -p "$work_root" "$artifact_root/Dependencies" "$artifact_root/ANGLE"

rebuild_cached_bindings() {
    sdk=$1
    makefile=$2
    dependencies="$source_root/ios/Dependencies"
    source_tree="$dependencies/build-$sdk-arm64"
    target_tree="$artifact_root/Dependencies/build-$sdk-arm64"

    for file in \
        "$dependencies/$makefile" \
        "$dependencies/common.make" \
        "$source_tree/lib/libruby18-static.a" \
        "$source_tree/lib/libruby18-ext.a" \
        "$source_tree/lib/libruby19-static.a" \
        "$source_tree/lib/libruby19-ext.a" \
        "$source_tree/lib/libruby.3.1-static.a" \
        "$source_tree/lib/libruby.3.1-ext.a"
    do
        [ -f "$file" ] || {
            echo "La caché incremental está incompleta; falta $file" >&2
            echo "Ejecuta con red: $0 --platform $platform" >&2
            return 1
        }
    done

    echo "Reconstruyendo offline los bindings Ruby para $sdk..."
    rm -f \
        "$source_tree/lib/mkxp18-merged.o" \
        "$source_tree/lib/mkxp19-merged.o" \
        "$source_tree/lib/mkxp31-merged.o"
    rm -rf \
        "$dependencies/build-$sdk-arm64/binding18" \
        "$dependencies/build-$sdk-arm64/binding19" \
        "$dependencies/build-$sdk-arm64/binding31"
    (
        cd "$dependencies"
        make -f "$makefile" mkxp-merged
    )

    mkdir -p "$target_tree/lib"
    for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
        [ -f "$source_tree/lib/$object" ] || {
            echo "La reconstrucción no produjo $object para $sdk." >&2
            return 1
        }
        cp "$source_tree/lib/$object" "$target_tree/lib/$object"
    done
}

if [ "$bindings_only" -eq 1 ]; then
    [ "$clean_work" -eq 0 ] || {
        echo "--clean-work no puede combinarse con una reconstrucción offline de bindings." >&2
        exit 2
    }
    [ -d "$source_root/.git" ] || {
        echo "No existe la caché de empo-app en $source_root." >&2
        echo "Ejecuta con red: $0 --platform $platform" >&2
        exit 10
    }

    rm -rf "$source_root/mkxp-z-apple-mobile"
    ln -s "$mobile_engine" "$source_root/mkxp-z-apple-mobile"
    empo_common_make="$source_root/ios/Dependencies/common.make"
    install_no_openssl_recipe "$empo_common_make"
    install_binding_sources_recipe "$empo_common_make"
    install_binding_warning_policy "$empo_common_make"
    install_binding_build_guard "$empo_common_make"
    install_ruby19_build_guard "$empo_common_make"

    for makefile in iphoneos.make iphonesimulator.make; do
        path="$source_root/ios/Dependencies/$makefile"
        perl -0pi -e "s/^MINIMUM_REQUIRED := [0-9.]+$/MINIMUM_REQUIRED := $minimum_ios/m" "$path"
    done

    case "$platform" in
        all)
            rebuild_cached_bindings iphonesimulator iphonesimulator.make
            rebuild_cached_bindings iphoneos iphoneos.make
            ;;
        simulator) rebuild_cached_bindings iphonesimulator iphonesimulator.make ;;
        device) rebuild_cached_bindings iphoneos iphoneos.make ;;
    esac
    sanitize_requested
    write_requested_manifests
    verify_requested
    echo "Bindings nativos iOS reconstruidos offline y verificados."
    exit 0
fi

if [ ! -d "$source_root/.git" ]; then
    git clone --filter=blob:none --no-checkout "$empo_repository" "$source_root"
fi
# La ejecución anterior sustituye este submódulo por el checkout móvil local.
# Retirar únicamente ese enlace permite volver a fijar empo-app de forma
# idempotente; el checkout se enlaza de nuevo justo antes de compilar.
if [ -L "$source_root/mkxp-z-apple-mobile" ]; then
    rm "$source_root/mkxp-z-apple-mobile"
fi
git -C "$source_root" fetch --quiet origin "$empo_commit"
git -C "$source_root" checkout --quiet --detach "$empo_commit"

if [ ! -d "$fluidsynth_source/.git" ]; then
    git clone --filter=blob:none --no-checkout "$fluidsynth_repository" "$fluidsynth_source"
fi
git -C "$fluidsynth_source" fetch --quiet origin "$fluidsynth_commit"
git -C "$fluidsynth_source" checkout --quiet --detach "$fluidsynth_commit"
git -C "$fluidsynth_source" submodule update --init --depth 1 -- gcem

prepare_soundfont_assets() {
    assets_dir="$artifact_root/Assets"
    licenses_dir="$artifact_root/Licenses"
    soundfont="$assets_dir/GeneralUser-GS.sf2"
    soundfont_license="$licenses_dir/GeneralUser-GS-LICENSE.txt"
    mkdir -p "$assets_dir" "$licenses_dir"

    if [ ! -f "$soundfont" ] || \
       [ "$(shasum -a 256 "$soundfont" | awk '{print $1}')" != "$soundfont_sha256" ]; then
        curl -L --fail --silent --show-error -o "$soundfont.download" "$soundfont_url"
        [ "$(shasum -a 256 "$soundfont.download" | awk '{print $1}')" = "$soundfont_sha256" ] || {
            rm -f "$soundfont.download"
            echo "El hash del SoundFont GeneralUser GS no coincide." >&2
            exit 9
        }
        mv "$soundfont.download" "$soundfont"
    fi

    if [ ! -f "$soundfont_license" ] || \
       [ "$(shasum -a 256 "$soundfont_license" | awk '{print $1}')" != "$soundfont_license_sha256" ]; then
        curl -L --fail --silent --show-error -o "$soundfont_license.download" "$soundfont_license_url"
        [ "$(shasum -a 256 "$soundfont_license.download" | awk '{print $1}')" = "$soundfont_license_sha256" ] || {
            rm -f "$soundfont_license.download"
            echo "El hash de la licencia de GeneralUser GS no coincide." >&2
            exit 9
        }
        mv "$soundfont_license.download" "$soundfont_license"
    fi

    cp "$fluidsynth_source/LICENSE" "$licenses_dir/FluidSynth-LGPL-2.1.txt"
}

prepare_soundfont_assets

actual_empo_commit=$(git -C "$source_root" rev-parse HEAD)
[ "$actual_empo_commit" = "$empo_keyboard_patch_base" ] || {
    echo "El parche de teclado SDL2 está fijado a empo-app $empo_keyboard_patch_base; se obtuvo $actual_empo_commit." >&2
    echo "Actualiza y vuelve a validar Patches/SDL2-iOS-keyboard.patch antes de cambiar RPGMR_EMPO_COMMIT." >&2
    exit 7
}

submodules="
ios/Dependencies/sources/sdl2
ios/Dependencies/sources/sdl2_image
ios/Dependencies/sources/sdl_sound
ios/Dependencies/sources/sdl2_ttf
ios/Dependencies/sources/freetype
ios/Dependencies/sources/ruby
ios/Dependencies/sources/ruby18
ios/Dependencies/sources/ruby19
ios/Dependencies/sources/openal-soft
"
for submodule in $submodules; do
    git -C "$source_root" submodule update --init --depth 1 -- "$submodule"
done

# SDL2_ttf trae el sistema Autotools ya generado con Automake 1.16. Un
# checkout de Git asigna timestamps casi idénticos y, según el orden de
# escritura del filesystem, `make distclean` puede intentar regenerarlo con la
# versión actual de Homebrew. Normalizar los productos generados como los más
# recientes evita esa reconstrucción no determinista y usa el tarball fijado.
sdl_ttf_source="$source_root/ios/Dependencies/sources/sdl2_ttf"
touch "$sdl_ttf_source/aclocal.m4"
touch "$sdl_ttf_source/configure"
touch "$sdl_ttf_source/Makefile.in"

# Ruby 1.8's mkconfig.rb still uses the removed TRUE constant. Register a
# versioned source patch in empo-app's normal manifest so the compatibility
# edit is reapplied after its `git checkout -- .` reset on every cold build.
empo_ruby18_manifest="$source_root/ios/Dependencies/ruby18.patches.lst"
empo_ruby18_patch_entry="$source_root/ios/Dependencies/ruby18/rpgmr-host-boolean.patch"
empo_ruby18_manifest_tmp="$empo_ruby18_manifest.rpgmr.tmp"
git -C "$source_root" show HEAD:ios/Dependencies/ruby18.patches.lst > "$empo_ruby18_manifest_tmp"
printf '%s\n' 'ruby18/rpgmr-host-boolean.patch' >> "$empo_ruby18_manifest_tmp"
if cmp -s "$empo_ruby18_manifest_tmp" "$empo_ruby18_manifest"; then
    rm -f "$empo_ruby18_manifest_tmp"
else
    mv "$empo_ruby18_manifest_tmp" "$empo_ruby18_manifest"
fi
if ! cmp -s "$ruby18_host_patch" "$empo_ruby18_patch_entry"; then
    cp "$ruby18_host_patch" "$empo_ruby18_patch_entry"
fi
grep -qx 'ruby18/rpgmr-host-boolean.patch' "$empo_ruby18_manifest" || {
    echo "No se pudo registrar el parche de compatibilidad de Ruby 1.8." >&2
    exit 8
}

# Ruby 1.9 conserva el mismo centinela TRUE en tool/mkconfig.rb. Con Ruby
# moderno como generador host provoca que `libruby-static.a` no llegue a
# crearse; la receta antigua oculta ese error y produciría un merged.o vacío.
empo_ruby19_manifest="$source_root/ios/Dependencies/ruby19.patches.lst"
empo_ruby19_patch_entry="$source_root/ios/Dependencies/ruby19/rpgmr-host-boolean.patch"
empo_ruby19_manifest_tmp="$empo_ruby19_manifest.rpgmr.tmp"
git -C "$source_root" show HEAD:ios/Dependencies/ruby19.patches.lst > "$empo_ruby19_manifest_tmp"
printf '%s\n' 'ruby19/rpgmr-host-boolean.patch' >> "$empo_ruby19_manifest_tmp"
if cmp -s "$empo_ruby19_manifest_tmp" "$empo_ruby19_manifest"; then
    rm -f "$empo_ruby19_manifest_tmp"
else
    mv "$empo_ruby19_manifest_tmp" "$empo_ruby19_manifest"
fi
if ! cmp -s "$ruby19_host_patch" "$empo_ruby19_patch_entry"; then
    cp "$ruby19_host_patch" "$empo_ruby19_patch_entry"
fi
grep -qx 'ruby19/rpgmr-host-boolean.patch' "$empo_ruby19_manifest" || {
    echo "No se pudo registrar el parche de compatibilidad de Ruby 1.9." >&2
    exit 8
}

# empo-app resets the SDL worktree before applying its own manifest. Install
# this repository's patch into that manifest as the final entry so the normal
# Make dependency graph applies it again and rebuilds libSDL2.a when it changes.
empo_sdl_manifest="$source_root/ios/Dependencies/sdl2.patches.lst"
empo_sdl_base_patch="$source_root/ios/Dependencies/sdl2/empo-ios.patch"
empo_sdl_patch_entry="$source_root/ios/Dependencies/sdl2/rpgmr-ios-keyboard.patch"
empo_sdl_manifest_tmp="$empo_sdl_manifest.rpgmr.tmp"
git -C "$source_root" show HEAD:ios/Dependencies/sdl2.patches.lst > "$empo_sdl_manifest_tmp"
printf '%s\n' 'sdl2/rpgmr-ios-keyboard.patch' >> "$empo_sdl_manifest_tmp"
if cmp -s "$empo_sdl_manifest_tmp" "$empo_sdl_manifest"; then
    rm -f "$empo_sdl_manifest_tmp"
else
    mv "$empo_sdl_manifest_tmp" "$empo_sdl_manifest"
fi
if ! cmp -s "$sdl_keyboard_patch" "$empo_sdl_patch_entry"; then
    cp "$sdl_keyboard_patch" "$empo_sdl_patch_entry"
fi
grep -qx 'sdl2/rpgmr-ios-keyboard.patch' "$empo_sdl_manifest" || {
    echo "No se pudo registrar el parche de teclado en el manifiesto SDL2 de empo-app." >&2
    exit 8
}

empo_common_make="$source_root/ios/Dependencies/common.make"
perl -0pi -e 's#\$\(PATCHES\)/sdl2/empo-ios\.patch(?: \$\(PATCHES\)/sdl2/rpgmr-ios-keyboard\.patch)?#\$(PATCHES)/sdl2/empo-ios.patch \$(PATCHES)/sdl2/rpgmr-ios-keyboard.patch#' "$empo_common_make"
grep -Fq '$(PATCHES)/sdl2/empo-ios.patch $(PATCHES)/sdl2/rpgmr-ios-keyboard.patch' "$empo_common_make" || {
    echo "No se pudo registrar la dependencia del parche de teclado en common.make." >&2
    exit 8
}

install_no_openssl_recipe "$empo_common_make"
install_binding_sources_recipe "$empo_common_make"
install_binding_warning_policy "$empo_common_make"
install_ruby19_build_guard "$empo_common_make"

# Aplicar el mismo contrato de metadatos tanto en una reconstrucción limpia
# como en la ruta incremental. Así la caché no puede ocultar diferencias de
# escape en las definiciones que recibe Clang.
install_binding_build_guard "$empo_common_make"

sdl_source="$source_root/ios/Dependencies/sources/sdl2"
actual_sdl_commit=$(git -C "$sdl_source" rev-parse HEAD)
[ "$actual_sdl_commit" = "$sdl_keyboard_patch_base" ] || {
    echo "La base SDL2 esperada es $sdl_keyboard_patch_base; se obtuvo $actual_sdl_commit." >&2
    echo "Se rechaza aplicar el parche de teclado sobre una fuente distinta." >&2
    exit 7
}

verify_sdl_keyboard_patch_blobs() {
    expected_keyboard_c="5a14f85bf8a1877f34a6fd547bef6dcc14e05717"
    expected_keyboard_h="16a5fad2e0e7229b8a89b4b7bc1eef3d55312b92"
    expected_uikit_controller="2024ef4aefa96a7b93007f6ea6cdb21f845984c3"
    expected_uikit_modes="7530c4748543fb72697bdce9a87a6f3d2ec29763"
    [ "$(git -C "$sdl_source" hash-object src/events/SDL_keyboard.c)" = "$expected_keyboard_c" ] &&
    [ "$(git -C "$sdl_source" hash-object src/events/SDL_keyboard_c.h)" = "$expected_keyboard_h" ] &&
    [ "$(git -C "$sdl_source" hash-object src/video/uikit/SDL_uikitviewcontroller.m)" = "$expected_uikit_controller" ] &&
    [ "$(git -C "$sdl_source" hash-object src/video/uikit/SDL_uikitmodes.m)" = "$expected_uikit_modes" ] || {
        echo "El contenido SDL2 parcheado no coincide con la versión validada." >&2
        return 1
    }
}

verify_sdl_keyboard_patch_tree() {
    expected_paths=$(printf '%s\n' \
        "src/events/SDL_keyboard.c" \
        "src/events/SDL_keyboard_c.h" \
        "src/video/uikit/SDL_uikitmodes.m" \
        "src/video/uikit/SDL_uikitopengles.m" \
        "src/video/uikit/SDL_uikitopenglview.h" \
        "src/video/uikit/SDL_uikitopenglview.m" \
        "src/video/uikit/SDL_uikitvideo.h" \
        "src/video/uikit/SDL_uikitvideo.m" \
        "src/video/uikit/SDL_uikitviewcontroller.m" \
        "src/video/uikit/SDL_uikitwindow.m")
    actual_paths=$(
        {
            git -C "$sdl_source" diff --name-only
            git -C "$sdl_source" diff --cached --name-only
        } | LC_ALL=C sort -u
    )
    [ "$actual_paths" = "$expected_paths" ] || {
        echo "La fuente SDL2 contiene cambios fuera del parche de teclado:" >&2
        printf '%s\n' "$actual_paths" >&2
        return 1
    }

    git -C "$sdl_source" diff --check

    verify_sdl_keyboard_patch_blobs
}

# El árbol validado es la composición exacta del parche UIKit de empo-app y
# del parche de teclado de este repositorio. Los directorios CMake no rastreados
# se conservan para que una segunda ejecución siga siendo incremental.
tracked_sdl_paths=$(
    {
        git -C "$sdl_source" diff --name-only
        git -C "$sdl_source" diff --cached --name-only
    } | LC_ALL=C sort -u
)
if git -C "$sdl_source" apply --reverse --check "$empo_sdl_base_patch" >/dev/null 2>&1 &&
   git -C "$sdl_source" apply --reverse --check "$sdl_keyboard_patch" >/dev/null 2>&1; then
    echo "Parches UIKit y teclado SDL2 iOS ya aplicados."
elif [ -z "$tracked_sdl_paths" ]; then
    git -C "$sdl_source" apply --check "$empo_sdl_base_patch"
    git -C "$sdl_source" apply "$empo_sdl_base_patch"
    git -C "$sdl_source" apply --check "$sdl_keyboard_patch"
    git -C "$sdl_source" apply "$sdl_keyboard_patch"
    echo "Parches UIKit y teclado SDL2 iOS aplicados."
else
    echo "La fuente SDL2 contiene cambios rastreados que no coinciden con la composición validada:" >&2
    printf '%s\n' "$tracked_sdl_paths" >&2
    exit 8
fi
verify_sdl_keyboard_patch_tree || exit 8

rm -rf "$source_root/mkxp-z-apple-mobile"
ln -s "$mobile_engine" "$source_root/mkxp-z-apple-mobile"

for makefile in iphoneos.make iphonesimulator.make; do
    path="$source_root/ios/Dependencies/$makefile"
    perl -0pi -e "s/^MINIMUM_REQUIRED := [0-9.]+\$/MINIMUM_REQUIRED := $minimum_ios/m" "$path"
    grep -q "^MINIMUM_REQUIRED := $minimum_ios\$" "$path" || {
        echo "No se pudo fijar $makefile a iOS $minimum_ios" >&2
        exit 6
    }
done

"$source_root/tools/fetch-angle.sh"
sync_angle() {
    sdk=$1
    rsync -a --delete "$source_root/ios/Dependencies/ANGLE/$sdk/" \
        "$artifact_root/ANGLE/$sdk/"
}

case "$platform" in
    all)
        sync_angle iphoneos
        sync_angle iphonesimulator
        ;;
    simulator) sync_angle iphonesimulator ;;
    device) sync_angle iphoneos ;;
esac

build_sdk() {
    sdk=$1
    makefile=$2
    if [ "$bindings_only" -eq 1 ]; then
        echo "Reconstruyendo bindings Ruby para $sdk..."
    else
        echo "Construyendo Ruby/SDL/OpenAL para $sdk..."
    fi
    # common.make usa PWD para formar rutas. Ejecutar desde el directorio real
    # evita que el ':' del nombre del workspace se interprete como otro target.
    (
        cd "$source_root/ios/Dependencies"
        if [ "$bindings_only" -eq 1 ]; then
            make -f "$makefile" mkxp-merged
        else
            make -f "$makefile" deps-core mkxp-merged
        fi
    )
    git -C "$sdl_source" apply --reverse --check "$sdl_keyboard_patch"
    verify_sdl_keyboard_patch_blobs
    if [ "$bindings_only" -eq 1 ]; then
        target_tree="$artifact_root/Dependencies/build-$sdk-arm64"
        mkdir -p "$target_tree/lib"
        for object in mkxp18-merged.o mkxp19-merged.o mkxp31-merged.o; do
            cp "$source_root/ios/Dependencies/build-$sdk-arm64/lib/$object" \
                "$target_tree/lib/$object"
        done
        return
    fi

    rsync -a --delete \
        "$source_root/ios/Dependencies/build-$sdk-arm64/" \
        "$artifact_root/Dependencies/build-$sdk-arm64/"

    fluid_build="$work_root/fluidsynth-build-$sdk-arm64"
    echo "Construyendo FluidSynth estático para $sdk..."
    cmake -S "$fluidsynth_source" -B "$fluid_build" -G Xcode \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="$sdk" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$minimum_ios" \
        -DCMAKE_MACOSX_BUNDLE=NO \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DBUILD_SHARED_LIBS=OFF \
        -Dosal=cpp11 \
        -Denable-framework=OFF \
        -Denable-libinstpatch=OFF \
        -Denable-aufile=OFF \
        -Denable-dbus=OFF \
        -Denable-ladspa=OFF \
        -Denable-midishare=OFF \
        -Denable-opensles=OFF \
        -Denable-oboe=OFF \
        -Denable-oss=OFF \
        -Denable-pipewire=OFF \
        -Denable-portaudio=OFF \
        -Denable-pulseaudio=OFF \
        -Denable-readline=OFF \
        -Denable-coreaudio=OFF \
        -Denable-coremidi=OFF \
        -Denable-sdl3=OFF \
        -Denable-threads=ON \
        -Denable-waveout=OFF \
        -Denable-network=OFF \
        -Denable-ipv6=OFF \
        -Denable-libsndfile=OFF \
        -Denable-native-dls=OFF \
        -Denable-openmp=OFF
    cmake --build "$fluid_build" --config Release --target libfluidsynth --parallel

    fluid_archive=$(find "$fluid_build" -type f -path "*/Release-$sdk/liblibfluidsynth-OBJ.a" -print)
    [ -n "$fluid_archive" ] && [ "$(printf '%s\n' "$fluid_archive" | wc -l | tr -d ' ')" -eq 1 ] || {
        echo "No se encontró un único archivo estático de FluidSynth para $sdk." >&2
        exit 9
    }

    target_tree="$artifact_root/Dependencies/build-$sdk-arm64"
    mkdir -p "$target_tree/lib" "$target_tree/include/fluidsynth"
    cp "$fluid_archive" "$target_tree/lib/libfluidsynth.a"
    rsync -a --delete "$fluidsynth_source/include/fluidsynth/" "$target_tree/include/fluidsynth/"
    cp "$fluid_build/include/fluidsynth.h" "$target_tree/include/fluidsynth.h"
    cp "$fluid_build/include/fluidsynth/version.h" "$target_tree/include/fluidsynth/version.h"
}

case "$platform" in
    all)
        build_sdk iphonesimulator iphonesimulator.make
        build_sdk iphoneos iphoneos.make
        ;;
    simulator) build_sdk iphonesimulator iphonesimulator.make ;;
    device) build_sdk iphoneos iphoneos.make ;;
esac

sanitize_requested
write_requested_manifests
verify_requested
echo "Bootstrap nativo iOS completado en $artifact_root"
