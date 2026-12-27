import AVFAudio
import Foundation
#if os(macOS)
import CoreAudio
#endif

// Makes the library sound: two loops read from the disk, one for the music
// and one for the air of the place, and the short sounds. Everything is let
// go when it is quiet, so a game finds the sound output free.

/// The sound output while the library has it.
final class FGLibraryAudioSession: @unchecked Sendable {
    static let shared = FGLibraryAudioSession()

    private let lock = NSLock()
    private var isGameInFrontNow = false
    private var isReady = false

    /// iOS keeps one audio session for the whole app. While a game has it,
    /// nothing here touches it.
    var isGameInFront: Bool {
        get { lock.withLock { isGameInFrontNow } }
        set { lock.withLock { isGameInFrontNow = newValue; isReady = false } }
    }

    /// The library mixes with what the player listens to and obeys the
    /// silent switch, unlike a game. False when a game has the output.
    func prepare() -> Bool {
        lock.withLock {
            guard !isGameInFrontNow else { return false }
            #if os(iOS)
            guard !isReady || AVAudioSession.sharedInstance().category != .ambient else { return true }
            do {
                try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
                try AVAudioSession.sharedInstance().setActive(true)
            } catch { return false }
            isReady = true
            #endif
            return true
        }
    }

    /// The next one to need it asks for it again: away from the front, or
    /// after a game, the system may have given it to somebody else.
    func forget() { lock.withLock { isReady = false } }

    /// Whether a call or an alarm has let go of the sound. Not all of them
    /// say so when they end.
    var isFreeAgain: Bool {
        #if os(iOS)
        guard !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return false }
        #endif
        forget()
        return prepare()
    }

    #if os(iOS)
    /// Music, a podcast or a video of another app. The system's own hint: the
    /// plain «is anything else sounding» also counts clicks and chimes, and
    /// the library stayed quiet for them.
    static var isAnotherAppPlaying: Bool { AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint }

    /// The player was listening on something that is gone and the sound would
    /// now come out of the device itself.
    static func hasLostHeadphones(_ change: Notification) -> Bool {
        let own: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver]
        let before = change.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        guard let before, before.outputs.contains(where: { !own.contains($0.portType) }) else { return false }
        return AVAudioSession.sharedInstance().currentRoute.outputs.allSatisfy { own.contains($0.portType) }
    }
    #else
    /// Whether any other app is sending sound out at this moment.
    static var isAnotherAppPlaying: Bool {
        #if DEBUG
        if FGSoundProbe.isAlone { return false }
        #endif
        let system = AudioObjectID(kAudioObjectSystemObject), own = UInt32(ProcessInfo.processInfo.processIdentifier)
        // The Mac's own voice and chimes are nobody's music.
        let systemVoices = ["com.apple.VoiceOver", "com.apple.speech", "com.apple.PowerChime", "com.apple.universalaccessd", "systemsoundserverd"]
        return list(system, kAudioHardwarePropertyProcessObjectList).contains { process in
            guard number(process, kAudioProcessPropertyIsRunningOutput) == 1, number(process, kAudioProcessPropertyPID) != own else { return false }
            let app = name(process, kAudioProcessPropertyBundleID) ?? ""
            return !systemVoices.contains { app.hasPrefix($0) }
        }
    }

    private static func name(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    fileprivate static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    fileprivate static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    fileprivate static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var found = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &found) == noErr else { return [] }
        return found
    }
    #endif
}

#if os(macOS)
/// Tells when the device the player was listening on is gone (headphones).
@MainActor
final class FGOutputWatch {
    private var output: AudioObjectID?

    init(onLost: @escaping @MainActor () -> Void) {
        let system = AudioObjectID(kAudioObjectSystemObject)
        output = FGLibraryAudioSession.number(system, kAudioHardwarePropertyDefaultOutputDevice)
        var address = FGLibraryAudioSession.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let old = self.output else { return }
                self.output = FGLibraryAudioSession.number(system, kAudioHardwarePropertyDefaultOutputDevice) ?? old
                if self.output != old, !FGLibraryAudioSession.list(system, kAudioHardwarePropertyDevices).contains(old) { onLost() }
            }
        }
    }
}
#endif

// MARK: - A loop

/// A file that goes round without a gap: the next turn is always waiting
/// behind the one that sounds.
private final class FGLoopVoice: @unchecked Sendable {
    let name: String
    let node = AVAudioPlayerNode()
    /// Taken in turns, so a turn is read while the other one still sounds.
    private let files: [AVAudioFile]
    private let start: AVAudioFramePosition
    private let isOffline: Bool
    private let lock = NSLock()
    private var turn = 0
    private var isOver = false

