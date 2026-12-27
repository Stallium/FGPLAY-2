#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
patch_file="$repo_root/Patches/SDL2-iOS-keyboard.patch"
bootstrap_file="$repo_root/Scripts/ios-engine/bootstrap-native-deps.sh"
platform_compat_file="$repo_root/ThirdParty/mkxp-z-apple-mobile/scripts/preload/platform_compat.rb"
app_bridge_file="$repo_root/ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
event_thread_file="$repo_root/ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
input_binding_file="$repo_root/ThirdParty/mkxp-z-apple-mobile/binding/input-binding.cpp"
binding_util_file="$repo_root/ThirdParty/mkxp-z-apple-mobile/binding/binding-util.h"
ios_app_sources="$repo_root/Sources/IOSApp"
ios_runtime_sources="$repo_root/Sources/IOSRuntimeKit"
sdl_base="d3ac4c3742a405e719071fc4f5a7ba8a125c76a1"
sdl_source=""
empo_root=""

usage() {
    cat <<'EOF'
Uso: Scripts/ios-engine/test-sdl2-keyboard-patch.sh [--source /ruta/a/SDL] [--empo-root /ruta/a/empo-app]

Sin --source ejecuta las comprobaciones estáticas. Con --source crea un
worktree temporal de la base SDL2 fijada, comprueba git apply --check, aplica
el parche y valida los blobs resultantes sin modificar el checkout indicado.
--empo-root añade primero el parche iOS propio de empo-app para verificar la
composición exacta que usa el Makefile real.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --source)
            [ "$#" -ge 2 ] || { echo "Falta el valor de --source" >&2; exit 2; }
            sdl_source=$2
            shift 2
            ;;
        --empo-root)
            [ "$#" -ge 2 ] || { echo "Falta el valor de --empo-root" >&2; exit 2; }
            empo_root=$2
            shift 2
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

assert_contains() {
    file=$1
    needle=$2
    grep -Fq -- "$needle" "$file" || {
        echo "Falta el contrato '$needle' en $file" >&2
        exit 3
    }
}

assert_not_contains() {
    file=$1
    needle=$2
    if grep -Fq -- "$needle" "$file"; then
        echo "El contrato obsoleto '$needle' sigue presente en $file" >&2
        exit 3
    fi
}

[ -s "$patch_file" ] || { echo "Falta $patch_file" >&2; exit 3; }
assert_contains "$bootstrap_file" 'empo_keyboard_patch_base="ee52f743e514f76e02995b7903fc70b8a592b5fe"'
assert_contains "$bootstrap_file" 'sdl_keyboard_patch_base="d3ac4c3742a405e719071fc4f5a7ba8a125c76a1"'
assert_contains "$bootstrap_file" 'sdl_keyboard_plan_reference="86a636852bde164ced70701aa0de91db8f39cb66"'
assert_contains "$bootstrap_file" 'sdl_keyboard_state_upstream="030bb7282a8c93caf15fd023e02de888def7f582"'
assert_contains "$bootstrap_file" 'sdl_keyboard_virtual_upstream="38c63afd64450cab8166485c7f93f2cf6c0fa038"'
assert_contains "$bootstrap_file" 'apply --reverse --check "$sdl_keyboard_patch"'
assert_contains "$bootstrap_file" 'verify_sdl_keyboard_patch_tree'
assert_contains "$bootstrap_file" 'verify_mobile_engine_contracts'
assert_contains "$bootstrap_file" 'Contratos iOS del motor presentes en el checkout móvil local'
assert_contains "$bootstrap_file" 'sdl2/rpgmr-ios-keyboard.patch'
assert_contains "$bootstrap_file" '$(PATCHES)/sdl2/empo-ios.patch $(PATCHES)/sdl2/rpgmr-ios-keyboard.patch'
assert_contains "$bootstrap_file" " _SDL_SendVirtualKeyboardKey\$"
assert_contains "$bootstrap_file" 'cd "$source_root/ios/Dependencies"'
assert_contains "$bootstrap_file" 'if [ -L "$source_root/mkxp-z-apple-mobile" ]; then'
assert_contains "$bootstrap_file" 'sanitize_vendored_debug_maps()'
assert_contains "$bootstrap_file" 'xcrun strip -S "$file"'
assert_contains "$bootstrap_file" '"$angle/lib/libANGLE_static.a"'
assert_contains "$bootstrap_file" 'sync_angle()'
assert_contains "$bootstrap_file" 'simulator) sync_angle iphonesimulator'
assert_contains "$bootstrap_file" 'device) sync_angle iphoneos'
assert_contains "$bootstrap_file" 'binding_warnflags=-Wno-compound-token-split-by-macro'
assert_contains "$bootstrap_file" "grep -c 'binding_warnflags=; case'"

