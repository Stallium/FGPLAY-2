#include "RPGMRNativeBridge.h"
#include "../../../ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h"

#include <stddef.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <mach/mach.h>
#include <sys/resource.h>

_Static_assert(sizeof(bool) == 1, "app_bridge.h requires one-byte C bool");
_Static_assert(sizeof(MKXPRubyVersion) == sizeof(int32_t),
               "MKXPRubyVersion ABI changed");
_Static_assert(sizeof(MKXPSyntaxTransformMode) == sizeof(int32_t),
               "MKXPSyntaxTransformMode ABI changed");
_Static_assert(sizeof(MKXPScreenFit) == sizeof(int32_t),
               "MKXPScreenFit ABI changed");
_Static_assert(sizeof(MKXPVerticalAlignment) == sizeof(int32_t),
               "MKXPVerticalAlignment ABI changed");

/*
 * Resolve from the already-loaded image instead of declaring undefined weak
 * imports. iOS' linker still rejects a weak import when no dylib in the link
 * graph advertises that symbol. dlsym(RTLD_DEFAULT, ...) gives the desired
 * behavior for both stages: a completely standalone foundation framework, and
 * a final image containing app_bridge.cpp. Resolution happens once because
 * the iOS engine link graph cannot change after process launch.
 */
typedef struct RPGMREngineSymbols {
    bool (*adoptCallbackContext)(void *, RPGMRNativeVoidCallback);
    void (*retireCallbackContext)(void *);
    bool (*canStartAnotherSession)(void);
    void (*setMagnifier)(bool, float, float, float, float, float, float, int);
    void (*setScreenFit)(MKXPScreenFit);
    void (*notifyMemoryPressure)(void);
    void (*resetSessionState)(void);
    void (*applySessionConfig)(const MKXPSessionConfig *);
    void (*setGamePath)(const char *);
    void (*setDebugLogPath)(const char *);
    int (*debugLogEnabled)(void);
    void (*requestPause)(void);
    void (*requestResume)(void);
    void (*requestPausedFrameCapture)(void);
    void (*cancelPausedFrameCapture)(void);
    bool (*getSnapshotSize)(int *, int *);
    bool (*copySnapshotRGBA)(unsigned char *, int, int *, int *);
    void (*requestAudioRecovery)(void);
    uint64_t (*requestPresentationState)(bool);
    int (*applyPresentationState)(uint64_t);
    bool (*beginSurfaceMutation)(void);
    void (*endSurfaceMutation)(void);
    void (*requestFrameTimingReset)(void);
    void (*requestTerminate)(void);
    void (*confirmSurfaceDetached)(void);
    void (*injectKeyEvent)(int, int);
    void (*setDirectPointerEnabled)(bool);
    bool (*injectPointerEvent)(int, float, float, uint64_t);
    void (*cancelPointerEvent)(void);
    void (*invalidatePointerInputForSurfaceMutation)(void);
    void (*pushTextInput)(const char *);
    void (*setSafeAreaInsets)(float, float, float, float);
    void (*updateEmbeddedSurfaceMetrics)(double, double, double,
                                         double, double, double, double,
                                         uint64_t);
    uint64_t (*getGraphicsMetricsAppliedGeneration)(void);
    void *(*getSDLUIKitWindow)(void);
    int (*isGameReady)(void);
    int (*isEngineTerminated)(void);
    int (*didEngineExitCleanly)(void);
    int (*isEngineHung)(void);
    bool (*isPaused)(void);
    const char * (*getFrameTimingSnapshot)(void);
    void (*setFrameDiagnosticsEnabled)(int);
    void (*setRuntimeDiagnosticContext)(const char *);
    void (*setRuntimeEnvironment)(int, int);
    void (*updateDisplayTiming)(double, double, int);
    int (*isTextInputActive)(void);
    void (*requestKeyboardVisibility)(int);
    void (*setKeyboardPresented)(int);
    int (*isKeyboardPresented)(void);
    double (*getAverageFPS)(void);
    int (*getRGSSVersion)(void);
    int (*getSupportedRGSSVersionMask)(void);
    const char *(*getRubyVersion)(void);
    const char *(*getANGLEVersion)(void);
    const char *(*getMetalDeviceName)(void);
    const char *(*getActualEngineVersion)(void);
    const char *(*getPresentedEngineVersion)(void);
    const char *(*getActiveBindingSourceRevision)(void);
    const char *(*getActiveBindingSourceFingerprint)(void);
    const char *(*getActiveBindingCapabilities)(void);
    const char *(*getHostCapabilities)(void);
    bool (*isRuntimeConfigurationAttestationReady)(void);
    uint32_t (*getRuntimeConfigurationAttestationSchemaVersion)(void);
    uint64_t (*getRuntimeConfigurationAttestationGeneration)(void);
    bool (*isRuntimeConfigurationAttestationCertifiable)(void);
    const char *(*getRuntimeConfigurationAttestation)(void);
    void (*setShowViewportBounds)(bool);
    void (*setRuntimeTimeScaleMillis)(int);
    int (*getRuntimeTimeScaleMillis)(void);
    void (*signalErrorDismissed)(void);
    void (*signalInfoDismissed)(void);
    void (*setEngineTerminatedCallback)(RPGMRNativeVoidCallback, void *);
    void (*setEngineTeardownCompletedCallback)(RPGMRNativeVoidCallback, void *);
    void (*setEngineTeardownProgressCallback)(RPGMRNativeTeardownProgressCallback,
                                              void *);
    void (*setSurfaceDetachmentRequestedCallback)(RPGMRNativeVoidCallback,
                                                  void *);
    void (*setGameRectChangedCallback)(RPGMRNativeGameRectCallback, void *);
    void (*setKeyEventCallback)(RPGMRNativeKeyCallback, void *);
    void (*setTextInputModeCallback)(RPGMRNativeFlagCallback, void *);
    void (*setErrorMessageCallback)(RPGMRNativeMessageCallback, void *);
    void (*setInfoMessageCallback)(RPGMRNativeMessageCallback, void *);
    void (*setPausedCallback)(RPGMRNativeVoidCallback, void *);
    void (*setResumedCallback)(RPGMRNativeVoidCallback, void *);
    void (*setAudioRecoveryFailedCallback)(RPGMRNativeMessageCallback, void *);
    void (*setFrameRenderedCallback)(RPGMRNativeVoidCallback, void *);
    void (*setNetworkConsentCallback)(RPGMRNativeMessageCallback, void *);
    void (*answerNetworkConsent)(int);
    double (*getSecondsSinceLastFrame)(void);
    int (*isWaitingForNetwork)(void);
    void (*cancelNetworkWaits)(void);
} RPGMREngineSymbols;

static RPGMREngineSymbols s_engine_symbols;
static pthread_once_t s_engine_symbols_once = PTHREAD_ONCE_INIT;

