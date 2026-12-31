import IOSRuntimeKit
import PlayerCore
import SwiftUI
import XCTest

/// FGplay's keyboard and magnifier buttons: there from the start, wherever
/// the player wants them and never in the way of what they arranged before.
@MainActor
final class IOSHostButtonsTests: XCTestCase {
    private let both = IOSControlElementKind.hostButtons
    private var root: URL!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("host-buttons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: "host-buttons-tests")
        defaults.removePersistentDomain(forName: "host-buttons-tests")
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: "host-buttons-tests")
    }

    private func store(_ variant: IOSControlLayoutVariant = .phoneLandscape,
                       profile: GameRuntimeRecipe = .init(genericXP: .ruby18)) -> IOSControlLayoutStore {
        IOSControlLayoutStore(gameID: UUID(), profile: profile, variant: variant, rootURL: root, defaults: defaults)
    }

    private func scene(_ layout: IOSControlLayout, _ context: IOSControlArrangementContext, controller: Bool = false) -> IOSControlScene {
        .make(layout: layout, context: context, pauseName: "Pausa", fastForwardName: "×2", hidesGameControls: controller)
    }

    private func without(_ layout: IOSControlLayout, _ kinds: [IOSControlElementKind]) -> IOSControlLayout {
        var layout = layout
        layout.elements.removeAll { kinds.contains($0.kind) }
        return layout
    }

    /// The factory layout as if the player had dragged a few buttons.
    private func arranged(_ variant: IOSControlLayoutVariant) -> IOSControlLayout {
        var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true)
        layout.arrangement = .custom
        for (index, element) in layout.elements.enumerated() where element.kind == .button {
            layout.elements[index].center.y = max(0.1, element.center.y - 0.07)
        }
        return layout
    }

    // MARK: There from the start

    func testBothButtonsAreThereFromTheStartOnEveryScreenAndEngine() {
        for variant in IOSControlLayoutVariant.allCases {
            for profile in [GameRuntimeRecipe(genericXP: .ruby18), .gameMaker8] {
                let layout = store(variant, profile: profile).layout
                for kind in both { XCTAssertTrue(layout.has(kind), "\(variant) \(kind)") }
                XCTAssertEqual(layout.arrangement, .automatic)
            }
        }
        XCTAssertEqual(IOSControlLayout.hostButton(.hostKeyboard).id, .stableControlID("host.keyboard"))
        XCTAssertEqual(IOSControlLayout.hostButton(.hostMagnifier).id, .stableControlID("host.magnifier"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [], "looking saves nothing")
    }

    func testWhoeverTurnedTheMagnifierOffKeepsItOffUntilTheyWantItInAGame() throws {
        defaults.set(false, forKey: IOSMagnifierPreferenceKey.showsButton)
        XCTAssertFalse(store().layout.has(.hostMagnifier))
        XCTAssertFalse(store(.padPortrait).layout.has(.hostMagnifier))
        XCTAssertTrue(store().layout.has(.hostKeyboard))
        try store().setHostButton(.hostMagnifier, visible: true)
        XCTAssertTrue(store().layout.has(.hostMagnifier))
        XCTAssertFalse(store(.phonePortrait).layout.has(.hostMagnifier), "each screen has its own")
        XCTAssertEqual(defaults.object(forKey: IOSMagnifierPreferenceKey.showsButton) as? Bool, false)
        defaults.set(true, forKey: IOSMagnifierPreferenceKey.showsButton)
        XCTAssertTrue(store(.phonePortrait).layout.has(.hostMagnifier))
    }

    func testHidingOneKeepsTheLayoutAutomaticAndSurvivesEverything() throws {
        let store = store()
        try store.setHostTurboVisible(false)
        let fastForward = try Data(contentsOf: root.appendingPathComponent("fast-forward-button.json"))
        try store.setHostButton(.hostKeyboard, visible: false)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("fast-forward-button.json")), fastForward)

        // The game's plan arrives while playing, the player resets, reopens.
        var plan = GameControlAnalyzer.defaultRGSSPlan()
        plan.scriptSectionCount += 1
        store.applyAnalyzedPlan(plan)
        XCTAssertFalse(store.layout.has(.hostKeyboard))
        XCTAssertTrue(store.layout.has(.hostMagnifier))
        try store.reset()
        XCTAssertFalse(store.layout.has(.hostKeyboard))
        XCTAssertTrue(store.layout.has(.hostMagnifier))
        XCTAssertFalse(self.store().layout.has(.hostKeyboard))
        XCTAssertTrue(self.store(.phonePortrait).layout.has(.hostKeyboard))
        // A posture without a choice of its own follows its closest screen.
        XCTAssertEqual(self.store(.book).layout.has(.hostKeyboard), self.store(.openLandscape).layout.has(.hostKeyboard))
        try store.setHostButton(.hostKeyboard, visible: true)
        XCTAssertTrue(self.store().layout.has(.hostKeyboard))
    }

    func testRemovingOneInTheEditorIsRemembered() throws {
        let store = store()
        try store.save(without(store.layout, [.hostMagnifier]))
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertFalse(self.store().layout.has(.hostMagnifier))
    }

    // MARK: What the player arranged

    func testALayoutArrangedBeforeGainsThemWithoutAnythingElseMoving() throws {
        for (name, variant, context) in IOSTestScreen.all {
            let old = arranged(variant)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let url = root.appendingPathComponent("\(variant.rawValue).json")
            let bytes = try encoder.encode(old)
            try bytes.write(to: url)
            let layout = store(variant).layout
            XCTAssertEqual(try Data(contentsOf: url), bytes, "opening it does not write it")
            for isAutomatic in [false, true] {
                var new = layout
                if isAutomatic { new = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true).showingHostButtons(of: layout) }
                for controller in [false, true] {
                    // The keyboard changes nothing; the magnifier is where it was.
                    let before = scene(without(new, [.hostKeyboard]), context, controller: controller)
                    let after = scene(new, context, controller: controller)
                    XCTAssertEqual(after.elements, before.elements, name)
                    XCTAssertEqual(after.pause, before.pause, name)
                    XCTAssertEqual(after.picture, before.picture, name)
                    XCTAssertEqual(after.pauseLegend, before.pauseLegend, name)
                    XCTAssertEqual(after.fastForwardLegend, before.fastForwardLegend, name)
                    XCTAssertEqual(after.hostButtons.filter { $0.kind == .hostMagnifier }, before.hostButtons, name)
                    XCTAssertEqual(after.hostButtons.count, 2)
                }
            }
            try FileManager.default.removeItem(at: url)
        }
    }

    func testTheyTouchNothingOnAnyScreenHoweverManyKeysTheGameHas() {
        let keys: [IOSInputKey] = [.a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n]
        for (name, variant, context) in IOSTestScreen.all {
            for count in [0, 3, 7, 9, 11, 14] {
                for isAutomatic in [true, false] {
                    var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true)
                    layout.elements.removeAll { $0.slot == .extra }
                    layout.elements += keys.prefix(count).map {
                        IOSControlElement(kind: .button, label: $0.rawValue, key: $0, center: .init(x: 0.5, y: 0.5), size: 44, slot: .extra)
                    }
                    layout = layout.arrangedForNominalScreen()
                    if !isAutomatic { layout.arrangement = .custom }
                    for kind in both { layout.setHostButton(kind, visible: true) }
                    let scene = scene(layout, context)
                    let what = "\(name), \(count) more keys, automatic: \(isAutomatic)"
                    let screen = CGRect(origin: .zero, size: context.container)
                    let others = scene.elements.map { IOSControlPlacementResolver.frame(for: $0, in: scene.container) } + [scene.pause]
                    XCTAssertEqual(scene.hostButtons.count, 2, what)
                    for (index, frame) in scene.hostButtonFrames.enumerated() {
                        XCTAssertTrue(screen.contains(frame), "\(what): \(frame)")
                        XCTAssertGreaterThanOrEqual(frame.width, 44)
                        for other in others where index == 1 || isAutomatic || count < 7 {
                            XCTAssertFalse(IOSControlPlacementResolver.overlaps(frame.insetBy(dx: 0.5, dy: 0.5), other), "\(what): \(scene.hostButtons[index].label) \(frame) over \(other)")
                        }
                        XCTAssertFalse(frame.intersects(scene.picture) && isAutomatic && count <= 9, "\(what): \(scene.hostButtons[index].label) over the image")
                        if scene.hostButtons[index].kind == .hostKeyboard, isAutomatic, count == 0, context.isLandscape {
                            XCTAssertFalse(frame.intersects(scene.picture.insetBy(dx: -FGConsoleShell.sideRim, dy: 0)), "\(what): on the image's frame")
                        }
                    }
                    XCTAssertFalse(scene.hostButtonFrames[0].intersects(scene.hostButtonFrames[1]), what)
                }
            }
        }
    }

    func testTheEditorOpensWithThemWhereTheGameShowsThem() {
        for (name, variant, context) in IOSTestScreen.all {
            let playing = store(variant).layout
            var editing = playing
            let arrangement = IOSControlArranger.arrange(playing.visibleElements, context: context)
            editing.elements = arrangement.applied(to: playing.elements, in: context.container)
            editing.arrangement = .custom
            let frames = { (scene: IOSControlScene) in Dictionary(uniqueKeysWithValues: zip(scene.hostButtons.map(\.label), scene.hostButtonFrames)) }
            let shown = frames(scene(playing, context)), edited = frames(scene(editing, context))
            XCTAssertFalse(edited["Teclado"]!.intersects(CGRect(x: context.container.width / 2 - 200, y: 0, width: 400, height: 72)),
                           "\(name): under the editor's bar")
            for label in ["Teclado", "Lupa"] {
                XCTAssertEqual(edited[label]!.midX, shown[label]!.midX, accuracy: 0.5, "\(name) \(label)")
                XCTAssertEqual(edited[label]!.midY, shown[label]!.midY, accuracy: 0.5, "\(name) \(label)")
            }
        }
    }

    func testFadingOneKeepsTheLayoutAutomaticAndIsRemembered() throws {
        let store = store()
        var layout = store.layout
        layout.elements[layout.elements.firstIndex { $0.kind == .hostKeyboard }!].opacity = 0.4
        try store.save(layout)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertEqual(self.store().layout.elements.first { $0.kind == .hostKeyboard }?.opacity, 0.4)
        XCTAssertEqual(self.store().layout.rebuilt(profile: .init(genericXP: .ruby18), plan: nil).elements.first { $0.kind == .hostKeyboard }?.opacity, 0.4)
    }

    // MARK: Moved by the player

    func testMovedOrResizedTheyStayPutAndEarlierVersionsStillReadTheFile() throws {
        let store = store()
        var layout = store.layout
        let index = try XCTUnwrap(layout.elements.firstIndex { $0.kind == .hostKeyboard })
        layout.elements[index].center = .init(x: 0.45, y: 0.5)
        layout.elements[index].size = 80
        layout.elements[index].followsFGplay = nil
        layout.arrangement = .custom
        try store.save(layout)
        let reloaded = self.store().layout
        let keyboard = try XCTUnwrap(reloaded.elements.first { $0.kind == .hostKeyboard })
        XCTAssertEqual(keyboard.center, .init(x: 0.45, y: 0.5))
        XCTAssertEqual(keyboard.size, 80)
        XCTAssertEqual(reloaded, store.layout)
        XCTAssertFalse(self.store(.phonePortrait).layout.elements.contains { $0.size == 80 && $0.kind == .hostKeyboard })

        let context = IOSControlArrangementContext.nominal(for: .phoneLandscape)
        for controller in [false, true] {
            let drawn = try XCTUnwrap(scene(reloaded, context, controller: controller).hostButtons.first { $0.kind == .hostKeyboard })
            XCTAssertEqual(drawn.center.x, 0.45, accuracy: 0.001)
            XCTAssertEqual(drawn.size, 80)
        }
        // The magnifier, not moved, is where it is without any of this.
        let magnifier = { (layout: IOSControlLayout) in self.scene(layout, context).hostButtons.first { $0.kind == .hostMagnifier } }
        XCTAssertEqual(magnifier(reloaded)?.center, magnifier(without(reloaded, [.hostKeyboard]))?.center)

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("phoneLandscape.json"))) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 5)
        let kinds = Set((json["elements"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String })
        XCTAssertTrue(kinds.isSubset(of: ["button", "hostTurbo", "joystick", "directionalPad"]), "\(kinds)")
        XCTAssertEqual((json["hostElements"] as? [[String: Any]])?.count, 1)
    }

    func testOnlyOneOfEachIsKeptAndTheyPressNoKey() {
        var layout = store().layout
        var copy = IOSControlLayout.hostButton(.hostKeyboard)
        copy.id = UUID()
        copy.key = .alt
        layout.elements.insert(copy, at: 0)
        let normalized = layout.normalized()
        XCTAssertEqual(normalized.elements.filter { $0.kind == .hostKeyboard }.count, 1)
        XCTAssertNil(normalized.elements.first { $0.kind == .hostKeyboard }?.key)
        XCTAssertEqual(normalized.elements.suffix(2).map(\.kind), both)
    }
}
