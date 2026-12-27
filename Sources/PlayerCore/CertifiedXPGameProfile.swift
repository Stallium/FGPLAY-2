import CryptoKit
import Foundation

public enum AudioResamplerPreference: String, Codable, Hashable, Sendable {
    case bsinc24
    case bsinc12
    case cubic
    case systemDefault
}

/// Host-owned audio policy shared by the macOS helper and the in-process iOS
/// engine. Games keep their original assets, volume and pitch; this policy
/// only controls the final OpenAL resampling/output safeguards.
public struct AudioCompatibilityPolicy: Codable, Hashable, Sendable {
    public var enablesOutputLimiter: Bool
    public var preferredEffectResampler: AudioResamplerPreference
    public var enablesDiagnosticsByDefault: Bool

    public init(
        enablesOutputLimiter: Bool = true,
        preferredEffectResampler: AudioResamplerPreference = .bsinc24,
        enablesDiagnosticsByDefault: Bool = false
    ) {
        self.enablesOutputLimiter = enablesOutputLimiter
        self.preferredEffectResampler = preferredEffectResampler
        self.enablesDiagnosticsByDefault = enablesDiagnosticsByDefault
    }

    public static let qualityProtected = AudioCompatibilityPolicy()
}

public enum NativeEngineCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case nativeBuildManifestV1 = "native_build_manifest_v1"
    case nativeHostManifestV1 = "native_host_manifest_v1"
    case nativeTextInputBridgeV2 = "native_text_input_bridge_v2"
    case iosTextInputSessionV2 = "ios_text_input_session_v2"
    case iosTextInputSessionV3 = "ios_text_input_session_v3"
    case realideaAudioUtilitiesByteIndexV1 = "realidea_audio_utilities_byte_index_v1"
    case realideaAudioUtilitiesByteReadV2 = "realidea_audio_utilities_byte_read_v2"
    case realideaGraphicsDirectoryProbeV2 = "realidea_graphics_directory_probe_v2"
    case realideaModularMenuProcReturnV1 = "realidea_modular_menu_proc_return_v1"
    case realideaLegacyProcReturnDispatchV1 = "realidea_legacy_proc_return_dispatch_v1"
    case realideaOptionalAttributeRescueV1 = "realidea_optional_attribute_rescue_v1"
    case realideaFileMixinByteReadersV1 = "realidea_file_mixin_byte_readers_v1"
    case realideaInitialFramebuffer512x384V1 = "realidea_initial_framebuffer_512x384_v1"
    case uraniumStringInputConstructorV1 = "uranium_string_input_block_constructor_v1"
    case uraniumUserDataSaveRootV1 = "uranium_user_data_save_root_v1"
    case uraniumNativeSnapshotV1 = "uranium_native_snapshot_v1"
    case saveDirectoryConstructorRemapV1 = "save_directory_constructor_remap_v1"
    case pokemonOpaloNativeTilemapScrollV1 = "pokemon_opalo_native_tilemap_scroll_v1"
    case presentationSuspensionV1 = "presentation_suspension_v1"
    case presentationSubmissionGateV2 = "presentation_submission_gate_v2"
    case presentationSubmissionGateV3 = "presentation_submission_gate_v3"
    case coordinatedEngineShutdownV1 = "coordinated_engine_shutdown_v1"
    case embeddedSurfaceTransactionV1 = "embedded_surface_transaction_v1"
    case audioLifecycleStateV2 = "audio_lifecycle_state_v2"
    case audioQualityPolicyV1 = "audio_quality_policy_v1"
    case iosDirectPointerV1 = "ios_direct_pointer_v1"
    case iosDirectPointerSemanticV2 = "ios_direct_pointer_semantic_v2"
    case runtimeTimeScaleV1 = "runtime_time_scale_v1"
    case audioTurboMuteV1 = "audio_turbo_mute_v1"
    case genericXPRecipeV1 = "generic_xp_recipe_v1"
    case runtimeConfigurationAttestationV1 =
        "runtime_configuration_attestation_v1"
}

