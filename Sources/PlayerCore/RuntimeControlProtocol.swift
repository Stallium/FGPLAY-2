import Foundation

public enum RuntimeControlMessageType: String, Codable, Sendable, CaseIterable {
    case pause
    case resume
    case applyTimeScale
    case applyPresentation
    case applyHUD
    case applyController
    case requestDiagnostics
    case createManualBackup
    /// Writes the game's current frame (or the one kept at pause) to a PNG.
    case captureFrame
    case close
    /// Launcher → helper: the player's answer to `networkConsentRequested`
    /// (`{"allowed": Bool}`).
    case answerNetworkConsent
    case acknowledged
    case state
    case controllerInventory
    case controllerCapture
    case metrics
    case closeProgress
    case settingsRequested
    /// Helper → launcher: a game-online session is about to make its first
    /// connection (`{"destination": "host" or "host:port"}`).
    case networkConsentRequested
    case error
}

public enum RuntimeControlJSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: RuntimeControlJSONValue])
    case array([RuntimeControlJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: RuntimeControlJSONValue].self) { self = .object(value) }
        else if let value = try? container.decode([RuntimeControlJSONValue].self) { self = .array(value) }
        else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Valor JSON de control no admitido.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public struct RuntimeControlMessage: Codable, Hashable, Sendable {
    public static let protocolVersion = 1
    public static let maximumEncodedBytes = 64 * 1024

    public var version: Int
    public var sequence: UInt64
    public var gameID: UUID
    public var type: RuntimeControlMessageType
    public var payload: [String: RuntimeControlJSONValue]

    public init(
        version: Int = Self.protocolVersion,
        sequence: UInt64,
        gameID: UUID,
        type: RuntimeControlMessageType,
        payload: [String: RuntimeControlJSONValue] = [:]
    ) {
        self.version = version
        self.sequence = sequence
        self.gameID = gameID
        self.type = type
        self.payload = payload
    }

    public func validated(after previousSequence: UInt64?) throws -> RuntimeControlMessage {
        guard version == Self.protocolVersion else {
            throw RuntimeControlProtocolError.unsupportedVersion(version)
        }
        guard sequence == (previousSequence ?? 0) + 1 else {
            throw RuntimeControlProtocolError.outOfOrder(
                expected: (previousSequence ?? 0) + 1,
                actual: sequence
            )
        }
        return self
    }
}

public enum RuntimeControlProtocolError: LocalizedError, Sendable {
    case oversized(Int)
    case unsupportedVersion(Int)
    case outOfOrder(expected: UInt64, actual: UInt64)
    case wrongGame
    case malformed

    public var errorDescription: String? {
        switch self {
        case let .oversized(bytes): "Mensaje de control demasiado grande: \(bytes) bytes."
        case let .unsupportedVersion(version): "Versión de protocolo de control no admitida: \(version)."
        case let .outOfOrder(expected, actual): "Secuencia de control fuera de orden: se esperaba \(expected) y llegó \(actual)."
        case .wrongGame: "El mensaje de control pertenece a otra sesión."
        case .malformed: "Mensaje de control JSON no válido."
        }
    }
}

public enum RuntimeControlCodec {
    public static func encodeLine(_ message: RuntimeControlMessage) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(message)
        guard data.count <= RuntimeControlMessage.maximumEncodedBytes else {
            throw RuntimeControlProtocolError.oversized(data.count)
        }
        data.append(0x0A)
        return data
    }

    public static func decodeLine(_ data: Data) throws -> RuntimeControlMessage {
        guard data.count <= RuntimeControlMessage.maximumEncodedBytes else {
            throw RuntimeControlProtocolError.oversized(data.count)
        }
        do {
            return try JSONDecoder().decode(RuntimeControlMessage.self, from: data)
        } catch let error as RuntimeControlProtocolError {
            throw error
        } catch {
            throw RuntimeControlProtocolError.malformed
        }
    }
}
