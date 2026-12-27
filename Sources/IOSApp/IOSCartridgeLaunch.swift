import ImageIO
import PlayerCore
import SwiftUI
import UIKit

/// The scene of the cartridge going in, over a game that is loading.
struct IOSCartridgeLaunch: View {
    let game: IOSImportedGame
    let isReady: Bool
    let hapticsEnabled: Bool
    let onFinished: () -> Void
    let onLeave: () -> Void
    /// The engine can take the app now.
    let onPlugged: () -> Void
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @State private var cover: UIImage?

    static func isWanted(for game: IOSImportedGame) -> Bool {
        !game.isAutomationFixture && UserDefaults.standard.object(forKey: FGCartridgeLaunchPreference.storageKey) as? Bool ?? true
    }

    var body: some View {
        FGCartridgeLaunch(
            title: game.title,
            plastic: appearance.preferences.cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id),
            isReady: isReady,
            hasCover: game.artworkURL != nil,
            onFinished: onFinished,
            onLeave: onLeave,
            onClick: {
                if hapticsEnabled { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
            },
            onPlugged: onPlugged
        ) {
            if let cover {
                // Exactly the frame it is given, whatever its proportions.
                Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipped()
            } else if game.artworkURL == nil {
                FGArtworkPlaceholder(title: game.title)
            } else {
                // For an instant, while it is read.
                Color(rgb: 0x1A1026)
            }
        }
        // The library's covers are let go while a game runs; this one is
        // read on its own and leaves with the scene.
        .task {
            guard let url = game.artworkURL else { return }
            cover = await Task.detached(priority: .userInitiated) { Self.picture(at: url) }.value
        }
    }

    private nonisolated static func picture(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 720,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// What waits for the cartridge to be in.
@MainActor
final class IOSLaunchGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        let released = waiting
        waiting = []
        released.forEach { $0.resume() }
    }

    /// The scene may never come: a notice goes first, or somebody left.
    func wait(atMost seconds: Double) async {
        guard !isOpen else { return }
        let limit = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { self?.open() }
        }
        await withCheckedContinuation { waiting.append($0) }
        limit.cancel()
    }
}
