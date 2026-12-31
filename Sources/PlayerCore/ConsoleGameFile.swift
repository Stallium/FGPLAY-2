import Foundation
import UniformTypeIdentifiers

/// A game for a console, told by the name of its file. FGplay does not play
/// them: it recognises them only to say so in plain words.
public struct ConsoleGameFile: Sendable, Equatable {
    public let name: String
    public let console: String

    /// Only extensions that nothing in a PC game uses.
    private static let consoles: [(name: String, extensions: [String])] = [
        ("Nintendo DS", ["nds", "dsi", "srl"]),
        ("Nintendo 3DS", ["3ds", "3dsx", "cia", "cci", "cxi"]),
        ("Game Boy Advance", ["gba", "agb"]),
        ("Game Boy Color", ["gbc", "cgb"]),
        ("Game Boy", ["gb"]),
        ("NES", ["nes", "fds", "unf"]),
        ("Super Nintendo", ["sfc", "smc"]),
        ("Nintendo 64", ["n64", "z64", "v64"]),
        ("GameCube o Wii", ["gcm", "rvz", "wbfs"]),
        ("Nintendo Switch", ["nsp", "nsz", "xci"]),
        ("Mega Drive", ["smd"]),
        ("Master System", ["sms"]),
        ("Game Gear", ["gg"]),
        ("PSP", ["cso", "pbp"]),
    ]

    public init?(name: String) {
        let suffix = (name as NSString).pathExtension.lowercased()
        // "._Juego.nds" is only what a Mac adds beside the file.
        guard !name.hasPrefix("."), let console = Self.consoles.first(where: { $0.extensions.contains(suffix) }) else { return nil }
        self.name = name
        self.console = console.name
    }

    /// A folder is never one, whatever its name ends in.
    public init?(url: URL) {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? url.hasDirectoryPath
        guard !isFolder else { return nil }
        self.init(name: url.lastPathComponent)
    }

    /// What to tell whoever opens it, alone or `inside` something else.
    public func explanation(inside: Bool) -> String {
        (inside ? "Dentro hay un juego de \(console) («\(name)»)." : "Es un juego de \(console).")
            + " FGplay abre juegos de PC hechos con RPG Maker o GameMaker 8, no juegos de consola."
    }

    /// Lets a file picker choose them: greyed out they would explain nothing.
    public static var contentTypes: [UTType] {
        consoles.flatMap(\.extensions).compactMap { UTType(filenameExtension: $0) }
    }
}
