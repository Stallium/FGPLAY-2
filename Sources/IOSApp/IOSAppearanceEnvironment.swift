import PlayerCore
import SwiftUI
import UIKit

// Turns the player's appearance into what the pixel pieces draw with: the
// console palette, the background behind the library and settings, the
// cartridge look and the pictures the player chose.

/// Pictures the player chose for the background, cartridges and the space
/// around the game. Kept downscaled as JPEG in Application Support (never in
/// Documents, so they do not appear among the games in the Files app).
@MainActor
final class IOSAppearanceImages {
    static let shared = IOSAppearanceImages()

    enum Kind: String {
        case background, cartridge, gameBackdrop

        var maximumPixelSide: CGFloat {
            switch self {
            case .cartridge: 1024
            case .background, .gameBackdrop: 2400
            }
        }
    }

    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? { "No se ha podido leer esa imagen. Prueba con otra foto." }
    }

    private var cache: [String: CGImage] = [:]

    private var folderURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FGplayAppearance", isDirectory: true)
    }

    func image(_ fileName: String?) -> CGImage? {
        guard let fileName, !fileName.isEmpty, !fileName.contains("/") else { return nil }
        if let cached = cache[fileName] { return cached }
        let url = folderURL.appendingPathComponent(fileName)
        guard let image = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        cache[fileName] = image
        return image
    }

    /// Stores a picture and returns its file name. The previous picture of
    /// the same use is deleted.
    func store(_ data: Data, kind: Kind, replacing previous: String?) throws -> String {
        guard let source = UIImage(data: data) else { throw Failure.unreadable }
        let largest = max(source.size.width * source.scale, source.size.height * source.scale)
        let factor = min(1, kind.maximumPixelSide / max(largest, 1))
        let size = CGSize(
            width: (source.size.width * source.scale * factor).rounded(),
            height: (source.size.height * source.scale * factor).rounded()
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Drawing also applies the photo's orientation.
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.88) else { throw Failure.unreadable }
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let name = "\(kind.rawValue)-\(UUID().uuidString).jpg"
        try jpeg.write(to: folderURL.appendingPathComponent(name), options: .atomic)
        remove(previous)
        if let cgImage = rendered.cgImage { cache[name] = cgImage }
        return name
    }

    func remove(_ fileName: String?) {
        guard let fileName, !fileName.isEmpty, !fileName.contains("/") else { return }
        cache[fileName] = nil
        try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(fileName))
    }

    /// Forgets the decoded pictures (some 17 MB per background). They are read
    /// from their files again when shown.
    func releaseMemory() {
        cache.removeAll()
    }

    /// Deletes every stored picture (used by "Restaurar apariencia").
    func removeAll() {
        cache.removeAll()
        try? FileManager.default.removeItem(at: folderURL)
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
            if let image = IOSAppearanceImages.shared.image(customBackgroundFile) {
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
            texture: IOSAppearanceImages.shared.image(customCartridgeFile)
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
}

/// Applies the appearance to everything below: palette, background,
/// cartridges. Put once at the root of the app.
private struct IOSAppearanceEnvironment: ViewModifier {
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
        modifier(IOSAppearanceEnvironment(preferences: preferences))
    }
}

/// What fills the screen around the game picture.
struct IOSGameBackdropView: View {
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    var body: some View {
        Group {
            switch appearance.preferences.gameBackdrop {
            case .console:
                // Under the console's shell; seen only while the screen turns.
                Color(rgb: FGConsolePlastic.bezel)
            case .black:
                Color.black
            case .scene:
                // Dimmed so the game stays the brightest thing on screen.
                FGSceneBackground()
                    .overlay(Color.black.opacity(0.4))
            case .custom:
                if let image = IOSAppearanceImages.shared.image(appearance.preferences.customGameBackdropFile) {
                    GeometryReader { proxy in
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                    .overlay(Color.black.opacity(0.3))
                } else {
                    Color.black
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
