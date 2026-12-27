import AppKit
import CompatibilityKit
import ImageIO
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

// Turns the player's appearance into what the pixel pieces draw with, as on
// iPhone and iPad: the console palette, the background behind the library
// and settings, the cartridge look and the pictures the player chose.

/// Pictures the player chose for the background and the cartridges, kept
/// downscaled as JPEG in FGplay 2's folder (`Appearance`).
@MainActor
final class MacAppearanceImages {
    static let shared = MacAppearanceImages()

    enum Kind: String {
        case background, cartridge

        var maximumPixelSide: Int {
            switch self {
            case .cartridge: 1024
            case .background: 3200
            }
        }
    }

    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? { "No se ha podido leer esa imagen. Prueba con otra foto." }
    }

    private var cache: [String: CGImage] = [:]
    private let folderURL: URL?

    init(folderURL: URL? = (try? AppPaths())?.rootURL.appendingPathComponent("Appearance", isDirectory: true)) {
        self.folderURL = folderURL
    }

    func image(_ fileName: String?) -> CGImage? {
        guard let url = fileURL(fileName) else { return nil }
        if let fileName, let cached = cache[fileName] { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if let fileName { cache[fileName] = image }
        return image
    }

    /// Stores a copy of the picture at `sourceURL` and returns its file name.
    /// The previous picture of the same use is deleted.
    func store(contentsOf sourceURL: URL, kind: Kind, replacing previous: String?) throws -> String {
        guard let folderURL else { throw Failure.unreadable }
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        // The thumbnail call also applies the photo's orientation.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: kind.maximumPixelSide,
        ]
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure.unreadable
        }
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let name = "\(kind.rawValue)-\(UUID().uuidString).jpg"
        let destinationURL = folderURL.appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw Failure.unreadable }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
        remove(previous)
        cache[name] = image
        return name
    }

    func remove(_ fileName: String?) {
        guard let url = fileURL(fileName), let fileName else { return }
        cache[fileName] = nil
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes every stored picture (used by "Restaurar apariencia").
    func removeAll() {
        cache.removeAll()
        if let folderURL { try? FileManager.default.removeItem(at: folderURL) }
    }

    private func fileURL(_ fileName: String?) -> URL? {
        guard let folderURL, let fileName, !fileName.isEmpty, !fileName.contains("/") else { return nil }
        return folderURL.appendingPathComponent(fileName)
    }
}

extension AppAppearancePreferences {
    /// What FGSceneBackground paints for these preferences.
    @MainActor
    var backdropSource: FGBackdropSource {
        switch background {
        case .scene:
            if sceneID != Self.pixelWorldSceneID, FGPixelScene(rawValue: sceneID) != nil {
                return .scene(sceneID)
            }
            return .pixelWorld
        case .custom:
            if let image = MacAppearanceImages.shared.image(customBackgroundFile) {
                return .picture(image)
            }
            return .pixelWorld
        case .solid:
            return .color(backgroundColor.color)
        case .softGradient:
            return .gradient(
                backgroundColor.color,
                resolvedAccent.color.opacity(contrast == .high ? 0.30 : 0.16)
            )
        case .system:
            return .clear
        }
    }

    @MainActor
    var cartridgeLook: FGCartridgeLook {
        FGCartridgeLook(
            style: cartridgeStyle,
            texture: MacAppearanceImages.shared.image(customCartridgeFile)
        )
    }

    /// Plastic for a game's cartridge according to the chosen colour mode.
    func cartridgePlastic(accent: AppRGBAColor?, id: UUID) -> Color {
        switch cartridgeColorMode {
        case .artwork: FG.cartridgePlastic(accent: accent, id: id)
        case .theme: FG.cartridgeColor(for: id)
        case .custom: cartridgeColor.color
        }
    }

    /// White captions read well over a scene or a photo, not over a plain
    /// or system background.
    var isPictureBackground: Bool {
        background == .scene || background == .custom
    }
}

/// Applies the appearance to everything below: palette, background,
/// cartridges. Put once at the root of each window.
private struct MacAppearanceEnvironment: ViewModifier {
    let preferences: AppAppearancePreferences

    func body(content: Content) -> some View {
        let palette = preferences.theme.palette
        // Before any child draws, so FG colours resolve to this theme.
        let _ = FGPalette.activate(palette)
        content
            .environment(\.fgPalette, palette)
            .environment(\.fgBackdrop, preferences.backdropSource)
            .environment(\.fgCartridgeLook, preferences.cartridgeLook)
            .environment(\.fgLogo, preferences.logo)
            .fgLandscape(preferences.valleyHour, in: preferences.scenery)
    }
}

extension View {
    func fgAppearance(_ preferences: AppAppearancePreferences) -> some View {
        modifier(MacAppearanceEnvironment(preferences: preferences))
    }
}

extension AppLogo {
    /// Drawn on the macOS icon grid; `nil` is the app's own icon.
    var dockIconName: String? {
        switch self {
        case .hero: nil
        case .grass: "FGDockIconGrass"
        case .letters: "FGDockIconLetters"
        }
    }
}
