import PlayerCore
import SwiftUI

extension AppLogo {
    var displayName: String {
        switch self {
        case .hero: "El protagonista"
        case .grass: "La hierba alta"
        case .letters: "Las letras FG"
        }
    }

    /// The logo as a tile, for use inside the app.
    var markImageName: String {
        switch self {
        case .hero: "FGLogoHero"
        case .grass: "FGLogoGrass"
        case .letters: "FGLogoLetters"
        }
    }
}

private struct FGLogoKey: EnvironmentKey {
    static let defaultValue = AppLogo.hero
}

extension EnvironmentValues {
    /// The logo the player chose in Apariencia.
    var fgLogo: AppLogo {
        get { self[FGLogoKey.self] }
        set { self[FGLogoKey.self] = newValue }
    }
}

/// The app's logo as the player chose it. Purely decorative: the name of the
/// app is always written next to it.
struct FGLogoMark: View {
    let size: CGFloat
    @Environment(\.fgLogo) private var logo

    var body: some View {
        Image(logo.markImageName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The three logos side by side, to choose one.
struct FGLogoPicker: View {
    let selection: AppLogo
    let onSelect: (AppLogo) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Large text needs the whole width for each name.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            ForEach(AppLogo.allCases) { logo in
                Button {
                    guard logo != selection else { return }
                    onSelect(logo)
                } label: {
                    tile(logo)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(logo.displayName)
                .accessibilityAddTraits(logo == selection ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("appearance.logo.\(logo.rawValue)")
            }
        }
        .padding(.vertical, 12)
    }

    private var unselectedText: Color {
#if os(macOS)
        .primary
#else
        FG.ink
#endif
    }

    private func tile(_ logo: AppLogo) -> some View {
        VStack(spacing: 8) {
            Image(logo.markImageName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 76, height: 76)
            Text(logo.displayName)
                .fgText(.small)
                .foregroundStyle(logo == selection ? FG.ink : unselectedText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: 132)
        .background {
            if logo == selection {
                // Paler than the sun yellow, or the FG letters would vanish.
                PixelRoundedRect(step: 3, steps: 2).fill(Color(red: 1, green: 0.92, blue: 0.68))
                PixelRoundedRect(step: 3, steps: 2).strokeBorder(FG.ink, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
    }
}
