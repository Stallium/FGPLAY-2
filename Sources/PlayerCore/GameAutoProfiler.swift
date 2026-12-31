import Foundation

/// What FGplay learns about a game by reading it once, so any fangame gets the
/// right Ruby, compatibility layer, screen size and frame rate without a
/// hand-written profile. Every read is bounded; a failed or capped read lowers
/// confidence instead of failing the import.
public struct GameAutoProfile: Codable, Hashable, Sendable {
    public static let rulesRevision = 2

    public enum Confidence: String, Codable, Hashable, Sendable {
        case high, medium, low
    }

    public struct EssentialsInfo: Codable, Hashable, Sendable {
        /// Declared version, e.g. "21.1", when the scripts state one.
        public let version: String?
        public init(version: String?) { self.version = version }
        public var majorVersion: Int? {
            version.flatMap { Int($0.split(separator: ".").first ?? "") }
        }
    }

    public let rulesRevision: Int
    public let engine: EngineKind
    public let scriptSectionCount: Int
    public let scriptsReadable: Bool
    public let essentials: EssentialsInfo?
    public let rubyVersion: RGSSRubyVersion?
    public let rubyConfidence: Confidence
    public let rubyReasons: [String]
    /// Ruby 1.8 or 1.9 built into the game's own mkxp-z Game.exe. The game
    /// was made on it, so it plays on it and a retry never swaps it.
    public let executableRuby: RGSSRubyVersion?
    /// The scripts target Ruby 3 but still contain Ruby 1.8-only syntax.
    public let needsLegacySyntax: Bool
    /// Every object answers `id` and `type` on the Ruby the game has on a
    /// PC. Only Ruby 1.8 does that; later ones leave the names to the game.
    public let ownRubyHasObjectID: Bool
    public let logicalScreenSize: ScreenSize?
    public let gameFrameRate: Int?
    /// `dll:function` pairs used through Win32API, lowercased, at most 64.
    public let win32Calls: [String]
    public let largestTilesetHeight: Int?
    public let declaredRTPs: [String]
    public let referencesJoiPlay: Bool
    /// The game warns that a mobile player was detected when `$joiplay` is set.
    public let warnsOnJoiPlay: Bool
    public let inputSymbols: [String]

    public var isEssentials: Bool { essentials != nil }

    public init(rulesRevision: Int = GameAutoProfile.rulesRevision, engine: EngineKind,
                scriptSectionCount: Int, scriptsReadable: Bool, essentials: EssentialsInfo?,
                rubyVersion: RGSSRubyVersion?, rubyConfidence: Confidence, rubyReasons: [String],
                executableRuby: RGSSRubyVersion? = nil, needsLegacySyntax: Bool, ownRubyHasObjectID: Bool = true,
                logicalScreenSize: ScreenSize?, gameFrameRate: Int?, win32Calls: [String], largestTilesetHeight: Int?, declaredRTPs: [String],
                referencesJoiPlay: Bool, warnsOnJoiPlay: Bool, inputSymbols: [String]) {
        self.rulesRevision = rulesRevision
        self.engine = engine
        self.scriptSectionCount = scriptSectionCount
        self.scriptsReadable = scriptsReadable
        self.essentials = essentials
        self.rubyVersion = rubyVersion
        self.rubyConfidence = rubyConfidence
        self.rubyReasons = rubyReasons
        self.executableRuby = executableRuby
        self.needsLegacySyntax = needsLegacySyntax
        self.ownRubyHasObjectID = ownRubyHasObjectID
        self.logicalScreenSize = logicalScreenSize
        self.gameFrameRate = gameFrameRate
        self.win32Calls = win32Calls
        self.largestTilesetHeight = largestTilesetHeight
        self.declaredRTPs = declaredRTPs
        self.referencesJoiPlay = referencesJoiPlay
        self.warnsOnJoiPlay = warnsOnJoiPlay
        self.inputSymbols = inputSymbols
    }
}

public enum GameAutoProfiler {
    public struct Limits: Sendable {
        public var scripts = RGSSScriptArchiveReader.Limits()
        public var maximumTilesets = 2_000
        public init() {}
    }

    private static let cache = ProfileCache()

    /// Profiles a detected RGSS game. Results are memoised per scripts file
    /// (path, size and modification date) for the life of the process.
    public static func profile(_ detected: DetectedGame, limits: Limits = .init()) -> GameAutoProfile {
        let root = detected.rootURL
        let scriptsLocation = scriptsLocation(for: detected)
        let key = cacheKey(root: root, scripts: scriptsLocation)
        if let key, let cached = cache.value(for: key) { return cached }
        let result = makeProfile(detected, scriptsLocation: scriptsLocation, limits: limits)
        if let key { cache.store(result, for: key) }
        return result
    }

