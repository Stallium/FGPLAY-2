#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
bootstrap="$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh"
artifact_root=${RPGMR_IOS_ENGINE_ARTIFACTS:-"$repo_root/.build/ios-engine"}
lock_root=${RPGMR_IOS_ENGINE_LOCK_ROOT:-"$HOME/FGplay2Work/Locks"}

sdk_name=${SDK_NAME:-${PLATFORM_NAME:-}}
case "$sdk_name" in
    iphoneos*) platform=device; sdk=iphoneos ;;
    iphonesimulator*) platform=simulator; sdk=iphonesimulator ;;
    *)
        echo "No se puede determinar el SDK iOS desde SDK_NAME/PLATFORM_NAME: $sdk_name" >&2
        exit 2
        ;;
esac

mkdir -p "$lock_root"
lock_dir="$lock_root/native-engine-$sdk.lock"
waited=0
while ! mkdir "$lock_dir" 2>/dev/null; do
    if [ -f "$lock_dir/pid" ] && ! kill -0 "$(cat "$lock_dir/pid")" 2>/dev/null; then
        rm -rf "$lock_dir"
        continue
    fi
    waited=$((waited + 1))
    [ "$waited" -le 600 ] || {
        echo "Tiempo agotado esperando la reconstrucción nativa de $sdk." >&2
        exit 3
    }
    sleep 1
done
printf '%s\n' "$$" > "$lock_dir/pid"
trap 'rm -rf "$lock_dir"' EXIT HUP INT TERM

if "$bootstrap" --platform "$platform" --verify-only; then
    exit 0
fi

echo "Los bindings nativos de $sdk están ausentes u obsoletos; reconstrucción incremental automática." >&2

tree="$artifact_root/Dependencies/build-$sdk-arm64"
incremental=1
for file in \
    "$tree/lib/libSDL2.a" \
    "$tree/lib/libopenal.a" \
    "$tree/lib/libfluidsynth.a"
do
    [ -f "$file" ] || incremental=0
done

if [ "$incremental" -eq 1 ]; then
    "$bootstrap" --platform "$platform" --bindings-only
else
    "$bootstrap" --platform "$platform"
fi

"$bootstrap" --platform "$platform" --verify-only
echo "Motor nativo $sdk sincronizado y verificado."