assert_contains "$patch_file" '+    obligateForBackspace = @" ";'
assert_not_contains "$patch_file" '+    obligateForBackspace = @"                                                                ";'
assert_contains "$patch_file" 'UITextSpellCheckingTypeNo'
assert_contains "$patch_file" 'UITextSmartQuotesTypeNo'
assert_contains "$patch_file" 'UITextSmartDashesTypeNo'
assert_contains "$patch_file" 'UITextSmartInsertDeleteTypeNo'
assert_contains "$patch_file" 'UITextInlinePredictionTypeNo'
assert_contains "$patch_file" 'textField.inputAssistantItem.leadingBarButtonGroups = @[];'
assert_contains "$patch_file" 'textField.inputAssistantItem.trailingBarButtonGroups = @[];'
assert_contains "$patch_file" 'UIKeyboardDidShowNotification'
assert_contains "$patch_file" 'UIKeyboardDidHideNotification'
assert_contains "$patch_file" 'UIKitKeyboardPresentationState'
assert_contains "$patch_file" 'keyboardDesiredVisible'
assert_contains "$patch_file" 'reconcileKeyboardPresentation'
assert_contains "$patch_file" 'scheduleKeyboardReconciliation'
assert_contains "$patch_file" 'UIApplicationWillResignActiveNotification'
assert_contains "$patch_file" 'UIApplicationDidBecomeActiveNotification'
assert_contains "$patch_file" 'UISceneWillDeactivateNotification'
assert_contains "$patch_file" 'UISceneDidActivateNotification'
assert_contains "$patch_file" 'UIWindowDidResignKeyNotification'
assert_contains "$patch_file" 'UIWindowDidBecomeKeyNotification'
assert_contains "$patch_file" 'keyboardReconcileGeneration'
assert_contains "$patch_file" 'keyboardReconcileAttempts'
assert_contains "$patch_file" 'keyboardReconciliationPending'
assert_contains "$patch_file" 'keyboardLifecycleGeneration'
assert_contains "$patch_file" 'keyboardLifecycleReconciliationPending'
assert_contains "$patch_file" 'scheduleLifecycleKeyboardReconciliation'
assert_contains "$patch_file" 'textInputResponderGeneration'
assert_contains "$patch_file" 'textInputResponderNeedsRebuild'
assert_contains "$patch_file" 'invalidateTextInputResponder'
assert_contains "$patch_file" 'rebuildTextInputResponderIfNeeded'
assert_contains "$patch_file" 'static const NSUInteger maximumAttempts = 6;'
assert_contains "$patch_file" 'keyboardReconcileAttempts >= maximumAttempts'
assert_contains "$patch_file" 'if (keyboardDesiredVisible) {'
assert_contains "$patch_file" 'if (!keyboardDesiredVisible) {'
assert_contains "$patch_file" 'if (![textField becomeFirstResponder]) {'
assert_contains "$patch_file" 'canPresentTextInputResponder'
assert_contains "$patch_file" 'object:textField'
assert_contains "$patch_file" 'textField.selectedTextRange ='
assert_contains "$patch_file" 'string.length == 0 && range.length > 0'
assert_contains "$patch_file" 'return NO;'
assert_contains "$patch_file" '[self rebuildTextInputResponderIfNeeded];'
assert_contains "$patch_file" '[self invalidateTextInputResponder];'
assert_contains "$patch_file" 'invalidateTextInputResponderPreservingKeyboardMetrics'
assert_contains "$patch_file" 'notification.object != textField'
assert_not_contains "$patch_file" '+        SDL_StartTextInput();'
assert_not_contains "$patch_file" '+        SDL_StopTextInput();'
assert_contains "$patch_file" 'textField.markedTextRange == nil'
assert_contains "$patch_file" 'Keep the hidden field bounded after every committed edit.'
assert_contains "$patch_file" 'textField.text = obligateForBackspace;'
assert_not_contains "$patch_file" 'textField.text.length == 0'
assert_contains "$patch_file" 'SDL_SendVirtualKeyboardKey(SDL_PRESSED, SDL_SCANCODE_BACKSPACE)'
assert_contains "$patch_file" 'keyboard->hardware_timestamp + 250'
assert_contains "$patch_file" 'UIKit_KeyboardPerformOnMainThread'
assert_contains "$patch_file" 'dispatch_sync(dispatch_get_main_queue(), operation)'
assert_not_contains "$platform_compat_file" 'pbTryString normalized:'
assert_contains "$platform_compat_file" 'pbTryString casefold hit:'
assert_contains "$app_bridge_file" 'os_signpost_enabled(textInputSignpostLog())'
assert_contains "$app_bridge_file" '"TextInputOpen"'
assert_contains "$app_bridge_file" '"TextInputClose"'
assert_contains "$patch_file" '"UIKitTextCallback"'
assert_contains "$app_bridge_file" '"NativeTextInjectionCallback"'
assert_contains "$app_bridge_file" '"SDLTextInputEvent"'
assert_contains "$app_bridge_file" '"RubyTextConsume"'
assert_contains "$app_bridge_file" '"InputGetsConsume"'
assert_contains "$app_bridge_file" '"RubyTextMutation"'
assert_contains "$app_bridge_file" '"TextInputFirstReflectedFrame"'
assert_contains "$app_bridge_file" '"ios_text_input_session_v3;"'
assert_not_contains "$app_bridge_file" 's_textInputNeedsFirstEditTimingReset'
assert_contains "$app_bridge_file" 's_gameTextInputIntent.exchange(desired'
assert_contains "$app_bridge_file" 'if (desired && !wasActive)'
assert_contains "$app_bridge_file" 'Always forward repeated show requests.'
assert_contains "$app_bridge_file" 'pending_chars=%{public}u pending_backspaces=%{public}u age_us=%{public}llu'
assert_contains "$app_bridge_file" 'chars=%{public}u backspaces=%{public}u returned_bytes=%{public}u latency_us=%{public}llu'
assert_contains "$event_thread_file" 'SDL_utf8strlen(event.text.text)'
assert_contains "$event_thread_file" 'mkxp_recordTextInputEdit(0, 1)'
assert_contains "$event_thread_file" 'bool textInputModeActive = false;'
assert_contains "$event_thread_file" 'const bool show = mkxp_resolveTextInputVisibility(event.user.code);'
assert_contains "$event_thread_file" 'if (event.user.code && !textInputModeActive)'
assert_contains "$event_thread_file" 'else if (!event.user.code)'
assert_contains "$event_thread_file" 'textInputModeActive = event.user.code != 0;'
# Execute the actual dispatch and visibility/callback bodies with SDL doubles.
# Repeated intent must retain queued Unicode, refresh UIKit, and not advance
# the session boundary; a manual hide must not turn off the game's consumer.
python3 "$repo_root/Scripts/ios-engine/test-text-input-request-dispatch.py"
assert_contains "$input_binding_file" 'mkxp_recordTextInputConsumed(returnedByteCount)'
assert_contains "$binding_util_file" 'static_cast<long>(strlen(type.wrap_struct_name))'
assert_not_contains "$binding_util_file" 'rb_intern(type.wrap_struct_name)'
assert_not_contains "$app_bridge_file" 'typed_text='
assert_not_contains "$app_bridge_file" 'text_content='