    /// How far in it is, from 0 to 1, and where it is going.
    var presence: Float = 0
    var goal: Float = 1
    /// What the player chose; it moves there little by little too.
    var level: Float
    private var heard: Float

    var format: AVAudioFormat { files[0].processingFormat }

    init?(name: String, from position: AVAudioFramePosition, level: Float, isOffline: Bool = false) {
        guard let url = FGSoundFiles.url(name), let one = try? AVAudioFile(forReading: url), let two = try? AVAudioFile(forReading: url),
              one.length > 0 else { return nil }
        self.name = name
        self.level = level
        self.isOffline = isOffline
        heard = level
        files = [one, two]
        start = min(max(position, 0), one.length - 1)
        node.volume = 0
    }

    func begin() {
        queueTurn()
        queueTurn()
        node.play()
    }

    private func queueTurn() {
        lock.withLock {
            guard !isOver else { return }
            let file = files[turn % 2], first = turn == 0 ? start : 0
            let count = AVAudioFrameCount(file.length - first)
            turn += 1
            if isOffline, let whole = read(file, from: first, count: count) {
                node.scheduleBuffer(whole, at: nil, options: [], completionCallbackType: .dataConsumed) { [weak self] _ in self?.queueTurn() }
                return
            }
            node.scheduleSegment(file, startingFrame: first, frameCount: count, at: nil, completionCallbackType: .dataConsumed) { [weak self] _ in
                self?.queueTurn()
            }
        }
    }

    /// The system reads the file as it sounds, about a second ahead. Asked for
    /// a minute at once it cannot keep up and leaves holes nobody would hear
    /// in the app, so offline the whole turn is ready beforehand.
    private func read(_ file: AVAudioFile, from first: AVAudioFramePosition, count: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return nil }
        file.framePosition = first
        guard (try? file.read(into: buffer, frameCount: count)) != nil, buffer.frameLength == count else { return nil }
        return buffer
    }

    /// Offline a minute goes by in an instant: time waits here for the next
    /// turn to be queued, which in the app has a whole loop to spare.
    func waitForNextTurn() {
        guard let time = node.lastRenderTime, time.isSampleTimeValid, let own = node.playerTime(forNodeTime: time) else { return }
        let passed = Int((start + max(0, own.sampleTime)) / files[0].length), limit = Date(timeIntervalSinceNow: 10)
        while lock.withLock({ !isOver && turn < passed + 2 }), Date() < limit { usleep(200) }
    }

    /// One step of a fade. True once it has arrived.
    func approach(_ step: Float) -> Bool {
        presence = goal > presence ? min(goal, presence + step) : max(goal, presence - step)
        heard = abs(level - heard) < 0.01 ? level : heard + (level - heard) * 0.3
        // Two pieces crossing add up to the same loudness all along.
        node.volume = heard * sin(presence * .pi / 2)
        return presence == goal && heard == level
    }

    /// Where it got to, to go on from there another time.
    var position: AVAudioFramePosition {
        guard let time = node.lastRenderTime, time.isSampleTimeValid, let own = node.playerTime(forNodeTime: time) else { return start }
        return (start + max(0, own.sampleTime)) % files[0].length
    }

    func end() {
        lock.withLock { isOver = true }
        node.stop()
    }
}

// MARK: - The two loops

