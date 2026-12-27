import AppKit
import CompatibilityKit
@testable import FGplay
import GM8Runtime
import ImageIO
import PlayerCore
import XCTest

final class GM8MacPlayerTests: XCTestCase {
    func testControllerFollowsTheGamesOwnKeyTable() {
        // Proyecto Reloaded's key table: map (`ex`), battle (`bt`), menus,
        // screens of their own, the title screen and a second player.
        let table: [String: Int] = [
            "key_ex_accion": 90, "key_global_accion": 90, "key_menu_accion": 90, "key_bt_Ataque1": 90,
            "key_ex_correr": 88, "key_menu_cancel": 88, "key_obj_cancel": 88, "key_bt_Ataque2": 88,
            "key_menu_principal": 13, "key_ex_dialogo3": 13,
            "key_ex_pescar": 67, "key_bt_Ataque3": 67, "key_obj_orden": 67,
            "key_ex_bicicleta": 86, "key_bt_Ataque4": 86, "key_bt_baya_safari": 86,
            "key_ex_sacar_pokemon": 66, "key_bt_ball": 66,
            "key_ex_decoracion": 68, "key_bt_cancelar_cambio": 68,
            "key_bt_cambio": 83, "key_obj_tirar": 83,
            "key_menu_pokemon": 32, "key_obj_usar": 32,
            "key_obj_pag_arriba": 33, "key_obj_pag_abajo": 34,
            "key_ex_arriba": 38, "key_ex_abajo": 40,
            "key_ex_mo1_corte": 49, "key_ex_mo2_vuelo": 50, "key_ex_mo3_surf": 51,
            "key_global_captura_pantalla": 120, "key_global_fullscreen": 115,
            "key_global_salir": 27, "key_ini_opciones": 122, "key_p2_Ataque1": 81, "key_obj_home": 36
        ]
        let plan = GameControlAnalyzer.gameMakerPlan(keyScores: [90: 33, 88: 37, 113: 13], escapeClosesGame: false,
                                                     f4TogglesFullscreen: false, namedKeys: table)
        let layout = GM8MacControllerLayout(plan: plan)

        XCTAssertEqual(layout.key(for: .a), .z)
        XCTAssertEqual(layout.key(for: .b), .x)
        XCTAssertEqual(layout.key(for: .menu), .enter)
        XCTAssertEqual(layout.key(for: .options), .space)
        XCTAssertEqual([layout.key(for: .x), layout.key(for: .y), layout.key(for: .leftShoulder)], [.v, .c, .b],
                       "the keys used while playing, in the plan's order")
        let rb = layout.key(for: .rightShoulder)
        XCTAssertEqual(rb?.category, .letters, "list jumps (Pág. ↑/↓) are not worth a shoulder button")
    }

    func testControllerUsesTheIOSDefaultsWithoutAPlan() {
        let layout = GM8MacControllerLayout(plan: nil)
        let controls: [GM8MacControllerLayout.Control] = [.a, .b, .x, .y, .leftShoulder, .rightShoulder, .menu, .options]
        XCTAssertEqual(controls.map { layout.key(for: $0) }, [.z, .x, .c, .v, .a, .s, .enter, .space])
    }

    func testPictureScaleFollowsThePresentationSetting() {
        // 512x384 on a 1000x800 pt area of a 2x screen: 3.9 device pixels per game pixel.
        let game = CGSize(width: 512, height: 384), area = CGSize(width: 1000, height: 800)
        XCTAssertEqual(GM8MetalView.pictureRect(forFrame: game, in: area, contentScale: 2, integerScaling: false),
                       CGRect(x: 0, y: 25, width: 1000, height: 750))
        XCTAssertEqual(GM8MetalView.pictureRect(forFrame: game, in: area, contentScale: 2, integerScaling: true),
                       CGRect(x: 116, y: 112, width: 768, height: 576), "three whole pixels each")
        // 3.06 is close enough to 3 to prefer the exact scale without being asked.
        XCTAssertEqual(GM8MetalView.pictureRect(forFrame: CGSize(width: 640, height: 480),
                                                in: CGSize(width: 980, height: 735), contentScale: 2,
                                                integerScaling: false).size,
                       CGSize(width: 960, height: 720))
    }

