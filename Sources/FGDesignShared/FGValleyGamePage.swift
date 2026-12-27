import PlayerCore
import SwiftUI

// A game's own page: its cartridge on a stump in the meadow, the hero next to
// it, what the app knows of the adventure and, in the earth below, the
// photos and the settings. One version for iPhone, iPad and Mac.

/// What the page says about a game.
struct FGValleyGameSummary {
    var title: String
    var plastic: Color
    /// Pairs such as "Jugado" and "52 min"; only what is really known.
    var facts: [(name: String, value: String)] = []
    /// A line about the cloud, when there is something to say.
    var cloud: String?
    var shelf: GameShelf
    var isFavorite = false
    var hasBeenPlayed = false
    var playSeconds: TimeInterval = 0

    /// What the hero says, always from something true about this game.
    var remark: String {
        if shelf == .finished { return "¡Lo terminaste!" }
        if !hasBeenPlayed { return "¿Lo estrenamos?" }
        if isFavorite { return "¡Uno de tus favoritos!" }
        if playSeconds >= 36_000 { return "¡Menudo viaje llevas!" }
        return "¡Es de los buenos!"
    }
}

struct FGValleyGamePage<Artwork: View, Manage: View, Notice: View, Below: View>: View {
    let summary: FGValleyGameSummary
    let playTitle: String
    var isBusy = false
    var isPlayEnabled = true
    /// Nil hides the way back, for windows that already have one.
    var onBack: (() -> Void)?
    let onPlay: () -> Void
    let onShelf: (GameShelf) -> Void
    @ViewBuilder var artwork: () -> Artwork
    /// The contents of the "…" menu.
    @ViewBuilder var manage: () -> Manage
    /// Something to attend to, right under the cartridge.
    @ViewBuilder var notice: () -> Notice
    /// The windows in the earth; receives whether there is room for two columns.
    @ViewBuilder var below: (Bool) -> Below

    @Environment(\.fgLook) private var look
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The hinge and the camera of a phone that opens.
    @Environment(\.fgScreenShape) private var screenShape

    private var showsValley: Bool { backdrop == .pixelWorld }

    @ScaledMetric(relativeTo: .body) private var remarkWidth: CGFloat = 160

    var body: some View {
        GeometryReader { proxy in
            let layout = FGGamePageLayout(size: proxy.size, insets: proxy.safeAreaInsets, isLargeText: dynamicTypeSize.isAccessibilitySize,
                                          shape: screenShape)
            ScrollView {
                VStack(spacing: 0) {
                    meadow(layout)
                    earth(layout).padding(.top, -FGSoilBackground.overlap)
                }
                // Beside the camera of a closed phone the scroll view keeps a
                // margin of its own, which would leave the valley short.
                .ignoresSafeArea(edges: .horizontal)
            }
            .background { overscroll }
            .ignoresSafeArea(.container, edges: .horizontal)
        }
    }

    @ViewBuilder
    private var overscroll: some View {
        if showsValley {
            VStack(spacing: 0) {
                Color(rgb: look.top)
                Color(rgb: look.bottom)
            }
            .ignoresSafeArea()
        }
    }

    // MARK: Meadow

    private func meadow(_ layout: FGGamePageLayout) -> some View {
        VStack(spacing: 0) {
            header.padding(.top, 10)
            if layout.isWide {
                HStack(alignment: .bottom, spacing: layout.columnGap) {
                    stage(layout).frame(width: layout.pageWidth)
                    VStack(spacing: 12) { adventure }
                        .frame(maxWidth: layout.pageWidth ?? 520)
                        .padding(.bottom, 12)
                }
                .padding(.top, layout.skyGap)
            } else if let stageHeight = layout.stageHeight, let fold = layout.fold {
                // The cartridge over the hinge, what to do with it below.
                stage(layout)
                    .padding(.top, layout.skyGap)
                    .frame(height: stageHeight, alignment: .top)
                VStack(spacing: 12) { adventure }
                    .frame(maxWidth: 560)
                    .padding(.top, fold.frame.height + 6)
            } else {
                stage(layout).padding(.top, layout.skyGap)
                VStack(spacing: 12) { adventure }
                    .frame(maxWidth: 560)
                    .padding(.top, 14)
            }
        }
        .padding(.leading, layout.leading)
        .padding(.trailing, layout.trailing)
        .padding(.bottom, 26 + FGSoilBackground.overlap)
        .frame(maxWidth: .infinity)
        .fgScenery(.page, top: layout.top) { hour, width, height in layout.sketch(hour, width, height) }
    }

