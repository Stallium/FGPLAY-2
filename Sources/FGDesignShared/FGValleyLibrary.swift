import PlayerCore
import SwiftUI

// The library: the last game on the television in the meadow and every other
// one on shelves in the earth below. One version for iPhone, iPad and Mac.

// MARK: - What it shows

/// A game as the library draws it.
struct FGValleyGame<ID: Hashable>: Identifiable {
    let id: ID
    var title: String
    var plastic: Color
    /// "52 min", or nil when it has never been played.
    var playTime: String?
    var isFavorite = false
    var badge: FGCartridgeBadge?

    /// The name on the shelf. Nearly every fangame starts with "Pokémon",
    /// and that word alone fills the plank.
    var shelfTitle: String {
        for prefix in ["Pokémon ", "Pokemon "] where title.lowercased().hasPrefix(prefix.lowercased()) {
            let rest = title.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        return title
    }
}

struct FGValleyShelf<ID: Hashable>: Identifiable {
    let title: String
    var games: [FGValleyGame<ID>]
    var id: String { title }
}

/// The game on the television and what the text box says about it.
struct FGValleyFeature<ID: Hashable> {
    let id: ID
    var title: String
    var message: String
    var detail: String?
    var buttonTitle = "Continuar"
    var isEnabled = true
    var isBusy = false
    /// Without a cover the television finds no picture: only snow.
    var hasCover = true
}

/// What the text box says, from what the app really knows.
enum FGContinueMessage {
    static func text(lastPlayedAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let lastPlayedAt else { return "Aún no lo has probado. ¿Empezamos?" }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: lastPlayedAt), to: calendar.startOfDay(for: now)
        ).day ?? 0
        switch days {
        case ...0: return "¡Seguimos! Has jugado hoy."
        case 1: return "¡Seguimos! Lo dejaste ayer."
        case 2...30: return "Llevas \(days) días sin entrar. ¿Seguimos?"
        default: return "¡Cuánto tiempo! ¿Volvemos a esta aventura?"
        }
    }
}

/// "Hoy, 22:40", "Ayer, 9:05", "14 oct" or "14 oct 2025".
enum FGWhen {
    static func text(_ date: Date, inSentence: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if days == 0 || days == 1 {
            formatter.dateFormat = "H:mm"
            let day = days == 0 ? "hoy" : "ayer"
            return "\(inSentence ? day : day.capitalized), \(formatter.string(from: date))"
        }
        let isThisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = isThisYear ? "d MMM" : "d MMM yyyy"
        return formatter.string(from: date)
    }
}

// MARK: - Library

struct FGValleyLibrary<ID: Hashable, Artwork: View, GameMenu: View, SortMenu: View, Footer: View>: View {
    var showsTitle = true
    let shelves: [FGValleyShelf<ID>]
    let feature: FGValleyFeature<ID>?
    /// The chosen game. On a Mac, where the keyboard's cursor starts.
    var selectedID: ID?
    var isLoading = false
    var isImporting = false
    var emptyMessage = "Trae tu primer juego y lo ponemos en la tele."
    @Binding var searchText: String
    let onOpen: (ID) -> Void
    let onContinue: (ID) -> Void
    let onImport: () -> Void
    /// Adds the sample game; nil when there are games already.
    var onSample: (() -> Void)?
    /// Nil when the settings live somewhere else, like the Mac's sidebar.
    var onSettings: (() -> Void)?
    /// Shows the pictures of the game on the television; nil when it has none.
    var onPhotos: ((ID) -> Void)?
    /// Each new value puts the cursor in the search field.
    var searchRequest = 0
    @ViewBuilder var artwork: (ID) -> Artwork
    @ViewBuilder var menu: (ID) -> GameMenu
    @ViewBuilder var sortMenu: () -> SortMenu
    @ViewBuilder var footer: () -> Footer

    @Environment(\.fgLook) private var look
    @Environment(\.fgLandscape) private var hour
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The hinge and the camera of a phone that opens.
    @Environment(\.fgScreenShape) private var screenShape
    @State private var isSearchOpen = false
    @StateObject private var stage = FGStage()
    @FocusState private var isSearchFocused: Bool
#if os(macOS)
    /// The game under the keyboard's cursor.
    @State private var cursorID: ID?
    @FocusState private var areShelvesFocused: Bool
#endif

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// No games at all: an empty section still leaves one on the television.
    private var isEmpty: Bool { feature == nil && shelves.allSatisfy(\.games.isEmpty) }
    /// The player may prefer a photo or a colour to the valley.
    private var showsValley: Bool { backdrop == .pixelWorld }

