import Foundation

/// The standard RPG Maker run-time packages (RTP) many games rely on for
/// windowskins, characters, music and sounds they do not ship themselves.
public enum RTPKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case xpStandard = "Standard"
    case vx = "RPGVX"
    case vxAce = "RPGVXAce"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .xpStandard: return "RPG Maker XP (Standard)"
        case .vx: return "RPG Maker VX"
        case .vxAce: return "RPG Maker VX Ace"
        }
    }

    /// Maps a `Game.ini` RTP value (`Standard`, `RPGVX`, `RPGVXAce`, …).
    public init?(declaredName: String) {
        let name = declaredName.lowercased().replacingOccurrences(of: " ", with: "")
        if name.contains("ace") { self = .vxAce; return }
        if name.contains("vx") { self = .vx; return }
        if name == "standard" || name.contains("xp") { self = .xpStandard; return }
        return nil
    }

    /// Files that only that RTP contains, used to recognise an imported folder.
    var signatureFiles: [String] {
        switch self {
        case .xpStandard: return ["Graphics/Windowskins/001-Blue01.png", "Graphics/Titles/001-Title01.jpg"]
        case .vx: return ["Graphics/System/Window.png", "Graphics/Characters/Actor1.png", "Audio/BGM/Battle1.mid"]
        case .vxAce: return ["Graphics/System/Window.png", "Graphics/Characters/Actor1.png", "Audio/BGM/Battle1.ogg"]
        }
    }
}

/// App-owned copies of the RTPs the player imported once, shared by every game.
public struct RTPLibrary: Sendable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    /// `Application Support/FGplay/RTP` for the current app.
    public static var standard: RTPLibrary {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return RTPLibrary(rootURL: support.appendingPathComponent("FGplay/RTP", isDirectory: true))
    }

    public func url(for kind: RTPKind) -> URL {
        rootURL.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    public func isInstalled(_ kind: RTPKind) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url(for: kind).path(percentEncoded: false),
                                              isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public var installed: [RTPKind] { RTPKind.allCases.filter(isInstalled) }

    /// Recognises which RTP a folder contains (or a folder one level inside it).
    public static func recognise(_ folder: URL) -> (kind: RTPKind, root: URL)? {
        var candidates = [folder]
        if let children = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            candidates += children.filter { $0.hasDirectoryPath }
        }
        for root in candidates {
            for kind in [RTPKind.xpStandard, .vxAce, .vx] {
                let present = kind.signatureFiles.filter {
                    FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path(percentEncoded: false))
                }.count
                if present >= 2 { return (kind, root) }
            }
        }
        return nil
    }

    /// Copies an RTP folder into the library, replacing an older copy.
    @discardableResult
    public func importRTP(from folder: URL) throws -> RTPKind {
        guard let (kind, source) = Self.recognise(folder) else {
            throw RTPLibraryError.unrecognised
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let staging = rootURL.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.copyItem(at: source, to: staging)
        let destination = url(for: kind)
        if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: destination)
        }
        return kind
    }

    public func remove(_ kind: RTPKind) throws {
        if isInstalled(kind) { try FileManager.default.removeItem(at: url(for: kind)) }
    }

    /// RTP folders for the names a game declares, in declaration order.
    public func paths(forDeclared names: [String]) -> [URL] {
        names.compactMap(RTPKind.init(declaredName:)).filter(isInstalled).map(url(for:))
    }

    /// Declared RTPs that have not been imported yet.
    public func missing(forDeclared names: [String]) -> [RTPKind] {
        var result: [RTPKind] = []
        for kind in names.compactMap(RTPKind.init(declaredName:)) where !isInstalled(kind) && !result.contains(kind) {
            result.append(kind)
        }
        return result
    }
}

public enum RTPLibraryError: LocalizedError, Equatable, Sendable {
    case unrecognised

    public var errorDescription: String? {
        switch self {
        case .unrecognised:
            return "Esta carpeta no parece un RTP de RPG Maker. Elige la carpeta que contiene Graphics y Audio del RTP de XP, VX o VX Ace."
        }
    }
}
