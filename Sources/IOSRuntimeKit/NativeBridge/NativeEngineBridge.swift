import Foundation
import PlayerCore
import UIKit

public enum NativeEngineLinkStatus: Equatable, Sendable {
    case linked(contractVersion: UInt32)
    case unlinked(missingSymbol: String)
}

public enum NativeEngineBridgeError: LocalizedError, Equatable, Sendable {
    case engineNotLinked(missingSymbol: String)
    case invalidFileURL(URL)
    case callbackHandlerAlreadyInstalled
    case nativeFailure(code: Int32)

    public var errorDescription: String? {
        switch self {
        case .engineNotLinked(let symbol):
            return "El motor nativo no está enlazado; falta el símbolo \(symbol)."
        case .invalidFileURL(let url):
            return "La ruta del motor debe ser una URL de archivo absoluta: \(url)."
        case .callbackHandlerAlreadyInstalled:
            return "El puente nativo ya tiene un manejador de eventos activo."
        case .nativeFailure(let code):
            return "El puente nativo rechazó la operación con el código \(code)."
        }
    }
}

public enum NativeRubyVersion: Int32, CaseIterable, Sendable {
    case unset = -1
    case ruby18 = 18
    case ruby19 = 19
    case ruby30 = 30
    case ruby31 = 31
}

public enum NativeSyntaxTransformMode: Int32, CaseIterable, Sendable {
    case unset = -1
    case disabled = 0
    case custom = 1
    case legacy = 2
}

public enum NativeVerticalAlignment: Int32, CaseIterable, Sendable {
    case top = 0
    case topCenter = 1
    case center = 2
}

/// How large the engine draws the game inside its view.
public enum NativeScreenFit: Int32, CaseIterable, Sendable {
    /// Fills the view, which already has the size the game should show at.
    case fill = 0
    /// As large as it fits, or a whole scale when it is nearly as large.
    case fit = 1
    /// Every game pixel takes a whole number of device pixels.
    case wholePixels = 2
}

public enum NativeNetworkPolicy: Int32, CaseIterable, Sendable {
    case systemDefault = 0
    case certifiedOffline = 1
    /// The game may use the internet once the player allows it; the engine
    /// asks before its first connection (`networkConsentRequested`).
    case gameOnline = 2
}

public enum NativePointerPhase: Int32, CaseIterable, Sendable {
    case began = 0
    case moved = 1
    case ended = 2
    case cancelled = 3
}

public enum NativePresentationStateApplication: Equatable, Sendable {
    case applied
    case superseded
}

public struct NativeEngineSessionConfiguration: Equatable, Sendable {
    public var managedConfigurationURL: URL
    public var userDataURL: URL
    public var rubyVersion: NativeRubyVersion
    public var syntaxTransformMode: NativeSyntaxTransformMode
    public var fixedFramesPerSecond: Int32
    public var verticalAlignment: NativeVerticalAlignment
    public var isPostloadEnabled: Bool
    public var usesInGameKeyboard: Bool
    public var compatibilityEngineVersion: String?
    public var networkPolicy: NativeNetworkPolicy
    public var certifiedProfileIdentifier: String
    public var gameContentFingerprint: String
    public var audioOutputLimiterEnabled: Bool
    public var audioEffectResampler: String
    public var audioDiagnosticsEnabled: Bool

    public init(
        managedConfigurationURL: URL,
        userDataURL: URL,
        rubyVersion: NativeRubyVersion,
        syntaxTransformMode: NativeSyntaxTransformMode,
        fixedFramesPerSecond: Int32 = 0,
        verticalAlignment: NativeVerticalAlignment = .topCenter,
        isPostloadEnabled: Bool = true,
        usesInGameKeyboard: Bool = false,
        compatibilityEngineVersion: String? = nil,
        networkPolicy: NativeNetworkPolicy = .systemDefault,
        certifiedProfileIdentifier: String = "",
        gameContentFingerprint: String = "",
        audioOutputLimiterEnabled: Bool = true,
        audioEffectResampler: String = "bsinc24",
        audioDiagnosticsEnabled: Bool = false
    ) {
        self.managedConfigurationURL = managedConfigurationURL
        self.userDataURL = userDataURL
        self.rubyVersion = rubyVersion
        self.syntaxTransformMode = syntaxTransformMode
        self.fixedFramesPerSecond = fixedFramesPerSecond
        self.verticalAlignment = verticalAlignment
        self.isPostloadEnabled = isPostloadEnabled
        self.usesInGameKeyboard = usesInGameKeyboard
        self.compatibilityEngineVersion = compatibilityEngineVersion
        self.networkPolicy = networkPolicy
        self.certifiedProfileIdentifier = certifiedProfileIdentifier
        self.gameContentFingerprint = gameContentFingerprint
        self.audioOutputLimiterEnabled = audioOutputLimiterEnabled
        self.audioEffectResampler = audioEffectResampler
        self.audioDiagnosticsEnabled = audioDiagnosticsEnabled
    }
}

public struct NativeScancode: RawRepresentable, Equatable, Hashable, Sendable {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let a = Self(rawValue: 4)
    public static let b = Self(rawValue: 5)
    public static let c = Self(rawValue: 6)
    public static let d = Self(rawValue: 7)
    public static let e = Self(rawValue: 8)
    public static let f = Self(rawValue: 9)
    public static let g = Self(rawValue: 10)
    public static let h = Self(rawValue: 11)
    public static let i = Self(rawValue: 12)
    public static let j = Self(rawValue: 13)
    public static let k = Self(rawValue: 14)
    public static let l = Self(rawValue: 15)
    public static let m = Self(rawValue: 16)
    public static let n = Self(rawValue: 17)
    public static let o = Self(rawValue: 18)
    public static let p = Self(rawValue: 19)
    public static let q = Self(rawValue: 20)
    public static let r = Self(rawValue: 21)
    public static let s = Self(rawValue: 22)
    public static let t = Self(rawValue: 23)
    public static let u = Self(rawValue: 24)
    public static let v = Self(rawValue: 25)
    public static let w = Self(rawValue: 26)
    public static let x = Self(rawValue: 27)
    public static let y = Self(rawValue: 28)
    public static let z = Self(rawValue: 29)
    public static let digit1 = Self(rawValue: 30)
    public static let digit2 = Self(rawValue: 31)
    public static let digit3 = Self(rawValue: 32)
    public static let digit4 = Self(rawValue: 33)
    public static let digit5 = Self(rawValue: 34)
    public static let digit6 = Self(rawValue: 35)
    public static let digit7 = Self(rawValue: 36)
    public static let digit8 = Self(rawValue: 37)
    public static let digit9 = Self(rawValue: 38)
    public static let digit0 = Self(rawValue: 39)
    public static let returnKey = Self(rawValue: 40)
    public static let escape = Self(rawValue: 41)
    public static let backspace = Self(rawValue: 42)
    public static let tab = Self(rawValue: 43)
    public static let space = Self(rawValue: 44)
    public static let minus = Self(rawValue: 45)
    public static let equal = Self(rawValue: 46)
    public static let leftBracket = Self(rawValue: 47)
    public static let rightBracket = Self(rawValue: 48)
    public static let backslash = Self(rawValue: 49)
    public static let semicolon = Self(rawValue: 51)
    public static let apostrophe = Self(rawValue: 52)
    public static let grave = Self(rawValue: 53)
    public static let comma = Self(rawValue: 54)
    public static let period = Self(rawValue: 55)
    public static let slash = Self(rawValue: 56)
    public static let capsLock = Self(rawValue: 57)
    public static let f1 = Self(rawValue: 58)
    public static let f2 = Self(rawValue: 59)
    public static let f3 = Self(rawValue: 60)
    public static let f4 = Self(rawValue: 61)
    public static let f5 = Self(rawValue: 62)
    public static let f6 = Self(rawValue: 63)
    public static let f7 = Self(rawValue: 64)
    public static let f8 = Self(rawValue: 65)
    public static let f9 = Self(rawValue: 66)
    public static let f10 = Self(rawValue: 67)
    public static let f11 = Self(rawValue: 68)
    public static let f12 = Self(rawValue: 69)
    public static let insert = Self(rawValue: 73)
    public static let home = Self(rawValue: 74)
    public static let pageUp = Self(rawValue: 75)
    public static let delete = Self(rawValue: 76)
    public static let end = Self(rawValue: 77)
    public static let pageDown = Self(rawValue: 78)
    public static let right = Self(rawValue: 79)
    public static let left = Self(rawValue: 80)
    public static let down = Self(rawValue: 81)
    public static let up = Self(rawValue: 82)
    public static let numpadDivide = Self(rawValue: 84)
    public static let numpadMultiply = Self(rawValue: 85)
    public static let numpadMinus = Self(rawValue: 86)
    public static let numpadPlus = Self(rawValue: 87)
    public static let numpadEnter = Self(rawValue: 88)
    public static let numpad1 = Self(rawValue: 89)
    public static let numpad2 = Self(rawValue: 90)
    public static let numpad3 = Self(rawValue: 91)
    public static let numpad4 = Self(rawValue: 92)
    public static let numpad5 = Self(rawValue: 93)
    public static let numpad6 = Self(rawValue: 94)
    public static let numpad7 = Self(rawValue: 95)
    public static let numpad8 = Self(rawValue: 96)
    public static let numpad9 = Self(rawValue: 97)
    public static let numpad0 = Self(rawValue: 98)
    public static let numpadPeriod = Self(rawValue: 99)
    public static let leftControl = Self(rawValue: 224)
    public static let leftShift = Self(rawValue: 225)
    public static let leftAlt = Self(rawValue: 226)
    public static let rightControl = Self(rawValue: 228)
    public static let rightShift = Self(rawValue: 229)
    public static let rightAlt = Self(rawValue: 230)
}