# SDL/UIKit es el propietario único del UITextField oculto. La capa Swift puede
# conservar la API C de compatibilidad, pero no debe crear otro editor nativo.
for swift_source_root in "$ios_app_sources" "$ios_runtime_sources"; do
    [ -d "$swift_source_root" ] || continue
    if grep -R -n --include='*.swift' -- 'UITextField' "$swift_source_root"; then
        echo "Swift no puede crear ni referenciar UITextField fuera de SDL/UIKit." >&2
        exit 3
    fi
done

echo "Contratos estáticos del parche SDL2 iOS: OK"

[ -n "$sdl_source" ] || exit 0
git -C "$sdl_source" rev-parse --git-dir >/dev/null 2>&1 || {
    echo "$sdl_source no es un checkout Git de SDL." >&2
    exit 4
}
git -C "$sdl_source" cat-file -e "$sdl_base^{commit}" || {
    echo "El checkout SDL no contiene la base $sdl_base." >&2
    exit 4
}

temporary_root=$(mktemp -d "${TMPDIR:-/tmp}/rpgmr-sdl-keyboard.XXXXXX")
worktree="$temporary_root/SDL"
cleanup() {
    git -C "$sdl_source" worktree remove --force "$worktree" >/dev/null 2>&1 || true
    rmdir "$temporary_root" >/dev/null 2>&1 || true
}
trap cleanup EXIT HUP INT TERM