#define RPGMR_LOAD(field, symbol) \
    s_engine_symbols.field = (__typeof__(s_engine_symbols.field))dlsym( \
        RTLD_DEFAULT, #symbol)

static void rpgmr_load_engine_symbols(void) {
    RPGMR_LOAD(resetSessionState, mkxp_resetSessionState);
    RPGMR_LOAD(applySessionConfig, mkxp_applySessionConfig);
    RPGMR_LOAD(setGamePath, mkxp_setGamePath);
    RPGMR_LOAD(setDebugLogPath, mkxp_setDebugLogPath);
    RPGMR_LOAD(debugLogEnabled, mkxp_debugLogEnabled);
    RPGMR_LOAD(requestPause, mkxp_requestPause);
    RPGMR_LOAD(requestResume, mkxp_requestResume);
    RPGMR_LOAD(requestPausedFrameCapture, mkxp_requestPausedFrameCapture);
    RPGMR_LOAD(cancelPausedFrameCapture, mkxp_cancelPausedFrameCapture);
    RPGMR_LOAD(getSnapshotSize, mkxp_getSnapshotSize);
    RPGMR_LOAD(copySnapshotRGBA, mkxp_copySnapshotRGBA);
    RPGMR_LOAD(requestAudioRecovery, mkxp_requestAudioRecovery);
    RPGMR_LOAD(requestPresentationState, mkxp_requestPresentationState);
    RPGMR_LOAD(applyPresentationState, mkxp_applyPresentationState);
    RPGMR_LOAD(beginSurfaceMutation, mkxp_beginSurfaceMutation);
    RPGMR_LOAD(endSurfaceMutation, mkxp_endSurfaceMutation);
    RPGMR_LOAD(requestFrameTimingReset, mkxp_requestFrameTimingReset);
    RPGMR_LOAD(requestTerminate, mkxp_requestTerminate);
    RPGMR_LOAD(confirmSurfaceDetached, mkxp_confirmSurfaceDetached);
    RPGMR_LOAD(injectKeyEvent, mkxp_injectKeyEvent);
    RPGMR_LOAD(setDirectPointerEnabled, mkxp_setDirectPointerEnabled);
    RPGMR_LOAD(injectPointerEvent, mkxp_injectPointerEvent);
    RPGMR_LOAD(cancelPointerEvent, mkxp_cancelPointerEvent);
    RPGMR_LOAD(invalidatePointerInputForSurfaceMutation,
               mkxp_invalidatePointerInputForSurfaceMutation);
    RPGMR_LOAD(pushTextInput, mkxp_pushTextInput);
    RPGMR_LOAD(setSafeAreaInsets, mkxp_setSafeAreaInsets);
    RPGMR_LOAD(updateEmbeddedSurfaceMetrics,
               mkxp_updateEmbeddedSurfaceMetrics);
    RPGMR_LOAD(getGraphicsMetricsAppliedGeneration,
               mkxp_getGraphicsMetricsAppliedGeneration);
    RPGMR_LOAD(getSDLUIKitWindow, mkxp_getSDLUIKitWindow);
    RPGMR_LOAD(isGameReady, mkxp_isGameReady);
    RPGMR_LOAD(isEngineTerminated, mkxp_isEngineTerminated);
    RPGMR_LOAD(didEngineExitCleanly, mkxp_didEngineExitCleanly);
    RPGMR_LOAD(isEngineHung, mkxp_isEngineHung);
    RPGMR_LOAD(isPaused, mkxp_isPaused);
    RPGMR_LOAD(getFrameTimingSnapshot, mkxp_getFrameTimingSnapshot);
    RPGMR_LOAD(setFrameDiagnosticsEnabled, mkxp_setFrameDiagnosticsEnabled);
    RPGMR_LOAD(setRuntimeDiagnosticContext, mkxp_setRuntimeDiagnosticContext);
    RPGMR_LOAD(setRuntimeEnvironment, mkxp_setRuntimeEnvironment);
    RPGMR_LOAD(updateDisplayTiming, mkxp_updateDisplayTiming);
    RPGMR_LOAD(isTextInputActive, mkxp_isTextInputActive);
    RPGMR_LOAD(requestKeyboardVisibility, mkxp_requestKeyboardVisibility);
    RPGMR_LOAD(setKeyboardPresented, mkxp_setKeyboardPresented);
    RPGMR_LOAD(isKeyboardPresented, mkxp_isKeyboardPresented);
    RPGMR_LOAD(getAverageFPS, mkxp_getAverageFPS);
    RPGMR_LOAD(getRGSSVersion, mkxp_getRGSSVersion);
    RPGMR_LOAD(getSupportedRGSSVersionMask, mkxp_getSupportedRGSSVersionMask);
    RPGMR_LOAD(getRubyVersion, mkxp_getRubyVersion);
    RPGMR_LOAD(getANGLEVersion, mkxp_getANGLEVersion);
    RPGMR_LOAD(getMetalDeviceName, mkxp_getMetalDeviceName);
    RPGMR_LOAD(getActualEngineVersion, mkxp_getActualEngineVersion);
    RPGMR_LOAD(getPresentedEngineVersion, mkxp_getPresentedEngineVersion);
    RPGMR_LOAD(getActiveBindingSourceRevision,
               mkxp_getActiveBindingSourceRevision);
    RPGMR_LOAD(getActiveBindingSourceFingerprint,
               mkxp_getActiveBindingSourceFingerprint);
    RPGMR_LOAD(getActiveBindingCapabilities, mkxp_getActiveBindingCapabilities);
    RPGMR_LOAD(getHostCapabilities, mkxp_getHostCapabilities);
    RPGMR_LOAD(isRuntimeConfigurationAttestationReady,
               mkxp_isRuntimeConfigurationAttestationReady);
    RPGMR_LOAD(getRuntimeConfigurationAttestationSchemaVersion,
               mkxp_getRuntimeConfigurationAttestationSchemaVersion);
    RPGMR_LOAD(getRuntimeConfigurationAttestationGeneration,
               mkxp_getRuntimeConfigurationAttestationGeneration);
    RPGMR_LOAD(isRuntimeConfigurationAttestationCertifiable,
               mkxp_isRuntimeConfigurationAttestationCertifiable);
    RPGMR_LOAD(getRuntimeConfigurationAttestation,
               mkxp_getRuntimeConfigurationAttestation);
    RPGMR_LOAD(setShowViewportBounds, mkxp_setShowViewportBounds);
    RPGMR_LOAD(setRuntimeTimeScaleMillis, mkxp_setRuntimeTimeScaleMillis);
    RPGMR_LOAD(getRuntimeTimeScaleMillis, mkxp_getRuntimeTimeScaleMillis);
    RPGMR_LOAD(signalErrorDismissed, mkxp_signalErrorDismissed);
    RPGMR_LOAD(signalInfoDismissed, mkxp_signalInfoDismissed);
    RPGMR_LOAD(canStartAnotherSession, mkxp_canStartAnotherSession);
    RPGMR_LOAD(setMagnifier, mkxp_setMagnifier);
    RPGMR_LOAD(setScreenFit, mkxp_setScreenFit);
    RPGMR_LOAD(notifyMemoryPressure, mkxp_notifyMemoryPressure);
    RPGMR_LOAD(adoptCallbackContext, mkxp_adoptCallbackContext);
    RPGMR_LOAD(retireCallbackContext, mkxp_retireCallbackContext);
    RPGMR_LOAD(setEngineTerminatedCallback, mkxp_setEngineTerminatedCallback);
    RPGMR_LOAD(setEngineTeardownCompletedCallback,
               mkxp_setEngineTeardownCompletedCallback);
    RPGMR_LOAD(setEngineTeardownProgressCallback,
               mkxp_setEngineTeardownProgressCallback);
    RPGMR_LOAD(setSurfaceDetachmentRequestedCallback,
               mkxp_setSurfaceDetachmentRequestedCallback);
    RPGMR_LOAD(setGameRectChangedCallback, mkxp_setGameRectChangedCallback);
    RPGMR_LOAD(setKeyEventCallback, mkxp_setKeyEventCallback);
    RPGMR_LOAD(setTextInputModeCallback, mkxp_setTextInputModeCallback);
    RPGMR_LOAD(setErrorMessageCallback, mkxp_setErrorMessageCallback);
    RPGMR_LOAD(setInfoMessageCallback, mkxp_setInfoMessageCallback);
    RPGMR_LOAD(setPausedCallback, mkxp_setPausedCallback);
    RPGMR_LOAD(setResumedCallback, mkxp_setResumedCallback);
    RPGMR_LOAD(setAudioRecoveryFailedCallback,
               mkxp_setAudioRecoveryFailedCallback);
    RPGMR_LOAD(setFrameRenderedCallback, mkxp_setFrameRenderedCallback);
    RPGMR_LOAD(setNetworkConsentCallback, mkxp_setNetworkConsentCallback);
    RPGMR_LOAD(answerNetworkConsent, mkxp_answerNetworkConsent);
    RPGMR_LOAD(getSecondsSinceLastFrame, mkxp_getSecondsSinceLastFrame);
    RPGMR_LOAD(isWaitingForNetwork, mkxp_isWaitingForNetwork);
    RPGMR_LOAD(cancelNetworkWaits, mkxp_cancelNetworkWaits);
}

static RPGMREngineSymbols *rpgmr_engine_symbols(void) {
    pthread_once(&s_engine_symbols_once, rpgmr_load_engine_symbols);
    return &s_engine_symbols;
}

#define mkxp_resetSessionState \
    (rpgmr_engine_symbols()->resetSessionState)
#define mkxp_applySessionConfig \
    (rpgmr_engine_symbols()->applySessionConfig)
#define mkxp_setGamePath (rpgmr_engine_symbols()->setGamePath)
#define mkxp_setDebugLogPath (rpgmr_engine_symbols()->setDebugLogPath)
#define mkxp_debugLogEnabled (rpgmr_engine_symbols()->debugLogEnabled)
#define mkxp_requestPause (rpgmr_engine_symbols()->requestPause)
#define mkxp_requestResume (rpgmr_engine_symbols()->requestResume)
#define mkxp_requestPausedFrameCapture \
    (rpgmr_engine_symbols()->requestPausedFrameCapture)
#define mkxp_cancelPausedFrameCapture \
    (rpgmr_engine_symbols()->cancelPausedFrameCapture)
#define mkxp_getSnapshotSize (rpgmr_engine_symbols()->getSnapshotSize)
#define mkxp_copySnapshotRGBA (rpgmr_engine_symbols()->copySnapshotRGBA)
#define mkxp_requestAudioRecovery \
    (rpgmr_engine_symbols()->requestAudioRecovery)
#define mkxp_requestPresentationState \
    (rpgmr_engine_symbols()->requestPresentationState)
#define mkxp_applyPresentationState \
    (rpgmr_engine_symbols()->applyPresentationState)
#define mkxp_beginSurfaceMutation \
    (rpgmr_engine_symbols()->beginSurfaceMutation)
#define mkxp_endSurfaceMutation \
    (rpgmr_engine_symbols()->endSurfaceMutation)
#define mkxp_requestFrameTimingReset \
    (rpgmr_engine_symbols()->requestFrameTimingReset)
#define mkxp_requestTerminate (rpgmr_engine_symbols()->requestTerminate)
#define mkxp_confirmSurfaceDetached \
    (rpgmr_engine_symbols()->confirmSurfaceDetached)
#define mkxp_injectKeyEvent (rpgmr_engine_symbols()->injectKeyEvent)
#define mkxp_setDirectPointerEnabled \
    (rpgmr_engine_symbols()->setDirectPointerEnabled)
#define mkxp_injectPointerEvent \
    (rpgmr_engine_symbols()->injectPointerEvent)
#define mkxp_cancelPointerEvent \
    (rpgmr_engine_symbols()->cancelPointerEvent)
#define mkxp_invalidatePointerInputForSurfaceMutation \
    (rpgmr_engine_symbols()->invalidatePointerInputForSurfaceMutation)
#define mkxp_pushTextInput (rpgmr_engine_symbols()->pushTextInput)
#define mkxp_setSafeAreaInsets (rpgmr_engine_symbols()->setSafeAreaInsets)
#define mkxp_updateEmbeddedSurfaceMetrics \
    (rpgmr_engine_symbols()->updateEmbeddedSurfaceMetrics)
#define mkxp_getGraphicsMetricsAppliedGeneration \
    (rpgmr_engine_symbols()->getGraphicsMetricsAppliedGeneration)
#define mkxp_getSDLUIKitWindow (rpgmr_engine_symbols()->getSDLUIKitWindow)
#define mkxp_isGameReady (rpgmr_engine_symbols()->isGameReady)
#define mkxp_isEngineTerminated (rpgmr_engine_symbols()->isEngineTerminated)
#define mkxp_didEngineExitCleanly \
    (rpgmr_engine_symbols()->didEngineExitCleanly)
#define mkxp_isEngineHung (rpgmr_engine_symbols()->isEngineHung)
#define mkxp_isPaused (rpgmr_engine_symbols()->isPaused)
#define mkxp_getFrameTimingSnapshot (rpgmr_engine_symbols()->getFrameTimingSnapshot)
#define mkxp_setFrameDiagnosticsEnabled (rpgmr_engine_symbols()->setFrameDiagnosticsEnabled)
#define mkxp_setRuntimeDiagnosticContext (rpgmr_engine_symbols()->setRuntimeDiagnosticContext)
#define mkxp_setRuntimeEnvironment (rpgmr_engine_symbols()->setRuntimeEnvironment)
#define mkxp_updateDisplayTiming (rpgmr_engine_symbols()->updateDisplayTiming)
#define mkxp_isTextInputActive (rpgmr_engine_symbols()->isTextInputActive)
#define mkxp_requestKeyboardVisibility (rpgmr_engine_symbols()->requestKeyboardVisibility)
#define mkxp_setKeyboardPresented (rpgmr_engine_symbols()->setKeyboardPresented)
#define mkxp_isKeyboardPresented (rpgmr_engine_symbols()->isKeyboardPresented)
#define mkxp_getAverageFPS (rpgmr_engine_symbols()->getAverageFPS)
#define mkxp_getRGSSVersion (rpgmr_engine_symbols()->getRGSSVersion)
#define mkxp_getSupportedRGSSVersionMask \
    (rpgmr_engine_symbols()->getSupportedRGSSVersionMask)
#define mkxp_getRubyVersion (rpgmr_engine_symbols()->getRubyVersion)
#define mkxp_getANGLEVersion (rpgmr_engine_symbols()->getANGLEVersion)
#define mkxp_getMetalDeviceName (rpgmr_engine_symbols()->getMetalDeviceName)
#define mkxp_getActualEngineVersion \
    (rpgmr_engine_symbols()->getActualEngineVersion)
#define mkxp_getPresentedEngineVersion \
    (rpgmr_engine_symbols()->getPresentedEngineVersion)
#define mkxp_getActiveBindingSourceRevision \
    (rpgmr_engine_symbols()->getActiveBindingSourceRevision)
#define mkxp_getActiveBindingSourceFingerprint \
    (rpgmr_engine_symbols()->getActiveBindingSourceFingerprint)
#define mkxp_getActiveBindingCapabilities \
    (rpgmr_engine_symbols()->getActiveBindingCapabilities)
#define mkxp_getHostCapabilities \
    (rpgmr_engine_symbols()->getHostCapabilities)
#define mkxp_isRuntimeConfigurationAttestationReady \
    (rpgmr_engine_symbols()->isRuntimeConfigurationAttestationReady)
#define mkxp_getRuntimeConfigurationAttestationSchemaVersion \
    (rpgmr_engine_symbols()->getRuntimeConfigurationAttestationSchemaVersion)
#define mkxp_getRuntimeConfigurationAttestationGeneration \
    (rpgmr_engine_symbols()->getRuntimeConfigurationAttestationGeneration)
#define mkxp_isRuntimeConfigurationAttestationCertifiable \
    (rpgmr_engine_symbols()->isRuntimeConfigurationAttestationCertifiable)
#define mkxp_getRuntimeConfigurationAttestation \
    (rpgmr_engine_symbols()->getRuntimeConfigurationAttestation)
#define mkxp_setShowViewportBounds \
    (rpgmr_engine_symbols()->setShowViewportBounds)
#define mkxp_setRuntimeTimeScaleMillis \
    (rpgmr_engine_symbols()->setRuntimeTimeScaleMillis)
#define mkxp_getRuntimeTimeScaleMillis \
    (rpgmr_engine_symbols()->getRuntimeTimeScaleMillis)
#define mkxp_signalErrorDismissed \
    (rpgmr_engine_symbols()->signalErrorDismissed)
#define mkxp_signalInfoDismissed \
    (rpgmr_engine_symbols()->signalInfoDismissed)
#define mkxp_adoptCallbackContext (rpgmr_engine_symbols()->adoptCallbackContext)
#define mkxp_retireCallbackContext (rpgmr_engine_symbols()->retireCallbackContext)
#define mkxp_setEngineTerminatedCallback \
    (rpgmr_engine_symbols()->setEngineTerminatedCallback)
#define mkxp_setEngineTeardownCompletedCallback \
    (rpgmr_engine_symbols()->setEngineTeardownCompletedCallback)
#define mkxp_setEngineTeardownProgressCallback \
    (rpgmr_engine_symbols()->setEngineTeardownProgressCallback)
#define mkxp_setSurfaceDetachmentRequestedCallback \
    (rpgmr_engine_symbols()->setSurfaceDetachmentRequestedCallback)
#define mkxp_setGameRectChangedCallback \
    (rpgmr_engine_symbols()->setGameRectChangedCallback)
#define mkxp_setKeyEventCallback \
    (rpgmr_engine_symbols()->setKeyEventCallback)
#define mkxp_setTextInputModeCallback \
    (rpgmr_engine_symbols()->setTextInputModeCallback)
#define mkxp_setErrorMessageCallback \
    (rpgmr_engine_symbols()->setErrorMessageCallback)
#define mkxp_setInfoMessageCallback \
    (rpgmr_engine_symbols()->setInfoMessageCallback)
#define mkxp_setPausedCallback \
    (rpgmr_engine_symbols()->setPausedCallback)
#define mkxp_setResumedCallback \
    (rpgmr_engine_symbols()->setResumedCallback)
#define mkxp_setAudioRecoveryFailedCallback \
    (rpgmr_engine_symbols()->setAudioRecoveryFailedCallback)
#define mkxp_setFrameRenderedCallback \
    (rpgmr_engine_symbols()->setFrameRenderedCallback)
#define mkxp_setNetworkConsentCallback \
    (rpgmr_engine_symbols()->setNetworkConsentCallback)
#define mkxp_answerNetworkConsent \
    (rpgmr_engine_symbols()->answerNetworkConsent)
#define mkxp_getSecondsSinceLastFrame \
    (rpgmr_engine_symbols()->getSecondsSinceLastFrame)
#define mkxp_isWaitingForNetwork (rpgmr_engine_symbols()->isWaitingForNetwork)
#define mkxp_cancelNetworkWaits (rpgmr_engine_symbols()->cancelNetworkWaits)

static const char *rpgmr_first_missing_symbol(void) {
#define RPGMR_REQUIRE(symbol) if ((symbol) == NULL) return #symbol
    RPGMR_REQUIRE(mkxp_resetSessionState);
    RPGMR_REQUIRE(mkxp_applySessionConfig);
    RPGMR_REQUIRE(mkxp_setGamePath);
    RPGMR_REQUIRE(mkxp_setDebugLogPath);
    RPGMR_REQUIRE(mkxp_debugLogEnabled);
    RPGMR_REQUIRE(mkxp_requestPause);
    RPGMR_REQUIRE(mkxp_requestResume);
    RPGMR_REQUIRE(mkxp_requestPausedFrameCapture);
    RPGMR_REQUIRE(mkxp_cancelPausedFrameCapture);
    RPGMR_REQUIRE(mkxp_getSnapshotSize);
    RPGMR_REQUIRE(mkxp_copySnapshotRGBA);
    RPGMR_REQUIRE(mkxp_requestAudioRecovery);
    RPGMR_REQUIRE(mkxp_requestPresentationState);
    RPGMR_REQUIRE(mkxp_applyPresentationState);
    RPGMR_REQUIRE(mkxp_beginSurfaceMutation);
    RPGMR_REQUIRE(mkxp_endSurfaceMutation);
    RPGMR_REQUIRE(mkxp_requestFrameTimingReset);
    RPGMR_REQUIRE(mkxp_requestTerminate);
    RPGMR_REQUIRE(mkxp_confirmSurfaceDetached);
    RPGMR_REQUIRE(mkxp_injectKeyEvent);
    RPGMR_REQUIRE(mkxp_setDirectPointerEnabled);
    RPGMR_REQUIRE(mkxp_injectPointerEvent);
    RPGMR_REQUIRE(mkxp_cancelPointerEvent);
    RPGMR_REQUIRE(mkxp_invalidatePointerInputForSurfaceMutation);
    RPGMR_REQUIRE(mkxp_pushTextInput);
    RPGMR_REQUIRE(mkxp_setSafeAreaInsets);
    RPGMR_REQUIRE(mkxp_updateEmbeddedSurfaceMetrics);
    RPGMR_REQUIRE(mkxp_getGraphicsMetricsAppliedGeneration);
    RPGMR_REQUIRE(mkxp_getSDLUIKitWindow);
    RPGMR_REQUIRE(mkxp_setEngineTerminatedCallback);
    RPGMR_REQUIRE(mkxp_setEngineTeardownCompletedCallback);
    RPGMR_REQUIRE(mkxp_setEngineTeardownProgressCallback);
    RPGMR_REQUIRE(mkxp_setSurfaceDetachmentRequestedCallback);
    RPGMR_REQUIRE(mkxp_setGameRectChangedCallback);
    RPGMR_REQUIRE(mkxp_setErrorMessageCallback);
    RPGMR_REQUIRE(mkxp_setInfoMessageCallback);
    RPGMR_REQUIRE(mkxp_setKeyEventCallback);
    RPGMR_REQUIRE(mkxp_setTextInputModeCallback);
    RPGMR_REQUIRE(mkxp_setPausedCallback);
    RPGMR_REQUIRE(mkxp_setResumedCallback);
    RPGMR_REQUIRE(mkxp_setAudioRecoveryFailedCallback);
    RPGMR_REQUIRE(mkxp_setFrameRenderedCallback);
    RPGMR_REQUIRE(mkxp_signalErrorDismissed);
    RPGMR_REQUIRE(mkxp_signalInfoDismissed);
    RPGMR_REQUIRE(mkxp_isGameReady);
    RPGMR_REQUIRE(mkxp_isEngineTerminated);
    RPGMR_REQUIRE(mkxp_didEngineExitCleanly);
    RPGMR_REQUIRE(mkxp_isEngineHung);
    RPGMR_REQUIRE(mkxp_isPaused);
    RPGMR_REQUIRE(mkxp_getFrameTimingSnapshot);
    RPGMR_REQUIRE(mkxp_setFrameDiagnosticsEnabled);
    RPGMR_REQUIRE(mkxp_setRuntimeDiagnosticContext);
    RPGMR_REQUIRE(mkxp_setRuntimeEnvironment);
    RPGMR_REQUIRE(mkxp_updateDisplayTiming);
    RPGMR_REQUIRE(mkxp_isTextInputActive);
    RPGMR_REQUIRE(mkxp_requestKeyboardVisibility);
    RPGMR_REQUIRE(mkxp_setKeyboardPresented);
    RPGMR_REQUIRE(mkxp_isKeyboardPresented);
    RPGMR_REQUIRE(mkxp_getAverageFPS);
    RPGMR_REQUIRE(mkxp_getRGSSVersion);
    RPGMR_REQUIRE(mkxp_getSupportedRGSSVersionMask);
    RPGMR_REQUIRE(mkxp_getRubyVersion);
    RPGMR_REQUIRE(mkxp_getANGLEVersion);
    RPGMR_REQUIRE(mkxp_getMetalDeviceName);
    RPGMR_REQUIRE(mkxp_getActualEngineVersion);
    RPGMR_REQUIRE(mkxp_getPresentedEngineVersion);
    RPGMR_REQUIRE(mkxp_getActiveBindingSourceRevision);
    RPGMR_REQUIRE(mkxp_getActiveBindingSourceFingerprint);
    RPGMR_REQUIRE(mkxp_getActiveBindingCapabilities);
    RPGMR_REQUIRE(mkxp_getHostCapabilities);
    RPGMR_REQUIRE(mkxp_isRuntimeConfigurationAttestationReady);
    RPGMR_REQUIRE(mkxp_getRuntimeConfigurationAttestationSchemaVersion);
    RPGMR_REQUIRE(mkxp_getRuntimeConfigurationAttestationGeneration);
    RPGMR_REQUIRE(mkxp_isRuntimeConfigurationAttestationCertifiable);
    RPGMR_REQUIRE(mkxp_getRuntimeConfigurationAttestation);
    RPGMR_REQUIRE(mkxp_setShowViewportBounds);
    RPGMR_REQUIRE(mkxp_setRuntimeTimeScaleMillis);
    RPGMR_REQUIRE(mkxp_getRuntimeTimeScaleMillis);
    RPGMR_REQUIRE(mkxp_setNetworkConsentCallback);
    RPGMR_REQUIRE(mkxp_answerNetworkConsent);
#undef RPGMR_REQUIRE
    return NULL;
}

uint32_t rpgmr_native_bridge_contract_version(void) { return 23; }

int32_t rpgmr_native_bridge_is_linked(void) {
    return rpgmr_first_missing_symbol() == NULL ? 1 : 0;
}

const char *rpgmr_native_bridge_missing_symbol(void) {
    return rpgmr_first_missing_symbol();
}

#define RPGMR_GUARD(symbol) \
    do { if ((symbol) == NULL) return RPGMR_NATIVE_BRIDGE_UNLINKED; } while (0)

int32_t rpgmr_native_bridge_reset_session(void) {
    RPGMR_GUARD(mkxp_resetSessionState);
    mkxp_resetSessionState();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_apply_session_config(
    const RPGMRNativeSessionConfig *config) {
    RPGMR_GUARD(mkxp_applySessionConfig);
    if (config == NULL || config->managed_config_dir == NULL ||
        config->user_data_directory == NULL) {
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    }
    MKXPSessionConfig native_config = {
        .managedConfigDir = config->managed_config_dir,
        .userDataDirectory = config->user_data_directory,
        .rubyVersion = (MKXPRubyVersion)config->ruby_version,
        .syntaxTransformMode =
            (MKXPSyntaxTransformMode)config->syntax_transform_mode,
        .fixedFramerate = config->fixed_framerate,
        .verticalAlignment =
            (MKXPVerticalAlignment)config->vertical_alignment,
        .postloadEnabled = config->postload_enabled != 0,
        .useInGameKeyboard = config->use_in_game_keyboard != 0,
        .compatibilityEngineVersion = config->compatibility_engine_version,
        .networkPolicy = (MKXPNetworkPolicy)config->network_policy,
        .certifiedProfileIdentifier = config->certified_profile_identifier,
        .gameContentFingerprint = config->game_content_fingerprint,
        .audioOutputLimiterEnabled =
            config->audio_output_limiter_enabled != 0,
        .audioEffectResampler = config->audio_effect_resampler,
        .audioDiagnosticsEnabled = config->audio_diagnostics_enabled != 0,
    };
    mkxp_applySessionConfig(&native_config);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_configure_session(
    const char *managed_config_dir, const char *user_data_directory,
    int32_t ruby_version, int32_t syntax_transform_mode,
    int32_t fixed_framerate,
    int32_t vertical_alignment, int32_t postload_enabled,
    int32_t use_in_game_keyboard,
    const char *compatibility_engine_version, int32_t network_policy,
    const char *certified_profile_identifier,
    const char *game_content_fingerprint,
    int32_t audio_output_limiter_enabled,
    const char *audio_effect_resampler,
    int32_t audio_diagnostics_enabled) {
    RPGMRNativeSessionConfig config = {
        .managed_config_dir = managed_config_dir,
        .user_data_directory = user_data_directory,
        .ruby_version = ruby_version,
        .syntax_transform_mode = syntax_transform_mode,
        .fixed_framerate = fixed_framerate,
        .vertical_alignment = vertical_alignment,
        .postload_enabled = postload_enabled != 0,
        .use_in_game_keyboard = use_in_game_keyboard != 0,
        .compatibility_engine_version = compatibility_engine_version,
        .network_policy = network_policy,
        .certified_profile_identifier = certified_profile_identifier,
        .game_content_fingerprint = game_content_fingerprint,
        .audio_output_limiter_enabled = audio_output_limiter_enabled != 0,
        .audio_effect_resampler = audio_effect_resampler,
        .audio_diagnostics_enabled = audio_diagnostics_enabled != 0,
    };
    return rpgmr_native_bridge_apply_session_config(&config);
}

int32_t rpgmr_native_bridge_set_game_path(const char *path) {
    RPGMR_GUARD(mkxp_setGamePath);
    if (path == NULL || path[0] == '\0')
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    mkxp_setGamePath(path);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_debug_log_path(const char *path) {
    RPGMR_GUARD(mkxp_setDebugLogPath);
    RPGMR_GUARD(mkxp_debugLogEnabled);
    /*
     * NULL or an empty string intentionally closes the previous session log.
     * app_bridge owns the FILE and serializes the close against writers.
     */
    mkxp_setDebugLogPath(path);
    const bool requested_enabled = path != NULL && path[0] != '\0';
    return (mkxp_debugLogEnabled() != 0) == requested_enabled
        ? RPGMR_NATIVE_BRIDGE_OK
        : RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
}

#define RPGMR_WRAP_VOID0(wrapper, engine) \
    int32_t wrapper(void) { \
        RPGMR_GUARD(engine); \
        engine(); \
        return RPGMR_NATIVE_BRIDGE_OK; \
    }

RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_pause, mkxp_requestPause)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_resume, mkxp_requestResume)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_paused_frame_capture,
                 mkxp_requestPausedFrameCapture)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_cancel_paused_frame_capture,
                 mkxp_cancelPausedFrameCapture)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_audio_recovery,
                 mkxp_requestAudioRecovery)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_frame_timing_reset,
                 mkxp_requestFrameTimingReset)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_request_terminate, mkxp_requestTerminate)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_confirm_surface_detached,
                 mkxp_confirmSurfaceDetached)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_signal_error_dismissed,
                 mkxp_signalErrorDismissed)
