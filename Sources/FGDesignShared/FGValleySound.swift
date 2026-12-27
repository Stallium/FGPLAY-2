import Combine
import Foundation
import PlayerCore
import SwiftUI
#if canImport(UIKit)
import AVFAudio
import UIKit
#else
import AppKit
#endif

// What the library sounds like: the music and the air of each place, the
// cartridge, the television and the buttons. This file decides what should
// sound; `FGValleySoundPlayer` makes it sound.

/// The short sounds of the app.
enum FGSoundEffect: String, CaseIterable, Sendable {
    case cartridge, move, accept, back, window, favourite, arrival, notice
    /// The television looking for the game.
    case snow = "static"

    var fileName: String { "effect-\(rawValue)" }

    /// Part of the scene that opens a game; the others belong to the library.
    var isPartOfLaunch: Bool { self == .cartridge || self == .snow }
    /// Says something the player may not have seen. The rest only repeats
    /// what VoiceOver already says.
    var isNews: Bool { self == .arrival || self == .notice || self == .favourite }

    /// Seconds from the start of the sound until the cartridge clicks home.
    static let cartridgeLead = 0.22
}

/// What the player chose to hear.
struct FGSoundPreferences: Codable, Equatable, Sendable {
    static let storageKey = "fgplay.sound.v1"

    /// The speaker of the library: everything off at once.
    var isMuted = false
    var playsMusic = true
    var musicVolume = 0.6
    var playsAmbience = true
    var playsEffects = true
    var effectsVolume = 0.6
    /// The place whose music always plays; nil for the music of each place.
    var fixedMusic: String?

    init() {}

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        isMuted = try saved.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        playsMusic = try saved.decodeIfPresent(Bool.self, forKey: .playsMusic) ?? true
        musicVolume = min(max(try saved.decodeIfPresent(Double.self, forKey: .musicVolume) ?? 0.6, 0), 1)
        playsAmbience = try saved.decodeIfPresent(Bool.self, forKey: .playsAmbience) ?? true
        playsEffects = try saved.decodeIfPresent(Bool.self, forKey: .playsEffects) ?? true
        effectsVolume = min(max(try saved.decodeIfPresent(Double.self, forKey: .effectsVolume) ?? 0.6, 0), 1)
        fixedMusic = try saved.decodeIfPresent(String.self, forKey: .fixedMusic)
    }
}

/// The sound files of the app.
enum FGSoundFiles {
    private final class Token {}
    /// The app, or the tests that carry their own copy.
    static let bundle = Bundle(for: Token.self)

    static func url(_ name: String) -> URL? {
        bundle.url(forResource: name, withExtension: "m4a") ?? bundle.url(forResource: name, withExtension: "wav")
    }

    /// Whose music suits a place that has none of its own, closest first.
    /// Any place not in the list, or whose list has no music either, gets the
    /// valley's.
    private static let relatives: [String: [String]] = [
        "bedroom": ["cabin"], "arcade": ["rooftop", "spaceship"], "beach": ["seabed"], "cabin": ["camp", "bedroom"],
        "camp": ["cabin", "rooftop"], "rooftop": ["camp", "bedroom", "cabin"], "spaceship": ["arcade", "rooftop"],
        "seabed": ["beach"], "garden": ["valley"], "castle": ["halloween", "camp"], "christmas": ["cabin"],
        "newYear": ["christmas", "rooftop"], "valentine": ["bedroom"], "halloween": ["castle", "camp"],
    ]

    /// The piece for a place: its own, or the most similar one there is.
    static func music(for place: String, exists: (String) -> Bool = { url($0) != nil }) -> String? {
        ([place] + (relatives[place] ?? []) + ["valley", "beach", "cabin"]).map { "music-\($0)" }.first(where: exists)
    }

    /// The air of a place; nil when it has none, for waves in a bedroom would
    /// be worse than silence.
    static func ambience(for place: String, at hour: AppLandscape, exists: (String) -> Bool = { url($0) != nil }) -> String? {
        ["ambience-\(place)-\(hour == .day ? "day" : "night")", "ambience-\(place)"].first(where: exists)
    }
}

/// Where the player is, as far as the sound is concerned.
struct FGSoundScene: Equatable, Sendable {
    /// Never `surprise`.
    var place = AppScenery.valley
    /// Never `automatic`.
    var hour = AppLandscape.day
    /// The library may show a photo or a colour instead of the place.
    var showsPlace = true
    /// A game is open, on its way in or on its way out.
    var isPlaying = false
    var isVoiceOverOn = false
}

