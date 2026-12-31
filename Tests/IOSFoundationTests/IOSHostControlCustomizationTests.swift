import Foundation
import IOSRuntimeKit
import PlayerCore
import XCTest

@MainActor
final class IOSHostControlCustomizationTests: XCTestCase {
    func testSchemaFourMigrationAddsOptedInHostTurboWithoutChangingCustomGameControls() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = customizedLegacy(schema: 4)
        let bytes = try write(legacy, to: root)
        let store = makeStore(root: root, legacyTurboEnabled: true)

        XCTAssertEqual(store.layout.schemaVersion, 5)
        // Old layouts move onto automatic placement keeping every game key.
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertTrue(gameKeys(store.layout).isSuperset(of: gameKeys(legacy)))
        XCTAssertEqual(store.layout.movementMode, legacy.movementMode)
        XCTAssertEqual(store.layout.usesEightWayMovement, legacy.usesEightWayMovement)
        XCTAssertEqual(store.layout.appliedPresetRevision, legacy.appliedPresetRevision)
        XCTAssertEqual(hosts(store.layout).count, 1)
        XCTAssertNil(try XCTUnwrap(hosts(store.layout).first).key)
        XCTAssertEqual(try Data(contentsOf: backupURL(root: root, schema: 4)), bytes)
        // The keyboard and magnifier buttons nobody changed are not written.
        XCTAssertEqual(try decodedLayout(root: root).showingHostButtons(of: store.layout), store.layout)
    }

    func testSchemaFourMigrationWithoutConsentShowsFastForwardAndKeepsAltTurbo() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = customizedLegacy(schema: 4)
        let bytes = try write(legacy, to: root)
        let store = makeStore(root: root, legacyTurboEnabled: false)

        XCTAssertTrue(gameKeys(store.layout).isSuperset(of: gameKeys(legacy)))
        XCTAssertEqual(hosts(store.layout).count, 1, "fast-forward is on screen until the player hides it")
        XCTAssertNotNil(store.layout.elements.first { $0.key == .alt }, "the game's Alt stays a game key")
        XCTAssertEqual(try Data(contentsOf: backupURL(root: root, schema: 4)), bytes)
    }

    func testDeletionInSchemaFivePersistsWithLegacyConsentAndDoesNotRewriteBackup() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = customizedLegacy(schema: 4)
        let originalBytes = try write(legacy, to: root)
        let store = makeStore(root: root, legacyTurboEnabled: true)
        try store.setHostTurboVisible(false)
        let afterDeletion = try Data(contentsOf: layoutURL(root: root))

        let reloaded = makeStore(root: root, legacyTurboEnabled: true)
        XCTAssertFalse(reloaded.layout.hasHostTurbo, "Schema 5 records an intentional absence, regardless of legacy consent")
        XCTAssertTrue(gameKeys(reloaded.layout).isSuperset(of: gameKeys(legacy)))
        XCTAssertEqual(try Data(contentsOf: layoutURL(root: root)), afterDeletion)
        XCTAssertEqual(try Data(contentsOf: backupURL(root: root, schema: 4)), originalBytes)
        try reloaded.setHostTurboVisible(true)
        XCTAssertEqual(hosts(reloaded.layout).count, 1, "Only an explicit add restores the host control")
    }

    func testMissingLayoutsShowTheFastForwardButtonUntilThePlayerHidesIt() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for variant in IOSControlLayoutVariant.allCases {
            XCTAssertFalse(IOSControlLayout.preset(for: .pokemonRelict, variant: variant).hasHostTurbo)
            let plain = makeStore(root: root, variant: variant)
            let optedIn = makeStore(root: root, variant: variant, legacyTurboEnabled: true)
            XCTAssertEqual(hosts(plain.layout).count, 1)
            XCTAssertEqual(hosts(optedIn.layout).count, 1)
            XCTAssertNil(hosts(plain.layout).first?.key)
            XCTAssertEqual(plain.layout.elements.filter { $0.kind != .hostTurbo }.map(\.key),
                           optedIn.layout.elements.filter { $0.kind != .hostTurbo }.map(\.key))
        }
        // Hidden in one screen variant, it stays hidden there and only there.
        let store = makeStore(root: root, variant: .phoneLandscape)
        try store.setHostTurboVisible(false)
        XCTAssertFalse(makeStore(root: root, variant: .phoneLandscape).layout.hasHostTurbo)
        XCTAssertTrue(makeStore(root: root, variant: .phonePortrait).layout.hasHostTurbo)
    }

    func testExplicitAddIsIdempotentAndPreservesCustomTextGeometryAndOpacity() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root)
        try store.setHostTurboVisible(true)
        var edited = store.layout
        let index = try XCTUnwrap(edited.elements.firstIndex { $0.kind == .hostTurbo })
        edited.elements[index].label = "Avanzar"
        edited.elements[index].iconName = "hare.fill"
        edited.elements[index].center = .init(x: 0.61, y: 0.73)
        edited.elements[index].size = 92
        edited.elements[index].opacity = 0.41
        try store.save(edited)
        let customized = try XCTUnwrap(hosts(store.layout).first)
        try store.setHostTurboVisible(true)
        try store.setHostTurboVisible(true)
        XCTAssertEqual(hosts(store.layout), [customized])
        XCTAssertEqual(hosts(makeStore(root: root).layout), [customized])

        let gameControls = store.layout.elements.filter { $0.kind != .hostTurbo }
        try store.setHostTurboVisible(false)
        XCTAssertEqual(store.layout.elements, gameControls)
        XCTAssertFalse(makeStore(root: root, legacyTurboEnabled: true).layout.hasHostTurbo)
    }

    func testNormalizationKeepsOneHostControlStripsItsKeyAndNeverConvertsGameAlt() throws {
        var layout = customizedLegacy(schema: 4)
        var first = IOSControlLayout.hostTurboElement(variant: .phoneLandscape)
        first.label = "Turbo propio"
        first.center = .init(x: 0.52, y: 0.64)
        first.key = .alt
        layout.elements += [first, IOSControlLayout.hostTurboElement(variant: .phoneLandscape)]
        let normalized = layout.normalized()
        var expectedHost = first
        expectedHost.key = nil
        XCTAssertEqual(hosts(normalized), [expectedHost])
        XCTAssertEqual(normalized.elements.filter { $0.kind != .hostTurbo }, layout.elements.filter { $0.kind != .hostTurbo })
        XCTAssertEqual(try JSONDecoder().decode(IOSControlLayout.self, from: JSONEncoder().encode(normalized)), normalized)
        XCTAssertFalse(customizedLegacy(schema: 4).normalized().hasHostTurbo)
    }

    func testHostCustomizationAndDeletionAreIndependentAcrossVariantsAndCopyPreservesIdentity() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root)
        try store.setHostTurboVisible(true)
        var source = store.layout
        let index = try XCTUnwrap(source.elements.firstIndex { $0.kind == .hostTurbo })
        source.elements[index].label = "Mi avance"
        source.elements[index].center = .init(x: 0.63, y: 0.67)
        source.elements[index].size = 106
        try store.save(source)
        let sourceBytes = try Data(contentsOf: layoutURL(root: root))

        store.switchVariant(to: .padPortrait)
        XCTAssertTrue(store.layout.hasHostTurbo, "untouched variants show the default button")
        let copied = try XCTUnwrap(store.storedLayout(for: .phoneLandscape))
        XCTAssertEqual(copied.variant, .padPortrait)
        XCTAssertEqual(copied.elements, source.elements)
        try store.save(copied)
        XCTAssertEqual(hosts(store.layout), hosts(source))
        try store.setHostTurboVisible(false)
        XCTAssertEqual(try Data(contentsOf: layoutURL(root: root)), sourceBytes)
        store.switchVariant(to: .phoneLandscape)
        // Renaming the fast-forward button made the layout the player's own.
        var saved = source
        saved.arrangement = .custom
        XCTAssertEqual(store.layout, saved)
        store.switchVariant(to: .padPortrait)
        XCTAssertFalse(store.layout.hasHostTurbo)
    }

    func testOlderCustomLayoutsMigrateWithOptedInHostAndByteExactBackups() throws {
        for schema in 1...3 {
            let root = try temporaryRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let legacy = customizedLegacy(schema: schema)
            let bytes = try write(legacy, to: root)
            let store = makeStore(root: root, legacyTurboEnabled: true)
            XCTAssertEqual(hosts(store.layout).count, 1)
            XCTAssertEqual(store.layout.arrangement, .automatic)
            XCTAssertTrue(gameKeys(store.layout).isSuperset(of: gameKeys(legacy)))
            XCTAssertEqual(try Data(contentsOf: backupURL(root: root, schema: schema)), bytes)
            XCTAssertEqual(makeStore(root: root, legacyTurboEnabled: true).layout, store.layout)
        }
    }

    private func hosts(_ layout: IOSControlLayout) -> [IOSControlElement] {
        layout.elements.filter { $0.kind == .hostTurbo }
    }

    private func customizedLegacy(schema: Int) -> IOSControlLayout {
        var layout = IOSControlLayout.preset(for: .pokemonRelict, variant: .phoneLandscape)
        layout.schemaVersion = schema
        layout.usesEightWayMovement = false
        let index = layout.elements.firstIndex { $0.key == .alt }!
        layout.elements[index].label = "Mi turbo del juego"
        layout.elements[index].center = .init(x: 0.47, y: 0.66)
        layout.elements[index].size = 77
        layout.elements[index].opacity = 0.43
        return layout
    }

    private func makeStore(root: URL, variant: IOSControlLayoutVariant = .phoneLandscape,
                           legacyTurboEnabled: Bool = false) -> IOSControlLayoutStore {
        IOSControlLayoutStore(gameID: UUID(), profile: .pokemonRelict, variant: variant,
                              rootURL: root, legacyTurboEnabled: legacyTurboEnabled)
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-HostControl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Writes the layout as builds before automatic placement did: without
    /// the `arrangement` field.
    @discardableResult
    private func write(_ layout: IOSControlLayout, to root: URL) throws -> Data {
        let encoded = try JSONEncoder().encode(layout)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields["arrangement"] = nil
        let bytes = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
        try bytes.write(to: layoutURL(root: root))
        return bytes
    }

    private func gameKeys(_ layout: IOSControlLayout) -> Set<IOSInputKey> {
        Set(layout.elements.filter { $0.kind == .button }.compactMap(\.key))
    }

    private func decodedLayout(root: URL) throws -> IOSControlLayout {
        try JSONDecoder().decode(IOSControlLayout.self, from: Data(contentsOf: layoutURL(root: root)))
    }

    private func layoutURL(root: URL) -> URL { root.appendingPathComponent("\(IOSControlLayoutVariant.phoneLandscape.rawValue).json") }
    private func backupURL(root: URL, schema: Int) -> URL {
        root.appendingPathComponent("\(IOSControlLayoutVariant.phoneLandscape.rawValue).v\(schema)-backup.json")
    }
}
