#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
if [ -d "$script_dir/../../../mkxp-z-apple-mobile/binding" ]; then
    # Copia instalada en empo-app/ios/Dependencies/tools.
    default_engine=$(CDPATH= cd -- "$script_dir/../../../mkxp-z-apple-mobile" && pwd)
    default_wrapper="$script_dir/../multiruby/wrapper.cpp"
else
    default_engine="$repo_root/ThirdParty/mkxp-z-apple-mobile"
    default_wrapper="$HOME/Library/Caches/RPGMakerRunnerIOS/EngineBuild/empo-app/ios/Dependencies/multiruby/wrapper.cpp"
fi
engine=${RPGMR_MOBILE_ENGINE_ROOT:-"$default_engine"}
wrapper=${RPGMR_MULTIRUBY_WRAPPER:-"$default_wrapper"}
platform=${RPGMR_NATIVE_PLATFORM:-${SDK_NAME:-${PLATFORM_NAME:-unspecified}}}
architecture=${RPGMR_NATIVE_ARCH:-arm64}
minimum_ios=${RPGMR_IOS_DEPLOYMENT_TARGET:-${IPHONEOS_DEPLOYMENT_TARGET:-unspecified}}

case "$platform" in
    iphoneos*) platform=iphoneos ;;
    iphonesimulator*) platform=iphonesimulator ;;
    *) platform=unspecified ;;
esac

dependencies_dir=$(CDPATH= cd -- "$(dirname -- "$wrapper")/.." && pwd)
build_recipe=${RPGMR_NATIVE_BUILD_RECIPE:-"$dependencies_dir/common.make"}
platform_recipe="$dependencies_dir/$platform.make"

[ -d "$engine/binding" ] || {
    echo "native-binding-fingerprint: falta $engine/binding" >&2
    exit 1
}
[ -f "$wrapper" ] || {
    echo "native-binding-fingerprint: falta $wrapper" >&2
    exit 1
}

source_list=$(
    cd "$engine"
    {
        for directory in \
            binding \
            src \
            src/perspective \
            shader \
            cmake \
            scripts/preload \
            scripts/postload \
            assets
        do
            [ -d "$directory" ] || continue
            find "$directory" -type f \( \
                -name '*.c' -o -name '*.cc' -o -name '*.cpp' -o -name '*.cxx' -o \
                -name '*.m' -o -name '*.mm' -o \
                -name '*.h' -o -name '*.hh' -o -name '*.hpp' -o -name '*.hxx' -o \
                -name '*.inc' -o -name '*.inl' -o \
                -name '*.metal' -o -name '*.glsl' -o \
                -name '*.vert' -o -name '*.frag' -o -name '*.hlsl' \
                -o -name '*.rb' -o -name '*.json' -o -name '*.txt' \
                -o -name '*.png' -o -name '*.ttf' \
            \) -print
        done
        for relative in CMakeLists.txt meson.build meson_options.txt config.h.in; do
            [ -f "$relative" ] && printf '%s\n' "$relative"
        done
    } | LC_ALL=C sort -u
)

source_count=$(printf '%s\n' "$source_list" | sed '/^$/d' | wc -l | tr -d ' ')
[ "$source_count" -ge 20 ] || {
    echo "native-binding-fingerprint: sólo se encontraron $source_count fuentes" >&2
    exit 1
}

{
    digest=$(shasum -a 256 "$0" | awk '{print $1}')
    printf '%s  contract/native-binding-fingerprint.sh\n' "$digest"
    printf '%s\n' "$source_list" | while IFS= read -r relative; do
        [ -n "$relative" ] || continue
        digest=$(shasum -a 256 "$engine/$relative" | awk '{print $1}')
        printf '%s  engine/%s\n' "$digest" "$relative"
    done
    digest=$(shasum -a 256 "$wrapper" | awk '{print $1}')
    printf '%s  multiruby/wrapper.cpp\n' "$digest"
    if [ -f "$build_recipe" ]; then
        digest=$(shasum -a 256 "$build_recipe" | awk '{print $1}')
        printf '%s  build/common.make\n' "$digest"
    else
        printf '%s\n' 'unavailable  build/common.make'
    fi
    if [ -f "$platform_recipe" ]; then
        digest=$(shasum -a 256 "$platform_recipe" | awk '{print $1}')
        printf '%s  build/platform.make\n' "$digest"
    else
        printf '%s\n' 'unavailable  build/platform.make'
    fi
    printf 'platform=%s\n' "$platform"
    printf 'architecture=%s\n' "$architecture"
    printf 'minimum-ios=%s\n' "$minimum_ios"
    if [ "$platform" != unspecified ] && command -v xcrun >/dev/null 2>&1; then
        compiler=$(xcrun --sdk "$platform" -f clang++ 2>/dev/null || true)
        if [ -n "$compiler" ] && [ -x "$compiler" ]; then
            printf 'compiler-path=%s\n' "$compiler"
            "$compiler" --version 2>/dev/null |
                sed -n '1,2p' |
                sed 's/^/compiler-version=/'
        else
            printf '%s\n' 'compiler=unavailable'
        fi
        sdk_version=$(xcrun --sdk "$platform" --show-sdk-version 2>/dev/null || true)
        sdk_build=$(xcrun --sdk "$platform" --show-sdk-build-version 2>/dev/null || true)
        printf 'sdk-version=%s\n' "${sdk_version:-unavailable}"
        printf 'sdk-build=%s\n' "${sdk_build:-unavailable}"
    else
        printf '%s\n' 'toolchain=unavailable'
    fi
} | shasum -a 256 | awk '{print $1}'