/// What sounds under the library, and how loud.
struct FGSoundMix: Equatable, Sendable {
    var music: String?
    var musicLevel: Float = 0
    var ambience: String?
    var ambienceLevel: Float = 0
    /// Seconds to get there.
    var fade = 2.0

    var isSilent: Bool { music == nil && ambience == nil }

    /// The reasons to stay quiet that are not the player's choice.
    struct Circumstances: Equatable, Sendable {
        /// The app is behind another one, or in the background.
        var isAway = false
        /// A call or an alarm has the sound.
        var isInterrupted = false
        /// The headphones went away: nobody asked for a loudspeaker.
        var hasLostOutput = false
        /// The player is already listening to something else.
        var hasCompany = false
    }

    static func library(
        _ scene: FGSoundScene, _ preferences: FGSoundPreferences, _ now: Circumstances = Circumstances(),
        exists: (String) -> Bool = { FGSoundFiles.url($0) != nil }
    ) -> FGSoundMix {
        var mix = FGSoundMix()
        if now.isAway || now.isInterrupted || now.hasLostOutput { mix.fade = 0.15; return mix }
        if scene.isPlaying { mix.fade = 0.35; return mix }
        if preferences.isMuted || now.hasCompany { mix.fade = 0.3; return mix }
        // VoiceOver is the one talking.
        let whisper: Float = scene.isVoiceOverOn ? 0.35 : 1
        if preferences.playsMusic, preferences.musicVolume > 0 {
            mix.music = FGSoundFiles.music(for: preferences.fixedMusic ?? scene.place.rawValue, exists: exists)
            mix.musicLevel = gain(preferences.musicVolume) * whisper
        }
        if preferences.playsAmbience, scene.showsPlace {
            mix.ambience = FGSoundFiles.ambience(for: scene.place.rawValue, at: scene.hour, exists: exists)
            mix.ambienceLevel = 0.5 * whisper
        }
        return mix
    }

    /// How loud a short sound is now; 0 when it should not be heard.
    static func level(
        of effect: FGSoundEffect, _ scene: FGSoundScene, _ preferences: FGSoundPreferences, _ now: Circumstances = Circumstances()
    ) -> Float {
        #if os(macOS)
        // A game gets in front of the app before the cartridge clicks.
        let isAway = now.isAway && !(scene.isPlaying && effect.isPartOfLaunch)
        #else
        let isAway = now.isAway
        #endif
        guard !preferences.isMuted, preferences.playsEffects, !isAway, !now.isInterrupted else { return 0 }
        // Buttons over a game stay quiet: the sound is the game's.
        guard !scene.isPlaying || effect.isPartOfLaunch else { return 0 }
        guard !scene.isVoiceOverOn || effect.isNews else { return 0 }
        return gain(preferences.effectsVolume) * (scene.isVoiceOverOn ? 0.5 : 1)
    }

    /// The ear hears the middle of a slider as half as loud this way.
    static func gain(_ volume: Double) -> Float { Float(pow(min(max(volume, 0), 1), 1.5)) }
}

/// The sound of the library. There is one, because there is one loudspeaker.
@MainActor
final class FGValleySound: ObservableObject {
    static let shared = FGValleySound(isEnabled: !isAutomated)

    @Published var preferences: FGSoundPreferences {
        didSet {
            guard preferences != oldValue else { return }
            save()
            // Asking for sound is asking for it now, whatever else is on.
            if oldValue.isMuted != preferences.isMuted || oldValue.playsMusic != preferences.playsMusic || oldValue.fixedMusic != preferences.fixedMusic {
                now = FGSoundMix.Circumstances(isAway: now.isAway)
                mixer.check()
            }
            settle()
        }
    }

    private(set) var scene = FGSoundScene()
    private(set) var mix = FGSoundMix()
    private var now = FGSoundMix.Circumstances()
    private var hasBegun = false

    private let defaults: UserDefaults
    private let mixer: FGSoundMixer
    private let effects: FGEffectPlayer
    private let isEnabled: Bool
    private let isAnotherAppPlaying: () -> Bool