public struct NativeGameRect: Equatable, Sendable {
    public let x: Float
    public let y: Float
    public let width: Float
    public let height: Float
}

public struct NativeSafeAreaInsets: Equatable, Sendable {
    public let top: Float
    public let bottom: Float
    public let left: Float
    public let right: Float

    public init(top: Float, bottom: Float, left: Float, right: Float) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }
}

public struct NativeFrameTimingSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let valid: Bool
    public let epoch, logicalTicks, submissions: UInt64
    public let samples, requestedFPS, targetFPS, scaleMillis: Int
    public let effectiveFPS, measuredFPS, meanMS, p50MS, p95MS, p99MS, refreshHz: Double
}

/// One game frame kept by the engine for the pause menu: native resolution,
/// opaque RGBA, 4 bytes per pixel, top row first, no row padding.
public struct NativePausedFrame: Equatable, Sendable {
    /// `MKXP_SNAPSHOT_MAX_DIMENSION` in app_bridge.h.
    public static let maximumDimension = 8192

    public let width: Int
    public let height: Int
    public let rgba: Data

    public init?(width: Int, height: Int, rgba: Data) {
        guard (1...Self.maximumDimension).contains(width),
              (1...Self.maximumDimension).contains(height),
              rgba.count == width * height * 4
        else { return nil }
        self.width = width
        self.height = height
        self.rgba = rgba
    }
}

public struct NativeEngineDiagnostics: Equatable, Sendable {
    public let averageFramesPerSecond: Double
    public var frameTiming: NativeFrameTimingSnapshot? = nil
    public let rgssVersion: Int
    public let supportedRGSSVersionMask: Int
    public let rubyVersion: String?
    public let angleVersion: String?
    public let metalDeviceName: String?
    public let actualEngineVersion: String?
    public let presentedEngineVersion: String?
    public let buildManifest: NativeEngineBuildManifest?
}

public struct NativeProcessMetrics: Equatable, Sendable {
    public let totalCPUSeconds: Double
    public let residentMemoryBytes: UInt64
    public let peakMemoryBytes: UInt64
}

public struct NativeRuntimeConfigurationAttestation: Equatable, Sendable {
    public static let supportedSchemaVersion: UInt32 = 1

    public let schemaVersion: UInt32
    public let generation: UInt64
    public let isCertificationEligible: Bool
    public let canonicalRepresentation: String

    public init(
        schemaVersion: UInt32,
        generation: UInt64,
        isCertificationEligible: Bool,
        canonicalRepresentation: String
    ) {
        self.schemaVersion = schemaVersion
        self.generation = generation
        self.isCertificationEligible = isCertificationEligible
        self.canonicalRepresentation = canonicalRepresentation
    }
}

public enum IOSRuntimeTeardownStage: Int32, CaseIterable, Equatable, Sendable {
    case requested = 0
    case keyboardClosing = 1
    case eventLoopStopping = 2
    case waitingForRGSS = 3
    case joiningRGSS = 4
    case waitingForSurfaceDetachment = 5
    case destroyingRenderer = 6
    case destroyingSDL = 7
    case completed = 8
    case stalled = 9

    public var localizedDescription: String {
        switch self {
        case .requested: "Cerrando el juego"
        case .keyboardClosing: "Cerrando el teclado"
        case .eventLoopStopping: "Deteniendo los controles"
        case .waitingForRGSS, .joiningRGSS: "Esperando a que el juego termine"
        case .waitingForSurfaceDetachment: "Liberando la pantalla"
        case .destroyingRenderer: "Cerrando los gráficos"
        case .destroyingSDL: "Liberando el sonido y los controles"
        case .completed: "Juego cerrado"
        case .stalled: "El juego no responde"
        }
    }

    /// Engine-level stage names, for developer mode and bug reports.
    public var technicalDescription: String {
        switch self {
        case .requested: "Cierre solicitado"
        case .keyboardClosing: "Cerrando el teclado"
        case .eventLoopStopping: "Deteniendo la entrada"
        case .waitingForRGSS: "Esperando a RGSS"
        case .joiningRGSS: "Finalizando el hilo RGSS"
        case .waitingForSurfaceDetachment: "Desacoplando la pantalla"
        case .destroyingRenderer: "Cerrando ANGLE y Metal"
        case .destroyingSDL: "Cerrando SDL"
        case .completed: "Motor cerrado"
        case .stalled: "RGSS no responde"
        }
    }
}

public enum NativeEngineEvent: Equatable, Sendable {
    case engineTerminated
    case engineTeardownCompleted
    case engineTeardownProgress(stage: IOSRuntimeTeardownStage, elapsedSeconds: Double)
    case surfaceDetachmentRequested
    case gameRectChanged(NativeGameRect)
    case keyChanged(scancode: NativeScancode, isPressed: Bool)
    case textInputModeChanged(isActive: Bool)
    case error(String)
    case information(String)
    case paused
    case resumed
    case audioRecoveryFailed(String)
    case frameRendered
    /// A game-online session is about to connect for the first time. The
    /// engine waits for `answerNetworkConsent(allowed:)`.
    case networkConsentRequested(destination: String)
}

public protocol IOSNativeEngineControlling: Sendable {
    var linkStatus: NativeEngineLinkStatus { get }
    var buildManifest: NativeEngineBuildManifest? { get }
    func resetSession() throws
    func configure(_ configuration: NativeEngineSessionConfiguration) throws
    func selectGame(at gameURL: URL) throws
    func runtimeConfigurationAttestation()
        -> NativeRuntimeConfigurationAttestation?
    func requestPause() throws
    func requestResume() throws
    func requestTermination() throws
    func waitForEngineTeardown(timeout: Duration) async -> Bool
}

/// Typed host-side adapter for `mkxp-z-apple-mobile/src/app_bridge.h`.
///
/// Engine callbacks arrive on engine-owned threads. The event handler must
/// explicitly hop to `MainActor` before it touches UIKit or SwiftUI state.
/// The underlying engine is process-persistent, so this bridge intentionally
/// permits one callback handler installation during the process lifetime.
public final class NativeEngineBridge: @unchecked Sendable {
    public static let shared = NativeEngineBridge()

