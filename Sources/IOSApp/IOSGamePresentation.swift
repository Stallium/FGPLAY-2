import Foundation
import IOSRuntimeKit
import SwiftUI
import UIKit

enum IOSControlLayoutVariant: String, Codable, CaseIterable, Sendable {
    case phonePortrait
    case phoneLandscape
    case padPortrait
    case padLandscape
    // A phone that opens keeps its buttons apart for each way of holding it.
    case openPortrait
    case openLandscape
    case tabletop
    case book

    @MainActor static var current: Self {
        current(isLandscape: UIScreen.main.bounds.width > UIScreen.main.bounds.height)
    }

    @MainActor static func current(isLandscape: Bool) -> Self {
        switch (UIDevice.current.userInterfaceIdiom, isLandscape) {
        case (.pad, true): .padLandscape
        case (.pad, false): .padPortrait
        case (_, true): .phoneLandscape
        case (_, false): .phonePortrait
        }
    }

    var displayName: String {
        switch self {
        case .phonePortrait: "iPhone vertical"
        case .phoneLandscape: "iPhone horizontal"
        case .padPortrait: "iPad vertical"
        case .padLandscape: "iPad horizontal"
        case .openPortrait: "iPhone abierto, vertical"
        case .openLandscape: "iPhone abierto, horizontal"
        case .tabletop: "iPhone apoyado en la mesa"
        case .book: "iPhone a medio abrir"
        }
    }

    var isPad: Bool {
        self == .padPortrait || self == .padLandscape
    }

    var isLandscape: Bool {
        self == .phoneLandscape || self == .padLandscape || self == .openLandscape || self == .book
    }

    /// The inner screen of a phone that opens.
    var isOpen: Bool {
        switch self {
        case .openPortrait, .openLandscape, .tabletop, .book: true
        case .phonePortrait, .phoneLandscape, .padPortrait, .padLandscape: false
        }
    }

    /// The game's picture is fitted by its renderer into the space the
    /// controls leave; only on a phone held sideways its view is resized.
    var fitsInRenderer: Bool { isPad || isOpen || !isLandscape }

    /// Where a posture nobody has arranged yet takes the player's buttons
    /// from, closest first. The first one has the same screen.
    var relatives: [Self] {
        switch self {
        case .openPortrait: [.tabletop, .phonePortrait, .phoneLandscape]
        case .tabletop: [.openPortrait, .phonePortrait, .phoneLandscape]
        case .openLandscape: [.book, .phoneLandscape, .phonePortrait]
        case .book: [.openLandscape, .phoneLandscape, .phonePortrait]
        case .phonePortrait, .phoneLandscape, .padPortrait, .padLandscape: []
        }
    }

    /// Whether both show on a screen of the same shape and size.
    func sharesScreen(with other: Self) -> Bool { isOpen && other.isOpen && isLandscape == other.isLandscape }
}

enum IOSGameDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fit
    case fill
    case integer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: "Ajustar"
        case .fill: "Rellenar"
        case .integer: "Píxel exacto"
        }
    }

    var explanation: String {
        switch self {
        case .fit: "Muestra todo el juego y conserva sus proporciones."
        case .fill: "Llena el iPhone sin deformar; puede recortar arriba y abajo."
        case .integer: "Cada píxel del juego ocupa un número entero de píxeles de la pantalla. Puede dejar bordes."
        }
    }

    /// What the engine does inside the surface it is given. Filling needs
    /// the size chosen here; in the other modes the engine picks the scale,
    /// because only it knows the surface's size in device pixels.
    var screenFit: NativeScreenFit {
        switch self {
        case .fit: .fit
        case .fill: .fill
        case .integer: .wholePixels
        }
    }

    /// Modes that keep the whole game visible (the only ones offered in
    /// portrait and on iPad, where the controls need the free space).
    var showsWholeGame: Bool { self != .fill }

    static func available(isPad: Bool, isLandscape: Bool) -> [IOSGameDisplayMode] {
        isPad || !isLandscape ? allCases.filter(\.showsWholeGame) : allCases
    }

    static func available(for variant: IOSControlLayoutVariant) -> [IOSGameDisplayMode] {
        variant.fitsInRenderer ? allCases.filter(\.showsWholeGame) : allCases
    }
}

enum IOSGameVerticalFraming: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case center
    case bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: "Superior"
        case .center: "Centro"
        case .bottom: "Inferior"
        }
    }
}