    /// Tests and automated runs share the loudspeaker of whoever launches them.
    private static var isAutomated: Bool {
        #if DEBUG
        if FGSoundProbe.isOn { return false }
        #endif
        return ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("RPGMR_") || $0 == "XCTestConfigurationFilePath" }
    }

    init(
        defaults: UserDefaults = .standard, mixer: FGSoundMixer = FGSoundMixer(), effects: FGEffectPlayer = FGEffectPlayer(),
        isEnabled: Bool = true, isAnotherAppPlaying: @escaping () -> Bool = { FGLibraryAudioSession.isAnotherAppPlaying }
    ) {
        self.isAnotherAppPlaying = isAnotherAppPlaying
        self.defaults = defaults
        self.mixer = mixer
        self.effects = effects
        self.isEnabled = isEnabled
        preferences = defaults.data(forKey: FGSoundPreferences.storageKey)
            .flatMap { try? JSONDecoder().decode(FGSoundPreferences.self, from: $0) } ?? FGSoundPreferences()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: FGSoundPreferences.storageKey)
    }

    // MARK: What happens

    /// The library is in this place, or a game is in front of it.
    func show(_ scene: FGSoundScene) {
        begin()
        let wasPlaying = self.scene.isPlaying
        guard scene != self.scene || mix.isSilent else { return }
        self.scene = scene
        if scene.isPlaying != wasPlaying {
            // From here on the sound output is the game's, or ours again.
            FGLibraryAudioSession.shared.isGameInFront = scene.isPlaying
            if !scene.isPlaying {
                now.isInterrupted = false
                now.hasLostOutput = false
                listenAround()
            } else {
                effects.rest(after: 4)
            }
        }
        settle()
    }

    func play(_ effect: FGSoundEffect, from start: Double = 0) {
        let level = FGSoundMix.level(of: effect, scene, preferences, now)
        guard isEnabled, level > 0 else { return }
        effects.play(effect, level: level, from: start)
    }

    /// The scene of the cartridge is at this second: plays what falls due.
    /// While a game starts the scene may skip a good second, and the cartridge
    /// still has to click.
    func follow(launch time: Double) {
        if time < launchTime { launchTime = -1 }
        defer { launchTime = time }
        for (effect, start) in Self.launchCues(from: launchTime, to: time) { play(effect, from: start) }
    }
    private var launchTime = -1.0

    /// What sounds between two moments of the scene, and from which second of
    /// the sound.
    static func launchCues(from last: Double, to time: Double) -> [(effect: FGSoundEffect, start: Double)] {
        var cues: [(FGSoundEffect, Double)] = []
        let slide = FGLaunchStill.click - FGSoundEffect.cartridgeLead
        if last < slide, time >= slide { cues.append((.cartridge, min(time - slide, FGSoundEffect.cartridgeLead))) }
        if last < FGLaunchStill.snow, time >= FGLaunchStill.snow, time < FGLaunchStill.picture { cues.append((.snow, 0)) }
        return cues
    }

    /// The speaker of the library.
    func toggleMute() { preferences.isMuted.toggle() }

    private func settle() {
        defer { keepListening() }
        let next = FGSoundMix.library(scene, preferences, now)
        guard next != mix else { return }
        mix = next
        if isEnabled { mixer.apply(next) }
    }

    // MARK: Staying awake

    /// Seconds between one look and the next.
    static let watch = 2.0
    /// How many looks in a row must find nobody else playing. Between two
    /// songs of a Mac there is a breath; iOS already waits it out.
    #if os(macOS)
    static let looksBeforeReturning = 2
    #else
    static let looksBeforeReturning = 1
    #endif

    private var watchTask: Task<Void, Never>?
    private var quietLooks = 0

    /// The library is in front and the player wants to hear it.
    private var isWanted: Bool {
        isEnabled && hasBegun && !now.isAway && !scene.isPlaying && !FGSoundMix.library(scene, preferences).isSilent
    }

    /// The sound output can be taken away without a word: a game that lets go
    /// of it late, a call that ends quietly, another app that stopped. While
    /// the library should sound it looks now and then whether it does.
    private func keepListening() {
        guard isWanted else {
            watchTask?.cancel()
            watchTask = nil
            return
        }
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.watch * 1e9))
                guard !Task.isCancelled else { return }
                self?.look()
            }
        }
    }

    func look() {
        guard isWanted else { return }
        if now.hasCompany {
            quietLooks = isAnotherAppPlaying() ? 0 : quietLooks + 1
            if quietLooks >= Self.looksBeforeReturning { now.hasCompany = false }
        }
        if now.isInterrupted, FGLibraryAudioSession.shared.isFreeAgain { now.isInterrupted = false }
        settle()
        mixer.check()
    }

    // MARK: The world outside

    /// Another app may be playing: the library waits for its turn.
    private func listenAround() {
        quietLooks = 0
        now.hasCompany = isEnabled && isAnotherAppPlaying()
    }

    #if os(macOS)
    private var outputWatch: FGOutputWatch?
    #endif

    private func begin() {
        guard !hasBegun, isEnabled else { return }
        hasBegun = true
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ action: @escaping @MainActor (FGValleySound, Notification) -> Void) {
            // Kept for as long as the app lives, like the sound itself.
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                nonisolated(unsafe) let note = note
                MainActor.assumeIsolated { if let self { action(self, note) } }
            }
        }
        #if canImport(UIKit)
        now.isAway = UIApplication.shared.applicationState == .background
        on(UIApplication.didEnterBackgroundNotification) { sound, _ in sound.leave() }
        on(UIApplication.didBecomeActiveNotification) { sound, _ in sound.comeBack() }
        on(AVAudioSession.interruptionNotification) { sound, note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            sound.now.isInterrupted = raw == AVAudioSession.InterruptionType.began.rawValue
            if !sound.now.isInterrupted { sound.listenAround() }
            sound.settle()
        }
        on(AVAudioSession.routeChangeNotification) { sound, note in
            switch (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) {
            case .oldDeviceUnavailable: sound.now.hasLostOutput = FGLibraryAudioSession.hasLostHeadphones(note)
            case .newDeviceAvailable: sound.now.hasLostOutput = false
            default: return
            }
            sound.settle()
        }
        on(AVAudioSession.silenceSecondaryAudioHintNotification) { sound, note in
            let raw = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
            sound.quietLooks = 0
            sound.now.hasCompany = raw == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue
            sound.settle()
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { sound, _ in sound.mixer.startOver() }
        #else
        now.isAway = !NSApplication.shared.isActive
        on(NSApplication.didResignActiveNotification) { sound, _ in sound.leave() }
        on(NSApplication.didBecomeActiveNotification) { sound, _ in sound.comeBack() }
        outputWatch = FGOutputWatch { [weak self] in
            self?.now.hasLostOutput = true
            self?.settle()
        }
        #endif
        listenAround()
    }

    private func leave() {
        now.isAway = true
        FGLibraryAudioSession.shared.forget()
        settle()
    }

    func comeBack() {
        now = FGSoundMix.Circumstances()
        FGLibraryAudioSession.shared.forget()
        listenAround()
        settle()
        mixer.check()
    }
}