    public static let requiredEngineSymbols = [
        "mkxp_resetSessionState",
        "mkxp_applySessionConfig",
        "mkxp_setGamePath",
        "mkxp_setDebugLogPath",
        "mkxp_debugLogEnabled",
        "mkxp_requestPause",
        "mkxp_requestResume",
        "mkxp_requestPausedFrameCapture",
        "mkxp_cancelPausedFrameCapture",
        "mkxp_getSnapshotSize",
        "mkxp_copySnapshotRGBA",
        "mkxp_requestAudioRecovery",
        "mkxp_requestPresentationState",
        "mkxp_applyPresentationState",
        "mkxp_beginSurfaceMutation",
        "mkxp_endSurfaceMutation",
        "mkxp_requestFrameTimingReset",
        "mkxp_requestTerminate",
        "mkxp_confirmSurfaceDetached",
        "mkxp_injectKeyEvent",
        "mkxp_setDirectPointerEnabled",
        "mkxp_injectPointerEvent",
        "mkxp_cancelPointerEvent",
        "mkxp_invalidatePointerInputForSurfaceMutation",
        "mkxp_pushTextInput",
        "mkxp_setSafeAreaInsets",
        "mkxp_updateEmbeddedSurfaceMetrics",
        "mkxp_getGraphicsMetricsAppliedGeneration",
        "mkxp_getSDLUIKitWindow",
        "mkxp_setEngineTerminatedCallback",
        "mkxp_setEngineTeardownCompletedCallback",
        "mkxp_setEngineTeardownProgressCallback",
        "mkxp_setSurfaceDetachmentRequestedCallback",
        "mkxp_setGameRectChangedCallback",
        "mkxp_setErrorMessageCallback",
        "mkxp_setInfoMessageCallback",
        "mkxp_setKeyEventCallback",
        "mkxp_setTextInputModeCallback",
        "mkxp_setPausedCallback",
        "mkxp_setResumedCallback",
        "mkxp_setAudioRecoveryFailedCallback",
        "mkxp_setFrameRenderedCallback",
        "mkxp_signalErrorDismissed",
        "mkxp_signalInfoDismissed",
        "mkxp_isGameReady",
        "mkxp_isEngineTerminated",
        "mkxp_didEngineExitCleanly",
        "mkxp_isEngineHung",
        "mkxp_isPaused",
        "mkxp_isTextInputActive",
        "mkxp_getFrameTimingSnapshot",
        "mkxp_setFrameDiagnosticsEnabled",
        "mkxp_setRuntimeDiagnosticContext",
        "mkxp_setRuntimeEnvironment",
        "mkxp_updateDisplayTiming",

        "mkxp_requestKeyboardVisibility",
        "mkxp_setKeyboardPresented",
        "mkxp_isKeyboardPresented",
        "mkxp_getAverageFPS",
        "mkxp_getRGSSVersion",
        "mkxp_getSupportedRGSSVersionMask",
        "mkxp_getRubyVersion",
        "mkxp_getANGLEVersion",
        "mkxp_getMetalDeviceName",
        "mkxp_getActualEngineVersion",
        "mkxp_getPresentedEngineVersion",
        "mkxp_getActiveBindingSourceRevision",
        "mkxp_getActiveBindingSourceFingerprint",
        "mkxp_getActiveBindingCapabilities",
        "mkxp_getHostCapabilities",
        "mkxp_isRuntimeConfigurationAttestationReady",
        "mkxp_getRuntimeConfigurationAttestationSchemaVersion",
        "mkxp_getRuntimeConfigurationAttestationGeneration",
        "mkxp_isRuntimeConfigurationAttestationCertifiable",
        "mkxp_getRuntimeConfigurationAttestation",
        "mkxp_setShowViewportBounds",
        "mkxp_setRuntimeTimeScaleMillis",
        "mkxp_getRuntimeTimeScaleMillis",
        "mkxp_setNetworkConsentCallback",
        "mkxp_answerNetworkConsent",
    ]

    public static var linkStatus: NativeEngineLinkStatus {
        guard rpgmrBridgeIsLinked() != 0 else {
            return .unlinked(missingSymbol: currentMissingSymbol())
        }
        return .linked(contractVersion: rpgmrBridgeContractVersion())
    }

    private let callbackLock = NSLock()
    private var callbackContextPointer: UnsafeMutableRawPointer?
    private let teardownLock = NSLock()
    private var hasCompletedEngineTeardown = false

    public init() {}

    public func resetSession() throws {
        setEngineTeardownCompleted(false)
        try check(rpgmrBridgeResetSession())
        guard
            rpgmrBridgeRuntimeConfigurationAttestationReady() == 0,
            rpgmrBridgeRuntimeConfigurationAttestationGeneration() == 0
        else {
            // A stale effective configuration must never be reused by a later
            // game in the process-persistent mobile engine.
            throw NativeEngineBridgeError.nativeFailure(code: 3)
        }
    }

    public func configure(_ configuration: NativeEngineSessionConfiguration) throws {
        let managedPath = try absolutePath(for: configuration.managedConfigurationURL)
        let userDataPath = try absolutePath(for: configuration.userDataURL)
        let compatibilityVersion = configuration.compatibilityEngineVersion ?? ""
        let certifiedProfile = configuration.certifiedProfileIdentifier
        let gameContentFingerprint =
            configuration.gameContentFingerprint
        let effectResampler = configuration.audioEffectResampler
        let result = managedPath.withCString { managedPointer in
            userDataPath.withCString { userDataPointer in
                compatibilityVersion.withCString { compatibilityPointer in
                    certifiedProfile.withCString { profilePointer in
                        gameContentFingerprint.withCString {
                            fingerprintPointer in
                            effectResampler.withCString { resamplerPointer in
                                rpgmrBridgeConfigureSession(
                                    managedPointer,
                                    userDataPointer,
                                    configuration.rubyVersion.rawValue,
                                    configuration.syntaxTransformMode.rawValue,
                                    configuration.fixedFramesPerSecond,
                                    configuration.verticalAlignment.rawValue,
                                    configuration.isPostloadEnabled ? 1 : 0,
                                    configuration.usesInGameKeyboard ? 1 : 0,
                                    compatibilityPointer,
                                    configuration.networkPolicy.rawValue,
                                    profilePointer,
                                    fingerprintPointer,
                                    configuration.audioOutputLimiterEnabled ? 1 : 0,
                                    resamplerPointer,
                                    configuration.audioDiagnosticsEnabled ? 1 : 0
                                )
                            }
                        }
                    }
                }
            }
        }
        try check(result)
    }

    public func selectGame(at gameURL: URL) throws {
        let path = try absolutePath(for: gameURL)
        try path.withCString { pointer in
            try check(rpgmrBridgeSetGamePath(pointer))
        }
    }

    /// Selects the app-owned, per-session native diagnostic log. Passing nil
    /// closes it synchronously before the host rotates or removes the file.
    public func setDebugLogURL(_ logURL: URL?) throws {
        guard let logURL else {
            try check(rpgmrBridgeSetDebugLogPath(nil))
            return
        }
        let path = try absolutePath(for: logURL)
        try path.withCString { pointer in
            try check(rpgmrBridgeSetDebugLogPath(pointer))
        }
    }

    public func requestPause() throws {
        try check(rpgmrBridgeRequestPause())
    }

    public func requestResume() throws {
        try check(rpgmrBridgeRequestResume())
    }

    /// Arms the pause menu's screenshot. Call it immediately before the host's
    /// own pause closes the presentation gate while the game is still
    /// presenting; RGSS reads the frame back inside that close's drain. A
    /// resume or a reopened gate withdraws a request that was never used.
    public func requestPausedFrameCapture() throws {
        try check(rpgmrBridgeRequestPausedFrameCapture())
    }

    public func cancelPausedFrameCapture() throws {
        try check(rpgmrBridgeCancelPausedFrameCapture())
    }

    /// The frame kept for the current pause, or nil until RGSS has published
    /// it (or when this pause did not arm a capture). Only copies memory, so
    /// it is safe while the engine is paused.
    public func copyPausedFrame() -> NativePausedFrame? {
        // A frame republished between the size query and the copy is larger
        // at most once per pause; one retry covers it.
        for _ in 0..<2 {
            var width: Int32 = 0
            var height: Int32 = 0
            guard rpgmrBridgePausedFrameSize(&width, &height) == 0,
                  width > 0, height > 0
            else { return nil }
            let capacity = Int(width) * Int(height) * 4
            guard capacity <= Int(Int32.max) else { return nil }
            var bytes = Data(count: capacity)
            var copiedWidth: Int32 = 0
            var copiedHeight: Int32 = 0
            let result = bytes.withUnsafeMutableBytes { buffer -> Int32 in
                guard let base = buffer.bindMemory(to: UInt8.self).baseAddress
                else { return 2 }
                return rpgmrBridgeCopyPausedFrame(
                    base, Int32(capacity), &copiedWidth, &copiedHeight
                )
            }
            guard result == 0 else { continue }
            let copiedCount = Int(copiedWidth) * Int(copiedHeight) * 4
            guard copiedCount <= capacity else { return nil }
            return NativePausedFrame(
                width: Int(copiedWidth),
                height: Int(copiedHeight),
                rgba: Data(bytes.prefix(copiedCount))
            )
        }
        return nil
    }