    // MARK: - Locating the scripts

    enum ScriptsLocation {
        case file(URL)
        case archive(URL, entry: String)
        case none
    }

    static func scriptsLocation(for detected: DetectedGame) -> ScriptsLocation {
        let root = detected.rootURL
        if let descriptor = detected.projectDescriptor {
            if let archive = descriptor.encryptedArchiveURL {
                return .archive(archive, entry: descriptor.scriptsRelativePath)
            }
            if let url = EngineDetector.resolveCaseInsensitively(descriptor.scriptsRelativePath, in: root) {
                return .file(url)
            }
        }
        for candidate in ["Data/Scripts.rxdata", "Data/Scripts.rvdata2", "Data/Scripts.rvdata"] {
            if let url = EngineDetector.resolveCaseInsensitively(candidate, in: root) { return .file(url) }
        }
        return .none
    }

    private static func cacheKey(root: URL, scripts: ScriptsLocation) -> String? {
        let url: URL
        switch scripts {
        case .file(let file): url = file
        case .archive(let archive, _): url = archive
        case .none: return nil
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)),
              let size = attributes[.size] as? NSNumber else { return nil }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(GameAutoProfile.rulesRevision)|\(root.standardizedFileURL.path)|\(url.path)|\(size)|\(modified)"
    }

    // MARK: - Profile

    static func makeProfile(_ detected: DetectedGame, scriptsLocation: ScriptsLocation,
                            limits: Limits) -> GameAutoProfile {
        let archive = readScripts(scriptsLocation, limits: limits)
        let looseScripts = readLooseScripts(root: detected.rootURL, limits: limits.scripts)
        let pluginScripts = (try? RGSSScriptArchiveReader.readPluginScripts(
            contentsOf: detected.rootURL.appendingPathComponent("Data/PluginScripts.rxdata"),
            limits: limits.scripts)) ?? []
        let sections = (archive?.sections ?? []) + looseScripts + pluginScripts
        let corpus = ScriptCorpus(sections: sections)

        let essentials = detectEssentials(corpus, detected: detected)
        let mkxpConfig = readMKXPConfig(root: detected.rootURL)
        let gameExecutable = mkxpExecutable(root: detected.rootURL)
        let executable = detected.recommendedRubyVersion == nil ? gameExecutable : nil
        let ruby = decideRuby(detected: detected, corpus: corpus, essentials: essentials,
                              usesEncodingIVars: archive?.usesEncodingIVars ?? false,
                              shipsMKXPConfig: mkxpConfig.exists,
                              mkxpExecutable: executable != nil,
                              executableRuby: executable?.embeddedRuby)
        // A game that ships its own Ruby 3 runtime is written for it. One that
        // only runs on Ruby 3 through mkxp-z (no bundled Ruby) usually keeps
        // Ruby 1.8 constructs, which the legacy parser mode accepts.
        let legacySyntax = ruby.version == .ruby30 && detected.recommendedRubyVersion == nil
        let screen = decideScreenSize(corpus: corpus, mkxp: mkxpConfig)
        let frameRate = mkxpConfig.fixedFramerate ?? corpus.firstInteger(after: #"Graphics\.frame_rate\s*=\s*"#,
                                                                             range: 10...240, hint: "frame_rate")

        return GameAutoProfile(
            rulesRevision: GameAutoProfile.rulesRevision,
            engine: detected.engine,
            scriptSectionCount: sections.count,
            scriptsReadable: archive != nil && !(archive?.truncated ?? true),
            essentials: essentials,
            rubyVersion: ruby.version,
            rubyConfidence: ruby.confidence,
            rubyReasons: ruby.reasons,
            executableRuby: executable?.embeddedRuby,
            needsLegacySyntax: legacySyntax,
            ownRubyHasObjectID: ownRubyHasObjectID(
                detected: detected, embeddedRuby: gameExecutable?.embeddedRuby, essentials: essentials),
            logicalScreenSize: screen,
            gameFrameRate: frameRate,
            win32Calls: corpus.win32Calls(limit: 64),
            largestTilesetHeight: largestTilesetHeight(root: detected.rootURL, limit: limits.maximumTilesets),
            declaredRTPs: declaredRTPs(detected),
            referencesJoiPlay: corpus.contains("$joiplay"),
            warnsOnJoiPlay: corpus.joiPlayWarning,
            inputSymbols: corpus.inputSymbols()
        )
    }

    static func readScripts(_ location: ScriptsLocation, limits: Limits) -> RGSSScriptArchive? {
        switch location {
        case .file(let url):
            return try? RGSSScriptArchiveReader.read(contentsOf: url, limits: limits.scripts)
        case .archive(let url, let entry):
            guard let reader = try? RGSSArchiveReader(url: url),
                  let data = try? reader.data(named: entry, limit: limits.scripts.maximumArchiveBytes) else {
                return nil
            }
            return try? RGSSScriptArchiveReader.read(data: data, limits: limits.scripts)
        case .none:
            return nil
        }
    }

    // MARK: - Essentials

    private static let essentialsSectionMarkers = [
        "PokeBattle_", "PokemonSystem", "PScreen_", "PField_", "Compiler", "PokemonUtilities",
        "Battle_Scene", "GameData", "PokemonStorage", "PokemonBag", "PokemonParty", "Pokemon_",
        "PSystem_", "Overworld", "UI_Party", "UI_Bag", "Battle_"
    ]

    static func detectEssentials(_ corpus: ScriptCorpus, detected: DetectedGame) -> GameAutoProfile.EssentialsInfo? {
        let names = corpus.sectionNames
        let hits = Set(essentialsSectionMarkers.filter { marker in names.contains { $0.contains(marker) } })
        let versionPatterns = [
            #"ESSENTIALS_VERSION\s*=\s*"([0-9][0-9.]*)""#,
            #"Essentials::VERSION\s*=\s*"([0-9][0-9.]*)""#,
            #"ESSENTIALSVERSION\s*=\s*"([0-9][0-9.]*)""#,
            #"module\s+Essentials\b[\s\S]{0,400}?VERSION\s*=\s*"([0-9][0-9.]*)""#
        ]
        var version: String?
        for pattern in versionPatterns {
            if let match = corpus.firstMatch(pattern, hint: "VERSION") { version = match; break }
        }
        let codeMarkers = ["PokeBattle_Battler", "PokemonGlobalMetadata", "pbStartOver", "GameData::Species",
                           "pbSetUpSystem", "PBSpecies"]
        let codeHits = codeMarkers.filter { corpus.contains($0) }.count
        if version != nil || hits.count >= 3 || codeHits >= 2 {
            return .init(version: version)
        }
        // Without readable scripts fall back to the detector's folder hint.
        if corpus.isEmpty, detected.pokemonEssentialsLikely { return .init(version: nil) }
        return nil
    }

    // MARK: - Ruby dialect

    static func decideRuby(detected: DetectedGame, corpus: ScriptCorpus,
                           essentials: GameAutoProfile.EssentialsInfo?,
                           usesEncodingIVars: Bool,
                           shipsMKXPConfig: Bool = false,
                           mkxpExecutable: Bool = false,
                           executableRuby: RGSSRubyVersion? = nil)
        -> (version: RGSSRubyVersion?, confidence: GameAutoProfile.Confidence, reasons: [String]) {
        if let bundled = detected.recommendedRubyVersion {
            return (bundled, .high, [detected.runtimeRecommendationReason ?? "Ruby incluido con el juego"])
        }
        // The game's own Game.exe runs it on this Ruby, whatever else it ships.
        if let executableRuby {
            let version = executableRuby == .ruby19 ? "1.9" : "1.8"
            return (executableRuby, .high, ["Game.exe de mkxp-z con Ruby \(version)"])
        }
        var modern = 0
        var reasons: [String] = []
        if let major = essentials?.majorVersion {
            if major >= 19 {
                modern += 100
                reasons.append("Pokémon Essentials v\(essentials?.version ?? String(major))")
            } else {
                modern -= 40
                reasons.append("Pokémon Essentials v\(essentials?.version ?? String(major)) (Ruby 1.8)")
            }
        }
        if usesEncodingIVars, detected.engine == .rgssXP {
            modern += 40
            reasons.append("scripts guardados con Ruby moderno")
        }
        // mkxp.json and an mkxp-z Game.exe only exist for games prepared for
        // mkxp-z, whose builds embed Ruby 3 unless they say otherwise (above).
        if shipsMKXPConfig {
            modern += 60
            reasons.append("incluye mkxp.json")
        }
        if mkxpExecutable {
            modern += 60
            reasons.append("ejecutable de mkxp-z")
        }
        let modernSyntax = corpus.modernSyntaxScore
        if modernSyntax > 0 {
            modern += min(60, modernSyntax * 20)
            reasons.append("sintaxis de Ruby 1.9+")
        }
        if corpus.legacySyntaxScore > 0 { modern -= min(60, corpus.legacySyntaxScore * 15) }

        switch detected.engine {
        case .rgssXP, .rgssVX:
            if modern >= 100 { return (.ruby30, .high, reasons) }
            if modern >= 60 { return (.ruby30, .medium, reasons) }
            return (.ruby18, corpus.isEmpty ? .low : .medium, reasons.isEmpty ? ["RPG Maker XP clásico"] : reasons)
        case .rgssVXAce:
            if modern >= 100 { return (.ruby30, .medium, reasons) }
            return (.ruby19, .medium, reasons.isEmpty ? ["RPG Maker VX Ace"] : reasons)
        default:
            return (nil, .low, reasons)
        }
    }

    /// The Ruby inside Game.exe is the one that runs, even beside the library
    /// of a newer one. Without evidence of a later Ruby the names stay.
    static func ownRubyHasObjectID(detected: DetectedGame, embeddedRuby: RGSSRubyVersion?,
                                   essentials: GameAutoProfile.EssentialsInfo?) -> Bool {
        if let ruby = embeddedRuby ?? detected.recommendedRubyVersion { return ruby == .ruby18 }
        // RGSS3 is Ruby 1.9, and Essentials 19 and later only run on mkxp-z.
        return detected.engine != .rgssVXAce && (essentials?.majorVersion ?? 0) < 19
    }

    // MARK: - Screen and config

    struct MKXPConfig {
        var exists = false
        var screenWidth: Int?
        var screenHeight: Int?
        var fixedFramerate: Int?
    }

    static func readMKXPConfig(root: URL) -> MKXPConfig {
        let url = root.appendingPathComponent("mkxp.json")
        guard let data = try? Data(contentsOf: url), data.count <= 1_048_576,
              var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            return MKXPConfig()
        }
        // mkxp.json allows // and /* */ comments.
        text = text.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        text = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var inString = false
            var previous: Character = " "
            for (offset, character) in line.enumerated() {
                if character == "\"" && previous != "\\" { inString.toggle() }
                if !inString, character == "/", previous == "/" {
                    return String(line.prefix(offset - 1))
                }
                previous = character
            }
            return String(line)
        }.joined(separator: "\n")
        func integer(_ key: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: #""\#(key)"\s*:\s*(-?\d+)"#),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return Int(text[range])
        }
        var config = MKXPConfig()
        config.exists = true
        config.screenWidth = integer("defScreenW")
        config.screenHeight = integer("defScreenH")
        if let fixed = integer("fixedFramerate"), (10...240).contains(fixed) { config.fixedFramerate = fixed }
        return config
    }

    static func decideScreenSize(corpus: ScriptCorpus, mkxp: MKXPConfig) -> ScreenSize? {
        func valid(_ width: Int?, _ height: Int?) -> ScreenSize? {
            guard let width, let height, (160...1920).contains(width), (120...1088).contains(height) else {
                return nil
            }
            return ScreenSize(width: width, height: height)
        }
        let pairs: [(String, String)] = [
            (#"SCREEN_WIDTH\s*=\s*"#, #"SCREEN_HEIGHT\s*=\s*"#),
            (#"DEFAULTSCREENWIDTH\s*=\s*"#, #"DEFAULTSCREENHEIGHT\s*=\s*"#)
        ]
        for (widthPattern, heightPattern) in pairs {
            if let size = valid(corpus.firstInteger(after: widthPattern, range: 160...1920, hint: "WIDTH"),
                                corpus.firstInteger(after: heightPattern, range: 120...1088, hint: "HEIGHT")) {
                return size
            }
        }
        if let match = corpus.firstMatchGroups(#"Graphics\.resize_screen\(\s*(\d{3,4})\s*,\s*(\d{3,4})\s*\)"#,
                                                hint: "resize_screen"),
           match.count == 2, let size = valid(Int(match[0]), Int(match[1])) {
            return size
        }
        // mkxp.json only sets the size before the scripts run.
        return valid(mkxp.screenWidth, mkxp.screenHeight)
    }

    /// What an mkxp-z Game.exe says about the Ruby it runs.
    struct MKXPExecutable: Equatable {
        /// Ruby 1.8 or 1.9 linked into the executable, or nil for the usual
        /// Ruby 3 builds. mkxp-z's legacy-Ruby builds keep the path of their
        /// Ruby library (`/lib/ruby/1.8/i386-mingw32`) inside the binary.
        var embeddedRuby: RGSSRubyVersion?
    }

    /// Reads Game.exe, streaming at most 32 MiB; nil unless it is mkxp-z.
    static func mkxpExecutable(root: URL) -> MKXPExecutable? {
        guard let url = EngineDetector.resolveCaseInsensitively("Game.exe", in: root),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let marker = Data("mkxp-z".utf8)
        let legacyRubyLibrary = Data("/lib/ruby/1.".utf8)
        var isMKXPZ = false
        var embeddedRuby: RGSSRubyVersion?
        var carry = Data()
        var total = 0
        while total < 32 * 1_048_576, let chunk = try? handle.read(upToCount: 4 * 1_048_576), !chunk.isEmpty {
            total += chunk.count
            let buffer = carry + chunk
            if !isMKXPZ { isMKXPZ = buffer.range(of: marker) != nil }
            if embeddedRuby == nil, let range = buffer.range(of: legacyRubyLibrary),
               range.upperBound < buffer.endIndex {
                switch buffer[range.upperBound] {
                case UInt8(ascii: "8"): embeddedRuby = .ruby18
                case UInt8(ascii: "9"): embeddedRuby = .ruby19
                default: break
                }
            }
            if isMKXPZ, embeddedRuby != nil { break }
            carry = buffer.suffix(legacyRubyLibrary.count)
        }
        return isMKXPZ ? MKXPExecutable(embeddedRuby: embeddedRuby) : nil
    }

    /// Essentials v20+ keeps its scripts as `Data/Scripts/**/*.rb`.
    static func readLooseScripts(root: URL, limits: RGSSScriptArchiveReader.Limits) -> [RGSSScriptSection] {
        let folder = root.appendingPathComponent("Data/Scripts", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "rb" {
            files.append(url)
            if files.count >= limits.maximumSections { break }
        }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var sections: [RGSSScriptSection] = []
        var total = 0
        for url in files {
            guard let data = try? Data(contentsOf: url), data.count <= limits.maximumSectionSourceBytes,
                  total + data.count <= limits.maximumTotalSourceBytes else { continue }
            total += data.count
            let name = url.path.replacingOccurrences(of: folder.path + "/", with: "")
            sections.append(RGSSScriptSection(name: name,
                                              source: RGSSScriptArchiveReader.decodeText([UInt8](data)),
                                              byteCount: data.count))
        }
        return sections
    }

    // MARK: - Assets

    static func largestTilesetHeight(root: URL, limit: Int) -> Int? {
        let folder = root.appendingPathComponent("Graphics/Tilesets", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        var largest: Int?
        for file in files.prefix(limit) where file.pathExtension.lowercased() == "png" {
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 24), header.count == 24,
                  header.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { continue }
            let height = header[20..<24].reduce(0) { ($0 << 8) | Int($1) }
            largest = max(largest ?? 0, height)
        }
        return largest
    }

    /// RTP names from the game's `Game.ini` (`RTP`, `RTP1`…`RTP3`).
    public static func declaredRTPs(_ detected: DetectedGame) -> [String] {
        guard let ini = detected.projectDescriptor?.iniURL,
              let data = try? Data(contentsOf: ini), data.count <= 1_048_576,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            return []
        }
        var result: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, ["rtp", "rtp1", "rtp2", "rtp3"].contains(parts[0].lowercased()),
                  !parts[1].isEmpty, !result.contains(parts[1]) else { continue }
            result.append(parts[1])
        }
        return result
    }
}

