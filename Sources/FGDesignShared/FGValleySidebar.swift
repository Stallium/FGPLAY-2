import SwiftUI

// The wooden board beside the library on a Mac: the sections as shelves of a
// menu, the hero with something true to say and the settings at the foot.

struct FGSidebarItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    let icon: FGSprite
    var count: Int?
    var help: String?
    /// ⌘ and this key choose the row.
    var key: KeyEquivalent?
}

struct FGSidebarGroup<ID: Hashable>: Identifiable {
    var title: String?
    let items: [FGSidebarItem<ID>]
    var id: String { title ?? "" }
}

/// Two short lines for the hero's bubble.
struct FGSidebarRemark: Equatable {
    enum Tone { case good, waiting, wrong }

    var first: String
    var second: String
    var tone = Tone.good

    var color: Color {
        switch tone {
        case .good: FG.skyDeep
        case .waiting: FG.inkSoft
        case .wrong: FG.berryDeep
        }
    }
}

struct FGValleySidebar<ID: Hashable>: View {
    let groups: [FGSidebarGroup<ID>]
    let footer: [FGSidebarItem<ID>]
    let selection: ID
    var remark: FGSidebarRemark?
    let onSelect: (ID) -> Void
    @Environment(\.fgLook) private var look

    /// The width of the drawing of the boards.
    static var width: CGFloat { FGSprite.boards.size.width * fgPixel }
    /// Below this height the hero leaves the room to the rows.
    private static var heightForHero: CGFloat { 560 }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                FGRaisedTitle("FGplay", scale: 2)
                    .padding(.leading, 11 * fgPixel)
                    .padding(.top, 16 * fgPixel)
                    .padding(.bottom, 6 * fgPixel)
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            if let title = group.title { heading(title) }
                            ForEach(group.items) { row($0) }
                        }
                    }
                }
                .scrollIndicators(.never)
#if os(macOS)
                .scrollBounceBehavior(.basedOnSize)
