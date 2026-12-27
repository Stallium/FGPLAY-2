import Foundation
import PlayerCore
import SwiftUI
import XCTest
#if os(macOS)
@testable import FGplay
#endif

/// What the library sounds like in each place, when it has to be quiet and
/// that its loops go round without a gap.
@MainActor
final class ValleySoundTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "ValleySoundTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        FGLibraryAudioSession.shared.isGameInFront = false
    }

    private func scene(_ place: AppScenery, at hour: AppLandscape = .day, isPlaying: Bool = false) -> FGSoundScene {
        FGSoundScene(place: place, hour: hour, isPlaying: isPlaying)
    }

    // MARK: The files

    func testEveryPlaceHasMusicAndEverySoundIsInTheApp() throws {
        try needsSounds()
        for place in AppScenery.places {
            for hour in [AppLandscape.day, .dusk, .night] {
                let mix = FGSoundMix.library(scene(place, at: hour), FGSoundPreferences())
                let music = try XCTUnwrap(mix.music, place.rawValue)
                XCTAssertNotNil(FGSoundFiles.url(music), music)
                if let ambience = mix.ambience { XCTAssertNotNil(FGSoundFiles.url(ambience), ambience) }
            }
        }
        for effect in FGSoundEffect.allCases { XCTAssertNotNil(FGSoundFiles.url(effect.fileName), effect.rawValue) }
    }

    /// The public source comes without them (LICENSING.md).
    private func needsSounds() throws {
        try XCTSkipIf(FGSoundFiles.url("effect-move") == nil, "This copy of the source has no sounds")
    }

    /// By name, for the places and celebrations that are still on their way.
    func testEachPlaceHasMusicAndAirOfItsOwn() throws {
        try needsSounds()
        for place in ["valley", "bedroom", "arcade", "beach", "cabin", "camp", "rooftop", "spaceship", "seabed", "garden", "castle",
                      "christmas", "newYear", "valentine", "halloween"] {
            XCTAssertEqual(FGSoundFiles.music(for: place), "music-\(place)")
            for hour in [AppLandscape.day, .dusk, .night] { XCTAssertNotNil(FGSoundFiles.ambience(for: place, at: hour), place) }
        }
    }

    func testTheSoundsWeighLittle() throws {
        try needsSounds()
        let folder = try XCTUnwrap(FGSoundFiles.url("effect-move")).deletingLastPathComponent()
        let sizes = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .filter { ["music-", "ambience-", "effect-"].contains(where: $0.lastPathComponent.hasPrefix) }
            .map { try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
        XCTAssertGreaterThan(sizes.count, FGSoundEffect.allCases.count)
        XCTAssertLessThan(sizes.reduce(0, +), 25_000_000)
    }

    /// Places come from other hands and some have no piece yet, or never will.
    func testAPlaceWithoutMusicPlaysTheMostSimilar() {
        let some = { (name: String) in ["music-valley", "music-beach", "music-cabin"].contains(name) }
        XCTAssertEqual(FGSoundFiles.music(for: "beach", exists: some), "music-beach")
        XCTAssertEqual(FGSoundFiles.music(for: "bedroom", exists: some), "music-cabin")
        XCTAssertEqual(FGSoundFiles.music(for: "seabed", exists: some), "music-beach")
        XCTAssertEqual(FGSoundFiles.music(for: "a place nobody has drawn", exists: some), "music-valley")
        XCTAssertEqual(FGSoundFiles.music(for: "bedroom") { $0 == "music-beach" }, "music-beach")
        XCTAssertNil(FGSoundFiles.music(for: "valley") { _ in false })
        XCTAssertNil(FGSoundFiles.ambience(for: "a place nobody has drawn", at: .day))
    }

    func testTheValleyChangesItsAirWithTheHour() throws {
        try needsSounds()
        let names = { (hour: AppLandscape) in FGSoundMix.library(self.scene(.valley, at: hour), FGSoundPreferences()).ambience }
        XCTAssertEqual(names(.day), "ambience-valley-day")
        XCTAssertEqual(names(.dusk), "ambience-valley-night")
        XCTAssertEqual(names(.night), "ambience-valley-night")
    }

    // MARK: The choices

    func testTheChoicesAreKept() throws {
        let sound = FGValleySound(defaults: defaults, isEnabled: false)
        XCTAssertEqual(sound.preferences, FGSoundPreferences())
        sound.preferences.musicVolume = 0.25
        sound.preferences.playsAmbience = false
        sound.preferences.fixedMusic = "beach"
        sound.toggleMute()
        let again = FGValleySound(defaults: defaults, isEnabled: false).preferences
        XCTAssertEqual(again.musicVolume, 0.25)
        XCTAssertFalse(again.playsAmbience)
        XCTAssertTrue(again.playsEffects)
        XCTAssertEqual(again.fixedMusic, "beach")
        XCTAssertTrue(again.isMuted)
        // Saved by a version that knew less, or with a volume out of range.
        let old = try JSONDecoder().decode(FGSoundPreferences.self, from: Data(#"{"isMuted":true,"effectsVolume":7}"#.utf8))
        XCTAssertTrue(old.isMuted)
        XCTAssertTrue(old.playsMusic)
        XCTAssertEqual(old.effectsVolume, 1)
    }

    func testEachSwitchSilencesItsOwn() throws {
        try needsSounds()
        var choice = FGSoundPreferences()
        choice.playsMusic = false
        var mix = FGSoundMix.library(scene(.beach), choice)
        XCTAssertNil(mix.music)
        XCTAssertNotNil(mix.ambience)
        choice.playsMusic = true
        choice.playsAmbience = false
        choice.fixedMusic = "cabin"
        mix = FGSoundMix.library(scene(.beach), choice)
        XCTAssertEqual(mix.music, FGSoundFiles.music(for: "cabin"))
        XCTAssertNil(mix.ambience)
        choice.playsEffects = false
        XCTAssertEqual(FGSoundMix.level(of: .move, scene(.beach), choice), 0)
        choice.playsEffects = true
        XCTAssertGreaterThan(FGSoundMix.level(of: .move, scene(.beach), choice), 0)
        choice.isMuted = true
        XCTAssertTrue(FGSoundMix.library(scene(.beach), choice).isSilent)
        XCTAssertEqual(FGSoundMix.level(of: .cartridge, scene(.beach), choice), 0)
        // A photo behind the library has no waves.
        var photo = scene(.beach)
        photo.showsPlace = false
        XCTAssertNil(FGSoundMix.library(photo, FGSoundPreferences()).ambience)
    }

    /// The title and four buttons, on the narrowest phones too.
    func testTheHeaderWithTheSpeakerFitsEveryScreen() throws {
        try XCTSkipUnless(FGFont.isReady)
        for (width, height) in [(320.0, 568.0), (375, 667), (390, 844), (402, 874), (440, 956), (667, 375), (844, 390), (820, 1_180)] {
            for isLargeText in [false, true] {
                let layout = FGLibraryLayout(size: CGSize(width: width, height: height), insets: EdgeInsets(), isLargeText: isLargeText)
                let fit = layout.header, icon: CGFloat = isLargeText ? 56 : 0
                let title = fit.title == 0 ? 0 : CGFloat(FGLetterMask("FGplay").width * fit.title + 2) * fgPixel
                let room = layout.isWide && layout.isShort ? layout.stallWidth : layout.contentWidth
                XCTAssertLessThanOrEqual(title + 4 * (max(fit.button, icon) + fit.gap), room, "\(width) \(isLargeText)")
                XCTAssertGreaterThanOrEqual(fit.button, 44)
                XCTAssertTrue(fit.title > 0 || isLargeText)
            }
        }
    }

    // MARK: Silence

    func testOpeningAGameLeavesOnlyTheCartridgeAndTheTelevision() {
        let choice = FGSoundPreferences(), playing = scene(.valley, isPlaying: true)
        XCTAssertTrue(FGSoundMix.library(playing, choice).isSilent)
        for effect in FGSoundEffect.allCases {
            XCTAssertEqual(FGSoundMix.level(of: effect, playing, choice) > 0, effect == .cartridge || effect == .snow, effect.rawValue)
        }
    }

    /// The scene skips while a game starts, and the cartridge clicks all the same.
    func testTheCartridgeAndTheTelevisionSoundOnce() {
        func heard(_ frames: [Double]) -> [FGSoundEffect] {
            zip([-1] + frames, frames).flatMap { FGValleySound.launchCues(from: $0, to: $1).map(\.effect) }
        }
        XCTAssertEqual(heard(stride(from: 0, through: FGLaunchStill.end, by: 0.033).map { $0 }), [.cartridge, .snow])
        XCTAssertEqual(heard([0, 0.03, 1.3, 1.33, 1.7]), [.cartridge, .snow])
        XCTAssertEqual(heard([0, 0.03, 1.8]), [.cartridge], "the picture is already on")
        XCTAssertEqual(heard([0, 0.3, 0.5]), [])
        let late = FGValleySound.launchCues(from: 0.03, to: 1.3).first
        XCTAssertEqual(try XCTUnwrap(late?.start), FGSoundEffect.cartridgeLead, accuracy: 0.001, "straight to the click")
    }

    func testTheLibraryWaitsForCallsHeadphonesAndOtherMusic() throws {
        try needsSounds()
        let choice = FGSoundPreferences(), here = scene(.valley)
        XCTAssertFalse(FGSoundMix.library(here, choice).isSilent)
        for now in [
            FGSoundMix.Circumstances(isAway: true), .init(isInterrupted: true), .init(hasLostOutput: true), .init(hasCompany: true),
        ] {
            XCTAssertTrue(FGSoundMix.library(here, choice, now).isSilent)
        }
        // A short sound mixes well with somebody's music, not with a call.
        XCTAssertGreaterThan(FGSoundMix.level(of: .accept, here, choice, .init(hasCompany: true)), 0)
        XCTAssertEqual(FGSoundMix.level(of: .accept, here, choice, .init(isInterrupted: true)), 0)
        XCTAssertEqual(FGSoundMix.level(of: .accept, here, choice, .init(isAway: true)), 0)
        #if os(macOS)
        // The game's own window is already in front when the cartridge clicks.
        XCTAssertGreaterThan(FGSoundMix.level(of: .cartridge, scene(.valley, isPlaying: true), choice, .init(isAway: true)), 0)
        #endif
    }

    func testVoiceOverSpeaksOverTheMusic() {
        let choice = FGSoundPreferences()
        var here = scene(.valley)
        let usual = FGSoundMix.library(here, choice).musicLevel
        here.isVoiceOverOn = true
        XCTAssertLessThan(FGSoundMix.library(here, choice).musicLevel, usual / 2)
        XCTAssertEqual(FGSoundMix.level(of: .move, here, choice), 0)
        XCTAssertGreaterThan(FGSoundMix.level(of: .notice, here, choice), 0)
    }

    func testAGameFindsTheOutputFreeAndTheMusicComesBack() throws {
        try needsSounds()
        let mixer = FGSoundMixer(isOffline: true)
        let choice = FGSoundPreferences()
        XCTAssertTrue(mixer.isResting)
        mixer.apply(FGSoundMix.library(scene(.valley), choice))
        XCTAssertGreaterThan(loudness(mixer.render(seconds: 3)), -60)
        XCTAssertFalse(mixer.isResting)

        mixer.apply(FGSoundMix.library(scene(.valley, isPlaying: true), choice))
        _ = mixer.render(seconds: 0.6)
        XCTAssertTrue(mixer.isResting)
        XCTAssertEqual(loudness(mixer.render(seconds: 0.5)), -120)

        mixer.apply(FGSoundMix.library(scene(.valley), choice))
        XCTAssertGreaterThan(loudness(mixer.render(seconds: 3)), -60)
    }

    /// Nobody has to mute and unmute to hear it again.
    func testTheMusicComesBackByItselfWhenSomebodyElseStops() throws {
        try needsSounds()
        var isSomebodyPlaying = false
        let sound = FGValleySound(defaults: defaults, mixer: FGSoundMixer(isOffline: true), isAnotherAppPlaying: { isSomebodyPlaying })
        sound.show(scene(.valley))
        // On the Mac the tests run behind the other windows.
        sound.comeBack()
        XCTAssertFalse(sound.mix.isSilent)

        sound.show(scene(.valley, isPlaying: true))
        XCTAssertTrue(sound.mix.isSilent)
        isSomebodyPlaying = true
        sound.show(scene(.valley))
        XCTAssertTrue(sound.mix.isSilent, "somebody else's music goes first")
        for _ in 0..<5 { sound.look() }
        XCTAssertTrue(sound.mix.isSilent)

        isSomebodyPlaying = false
        for _ in 0..<FGValleySound.looksBeforeReturning { sound.look() }
        XCTAssertFalse(sound.mix.isSilent)

        // Asking for sound is asking for it now.
        isSomebodyPlaying = true
        sound.show(scene(.valley, isPlaying: true))
        sound.show(scene(.valley))
        XCTAssertTrue(sound.mix.isSilent)
        sound.toggleMute()
        sound.look()
        XCTAssertTrue(sound.mix.isSilent, "muted is muted")
        sound.toggleMute()
        XCTAssertFalse(sound.mix.isSilent)
    }

    // MARK: The loops

    /// Goes round the shortest loop and looks for silence or a click at the
    /// join, in what the app really plays.
    func testALoopGoesRoundWithoutAGap() throws {
        try needsSounds()
        let mixer = FGSoundMixer(isOffline: true)
        var mix = FGSoundMix()
        mix.ambience = "ambience-valley-night"
        mix.ambienceLevel = 1
        mix.fade = 0.1
        mixer.apply(mix)
        let samples = mixer.render(seconds: 60)[0]
        let step = 2205, settled = 22_050
        let levels = stride(from: settled, to: samples.count - step, by: step).map { loudness([Array(samples[$0..<$0 + step])]) }
        let usual = levels.sorted()[levels.count / 2]
        XCTAssertGreaterThan(try XCTUnwrap(levels.min()), usual - 12, "a hole in the sound")
        let jumps = zip(samples.dropFirst(settled), samples.dropFirst(settled + 1)).map { abs($0 - $1) }.sorted()
        XCTAssertLessThan(try XCTUnwrap(jumps.last), jumps[jumps.count * 999 / 1000] * 3, "a click")
    }

    func testChangingPlaceCrossesOverWithoutAHole() throws {
        try needsSounds()
        let mixer = FGSoundMixer(isOffline: true)
        let choice = FGSoundPreferences()
        mixer.apply(FGSoundMix.library(scene(.valley), choice))
        _ = mixer.render(seconds: 8)
        mixer.apply(FGSoundMix.library(scene(.beach), choice))
        let crossing = mixer.render(seconds: 3)[0]
        for start in stride(from: 0, to: crossing.count - 22_050, by: 22_050) {
            XCTAssertGreaterThan(loudness([Array(crossing[start..<start + 22_050])]), -65)
        }
    }

    private func loudness(_ channels: [[Float]]) -> Double {
        let samples = channels.joined()
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(samples.count, 1))
        return max(10 * log10(power + 1e-12), -120)
    }
}