    public func requestAudioRecovery() throws {
        try check(rpgmrBridgeRequestAudioRecovery())
    }

    public func requestPresentationState(
        suspended: Bool
    ) throws -> UInt64 {
        var desiredStateToken: UInt64 = 0
        try check(
            rpgmrBridgeRequestPresentationState(
                suspended ? 1 : 0,
                &desiredStateToken
            )
        )
        guard desiredStateToken != 0 else {
            throw NativeEngineBridgeError.nativeFailure(code: 3)
        }
        return desiredStateToken
    }

    public func applyPresentationState(
        desiredStateToken: UInt64
    ) throws -> NativePresentationStateApplication {
        guard desiredStateToken != 0 else {
            throw NativeEngineBridgeError.nativeFailure(code: 2)
        }
        var applied: Int32 = 0
        try check(
            rpgmrBridgeApplyPresentationState(
                desiredStateToken,
                &applied
            )
        )
        return applied != 0 ? .applied : .superseded
    }

    public func beginSurfaceMutation() throws {
        try check(rpgmrBridgeBeginSurfaceMutation())
    }

    public func endSurfaceMutation() throws {
        try check(rpgmrBridgeEndSurfaceMutation())
    }

    public func requestFrameTimingReset() throws {
        try check(rpgmrBridgeRequestFrameTimingReset())
    }

    public func requestTermination() throws {
        try check(rpgmrBridgeRequestTerminate())
    }

    public func confirmSurfaceDetached() throws {
        try check(rpgmrBridgeConfirmSurfaceDetached())
    }

    /// Waits for the native callback emitted after ANGLE and SDL's UIKit
    /// window have both been destroyed. Polling an event-backed flag keeps the
    /// wait cancellation-safe: a timeout cannot strand a continuation that
    /// fires during a later retry.
    public func waitForEngineTeardown(timeout: Duration) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while !engineTeardownCompleted, clock.now < deadline {
            guard !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return engineTeardownCompleted
    }

    public func sendKey(_ scancode: NativeScancode, isPressed: Bool) throws {
        try check(rpgmrBridgeInjectKey(scancode.rawValue, isPressed ? 1 : 0))
    }

    public func setDirectPointerEnabled(_ enabled: Bool) throws {
        try check(rpgmrBridgeSetDirectPointerEnabled(enabled ? 1 : 0))
    }

    public func sendPointer(
        phase: NativePointerPhase,
        x: Float,
        y: Float,
        sequence: UInt64
    ) throws {
        guard x.isFinite, y.isFinite, sequence > 0 else {
            throw NativeEngineBridgeError.nativeFailure(code: 2)
        }
        try check(rpgmrBridgeInjectPointer(
            phase.rawValue,
            x,
            y,
            sequence
        ))
    }

    public func cancelPointer() throws {
        try check(rpgmrBridgeCancelPointer())
    }

    public func invalidatePointerInputForSurfaceMutation() throws {
        try check(
            rpgmrBridgeInvalidatePointerInputForSurfaceMutation()
        )
    }

    public func sendText(_ text: String) throws {
        try text.withCString { pointer in
            try check(rpgmrBridgePushText(pointer))
        }
    }

    public func updateSafeAreaInsets(_ insets: NativeSafeAreaInsets) throws {
        try check(rpgmrBridgeSetSafeArea(
            insets.top,
            insets.bottom,
            insets.left,
            insets.right
        ))
    }

    public func updateEmbeddedSurfaceMetrics(
        _ metrics: IOSGameSurfaceMetrics
    ) throws {
        try check(rpgmrBridgeUpdateEmbeddedSurfaceMetrics(
            metrics.widthPoints,
            metrics.heightPoints,
            metrics.nativeScale,
            metrics.safeAreaTop,
            metrics.safeAreaBottom,
            metrics.safeAreaLeft,
            metrics.safeAreaRight,
            metrics.generation
        ))
    }

    /// The SDL-owned window is returned unretained. It is nil before SDL has
    /// created its UIKit window or while the engine is not linked.
    @MainActor
    public func sdlUIKitWindow() -> UIWindow? {
        guard let pointer = rpgmrBridgeGetSDLUIKitWindow() else { return nil }
        return Unmanaged<UIWindow>.fromOpaque(pointer).takeUnretainedValue()
    }

    public var isGameReady: Bool { rpgmrBridgeIsGameReady() != 0 }
    public var isEngineTerminated: Bool { rpgmrBridgeIsEngineTerminated() != 0 }
    public var didEngineExitCleanly: Bool { rpgmrBridgeDidEngineExitCleanly() != 0 }
    public var isEngineHung: Bool { rpgmrBridgeIsEngineHung() != 0 }
    public var isPaused: Bool { rpgmrBridgeIsPaused() != 0 }
    public var isTextInputActive: Bool { rpgmrBridgeIsTextInputActive() != 0 }
    public var isKeyboardPresented: Bool { rpgmrBridgeIsKeyboardPresented() != 0 }
    @MainActor public func requestKeyboardVisibility(_ visible: Bool) throws {
        try check(rpgmrBridgeRequestKeyboardVisibility(visible ? 1 : 0))
    }
    @MainActor public func reportKeyboardPresentation(_ visible: Bool) {
        _ = rpgmrBridgeSetKeyboardPresented(visible ? 1 : 0)
    }
    public var graphicsMetricsAppliedGeneration: UInt64 {
        rpgmrBridgeGraphicsMetricsAppliedGeneration()
    }

