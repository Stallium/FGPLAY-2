import Foundation
import PlayerCore

/// What came from another data folder of FGplay.
public struct CopiedLibrary: Equatable, Sendable {
    /// Titles of the games added to this library.
    public var added: [String] = []
    /// Games this library already had: they stay as they are here.
    public var alreadyHere: [String] = []
    /// Games played from their own folder. Their saves came; the folder has to
    /// be linked again, because only the player can open it to this app.
    public var linked: [String] = []
    /// Games that could not be copied, with the reason.
    public var failed: [String] = []

    public init() {}
}

public enum EarlierLibraryError: LocalizedError {
    case notALibrary

    public var errorDescription: String? {
        "En esa carpeta no hay una biblioteca de FGplay. Elige la carpeta «\(AppPaths.appFolderName)»."
    }
}

/// Copies games, saves and settings out of the data folder of another FGplay.
/// It only reads there: that folder stays exactly as it was. Here, nothing that
/// already exists is replaced, and each file or folder appears whole or not at
/// all, so copying again after an interruption goes on where it was.
struct EarlierLibraryCopy: Sendable {
    let sourceURL: URL
    let appPaths: AppPaths

    init(chosen: URL, appPaths: AppPaths) throws {
        // The folder itself, or the one that holds it.
        let candidates = [chosen, chosen.appendingPathComponent(AppPaths.appFolderName, isDirectory: true)]
        guard let source = candidates.first(where: {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("library.json").path)
        }), source.resolvingSymlinksInPath() != appPaths.rootURL.resolvingSymlinksInPath() else {
            throw EarlierLibraryError.notALibrary
        }
        sourceURL = source
        self.appPaths = appPaths
    }

    /// The RTPs and the settings every game starts from.
    func copyShared() throws {
        for kind in RTPKind.allCases { try copy("RTP/\(kind.rawValue)") }
        try copy("Settings/global.json")
    }

    /// Everything FGplay keeps for `record`, its own copy of the game included.
    /// Nil when the game was linked, and so is not in that folder.
    func copy(_ record: GameRecord) throws -> GameRecord? {
        let id = record.id.uuidString
        for path in [
            "Saves/\(id)", "SaveRecords/\(id)", "SaveBackups/\(id)", "LegacySaves/\(id)", id,
            "Settings/Games/\(id).json", "ControllerProfiles/\(id).json", "ControllerProfiles/Legacy/\(id)"
        ] { try copy(path) }

        let gamePath = "ImportedGames/\(id)"
        guard record.sourceMode == .imported,
              FileManager.default.fileExists(atPath: sourceURL.appendingPathComponent(gamePath).path) else {
            try recordOwner(ofLinked: record)
            return nil
        }
        try copy("Artwork/\(id)")
        try copy("ImportManifests/\(id).json")
        try copy(gamePath)
        var copied = record
        copied.importedURL = here(record.importedURL) ?? appPaths.rootURL.appendingPathComponent(gamePath, isDirectory: true)
        copied.iconURL = here(record.iconURL)
        return copied
    }

    /// Lets a linked game find its saves when the player adds its folder again.
    private func recordOwner(ofLinked record: GameRecord) throws {
        let records = GameSaveRecords(appPaths: appPaths)
        guard records.owner(of: record.id) == nil else { return }
        let recipe = record.runtimeKind == .gm8 ? GameRuntimeRecipe.gameMaker8 : GameRuntimeRecipe(genericXP: .ruby18)
        try records.record(SaveOwner(title: record.title, engine: record.engine, recipe: recipe, content: nil), of: record.id)
    }

    /// The same file in this library, wherever the other one was.
    private func here(_ url: URL?) -> URL? {
        guard let path = url?.path(percentEncoded: false),
              let folder = ["/ImportedGames/", "/Artwork/"].compactMap({ path.range(of: $0) }).first else { return nil }
        let relative = String(path[path.index(after: folder.lowerBound)...])
        let copied = appPaths.rootURL.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: copied.path) ? copied : nil
    }

    private func copy(_ path: String) throws {
        let fileManager = FileManager.default
        let source = sourceURL.appendingPathComponent(path), destination = appPaths.rootURL.appendingPathComponent(path)
        guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: destination.path) else { return }
        let folder = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let unfinished = folder.appendingPathComponent(".copia-\(UUID().uuidString)")
        do {
            // On the same disk APFS shares the bytes: quick, and takes no room.
            try fileManager.copyItem(at: source, to: unfinished)
            try fileManager.moveItem(at: unfinished, to: destination)
        } catch {
            try? fileManager.removeItem(at: unfinished)
            throw error
        }
    }
}