struct IOSGamePresentationPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = currentSchemaVersion
    var displayMode: IOSGameDisplayMode = .fit
    var verticalFraming: IOSGameVerticalFraming = .center
    /// The touch controls sit beside (landscape) or below (portrait) the game
    /// image instead of over it; the image shrinks a little when needed.
    var keepsControlsBesideGame = true

    static let `default` = Self()

    /// What a screen starts with. A 4:3 game fills an iPad, and keeping the
    /// controls beside it would shrink it a lot, so on iPad they go over the
    /// image; an iPhone has room beside the image and keeps them there.
    static func defaults(for variant: IOSControlLayoutVariant) -> Self {
        var value = Self()
        value.keepsControlsBesideGame = !variant.isPad
        return value
    }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, displayMode, verticalFraming, keepsControlsBesideGame
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        displayMode = try container.decodeIfPresent(IOSGameDisplayMode.self, forKey: .displayMode) ?? .fit
        verticalFraming = try container.decodeIfPresent(IOSGameVerticalFraming.self, forKey: .verticalFraming)
            ?? .center
        keepsControlsBesideGame = try container.decodeIfPresent(Bool.self, forKey: .keepsControlsBesideGame) ?? true
    }
}

struct IOSGameViewportGeometry: Equatable, Sendable {
    let scaledSize: CGSize
    let offset: CGSize
    let scale: CGFloat

    static func calculate(
        container: CGSize,
        logicalGameSize: CGSize,
        mode: IOSGameDisplayMode,
        verticalFraming: IOSGameVerticalFraming
    ) -> Self {
        guard container.width > 0, container.height > 0,
              logicalGameSize.width > 0, logicalGameSize.height > 0 else {
            return Self(scaledSize: .zero, offset: .zero, scale: 0)
        }
        let widthScale = container.width / logicalGameSize.width
        let heightScale = container.height / logicalGameSize.height
        let fitScale = min(widthScale, heightScale)
        let scale: CGFloat
        switch mode {
        case .fit, .integer: scale = fitScale
        case .fill: scale = max(widthScale, heightScale)
        }
        let scaledSize = CGSize(
            width: logicalGameSize.width * scale,
            height: logicalGameSize.height * scale
        )
        let overflow = max(0, scaledSize.height - container.height)
        let verticalOffset: CGFloat
        switch verticalFraming {
        case .top: verticalOffset = overflow / 2
        case .center: verticalOffset = 0
        case .bottom: verticalOffset = -overflow / 2
        }
        return Self(
            scaledSize: scaledSize,
            offset: CGSize(width: 0, height: verticalOffset),
            scale: scale
        )
    }
}

struct IOSGameSurfacePlacement: Equatable, Sendable {
    let size: CGSize
    let offset: CGSize

    /// `horizontalShift` moves the fitted image on a landscape iPhone when
    /// the controls' gutters differ in width (the camera side is wider).
    static func calculate(
        container: CGSize,
        viewport: IOSGameViewportGeometry,
        variant: IOSControlLayoutVariant,
        horizontalShift: CGFloat = 0,
        verticalShift: CGFloat = 0
    ) -> Self {
        // The native ANGLE renderer owns aspect-ratio fitting and safe-area
        // centring on iPad. Cropping its full-screen CAMetalLayer inside a
        // second fitted SwiftUI frame applies the horizontal inset twice and
        // leaves the game stuck to the leading edge. Keep the native surface
        // full-container on iPad and in portrait, where the native renderer
        // reserves the lower control area. The inner screen of a phone that
        // opens works the same way, so folding it never resizes the surface.
        // Retain the established SwiftUI fit/fill placement only for
        // landscape iPhone.
        if variant.fitsInRenderer {
            return Self(size: container, offset: CGSize(width: 0, height: verticalShift))
        }
        return Self(
            size: viewport.scaledSize,
            offset: CGSize(width: viewport.offset.width + horizontalShift, height: viewport.offset.height)
        )
    }

    /// Sideways the renderer centres the game between the top and the bottom,
    /// whatever is reserved there. Half open like a book the image sits high on
    /// its page: the whole surface moves with it and keeps its size.
    static func verticalShift(picture: CGRect, surface: CGRect, displayScale: CGFloat) -> CGFloat {
        guard surface.width > surface.height, picture.height > 0, displayScale > 0 else { return 0 }
        return ((picture.midY - surface.midY) * displayScale).rounded() / displayScale
    }
}