RPGMR_WRAP_VOID0(rpgmr_native_bridge_signal_info_dismissed,
                 mkxp_signalInfoDismissed)

int32_t rpgmr_native_bridge_request_presentation_state(
    int32_t suspended,
    uint64_t *desired_state_token
) {
    RPGMR_GUARD(mkxp_requestPresentationState);
    if (desired_state_token == NULL)
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    const uint64_t token =
        mkxp_requestPresentationState(suspended != 0);
    if (token == 0)
        return RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
    *desired_state_token = token;
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_apply_presentation_state(
    uint64_t desired_state_token,
    int32_t *applied
) {
    RPGMR_GUARD(mkxp_applyPresentationState);
    if (desired_state_token == 0 || applied == NULL)
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    const int result =
        mkxp_applyPresentationState(desired_state_token);
    if (result == MKXP_PRESENTATION_APPLY_FAILED)
        return RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
    if (result != MKXP_PRESENTATION_APPLY_APPLIED &&
        result != MKXP_PRESENTATION_APPLY_SUPERSEDED) {
        return RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
    }
    *applied =
        result == MKXP_PRESENTATION_APPLY_APPLIED ? 1 : 0;
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_begin_surface_mutation(void) {
    RPGMR_GUARD(mkxp_beginSurfaceMutation);
    return mkxp_beginSurfaceMutation()
        ? RPGMR_NATIVE_BRIDGE_OK
        : RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
}

int32_t rpgmr_native_bridge_end_surface_mutation(void) {
    RPGMR_GUARD(mkxp_endSurfaceMutation);
    mkxp_endSurfaceMutation();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_inject_key(int32_t scancode, int32_t pressed) {
    RPGMR_GUARD(mkxp_injectKeyEvent);
    mkxp_injectKeyEvent((int)scancode, pressed != 0 ? 1 : 0);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_direct_pointer_enabled(int32_t enabled) {
    RPGMR_GUARD(mkxp_setDirectPointerEnabled);
    mkxp_setDirectPointerEnabled(enabled != 0);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_inject_pointer(
    int32_t phase, float x, float y, uint64_t sequence) {
    RPGMR_GUARD(mkxp_injectPointerEvent);
    if (phase < RPGMR_NATIVE_POINTER_BEGAN ||
        phase > RPGMR_NATIVE_POINTER_CANCELLED ||
        !isfinite(x) || !isfinite(y) || sequence == 0) {
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    }
    return mkxp_injectPointerEvent((int)phase, x, y, sequence)
        ? RPGMR_NATIVE_BRIDGE_OK
        : RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
}

int32_t rpgmr_native_bridge_cancel_pointer(void) {
    RPGMR_GUARD(mkxp_cancelPointerEvent);
    mkxp_cancelPointerEvent();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t
rpgmr_native_bridge_invalidate_pointer_input_for_surface_mutation(void) {
    RPGMR_GUARD(mkxp_invalidatePointerInputForSurfaceMutation);
    mkxp_invalidatePointerInputForSurfaceMutation();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_push_text(const char *utf8) {
    RPGMR_GUARD(mkxp_pushTextInput);
    if (utf8 == NULL) return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    mkxp_pushTextInput(utf8);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_safe_area(float top, float bottom, float left,
                                           float right) {
    RPGMR_GUARD(mkxp_setSafeAreaInsets);
    mkxp_setSafeAreaInsets(top, bottom, left, right);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_update_embedded_surface_metrics(
    double width_points, double height_points, double native_scale,
    double safe_area_top, double safe_area_bottom,
    double safe_area_left, double safe_area_right,
    uint64_t generation) {
    RPGMR_GUARD(mkxp_updateEmbeddedSurfaceMetrics);
    if (width_points <= 0 || height_points <= 0 || native_scale <= 0 ||
        generation == 0) {
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    }
    mkxp_updateEmbeddedSurfaceMetrics(
        width_points, height_points, native_scale,
        safe_area_top, safe_area_bottom, safe_area_left, safe_area_right,
        generation);
    return RPGMR_NATIVE_BRIDGE_OK;
}

uint64_t rpgmr_native_bridge_graphics_metrics_applied_generation(void) {
    return mkxp_getGraphicsMetricsAppliedGeneration == NULL
        ? 0
        : mkxp_getGraphicsMetricsAppliedGeneration();
}

void *rpgmr_native_bridge_get_sdl_uikit_window(void) {
    return mkxp_getSDLUIKitWindow == NULL ? NULL : mkxp_getSDLUIKitWindow();
}

int32_t rpgmr_native_bridge_paused_frame_size(int32_t *width,
                                              int32_t *height) {
    RPGMR_GUARD(mkxp_getSnapshotSize);
    if (width == NULL || height == NULL)
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    int native_width = 0, native_height = 0;
    if (!mkxp_getSnapshotSize(&native_width, &native_height) ||
        native_width <= 0 || native_height <= 0)
        return RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
    *width = native_width;
    *height = native_height;
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_copy_paused_frame(uint8_t *destination,
                                              int32_t capacity,
                                              int32_t *width,
                                              int32_t *height) {
    RPGMR_GUARD(mkxp_copySnapshotRGBA);
    if (destination == NULL || capacity <= 0 || width == NULL ||
        height == NULL)
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    int native_width = 0, native_height = 0;
    if (!mkxp_copySnapshotRGBA(destination, capacity, &native_width,
                               &native_height) ||
        native_width <= 0 || native_height <= 0)
        return RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
    *width = native_width;
    *height = native_height;
    return RPGMR_NATIVE_BRIDGE_OK;
}

#define RPGMR_WRAP_INT_QUERY(wrapper, engine) \
    int32_t wrapper(void) { return engine == NULL ? 0 : (int32_t)engine(); }

RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_is_game_ready, mkxp_isGameReady)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_is_engine_terminated,
                     mkxp_isEngineTerminated)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_did_engine_exit_cleanly,
                     mkxp_didEngineExitCleanly)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_is_engine_hung, mkxp_isEngineHung)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_is_paused, mkxp_isPaused)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_is_text_input_active,
                     mkxp_isTextInputActive)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_rgss_version, mkxp_getRGSSVersion)
RPGMR_WRAP_INT_QUERY(rpgmr_native_bridge_supported_rgss_mask,
                     mkxp_getSupportedRGSSVersionMask)

double rpgmr_native_bridge_average_fps(void) {
    return mkxp_getAverageFPS == NULL ? 0.0 : mkxp_getAverageFPS();
}

double rpgmr_native_bridge_process_cpu_seconds(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) return 0.0;
    const double user = (double)usage.ru_utime.tv_sec +
        (double)usage.ru_utime.tv_usec / 1000000.0;
    const double system = (double)usage.ru_stime.tv_sec +
        (double)usage.ru_stime.tv_usec / 1000000.0;
    return user + system;
}

uint64_t rpgmr_native_bridge_resident_memory_bytes(void) {
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    kern_return_t result = task_info(
        mach_task_self(), MACH_TASK_BASIC_INFO,
        (task_info_t)&info, &count);
    return result == KERN_SUCCESS ? (uint64_t)info.resident_size : 0;
}

uint64_t rpgmr_native_bridge_peak_memory_bytes(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) return 0;
    return (uint64_t)usage.ru_maxrss;
}

#define RPGMR_WRAP_STRING_QUERY(wrapper, engine) \
    const char *wrapper(void) { return engine == NULL ? NULL : engine(); }

RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_ruby_version, mkxp_getRubyVersion)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_angle_version, mkxp_getANGLEVersion)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_metal_device_name,
                        mkxp_getMetalDeviceName)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_actual_engine_version,
                        mkxp_getActualEngineVersion)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_presented_engine_version,
                        mkxp_getPresentedEngineVersion)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_binding_source_revision,
                        mkxp_getActiveBindingSourceRevision)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_binding_source_fingerprint,
                        mkxp_getActiveBindingSourceFingerprint)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_binding_capabilities,
                        mkxp_getActiveBindingCapabilities)