    func testTheLayoutIsAProfileThatPressesGameMakerVirtualKeys() {
        let bindings = GM8MacControlBindings(profile: GM8MacControllerLayout(plan: nil).profile, deviceGUID: nil)
        XCTAssertEqual(bindings.pressedKeys([
            .button(index: 0): 1, .button(index: 6): 1, Self.stick(1, .negative): 0.9, .hat(index: 0, direction: .negative): 1
        ]), [90, 13, 38, 37])
        XCTAssertEqual(bindings.pressedKeys([Self.stick(0, .positive): 0.4]), [], "a stick at rest")
        XCTAssertEqual(bindings.pressedKeys([:]), [])
        XCTAssertTrue(bindings.isFastForwardPressed([Self.stick(5, .positive): 1]))
        XCTAssertFalse(bindings.isFastForwardPressed([Self.stick(4, .positive): 1]))
        XCTAssertEqual(GM8MacControllerLayout.virtualKey(for: .leftShift), 16)
        XCTAssertEqual(GM8MacControllerLayout.virtualKey(for: .f5), 116)
        XCTAssertEqual(GM8MacControllerLayout.virtualKey(for: .digit1), 49)
        XCTAssertEqual(GM8MacControllerLayout.virtualKey(for: .numpadEnter), 13)
    }

    func testWhatThePlayerChangesIsWhatTheGameReads() {
        var profile = GM8MacControllerLayout(plan: nil).profile
        profile.assign(.button(index: 7), to: .key(.f5), deviceGUID: nil, replacingConflicts: true)
        profile.assign(.button(index: 0), to: .key(.escape), deviceGUID: nil, replacingConflicts: true)
        let saved = GM8MacControllerLayout.profile(stored: profile, plan: nil)
        let bindings = GM8MacControlBindings(profile: saved, deviceGUID: nil)
        XCTAssertEqual(bindings.pressedKeys([.button(index: 7): 1]), [116])
        XCTAssertEqual(bindings.pressedKeys([.button(index: 0): 1]), [27], "A no longer presses Z")

        // A stick turned round in one controller only.
        var inverted = saved
        inverted.deviceOverrides = [ControllerDeviceOverride(
            deviceGUID: "pad", modelName: "Mando", family: .generic, bindings: [],
            keyBindings: [ControllerKeyBinding(key: .up, sources: [
                .axis(index: 1, direction: .negative, deadZone: 0.2, threshold: 0.7, inverted: true)
            ])], hostBindings: []
        )]
        let own = GM8MacControlBindings(profile: inverted, deviceGUID: "pad")
        XCTAssertEqual(own.pressedKeys([Self.stick(1, .positive): 0.8]), [38])
        XCTAssertEqual(own.pressedKeys([Self.stick(1, .positive): 0.6]), [], "under the threshold")
        XCTAssertEqual(own.pressedKeys([.button(index: 0): 1]), [])
    }

    func testAProfileFromEarlierVersionsKeepsOnlyTheKeysThePlayerSet() {
        // It listed RPG Maker's buttons, which GameMaker games never read.
        var stored = ControllerProfile.default(for: .gameMaker8)
        stored.assign(.button(index: 2), to: .key(.f1), deviceGUID: nil, replacingConflicts: true)
        let profile = GM8MacControllerLayout.profile(stored: stored, plan: nil)
        let bindings = GM8MacControlBindings(profile: profile, deviceGUID: nil)
        XCTAssertEqual(bindings.pressedKeys([.button(index: 2): 1]), [112])
        XCTAssertEqual(bindings.pressedKeys([.button(index: 0): 1]), [90])
        XCTAssertTrue(profile.baseBindings.allSatisfy(\.sources.isEmpty))
        XCTAssertFalse(profile.baseBindings.isEmpty, "an empty list is a game with no profile yet")
        XCTAssertEqual(GM8MacControllerLayout.profile(stored: profile, plan: nil), profile, "read once")
    }