    public var frameTimingSnapshot: NativeFrameTimingSnapshot? {
        guard let pointer = rpgmrBridgeFrameTimingSnapshot(),
              let data = String(validatingCString: pointer)?.data(using: .utf8),
              let snapshot = try? JSONDecoder().decode(NativeFrameTimingSnapshot.self, from: data),
              snapshot.schemaVersion == 1 else { return nil }
        return snapshot
    }
    public func configureFrameDiagnostics(enabled: Bool, context: [String: String]) throws {
        try check(rpgmrBridgeSetFrameDiagnosticsEnabled(enabled ? 1 : 0))
        let data = try JSONSerialization.data(withJSONObject: context, options: [.sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else { return }
        try json.withCString { try check(rpgmrBridgeSetRuntimeDiagnosticContext($0)) }
    }
    public func setFrameDiagnosticsEnabled(_ enabled: Bool) {
        _ = rpgmrBridgeSetFrameDiagnosticsEnabled(enabled ? 1 : 0)
    }
    public func reportRuntimeEnvironment(thermal: Int, lowPower: Bool) {
        _ = rpgmrBridgeSetRuntimeEnvironment(Int32(thermal), lowPower ? 1 : 0)
    }
    @MainActor public func reportDisplayTiming(timestamp: Double, targetTimestamp: Double, maximumFPS: Int) {
        _ = rpgmrBridgeUpdateDisplayTiming(timestamp, targetTimestamp, Int32(maximumFPS))
    }
    public var diagnostics: NativeEngineDiagnostics {
        NativeEngineDiagnostics(
            averageFramesPerSecond: rpgmrBridgeAverageFPS(),
            frameTiming: frameTimingSnapshot,
            rgssVersion: Int(rpgmrBridgeRGSSVersion()),
            supportedRGSSVersionMask: Int(rpgmrBridgeSupportedRGSSMask()),
            rubyVersion: copiedString(rpgmrBridgeRubyVersion()),
            angleVersion: copiedString(rpgmrBridgeANGLEVersion()),
            metalDeviceName: copiedString(rpgmrBridgeMetalDeviceName()),
            actualEngineVersion: copiedString(rpgmrBridgeActualEngineVersion()),
            presentedEngineVersion: copiedString(rpgmrBridgePresentedEngineVersion()),
            buildManifest: buildManifest
        )
    }

    public var buildManifest: NativeEngineBuildManifest? {
        guard
            let fingerprint = copiedString(rpgmrBridgeBindingSourceFingerprint()),
            !fingerprint.isEmpty,
            fingerprint != "missing-binding"
        else { return nil }

        let sourceRevision = copiedString(rpgmrBridgeBindingSourceRevision())
        guard let sourceRevision, !sourceRevision.isEmpty,
              sourceRevision != "missing-revision" else { return nil }
        let rawCapabilities = [
            copiedString(rpgmrBridgeBindingCapabilities()),
            copiedString(rpgmrBridgeHostCapabilities())
        ]
            .compactMap { $0 }
            .flatMap { $0.split(separator: ";").map(String.init) }
        let capabilities = Set(rawCapabilities.compactMap(NativeEngineCapability.init(rawValue:)))
        let rubyVersion: RGSSRubyVersion
        switch rpgmrBridgeRubyVersion().flatMap({ String(cString: $0) }) {
        case let value? where value.hasPrefix("1.8"):
            rubyVersion = .ruby18
        case let value? where value.hasPrefix("1.9"):
            rubyVersion = .ruby19
        default:
            rubyVersion = .ruby30
        }
        return NativeEngineBuildManifest(
            platform: "ios-runtime",
            rubyVersion: rubyVersion,
            engineCommit: sourceRevision,
            sourceFingerprint: fingerprint,
            capabilities: capabilities
        )
    }

    public var processMetrics: NativeProcessMetrics {
        NativeProcessMetrics(
            totalCPUSeconds: rpgmrBridgeProcessCPUSeconds(),
            residentMemoryBytes: rpgmrBridgeResidentMemoryBytes(),
            peakMemoryBytes: rpgmrBridgePeakMemoryBytes()
        )
    }

    public func setShowViewportBounds(_ enabled: Bool) throws {
        try check(rpgmrBridgeSetShowViewportBounds(enabled ? 1 : 0))
    }

    /// The magnifier's inner area in points of the game view, or nil to
    /// hide it; `pan` picks the part of the image it shows (0...1 on each
    /// axis, 0 at the left and top edges). The engine draws the enlarged
    /// image there; the host draws the frame around it.
    public func setMagnifier(_ rect: CGRect?, pan: CGPoint, zoomMillis: Int32) throws {
        let area = rect ?? .zero
        try check(rpgmrBridgeSetMagnifier(
            rect == nil ? 0 : 1,
            Float(area.minX), Float(area.minY),
            Float(area.width), Float(area.height),
            Float(min(1, max(0, pan.x))), Float(min(1, max(0, pan.y))),
            zoomMillis
        ))
    }

    /// It can change while a game runs; the next frame uses it.
    public func setScreenFit(_ fit: NativeScreenFit) throws {
        try check(rpgmrBridgeSetScreenFit(fit.rawValue))
    }

    /// iOS asked for memory: at its next frame the game collects garbage and
    /// drops the pictures and sounds the engine keeps only to reuse them.
    public func notifyMemoryPressure() throws {
        try check(rpgmrBridgeNotifyMemoryPressure())
    }

    public func setRuntimeTimeScaleMillis(_ value: Int32) throws {
        try check(rpgmrBridgeSetRuntimeTimeScaleMillis(value))
    }

    public var runtimeTimeScaleMillis: Int32 {
        rpgmrBridgeRuntimeTimeScaleMillis()
    }

    public func runtimeConfigurationAttestation()
        -> NativeRuntimeConfigurationAttestation? {
        guard rpgmrBridgeRuntimeConfigurationAttestationReady() != 0 else {
            return nil
        }

        let generationBefore =
            rpgmrBridgeRuntimeConfigurationAttestationGeneration()
        let schemaVersion =
            rpgmrBridgeRuntimeConfigurationAttestationSchemaVersion()
        let certificationEligible =
            rpgmrBridgeRuntimeConfigurationAttestationCertifiable() != 0
        guard
            generationBefore > 0,
            let pointer = rpgmrBridgeRuntimeConfigurationAttestation(),
            let canonicalRepresentation = String(
                validatingCString: pointer
            ),
            !canonicalRepresentation.isEmpty
        else {
            return nil
        }

        // The native snapshot is immutable after publication, but read the
        // generation around the copied payload so reset/publication races can
        // only remove certification, never accept mixed sessions.
        let generationAfter =
            rpgmrBridgeRuntimeConfigurationAttestationGeneration()
        guard
            rpgmrBridgeRuntimeConfigurationAttestationReady() != 0,
            generationBefore == generationAfter
        else {
            return nil
        }

        return NativeRuntimeConfigurationAttestation(
            schemaVersion: schemaVersion,
            generation: generationAfter,
            isCertificationEligible: certificationEligible,
            canonicalRepresentation: canonicalRepresentation
        )
    }

    public func signalErrorDismissed() throws {
        try check(rpgmrBridgeSignalErrorDismissed())
    }

    public func signalInformationDismissed() throws {
        try check(rpgmrBridgeSignalInfoDismissed())
    }

    /// Answers the engine's network question for the running session.
    public func answerNetworkConsent(allowed: Bool) throws {
        try check(rpgmrBridgeAnswerNetworkConsent(allowed ? 1 : 0))
    }

    /// How long the game has gone without drawing (0 before its first frame).
    public var secondsSinceLastFrame: Double { rpgmrBridgeSecondsSinceLastFrame() }

    /// The game stands still because a server has not answered yet.
    public var isWaitingForNetwork: Bool { rpgmrBridgeIsWaitingForNetwork() != 0 }

    /// Gives the game the same failure as without a connection.
    public func cancelNetworkWaits() throws {
        try check(rpgmrBridgeCancelNetworkWaits())
    }

    public func installEventHandler(
        _ handler: @escaping @Sendable (NativeEngineEvent) -> Void,
        onSurfaceDetachmentRequested: @escaping @Sendable () -> Void = {}
    ) throws {
        callbackLock.lock()
        var retiredContext: UnsafeMutableRawPointer?
        defer {
            callbackLock.unlock()
            if let retiredContext {
                _ = rpgmrBridgeRetireCallbackContext(retiredContext)
            }
        }
        guard callbackContextPointer == nil else {
            throw NativeEngineBridgeError.callbackHandlerAlreadyInstalled
        }

        // New hosts own this reference until registration and all in-flight
        // callback snapshots retire. Legacy hosts retain the previous safe
        // process-lifetime behavior because they cannot prove quiescence.
        let context = NativeCallbackContext(
            handler: handler,
            onSurfaceDetachmentRequested: onSurfaceDetachmentRequested,
            onEngineTeardownCompleted: { [weak self] in
                self?.setEngineTeardownCompleted(true)
            }
        )
        let pointer = Unmanaged.passRetained(context).toOpaque()
        if rpgmrBridgeCallbackOwnershipSupported() != 0 {
            let result = rpgmrBridgeAdoptCallbackContext(pointer, nativeReleaseCallbackContext)
            if result != 0 {
                Unmanaged<NativeCallbackContext>.fromOpaque(pointer).release()
                try check(result)
            }
        }
        callbackContextPointer = pointer

        do {
            try check(rpgmrBridgeSetEngineTerminatedCallback(
                nativeEngineTerminatedCallback, pointer
            ))
            try check(rpgmrBridgeSetEngineTeardownCompletedCallback(
                nativeEngineTeardownCompletedCallback, pointer
            ))
            try check(rpgmrBridgeSetEngineTeardownProgressCallback(
                nativeEngineTeardownProgressCallback, pointer
            ))
            try check(rpgmrBridgeSetSurfaceDetachmentRequestedCallback(
                nativeSurfaceDetachmentRequestedCallback, pointer
            ))
            try check(rpgmrBridgeSetGameRectCallback(nativeGameRectCallback, pointer))
            try check(rpgmrBridgeSetKeyCallback(nativeKeyCallback, pointer))
            try check(rpgmrBridgeSetTextInputCallback(nativeTextInputCallback, pointer))
            try check(rpgmrBridgeSetErrorCallback(nativeErrorCallback, pointer))
            try check(rpgmrBridgeSetInfoCallback(nativeInfoCallback, pointer))
            try check(rpgmrBridgeSetPausedCallback(nativePausedCallback, pointer))
            try check(rpgmrBridgeSetResumedCallback(nativeResumedCallback, pointer))
            try check(rpgmrBridgeSetAudioRecoveryFailedCallback(
                nativeAudioRecoveryFailedCallback, pointer
            ))
            try check(rpgmrBridgeSetFrameRenderedCallback(
                nativeFrameRenderedCallback, pointer
            ))
            try check(rpgmrBridgeSetNetworkConsentCallback(
                nativeNetworkConsentCallback, pointer
            ))
        } catch {
            uninstallNativeCallbacks()
            if rpgmrBridgeCallbackOwnershipSupported() != 0 {
                retiredContext = pointer
            }
            callbackContextPointer = nil
            throw error
        }
    }

    /// Stops future delivery and releases the owned context after any callback
    /// already in progress returns. Legacy hosts keep their retained context.
    public var canStartAnotherSession: Bool {
        rpgmrBridgeCanStartAnotherSession() != 0
    }

    public func removeEventHandler() {
        callbackLock.lock()
        guard let pointer = callbackContextPointer else {
            callbackLock.unlock()
            return
        }
        uninstallNativeCallbacks()
        callbackContextPointer = nil
        callbackLock.unlock()
        // A closure's destruction can reenter this bridge; release outside its lock.
        if rpgmrBridgeCallbackOwnershipSupported() != 0 {
            _ = rpgmrBridgeRetireCallbackContext(pointer)
        }
    }

    private func uninstallNativeCallbacks() {
        _ = rpgmrBridgeSetEngineTerminatedCallback(nil, nil)
        _ = rpgmrBridgeSetEngineTeardownCompletedCallback(nil, nil)
        _ = rpgmrBridgeSetEngineTeardownProgressCallback(nil, nil)
        _ = rpgmrBridgeSetSurfaceDetachmentRequestedCallback(nil, nil)
        _ = rpgmrBridgeSetGameRectCallback(nil, nil)
        _ = rpgmrBridgeSetKeyCallback(nil, nil)
        _ = rpgmrBridgeSetTextInputCallback(nil, nil)
        _ = rpgmrBridgeSetErrorCallback(nil, nil)
        _ = rpgmrBridgeSetInfoCallback(nil, nil)
        _ = rpgmrBridgeSetPausedCallback(nil, nil)
        _ = rpgmrBridgeSetResumedCallback(nil, nil)
        _ = rpgmrBridgeSetAudioRecoveryFailedCallback(nil, nil)
        _ = rpgmrBridgeSetFrameRenderedCallback(nil, nil)
        _ = rpgmrBridgeSetNetworkConsentCallback(nil, nil)
    }

    private func absolutePath(for url: URL) throws -> String {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.isEmpty else {
            throw NativeEngineBridgeError.invalidFileURL(url)
        }
        return url.path
    }

    private func check(_ result: Int32) throws {
        switch result {
        case 0:
            return
        case 1:
            throw NativeEngineBridgeError.engineNotLinked(
                missingSymbol: Self.currentMissingSymbol()
            )
        default:
            throw NativeEngineBridgeError.nativeFailure(code: result)
        }
    }

    private static func currentMissingSymbol() -> String {
        copiedString(rpgmrBridgeMissingSymbol()) ?? "app_bridge"
    }

    private var engineTeardownCompleted: Bool {
        teardownLock.lock()
        defer { teardownLock.unlock() }
        return hasCompletedEngineTeardown
    }

    private func setEngineTeardownCompleted(_ completed: Bool) {
        teardownLock.lock()
        hasCompletedEngineTeardown = completed
        teardownLock.unlock()
    }
}

extension NativeEngineBridge: IOSNativeEngineControlling {
    public var linkStatus: NativeEngineLinkStatus {
        NativeEngineBridge.linkStatus
    }
}

private final class NativeCallbackContext: @unchecked Sendable {
    let handler: @Sendable (NativeEngineEvent) -> Void
    let onSurfaceDetachmentRequested: @Sendable () -> Void
    let onEngineTeardownCompleted: @Sendable () -> Void

    init(
        handler: @escaping @Sendable (NativeEngineEvent) -> Void,
        onSurfaceDetachmentRequested: @escaping @Sendable () -> Void,
        onEngineTeardownCompleted: @escaping @Sendable () -> Void
    ) {
        self.handler = handler
        self.onSurfaceDetachmentRequested = onSurfaceDetachmentRequested
        self.onEngineTeardownCompleted = onEngineTeardownCompleted
    }

    func send(_ event: NativeEngineEvent) {
        handler(event)
    }
}

private func callbackContext(
    from pointer: UnsafeMutableRawPointer?
) -> NativeCallbackContext? {
    guard let pointer else { return nil }
    return Unmanaged<NativeCallbackContext>.fromOpaque(pointer).takeUnretainedValue()
}

private func nativeReleaseCallbackContext(_ pointer: UnsafeMutableRawPointer?) {
    guard let pointer else { return }
    Unmanaged<NativeCallbackContext>.fromOpaque(pointer).release()
}

private func nativeEngineTerminatedCallback(_ pointer: UnsafeMutableRawPointer?) {
    callbackContext(from: pointer)?.send(.engineTerminated)
}

private func nativeEngineTeardownCompletedCallback(_ pointer: UnsafeMutableRawPointer?) {
    guard let context = callbackContext(from: pointer) else { return }
    context.onEngineTeardownCompleted()
    context.send(.engineTeardownCompleted)
}

private func nativeEngineTeardownProgressCallback(
    _ rawStage: Int32,
    _ elapsedSeconds: Double,
    _ pointer: UnsafeMutableRawPointer?
) {
    guard let stage = IOSRuntimeTeardownStage(rawValue: rawStage) else { return }
    callbackContext(from: pointer)?.send(.engineTeardownProgress(
        stage: stage,
        elapsedSeconds: elapsedSeconds
    ))
}

private func nativeSurfaceDetachmentRequestedCallback(
    _ pointer: UnsafeMutableRawPointer?
) {
    guard let context = callbackContext(from: pointer) else { return }
    // This dedicated path is intentionally independent of SwiftUI's
    // observation cycle. A one-shot native ownership handoff must still be
    // acknowledged when a sheet, orientation change, or view transition is
    // coalescing published state updates.
    context.onSurfaceDetachmentRequested()
    context.send(.surfaceDetachmentRequested)
}

private func nativeGameRectCallback(
    _ x: Float,
    _ y: Float,
    _ width: Float,
    _ height: Float,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.gameRectChanged(NativeGameRect(
        x: x,
        y: y,
        width: width,
        height: height
    )))
}

private func nativeKeyCallback(
    _ scancode: Int32,
    _ pressed: Int32,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.keyChanged(
        scancode: NativeScancode(rawValue: scancode),
        isPressed: pressed != 0
    ))
}