    private var header: some View {
        HStack {
            if let onBack {
                FGSquareButton(icon: .iconBack, label: "Biblioteca", face: look.buttonFace, action: onBack)
                    .accessibilityIdentifier("game.back")
            }
            Spacer(minLength: 0)
            Menu { manage() } label: { FGPixelIcon(.iconMore) }
                .menuStyle(.button)
                .buttonStyle(FGPixelButtonStyle(face: look.buttonFace, minWidth: 48, horizontalPadding: 4))
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Gestionar juego")
                .accessibilityIdentifier("game.manage")
        }
        .padding(.horizontal, -4)
    }

    private func stage(_ layout: FGGamePageLayout) -> some View {
        HStack(alignment: .bottom, spacing: layout.isWide && layout.fold == nil && !layout.isCompact ? 24 : 12) {
            VStack(spacing: -8) {
                FGShelfCartridge(plastic: summary.plastic, width: layout.cartridge, isFavorite: summary.isFavorite, isLarge: true, artwork: artwork)
                    .zIndex(1)
                FGSpriteView(look.pedestal)
                    .overlay(alignment: .bottomLeading) { if let tuft = look.tuft { FGSpriteView(tuft).offset(x: -20, y: 4) } }
                    .overlay(alignment: .bottomTrailing) { if let tuft = look.tuft { FGSpriteView(tuft).offset(x: 20, y: 4) } }
            }
            // A closed phone that opens is too short on its side for the hero.
            if !layout.isCompact { VStack(spacing: 6) {
                FGSpeechBubble(text: summary.remark)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .frame(maxWidth: min(remarkWidth, 260))
                FGActorPicture(.heroStand, hasCompany: true)
                    .background(alignment: .bottom) {
                        if let shadow = FGPixelCache.painted("shadow/hero", width: 34, height: 5, { canvas in
                            for (row, inset) in [5, 1, 0, 1, 5].enumerated() { canvas.rect(inset, row, 34 - inset * 2, 1, 0x0C2A2E, alpha: 0.42) }
                        }) {
                            Image(decorative: shadow, scale: 1 / fgPixel).interpolation(.none).offset(y: 4)
                        }
                    }
            }
            .padding(.bottom, 2)
            .accessibilityHidden(true) }
        }
        .fgLandmark(.stage)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var adventure: some View {
        notice()
        FGWindow(title: "Tu partida") {
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title)
                    .fgText(.body, bold: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ForEach(summary.facts, id: \.name) { fact in
                    FGDottedRow(name: fact.name, value: fact.value)
                }
                if let cloud = summary.cloud {
                    HStack(spacing: 8) {
                        FGPixelIcon(.iconCloud)
                        Text(cloud).fgText()
                    }
                    .foregroundStyle(FG.skyDeep)
                }
            }
        }
        FGPlayButton(title: playTitle, isBusy: isBusy, action: onPlay)
            .disabled(!isPlayEnabled || isBusy)
            .accessibilityIdentifier("ipad.game.play")
        let shelves = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        // The longest name takes the room it needs and the others share the
        // rest; only when they do not fit together do the letters shrink.
        ViewThatFits(in: .horizontal) {
            shelves { shelfButtons(keepsLetters: true) }
            shelves { shelfButtons(keepsLetters: false) }
        }
        .fgText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Balda")
    }

    @ViewBuilder private func shelfButtons(keepsLetters: Bool) -> some View {
        shelfButton(.pending, "Pendiente", keepsLetters: keepsLetters)
        shelfButton(.playing, "Jugando", keepsLetters: keepsLetters)
        shelfButton(.finished, "Fin", keepsLetters: keepsLetters)
    }

