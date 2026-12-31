import Foundation
import UniformTypeIdentifiers

/// The compressed files a fangame is usually handed out in.
public enum GameArchiveFormat: String, CaseIterable, Sendable {
    case zip
    case rar
    case sevenZip = "7z"

    public var fileExtension: String { rawValue }

    /// Uniform type identifiers, for file pickers and document types.
    public var typeIdentifier: String {
        switch self {
        case .zip: "public.zip-archive"
        case .rar: "com.rarlab.rar-archive"
        case .sevenZip: "org.7-zip.7-zip-archive"
        }
    }

    /// What a file picker has to accept to let these files be chosen, whether
    /// or not another app declares its own type for them.
    public static var contentTypes: [UTType] {
        var types: [UTType] = []
        for format in allCases {
            for type in [UTType(format.typeIdentifier), UTType(filenameExtension: format.fileExtension)] {
                if let type, !types.contains(type) { types.append(type) }
            }
        }
        return types
    }

    /// How the app names the compressed files this build can open.
    public static var readableNames: String {
        GameArchiveExtractor.canExtract(.sevenZip) ? ".zip, .rar o .7z" : ".zip"
    }

    /// True when the name of the file says it is one of these. Only the
    /// contents decide how it is opened.
    public static func isArchiveName(_ url: URL) -> Bool {
        let name = url.pathExtension.lowercased()
        return allCases.contains { $0.fileExtension == name }
    }

    /// What the first bytes of a file say it is.
    enum Signature: Equatable {
        case archive(GameArchiveFormat)
        case windowsProgram
        case splitZIP
        case unknown
    }

    static func signature(of url: URL) -> Signature {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? handle.close() }
        let bytes = [UInt8]((try? handle.read(upToCount: 8)) ?? Data())
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) || bytes.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            return .archive(.zip)
        }
        if bytes.starts(with: [0x50, 0x4B, 0x07, 0x08]) { return .splitZIP }
        if bytes.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) { return .archive(.rar) }
        if bytes.starts(with: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .archive(.sevenZip) }
        if bytes.starts(with: [0x4D, 0x5A]) { return .windowsProgram }
        return .unknown
    }

    /// The archive format of a file, from its contents.
    static func detect(_ url: URL) throws -> GameArchiveFormat {
        switch signature(of: url) {
        case .archive(let format): return format
        case .windowsProgram: throw GameArchiveError.windowsProgram
        case .splitZIP: throw GameArchiveError.multiPart
        case .unknown:
            if let file = ConsoleGameFile(url: url) { throw GameArchiveError.nothingToPlay(file.explanation(inside: false)) }
            // "Juego.7z.002", "Juego.r01"... are pieces without a signature.
            throw isPartName(url.lastPathComponent) ? GameArchiveError.multiPart : GameArchiveError.notAnArchive
        }
    }

    /// Names given to the pieces of an archive split into several files.
    static func isPartName(_ name: String) -> Bool {
        name.range(
            of: #"(\.part0*\d+\.rar|\.[rz]\d{2,3}|\.(zip|7z|rar)\.\d{2,3})$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}

/// Why a compressed game could not be opened, in words that say what to do.
public enum GameArchiveError: LocalizedError, Equatable, Sendable {
    case notAnArchive
    case windowsProgram
    case multiPart
    case encrypted
    /// The build does not include the reader for this format.
    case formatUnavailable(GameArchiveFormat)
    /// A valid archive made with an option FGplay cannot read.
    case unsupportedVariant(GameArchiveFormat)
    case unsupportedCompression(String)
    case tooMuchMemory
    case corrupt(String)
    case unsafePath(String)
    /// It would grow out of all proportion when unpacked.
    case suspiciousSize(expandedBytes: Int64)
    case insufficientSpace(neededBytes: Int64)
    /// It opens, but there is no game to add in it.
    case nothingToPlay(String)

    public var errorDescription: String? {
        switch self {
        case .notAnArchive:
            return "El archivo no es un .zip, .rar o .7z válido. Vuelve a descargarlo."
        case .windowsProgram:
            return "Es un programa de Windows (.exe), no un juego comprimido. Si es un instalador, instala el juego en un PC y añade aquí su carpeta."
        case .multiPart:
            return "Este archivo es solo una parte de un juego dividido en varias. Descomprime todas las partes juntas en un ordenador y añade la carpeta del juego."
        case .encrypted:
            return "El archivo está protegido con contraseña. Descomprímelo primero con la contraseña y añade la carpeta del juego."
        case .formatUnavailable(let format):
            return "Esta versión de FGplay todavía no abre archivos .\(format.fileExtension). Descomprímelo primero y añade la carpeta del juego."
        case .unsupportedVariant(let format):
            return "Este .\(format.fileExtension) está comprimido de una forma que FGplay no admite. Descomprímelo primero y añade la carpeta del juego."
        case .unsupportedCompression(let name):
            return "«\(name)» usa un tipo de compresión que FGplay no admite. Descomprime el archivo primero y añade la carpeta del juego."
        case .tooMuchMemory:
            return "Este archivo necesita más memoria de la que hay disponible para descomprimirse. Descomprímelo en un ordenador y añade la carpeta del juego."
        case .corrupt(let name):
            return "El archivo está dañado o incompleto (\(name)). Vuelve a descargarlo."
        case .unsafePath(let name):
            return "El archivo intenta escribir fuera de la carpeta del juego (\(name)) y no se ha abierto. Descárgalo de la página oficial del juego."
        case .suspiciousSize(let bytes):
            return "El archivo ocuparía \(Self.size(bytes)) al descomprimirse, mucho más de lo normal, y no se ha abierto. Descárgalo de la página oficial del juego."
        case .insufficientSpace(let needed):
            return "No hay espacio suficiente para descomprimir el juego: necesita \(Self.size(needed)) libres."
        case .nothingToPlay(let reason):
            return reason
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