@MainActor
final class IOSGamePresentationPreferencesStore: ObservableObject {
    @Published private(set) var preferences: IOSGamePresentationPreferences
    @Published private(set) var variant: IOSControlLayoutVariant
    @Published private(set) var lastErrorMessage: String?

    let gameID: UUID
    private let rootURL: URL

    init(
        gameID: UUID,
        variant: IOSControlLayoutVariant = .current,
        rootURL: URL? = nil
    ) {
        self.gameID = gameID
        self.variant = variant
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        self.rootURL = rootURL ?? applicationSupport
            .appendingPathComponent("GamePresentation", isDirectory: true)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
        let result = Self.load(rootURL: self.rootURL, variant: variant)
        preferences = result.preferences
        lastErrorMessage = result.errorMessage
    }

    var effectiveDisplayMode: IOSGameDisplayMode {
        let available = IOSGameDisplayMode.available(for: variant)
        return available.contains(preferences.displayMode) ? preferences.displayMode : .fit
    }

    func switchVariant(to newVariant: IOSControlLayoutVariant) {
        guard newVariant != variant else { return }
        variant = newVariant
        let result = Self.load(rootURL: rootURL, variant: newVariant)
        preferences = result.preferences
        lastErrorMessage = result.errorMessage
    }

    func update(
        displayMode: IOSGameDisplayMode? = nil,
        verticalFraming: IOSGameVerticalFraming? = nil,
        keepsControlsBesideGame: Bool? = nil
    ) throws {
        var value = preferences
        if let displayMode { value.displayMode = displayMode }
        if let verticalFraming { value.verticalFraming = verticalFraming }
        if let keepsControlsBesideGame { value.keepsControlsBesideGame = keepsControlsBesideGame }
        try save(value)
    }

    /// Controls beside the image only make sense when the whole game shows.
    var keepsControlsBesideGame: Bool {
        preferences.keepsControlsBesideGame && effectiveDisplayMode.showsWholeGame
    }

    func reset() throws {
        try save(.defaults(for: variant))
    }

    private func save(_ value: IOSGamePresentationPreferences) throws {
        var normalized = value
        normalized.schemaVersion = IOSGamePresentationPreferences.currentSchemaVersion
        if normalized == preferences {
            lastErrorMessage = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try IOSStorageCoordinator.writeIfChanged(
            encoder.encode(normalized),
            to: Self.url(rootURL: rootURL, variant: variant)
        )
        preferences = normalized
        lastErrorMessage = nil
    }

    private static func load(
        rootURL: URL,
        variant: IOSControlLayoutVariant
    ) -> (preferences: IOSGamePresentationPreferences, errorMessage: String?) {
        do {
            let value = try JSONDecoder().decode(
                IOSGamePresentationPreferences.self,
                from: Data(contentsOf: url(rootURL: rootURL, variant: variant))
            )
            guard value.schemaVersion == IOSGamePresentationPreferences.currentSchemaVersion else {
                throw CocoaError(.coderReadCorrupt)
            }
            return (value, nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            var value = IOSGamePresentationPreferences.defaults(for: variant)
            // Someone who likes exact pixels likes them on every screen of
            // the same phone.
            if let relative = variant.relatives.first(where: {
                FileManager.default.fileExists(atPath: url(rootURL: rootURL, variant: $0).path)
            }), load(rootURL: rootURL, variant: relative).preferences.displayMode == .integer {
                value.displayMode = .integer
            }
            return (value, nil)
        } catch {
            return (
                .defaults(for: variant),
                "La preferencia de pantalla no se ha podido leer. Se usa Ajustar sin borrar el archivo anterior."
            )
        }
    }

    private static func url(
        rootURL: URL,
        variant: IOSControlLayoutVariant
    ) -> URL {
        rootURL.appendingPathComponent("\(variant.rawValue).json", isDirectory: false)
    }
}

/// Keeps the screen awake while a game is on screen: people often play with a
/// controller or a keyboard and never touch it. SDL turns the idle timer off
/// when the first RPG Maker game starts and never turns it back on, and
/// GameMaker games do not use SDL, so each player sets it on open and close.
@MainActor
enum IOSGameplayScreenWake {
    static func setGameOnScreen(_ onScreen: Bool) {
        UIApplication.shared.isIdleTimerDisabled = onScreen
#if DEBUG
        print("RPGMR_IDLE_TIMER disabled=\(onScreen)")
#endif
    }
}