    private func shelfButton(_ shelf: GameShelf, _ title: String, keepsLetters: Bool) -> some View {
        let isSelected = summary.shelf == shelf
        return Button { onShelf(shelf) } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: keepsLetters, vertical: false)
        }
            .buttonStyle(FGPixelButtonStyle(face: isSelected ? .sky : look.buttonFace, minHeight: 50, fullWidth: true,
                                            horizontalPadding: keepsLetters ? 10 : 6))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("game.shelf.\(shelf.rawValue)")
    }

    // MARK: Earth

    private func earth(_ layout: FGGamePageLayout) -> some View {
        below(layout.isWide)
            .frame(maxWidth: layout.isWide ? 1_100 : 560)
            .padding(.leading, layout.leading)
            .padding(.trailing, layout.trailing)
            .padding(.top, 52)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                if showsValley {
                    // It hangs below its frame to fill the window and the bounce.
                    FGSoilBackground().padding(.bottom, -max(600, layout.size.height))
                        .overlay(alignment: .bottom) {
                            FGSceneryDepths().frame(height: max(600, layout.size.height)).offset(y: max(600, layout.size.height))
                        }
                }
            }
    }
}

/// The measures of a game's page.
struct FGGamePageLayout {
    let size: CGSize
    let top: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
    let isWide: Bool
    /// The hinge of a phone that opens.
    let fold: FGFold?
    /// That phone closed and on its side: the shortest window there is.
    let isCompact: Bool
    private let usableHeight: CGFloat

    init(size: CGSize, insets: EdgeInsets, isLargeText: Bool, shape: FGScreenShape = FGScreenShape()) {
        self.size = CGSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
        usableHeight = size.height
        top = insets.top
        let shape = shape.matching(self.size)
        fold = isLargeText ? nil : shape.fold
        isCompact = !isLargeText && size.height < 520 && size.width < 700
            && shape.rail(leading: insets.leading, trailing: insets.trailing, bottom: insets.bottom) != nil
        if let hinge = fold, !hinge.isHorizontal {
            // Two pages of the same width.
            let page = min(hinge.frame.minX - insets.leading, self.size.width - insets.trailing - hinge.frame.maxX) - 24
            isWide = true
            leading = (hinge.frame.minX - 8 - page).rounded()
            trailing = (self.size.width - hinge.frame.maxX - 8 - page).rounded()
            return
        }
        isWide = size.width >= 700 && !isLargeText || isCompact
        let margin: CGFloat = isWide && size.height >= 500 ? 32 : 14
        let extra = max(0, (size.width - 1_160) / 2).rounded(.down)
        leading = insets.leading + margin + extra
        trailing = insets.trailing + margin + extra
    }

    private var isShort: Bool { size.height < 520 }
    /// Each side of a hinge that runs down the middle.
    var pageWidth: CGFloat? {
        guard let fold, !fold.isHorizontal else { return nil }
        return fold.frame.minX - 8 - leading
    }
    /// Between the header and a hinge that runs across.
    var stageHeight: CGFloat? {
        guard let fold, fold.isHorizontal else { return nil }
        return fold.frame.minY - top - 58
    }
    var cartridge: CGFloat { isWide && !isShort && size.width >= 1_000 ? 268 : 200 }
    var columnGap: CGFloat {
        if pageWidth != nil, let fold { return fold.frame.width + 16 }
        return size.width >= 1_000 ? 56 : isCompact ? 18 : 24
    }
    var skyGap: CGFloat {
        if stageHeight != nil { return 40 }
        if isWide { return isShort ? 0 : min(90, max(10, (usableHeight - 620) / 2)).rounded() }
        return min(68, max(6, usableHeight - 700)).rounded()
    }

    func sketch(_ hour: AppLandscape, _ width: Int, _ height: Int) -> FGValleySketch {
        // Header, open sky and then the cartridge, with the horizon behind it.
        let cartridgeTop = Int(top / fgPixel) + 29 + Int(skyGap / fgPixel)
        let horizon = cartridgeTop + (isShort ? 26 : 43)
        var far: [FGValleySketch.Placed] = [
            .init(.pineTall, x: isWide ? width / 14 : -10, bottom: horizon + 24),
            .init(.pineSmall, x: width - 34, bottom: horizon + 14),
        ]
        if isWide {
            far += [.init(.pine, x: width / 14 + 30, bottom: horizon + 20), .init(.tree, x: width - 90, bottom: horizon + 24)]
        }
        return FGValleySketch(hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + 34, far: far)
    }
}