RPGMR_WRAP_STRING_QUERY(rpgmr_native_bridge_host_capabilities,
                        mkxp_getHostCapabilities)
RPGMR_WRAP_INT_QUERY(
    rpgmr_native_bridge_runtime_configuration_attestation_ready,
    mkxp_isRuntimeConfigurationAttestationReady)

uint32_t
rpgmr_native_bridge_runtime_configuration_attestation_schema_version(void) {
    return mkxp_getRuntimeConfigurationAttestationSchemaVersion == NULL
        ? 0
        : mkxp_getRuntimeConfigurationAttestationSchemaVersion();
}

uint64_t
rpgmr_native_bridge_runtime_configuration_attestation_generation(void) {
    return mkxp_getRuntimeConfigurationAttestationGeneration == NULL
        ? 0
        : mkxp_getRuntimeConfigurationAttestationGeneration();
}

RPGMR_WRAP_INT_QUERY(
    rpgmr_native_bridge_runtime_configuration_attestation_certifiable,
    mkxp_isRuntimeConfigurationAttestationCertifiable)
RPGMR_WRAP_STRING_QUERY(
    rpgmr_native_bridge_runtime_configuration_attestation,
    mkxp_getRuntimeConfigurationAttestation)

int32_t rpgmr_native_bridge_set_show_viewport_bounds(int32_t enabled) {
    RPGMR_GUARD(mkxp_setShowViewportBounds);
    mkxp_setShowViewportBounds(enabled != 0);
    return RPGMR_NATIVE_BRIDGE_OK;
}

