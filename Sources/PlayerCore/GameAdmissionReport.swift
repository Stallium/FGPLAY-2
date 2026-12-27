import Foundation

public enum GameAdmissionState: String, Codable, Hashable, Sendable {
    case candidate
    case blocked
    case certified
}

public enum GameAdmissionCheckState: String, Codable, Hashable, Sendable {
    case passed
    case pending
    case failed
}

public enum GameAdmissionCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case nativeEngine = "native_engine"
    case engineDetection = "engine_detection"
    case scriptCompatibility = "script_compatibility"
    case warningFloods = "warning_floods"
    case windowsDependencies = "windows_dependencies"
    case textInput = "text_input"
    case audio = "audio"
    case framePacing = "frame_pacing"
    case resources = "resources"
    case saves = "saves"
    case lifecycle = "lifecycle"
    case shutdown = "shutdown"
    case controls = "controls"
    case externalServices = "external_services"
    case bootstrap = "bootstrap"
    case performance = "performance"
}

public struct GameAdmissionCheck: Codable, Hashable, Sendable, Identifiable {
    public let category: GameAdmissionCategory
    public let state: GameAdmissionCheckState
    public let summary: String

    public var id: GameAdmissionCategory { category }

    public init(
        category: GameAdmissionCategory,
        state: GameAdmissionCheckState,
        summary: String
    ) {
        self.category = category
        self.state = state
        self.summary = summary
    }
}

public struct GameAdmissionReport: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let profileIdentifier: String
    public let createdAt: Date
    public let state: GameAdmissionState
    public let checks: [GameAdmissionCheck]

    public init(
        schemaVersion: Int = Self.schemaVersion,
        profileIdentifier: String,
        createdAt: Date = Date(),
        checks: [GameAdmissionCheck]
    ) {
        self.schemaVersion = schemaVersion
        self.profileIdentifier = profileIdentifier
        self.createdAt = createdAt
        self.checks = checks
        let categories = Set(checks.map(\.category))
        if schemaVersion != Self.schemaVersion || categories.count != checks.count ||
            checks.contains(where: { $0.state == .failed }) {
            state = .blocked
        } else if categories == Set(GameAdmissionCategory.allCases),
                  checks.allSatisfy({ $0.state == .passed }) {
            state = .certified
        } else {
            state = .candidate
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profileIdentifier, createdAt, state, checks
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.schemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: values,
                debugDescription: "Versión de informe de admisión desconocida."
            )
        }
        // Preserve the Codable wire format, but a persisted claim of
        // certification cannot override the actual category coverage/results.
        _ = try values.decode(GameAdmissionState.self, forKey: .state)
        self.init(
            schemaVersion: version,
            profileIdentifier: try values.decode(String.self, forKey: .profileIdentifier),
            createdAt: try values.decode(Date.self, forKey: .createdAt),
            checks: try values.decode([GameAdmissionCheck].self, forKey: .checks)
        )
    }

    public var missingCategories: [GameAdmissionCategory] {
        let present = Set(checks.map(\.category))
        return GameAdmissionCategory.allCases.filter { !present.contains($0) }
    }
}

public enum GameAdmissionContract {
    /// Static requirements that every newly registered game can prove without
    /// shipping the game itself. Physical/runtime checks remain pending until
    /// a signed admission report supplies their evidence.
    public static func report(for profile: CertifiedXPGameProfile) -> GameAdmissionReport {
        let preset = profile.compatibilityPreset
        let inputPreset = GameInputPreset.preset(for: profile)
        let commonCapabilities: Set<NativeEngineCapability> = [
            .nativeBuildManifestV1, .nativeHostManifestV1,
            .nativeTextInputBridgeV2, .iosTextInputSessionV3,
            .presentationSuspensionV1, .presentationSubmissionGateV3,
            .audioQualityPolicyV1,
            .iosDirectPointerV1, .iosDirectPointerSemanticV2,
            .runtimeTimeScaleV1, .audioTurboMuteV1
        ]
        let nativeState: GameAdmissionCheckState =
            preset.requiredIOSNativeCapabilities.isSuperset(of: commonCapabilities)
                ? .passed : .failed
        let textState: GameAdmissionCheckState =
            preset.textInputPolicy == .unsupported ? .failed : .passed
        let detectionState: GameAdmissionCheckState =
            !preset.identityNeedles.isEmpty && !preset.requiredFiles.isEmpty
                ? .passed : .failed
        let controlsState: GameAdmissionCheckState = inputPreset.revision > 0
            ? .passed : .failed
        let fixtureState: GameAdmissionCheckState =
            preset.admissionFixtureIdentifier.isEmpty ? .failed : .passed

        return GameAdmissionReport(profileIdentifier: profile.identifier, checks: [
            .init(category: .nativeEngine, state: nativeState,
                  summary: "Capacidades nativas versionadas declaradas"),
            .init(category: .engineDetection, state: detectionState,
                  summary: "Identidad, Ruby y archivos mínimos declarados"),
            .init(category: .scriptCompatibility, state: fixtureState,
                  summary: "Fixture: \(preset.admissionFixtureIdentifier)"),
            .init(category: .warningFloods, state: .pending,
                  summary: "Requiere sesión sin avisos repetidos"),
            .init(category: .windowsDependencies, state: .pending,
                  summary: "Requiere inventario Win32 del juego"),
            .init(category: .textInput, state: textState,
                  summary: "Política de entrada: \(preset.textInputPolicy.rawValue)"),
            .init(category: .audio, state: .pending,
                  summary: "Requiere recorrido BGM/SE/MIDI y rutas"),
            .init(category: .framePacing,
                  state: preset.targetFramesPerSecond > 0 ? .passed : .failed,
                  summary: "Objetivo temporal declarado"),
            .init(category: .resources, state: .pending,
                  summary: "Requiere validar capitalización, fuentes, GIF y tilemaps"),
            .init(category: .saves, state: .pending,
                  summary: "Requiere guardar, cargar, backup y restauración"),
            .init(category: .lifecycle, state: .pending,
                  summary: "Requiere captura, teclado, suspensión y reanudación"),
            .init(category: .shutdown, state: .pending,
                  summary: "Requiere cierre limpio y retorno a biblioteca"),
            .init(category: .controls, state: controlsState,
                  summary: "Preset de entrada versionado"),
            .init(category: .externalServices, state: .pending,
                  summary: "Requiere auditar red, Discord y actualizadores"),
            .init(category: .bootstrap, state: .pending,
                  summary: "Requiere preload/postload sin errores"),
            .init(category: .performance, state: .pending,
                  summary: "Requiere CPU, memoria, FPS y procesos residuales")
        ])
    }
}