git -C "$sdl_source" worktree add --quiet --detach "$worktree" "$sdl_base"
if [ -n "$empo_root" ]; then
    empo_patch="$empo_root/ios/Dependencies/sdl2/empo-ios.patch"
    [ -f "$empo_patch" ] || { echo "Falta $empo_patch" >&2; exit 4; }
    git -C "$worktree" apply --check "$empo_patch"
    git -C "$worktree" apply "$empo_patch"
fi
git -C "$worktree" apply --check "$patch_file"
git -C "$worktree" apply "$patch_file"
git -C "$worktree" apply --reverse --check "$patch_file"
git -C "$worktree" diff --check

expected_paths=$(printf '%s\n' \
    "src/events/SDL_keyboard.c" \
    "src/events/SDL_keyboard_c.h" \
    "src/video/uikit/SDL_uikitmodes.m" \
    "src/video/uikit/SDL_uikitviewcontroller.m")
actual_paths=$(
    git -C "$worktree" diff --name-only -- \
        src/events/SDL_keyboard.c \
        src/events/SDL_keyboard_c.h \
        src/video/uikit/SDL_uikitmodes.m \
        src/video/uikit/SDL_uikitviewcontroller.m | LC_ALL=C sort -u
)
[ "$actual_paths" = "$expected_paths" ] || {
    echo "El parche modifica una lista de archivos inesperada:" >&2
    printf '%s\n' "$actual_paths" >&2
    exit 5
}

[ "$(git -C "$worktree" hash-object src/events/SDL_keyboard.c)" = "5a14f85bf8a1877f34a6fd547bef6dcc14e05717" ]
[ "$(git -C "$worktree" hash-object src/events/SDL_keyboard_c.h)" = "16a5fad2e0e7229b8a89b4b7bc1eef3d55312b92" ]
[ "$(git -C "$worktree" hash-object src/video/uikit/SDL_uikitviewcontroller.m)" = "2024ef4aefa96a7b93007f6ea6cdb21f845984c3" ]
[ "$(git -C "$worktree" hash-object src/video/uikit/SDL_uikitmodes.m)" = "7530c4748543fb72697bdce9a87a6f3d2ec29763" ]
# A resized iPadOS 26 window disconnects its old UIScreen: the display's
# driverdata must be cleared after CFRelease, or SDL_DelVideoDisplay frees it
# a second time.
assert_contains "$worktree/src/video/uikit/SDL_uikitmodes.m" '_this->displays[i].driverdata = NULL;'