private func nativeTextInputCallback(
    _ active: Int32,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.textInputModeChanged(isActive: active != 0))
}

private func nativeErrorCallback(
    _ message: UnsafePointer<CChar>?,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.error(copiedString(message) ?? ""))
}

private func nativeInfoCallback(
    _ message: UnsafePointer<CChar>?,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.information(copiedString(message) ?? ""))
}

private func nativeNetworkConsentCallback(
    _ destination: UnsafePointer<CChar>?,
    _ pointer: UnsafeMutableRawPointer?
) {
    guard let context = callbackContext(from: pointer) else {
        // Nobody can ask the player: the game stays offline.
        _ = rpgmrBridgeAnswerNetworkConsent(0)
        return
    }
    context.send(.networkConsentRequested(destination: copiedString(destination) ?? ""))
}

private func nativePausedCallback(_ pointer: UnsafeMutableRawPointer?) {
    callbackContext(from: pointer)?.send(.paused)
}

private func nativeResumedCallback(_ pointer: UnsafeMutableRawPointer?) {
    callbackContext(from: pointer)?.send(.resumed)
}

private func nativeAudioRecoveryFailedCallback(
    _ message: UnsafePointer<CChar>?,
    _ pointer: UnsafeMutableRawPointer?
) {
    callbackContext(from: pointer)?.send(.audioRecoveryFailed(
        copiedString(message)
            ?? "No se ha podido recuperar el audio después del reinicio de los servicios multimedia."
    ))
}