#endif
                if let remark, proxy.size.height >= Self.heightForHero {
                    hero(remark)
                }
                Rectangle()
                    .fill(Color(rgb: 0x5E3430))
                    .frame(height: fgPixel)
                    .padding(.horizontal, 6 * fgPixel)
                    .padding(.trailing, 4 * fgPixel)
                    .padding(.vertical, 4 * fgPixel)
                    .accessibilityHidden(true)
                ForEach(footer) { row($0) }
            }
            .padding(.bottom, 6 * fgPixel)
        }
        .frame(width: Self.width)
        .background {
            FGTiledSprite(look.boards).ignoresSafeArea().accessibilityHidden(true)
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                Color(rgb: 0xC98A54).frame(width: fgPixel)
                FG.ink.frame(width: 3 * fgPixel)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Biblioteca")
        .accessibilityIdentifier("mac.sidebar")
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fgText(.body, bold: true)
            .foregroundStyle(FGSidebarColors.gold)
            .shadow(color: FG.ink, radius: 0, x: fgPixel, y: fgPixel)
            .padding(.leading, 10 * fgPixel)
            .padding(.top, 8 * fgPixel)
            .padding(.bottom, 2 * fgPixel)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func row(_ item: FGSidebarItem<ID>) -> some View {
        let isSelected = item.id == selection
        let button = Button { onSelect(item.id) } label: {
            FGSidebarRowLabel(title: item.title, icon: item.icon, count: item.count)
        }
        .buttonStyle(FGSidebarRowStyle(isSelected: isSelected))
        .help(item.help ?? item.title)
        .accessibilityLabel(item.count.map { "\(item.title), \($0)" } ?? item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        if let key = item.key {
            button.keyboardShortcut(key, modifiers: .command)
        } else {
            button
        }
    }

    private func hero(_ remark: FGSidebarRemark) -> some View {
        HStack(alignment: .bottom, spacing: 3 * fgPixel) {
            FGActorPicture(.heroStand, hasCompany: true)
            FGSpeechBubble(text: remark.first, note: remark.second, noteColor: remark.color, tail: 4 * fgPixel)
                .padding(.bottom, 26 * fgPixel)
        }
        .padding(.leading, 12 * fgPixel)
        .padding(.trailing, 6 * fgPixel)
        .padding(.top, 4 * fgPixel)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mac.sidebar.remark")
    }
}

private enum FGSidebarColors {
    static let gold = Color(rgb: 0xFFE08A)
    static let cream = Color(rgb: 0xFFF6DF)
    static let count = Color(rgb: 0xE3B58F)
}

private struct FGSidebarRowLabel: View {
    let title: String
    let icon: FGSprite
    let count: Int?
    @Environment(\.fgSidebarRowIsSelected) private var isSelected

    var body: some View {
        HStack(spacing: 0) {
            FGPixelIcon(icon)
                .foregroundStyle(isSelected ? FG.berryDeep : FGSidebarColors.gold)
                .frame(width: 16 * fgPixel, alignment: .leading)
            Text(title)
                .foregroundStyle(isSelected ? FG.ink : FGSidebarColors.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            if let count {
                Text(count, format: .number)
                    .foregroundStyle(isSelected ? FG.berryDeep : FGSidebarColors.count)
            }
        }
        .fgText()
        .shadow(color: isSelected ? .clear : FG.ink, radius: 0, x: fgPixel, y: fgPixel)
    }
}

private struct FGSidebarRowSelectedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var fgSidebarRowIsSelected: Bool {
        get { self[FGSidebarRowSelectedKey.self] }
        set { self[FGSidebarRowSelectedKey.self] = newValue }
    }
}

/// Rows of 44 points; the chosen one is a strip of paper with a cursor.
private struct FGSidebarRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Row(label: configuration.label, isSelected: isSelected, isPressed: configuration.isPressed)
    }

    private struct Row<Label: View>: View {
        let label: Label
        let isSelected: Bool
        let isPressed: Bool
        @State private var isHovered = false
        @Environment(\.fgPalette) private var palette

        var body: some View {
            label
                .environment(\.fgSidebarRowIsSelected, isSelected)
                .padding(.leading, 15 * fgPixel)
                .padding(.trailing, 5 * fgPixel)
                .frame(height: 20 * fgPixel)
                .background { strip }
                .overlay(alignment: .leading) {
                    if isSelected { FGCursor().offset(x: 4 * fgPixel, y: -fgPixel / 2) }
                }
                .frame(height: 22 * fgPixel)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .padding(.leading, 5 * fgPixel)
                .padding(.trailing, 7 * fgPixel)
        }

        @ViewBuilder
        private var strip: some View {
            if isSelected {
                let face = FG.highlight.fgRGB, shade = face.fgMixed(with: palette.sunDeep, 0.45)
                FGStretchedImage(image: FGPixelCache.painted("strip/\(face)/\(shade)/\(palette.ink)", width: 12, height: 12) { a in
                    a.rect(1, 0, 10, 12, palette.ink); a.rect(0, 1, 12, 10, palette.ink)
                    a.rect(1, 1, 10, 10, face); a.rect(1, 9, 10, 2, shade)
                }, edge: 4)
            } else if isHovered || isPressed {
                PixelRoundedRect(step: fgPixel, steps: 1).fill(.black.opacity(isPressed ? 0.32 : 0.2))
            }
        }
    }
}

/// The coral ▶ beside the chosen row of a menu, on the pixel grid.
struct FGCursor: View {
    @Environment(\.fgPalette) private var palette

    var body: some View {
        if let image = FGPixelCache.painted("cursor/\(palette.berry)", width: 6, height: 9, { canvas in
            for row in 0..<9 { canvas.rect(0, row, 6 - abs(4 - row), 1, palette.berry) }
            canvas.rect(0, 0, 1, 9, palette.berry.fgMixed(with: 0xFFFFFF, 0.3))
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

/// The boards of the sidebar, for the bars of the same wood.
struct FGBoards: View {
    @Environment(\.fgLook) private var look

    var body: some View { FGTiledSprite(look.boards) }
}