// MARK: - Script text queries

/// Script text bridged once to NSString: every query below runs an
/// NSRegularExpression, and re-bridging a Swift String per pattern dominated
/// profiling time on large Essentials games.
struct ScriptCorpus {
    let sectionNames: [String]
    private let sources: [NSString]

    init(sections: [RGSSScriptSection]) {
        sectionNames = sections.map(\.name)
        sources = sections.map { NSString(string: $0.source) }
    }

    var isEmpty: Bool { sources.isEmpty }

    func contains(_ text: String) -> Bool { sources.contains { $0.range(of: text).location != NSNotFound } }

    private func candidates(_ hint: String?) -> [NSString] {
        guard let hint else { return sources }
        return sources.filter { $0.range(of: hint).location != NSNotFound }
    }

    private static func fullRange(_ source: NSString) -> NSRange { NSRange(location: 0, length: source.length) }

    func firstMatch(_ pattern: String, hint: String? = nil) -> String? {
        firstMatchGroups(pattern, hint: hint)?.first
    }

    func firstMatchGroups(_ pattern: String, hint: String? = nil) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for source in candidates(hint) {
            guard let match = regex.firstMatch(in: source as String, range: Self.fullRange(source)) else {
                continue
            }
            return (1..<match.numberOfRanges).compactMap {
                let range = match.range(at: $0)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            }
        }
        return nil
    }

    /// First integer assigned after `prefix` on a line that is not a comment.
    func firstInteger(after prefix: String, range: ClosedRange<Int>, hint: String? = nil) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"^[ \t]*[^#\r\n]*?"# + prefix + #"(\d+)\b"#,
                                                   options: [.anchorsMatchLines]) else { return nil }
        for source in candidates(hint) {
            for match in regex.matches(in: source as String, range: Self.fullRange(source)) {
                let valueRange = match.range(at: 1)
                guard valueRange.location != NSNotFound,
                      let value = Int(source.substring(with: valueRange)), range.contains(value) else { continue }
                return value
            }
        }
        return nil
    }

    private func count(_ pattern: String, hint: String, cap: Int = 20) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return 0
        }
        var total = 0
        for source in candidates(hint) {
            total += regex.numberOfMatches(in: source as String, range: Self.fullRange(source))
            if total >= cap { return cap }
        }
        return total
    }

    /// Constructs that only parse on Ruby 1.9 or later. Each pattern needs
    /// several hits to count: a single match in a string or comment of a
    /// Ruby 1.8 game must not change the decision.
    var modernSyntaxScore: Int {
        let patterns: [(pattern: String, hint: String, minimum: Int)] = [
            (#"->\s*[\(\{]"#, "->", 3),
            (#"[\{\(,][ \t]*[a-z_][a-zA-Z0-9_]*:[ \t]+[^\s:'"]"#, ":", 12),
            (#"[a-z_\)\]]&\.[a-z_]"#, "&.", 3),
            (#"\.then\s*\{"#, ".then", 3),
            (#"\.dig\("#, ".dig(", 3),
            (#"%i\["#, "%i[", 2),
            (#"\bfilter_map\b"#, "filter_map", 2)
        ]
        return patterns.reduce(0) { score, item in
            count(item.pattern, hint: item.hint, cap: item.minimum) >= item.minimum ? score + 1 : score
        }
    }

    /// Constructs that only parse on Ruby 1.8 (rejected by 1.9+).
    var legacySyntaxScore: Int {
        [
            (#"^[ \t]*when[ \t]+[^\r\n;#]+:[ \t]*\r?$"#, "when"),
            (#"\$KCODE\s*="#, "$KCODE")
        ].reduce(0) { $0 + min(3, count($1.0, hint: $1.1, cap: 3)) }
    }

    var joiPlayWarning: Bool {
        for source in candidates("$joiplay") {
            let lower = source.lowercased
            if lower.contains("joiplay detected") || lower.contains("other than a pc")
                || lower.contains("unintended behavior") {
                return true
            }
        }
        return false
    }

    func win32Calls(limit: Int) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"Win32API\.new\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]"#) else { return [] }
        var result: [String] = []
        for source in candidates("Win32API") {
            for match in regex.matches(in: source as String, range: Self.fullRange(source)) {
                var library = source.substring(with: match.range(at: 1)).lowercased()
                if library.hasSuffix(".dll") { library.removeLast(4) }
                let entry = library + ":" + source.substring(with: match.range(at: 2))
                if !result.contains(entry) { result.append(entry) }
                if result.count >= limit { return result.sorted() }
            }
        }
        return result.sorted()
    }

    func inputSymbols() -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"Input::(A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|ACTION|USE|BACK|SPECIAL|MENU|AUX1|AUX2)\b"#)
        else { return [] }
        var result = Set<String>()
        for source in candidates("Input::") {
            for match in regex.matches(in: source as String, range: Self.fullRange(source)) {
                result.insert(source.substring(with: match.range(at: 1)))
            }
        }
        return result.sorted()
    }
}

private final class ProfileCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: GameAutoProfile] = [:]

    func value(for key: String) -> GameAutoProfile? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func store(_ value: GameAutoProfile, for key: String) {
        lock.lock(); defer { lock.unlock() }
        if values.count > 256 { values.removeAll() }
        values[key] = value
    }
}