public struct NativeEngineBuildManifest: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let platform: String
    public let rubyVersion: RGSSRubyVersion
    public let engineCommit: String
    public let sourceFingerprint: String
    public let objectSHA256: String?
    public let capabilities: Set<NativeEngineCapability>

    public init(
        schemaVersion: Int = Self.schemaVersion,
        platform: String,
        rubyVersion: RGSSRubyVersion,
        engineCommit: String,
        sourceFingerprint: String,
        objectSHA256: String? = nil,
        capabilities: Set<NativeEngineCapability>
    ) {
        self.schemaVersion = schemaVersion
        self.platform = platform
        self.rubyVersion = rubyVersion
        self.engineCommit = engineCommit
        self.sourceFingerprint = sourceFingerprint
        self.objectSHA256 = objectSHA256
        self.capabilities = capabilities
    }
}

public enum TextInputCompatibilityPolicy: String, Codable, Hashable, Sendable {
    case nativeUIKitLegacy
    case gameOwnedNative
    case inGameGrid
    case unsupported
}

/// One source of truth for a game whose runtime behavior has been inspected.
/// Both launchers consume this value so detection, Ruby selection, pacing and
/// profile-scoped shims cannot drift between iOS and macOS.
public struct GameCompatibilityPreset: Hashable, Sendable {
    public let displayName: String
    public let rubyVersion: RGSSRubyVersion
    public let screenSize: ScreenSize
    public let fixedFramesPerSecond: Int?
    public let targetFramesPerSecond: Int
    public let identityNeedles: [String]
    public let requiredFiles: [String]
    public let anyRequiredFileGroups: [[String]]
    public let admissionFixtureIdentifier: String
    public let compatibilityEngineVersion: String?
    public let textInputPolicy: TextInputCompatibilityPolicy
    public let requiredIOSNativeCapabilities: Set<NativeEngineCapability>
    public let restoresNativeAudio: Bool
    public let supportsRuby30Experiment: Bool
    public let audioPolicy: AudioCompatibilityPolicy

    public init(
        displayName: String,
        rubyVersion: RGSSRubyVersion,
        screenSize: ScreenSize,
        fixedFramesPerSecond: Int?,
        targetFramesPerSecond: Int,
        identityNeedles: [String],
        requiredFiles: [String],
        anyRequiredFileGroups: [[String]] = [],
        admissionFixtureIdentifier: String,
        compatibilityEngineVersion: String? = nil,
        textInputPolicy: TextInputCompatibilityPolicy,
        requiredIOSNativeCapabilities: Set<NativeEngineCapability> = [
            .nativeBuildManifestV1, .nativeHostManifestV1,
            .nativeTextInputBridgeV2, .iosTextInputSessionV3,
            .presentationSuspensionV1, .presentationSubmissionGateV3,
            .coordinatedEngineShutdownV1,
            .audioQualityPolicyV1,
            .iosDirectPointerV1, .iosDirectPointerSemanticV2,
            .runtimeTimeScaleV1, .audioTurboMuteV1,
            .runtimeConfigurationAttestationV1
        ],
        restoresNativeAudio: Bool = false,
        supportsRuby30Experiment: Bool = true,
        audioPolicy: AudioCompatibilityPolicy = .qualityProtected
    ) {
        self.displayName = displayName
        self.rubyVersion = rubyVersion
        self.screenSize = screenSize
        self.fixedFramesPerSecond = fixedFramesPerSecond
        self.targetFramesPerSecond = targetFramesPerSecond
        self.identityNeedles = identityNeedles
        self.requiredFiles = requiredFiles
        self.anyRequiredFileGroups = anyRequiredFileGroups
        self.admissionFixtureIdentifier = admissionFixtureIdentifier
        self.compatibilityEngineVersion = compatibilityEngineVersion
        self.textInputPolicy = textInputPolicy
        self.requiredIOSNativeCapabilities = requiredIOSNativeCapabilities
        self.restoresNativeAudio = restoresNativeAudio
        self.supportsRuby30Experiment = supportsRuby30Experiment
        self.audioPolicy = audioPolicy
    }
}

