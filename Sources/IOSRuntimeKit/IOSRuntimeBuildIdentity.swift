import Foundation
import PlayerCore

public struct IOSRuntimeBuildMetadata: Codable, Equatable, Sendable {
    public static let schemaVersion = 2

    public let schemaVersion: Int
    public let appVersion: String
    public let buildNumber: String
    public let rootCommit: String
    public let rootSourceFingerprint: String
    public let rootSourceState: String
    public let mobileEngineCommit: String
    public let bindingSourceFingerprint: String
    public let linkedNativeArtifactSetFingerprint: String
    public let nativeCapabilities: Set<NativeEngineCapability>

    public init(
        schemaVersion: Int = Self.schemaVersion,
        appVersion: String,
        buildNumber: String,
        rootCommit: String,
        rootSourceFingerprint: String,
        rootSourceState: String,
        mobileEngineCommit: String,
        bindingSourceFingerprint: String,
        linkedNativeArtifactSetFingerprint: String,
        nativeCapabilities: Set<NativeEngineCapability>
    ) {
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.rootCommit = rootCommit
        self.rootSourceFingerprint = rootSourceFingerprint
        self.rootSourceState = rootSourceState
        self.mobileEngineCommit = mobileEngineCommit
        self.bindingSourceFingerprint = bindingSourceFingerprint
        self.linkedNativeArtifactSetFingerprint = linkedNativeArtifactSetFingerprint
        self.nativeCapabilities = nativeCapabilities
    }
}

public struct IOSRuntimeBuildIdentityExpectation: Equatable, Sendable {
    public static let resourceName = "RPGMRRuntimeBuildIdentity"

    public let metadata: IOSRuntimeBuildMetadata
    public let installedAppVersion: String
    public let installedBuildNumber: String

    public init(
        metadata: IOSRuntimeBuildMetadata,
        installedAppVersion: String,
        installedBuildNumber: String
    ) {
        self.metadata = metadata
        self.installedAppVersion = installedAppVersion
        self.installedBuildNumber = installedBuildNumber
    }

    public var shortDescription: String {
        "App \(installedAppVersion) (\(installedBuildNumber)) · raíz " +
            "\(metadata.rootCommit.shortRevision) · motor esperado " +
            "\(metadata.mobileEngineCommit.shortRevision) · bindings " +
            "\(metadata.bindingSourceFingerprint.shortFingerprint) · objetos " +
            metadata.linkedNativeArtifactSetFingerprint.shortFingerprint
    }

    public static func load(from bundle: Bundle = .main) throws -> Self {
        guard let resourceURL = bundle.url(
            forResource: resourceName,
            withExtension: "json"
        ) else {
            throw IOSRuntimeBuildIdentityError.metadataMissing
        }
        let metadata: IOSRuntimeBuildMetadata
        do {
            metadata = try JSONDecoder().decode(
                IOSRuntimeBuildMetadata.self,
                from: Data(contentsOf: resourceURL)
            )
        } catch {
            throw IOSRuntimeBuildIdentityError.metadataInvalid
        }
        guard
            let installedAppVersion = bundle.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String,
            !installedAppVersion.isEmpty
        else {
            throw IOSRuntimeBuildIdentityError.appVersionMissing
        }
        guard
            let installedBuildNumber = bundle.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String,
            !installedBuildNumber.isEmpty
        else {
            throw IOSRuntimeBuildIdentityError.buildNumberMissing
        }
        return Self(
            metadata: metadata,
            installedAppVersion: installedAppVersion,
            installedBuildNumber: installedBuildNumber
        )
    }

    public func resolve(
        nativeManifest: NativeEngineBuildManifest
    ) throws -> IOSRuntimeBuildIdentity {
        guard metadata.schemaVersion == IOSRuntimeBuildMetadata.schemaVersion else {
            throw IOSRuntimeBuildIdentityError.schemaUnsupported(
                metadata.schemaVersion
            )
        }
        guard metadata.appVersion == installedAppVersion else {
            throw IOSRuntimeBuildIdentityError.appVersionMismatch(
                expected: metadata.appVersion,
                installed: installedAppVersion
            )
        }
        guard metadata.buildNumber == installedBuildNumber else {
            throw IOSRuntimeBuildIdentityError.buildNumberMismatch(
                expected: metadata.buildNumber,
                installed: installedBuildNumber
            )
        }
        guard metadata.mobileEngineCommit == nativeManifest.engineCommit else {
            throw IOSRuntimeBuildIdentityError.engineCommitMismatch(
                expected: metadata.mobileEngineCommit,
                linked: nativeManifest.engineCommit
            )
        }
        guard metadata.bindingSourceFingerprint == nativeManifest.sourceFingerprint else {
            throw IOSRuntimeBuildIdentityError.bindingFingerprintMismatch(
                expected: metadata.bindingSourceFingerprint,
                linked: nativeManifest.sourceFingerprint
            )
        }
        guard metadata.linkedNativeArtifactSetFingerprint.isLowercaseSHA256 else {
            throw IOSRuntimeBuildIdentityError.linkedArtifactFingerprintInvalid(
                metadata.linkedNativeArtifactSetFingerprint
            )
        }
        guard metadata.nativeCapabilities == nativeManifest.capabilities else {
            throw IOSRuntimeBuildIdentityError.capabilitiesMismatch(
                expected: metadata.nativeCapabilities.map(\.rawValue).sorted(),
                linked: nativeManifest.capabilities.map(\.rawValue).sorted()
            )
        }

        return IOSRuntimeBuildIdentity(
            appVersion: installedAppVersion,
            buildNumber: installedBuildNumber,
            rootCommit: metadata.rootCommit,
            rootSourceFingerprint: metadata.rootSourceFingerprint,
            rootSourceState: metadata.rootSourceState,
            mobileEngineCommit: nativeManifest.engineCommit,
            bindingSourceFingerprint: nativeManifest.sourceFingerprint,
            linkedNativeArtifactSetFingerprint: metadata.linkedNativeArtifactSetFingerprint,
            nativeCapabilities: nativeManifest.capabilities
        )
    }
}