// Optional: an engine without the magnifier just draws the game as before.
int32_t rpgmr_native_bridge_set_magnifier(int32_t visible, float x, float y,
                                          float width, float height,
                                          float pan_x, float pan_y,
                                          int32_t zoom_millis) {
    if (rpgmr_engine_symbols()->setMagnifier == NULL)
        return RPGMR_NATIVE_BRIDGE_UNLINKED;
    if (zoom_millis < 1000 || zoom_millis > 8000 || !isfinite(x) ||
        !isfinite(y) || !isfinite(width) || !isfinite(height) ||
        width < 0 || height < 0 || !(pan_x >= 0 && pan_x <= 1) ||
        !(pan_y >= 0 && pan_y <= 1)) {
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    }
    rpgmr_engine_symbols()->setMagnifier(visible != 0, x, y, width, height,
                                         pan_x, pan_y, (int)zoom_millis);
    return RPGMR_NATIVE_BRIDGE_OK;
}

// Optional: an engine without it always fits the game to its view.
int32_t rpgmr_native_bridge_set_screen_fit(int32_t fit) {
    if (rpgmr_engine_symbols()->setScreenFit == NULL)
        return RPGMR_NATIVE_BRIDGE_UNLINKED;
    if (fit < MKXP_SCREEN_FIT_FILL || fit > MKXP_SCREEN_FIT_WHOLE_PIXELS)
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    rpgmr_engine_symbols()->setScreenFit((MKXPScreenFit)fit);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_notify_memory_pressure(void) {
    if (rpgmr_engine_symbols()->notifyMemoryPressure == NULL)
        return RPGMR_NATIVE_BRIDGE_UNLINKED;
    rpgmr_engine_symbols()->notifyMemoryPressure();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_runtime_time_scale_millis(
    int32_t scale_millis) {
    RPGMR_GUARD(mkxp_setRuntimeTimeScaleMillis);
    if (scale_millis != 1000 && scale_millis != 1250 &&
        scale_millis != 1500 && scale_millis != 2000 &&
        scale_millis != 3000 && scale_millis != 4000) {
        return RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT;
    }
    mkxp_setRuntimeTimeScaleMillis((int)scale_millis);
    return mkxp_getRuntimeTimeScaleMillis != NULL &&
        mkxp_getRuntimeTimeScaleMillis() == (int)scale_millis
        ? RPGMR_NATIVE_BRIDGE_OK
        : RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
}

int32_t rpgmr_native_bridge_runtime_time_scale_millis(void) {
    return mkxp_getRuntimeTimeScaleMillis == NULL
        ? 1000
        : (int32_t)mkxp_getRuntimeTimeScaleMillis();
}

int32_t rpgmr_native_bridge_can_start_another_session(void) {
    return rpgmr_engine_symbols()->canStartAnotherSession != NULL &&
        rpgmr_engine_symbols()->canStartAnotherSession();
}

int32_t rpgmr_native_bridge_callback_ownership_supported(void) {
    return mkxp_adoptCallbackContext != NULL && mkxp_retireCallbackContext != NULL;
}

int32_t rpgmr_native_bridge_adopt_callback_context(
    void *userdata, RPGMRNativeVoidCallback release) {
    RPGMR_GUARD(mkxp_adoptCallbackContext);
    RPGMR_GUARD(mkxp_retireCallbackContext);
    return mkxp_adoptCallbackContext(userdata, release)
        ? RPGMR_NATIVE_BRIDGE_OK : RPGMR_NATIVE_BRIDGE_OPERATION_FAILED;
}

int32_t rpgmr_native_bridge_retire_callback_context(void *userdata) {
    RPGMR_GUARD(mkxp_retireCallbackContext);
    mkxp_retireCallbackContext(userdata);
    return RPGMR_NATIVE_BRIDGE_OK;
}

#define RPGMR_WRAP_CALLBACK(wrapper, engine, callback_type) \
    int32_t wrapper(callback_type callback, void *userdata) { \
        RPGMR_GUARD(engine); \
        engine(callback, userdata); \
        return RPGMR_NATIVE_BRIDGE_OK; \
    }

RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_engine_terminated_callback,
                    mkxp_setEngineTerminatedCallback, RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_engine_teardown_completed_callback,
                    mkxp_setEngineTeardownCompletedCallback,
                    RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_engine_teardown_progress_callback,
                    mkxp_setEngineTeardownProgressCallback,
                    RPGMRNativeTeardownProgressCallback)
RPGMR_WRAP_CALLBACK(
    rpgmr_native_bridge_set_surface_detachment_requested_callback,
    mkxp_setSurfaceDetachmentRequestedCallback, RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_game_rect_callback,
                    mkxp_setGameRectChangedCallback,
                    RPGMRNativeGameRectCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_key_callback,
                    mkxp_setKeyEventCallback, RPGMRNativeKeyCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_text_input_callback,
                    mkxp_setTextInputModeCallback, RPGMRNativeFlagCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_error_callback,
                    mkxp_setErrorMessageCallback, RPGMRNativeMessageCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_info_callback,
                    mkxp_setInfoMessageCallback, RPGMRNativeMessageCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_paused_callback,
                    mkxp_setPausedCallback, RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_resumed_callback,
                    mkxp_setResumedCallback, RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_audio_recovery_failed_callback,
                    mkxp_setAudioRecoveryFailedCallback,
                    RPGMRNativeMessageCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_frame_rendered_callback,
                    mkxp_setFrameRenderedCallback, RPGMRNativeVoidCallback)
RPGMR_WRAP_CALLBACK(rpgmr_native_bridge_set_network_consent_callback,
                    mkxp_setNetworkConsentCallback, RPGMRNativeMessageCallback)

int32_t rpgmr_native_bridge_answer_network_consent(int32_t allowed) {
    RPGMR_GUARD(mkxp_answerNetworkConsent);
    mkxp_answerNetworkConsent(allowed != 0);
    return RPGMR_NATIVE_BRIDGE_OK;
}

double rpgmr_native_bridge_seconds_since_last_frame(void) {
    return mkxp_getSecondsSinceLastFrame ? mkxp_getSecondsSinceLastFrame() : 0;
}
int32_t rpgmr_native_bridge_is_waiting_for_network(void) {
    return mkxp_isWaitingForNetwork ? mkxp_isWaitingForNetwork() : 0;
}
int32_t rpgmr_native_bridge_cancel_network_waits(void) {
    RPGMR_GUARD(mkxp_cancelNetworkWaits);
    mkxp_cancelNetworkWaits();
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_request_keyboard_visibility(int32_t visible) {
    RPGMR_GUARD(mkxp_requestKeyboardVisibility);
    mkxp_requestKeyboardVisibility(visible);
    return RPGMR_NATIVE_BRIDGE_OK;
}
int32_t rpgmr_native_bridge_set_keyboard_presented(int32_t visible) {
    RPGMR_GUARD(mkxp_setKeyboardPresented);
    mkxp_setKeyboardPresented(visible);
    return RPGMR_NATIVE_BRIDGE_OK;
}
int32_t rpgmr_native_bridge_is_keyboard_presented(void) {
    return mkxp_isKeyboardPresented ? mkxp_isKeyboardPresented() : 0;
}

const char * rpgmr_native_bridge_frame_timing_snapshot(void) {
    return mkxp_getFrameTimingSnapshot ? mkxp_getFrameTimingSnapshot() : NULL;
}

int32_t rpgmr_native_bridge_set_frame_diagnostics_enabled(int32_t enabled) {
    RPGMR_GUARD(mkxp_setFrameDiagnosticsEnabled);
    mkxp_setFrameDiagnosticsEnabled(enabled);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_runtime_diagnostic_context(const char *json) {
    RPGMR_GUARD(mkxp_setRuntimeDiagnosticContext);
    mkxp_setRuntimeDiagnosticContext(json);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_set_runtime_environment(int32_t thermal, int32_t lowPower) {
    RPGMR_GUARD(mkxp_setRuntimeEnvironment);
    mkxp_setRuntimeEnvironment(thermal, lowPower);
    return RPGMR_NATIVE_BRIDGE_OK;
}

int32_t rpgmr_native_bridge_update_display_timing(double timestamp, double targetTimestamp, int32_t maximumFPS) {
    RPGMR_GUARD(mkxp_updateDisplayTiming);
    mkxp_updateDisplayTiming(timestamp, targetTimestamp, maximumFPS);
    return RPGMR_NATIVE_BRIDGE_OK;
}
