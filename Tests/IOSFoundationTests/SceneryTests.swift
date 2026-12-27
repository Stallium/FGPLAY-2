import PlayerCore
import SwiftUI
import XCTest

/// The places FGplay can live in: the choice is kept, and each one covers
/// every screen.
@MainActor
final class SceneryTests: XCTestCase {
    override func setUp() async throws {
        // Without the app around, its drawings are in this bundle.
        FGPixelCache.bundle = Bundle(for: Self.self)
    }

    override func tearDown() async throws {
        FGPixelCache.bundle = .main
        FGPixelCache.removeAll()
    }

    func testEveryDrawingIsThere() {
        for sprite in FGSprite.allCases {
            XCTAssertEqual(sprite.image.map { CGSize(width: $0.width, height: $0.height) }, sprite.size, sprite.rawValue)
        }
    }

    // MARK: The choice

    func testLooksSavedBeforeThePlacesStayInTheValley() throws {
        var look = AppAppearancePreferences.default
        look.theme = .pocketGreen
        look.landscape = .night
        look.scenery = .bedroom
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(look)) as? [String: Any])
        XCTAssertEqual(saved["scenery"] as? String, "bedroom")
        XCTAssertEqual(try decoded(saved).scenery, .bedroom)
        for scenery in [nil, "somewhereNew"] as [String?] {
            saved["scenery"] = scenery
            let old = try decoded(saved)
            XCTAssertEqual(old.scenery, .valley)
            XCTAssertEqual(old.landscape, .night)
            XCTAssertEqual(old.theme, .pocketGreen)
        }
    }

    func testMovingKeepsThePhotoTheColoursAndTheHour() {
        var look = AppAppearancePreferences.default
        look.background = .custom
        look.customBackgroundFile = "photo.heic"
        look.landscape = .dusk
        look.accent = .custom
        let before = look
        XCTAssertFalse(look.showsPlace)
        look.move(to: .arcade)
        XCTAssertTrue(look.showsPlace)
        XCTAssertEqual(look.scenery, .arcade)
        XCTAssertEqual(look.customBackgroundFile, "photo.heic")
        XCTAssertEqual(look.backgroundColor, before.backgroundColor)
        XCTAssertEqual(look.landscape, .dusk)
        XCTAssertEqual(look.accent, .custom)
        XCTAssertEqual(look.scenerySummary, "Los recreativos, al atardecer.")
    }

    private static let madrid: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid") ?? .gmt
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(Self.madrid.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    func testTheSurpriseIsAnotherPlaceEveryDay() throws {
        let calendar = Self.madrid
        // Two whole years, with the changes of the clock and their celebrations.
        let first = try date(2026, 12, 26, 0, 5)
        let days = try (0..<731).map { try XCTUnwrap(calendar.date(byAdding: .day, value: $0, to: first)) }
        let places = days.map { AppScenery.surprise.resolved(at: $0, calendar: calendar) }
        let party = days.map { AppScenery.celebration(at: $0, calendar: calendar) != nil }
        for index in 1..<days.count where !party[index] && !party[index - 1] { XCTAssertNotEqual(places[index], places[index - 1]) }
        let count = AppScenery.everyday.count
        for start in 0..<days.count - count where !party[start..<start + count].contains(true) {
            XCTAssertEqual(Set(places[start..<start + count]), Set(AppScenery.everyday))
        }
        for day in days.prefix(9) {
            let night = try XCTUnwrap(calendar.date(byAdding: .hour, value: 23, to: day))
            XCTAssertEqual(AppScenery.surprise.resolved(at: day, calendar: calendar), AppScenery.surprise.resolved(at: night, calendar: calendar))
            XCTAssertEqual(AppScenery.bedroom.resolved(at: day, calendar: calendar), .bedroom)
        }
    }

    // MARK: Celebrations

    /// Every day of the year on which one comes up by itself.
    private static let parties: [AppScenery: Set<Int>] = [
        .christmas: [12_23, 12_24, 12_25, 12_26],
        .newYear: [12_31, 1_01],
        .valentine: [2_13, 2_14],
        .halloween: [10_30, 10_31, 11_01],
    ]

    func testCelebrationsComeOnlyOnTheirDates() throws {
        XCTAssertEqual(Set(AppScenery.celebrations), Set(Self.parties.keys))
        var day = try date(2027, 1, 1), seen: [AppScenery: Set<Int>] = [:]
        let end = try date(2029, 1, 1)
        while day < end {
            let parts = Self.madrid.dateComponents([.month, .day], from: day), today = (parts.month ?? 0) * 100 + (parts.day ?? 0)
            let expected = Self.parties.first { $0.value.contains(today) }?.key
            XCTAssertEqual(AppScenery.celebration(at: day, calendar: Self.madrid), expected, "\(today)")
            let place = AppScenery.surprise.resolved(at: day, calendar: Self.madrid)
            if let expected { XCTAssertEqual(place, expected, "\(today)") } else { XCTAssertTrue(AppScenery.everyday.contains(place), "\(today)") }
            if let expected { seen[expected, default: []].insert(today) }
            day = try XCTUnwrap(Self.madrid.date(byAdding: .day, value: 1, to: day))
        }
        XCTAssertEqual(seen, Self.parties)
    }

    func testCelebrationsBeginAndEndAtMidnight() throws {
        for (place, days) in Self.parties {
            let season = try XCTUnwrap(place.season)
            XCTAssertTrue(days.contains(season.first)); XCTAssertTrue(days.contains(season.last))
            let first = try date(2027, season.first / 100, season.first % 100, 0, 0)
            let last = try date(season.last < season.first ? 2028 : 2027, season.last / 100, season.last % 100, 23, 59)
            XCTAssertNil(AppScenery.celebration(at: first.addingTimeInterval(-1), calendar: Self.madrid), "\(place)")
            XCTAssertEqual(AppScenery.celebration(at: first, calendar: Self.madrid), place)
            XCTAssertEqual(AppScenery.celebration(at: last, calendar: Self.madrid), place)
            XCTAssertNil(AppScenery.celebration(at: last.addingTimeInterval(61), calendar: Self.madrid), "\(place)")
        }
    }

    func testASeasonMayGoPastTheEndOfTheYear() {
        let season = AppScenery.Season(first: 12_31, last: 1_01)
        XCTAssertTrue(season.contains(month: 12, day: 31)); XCTAssertTrue(season.contains(month: 1, day: 1))
        for (month, day) in [(12, 30), (1, 2), (6, 15)] { XCTAssertFalse(season.contains(month: month, day: day), "\(day)/\(month)") }
    }

    /// The dates are those of the street, whatever calendar the phone uses.
    func testCelebrationsDoNotDependOnThePlayersCalendar() throws {
        for identifier in [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura, .chinese] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = Self.madrid.timeZone
            XCTAssertEqual(AppScenery.surprise.resolved(at: try date(2027, 12, 25), calendar: calendar), .christmas, "\(identifier)")
            XCTAssertNil(AppScenery.celebration(at: try date(2027, 6, 15), calendar: calendar), "\(identifier)")
        }
        // At the same moment, another day somewhere else.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let eve = try date(2027, 12, 22, 20)
        XCTAssertEqual(AppScenery.celebration(at: eve, calendar: tokyo), .christmas)
        XCTAssertNil(AppScenery.celebration(at: eve, calendar: Self.madrid))
    }

    func testWhoeverChoseAPlaceKeepsItOnTheseDates() throws {
        for place in AppScenery.places {
            for (month, day) in [(12, 25), (12, 31), (1, 1), (2, 14), (10, 31), (6, 15)] {
                XCTAssertEqual(place.resolved(at: try date(2027, month, day), calendar: Self.madrid), place)
            }
        }
    }

    func testThePageHasEveryPlaceOnce() {
        let shown = AppScenery.homes + AppScenery.celebrations
        XCTAssertEqual(shown.count, AppScenery.allCases.count)
        XCTAssertEqual(Set(shown), Set(AppScenery.allCases))
        XCTAssertFalse(AppScenery.homes.contains { $0.season != nil })
    }

    func testEveryPlaceHasANameOfItsOwn() {
        let names = AppScenery.allCases.map(\.displayName)
        XCTAssertFalse(names.contains(""))
        XCTAssertEqual(Set(names).count, names.count)
    }

    // MARK: The drawing

    func testEveryPlaceCoversEveryScreen() throws {
        for scenery in AppScenery.places {
            guard let place = scenery.place else { continue }
            for hour in [AppLandscape.day, .dusk, .night] {
                for (name, frame) in Self.screens {
                    let canvas = FGPixelCanvas(width: frame.width, height: frame.height), painted = place.init(frame: frame, hour: hour)
                    painted.paint(on: canvas)
                    XCTAssertEqual(try holes(in: canvas.image), 0, "\(scenery) \(hour) \(name)")
                    for ornament in painted.ornaments {
                        XCTAssertTrue(ornament.steps.indices.contains(ornament.still), "\(scenery) \(ornament.id)")
                        XCTAssertTrue(ornament.steps.allSatisfy { $0.seconds > 0.05 }, "\(scenery) \(ornament.id)")
                        // With a width it is repeated in a row: whoever goes from one place to another goes alone.
                        if ornament.width != nil, !ornament.isPassingBy {
                            XCTAssertTrue(ornament.steps.allSatisfy { $0.x == 0 }, "\(scenery) \(ornament.id)")
                        }
                    }
                    XCTAssertEqual(Set(painted.ornaments.map(\.id)).count, painted.ornaments.count, "\(scenery) \(name)")
                    if frame.kind == .backdrop { XCTAssertTrue(painted.ornaments.isEmpty, "A background stays still") }
                }
            }
        }
    }

    /// Fireworks, bats and whoever looks out now and then: they come back
    /// after every pause, the first one included.
    func testAnOrnamentThatHidesForAMomentComesBack() async throws {
        final class Notes { var widths: [CGFloat] = [] }
        let notes = Notes(), sprite = FGSprite.skyOrbDay, full = sprite.size.width * fgPixel
        let ornament = FGOrnament(id: "now and then", x: 0, y: 0, steps: [.init(sprite: nil, seconds: 0.05), .init(sprite: sprite, seconds: 0.05), .init(sprite: nil, seconds: 0.05)])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        // Among others, as a place has them: alone it would always have a view.
        window.rootViewController = UIHostingController(rootView: ZStack(alignment: .topLeading) {
            Color.black
            ForEach([ornament]) { ornament in
                FGOrnamentView(ornament: ornament).background(GeometryReader { proxy -> Color in
                    if notes.widths.last != proxy.size.width { notes.widths.append(proxy.size.width) }
                    return Color.clear
                })
            }
        })
        window.isHidden = false
        window.layoutIfNeeded()
        defer { window.isHidden = true }
        let end = Date().addingTimeInterval(20)
        while notes.widths.count(where: { $0 == full }) < 3, Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(Array(notes.widths.prefix(6)), [0, full, 0, full, 0, full])
    }

    // MARK: The scenes of «Fondo»

    func testTheScenesKeepTheirIdentifiersAndTheirNames() {
        // What a player chose is saved under these identifiers.
        let expected = [
            "Meadow": "Pradera al atardecer", "StarLake": "Lago estrellado", "Forest": "Bosque profundo", "Beach": "Playa tropical",
            "Snow": "Cumbres nevadas", "Desert": "Desierto dorado", "Neon": "Ciudad neón", "Crystal": "Cueva de cristal",
            "Space": "Espacio profundo", "Ocean": "Bajo el mar", "Autumn": "Otoño", "Volcano": "Volcán",
            "CrystalGrotto": "Gruta de cristal", "MoonCastle": "Castillo nocturno", "LavaRealm": "Reino de lava",
            "ForestRuins": "Ruinas del bosque", "SkyIslands": "Islas del cielo", "MushroomVillage": "Aldea de las setas",
            "Aurora": "Aurora boreal", "DesertTemple": "Templo del desierto", "SkySanctuary": "Santuario celeste",
            "SunkenCity": "Ciudad sumergida",
        ]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: FGPixelScene.allCases.map { ($0.rawValue, $0.displayName) }), expected)
    }

    func testEverySceneIsPaintedOrHasItsTwoPictures() {
        for scene in FGPixelScene.allCases where FGVista.painter(for: scene) == nil {
            for wide in [false, true] { XCTAssertNotNil(UIImage(named: scene.pictureName(wide: wide), in: Bundle(for: Self.self), compatibleWith: nil), scene.pictureName(wide: wide)) }
        }
        XCTAssertEqual(FGPixelScene.allCases.count { FGVista.painter(for: $0) != nil }, 10)
    }

    func testThePaintedScenesCoverEveryScreen() throws {
        // Upright and on its side, in half a screen, in a gallery and in a tall narrow window.
        let sizes = [(188, 406), (201, 437), (437, 201), (334, 188), (410, 590), (597, 417), (683, 512), (160, 512), (960, 540), (200, 267), (2, 2)]
        for scene in FGPixelScene.allCases {
            guard let paint = FGVista.painter(for: scene) else { continue }
            for (width, height) in sizes {
                let canvas = FGPixelCanvas(width: width, height: height)
                paint(canvas)
                XCTAssertEqual(try holes(in: canvas.image), 0, "\(scene) \(width)x\(height)")
            }
        }
    }

    func testLampsOutsideTheDrawingDoNotBreakIt() {
        let canvas = FGPixelCanvas(width: 20, height: 10)
        for (x, y) in [(-90, 5), (90, 5), (5, -90), (5, 90), (90, 90), (22, 12)] {
            canvas.glow(x: x, y: y, radius: 8, color: 0xFFC02E, strength: 0.4)
        }
        XCTAssertNotNil(canvas.image)
    }

    func testTheGroundOfEveryPlaceHasNoHoles() throws {
        let overlap = Int(FGSoilBackground.overlap / fgPixel)
        for scenery in AppScenery.places {
            for hour in [AppLandscape.day, .dusk, .night] {
                let look = scenery.look(hour)
                XCTAssertEqual(try holes(in: look.ground.image), 0, "\(scenery) \(hour)")
                XCTAssertEqual(try holes(in: look.shelf.image), 0, "\(scenery) \(hour)")
                let edge = try XCTUnwrap(look.edge.image)
                // Its first rows hang over the scene.
                let below = edge.cropping(to: CGRect(x: 0, y: overlap, width: edge.width, height: edge.height - overlap))
                XCTAssertEqual(try holes(in: below), 0, "\(scenery) \(hour)")
            }
        }
    }

    func testEveryMiniatureIsWhole() throws {
        for scenery in AppScenery.allCases {
            for size in [(208, 271), (247, 322), (302, 393)] {
                let image = scenery.miniature(hour: .dusk, width: size.0, height: size.1)
                XCTAssertEqual(try holes(in: image), 0, "\(scenery) \(size)")
            }
        }
    }

    // MARK: Helpers

    /// Phones, iPads and Macs in drawing pixels, as the library lays them out.
    private static let screens: [(String, FGSceneFrame)] = {
        func box(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> FGSceneBox { FGSceneBox(x: x, y: y, width: width, height: height) }
        return [
            ("small phone", .init(kind: .library, width: 160, height: 352, sky: 10, title: box(7, 14, 64, 20), television: box(0, 44, 160, 157), column: box(5, 209, 150, 118))),
            ("phone", .init(kind: .library, width: 201, height: 371, sky: 31, title: box(7, 36, 64, 20), television: box(20, 96, 160, 157), column: box(5, 261, 190, 90))),
            ("phone on its side", .init(kind: .library, width: 437, height: 196, sky: 0, title: box(212, 4, 64, 20), television: box(42, 4, 160, 157), column: box(212, 4, 180, 140))),
            ("iPad", .init(kind: .library, width: 597, height: 332, sky: 12, title: box(16, 16, 108, 30), television: box(30, 62, 184, 175), column: box(286, 66, 280, 220), stall: box(286, 170, 280, 120))),
            ("iPad without a stall", .init(kind: .library, width: 597, height: 260, sky: 12, title: box(16, 16, 108, 30), television: box(30, 62, 184, 175), column: box(286, 66, 280, 80))),
            ("wide Mac", .init(kind: .library, width: 1280, height: 300, sky: 0, television: box(330, 50, 220, 202), column: box(610, 54, 300, 90))),
            ("before the first layout", .init(kind: .library, width: 201, height: 40, sky: 31)),
            ("searching", .init(kind: .search, width: 201, height: 100, sky: 31)),
            ("searching, no clock", .init(kind: .search, width: 600, height: 44, sky: 0)),
            ("page", .init(kind: .page, width: 201, height: 420, sky: 31, stage: box(10, 90, 180, 140))),
            ("wide page", .init(kind: .page, width: 597, height: 260, sky: 12, stage: box(30, 80, 230, 150))),
            ("page before the first layout", .init(kind: .page, width: 201, height: 30, sky: 31)),
            ("cartridge on a small phone", .init(kind: .launch, width: 160, height: 284, sky: 10, television: box(0, 33, 160, 157))),
            ("cartridge on a phone", .init(kind: .launch, width: 201, height: 437, sky: 31, television: box(20, 88, 160, 157))),
            ("cartridge on its side", .init(kind: .launch, width: 437, height: 201, sky: 0, television: box(104, 4, 160, 157))),
            ("cartridge on an iPad", .init(kind: .launch, width: 274, height: 394, sky: 8, television: box(57, 73, 160, 157))),
            ("cartridge on a Mac", .init(kind: .launch, width: 380, height: 250, sky: 0, television: box(84, 4, 160, 157))),
            ("panel of a Mac while it plays", .init(kind: .launch, width: 380, height: 250, television: box(14, 32, 160, 157), column: box(186, 21, 182, 178))),
            ("tall background", .init(kind: .backdrop, width: 201, height: 437)),
            ("wide background", .init(kind: .backdrop, width: 864, height: 540)),
            ("tiny background", .init(kind: .backdrop, width: 43, height: 57)),
        ]
    }()

    private func decoded(_ saved: [String: Any]) throws -> AppAppearancePreferences {
        try JSONDecoder().decode(AppAppearancePreferences.self, from: JSONSerialization.data(withJSONObject: saved))
    }

    /// Pixels that let something show through.
    private func holes(in image: CGImage?) throws -> Int {
        let image = try XCTUnwrap(image), width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        try alpha.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return alpha.count { $0 != 255 }
    }
}