uikit_controller="$worktree/src/video/uikit/SDL_uikitviewcontroller.m"
assert_not_contains "$uikit_controller" 'textField.text.length == 0'
if ! perl -0ne 'exit(/if \(textField\.markedTextRange == nil\).*?SDL_SendKeyboardText.*?resettingTextField = YES;.*?textField\.text = obligateForBackspace;.*?committedText = textField\.text;.*?resettingTextField = NO;/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "El UITextField oculto no se resetea tras cada commit sin marked text." >&2
    exit 5
fi

# La intención de SDL y la presentación UIKit son estados independientes. Una
# petición anterior al window attach debe sobrevivir a setView, rotación y
# foreground; las notificaciones nunca pueden iniciar/detener SDL recursivamente.
assert_contains "$uikit_controller" 'BOOL keyboardDesiredVisible;'
assert_contains "$uikit_controller" 'UIKitKeyboardPresentationState keyboardPresentationState;'
assert_contains "$uikit_controller" '[self reconcileKeyboardPresentation];'
assert_contains "$uikit_controller" 'UIApplicationWillResignActiveNotification'
assert_contains "$uikit_controller" 'UIApplicationDidBecomeActiveNotification'
assert_contains "$uikit_controller" 'UISceneWillDeactivateNotification'
assert_contains "$uikit_controller" 'UISceneDidActivateNotification'
assert_contains "$uikit_controller" 'UIWindowDidResignKeyNotification'
assert_contains "$uikit_controller" 'UIWindowDidBecomeKeyNotification'
assert_contains "$uikit_controller" 'notificationTargetsCurrentScene:'
assert_contains "$uikit_controller" 'static const NSUInteger maximumAttempts = 6;'
assert_contains "$uikit_controller" 'keyboardReconciliationPending ||'
assert_contains "$uikit_controller" 'keyboardReconcileAttempts >= maximumAttempts'
assert_contains "$uikit_controller" '++keyboardReconcileAttempts;'
assert_contains "$uikit_controller" 'NSUInteger keyboardLifecycleGeneration;'
assert_contains "$uikit_controller" 'BOOL keyboardLifecycleReconciliationPending;'
assert_contains "$uikit_controller" '- (void)scheduleLifecycleKeyboardReconciliation'
assert_contains "$uikit_controller" 'NSUInteger textInputResponderGeneration;'
assert_contains "$uikit_controller" 'BOOL textInputResponderNeedsRebuild;'
assert_contains "$uikit_controller" 'BOOL textInputRefreshPending;'
assert_contains "$uikit_controller" 'BOOL textInputRefreshHandledForBurst;'
assert_contains "$uikit_controller" 'NSUInteger textInputRefreshDeferralAttempts;'
assert_contains "$uikit_controller" '- (void)invalidateTextInputResponder'
assert_contains "$uikit_controller" '- (void)rebuildTextInputResponderIfNeeded'
assert_contains "$uikit_controller" '- (void)scheduleTextInputResponderRefresh'
assert_contains "$uikit_controller" '- (void)performTextInputResponderRefresh:'
assert_contains "$uikit_controller" '- (void)cancelTextInputResponderRefresh'
assert_contains "$uikit_controller" '- (BOOL)canPresentTextInputResponder'
assert_contains "$uikit_controller" 'static const CFTimeInterval burstQuietInterval = 0.25;'
assert_contains "$uikit_controller" 'static const NSUInteger maximumCompositionDeferrals = 25;'
assert_contains "$uikit_controller" 'if (textField.markedTextRange != nil) {'
assert_contains "$uikit_controller" 'Renew at most once per request burst.'
assert_contains "$uikit_controller" 'responderGeneration != self->textInputResponderGeneration'
assert_contains "$uikit_controller" 'if (keyboardDesiredVisible) {'
assert_contains "$uikit_controller" 'if (!keyboardDesiredVisible) {'
assert_contains "$uikit_controller" 'textField.inlinePredictionType = UITextInlinePredictionTypeNo;'
assert_contains "$uikit_controller" 'textField.inputAssistantItem.leadingBarButtonGroups = @[];'
assert_contains "$uikit_controller" 'textField.inputAssistantItem.trailingBarButtonGroups = @[];'
assert_contains "$uikit_controller" 'if (![self canPresentTextInputResponder]) {'
assert_contains "$uikit_controller" 'UIApplicationStateActive'
assert_contains "$uikit_controller" 'keyboardDesiredVisible = NO;'
assert_contains "$uikit_controller" 'object:textField'
assert_contains "$uikit_controller" 'textField.selectedTextRange ='
assert_contains "$uikit_controller" 'string.length == 0 && range.length > 0'
assert_contains "$uikit_controller" 'keyboardDesiredVisible && textField.isFirstResponder'
assert_contains "$uikit_controller" 'notification.object != textField'
if ! perl -0ne 'exit(/if \(keyboardDesiredVisible\) \{.*?\[self scheduleTextInputResponderRefresh\];.*?return;/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "showKeyboard repetido no programa la renovación RTI coalescida." >&2
    exit 5