/// Music and ambience, crossing over when they change. All of it happens on a
/// queue of its own: waking the sound output takes a moment, and the library
/// does not wait for it.
final class FGSoundMixer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fgplay.library-sound", qos: .userInitiated)
    private let isOffline: Bool
    private var mix = FGSoundMix()
    private var engine: AVAudioEngine?
    private var bus: AVAudioMixerNode?
    private var music: FGLoopVoice?
    private var ambience: FGLoopVoice?
    private var leaving: [FGLoopVoice] = []
    private var positions: [String: AVAudioFramePosition] = [:]
    private var clock: DispatchSourceTimer?
    private var lastTick = DispatchTime.now()
    private var watcher: NSObjectProtocol?
    private var wokeAt = DispatchTime.now()
    private var lastSeen: AVAudioFramePosition?

    /// Offline, nothing reaches the loudspeaker and time only passes in
    /// `render(seconds:)`.
    init(isOffline: Bool = false) {
        self.isOffline = isOffline
        guard !isOffline else { return }
        // The output changed (headphones, another device): the engine stopped.
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] note in
            let changed = (note.object as AnyObject?).map(ObjectIdentifier.init)
            self?.queue.async {
                guard let self, let engine = self.engine, ObjectIdentifier(engine) == changed else { return }
                self.rebuild()
            }
        }
    }

    deinit {
        if let watcher { NotificationCenter.default.removeObserver(watcher) }
        clock?.cancel()
        // Or the last turns would queue another one in a player on its way out.
        ([music, ambience].compactMap { $0 } + leaving).forEach { $0.end() }
        engine?.stop()
    }

    func apply(_ mix: FGSoundMix) {
        queue.async {
            self.mix = mix
            self.settle()
        }
    }

    /// The system's sound service restarted: nothing made before is any good.
    func startOver() { queue.async { self.rebuild() } }

    /// Asked now and then while the library should sound: starts again what
    /// stopped on its own, or never managed to start.
    func check() {
        queue.async {
            guard !self.isOffline, !self.mix.isSilent else { return }
            if let engine = self.engine, engine.isRunning {
                // The first sound takes a moment to come out.
                guard DispatchTime.now().uptimeNanoseconds - self.wokeAt.uptimeNanoseconds > 1_000_000_000 else { return }
                let seen = self.bus?.lastRenderTime.flatMap { $0.isSampleTimeValid ? $0.sampleTime : nil }
                defer { self.lastSeen = seen }
                if let seen, seen != self.lastSeen {
                    if (self.music == nil && self.mix.music != nil) || (self.ambience == nil && self.mix.ambience != nil) { self.settle() }
                    return
                }
            }
            #if DEBUG
            FGSoundProbe.say("stopped on its own: again")
            #endif
            self.rebuild()
        }
    }

    /// Nothing sounds and the sound output is free.
    var isResting: Bool { queue.sync { engine == nil } }

    private func rebuild() {
        let voices = [music, ambience].compactMap { $0 }
        voices.forEach { positions[$0.name] = $0.position }
        rest()
        settle()
    }

    private func settle() {
        guard !mix.isSilent else {
            [music, ambience].compactMap { $0 }.forEach(dismiss)
            music = nil
            ambience = nil
            if leaving.isEmpty { rest() } else { startClock() }
            return
        }
        guard wake() else { return }
        music = pass(music, to: mix.music, level: mix.musicLevel)
        ambience = pass(ambience, to: mix.ambience, level: mix.ambienceLevel)
        startClock()
    }

    private func dismiss(_ voice: FGLoopVoice) {
        voice.goal = 0
        leaving.append(voice)
    }

    private func pass(_ voice: FGLoopVoice?, to name: String?, level: Float) -> FGLoopVoice? {
        if let voice, voice.name == name {
            voice.level = level
            return voice
        }
        if let voice { dismiss(voice) }
        guard let name, let engine, let bus else { return nil }
        // On its way out still: it turns round.
        if let index = leaving.firstIndex(where: { $0.name == name }) {
            let back = leaving.remove(at: index)
            back.goal = 1
            back.level = level
            return back
        }
        guard engine.isRunning, let next = FGLoopVoice(name: name, from: positions[name] ?? 0, level: level, isOffline: isOffline) else { return nil }
        engine.attach(next.node)
        engine.connect(next.node, to: bus, format: next.format)
        next.begin()
        #if DEBUG
        FGSoundProbe.say("loop \(name) begins")
        #endif
        return next
    }

    private func wake() -> Bool {
        if let engine, engine.isRunning { return true }
        if engine != nil { rest() }
        // Asked for again each time: it may have been taken away meanwhile.
        if !isOffline { FGLibraryAudioSession.shared.forget() }
        guard isOffline || FGLibraryAudioSession.shared.prepare() else { return false }
        let engine = AVAudioEngine(), bus = AVAudioMixerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)
        engine.attach(bus)
        engine.connect(bus, to: engine.mainMixerNode, format: format)
        do {
            if isOffline, let format { try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096) }
            #if DEBUG
            FGSoundProbe.listen(to: bus, before: engine.mainMixerNode, isOffline: isOffline)
            #endif
            engine.prepare()
            try engine.start()
        } catch { return false }
        self.engine = engine
        self.bus = bus
        wokeAt = .now()
        lastSeen = nil
        return true
    }

    /// Lets go of everything.
    private func rest() {
        clock?.cancel()
        clock = nil
        ([music, ambience].compactMap { $0 } + leaving).forEach { $0.end() }
        music = nil
        ambience = nil
        leaving = []
        engine?.stop()
        engine = nil
        bus = nil
    }

    // MARK: Time

    private func startClock() {
        guard clock == nil, !isOffline else { return }
        lastTick = .now()
        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(8))
        clock.setEventHandler { [weak self] in
            guard let self else { return }
            let now = DispatchTime.now(), passed = Double(now.uptimeNanoseconds - self.lastTick.uptimeNanoseconds) / 1e9
            self.lastTick = now
            self.advance(min(passed, 0.1))
        }
        self.clock = clock
        clock.resume()
    }

    private func advance(_ seconds: Double) {
        let step = Float(seconds / max(mix.fade, 0.01))
        var hasArrived = true
        for voice in [music, ambience].compactMap({ $0 }) where !voice.approach(step) { hasArrived = false }
        for voice in leaving { _ = voice.approach(step) }
        for voice in leaving where voice.presence == 0 {
            positions[voice.name] = voice.position
            voice.end()
            engine?.detach(voice.node)
        }
        leaving.removeAll { $0.presence == 0 }
        if music == nil, ambience == nil, leaving.isEmpty { return rest() }
        // The clock only runs while something changes.
        if hasArrived, leaving.isEmpty {
            clock?.cancel()
            clock = nil
        }
    }

    /// Offline only: what would have sounded in this time, left and right.
    func render(seconds: Double) -> [[Float]] {
        queue.sync {
            var out: [[Float]] = [[], []]
            guard isOffline else { return out }
            var left = Int(seconds * 44_100)
            while left > 0 {
                let frames = AVAudioFrameCount(min(left, 1470))
                left -= Int(frames)
                [music, ambience].forEach { $0?.waitForNextTurn() }
                guard let engine, let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096),
                      (try? engine.renderOffline(frames, to: buffer)) == .success, let channels = buffer.floatChannelData else {
                    for side in 0..<2 { out[side] += [Float](repeating: 0, count: Int(frames)) }
                    continue
                }
                for side in 0..<2 { out[side] += UnsafeBufferPointer(start: channels[side], count: Int(buffer.frameLength)) }
                advance(Double(frames) / 44_100)
            }
            return out
        }
    }
}

