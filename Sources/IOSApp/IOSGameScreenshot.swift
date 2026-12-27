import CoreGraphics
import Foundation
import ImageIO
import IOSRuntimeKit
import Photos
import UniformTypeIdentifiers

/// Size of a pause-menu screenshot: the game's own resolution, or that
/// resolution enlarged by a whole factor so pixel art stays sharp.
enum IOSScreenshotScale: Int, CaseIterable, Identifiable, Sendable {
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

enum IOSScreenshotError: LocalizedError, Equatable {
    case frameUnavailable
    case tooLarge
    case encodingFailed
    case photoAccessDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .frameUnavailable:
            "No hay ninguna imagen del juego todavía. Reanuda un momento y vuelve a pausar."
        case .tooLarge:
            "La captura sería demasiado grande con ese tamaño. Elige uno menor."
        case .encodingFailed:
            "No se pudo preparar la imagen."
        case .photoAccessDenied:
            "FGplay no tiene permiso para añadir fotos. Actívalo en Ajustes › Privacidad › Fotos."
        case .saveFailed(let reason):
            "No se pudo guardar en Fotos: \(reason)"
        }
    }
}

/// What the pause menu shows about the latest "Captura".
enum IOSScreenshotStatus: Equatable {
    case idle
    case saving
    case saved(width: Int, height: Int)
    case failed(String)
}

/// Turns the frame the engine kept for this pause into a PNG for Photos.
enum IOSGameScreenshot {
    /// Nearest-neighbour enlargement of opaque top-down RGBA: every source
    /// pixel becomes a `factor` × `factor` block, with no filtering.
    static func upscaled(
        _ frame: NativePausedFrame,
        by factor: Int
    ) throws -> NativePausedFrame {
        guard factor >= 1 else { throw IOSScreenshotError.tooLarge }
        if factor == 1 { return frame }
        let width = frame.width * factor
        let height = frame.height * factor
        guard width <= NativePausedFrame.maximumDimension,
              height <= NativePausedFrame.maximumDimension
        else { throw IOSScreenshotError.tooLarge }

        let rowBytes = width * 4
        var output = Data(count: rowBytes * height)
        output.withUnsafeMutableBytes { destination in
            frame.rgba.withUnsafeBytes { source in
                guard let target = destination.baseAddress else { return }
                for y in 0..<frame.height {
                    let firstRow = target + y * factor * rowBytes
                    for x in 0..<frame.width {
                        let pixel = source.loadUnaligned(
                            fromByteOffset: (y * frame.width + x) * 4,
                            as: UInt32.self
                        )
                        for offset in 0..<factor {
                            firstRow.storeBytes(
                                of: pixel,
                                toByteOffset: (x * factor + offset) * 4,
                                as: UInt32.self
                            )
                        }
                    }
                    for copy in 1..<factor {
                        (firstRow + copy * rowBytes)
                            .copyMemory(from: firstRow, byteCount: rowBytes)
                    }
                }
            }
        }
        guard let enlarged = NativePausedFrame(
            width: width,
            height: height,
            rgba: output
        ) else { throw IOSScreenshotError.tooLarge }
        return enlarged
    }

    /// An sRGB PNG without alpha (the engine already made every pixel opaque).
    static func pngData(for frame: NativePausedFrame) throws -> Data {
        guard
            let provider = CGDataProvider(data: frame.rgba as CFData),
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(
                width: frame.width,
                height: frame.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: frame.width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.noneSkipLast.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        else { throw IOSScreenshotError.encodingFailed }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        ) else { throw IOSScreenshotError.encodingFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw IOSScreenshotError.encodingFailed
        }
        return output as Data
    }

    /// Enlarges and encodes in one step; call it off the main actor.
    static func png(
        from frame: NativePausedFrame,
        scale: IOSScreenshotScale
    ) throws -> (data: Data, width: Int, height: Int) {
        let image = try upscaled(frame, by: scale.rawValue)
        return (try pngData(for: image), image.width, image.height)
    }

    /// The engine publishes the frame inside the drain that closes the
    /// presentation gate, normally before the menu has finished appearing.
    /// A very quick tap can still arrive first, so wait a little for it.
    @MainActor
    static func waitForPausedFrame(
        timeout: Duration = .milliseconds(1500),
        copy: () -> NativePausedFrame? = { NativeEngineBridge.shared.copyPausedFrame() }
    ) async throws -> NativePausedFrame {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            if let frame = copy() { return frame }
            guard clock.now < deadline else {
                throw IOSScreenshotError.frameUnavailable
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Adds the PNG to Photos with add-only access: FGplay never reads the
    /// library. The first use shows the system prompt.
    static func saveToPhotos(_ png: Data, fileName: String) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw IOSScreenshotError.photoAccessDenied
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = fileName
                PHAssetCreationRequest.forAsset()
                    .addResource(with: .photo, data: png, options: options)
            }
        } catch {
            throw IOSScreenshotError.saveFailed(error.localizedDescription)
        }
    }

    /// "FGplay <título> 2026-10-14 18.05.09.png", without characters that
    /// Photos or the Files app would reject.
    static func fileName(gameTitle: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            .union(.controlCharacters)
        let cleanTitle = gameTitle.components(separatedBy: forbidden)
            .joined()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let title = cleanTitle.isEmpty ? "" : " \(cleanTitle.prefix(60))"
        return "FGplay\(title) \(formatter.string(from: date)).png"
    }
}
