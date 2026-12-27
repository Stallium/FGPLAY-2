import CoreGraphics
import Foundation
import ImageIO
import RGSSRuntimeKit
import UniformTypeIdentifiers

/// Size of a screenshot: the game's own resolution, or that resolution
/// enlarged by a whole factor so pixel art stays sharp (as on iPhone).
enum MacScreenshotScale: Int, CaseIterable, Identifiable, Sendable {
    case native = 1
    case double = 2
    case triple = 3
    case quadruple = 4

    static let storageKey = "fgplay.screenshotScale"

    var id: Int { rawValue }

    var title: String {
        self == .native ? "Tamaño original" : "×\(rawValue)"
    }
}

/// What the player panel shows about the latest screenshot.
enum MacScreenshotStatus: Equatable {
    case idle
    case saving
    case saved(URL, width: Int, height: Int)
    case failed(String)
}

enum MacScreenshotError: LocalizedError {
    case unreadableFrame
    case tooLarge
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFrame: "No se ha podido leer la imagen del juego."
        case .tooLarge: "La captura sería demasiado grande con ese tamaño. Elige uno menor."
        case .writeFailed(let reason): "No se ha podido guardar la captura: \(reason)"
        }
    }
}

/// Saves the game's frame as a PNG in Pictures › FGplay 2 › <game>.
enum MacGameScreenshot {
    static let maximumDimension = 8_192

    struct Saved: Equatable {
        let url: URL
        let width: Int
        let height: Int
    }

    @MainActor
    static func save(
        from session: RGSSLaunchSession,
        gameTitle: String,
        scale: MacScreenshotScale,
        now: Date = Date()
    ) async throws -> Saved {
        let frameURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fgplay-frame-\(UUID().uuidString).png", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: frameURL) }
        _ = try await session.captureFrame(to: frameURL)
        let directory = try picturesDirectory(for: gameTitle)
        let destination = uniqueURL(in: directory, name: "\(fileSafe(gameTitle)) \(timestamp(now))")
        return try await Task.detached(priority: .userInitiated) {
            try write(frameAt: frameURL, scaledBy: scale.rawValue, to: destination)
        }.value
    }

    /// Nearest-neighbour enlargement: every game pixel becomes a
    /// `factor` × `factor` block, with no filtering.
    nonisolated static func write(frameAt source: URL, scaledBy factor: Int, to destination: URL) throws -> Saved {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let frame = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
        else {
            throw MacScreenshotError.unreadableFrame
        }
        let width = frame.width * factor
        let height = frame.height * factor
        guard factor >= 1, width <= maximumDimension, height <= maximumDimension else {
            throw MacScreenshotError.tooLarge
        }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw MacScreenshotError.unreadableFrame
        }
        context.interpolationQuality = .none
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(
                  destination as CFURL,
                  UTType.png.identifier as CFString,
                  1,
                  nil
              )
        else {
            throw MacScreenshotError.writeFailed("no se pudo crear el archivo")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else {
            throw MacScreenshotError.writeFailed("no se pudo escribir el PNG")
        }
        return Saved(url: destination, width: width, height: height)
    }

    /// Pictures › FGplay 2 › <game>. `RPGMR_SCREENSHOT_ROOT` replaces
    /// Pictures › FGplay 2 for isolated test runs.
    static func picturesDirectory(for gameTitle: String) throws -> URL {
        let root: URL
        if let override = ProcessInfo.processInfo.environment["RPGMR_SCREENSHOT_ROOT"], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            guard let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first else {
                throw MacScreenshotError.writeFailed("no se encuentra la carpeta Imágenes")
            }
            root = pictures.appendingPathComponent("FGplay 2", isDirectory: true)
        }
        let directory = root.appendingPathComponent(fileSafe(gameTitle), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw MacScreenshotError.writeFailed(error.localizedDescription)
        }
        return directory
    }

    /// "Pokémon Z: Edición/2" → "Pokémon Z- Edición-2".
    static func fileSafe(_ title: String) -> String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Juego" : cleaned
    }

    /// "2026-10-30 a las 12.34.56", as macOS names its own screenshots.
    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "yyyy-MM-dd 'a las' HH.mm.ss"
        return formatter.string(from: date)
    }

    private static func uniqueURL(in directory: URL, name: String) -> URL {
        var candidate = directory.appendingPathComponent("\(name).png", isDirectory: false)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(name) (\(counter)).png", isDirectory: false)
            counter += 1
        }
        return candidate
    }
}