private func nativeFrameRenderedCallback(_ pointer: UnsafeMutableRawPointer?) {
    callbackContext(from: pointer)?.send(.frameRendered)
}

private func copiedString(_ pointer: UnsafePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    return String(cString: pointer)
}

private typealias NativeVoidCallback = @convention(c) (UnsafeMutableRawPointer?) -> Void
private typealias NativeTeardownProgressCallback = @convention(c) (
    Int32, Double, UnsafeMutableRawPointer?
) -> Void
private typealias NativeGameRectCallback = @convention(c) (
    Float, Float, Float, Float, UnsafeMutableRawPointer?
) -> Void
private typealias NativeKeyCallback = @convention(c) (
    Int32, Int32, UnsafeMutableRawPointer?
) -> Void
private typealias NativeFlagCallback = @convention(c) (
    Int32, UnsafeMutableRawPointer?
) -> Void
private typealias NativeMessageCallback = @convention(c) (
    UnsafePointer<CChar>?, UnsafeMutableRawPointer?
) -> Void

@_silgen_name("rpgmr_native_bridge_contract_version")
private func rpgmrBridgeContractVersion() -> UInt32
@_silgen_name("rpgmr_native_bridge_is_linked")
private func rpgmrBridgeIsLinked() -> Int32
@_silgen_name("rpgmr_native_bridge_missing_symbol")
private func rpgmrBridgeMissingSymbol() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_reset_session")
private func rpgmrBridgeResetSession() -> Int32
@_silgen_name("rpgmr_native_bridge_configure_session")
private func rpgmrBridgeConfigureSession(
    _ managedConfigDir: UnsafePointer<CChar>,
    _ userDataDirectory: UnsafePointer<CChar>,
    _ rubyVersion: Int32,
    _ syntaxTransformMode: Int32,
    _ fixedFramesPerSecond: Int32,
    _ verticalAlignment: Int32,
    _ postloadEnabled: Int32,
    _ useInGameKeyboard: Int32,
    _ compatibilityEngineVersion: UnsafePointer<CChar>,
    _ networkPolicy: Int32,
    _ certifiedProfileIdentifier: UnsafePointer<CChar>,
    _ gameContentFingerprint: UnsafePointer<CChar>,
    _ audioOutputLimiterEnabled: Int32,
    _ audioEffectResampler: UnsafePointer<CChar>,
    _ audioDiagnosticsEnabled: Int32
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_game_path")
private func rpgmrBridgeSetGamePath(_ path: UnsafePointer<CChar>) -> Int32
@_silgen_name("rpgmr_native_bridge_set_debug_log_path")
private func rpgmrBridgeSetDebugLogPath(
    _ path: UnsafePointer<CChar>?
) -> Int32
@_silgen_name("rpgmr_native_bridge_request_pause")
private func rpgmrBridgeRequestPause() -> Int32
@_silgen_name("rpgmr_native_bridge_request_resume")
private func rpgmrBridgeRequestResume() -> Int32
@_silgen_name("rpgmr_native_bridge_request_paused_frame_capture")
private func rpgmrBridgeRequestPausedFrameCapture() -> Int32
@_silgen_name("rpgmr_native_bridge_cancel_paused_frame_capture")
private func rpgmrBridgeCancelPausedFrameCapture() -> Int32
@_silgen_name("rpgmr_native_bridge_paused_frame_size")
private func rpgmrBridgePausedFrameSize(
    _ width: UnsafeMutablePointer<Int32>,
    _ height: UnsafeMutablePointer<Int32>
) -> Int32
@_silgen_name("rpgmr_native_bridge_copy_paused_frame")
private func rpgmrBridgeCopyPausedFrame(
    _ destination: UnsafeMutablePointer<UInt8>,
    _ capacity: Int32,
    _ width: UnsafeMutablePointer<Int32>,
    _ height: UnsafeMutablePointer<Int32>
) -> Int32
@_silgen_name("rpgmr_native_bridge_request_audio_recovery")
private func rpgmrBridgeRequestAudioRecovery() -> Int32
@_silgen_name("rpgmr_native_bridge_request_presentation_state")
private func rpgmrBridgeRequestPresentationState(
    _ suspended: Int32,
    _ desiredStateToken: UnsafeMutablePointer<UInt64>
) -> Int32
@_silgen_name("rpgmr_native_bridge_apply_presentation_state")
private func rpgmrBridgeApplyPresentationState(
    _ desiredStateToken: UInt64,
    _ applied: UnsafeMutablePointer<Int32>
) -> Int32
@_silgen_name("rpgmr_native_bridge_begin_surface_mutation")
private func rpgmrBridgeBeginSurfaceMutation() -> Int32
@_silgen_name("rpgmr_native_bridge_end_surface_mutation")
private func rpgmrBridgeEndSurfaceMutation() -> Int32
@_silgen_name("rpgmr_native_bridge_request_frame_timing_reset")
private func rpgmrBridgeRequestFrameTimingReset() -> Int32
@_silgen_name("rpgmr_native_bridge_request_terminate")
private func rpgmrBridgeRequestTerminate() -> Int32
@_silgen_name("rpgmr_native_bridge_confirm_surface_detached")
private func rpgmrBridgeConfirmSurfaceDetached() -> Int32
@_silgen_name("rpgmr_native_bridge_inject_key")
private func rpgmrBridgeInjectKey(_ scancode: Int32, _ pressed: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_set_direct_pointer_enabled")
private func rpgmrBridgeSetDirectPointerEnabled(_ enabled: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_inject_pointer")
private func rpgmrBridgeInjectPointer(
    _ phase: Int32, _ x: Float, _ y: Float, _ sequence: UInt64
) -> Int32
@_silgen_name("rpgmr_native_bridge_cancel_pointer")
private func rpgmrBridgeCancelPointer() -> Int32
@_silgen_name(
    "rpgmr_native_bridge_invalidate_pointer_input_for_surface_mutation"
)
private func rpgmrBridgeInvalidatePointerInputForSurfaceMutation() -> Int32
@_silgen_name("rpgmr_native_bridge_push_text")
private func rpgmrBridgePushText(_ utf8: UnsafePointer<CChar>) -> Int32
@_silgen_name("rpgmr_native_bridge_set_safe_area")
private func rpgmrBridgeSetSafeArea(
    _ top: Float, _ bottom: Float, _ left: Float, _ right: Float
) -> Int32
@_silgen_name("rpgmr_native_bridge_update_embedded_surface_metrics")
private func rpgmrBridgeUpdateEmbeddedSurfaceMetrics(
    _ widthPoints: Double,
    _ heightPoints: Double,
    _ nativeScale: Double,
    _ safeAreaTop: Double,
    _ safeAreaBottom: Double,
    _ safeAreaLeft: Double,
    _ safeAreaRight: Double,
    _ generation: UInt64
) -> Int32
@_silgen_name("rpgmr_native_bridge_graphics_metrics_applied_generation")
private func rpgmrBridgeGraphicsMetricsAppliedGeneration() -> UInt64
@_silgen_name("rpgmr_native_bridge_get_sdl_uikit_window")
private func rpgmrBridgeGetSDLUIKitWindow() -> UnsafeMutableRawPointer?
@_silgen_name("rpgmr_native_bridge_is_game_ready")
private func rpgmrBridgeIsGameReady() -> Int32
@_silgen_name("rpgmr_native_bridge_is_engine_terminated")
private func rpgmrBridgeIsEngineTerminated() -> Int32
@_silgen_name("rpgmr_native_bridge_did_engine_exit_cleanly")
private func rpgmrBridgeDidEngineExitCleanly() -> Int32
@_silgen_name("rpgmr_native_bridge_is_engine_hung")
private func rpgmrBridgeIsEngineHung() -> Int32
@_silgen_name("rpgmr_native_bridge_is_paused")
private func rpgmrBridgeIsPaused() -> Int32
@_silgen_name("rpgmr_native_bridge_is_text_input_active")
private func rpgmrBridgeIsTextInputActive() -> Int32
@_silgen_name("rpgmr_native_bridge_average_fps")
private func rpgmrBridgeAverageFPS() -> Double
@_silgen_name("rpgmr_native_bridge_process_cpu_seconds")
private func rpgmrBridgeProcessCPUSeconds() -> Double
@_silgen_name("rpgmr_native_bridge_resident_memory_bytes")
private func rpgmrBridgeResidentMemoryBytes() -> UInt64
@_silgen_name("rpgmr_native_bridge_peak_memory_bytes")
private func rpgmrBridgePeakMemoryBytes() -> UInt64
@_silgen_name("rpgmr_native_bridge_rgss_version")
private func rpgmrBridgeRGSSVersion() -> Int32
@_silgen_name("rpgmr_native_bridge_supported_rgss_mask")
private func rpgmrBridgeSupportedRGSSMask() -> Int32
@_silgen_name("rpgmr_native_bridge_ruby_version")
private func rpgmrBridgeRubyVersion() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_angle_version")
private func rpgmrBridgeANGLEVersion() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_metal_device_name")
private func rpgmrBridgeMetalDeviceName() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_actual_engine_version")
private func rpgmrBridgeActualEngineVersion() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_presented_engine_version")
private func rpgmrBridgePresentedEngineVersion() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_binding_source_revision")
private func rpgmrBridgeBindingSourceRevision() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_binding_source_fingerprint")
private func rpgmrBridgeBindingSourceFingerprint() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_binding_capabilities")
private func rpgmrBridgeBindingCapabilities() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_host_capabilities")
private func rpgmrBridgeHostCapabilities() -> UnsafePointer<CChar>?
@_silgen_name(
    "rpgmr_native_bridge_runtime_configuration_attestation_ready"
)
private func rpgmrBridgeRuntimeConfigurationAttestationReady() -> Int32
@_silgen_name(
    "rpgmr_native_bridge_runtime_configuration_attestation_schema_version"
)
private func rpgmrBridgeRuntimeConfigurationAttestationSchemaVersion()
    -> UInt32
@_silgen_name(
    "rpgmr_native_bridge_runtime_configuration_attestation_generation"
)
private func rpgmrBridgeRuntimeConfigurationAttestationGeneration()
    -> UInt64
@_silgen_name(
    "rpgmr_native_bridge_runtime_configuration_attestation_certifiable"
)
private func rpgmrBridgeRuntimeConfigurationAttestationCertifiable()
    -> Int32
@_silgen_name(
    "rpgmr_native_bridge_runtime_configuration_attestation"
)
private func rpgmrBridgeRuntimeConfigurationAttestation()
    -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_set_show_viewport_bounds")
private func rpgmrBridgeSetShowViewportBounds(_ enabled: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_set_magnifier")
private func rpgmrBridgeSetMagnifier(
    _ visible: Int32, _ x: Float, _ y: Float, _ width: Float, _ height: Float,
    _ panX: Float, _ panY: Float, _ zoomMillis: Int32
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_screen_fit")
private func rpgmrBridgeSetScreenFit(_ fit: Int32) -> Int32

@_silgen_name("rpgmr_native_bridge_notify_memory_pressure")
private func rpgmrBridgeNotifyMemoryPressure() -> Int32
@_silgen_name("rpgmr_native_bridge_set_runtime_time_scale_millis")
private func rpgmrBridgeSetRuntimeTimeScaleMillis(_ value: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_runtime_time_scale_millis")
private func rpgmrBridgeRuntimeTimeScaleMillis() -> Int32
@_silgen_name("rpgmr_native_bridge_signal_error_dismissed")
private func rpgmrBridgeSignalErrorDismissed() -> Int32
@_silgen_name("rpgmr_native_bridge_signal_info_dismissed")
private func rpgmrBridgeSignalInfoDismissed() -> Int32
@_silgen_name("rpgmr_native_bridge_can_start_another_session")
private func rpgmrBridgeCanStartAnotherSession() -> Int32
@_silgen_name("rpgmr_native_bridge_callback_ownership_supported")
private func rpgmrBridgeCallbackOwnershipSupported() -> Int32
@_silgen_name("rpgmr_native_bridge_adopt_callback_context")
private func rpgmrBridgeAdoptCallbackContext(
    _ pointer: UnsafeMutableRawPointer?, _ release: NativeVoidCallback?
) -> Int32
@_silgen_name("rpgmr_native_bridge_retire_callback_context")
private func rpgmrBridgeRetireCallbackContext(_ pointer: UnsafeMutableRawPointer?) -> Int32
@_silgen_name("rpgmr_native_bridge_set_engine_terminated_callback")
private func rpgmrBridgeSetEngineTerminatedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_engine_teardown_completed_callback")
private func rpgmrBridgeSetEngineTeardownCompletedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_engine_teardown_progress_callback")
private func rpgmrBridgeSetEngineTeardownProgressCallback(
    _ callback: NativeTeardownProgressCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_surface_detachment_requested_callback")
private func rpgmrBridgeSetSurfaceDetachmentRequestedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_game_rect_callback")
private func rpgmrBridgeSetGameRectCallback(
    _ callback: NativeGameRectCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_key_callback")
private func rpgmrBridgeSetKeyCallback(
    _ callback: NativeKeyCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_text_input_callback")
private func rpgmrBridgeSetTextInputCallback(
    _ callback: NativeFlagCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_error_callback")
private func rpgmrBridgeSetErrorCallback(
    _ callback: NativeMessageCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_info_callback")
private func rpgmrBridgeSetInfoCallback(
    _ callback: NativeMessageCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_paused_callback")
private func rpgmrBridgeSetPausedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_resumed_callback")
private func rpgmrBridgeSetResumedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_audio_recovery_failed_callback")
private func rpgmrBridgeSetAudioRecoveryFailedCallback(
    _ callback: NativeMessageCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_frame_rendered_callback")
private func rpgmrBridgeSetFrameRenderedCallback(
    _ callback: NativeVoidCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_set_network_consent_callback")
private func rpgmrBridgeSetNetworkConsentCallback(
    _ callback: NativeMessageCallback?, _ pointer: UnsafeMutableRawPointer?
) -> Int32
@_silgen_name("rpgmr_native_bridge_answer_network_consent")
private func rpgmrBridgeAnswerNetworkConsent(_ allowed: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_seconds_since_last_frame")
private func rpgmrBridgeSecondsSinceLastFrame() -> Double
@_silgen_name("rpgmr_native_bridge_is_waiting_for_network")
private func rpgmrBridgeIsWaitingForNetwork() -> Int32
@_silgen_name("rpgmr_native_bridge_cancel_network_waits")
private func rpgmrBridgeCancelNetworkWaits() -> Int32

@_silgen_name("rpgmr_native_bridge_request_keyboard_visibility")
private func rpgmrBridgeRequestKeyboardVisibility(_ visible: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_set_keyboard_presented")
private func rpgmrBridgeSetKeyboardPresented(_ visible: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_is_keyboard_presented")
private func rpgmrBridgeIsKeyboardPresented() -> Int32

@_silgen_name("rpgmr_native_bridge_frame_timing_snapshot")
private func rpgmrBridgeFrameTimingSnapshot() -> UnsafePointer<CChar>?
@_silgen_name("rpgmr_native_bridge_set_frame_diagnostics_enabled")
private func rpgmrBridgeSetFrameDiagnosticsEnabled(_ enabled: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_set_runtime_diagnostic_context")
private func rpgmrBridgeSetRuntimeDiagnosticContext(_ json: UnsafePointer<CChar>) -> Int32
@_silgen_name("rpgmr_native_bridge_set_runtime_environment")
private func rpgmrBridgeSetRuntimeEnvironment(_ thermal: Int32, _ lowPower: Int32) -> Int32
@_silgen_name("rpgmr_native_bridge_update_display_timing")
private func rpgmrBridgeUpdateDisplayTiming(_ timestamp: Double, _ targetTimestamp: Double, _ maximumFPS: Int32) -> Int32