public struct IOSRuntimeBuildIdentity: Equatable, Sendable {
    public let appVersion: String
    public let buildNumber: String
    public let rootCommit: String
    public let rootSourceFingerprint: String
    public let rootSourceState: String
    public let mobileEngineCommit: String
    public let bindingSourceFingerprint: String
    public let linkedNativeArtifactSetFingerprint: String
    public let nativeCapabilities: Set<NativeEngineCapability>

    public var shortDescription: String {
        "App \(appVersion) (\(buildNumber)) · raíz \(rootCommit.shortRevision) · " +
            "motor \(mobileEngineCommit.shortRevision) · bindings " +
            "\(bindingSourceFingerprint.shortFingerprint) · objetos " +
            linkedNativeArtifactSetFingerprint.shortFingerprint
    }

    public var diagnosticReport: String {
        [
            "Identidad de instalación",
            "App: \(appVersion) (\(buildNumber))",
            "Raíz: \(rootCommit) [\(rootSourceState)]",
            "Huella raíz: \(rootSourceFingerprint)",
            "Motor móvil: \(mobileEngineCommit)",
            "Bindings: \(bindingSourceFingerprint)",
            "Objetos nativos enlazados: \(linkedNativeArtifactSetFingerprint)",
            "Capacidades: \(nativeCapabilities.map(\.rawValue).sorted().joined(separator: ","))",
        ].joined(separator: "\n")
    }

    public func appending(to message: String) -> String {
        message + "\n\n" + shortDescription
    }
}

public enum IOSRuntimeBuildIdentityError: LocalizedError, Equatable, Sendable {
    case metadataMissing
    case metadataInvalid
    case appVersionMissing
    case buildNumberMissing
    case schemaUnsupported(Int)
    case appVersionMismatch(expected: String, installed: String)
    case buildNumberMismatch(expected: String, installed: String)
    case engineCommitMismatch(expected: String, linked: String)
    case bindingFingerprintMismatch(expected: String, linked: String)
    case linkedArtifactFingerprintInvalid(String)
    case capabilitiesMismatch(expected: [String], linked: [String])

    public var errorDescription: String? {
        switch self {
        case .metadataMissing:
            "Esta instalación no contiene una identidad de build verificable."
        case .metadataInvalid:
            "La identidad de build incluida en la instalación no es válida."
        case .appVersionMissing:
            "La instalación no declara su versión de aplicación."
        case .buildNumberMissing:
            "La instalación no declara su número de compilación."
        case .schemaUnsupported(let version):
            "La identidad de build usa un esquema no compatible (\(version))."
        case .appVersionMismatch(let expected, let installed):
            "La versión instalada (\(installed)) no coincide con la identidad generada (\(expected))."
        case .buildNumberMismatch(let expected, let installed):
            "La compilación instalada (\(installed)) no coincide con la identidad generada (\(expected))."
        case .engineCommitMismatch(let expected, let linked):
            "El motor enlazado (\(linked.shortRevision)) no coincide con el motor esperado (\(expected.shortRevision))."
        case .bindingFingerprintMismatch(let expected, let linked):
            "Los bindings enlazados (\(linked.shortFingerprint)) no coinciden con la build (\(expected.shortFingerprint))."
        case .linkedArtifactFingerprintInvalid(let fingerprint):
            "La huella del conjunto de objetos nativos no es un SHA-256 válido " +
                "(\(fingerprint.shortFingerprint))."
        case .capabilitiesMismatch(let expected, let linked):
            "Las capacidades enlazadas no coinciden exactamente con la build. " +
                "Esperadas: \(expected.joined(separator: ", ")). " +
                "Enlazadas: \(linked.joined(separator: ", "))."
        }
    }
}

private extension String {
    var shortRevision: String {
        String(prefix(7))
    }

    var shortFingerprint: String {
        String(prefix(12))
    }

    var isLowercaseSHA256: Bool {
        count == 64 && allSatisfy { character in
            ("0"..."9").contains(character) || ("a"..."f").contains(character)
        }
    }
}