fi
if ! perl -0ne 'exit(/scheduleTextInputResponderRefresh.*?textInputRefreshPending \|\| textInputRefreshHandledForBurst.*?dispatch_after.*?performTextInputResponderRefresh/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "La renovación RTI repetida no está coalescida por ráfaga." >&2
    exit 5
fi
if ! perl -0ne 'exit(/performTextInputResponderRefresh:.*?canPresentTextInputResponder.*?textField\.markedTextRange != nil.*?maximumCompositionDeferrals.*?invalidateTextInputResponderPreservingKeyboardMetrics:YES.*?rebuildTextInputResponderIfNeeded.*?reconcileKeyboardPresentation/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "La renovación RTI no protege composición, lifecycle y publicación atómica." >&2
    exit 5
fi
if ! perl -0ne 'exit(/sceneWillDeactivate:.*?cancelTextInputResponderRefresh.*?invalidateTextInputResponder/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "La desactivación de escena no cancela el refresh RTI." >&2
    exit 5
fi
if ! perl -0ne 'exit(/windowDidResignKey:.*?cancelTextInputResponderRefresh.*?invalidateTextInputResponder/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "La pérdida de ventana clave no cancela el refresh RTI." >&2
    exit 5
fi
if ! perl -0ne 'exit(/viewWillTransitionToSize:.*?cancelTextInputResponderRefresh.*?rotatingOrientation = YES/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "La rotación no cancela el refresh RTI." >&2
    exit 5
fi
if ! perl -0ne 'exit(/applicationWillResignActive:.*?\[self invalidateTextInputResponder\];/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "El lifecycle inactivo no invalida el responder RTI." >&2
    exit 5
fi
if ! perl -0ne 'exit(/applicationDidBecomeActive:.*?\[self scheduleLifecycleKeyboardReconciliation\];/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "El foreground no coalesce la reconciliación RTI." >&2
    exit 5
fi
if perl -0ne 'exit(/- \(void\)keyboardDidHide:(?:(?!- \(void\)textFieldTextDidChange:).)*resignFirstResponder/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "keyboardDidHide todavía destruye la sesión RTI solicitada." >&2
    exit 5
fi
if perl -0ne 'exit(/- \(void\)keyboardWillShow:(?:(?!- \(void\)keyboardDidShow:).)*SDL_StartTextInput\(\)/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "keyboardWillShow todavía inicia SDL recursivamente." >&2
    exit 5
fi
if perl -0ne 'exit(/- \(void\)keyboardWillHide:(?:(?!- \(void\)keyboardDidHide:).)*SDL_StopTextInput\(\)/s ? 0 : 1)' \
    "$uikit_controller"
then
    echo "keyboardWillHide todavía detiene SDL recursivamente." >&2
    exit 5
fi

echo "Aplicación reproducible sobre SDL2 $sdl_base: OK"