    var body: some View {
        GeometryReader { proxy in
            let layout = FGLibraryLayout(size: proxy.size, insets: proxy.safeAreaInsets, isLargeText: dynamicTypeSize.isAccessibilitySize,
                                         shape: screenShape)
            library(layout)
                .background { overscroll }
                .ignoresSafeArea(.container, edges: .horizontal)
        }
    }

#if os(macOS)
    private func library(_ layout: FGLibraryLayout) -> some View {
        ScrollViewReader { scroll in
            shelves(layout, selectedID: cursorID)
                .modifier(FGShelfKeys(
                    focus: $areShelvesFocused,
                    onMove: { move in
                        let strata = strata(layout)
                        let next = FGShelfCursor.next(from: cursorID, move, in: strata.map { $0.row.map(\.id) })
                        cursorID = next
                        guard let next, let stratum = strata.first(where: { $0.row.contains { $0.id == next } }) else { return }
                        scroll.scrollTo(stratum.id, anchor: .center)
                    },
                    onOpen: openWithKeyboard,
                    onCancel: {
                        guard cursorID != nil || isSearching else { return false }
                        cursorID = nil
                        searchText = ""
                        isSearchOpen = false
                        return true
                    }
                ))
                .onAppear {
                    // Back from a game's page, with the cursor on its cartridge.
                    guard let selectedID, let stratum = strata(layout).first(where: { $0.row.contains { $0.id == selectedID } }) else { return }
                    cursorID = selectedID
                    scroll.scrollTo(stratum.id, anchor: .center)
                }
        }
        .onChange(of: searchRequest) { _, _ in
            guard !isEmpty || isSearching else { return }
            isSearchOpen = true
            isSearchFocused = true
        }
    }

    /// Return opens the chosen game; without one it goes on with the game on
    /// the television, like the big button.
    private func openWithKeyboard() -> Bool {
        if let cursorID {
            onOpen(cursorID)
        } else if let feature, !isSearching, feature.isEnabled, !feature.isBusy {
            onContinue(feature.id)
        } else {
            return false
        }
        return true
    }

    /// From the search field to the first game it found.
    private func leaveSearch(toResults: Bool) {
        isSearchOpen = false
        isSearchFocused = false
        areShelvesFocused = true
        cursorID = toResults ? shelves.first { !$0.games.isEmpty }?.games.first?.id : nil
        if !toResults { searchText = "" }
    }
#else
    private func library(_ layout: FGLibraryLayout) -> some View {
        shelves(layout, selectedID: selectedID)
    }
#endif

    private static var turf: CGFloat { 20 * fgPixel }

    /// Standing on a table the meadow stays on the upper half and the shelves
    /// move under it. While searching only the search field stays: it cannot
    /// move from one place to another or the keyboard would close.
    private func shelves(_ layout: FGLibraryLayout, selectedID: ID?) -> some View {
        VStack(spacing: 0) {
            if layout.keepsMeadow {
                scene(layout)
                    .overlay(alignment: .bottom) {
                        if showsValley {
                            // The shelves go under the turf.
                            FGSoilBackground()
                                .frame(height: Self.turf, alignment: .top)
                                .clipped()
                                .offset(y: Self.turf - FGSoilBackground.overlap)
                                .allowsHitTesting(false)
                        }
                    }
                    .zIndex(1)
            }
            wall(layout, selectedID: selectedID)
        }
    }