// MARK: - Short sounds

/// The short sounds, each ready in memory once it has been heard.
final class FGEffectPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fgplay.effects", qos: .userInteractive)
    private var players: [FGSoundEffect: [AVAudioPlayer]] = [:]
    private var visit = 0

    func play(_ effect: FGSoundEffect, level: Float, from start: Double = 0) {
        queue.async {
            // Over a game that is opening, the output is the game's already.
            guard FGLibraryAudioSession.shared.prepare() || effect.isPartOfLaunch else { return }
            var voices = self.players[effect] ?? []
            var free = voices.first { !$0.isPlaying }
            if free == nil, voices.count < 3, let url = FGSoundFiles.url(effect.fileName), let data = try? Data(contentsOf: url),
               let player = try? AVAudioPlayer(data: data) {
                voices.append(player)
                self.players[effect] = voices
                free = player
            }
            guard let player = free ?? voices.first else { return }
            player.volume = level
            player.currentTime = start
            #if DEBUG
            if FGSoundProbe.isOn { player.volume = 0 }
            #endif
            let isPlaying = player.play()
            #if DEBUG
            FGSoundProbe.say("effect \(effect.rawValue) level=\(level) playing=\(isPlaying)")
            #else
            _ = isPlaying
            #endif
        }
    }

    /// Lets go of all of them once the opening scene of a game is over.
    func rest(after seconds: Double) {
        queue.async {
            self.visit += 1
            let visit = self.visit
            self.queue.asyncAfter(deadline: .now() + seconds) {
                if visit == self.visit { self.players = [:] }
            }
        }
    }
}

#if DEBUG
/// To check the sound without a loudspeaker: with `FGPLAY_SOUND_PROBE` in the
/// environment nothing is heard and the level of what would sound is printed.
/// `solo` also takes no notice of what other apps play, on the Mac.
enum FGSoundProbe {
    static let isOn = ProcessInfo.processInfo.environment["FGPLAY_SOUND_PROBE"] != nil
    static let isAlone = ProcessInfo.processInfo.environment["FGPLAY_SOUND_PROBE"] == "solo"

    static func say(_ text: @autoclosure () -> String) {
        guard isOn else { return }
        let seconds = String(format: "%.2f", ProcessInfo.processInfo.systemUptime)
        FileHandle.standardError.write(Data("FGSOUND t=\(seconds) \(text())\n".utf8))
    }

    fileprivate static func listen(to bus: AVAudioMixerNode, before output: AVAudioMixerNode, isOffline: Bool) {
        guard isOn, !isOffline else { return }
        output.outputVolume = 0
        say("engine starts")
        bus.installTap(onBus: 0, bufferSize: 22_050, format: nil) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let sum = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)).reduce(Float(0)) { $0 + $1 * $1 }
            say(String(format: "level=%.1f dB", 10 * log10(sum / Float(buffer.frameLength) + 1e-12)))
        }
    }
}
#endif