    @MainActor
    func testTheControllerPlaysPausesAndTogglesKeys() async {
        let toggles = GM8MacKeyToggles(), input = GM8MacControllerInput(toggles: toggles)
        var pressed: Set<Int32> = [], pauses = 0, menu: [MacMenuInput] = []
        let press: (Int32, Bool) -> Void = { key, down in if down { pressed.insert(key) } else { pressed.remove(key) } }
        toggles.press = press
        input.press = press
        input.onPauseChord = { pauses += 1 }
        input.onMenuInput = { menu.append($0) }
        input.pauseChordDuration = .milliseconds(30)
        input.use(GM8MacControllerLayout(plan: nil).profile)

        input.read([.button(index: 0): 1])
        XCTAssertEqual(pressed, [90])
        input.read([:])
        XCTAssertEqual(pressed, [])

        // Start + Select: neither reaches the game, and it takes a while.
        input.read([.button(index: 6): 1, .button(index: 4): 1])
        XCTAssertEqual(pressed, [])
        XCTAssertEqual(pauses, 0)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(pauses, 1)
        input.isMenuMode = true
        input.read([:])
        input.read([.button(index: 0): 1])
        XCTAssertEqual(menu, [.select])
        XCTAssertEqual(pressed, [])
        // The button that chose "Seguir jugando" is not the game's until pressed again.
        input.isMenuMode = false
        input.read([.button(index: 0): 1, .button(index: 1): 1])
        XCTAssertEqual(pressed, [88])
        input.read([:])

        // "Alternar", from the controller and the keyboard.
        toggles.use([88])
        input.read([.button(index: 1): 1])
        input.read([:])
        XCTAssertEqual(pressed, [88], "one press holds it")
        XCTAssertTrue(toggles.takes(88, down: true))
        XCTAssertTrue(toggles.takes(88, down: false))
        XCTAssertEqual(pressed, [], "the next lets it go")
        XCTAssertFalse(toggles.takes(90, down: true))
        input.read([.button(index: 1): 1])
        input.isInFront = false
        XCTAssertEqual(pressed, [], "nothing stays pressed away from the game")
    }

    @MainActor
    func testTheKeyboardOffersEveryKeyToFGplayBeforeTheGame() throws {
        let view = GM8MetalView(frame: .zero, session: nil)
        view.keyRemap = [87: 38] // W moves up
        var seen: [Int32] = []
        view.keyHandler = { key, down in
            seen.append(down ? key : -key)
            return true
        }
        func event(_ type: NSEvent.EventType, _ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
        }
        view.keyDown(with: try event(.keyDown, "x", 7))
        view.keyUp(with: try event(.keyUp, "x", 7))
        view.keyDown(with: try event(.keyDown, "w", 13))
        view.keyUp(with: try event(.keyUp, "w", 13))
        XCTAssertEqual(seen, [88, -88, 38, -38])

        // Shift stays held while Control comes and goes.
        seen = []
        for modifiers in [NSEvent.ModifierFlags.shift, [.shift, .control], .shift, []] {
            view.flagsChanged(with: try event(.keyDown, "", 56, modifiers))
        }
        XCTAssertEqual(seen, [16, 17, -17, -16])
    }

    private static func stick(_ axis: Int, _ direction: ControllerAxisDirection) -> ControllerInputSource {
        .axis(index: axis, direction: direction, deadZone: 0.2, threshold: 0.5, inverted: false)
    }

    // MARK: The window

    func testTheWindowOpensAsBigAsAnRPGMakerGame() {
        let picture = CGSize(width: 640, height: 480), screen = CGSize(width: 1_728, height: 1_080)
        func size(_ scale: GamePresentationScale, _ aspect: GamePresentationAspect = .original) -> CGSize {
            GM8MacWindowLayout.contentSize(
                picture: picture, presentation: GamePresentationPreferences(aspect: aspect, scale: scale), screen: screen
            )
        }
        XCTAssertEqual(size(.automatic), CGSize(width: 1_280, height: 960))
        XCTAssertEqual(size(.one), picture)
        XCTAssertEqual(size(.four), CGSize(width: 1_280, height: 960), "never bigger than the screen")
        XCTAssertEqual(size(.one, .sixteenNine), CGSize(width: 853, height: 480))
        XCTAssertEqual(GM8MacWindowLayout.contentSize(
            picture: CGSize(width: 160, height: 144), presentation: GamePresentationPreferences(scale: .one), screen: screen
        ), GM8MacWindowLayout.minimumContentSize, "the menu has to fit")
    }