    private func wall(_ layout: FGLibraryLayout, selectedID: ID?) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !layout.keepsMeadow { scene(layout) }
                ForEach(strata(layout)) { stratum in
                    FGStratumView(
                        stratum: stratum, layout: layout, selectedID: selectedID, showsSoil: showsValley,
                        firstGap: layout.keepsMeadow ? 50 : 34,
                        onOpen: onOpen, artwork: artwork, menu: menu, sortMenu: sortMenu, footer: footer
                    )
                    .padding(.top, stratum.index == 0 && !layout.keepsMeadow ? -FGSoilBackground.overlap : 0)
                }
            }
        }
        .padding(.top, layout.keepsMeadow ? -FGSoilBackground.overlap : 0)
    }

    /// What shows when the scroll view bounces past its ends.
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

    @ViewBuilder
    private func scene(_ layout: FGLibraryLayout) -> some View {
        VStack(spacing: 0) {
            header(layout)
            if isSearching {
                Color.clear.frame(height: 30)
            } else if layout.isWide {
                wideScene(layout)
            } else {
                narrowScene(layout)
            }
        }
        .padding(.leading, layout.leading)
        .padding(.trailing, layout.trailing)
        .padding(.bottom, 26 + FGSoilBackground.overlap)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) { rail(layout) }
        .fgScenery(isSearching ? .search : .library, top: layout.top) { hour, width, height in
            layout.sketch(hour, width, height, isSearching: isSearching, hasStall: !stallGames(layout).isEmpty)
        }
    }

    private func narrowScene(_ layout: FGLibraryLayout) -> some View {
        VStack(spacing: 0) {
            television(layout)
                .padding(.top, layout.skyGap)
                .padding(.bottom, layout.stageRoom)
            VStack(spacing: 12) {
                dialogue
                actions(isWide: false)
            }
            .frame(maxWidth: 560)
            .fgLandmark(.column)
        }
        .padding(.horizontal, -6)
    }

    @ViewBuilder
    private func wideScene(_ layout: FGLibraryLayout) -> some View {
        if layout.fold == nil { sideBySide(layout) } else { opened(layout) }
    }

    /// On the inner screen of a phone that opens, each thing goes on its
    /// side of the hinge.
    private func opened(_ layout: FGLibraryLayout) -> some View {
        HStack(alignment: layout.hasDecks ? .bottom : .top, spacing: layout.columnGap) {
            television(layout)
            VStack(spacing: 14) {
                dialogue
                actions(isWide: false)
                stall(layout)
            }
            .frame(width: layout.stage.width)
            .fgLandmark(.column)
            .padding(.bottom, layout.hasDecks ? 10 : 0)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, layout.stage.television - layout.leading)
        .padding(.top, layout.skyGap)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sideBySide(_ layout: FGLibraryLayout) -> some View {
        HStack(alignment: .top, spacing: layout.columnGap) {
            television(layout)
                .padding(.top, layout.isShort ? 0 : 6)
            VStack(spacing: 14) {
                if layout.isShort { header(layout, inColumn: true) }
                dialogue
                actions(isWide: true, isNarrow: layout.stage.width < 300)
                if !layout.isShort { stall(layout) }
            }
            .frame(maxWidth: FGLibraryLayout.columnWidth)
            .fgLandmark(.column)
        }
        .padding(.top, layout.isShort ? 8 : layout.skyGap)
        .frame(maxWidth: .infinity)
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ layout: FGLibraryLayout, inColumn: Bool = false) -> some View {
        // A short, wide screen (a phone on its side) keeps the header in the
        // right column, beside the television, until a search opens: the field
        // stays in one place from the first letter to the last.
        if layout.isWide, layout.isShort, inColumn == (isSearching || isSearchOpen) {
            EmptyView()
        } else {
            let fit = layout.header
            HStack(spacing: fit.gap) {
                if showsTitle, fit.title > 0, showsSearchField(layout) || !(isSearchOpen || isSearching) {
                    FGRaisedTitle("FGplay", scale: fit.title)
                        .fgLandmark(.title)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if showsSearchField(layout) || isSearchOpen || isSearching {
                    searchField.frame(maxWidth: showsSearchField(layout) ? layout.searchWidth : .infinity)
                } else if layout.rail == nil {
                    searchButton(width: fit.button)
                }
                if layout.rail == nil { headerButtons(width: fit.button) }
            }
            .frame(minHeight: 48)
            .padding(.top, inColumn ? 0 : 10)
        }
    }

    private func searchButton(width: CGFloat) -> some View {
        FGSquareButton(icon: .iconSearch, label: "Buscar", face: look.buttonFace, width: width) {
            isSearchOpen = true
            isSearchFocused = true
        }
        .disabled(isEmpty)
    }

    @ViewBuilder
    private func headerButtons(width: CGFloat) -> some View {
        FGSoundButton(face: look.buttonFace, width: width)
        FGSquareButton(icon: isImporting ? .iconClock : .iconPlus, label: isImporting ? "Importando…" : "Añadir un juego", face: look.buttonFace, width: width, action: onImport)
            .disabled(isImporting)
            .accessibilityIdentifier("library.import")
        if let onSettings {
            FGSquareButton(icon: .iconGear, label: "Ajustes", face: look.buttonFace, width: width, action: onSettings)
                .accessibilityIdentifier("library.settings")
        }
    }

    /// The header's buttons under the camera of a closed phone that opens.
    @ViewBuilder
    private func rail(_ layout: FGLibraryLayout) -> some View {
        if let rail = layout.rail {
            VStack(spacing: 12) {
                if !isSearchOpen, !isSearching { searchButton(width: layout.header.button) }
                headerButtons(width: layout.header.button)
            }
            .frame(width: rail.width)
            .offset(x: rail.minX, y: rail.minY - layout.top)
        }
    }

    private func showsSearchField(_ layout: FGLibraryLayout) -> Bool { layout.isWide && !layout.isShort }

    private var searchField: some View {
        HStack(spacing: 8) {
            FGPixelIcon(.iconSearch).foregroundStyle(FG.skyDeep)
            TextField("Buscar juego", text: $searchText)
                .textFieldStyle(.plain)
                .fgText()
                .foregroundStyle(FG.ink)
                .focused($isSearchFocused)
                .autocorrectionDisabled()
                .accessibilityLabel("Buscar en la biblioteca")
#if os(macOS)
                .onSubmit { if isSearching { leaveSearch(toResults: true) } }
                .onKeyPress(.downArrow) {
                    guard isSearching else { return .ignored }
                    leaveSearch(toResults: true)
                    return .handled
                }
                .onExitCommand { leaveSearch(toResults: false) }
#endif
            if isSearchOpen || isSearching {
                Button {
                    searchText = ""
                    isSearchOpen = false
                    isSearchFocused = false
                } label: {
                    Text(verbatim: "×").fgText(.title, bold: true).foregroundStyle(FG.coral)
                        .frame(minWidth: 32, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cerrar la búsqueda")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(minHeight: 48)
        .background {
            ZStack(alignment: .top) {
                PixelRoundedRect(step: fgPixel, steps: 1).fill(FG.ink)
                Rectangle().fill(FG.paper).padding(fgPixel)
                Rectangle().fill(Color(rgb: 0xD8C7A6)).frame(height: 2 * fgPixel).padding(fgPixel)
            }
        }
        // Typing stays readable on the light paper in the dark too.
        .environment(\.colorScheme, .light)
    }

    // MARK: Television and text box

    private func television(_ layout: FGLibraryLayout) -> some View {
        FGTelevision(size: layout.television) {
            if let feature {
                if feature.hasCover { artwork(feature.id) }
                FGSignalView(stage: stage)
                FGTuningIn(channel: feature.id)
            } else {
                FGSignalView(stage: stage)
                FGNoSignal()
            }
        }
        .onTapGesture {
            if let feature, feature.isEnabled, !feature.isBusy { onContinue(feature.id) }
        }
        .overlay(alignment: .topLeading) { audience(layout) }
        .fgLandmark(.television)
        .fgStage(stage, isNight: hour == .night, hasPicture: feature?.hasCover == true)
        .accessibilityHidden(true)
    }

    /// The hero with the controller in hand and the critter, from behind.
    private func audience(_ layout: FGLibraryLayout) -> some View {
        let tv = layout.television.sprite.size, heroX: CGFloat = layout.television == .small ? 26 : tv.width * 0.29
        let critterX = heroX + 88, base = tv.height - 27
        return ZStack(alignment: .topLeading) {
            if let cable = FGPixelCache.painted("cable", width: 40, height: 12, { canvas in
                for i in 0..<38 {
                    let y = 11 - Double(i) * 0.3 + 6 * sin(Double(i) / 38 * .pi) - 5
                    canvas.pixel(i, Int(y.rounded()), 0x1D1230)
                }
            }) {
                Image(decorative: cable, scale: 1 / fgPixel).interpolation(.none)
                    .offset(x: (heroX + 29) * fgPixel, y: (base + 27) * fgPixel)
                    .allowsHitTesting(false)
            }
            if let tuft = look.tuft {
                FGSpriteView(tuft).offset(x: (heroX - 16) * fgPixel, y: (base + 38 - tuft.size.height + 2) * fgPixel).allowsHitTesting(false)
            }
            FGHeroView(stage: stage).offset(x: heroX * fgPixel, y: base * fgPixel)
            FGCritterView(stage: stage).offset(x: critterX * fgPixel, y: (base + 13) * fgPixel)
            if let tuft = look.tuft {
                FGSpriteView(tuft).offset(x: (critterX - 8) * fgPixel, y: (base + 41 - tuft.size.height + 1) * fgPixel).allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var dialogue: some View {
        if let feature {
            FGWindow(title: feature.title) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(feature.message).fgText()
                    HStack(alignment: .lastTextBaseline) {
                        if let detail = feature.detail {
                            Text(detail).fgText().foregroundStyle(FG.inkSoft)
                        }
                        Spacer(minLength: 0)
                        FGContinueArrow()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else if isLoading {
            FGWindow(title: "Un momento") {
                Text("Estoy sacando los cartuchos…").fgText()
            }
        } else {
            FGWindow(title: "Te doy la bienvenida") {
                Text(emptyMessage).fgText().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func actions(isWide: Bool, isNarrow: Bool = false) -> some View {
        if let feature, isNarrow {
            // One over the other, so that both names are whole.
            VStack(spacing: 10) {
                playButton(feature)
                detailsButton(feature, isWide: true, minHeight: 48, fullWidth: true)
            }
        } else if let feature, isWide, let onPhotos {
            VStack(spacing: 10) {
                playButton(feature)
                HStack(spacing: 10) {
                    detailsButton(feature, isWide: true, minHeight: 48, fullWidth: true)
                    Button { onPhotos(feature.id) } label: { Text("Fotos").fgText(.body, bold: true) }
                        .buttonStyle(FGPixelButtonStyle(face: look.buttonFace, minHeight: 48, fullWidth: true, horizontalPadding: 8))
                        .accessibilityLabel("Fotos de \(feature.title)")
                        .accessibilityIdentifier("library.feature.photos")
                }
            }
        } else if let feature {
            HStack(spacing: 10) {
                playButton(feature)
                detailsButton(feature, isWide: isWide)
            }
        } else if !isLoading {
            VStack(spacing: 10) {
                FGPlayButton(title: "Añadir un juego", symbol: "+", isBusy: isImporting, action: onImport)
                    .accessibilityIdentifier("library.empty.import")
                if let onSample {
                    Button(action: onSample) {
                        Text(FGSampleGame.buttonTitle).fgText(.body, bold: true).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .buttonStyle(FGPixelButtonStyle(face: look.buttonFace, minHeight: 48, fullWidth: true, horizontalPadding: 8))
                    .accessibilityIdentifier("library.empty.sample")
                }
            }
            .disabled(isImporting)
        }
    }

    private func playButton(_ feature: FGValleyFeature<ID>) -> some View {
        FGPlayButton(title: feature.buttonTitle, isBusy: feature.isBusy) { onContinue(feature.id) }
            .disabled(!feature.isEnabled || feature.isBusy)
            .accessibilityLabel("\(feature.buttonTitle) \(feature.title)")
            .accessibilityIdentifier("library.continue")
    }

    private func detailsButton(
        _ feature: FGValleyFeature<ID>, isWide: Bool, minHeight: CGFloat = 64, fullWidth: Bool = false
    ) -> some View {
        Button { onOpen(feature.id) } label: {
            if isWide {
                Text("Ficha").fgText(.body, bold: true)
            } else {
                FGPixelIcon(.iconMore)
            }
        }
        .buttonStyle(FGPixelButtonStyle(
            face: look.buttonFace, minWidth: isWide ? 120 : 60, minHeight: minHeight, fullWidth: fullWidth, horizontalPadding: 8
        ))
        .accessibilityLabel("Ficha de \(feature.title)")
        .accessibilityIdentifier("library.feature.details")
    }

    // MARK: Stall

    /// On a big screen the games being played wait at a stall in the meadow.
    private func stallGames(_ layout: FGLibraryLayout) -> [FGValleyGame<ID>] {
        guard layout.hasStall, !isSearching, shelves.count > 1, let first = shelves.first else { return [] }
        return Array(first.games.filter { $0.id != feature?.id }.prefix(layout.stallSlots))
    }

    @ViewBuilder
    private func stall(_ layout: FGLibraryLayout) -> some View {
        let games = stallGames(layout)
        if !games.isEmpty, let shelf = shelves.first {
            FGStall(title: shelf.title, count: shelf.games.count, games: games, slots: layout.stallSlots) { game in
                FGShelfGame(game: game, width: layout.stallCartridge, isSelected: game.id == selectedID, onOpen: onOpen, artwork: artwork, menu: menu)
            }
            .padding(.top, 12)
            .fgLandmark(.stall)
        }
    }

    // MARK: Earth

    /// The shelves cut into rows. Each stratum ends at a plank, so the seam
    /// between two pieces of earth hides behind the wood.
    private func strata(_ layout: FGLibraryLayout) -> [FGStratum<ID>] {
        let onStall = Set(stallGames(layout).map(\.id))
        var strata: [FGStratum<ID>] = [], names: [FGValleyGame<ID>] = []
        for (position, shelf) in shelves.enumerated() where !shelf.games.isEmpty {
            var games = shelf.games, title = shelf.title, count = shelf.games.count
            if position == 0, !onStall.isEmpty {
                games = games.filter { !onStall.contains($0.id) && $0.id != feature?.id }
                title = "También jugando"
                count = games.count
            }
            var isFirst = true
            for start in stride(from: 0, to: games.count, by: layout.columns) {
                let row = Array(games[start..<min(start + layout.columns, games.count)])
                strata.append(FGStratum(index: strata.count, namesAbove: names, title: isFirst ? title : nil, count: count, row: row))
                names = row
                isFirst = false
            }
        }
        strata.append(FGStratum(index: strata.count, namesAbove: names, title: nil, count: 0, row: []))
        return strata
    }
}

// MARK: - Shelves

private struct FGStratum<ID: Hashable>: Identifiable {
    let index: Int
    /// The names of the cartridges on the plank above.
    let namesAbove: [FGValleyGame<ID>]
    let title: String?
    let count: Int
    let row: [FGValleyGame<ID>]
    var id: String { "\(index)-\(title ?? "")-\(row.map { "\($0.id)" }.joined(separator: ","))" }
}

private struct FGStratumView<ID: Hashable, Artwork: View, GameMenu: View, SortMenu: View, Footer: View>: View {
    let stratum: FGStratum<ID>
    let layout: FGLibraryLayout
    let selectedID: ID?
    let showsSoil: Bool
    /// Earth above the first sign.
    let firstGap: CGFloat
    let onOpen: (ID) -> Void
    let artwork: (ID) -> Artwork
    let menu: (ID) -> GameMenu
    let sortMenu: () -> SortMenu
    let footer: () -> Footer
    @Environment(\.fgLook) private var look

    private var isLast: Bool { stratum.row.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stratum.index == 0 { Color.clear.frame(height: isLast ? 60 : firstGap) }
            if !stratum.namesAbove.isEmpty { names.padding(.top, 8).padding(.bottom, 10) }
            if let title = stratum.title { sign(title).padding(.top, stratum.index == 0 ? 0 : 6) }
            if isLast {
                footer()
                    .padding(.leading, layout.leading)
                    .padding(.trailing, layout.trailing)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                // The end of the list shows what the place keeps down there.
                if showsSoil, look.finale > 0 { Color.clear.frame(height: look.finale + 16) }
            } else {
                HStack(alignment: .bottom, spacing: layout.columnSpacing) {
                    ForEach(Array(stratum.row.enumerated()), id: \.element.id) { column, game in
                        FGShelfGame(game: game, width: layout.cartridge, isSelected: game.id == selectedID, onOpen: onOpen, artwork: artwork, menu: menu)
                            .frame(width: layout.cell)
                            .padding(.leading, layout.gap(before: column))
                    }
                    if showsSoil, !look.trinkets.isEmpty, stratum.row.count < layout.columns {
                        let start = CGFloat(stratum.row.count) * (layout.cell + layout.columnSpacing)
                        FGShelfTrinkets(
                            width: CGFloat(layout.columns) * (layout.cell + layout.columnSpacing) - layout.columnSpacing - start,
                            posts: posts.map { $0 - layout.leading - start }, seed: stratum.index
                        )
                    }
                }
                .padding(.leading, layout.leading)
                .padding(.trailing, layout.trailing)
                .padding(.top, 14)
                FGShelfPlank()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            if showsSoil, isLast, look.finale > 0 {
                FGSceneryDepths(posts: posts).frame(height: depth).offset(y: depth - look.finale)
            }
        }
        .background(alignment: .top) { earth }
    }

    @ViewBuilder
    private var earth: some View {
        if showsSoil {
            // The last piece hangs below its own frame: it fills the window
            // when there are few games and the bounce at the end.
            Group {
                if stratum.index == 0 {
                    FGSoilBackground(posts: posts)
                } else {
                    FGTiledSprite(look.ground).scaleEffect(x: look.isMirrored && !stratum.index.isMultiple(of: 2) ? -1 : 1)
                        .overlay { if let post = look.post { FGShelfPosts(sprite: post, inner: posts) } }
                        .overlay(alignment: .top) {
                            if let light = look.light { FGTiledSprite(light).frame(height: light.size.height * fgPixel) }
                        }
                }
            }
            .frame(height: isLast ? depth : nil)
        }
    }

    /// How far the last piece reaches below its own top.
    private var depth: CGFloat { max(600, layout.size.height) }

    /// On wide screens one more upright holds the middle of the shelves.
    private var posts: [CGFloat] {
        guard layout.isWide, !layout.isShort, layout.columns >= 6 else { return [] }
        return [layout.leading + CGFloat(layout.columns / 2) * (layout.cell + layout.columnSpacing) - layout.columnSpacing / 2]
    }

    private var names: some View {
        HStack(alignment: .top, spacing: layout.columnSpacing) {
            ForEach(Array(stratum.namesAbove.enumerated()), id: \.element.id) { column, game in
                VStack(alignment: .leading, spacing: 0) {
                    FGShelfName(game.shelfTitle, lines: 3).foregroundStyle(Color(rgb: look.name))
                    if let time = game.playTime {
                        Text(time).foregroundStyle(Color(rgb: look.time)).lineLimit(1)
                    }
                }
                .fgText()
                .shadow(color: .black.opacity(0.35), radius: 0, x: fgPixel, y: fgPixel)
                .multilineTextAlignment(.leading)
                .modifier(FGLabelPlate(isShown: !showsSoil))
                .frame(width: layout.cell, alignment: .leading)
                .padding(.leading, layout.gap(before: column))
            }
        }
        .padding(.leading, layout.leading)
        .padding(.trailing, layout.trailing)
        // Beyond this size a column has no room for a whole word.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        // Each cartridge already says its name and time.
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func sign(_ title: String) -> some View {
        if layout.isLargeText {
            // Large letters take the whole width: one thing below the other.
            VStack(alignment: .leading, spacing: 12) {
                FGHangingSign(title: title, count: stratum.count)
                if stratum.index == 0 { sortMenu().modifier(FGLabelPlate(isShown: !showsSoil)) }
            }
            .padding(.leading, layout.leading)
            .padding(.trailing, layout.trailing)
        } else {
            signRow(title)
        }
    }

    private func signRow(_ title: String) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            FGHangingSign(title: title, count: stratum.count).layoutPriority(1)
            if showsSoil, layout.contentWidth >= 700, layout.isWide, layout.fold == nil {
                if let piece = look.besideSign.first { FGSpriteView(piece).padding(.leading, 60) }
                if let piece = look.besideSign.dropFirst().first { FGSpriteView(piece).padding(.leading, 90).padding(.bottom, 12) }
            }
            Spacer(minLength: 0)
            if stratum.index == 0 {
                sortMenu().modifier(FGLabelPlate(isShown: !showsSoil))
                if showsSoil { FGSpriteView(look.lamp).padding(.bottom, 14) }
            } else if showsSoil, !look.atEnd.isEmpty {
                FGSpriteView(look.atEnd[stratum.index % look.atEnd.count])
            }
        }
        .padding(.leading, layout.leading)
        .padding(.trailing, layout.trailing)
    }
}

/// What opens the menu that sorts the shelves, written on the soil.
struct FGSortLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title).fgText().lineLimit(1).fixedSize()
            if let arrow = FGPixelCache.painted("sort", width: 7, height: 4, { canvas in
                for row in 0..<4 { canvas.rect(row, row, 7 - 2 * row, 1, 0xFFF6DF) }
            }) {
                Image(decorative: arrow, scale: 1 / fgPixel).interpolation(.none)
            }
        }
        .foregroundStyle(FG.paper)
        .shadow(color: FG.ink, radius: 0, x: fgPixel / 2, y: fgPixel / 2)
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// A cartridge you can pick from a shelf.
private struct FGShelfGame<ID: Hashable, Artwork: View, GameMenu: View>: View {
    let game: FGValleyGame<ID>
    let width: CGFloat
    let isSelected: Bool
    let onOpen: (ID) -> Void
    let artwork: (ID) -> Artwork
    let menu: (ID) -> GameMenu

    var body: some View {
        Button { onOpen(game.id) } label: {
            FGShelfCartridge(plastic: game.plastic, width: width, isSelected: isSelected, isFavorite: game.isFavorite, badge: game.badge) {
                artwork(game.id)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FGCartridgePressStyle())
        .contextMenu { menu(game.id) }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Abre su ficha")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions { menu(game.id) }
        .accessibilityIdentifier("ipad.game.card")
    }

    private var accessibilityLabel: String {
        var parts = [game.title]
        if let time = game.playTime { parts.append("\(time) jugados") }
        switch game.badge {
        case .new: parts.append("Nuevo")
        case .finished: parts.append("Terminado")
        case nil: break
        }
        if game.isFavorite { parts.append("Favorito") }
        return parts.joined(separator: ", ")
    }
}

/// The cartridge lifts off the shelf under the finger.
struct FGCartridgePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(FGHoverLift(isPressed: configuration.isPressed))
    }
}

// MARK: - Stall

/// The market stall of the big screens: striped awning, cartridges inside
/// and their names on the counter.
private struct FGStall<ID: Hashable, Cartridge: View>: View {
    let title: String
    let count: Int
    let games: [FGValleyGame<ID>]
    let slots: Int
    @ViewBuilder var cartridge: (FGValleyGame<ID>) -> Cartridge
    @Environment(\.fgLook) private var look

    var body: some View {
        VStack(spacing: 0) {
            columns(alignment: .bottom) { game in cartridge(game) }
                .padding(.top, 44)
                .background {
                    Color(rgb: look.stall.inside)
                        .overlay(alignment: .leading) {
                            HStack(spacing: 30) {
                                ForEach(0..<20, id: \.self) { _ in Color(rgb: look.stall.stripe).frame(width: 2) }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.leading, 30)
                        }
                        .clipped()
                        .padding(.horizontal, 6)
                        .background { FGWoodBoard(drawing: look.stall.board) }
                }
            FGShelfPlank().frame(height: 20).clipped()
            columns(alignment: .top) { game in
                VStack(alignment: .leading, spacing: 0) {
                    FGShelfName(game.shelfTitle, lines: 2).foregroundStyle(Color(rgb: look.stall.name))
                    if let time = game.playTime { Text(time).foregroundStyle(Color(rgb: look.stall.time)).lineLimit(1) }
                }
                .fgText()
                .shadow(color: Color(rgb: look.stall.shadow), radius: 0, x: fgPixel, y: fgPixel)
                .multilineTextAlignment(.leading)
                .accessibilityHidden(true)
            }
            .padding(.top, 4)
            .padding(.bottom, 12)
            .background { FGWoodBoard(drawing: look.stall.counter).padding(.top, -4) }
        }
        .padding(.top, 20)
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                FGTiledSprite(look.stall.awning)
                    .frame(height: look.stall.awning.size.height * fgPixel)
                    .padding(.horizontal, -8)
                    .accessibilityHidden(true)
                FGHangingSign(title: title, count: count).offset(y: -26)
            }
        }
        .padding(.horizontal, 8)
    }

    private func columns<Item: View>(alignment: VerticalAlignment, @ViewBuilder item: @escaping (FGValleyGame<ID>) -> Item) -> some View {
        HStack(alignment: alignment, spacing: 8) {
            ForEach(games) { game in item(game).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(games.count..<max(slots, games.count), id: \.self) { _ in Color.clear.frame(height: 1).frame(maxWidth: .infinity) }
        }
        .padding(.horizontal, 20)
    }
}

/// Light letters need something dark behind them when the player's own colour
/// or photo takes the place of the soil.
private struct FGLabelPlate: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, isShown ? 6 : 0)
            .padding(.vertical, isShown ? 3 : 0)
            .background {
                if isShown { PixelRoundedRect(step: fgPixel, steps: 1).fill(Color(rgb: 0x2A1B33).opacity(0.72)) }
            }
    }
}

/// The name under a cartridge. One long word gets smaller letters instead of
/// a break in the middle.
private struct FGShelfName: View {
    let name: String
    let lines: Int

    init(_ name: String, lines: Int) {
        self.name = name
        self.lines = lines
    }

    var body: some View {
        if name.contains(where: \.isWhitespace) {
            Text(name).lineLimit(lines)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(name).lineLimit(1).fixedSize()
                Text(name).fgText(.small).lineLimit(lines)
            }
        }
    }
}