// MARK: - From the views

private struct FGValleySoundscape: ViewModifier {
    let isPlaying: Bool
    @Environment(\.fgScenery) private var place
    @Environment(\.fgLandscape) private var hour
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn

    func body(content: Content) -> some View {
        let scene = FGSoundScene(
            place: place, hour: hour, showsPlace: backdrop == .pixelWorld, isPlaying: isPlaying, isVoiceOverOn: isVoiceOverOn
        )
        // Before the game's own views appear and take the sound output.
        let _ = isPlaying ? FGLibraryAudioSession.shared.isGameInFront = true : ()
        content.task(id: scene) { FGValleySound.shared.show(scene) }
    }
}

private struct FGPressSound: ViewModifier {
    let isPressed: Bool
    let effect: FGSoundEffect

    func body(content: Content) -> some View {
        content.task(id: isPressed) { if isPressed { FGValleySound.shared.play(effect) } }
    }
}

/// A sound when something opens and another when it closes.
private struct FGPassageSound: ViewModifier {
    let isOpen: Bool
    let opening: FGSoundEffect
    let closing: FGSoundEffect?
    @State private var wasOpen: Bool?

    func body(content: Content) -> some View {
        content.task(id: isOpen) {
            defer { wasOpen = isOpen }
            guard let wasOpen, wasOpen != isOpen, let effect = isOpen ? opening : closing else { return }
            FGValleySound.shared.play(effect)
        }
    }
}

/// A new game on the shelf. The ones already there when the app opens, or
/// that leave, make no noise.
private struct FGArrivalSound: ViewModifier {
    let games: [UUID]
    let isImporting: Bool
    @State private var known: Set<UUID> = []

    func body(content: Content) -> some View {
        content.task(id: games) {
            let now = Set(games)
            defer { known = now }
            guard isImporting || !known.isEmpty, !now.isSubset(of: known) else { return }
            FGValleySound.shared.play(.arrival)
        }
    }
}

extension View {
    func fgSound(_ opening: FGSoundEffect, closing: FGSoundEffect? = nil, while isOpen: Bool) -> some View {
        modifier(FGPassageSound(isOpen: isOpen, opening: opening, closing: closing))
    }

    func fgArrivalSound(_ games: [UUID], isImporting: Bool) -> some View {
        modifier(FGArrivalSound(games: games, isImporting: isImporting))
    }

    /// The library sounds like the place it is in, until a game opens.
    func fgValleySound(isPlaying: Bool) -> some View { modifier(FGValleySoundscape(isPlaying: isPlaying)) }

    /// The little sound of a button going down.
    func fgPressSound(_ isPressed: Bool, _ effect: FGSoundEffect) -> some View {
        modifier(FGPressSound(isPressed: isPressed, effect: effect))
    }
}