    func testTheWindowComesBackWhereItWas() throws {
        let main = CGRect(x: 0, y: 0, width: 1_728, height: 1_080), other = CGRect(x: 1_728, y: 0, width: 1_920, height: 1_080)
        let size = CGSize(width: 640, height: 508)
        let presentation = GamePresentationPreferences(scale: .one)
        func frame(_ place: GM8MacWindowPlace?, _ screens: [CGRect]) -> CGRect {
            GM8MacWindowLayout.frame(size: size, place: place, presentation: presentation, screens: screens)
        }
        XCTAssertEqual(frame(nil, [main, other]), CGRect(x: 544, y: 286, width: 640, height: 508))
        let left = CGRect(x: 1_900, y: 100, width: 900, height: 700)
        let place = GM8MacWindowPlace(frame: left, scale: .one, aspect: .original)
        XCTAssertEqual(frame(place, [main, other]), left)
        XCTAssertEqual(frame(place, [main]).midX, main.midX, "its screen is gone")
        XCTAssertEqual(frame(place, [main]).size, left.size)
        // Another size chosen in the settings counts, around the same place.
        let resized = frame(GM8MacWindowPlace(frame: left, scale: .two, aspect: .original), [main, other])
        XCTAssertEqual(resized.size, size)
        XCTAssertEqual(resized.midX, left.midX)
        XCTAssertEqual(resized.maxY, left.maxY)
        XCTAssertEqual(
            GM8MacWindowLayout.resized(CGRect(x: 1_400, y: 20, width: 320, height: 208), to: CGSize(width: 1_280, height: 748), in: main),
            CGRect(x: 448, y: 0, width: 1_280, height: 748), "a bigger one stays on the screen"
        )

        let suite = "FGplay-GM8-\(UUID())", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gameID = UUID()
        place.save(for: gameID, to: defaults)
        XCTAssertEqual(GM8MacWindowPlace.load(for: gameID, from: defaults), place)
        XCTAssertNil(GM8MacWindowPlace.load(for: UUID(), from: defaults))
        GM8MacWindowPlace.forget(gameID, in: defaults)
        XCTAssertNil(GM8MacWindowPlace.load(for: gameID, from: defaults))
    }

    func testTheGamesWindowHasTheKeysOfRPGMakerGames() {
        func shortcut(_ code: UInt16, _ characters: String? = nil, _ modifiers: NSEvent.ModifierFlags = []) -> GM8MacHostShortcut? {
            GM8MacHostShortcut(keyCode: code, characters: characters, modifiers: modifiers)
        }
        XCTAssertEqual(shortcut(122, nil, .function), .pause, "F1")
        XCTAssertEqual(shortcut(35, "p", .command), .pause)
        XCTAssertEqual(shortcut(35, "P", [.command, .capsLock]), .pause)
        XCTAssertEqual(shortcut(124, nil, [.command, .numericPad, .function]), .fastForward)
        XCTAssertEqual(shortcut(1, "s", .command), .photo)
        XCTAssertEqual(shortcut(36, "\r", .option), .fullScreen)
        XCTAssertNil(shortcut(35, "p"), "the game's own P")
        XCTAssertNil(shortcut(36, "\r"))
        XCTAssertNil(shortcut(120, nil, .function), "F2 belongs to the game")
        XCTAssertNil(shortcut(13, "w", .command), "the menu bar closes the window")
    }

    func testTheCounterSaysTheSameAsInRPGMakerGames() {
        let reading = GM8MacCounterReading(
            framesPerSecond: 59.6, targetFramesPerSecond: 60, processorShare: 24.4,
            memory: 210 * 1_048_576, peakMemory: 250 * 1_048_576, playedSeconds: 3_725
        )
        let picture = CGSize(width: 640, height: 480)
        XCTAssertEqual(reading.text(mode: .compact, picture: picture, controllerName: nil),
                       "FPS 60/60   16.78 ms   CPU 24%   RAM 210 MB")
        let lines = reading.text(mode: .detailed, picture: picture, controllerName: nil).components(separatedBy: "\n")
        XCTAssertEqual(lines.dropFirst(), [
            "Pico RAM 250 MB   Duración 01:02:05", "Resolución 640x480   Presentación Metal", "GameMaker 8   Mando teclado"
        ])
    }

