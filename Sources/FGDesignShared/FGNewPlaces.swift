import PlayerCore
import SwiftUI

// The background a player chose never changes by itself, so whoever has a
// photo, a colour or one of the pictures would not find out about the places
// of FGplay. The library tells them, once.

enum FGNewPlaces {
    static let storageKey = "fgplay.news.places.v1"
    /// The ones the box shows.
    static let samples: [AppScenery] = [.beach, .castle, .spaceship]

    /// Whether there is something to tell when the library opens. It is no
    /// news for whoever is already in a place, nor for whoever has just
    /// arrived: they start in one. If they choose a photo later, they know.
    static func isDue(
        for preferences: AppAppearancePreferences, hasSeenWelcome: Bool, in defaults: UserDefaults = .standard
    ) -> Bool {
        guard !defaults.bool(forKey: storageKey) else { return false }
        guard hasSeenWelcome, !preferences.showsPlace else {
            markAsTold(in: defaults)
            return false
        }
        return true
    }

    static func markAsTold(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: storageKey)
    }
}

/// The hero and the critter try the clothes of three places on, over a window
/// that tells about them.
struct FGNewPlacesBox: View {
    let onSee: () -> Void
    let onKeep: () -> Void
    /// The sample whose clothes they are wearing.
    @State private var worn = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let title = "¡Sitios nuevos!"
    static let message = "Ya puedes jugar en la playa, en un castillo o en una nave espacial. "
        + "Hay \(AppScenery.places.count) sitios, y en cada uno cambian la música y los disfraces."
    static let reassurance = "Tu fondo sigue como lo dejaste. Los sitios te esperan en Ajustes, en «Paisaje»."

    private static let headroom = FGNewPlaces.samples.map { $0.look(.day).outfit.headroom }.max() ?? 0

    /// A phone on its side or a low window: the miniatures beside the words.
    static func isWide(_ size: CGSize) -> Bool { size.height < 640 && size.width >= 560 }

    var body: some View {
        GeometryReader { proxy in
            let isWide = Self.isWide(proxy.size)
            ViewThatFits(in: .vertical) {
                content(isWide: isWide)
                // With very large letters what it tells scrolls, and the
                // buttons stay in sight.
                VStack(spacing: 14) {
                    ScrollView { news(isWide: isWide) }
                    buttons(isWide: isWide)
                }
            }
            .frame(maxWidth: isWide ? 680 : 440)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: reduceMotion) {
            while !reduceMotion, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                guard !Task.isCancelled else { return }
                worn = (worn + 1) % FGNewPlaces.samples.count
            }
        }
        // The pieces of the places leave the memory with the box.
        .onDisappear { FGPixelCache.removeAll() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("new-places")
    }

    func content(isWide: Bool) -> some View {
        VStack(spacing: 14) {
            news(isWide: isWide)
            buttons(isWide: isWide)
        }
    }

    private func news(isWide: Bool) -> some View {
        VStack(spacing: 0) {
            // On its side, very large letters need all the room there is.
            let isTight = isWide && dynamicTypeSize.isAccessibilitySize
            if !isTight { actors }
            FGWindow(title: Self.title, tab: FG.sky) {
                if isWide {
                    HStack(alignment: .center, spacing: 18) {
                        if !isTight { miniatures.frame(width: 216) }
                        words
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        miniatures
                        words
                    }
                }
            }
        }
    }

    private func buttons(isWide: Bool) -> some View {
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        let height: CGFloat = isWide ? 48 : 56
        return layout {
            Button(action: onSee) { Text("Ver los sitios") }
                .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: height, fullWidth: true))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("new-places-see")
            Button(action: onKeep) { Text("Seguir con mi fondo") }
                .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: height, fullWidth: true))
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("new-places-keep")
        }
        .multilineTextAlignment(.center)
        // One line each beside the other.
        .dynamicTypeSize(...(isWide ? .accessibility1 : .accessibility5))
    }

    /// They stand on the edge of the window, whatever is behind it.
    private var actors: some View {
        HStack(alignment: .bottom, spacing: 26) {
            FGActorPicture(.heroStand)
            FGActorPicture(.moss)
        }
        // Always the room of the tallest hat, so nothing moves with a change.
        .padding(.top, Self.headroom * fgPixel)
        .environment(\.fgBackdrop, .pixelWorld)
        .environment(\.fgScenery, FGNewPlaces.samples[worn])
        .frame(maxWidth: .infinity, alignment: .trailing)
        // Clear of the title, also on the narrowest screens.
        .padding(.trailing, 16)
        .offset(y: 16)
        .zIndex(1)
    }

    private var miniatures: some View {
        HStack(spacing: 10) {
            ForEach(Array(FGNewPlaces.samples.enumerated()), id: \.element) { index, scenery in
                FGSceneryMiniature(scenery: scenery)
                    .clipShape(PixelRoundedRect(step: fgPixel, steps: 2))
                    .overlay {
                        PixelRoundedRect(step: fgPixel, steps: 2)
                            .strokeBorder(index == worn ? FG.sun : FG.ink, lineWidth: (index == worn ? 3 : 1) * fgPixel)
                    }
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.message).fgText(.body).foregroundStyle(FG.ink)
            Text(Self.reassurance).fgText(.small).foregroundStyle(FG.inkSoft)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The night that falls over the library under a box.
struct FGLibraryVeil: View {
    var body: some View {
        Color(rgb: 0x1D1B45).opacity(0.6).ignoresSafeArea().accessibilityHidden(true)
    }
}