public enum CertifiedXPGameProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case pokemonZ = "pokemon_z"
    case pokemonAnil = "pokemon_anil"
    case pokemonIberia = "pokemon_iberia"
    case pokemonOpalo = "pokemon_opalo"
    case pokemonTitan = "pokemon_titan"
    case pokemonAfricanvs = "pokemon_africanvs"
    case pokemonUranium = "pokemon_uranium"
    case pokemonRejuvenation = "pokemon_rejuvenation"
    case pokemonNova = "pokemon_nova"
    case pokemonRealidea = "pokemon_realidea"
    case pokemonReminiscencia = "pokemon_reminiscencia"
    case pokemonRelict = "pokemon_relict"

    public var id: String { rawValue }
    public var identifier: String { rawValue }

    public var compatibilityPreset: GameCompatibilityPreset {
        switch self {
        case .pokemonZ:
            GameCompatibilityPreset(
                displayName: "Pokemon Z", rubyVersion: .ruby30,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: nil, targetFramesPerSecond: 60,
                identityNeedles: ["pokemon z"],
                requiredFiles: [
                    "Data/Scripts.rxdata",
                    "Graphics/Titles/custom_background.png",
                    "Graphics/Titles/custom_pokelogo.png",
                    "Graphics/Titles/pokestart.png"
                ],
                anyRequiredFileGroups: [[
                    "Audio/BGM/Intro.ogg", "Audio/BGM/IntroLogo.ogg",
                    "Audio/BGM/Titulo.ogg", "Audio/BGM/Titulo2.ogg"
                ]],
                admissionFixtureIdentifier: "native-xp:pokemon-z",
                textInputPolicy: .gameOwnedNative
            )
        case .pokemonAnil:
            GameCompatibilityPreset(
                displayName: "Pokemon Añil", rubyVersion: .ruby30,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: 60, targetFramesPerSecond: 60,
                identityNeedles: ["pokemon anil"],
                requiredFiles: [
                    "Data/Scripts.rxdata", "Graphics/Titles/title.png",
                    "Graphics/Titles/start.png"
                ],
                anyRequiredFileGroups: [[
                    "Graphics/Titles/logo1.png", "Graphics/Titles/logo2.png"
                ]],
                admissionFixtureIdentifier: "engine-detector:pokemon-anil",
                compatibilityEngineVersion: "2.4.2/d13f35c",
                textInputPolicy: .gameOwnedNative,
                supportsRuby30Experiment: false
            )
        case .pokemonIberia:
            GameCompatibilityPreset(
                displayName: "Pokemon Iberia", rubyVersion: .ruby18,
                screenSize: .init(width: 640, height: 480),
                fixedFramesPerSecond: 40, targetFramesPerSecond: 40,
                identityNeedles: ["pokemon iberia"],
                requiredFiles: Self.lukaTitleFiles,
                admissionFixtureIdentifier: "engine-detector:pokemon-iberia",
                textInputPolicy: .nativeUIKitLegacy
            )
        case .pokemonOpalo:
            GameCompatibilityPreset(
                displayName: "Pokemon Opalo", rubyVersion: .ruby18,
                screenSize: .init(width: 640, height: 480),
                fixedFramesPerSecond: 40, targetFramesPerSecond: 40,
                identityNeedles: ["pokemon opalo"],
                requiredFiles: [
                    "Data/Scripts.rxdata",
                    "Graphics/Titles/custom_background.png",
                    "Graphics/Titles/custom_pokelogo.png"
                ],
                anyRequiredFileGroups: [[
                    "Graphics/Titles/pokestart.png", "Graphics/Titles/start.png"
                ]],
                admissionFixtureIdentifier: "engine-detector:pokemon-opalo",
                textInputPolicy: .nativeUIKitLegacy,
                requiredIOSNativeCapabilities: [
                    .nativeBuildManifestV1, .nativeHostManifestV1,
                    .nativeTextInputBridgeV2, .iosTextInputSessionV3,
                    .pokemonOpaloNativeTilemapScrollV1,
                    .presentationSuspensionV1,
                    .presentationSubmissionGateV3,
                    .coordinatedEngineShutdownV1,
                    .audioQualityPolicyV1,
                    .iosDirectPointerV1, .iosDirectPointerSemanticV2,
                    .runtimeTimeScaleV1,
                    .audioTurboMuteV1,
                    .runtimeConfigurationAttestationV1
                ]
            )
        case .pokemonTitan:
            GameCompatibilityPreset(
                displayName: "Pokemon Titan", rubyVersion: .ruby18,
                screenSize: .init(width: 640, height: 480),
                fixedFramesPerSecond: 40, targetFramesPerSecond: 40,
                identityNeedles: ["pokemon titan"], requiredFiles: Self.lukaTitleFiles,
                admissionFixtureIdentifier: "engine-detector:pokemon-titan",
                textInputPolicy: .nativeUIKitLegacy
            )
        case .pokemonAfricanvs:
            GameCompatibilityPreset(
                displayName: "Pokemon Africanvs", rubyVersion: .ruby18,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: nil, targetFramesPerSecond: 60,
                identityNeedles: ["pokemon africanvs", "pokemon africanus"],
                requiredFiles: [
                    "Data/Scripts.rxdata", "Graphics/Titles/intro1.png",
                    "Graphics/Titles/custom_background.png",
                    "Graphics/Titles/custom_pokelogo.png",
                    "Graphics/Titles/pokestart.png",
                    "Graphics/Pictures/introMarill.gif"
                ],
                admissionFixtureIdentifier: "engine-detector:pokemon-africanvs",
                textInputPolicy: .nativeUIKitLegacy,
                supportsRuby30Experiment: false
            )
        case .pokemonUranium:
            GameCompatibilityPreset(
                displayName: "Pokemon Uranium", rubyVersion: .ruby18,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: nil, targetFramesPerSecond: 40,
                identityNeedles: ["pokemon uranium"],
                requiredFiles: ["Uranium.ini", "Uranium.rgssad", "Graphics", "Audio"],
                admissionFixtureIdentifier: "uranium-1.3.2:FileTests-51+EliteBattle-245",
                textInputPolicy: .nativeUIKitLegacy,
                requiredIOSNativeCapabilities: [
                    .nativeBuildManifestV1, .nativeHostManifestV1,
                    .nativeTextInputBridgeV2, .iosTextInputSessionV3,
                    .uraniumStringInputConstructorV1,
                    .uraniumUserDataSaveRootV1,
                    .uraniumNativeSnapshotV1,
                    .presentationSuspensionV1,
                    .presentationSubmissionGateV3,
                    .coordinatedEngineShutdownV1,
                    .audioQualityPolicyV1,
                    .iosDirectPointerV1, .iosDirectPointerSemanticV2,
                    .runtimeTimeScaleV1,
                    .audioTurboMuteV1,
                    .runtimeConfigurationAttestationV1
                ],
                supportsRuby30Experiment: false
            )
        case .pokemonRejuvenation:
            GameCompatibilityPreset(
                displayName: "Pokemon Rejuvenation", rubyVersion: .ruby30,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: nil, targetFramesPerSecond: 40,
                identityNeedles: ["pokemon rejuvenation", "rejuvenation"],
                requiredFiles: [
                    "Game.ini", "Data/Scripts.rxdata", "Scripts", "patch",
                    "mkxp.json", "x64-msvcrt-ruby310.dll"
                ],
                admissionFixtureIdentifier: "engine-detector:pokemon-rejuvenation",
                textInputPolicy: .gameOwnedNative,
                requiredIOSNativeCapabilities: [
                    .nativeBuildManifestV1, .nativeHostManifestV1,
                    .nativeTextInputBridgeV2, .iosTextInputSessionV3,
                    .saveDirectoryConstructorRemapV1,
                    .presentationSuspensionV1,
                    .presentationSubmissionGateV3,
                    .coordinatedEngineShutdownV1,
                    .audioQualityPolicyV1,
                    .iosDirectPointerV1, .iosDirectPointerSemanticV2,
                    .runtimeTimeScaleV1,
                    .audioTurboMuteV1,
                    .runtimeConfigurationAttestationV1
                ]
            )
        case .pokemonNova:
            GameCompatibilityPreset(
                displayName: "Pokemon Nova", rubyVersion: .ruby30,
                screenSize: .init(width: 960, height: 540),
                fixedFramesPerSecond: 60, targetFramesPerSecond: 60,
                identityNeedles: ["pokemon nova", "nova"],
                requiredFiles: [
                    "Game.ini", "mkxp.json", "preload.rb",
                    "Data/Scripts.rxdata", "Data/PluginScripts.rxdata",
                    "Data/Scripts/001_Settings.rb",
                    "Data/Scripts/001_Technical/004_Input.rb",
                    "Graphics/Kurokun_UI/Load/logo.png",
                    "x64-msvcrt-ruby310.dll"
                ],
                admissionFixtureIdentifier: "engine-detector:pokemon-nova",
                compatibilityEngineVersion: "2.4.2/d13f35c",
                textInputPolicy: .gameOwnedNative
            )
        case .pokemonRealidea:
            GameCompatibilityPreset(
                displayName: "Pokemon Realidea", rubyVersion: .ruby30,
                screenSize: .init(width: 512, height: 384),
                fixedFramesPerSecond: 40, targetFramesPerSecond: 40,
                identityNeedles: ["realidea system", "realidea"],
                requiredFiles: [
                    "Game.ini", "Data/Scripts.rxdata", "mkxp.json",
                    "x64-msvcrt-ruby300.dll", "rubyscreen.dll", "gif.dll",
                    "fluidsynth.dll",
                    "Graphics/Titles/ModularTS/logo1.png"
                ],
                admissionFixtureIdentifier: "realidea:Savestate-308",
                textInputPolicy: .nativeUIKitLegacy,
                requiredIOSNativeCapabilities: [
                    .nativeBuildManifestV1, .nativeHostManifestV1,
                    .nativeTextInputBridgeV2, .iosTextInputSessionV3,
                    .realideaAudioUtilitiesByteIndexV1,
                    .realideaAudioUtilitiesByteReadV2,
                    .realideaGraphicsDirectoryProbeV2,
                    .realideaModularMenuProcReturnV1,
                    .realideaLegacyProcReturnDispatchV1,
                    .realideaOptionalAttributeRescueV1,
                    .realideaFileMixinByteReadersV1,
                    .realideaInitialFramebuffer512x384V1,
                    .presentationSuspensionV1,
                    .presentationSubmissionGateV2,
                    .presentationSubmissionGateV3,
                    .coordinatedEngineShutdownV1,
                    .embeddedSurfaceTransactionV1,
                    .audioLifecycleStateV2,
                    .audioQualityPolicyV1,
                    .iosDirectPointerV1, .iosDirectPointerSemanticV2,
                    .runtimeTimeScaleV1,
                    .audioTurboMuteV1,
                    .runtimeConfigurationAttestationV1
                ],
                restoresNativeAudio: true
            )
        case .pokemonReminiscencia:
            GameCompatibilityPreset(
                displayName: "Pokemon Reminiscencia", rubyVersion: .ruby30,
                screenSize: .init(width: 640, height: 480),
                fixedFramesPerSecond: nil, targetFramesPerSecond: 60,
                identityNeedles: [
                    "pokemon reminiscencia", "pokémon reminiscencia",
                    "reminiscencia"
                ],
                requiredFiles: [
                    "Game.ini", "mkxp.json", "preload.rb",
                    "Data/Scripts.rxdata",
                    "Data/export/0000 Settings.rb",
                    "Data/export/0430 AudioUtilities.rb",
                    "Data/export/3600 Main.rb",
                    "Reminiscencia.exe", "x64-msvcrt-ruby310.dll",
                    "Graphics/Pictures/Titulo/LOGOINTRO.png"
                ],
                admissionFixtureIdentifier:
                    "reminiscencia-v2.3:Scripts-eb666680+Settings-13a97ed2",
                textInputPolicy: .nativeUIKitLegacy,
                restoresNativeAudio: true
            )
        case .pokemonRelict:
            GameCompatibilityPreset(
                displayName: "Pokemon Relict", rubyVersion: .ruby30,
                screenSize: .init(width: 640, height: 480),
                fixedFramesPerSecond: 60, targetFramesPerSecond: 60,
                identityNeedles: ["pokemon relict", "relict"],
                requiredFiles: [
                    "Game.ini", "mkxp.json", "Data/Scripts.rxdata",
                    "Data/Scripts/001_Settings.rb",
                    "Data/Scripts/001_Technical/004_Input.rb",
                    "Data/Scripts/997_Addons/Delta Speed Up/_Main_Script.rb",
                    "Data/Scripts/997_Addons/ArcyGame/ElvesIntro.rb",
                    "Graphics/UI/Load/logo.png", "x64-msvcrt-ruby310.dll"
                ],
                admissionFixtureIdentifier: "engine-detector:pokemon-relict",
                textInputPolicy: .gameOwnedNative
            )
        }
    }

    public var displayName: String { compatibilityPreset.displayName }
    public var rubyVersion: RGSSRubyVersion { compatibilityPreset.rubyVersion }
    public var screenSize: ScreenSize { compatibilityPreset.screenSize }
    public var customFixedFramerate: Int? { compatibilityPreset.fixedFramesPerSecond }
    public var targetFramesPerSecond: Int { compatibilityPreset.targetFramesPerSecond }
    public var customFrameSkip: Bool { false }
    public var compatibilityEngineVersion: String? { compatibilityPreset.compatibilityEngineVersion }
    public var textInputPolicy: TextInputCompatibilityPolicy { compatibilityPreset.textInputPolicy }
    public var usesLegacyTextInputBridge: Bool { textInputPolicy == .nativeUIKitLegacy }
    public var requiredIOSNativeCapabilities: Set<NativeEngineCapability> {
        compatibilityPreset.requiredIOSNativeCapabilities
    }
    public var restoresNativeAudio: Bool { compatibilityPreset.restoresNativeAudio }
    public var supportsRuby30Experiment: Bool { compatibilityPreset.supportsRuby30Experiment }
    public var audioPolicy: AudioCompatibilityPolicy { compatibilityPreset.audioPolicy }

    public func matches(detected: DetectedGame, rootURL: URL) -> Bool {
        let title = Self.normalizedIdentity(detected.title)
        let folder = Self.normalizedIdentity(rootURL.lastPathComponent)
        let preset = compatibilityPreset
        guard preset.identityNeedles.contains(where: {
            title.contains($0) || folder.contains($0)
        }) else { return false }
        guard preset.requiredFiles.allSatisfy({ Self.fileExists(relativePath: $0, in: rootURL) }) else {
            return false
        }
        guard Self.matchesClosedDistributionSignature(for: self, in: rootURL) else {
            return false
        }
        return preset.anyRequiredFileGroups.allSatisfy { group in
            group.contains { Self.fileExists(relativePath: $0, in: rootURL) }
        }
    }

    private static let lukaTitleFiles = [
        "Data/Scripts.rxdata",
        "Graphics/Titles/custom_background.png",
        "Graphics/Titles/custom_pokelogo.png",
        "Graphics/Titles/pokestart.png"
    ]

    private static func normalizedIdentity(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func fileExists(relativePath: String, in rootURL: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: rootURL.appendingPathComponent(relativePath, isDirectory: false).path(percentEncoded: false)
        )
    }

    private static func matchesClosedDistributionSignature(
        for profile: CertifiedXPGameProfile,
        in rootURL: URL
    ) -> Bool {
        guard profile == .pokemonReminiscencia else { return true }

        // Official Pokémon Reminiscencia v2.3. These seven distinctive files
        // total under 80 KiB, keeping library recognition deterministic and
        // cheap without hashing the complete game payload.
        let requiredSHA256: [String: String] = [
            "Game.ini": "6682412ea53fcb11b8bd9e8ea87757e80311dac12e98ad2c09f4ff5f9d2162ad",
            "mkxp.json": "d02ab0790dda6494f6fce96b33ba452ff2c8edac430d4aab477d1b10ca56ed5a",
            "preload.rb": "d3742035fddf06f2b2e6843ebea2031edc6e56b78b3d1329535008bd58e0a6ec",
            "Data/Scripts.rxdata": "eb666680db705ebe610d53bf1177bd6881f5f3e94bddfd4cbfb19e3994188b07",
            "Data/export/0000 Settings.rb": "13a97ed25a628ad10a8acdfd17857e4f686df3690bd8556804bc7ecc5c4d3d44",
            "Data/export/0430 AudioUtilities.rb": "bef18c00269d7d185023f6754e9477af81475fe9b96db1239064f3186d6dbd20",
            "Data/export/3600 Main.rb": "175d9a0d0dcadfa78d7377bdb99fcfbac5f4fa9947b90e0a3cc5afc3d2568f7c",
        ]

        return requiredSHA256.allSatisfy { relativePath, expectedHash in
            let url = rootURL.appendingPathComponent(relativePath, isDirectory: false)
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return false
            }
            let actualHash = SHA256.hash(data: data)
                .map { String(format: "%02x", $0) }
                .joined()
            return actualHash == expectedHash
        }
    }
}