    func testFastForwardRunsOnlyWhileTheGameRunsInFront() {
        func multiplier(on: Bool = true, held: Bool = false, paused: Bool = false, front: Bool = true,
                        rendering: Bool = true, speed: Int = 3000) -> Double {
            GM8MacFastForward.multiplier(isOn: on, isHeld: held, isPaused: paused, isInFront: front,
                                         isRendering: rendering, speed: speed)
        }
        XCTAssertEqual(multiplier(), 3)
        XCTAssertEqual(multiplier(on: false, held: true, speed: 4000), 4, "R2 held in hold mode")
        XCTAssertEqual(multiplier(on: false), 1)
        XCTAssertEqual(multiplier(paused: true), 1)
        XCTAssertEqual(multiplier(front: false), 1, "another app in front")
        XCTAssertEqual(multiplier(rendering: false), 1)
        XCTAssertEqual(multiplier(speed: 1250), 2, "an unknown speed falls back to ×2")
    }

    func testScreenshotEnlargesEveryPixelWithoutFiltering() throws {
        // 2×1 BGRA: pure red, then pure blue.
        let frame = GM8MacScreenshot.Frame(width: 2, height: 1, pixels: Data([0, 0, 255, 255, 255, 0, 0, 255]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-GM8-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }

        let saved = try GM8MacScreenshot.writePNG(frame, scale: 3, to: url)

        XCTAssertEqual([saved.width, saved.height], [6, 3])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var rgba = [UInt8](repeating: 0, count: 6 * 3 * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: 6, height: 3, bitsPerComponent: 8, bytesPerRow: 24,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 6, height: 3))
        XCTAssertEqual(Array(rgba[(4 * 2)..<(4 * 2 + 3)]), [255, 0, 0], "the third column is still red")
        XCTAssertEqual(Array(rgba[(4 * 3)..<(4 * 3 + 3)]), [0, 0, 255], "the fourth is blue")
        XCTAssertEqual(GM8MacScreenshot.fileSafe("Pokémon Z: Edición/2"), "Pokémon Z- Edición-2")
    }

    @MainActor
    func testQuittingWaitsForGameThreadsButNotForever() async {
        GM8MacRunningGames.began()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            GM8MacRunningGames.ended()
        }
        await GM8MacRunningGames.waitUntilStopped(timeout: .seconds(5))
        XCTAssertEqual(GM8MacRunningGames.count, 0)

        GM8MacRunningGames.began()
        let start = ContinuousClock.now
        await GM8MacRunningGames.waitUntilStopped(timeout: .milliseconds(100))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2), "a stuck game never holds the quit")
        GM8MacRunningGames.ended()
    }

    @MainActor
    func testQuittingStopsTheGameEvenWithItsPanelGone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-GM8-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LibraryViewModel(coordinator: try GameLibraryCoordinator(appPaths: AppPaths(applicationSupportRoot: root)))
        let player = GM8MacPlayerModel()
        library.gameMakerPlayer = player
        XCTAssertNil(library.activeLaunch)
        await library.stopActiveRuntime(reason: .applicationTermination)
        XCTAssertTrue(player.isStopping)
    }

    func testSoundFontComesFromAnEmbeddedHelper() throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-GM8-\(UUID()).app")
        defer { try? FileManager.default.removeItem(at: bundle) }
        XCTAssertNil(GM8MacPlayerModel.bundledSoundFont(in: bundle))

        let game = bundle.appendingPathComponent("Contents/Resources/MKXP/ruby19/mkxp-z.app/Contents/Game")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data("sf2".utf8).write(to: game.appendingPathComponent("soundfont.sf2"))
        XCTAssertEqual(GM8MacPlayerModel.bundledSoundFont(in: bundle)?.lastPathComponent, "soundfont.sf2")
    }
}
