import Foundation
import PlayerCore
import XCTest
import zlib

/// Synthetic RPG Maker data for the automatic admission pipeline: Marshal
/// script archives, encrypted RGSSAD archives and minimal game folders.
enum RGSSFixtureBuilder {
    static func marshalInteger(_ value: Int) -> [UInt8] {
        if value == 0 { return [0] }
        if value > 0 && value < 123 { return [UInt8(value + 5)] }
        precondition(value > 0)
        var bytes: [UInt8] = []
        var remaining = value
        while remaining > 0 { bytes.append(UInt8(remaining & 0xFF)); remaining >>= 8 }
        return [UInt8(bytes.count)] + bytes
    }

    static func marshalString(_ bytes: [UInt8]) -> [UInt8] {
        [UInt8(ascii: "\"")] + marshalInteger(bytes.count) + bytes
    }

    static func deflate(_ text: String) -> [UInt8] {
        let source = [UInt8](text.utf8)
        var length = compressBound(uLong(source.count))
        var output = [UInt8](repeating: 0, count: Int(length))
        let status = compress2(&output, &length, source, uLong(source.count), Z_BEST_SPEED)
        precondition(status == Z_OK)
        return Array(output.prefix(Int(length)))
    }

    /// `[[id, name, zlib(source)], …]` exactly as RGSS stores Scripts.rxdata.
    static func scriptsArchive(_ sections: [(name: String, source: String)]) -> Data {
        var bytes: [UInt8] = [4, 8, UInt8(ascii: "[")] + marshalInteger(sections.count)
        for (index, section) in sections.enumerated() {
            bytes += [UInt8(ascii: "[")] + marshalInteger(3)
            bytes += [UInt8(ascii: "i")] + marshalInteger(index + 1)
            bytes += marshalString([UInt8](section.name.utf8))
            bytes += marshalString(deflate(section.source))
        }
        return Data(bytes)
    }

    static func littleEndian(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian) { Array($0) }
    }

    static func encryptData(_ data: [UInt8], key initial: UInt32) -> [UInt8] {
        var bytes = data
        var key = initial
        var index = 0
        while index < bytes.count {
            let keyBytes = littleEndian(key)
            for offset in 0..<4 where index + offset < bytes.count { bytes[index + offset] ^= keyBytes[offset] }
            key = key &* 7 &+ 3
            index += 4
        }
        return bytes
    }

    /// Version 1 (`Game.rgssad` / `Game.rgss2a`).
    static func archiveVersion1(_ entries: [(name: String, data: [UInt8])]) -> Data {
        var bytes = Array("RGSSAD\0".utf8) + [1]
        var key: UInt32 = 0xDEAD_CAFE
        for entry in entries {
            let name = Array(entry.name.utf8)
            bytes += littleEndian(UInt32(name.count) ^ key); key = key &* 7 &+ 3
            for byte in name { bytes.append(byte ^ UInt8(truncatingIfNeeded: key)); key = key &* 7 &+ 3 }
            bytes += littleEndian(UInt32(entry.data.count) ^ key); key = key &* 7 &+ 3
            bytes += encryptData(entry.data, key: key)
        }
        return Data(bytes)
    }

    /// Version 3 (`Game.rgss3a`).
    static func archiveVersion3(_ entries: [(name: String, data: [UInt8])], seed: UInt32 = 0x1234_5678) -> Data {
        let key = seed &* 9 &+ 3
        let keyBytes = littleEndian(key)
        var header = Array("RGSSAD\0".utf8) + [3] + littleEndian(seed)
        let indexSize = entries.reduce(0) { $0 + 16 + $1.name.utf8.count } + 4
        var offset = UInt32(header.count + indexSize)
        var payload: [UInt8] = []
        for (number, entry) in entries.enumerated() {
            let magic = UInt32(0xABCD_0000) &+ UInt32(number)
            let name = Array(entry.name.utf8)
            header += littleEndian(offset ^ key) + littleEndian(UInt32(entry.data.count) ^ key)
            header += littleEndian(magic ^ key) + littleEndian(UInt32(name.count) ^ key)
            header += name.enumerated().map { $0.element ^ keyBytes[$0.offset % 4] }
            payload += encryptData(entry.data, key: magic)
            offset += UInt32(entry.data.count)
        }
        header += littleEndian(0 ^ key)
        return Data(header + payload)
    }

    static func makeGame(at root: URL, ini: String, scripts: [(name: String, source: String)],
                         extraFiles: [String: Data] = [:]) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Data"),
                                                withIntermediateDirectories: true)
        try Data(ini.utf8).write(to: root.appendingPathComponent("Game.ini"))
        try scriptsArchive(scripts).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
        for (path, data) in extraFiles {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }
}

extension GameAutoProfile {
    static func syntheticForTests(essentialsVersion: String?, ruby: RGSSRubyVersion,
                                  warnsOnJoiPlay: Bool = false) -> GameAutoProfile {
        GameAutoProfile(engine: .rgssXP, scriptSectionCount: 3, scriptsReadable: true,
                        essentials: .init(version: essentialsVersion), rubyVersion: ruby,
                        rubyConfidence: .medium, rubyReasons: [], needsLegacySyntax: false,
                        logicalScreenSize: ScreenSize(width: 512, height: 384), gameFrameRate: nil,
                        win32Calls: [], largestTilesetHeight: nil, declaredRTPs: [],
                        referencesJoiPlay: warnsOnJoiPlay, warnsOnJoiPlay: warnsOnJoiPlay, inputSymbols: [])
    }
}

final class GameAutoProfilerTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-AutoProfiler-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private let xpINI = "[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\nTitle=Aventura\r\n"

    func testScriptArchiveRoundTripsSectionsWithWindowsLineEndings() throws {
        let data = RGSSFixtureBuilder.scriptsArchive([
            ("Settings", "#===\r\nDEFAULTSCREENWIDTH   = 512\r\nDEFAULTSCREENHEIGHT  = 384\r\n"),
            ("Main", String(repeating: "p 1\n", count: 200))
        ])
        let archive = try RGSSScriptArchiveReader.read(data: data)
        XCTAssertEqual(archive.sections.map(\.name), ["Settings", "Main"])
        XCTAssertFalse(archive.truncated)
        XCTAssertTrue(archive.sections[0].source.contains("DEFAULTSCREENWIDTH"))
    }

    func testRejectsNonMarshalData() {
        XCTAssertThrowsError(try RGSSScriptArchiveReader.read(data: Data("not marshal".utf8)))
    }

    func testEncryptedArchivesVersion1AndVersion3ExposeTheScriptsEntry() throws {
        let scripts = [UInt8](RGSSFixtureBuilder.scriptsArchive([("Main", "p :ok")]))
        let entries: [(name: String, data: [UInt8])] = [
            ("Data\\Actors.rxdata", Array(repeating: 7, count: 33)),
            ("Data\\Scripts.rxdata", scripts)
        ]
        for (name, archive) in [("Game.rgssad", RGSSFixtureBuilder.archiveVersion1(entries)),
                                ("Game.rgss3a", RGSSFixtureBuilder.archiveVersion3(entries))] {
            let url = workspace.appendingPathComponent(name)
            try archive.write(to: url)
            let reader = try RGSSArchiveReader(url: url)
            XCTAssertEqual(reader.entries.count, 2, name)
            XCTAssertEqual([UInt8](try reader.data(named: "Data/Scripts.rxdata")), scripts, name)
            XCTAssertEqual([UInt8](try reader.data(named: "data/actors.rxdata")), Array(repeating: 7, count: 33))
        }
    }

    func testDetectorAdmitsEncryptedVXAceArchive() throws {
        let root = workspace.appendingPathComponent("Encrypted Ace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("[Game]\r\nLibrary=System\\RGSS301.dll\r\nScripts=Data\\Scripts.rvdata2\r\nTitle=Ace\r\n".utf8)
            .write(to: root.appendingPathComponent("Game.ini"))
        let scripts = [UInt8](RGSSFixtureBuilder.scriptsArchive([("Main", "rgss_main { SceneManager.run }")]))
        try RGSSFixtureBuilder.archiveVersion3([("Data\\Scripts.rvdata2", scripts)])
            .write(to: root.appendingPathComponent("Game.rgss3a"))
        let detected = try EngineDetector.detectGame(at: root)
        XCTAssertEqual(detected.engine, .rgssVXAce)
        XCTAssertEqual(detected.projectDescriptor?.encryptedArchiveVersion, 3)
        let profile = GameAutoProfiler.profile(detected)
        XCTAssertEqual(profile.scriptSectionCount, 1)
        XCTAssertEqual(profile.rubyVersion, .ruby19)
    }

    func testModernEssentialsWithoutBundledRubyRunsOnRuby3() throws {
        let root = workspace.appendingPathComponent("Fangame v21", isDirectory: true)
        try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [
            ("Settings", "module Essentials\n  VERSION = \"21.1\"\nend\nmodule Settings\n  SCREEN_WIDTH  = 512\n  SCREEN_HEIGHT = 384\nend\n"),
            ("PokeBattle_Battler", "class PokeBattle_Battler; end"),
            ("PScreen_Bag", "class PokemonBag_Scene; end"),
            ("Main", "Graphics.frame_rate = 60\n")
        ])
        let detected = try EngineDetector.detectGame(at: root)
        let profile = GameAutoProfiler.profile(detected)
        XCTAssertEqual(profile.essentials?.version, "21.1")
        XCTAssertEqual(profile.rubyVersion, .ruby30)
        XCTAssertEqual(profile.rubyConfidence, .high)
        XCTAssertTrue(profile.needsLegacySyntax, "Inferred Ruby 3 parses 1.8-era code leniently")
        XCTAssertEqual(profile.logicalScreenSize, ScreenSize(width: 512, height: 384))
        XCTAssertEqual(profile.gameFrameRate, 60)
        let recipe = try GamePreparationResolver.resolve(detected: detected, rootURL: root)
        XCTAssertNil(recipe.knownProfile)
        XCTAssertEqual(recipe.rubyVersion, .ruby30)
        let plan = GameLaunchPlan(recipe: recipe, autoProfile: profile)
        XCTAssertEqual(plan.tier, .essentials)
        XCTAssertEqual(plan.engineProfileIdentifier, "generic_essentials_ruby30_v1")
        XCTAssertTrue(plan.usesLegacySyntax)
        XCTAssertEqual(plan.logicalScreenSize, ScreenSize(width: 512, height: 384))
    }

    func testClassicEssentialsStaysOnRuby18AndIgnoresCommentedConstants() throws {
        let root = workspace.appendingPathComponent("Fangame v17", isDirectory: true)
        try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [
            ("Settings", "#DEFAULTSCREENWIDTH = 999\r\nDEFAULTSCREENWIDTH   = 512\r\nDEFAULTSCREENHEIGHT  = 384\r\nESSENTIALSVERSION = \"17.2\"\r\n"),
            ("PokeBattle_Battle", "class PokeBattle_Battle; end"),
            ("PokemonSystem", "class PokemonSystem; end"),
            ("PField_Field", "def pbStartOver; end")
        ])
        let detected = try EngineDetector.detectGame(at: root)
        let profile = GameAutoProfiler.profile(detected)
        XCTAssertEqual(profile.essentials?.majorVersion, 17)
        XCTAssertEqual(profile.rubyVersion, .ruby18)
        XCTAssertFalse(profile.needsLegacySyntax)
        XCTAssertEqual(profile.logicalScreenSize, ScreenSize(width: 512, height: 384))
        let plan = GameLaunchPlan(recipe: try GamePreparationResolver.resolve(detected: detected, rootURL: root),
                                  autoProfile: profile)
        XCTAssertEqual(plan.engineProfileIdentifier, "generic_essentials_ruby18_v1")
    }

    func testPlainXPGameUsesCoreTierAndEngineDefaults() throws {
        let root = workspace.appendingPathComponent("Plain XP", isDirectory: true)
        try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [
            ("Scene_Title", "class Scene_Title\n  def main; end\nend\n"),
            ("Main", "begin\n  $scene = Scene_Title.new\nend\n")
        ])
        let detected = try EngineDetector.detectGame(at: root)
        let profile = GameAutoProfiler.profile(detected)
        XCTAssertNil(profile.essentials)
        XCTAssertEqual(profile.rubyVersion, .ruby18)
        let plan = GameLaunchPlan(recipe: try GamePreparationResolver.resolve(detected: detected, rootURL: root),
                                  autoProfile: profile)
        XCTAssertEqual(plan.tier, .core)
        XCTAssertEqual(plan.engineProfileIdentifier, "generic_xp_ruby18_v1")
        XCTAssertEqual(plan.logicalScreenSize, ScreenSize(width: 640, height: 480))
    }

    func testMKXPConfigMarksAGameAsBuiltForRuby3() throws {
        let root = workspace.appendingPathComponent("mkxp ready", isDirectory: true)
        try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [("Main", "p 1")], extraFiles: [
            "mkxp.json": Data("{\n  // comment\n  \"defScreenW\": 640, \"defScreenH\": 480\n}".utf8)
        ])
        let profile = GameAutoProfiler.profile(try EngineDetector.detectGame(at: root))
        XCTAssertEqual(profile.rubyVersion, .ruby30)
        XCTAssertEqual(profile.logicalScreenSize, ScreenSize(width: 640, height: 480))
    }

    func testMKXPZExecutableWithRuby18KeepsItsRuby() throws {
        let root = workspace.appendingPathComponent("mkxp legacy ruby", isDirectory: true)
        // The Ruby library path straddles the first 4 MiB read.
        let executable = Data("MZ mkxp-z".utf8) + Data(count: 4 * 1_048_576 - 15)
            + Data("/lib/ruby/1.8/i386-mingw32".utf8)
        try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [("Main", "p 1")], extraFiles: [
            "mkxp.json": Data("{}".utf8), "Game.exe": executable
        ])
        let detected = try EngineDetector.detectGame(at: root)
        let profile = GameAutoProfiler.profile(detected)
        XCTAssertEqual(profile.rubyVersion, .ruby18)
        XCTAssertEqual(profile.executableRuby, .ruby18)
        XCTAssertFalse(profile.needsLegacySyntax)
        let recipe = try GamePreparationResolver.resolve(detected: detected, rootURL: root)
        XCTAssertEqual(recipe, GameRuntimeRecipe(genericXP: .ruby18))
        // A switch stored while FGplay ran these games on Ruby 3 led to 1.8.
        let plan = GameLaunchPlan(recipe: recipe, autoProfile: profile, adjustments: .switchRuby)
        XCTAssertEqual(plan.rubyVersion, .ruby18)
        XCTAssertEqual(plan.adjustments, [])
        XCTAssertNil(GameLaunchFailureClassifier.advice(for: "SyntaxError", plan: plan, reachedFirstFrame: false))
    }

    /// Ruby 1.8 gives every object an `id`; later Rubies do not, and a modern
    /// game asks for it to tell a data entry from its identifier.
    func testOnlyAGameWhoseOwnRubyIs18KeepsObjectID() throws {
        let old = Data("MZ mkxp-z /lib/ruby/1.8/i386-mingw32".utf8)
        let middle = Data("MZ mkxp-z /lib/ruby/1.9.1/i386-mingw32".utf8)
        let plain = Data("MZ mkxp-z".utf8)
        let library = "x64-msvcrt-ruby310.dll"
        let v21 = ("Settings", "module Essentials\n  VERSION = \"21.1\"\nend")
        let v17 = ("Settings", "ESSENTIALSVERSION = \"17.2\"")
        let cases: [(name: String, script: (String, String), files: [String: Data], keepsID: Bool)] = [
            ("rgss", ("Main", "p 1"), [:], true),
            ("essentials 17", v17, ["mkxp.json": Data("{}".utf8)], true),
            ("bundled ruby 3", ("Main", "p 1"), [library: Data(), "Game.exe": plain], false),
            ("essentials 21 alone", v21, [:], false),
            ("mkxp-z 1.8", ("Main", "p 1"), ["Game.exe": old], true),
            ("mkxp-z 1.8 beside a ruby 3 library", ("Main", "p 1"), [library: Data(), "Game.exe": old], true),
            ("mkxp-z 1.9", ("Main", "p 1"), ["Game.exe": middle], false),
            ("mkxp-z of unknown ruby", ("Main", "p 1"), ["Game.exe": plain], true)
        ]
        for item in cases {
            let root = workspace.appendingPathComponent(item.name, isDirectory: true)
            try RGSSFixtureBuilder.makeGame(at: root, ini: xpINI, scripts: [item.script], extraFiles: item.files)
            let detected = try EngineDetector.detectGame(at: root)
            let plan = GameLaunchPlan(recipe: try GamePreparationResolver.resolve(detected: detected, rootURL: root),
                                      autoProfile: GameAutoProfiler.profile(detected))
            XCTAssertEqual(plan.objectsHaveID, item.keepsID, item.name)
            XCTAssertTrue(plan.launchFlagsFileContents.contains("objectID=\(item.keepsID ? 1 : 0)\n"), item.name)
        }
        let unread = GameLaunchPlan(recipe: GameRuntimeRecipe(.pokemonTitan), autoProfile: nil)
        XCTAssertTrue(unread.launchFlagsFileContents.contains("objectID=1\n"))
    }

    /// Golden guard: automatic preparation must never change a known game.
    func testKnownProfilesKeepTheirExactLaunchSettings() {
        let modernEssentials = GameAutoProfile.syntheticForTests(essentialsVersion: "21.1", ruby: .ruby30)
        let joiPlayWarning = GameAutoProfile.syntheticForTests(
            essentialsVersion: "18.1", ruby: .ruby18, warnsOnJoiPlay: true)
        for profile in CertifiedXPGameProfile.allCases {
            let recipe = GameRuntimeRecipe(profile)
            for autoProfile in [nil, modernEssentials, joiPlayWarning] {
                let plan = GameLaunchPlan(recipe: recipe, autoProfile: autoProfile, adjustments: .all)
                XCTAssertEqual(plan.tier, .knownProfile, profile.rawValue)
                XCTAssertEqual(plan.engineProfileIdentifier, recipe.identifier, profile.rawValue)
                XCTAssertEqual(plan.rubyVersion, profile.rubyVersion, profile.rawValue)
                XCTAssertEqual(plan.usesLegacySyntax, profile == .pokemonZ, profile.rawValue)
                XCTAssertEqual(plan.logicalScreenSize, profile.screenSize, profile.rawValue)
                XCTAssertEqual(plan.adjustments, [.tolerateMissingFiles], profile.rawValue)
                XCTAssertEqual(plan.effectiveRecipe, recipe, profile.rawValue)
                XCTAssertTrue(plan.joiPlayCompatibility, profile.rawValue)
            }
        }
    }

    func testAdjustmentsSwitchRubyAndEssentialsIndependently() {
        let essentials = GameAutoProfile.syntheticForTests(essentialsVersion: "17.2", ruby: .ruby18)
        let recipe = GameRuntimeRecipe(genericXP: .ruby18)
        let switched = GameLaunchPlan(recipe: recipe, autoProfile: essentials, adjustments: .switchRuby)
        XCTAssertEqual(switched.rubyVersion, .ruby30)
        XCTAssertTrue(switched.usesLegacySyntax)
        XCTAssertEqual(switched.tier, .essentials)
        XCTAssertEqual(switched.effectiveRecipe, GameRuntimeRecipe(genericXP: .ruby30))
        let toggled = GameLaunchPlan(recipe: recipe, autoProfile: essentials, adjustments: .toggleEssentials)
        XCTAssertEqual(toggled.rubyVersion, .ruby18)
        XCTAssertEqual(toggled.tier, .core)
        XCTAssertEqual(toggled.engineProfileIdentifier, "generic_xp_ruby18_v1")
    }

    func testFailureClassifierChoosesTheNextCorrection() {
        let essentials = GameAutoProfile.syntheticForTests(essentialsVersion: nil, ruby: .ruby18)
        let plan = GameLaunchPlan(recipe: GameRuntimeRecipe(genericXP: .ruby18), autoProfile: essentials)
        let syntax = GameLaunchFailureClassifier.advice(
            for: "Script 'Utilities' line 12: SyntaxError occurred.", plan: plan, reachedFirstFrame: true)
        XCTAssertEqual(syntax?.next, .switchRuby)
        let afterSwitch = GameLaunchPlan(recipe: plan.recipe, autoProfile: essentials, adjustments: .switchRuby)
        let adapter = GameLaunchFailureClassifier.advice(
            for: "NoMethodError: undefined method `poke_width' for nil", plan: afterSwitch, reachedFirstFrame: true)
        XCTAssertEqual(adapter?.next, [.switchRuby, .toggleEssentials])
        XCTAssertNil(GameLaunchFailureClassifier.advice(
            for: "NoMethodError: undefined method `foo'", plan: afterSwitch, reachedFirstFrame: true))
        let known = GameLaunchPlan(recipe: GameRuntimeRecipe(.pokemonTitan), autoProfile: nil)
        XCTAssertNil(GameLaunchFailureClassifier.advice(
            for: "SyntaxError", plan: known, reachedFirstFrame: false))
    }

    func testTheWrongRubyIsNotKeptForGood() {
        let modern = GameAutoProfile.syntheticForTests(essentialsVersion: "19.1", ruby: .ruby30)
        let recipe = GameRuntimeRecipe(genericXP: .ruby30)
        let switched = GameLaunchPlan(recipe: recipe, autoProfile: modern, adjustments: [.switchRuby, .tolerateMissingFiles])
        XCTAssertEqual(switched.rubyVersion, .ruby18)
        let error = "Script 'Intl_Messages' line 1004: SyntaxError occurred."
        XCTAssertNil(GameLaunchFailureClassifier.advice(for: error, plan: switched, reachedFirstFrame: false))
        let undone = GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
            after: error, plan: switched, reachedFirstFrame: false)
        XCTAssertEqual(undone, [.tolerateMissingFiles, .otherRubyFailed])
        // The game is back on its own Ruby and the switch is not suggested again.
        let back = GameLaunchPlan(recipe: recipe, autoProfile: modern, adjustments: undone ?? [])
        XCTAssertEqual(back.rubyVersion, .ruby30)
        for message in [error, "RuntimeError: algo raro"] {
            XCTAssertNil(GameLaunchFailureClassifier.advice(for: message, plan: back, reachedFirstFrame: false))
            XCTAssertNil(GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
                after: message, plan: back, reachedFirstFrame: false))
        }
        // An error once the game runs says nothing against the Ruby that runs it.
        XCTAssertNil(GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
            after: error, plan: switched, reachedFirstFrame: true))
        XCTAssertNil(GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
            after: "NoMethodError: undefined method `foo'", plan: switched, reachedFirstFrame: false))
    }

    func testAnUpdatedGameMayTryTheOtherRubyAgain() throws {
        let suite = "fgplay-updated-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let game = UUID()
        GameLaunchAdjustmentStore.setAdjustments([.tolerateMissingFiles, .otherRubyFailed], for: game, defaults: defaults)
        GameLaunchAdjustmentStore.gameWasUpdated(game, defaults: defaults)
        XCTAssertEqual(GameLaunchAdjustmentStore.adjustments(for: game, defaults: defaults), .tolerateMissingFiles)
        // A switch that made the game start stays.
        GameLaunchAdjustmentStore.setAdjustments(.switchRuby, for: game, defaults: defaults)
        GameLaunchAdjustmentStore.gameWasUpdated(game, defaults: defaults)
        XCTAssertEqual(GameLaunchAdjustmentStore.adjustments(for: game, defaults: defaults), .switchRuby)
    }

    func testMissingFilesSuggestTheRTPInsteadOfARetry() throws {
        let rtpRoot = workspace.appendingPathComponent("RTP", isDirectory: true)
        let library = RTPLibrary(rootURL: rtpRoot)
        let profile = GameAutoProfile(engine: .rgssVXAce, scriptSectionCount: 1, scriptsReadable: true,
                                      essentials: nil, rubyVersion: .ruby19, rubyConfidence: .medium,
                                      rubyReasons: [], needsLegacySyntax: false, logicalScreenSize: nil,
                                      gameFrameRate: nil, win32Calls: [], largestTilesetHeight: nil,
                                      declaredRTPs: ["RPGVXAce"], referencesJoiPlay: false,
                                      warnsOnJoiPlay: false, inputSymbols: [])
        let plan = GameLaunchPlan(recipe: GameRuntimeRecipe(genericXP: .ruby19), autoProfile: profile,
                                  rtpLibrary: library)
        XCTAssertEqual(plan.missingRTPs, [.vxAce])
        XCTAssertEqual(plan.logicalScreenSize, ScreenSize(width: 544, height: 416))
        XCTAssertNil(plan.engineConfigOverlay)
        let error = "Script 'Main' line 3: Errno::ENOENT occurred."
        XCTAssertNil(GameLaunchFailureClassifier.advice(for: error, plan: plan, reachedFirstFrame: false),
                     "A missing RTP is not fixed by retrying")
        XCTAssertNotNil(GameLaunchFailureClassifier.missingRTPHint(for: error, plan: plan))
        // Without an RTP to blame, the game may continue without the file.
        let plain = GameLaunchPlan(recipe: GameRuntimeRecipe(.pokemonTitan), autoProfile: nil)
        let tolerant = GameLaunchFailureClassifier.advice(for: error, plan: plain, reachedFirstFrame: true)
        XCTAssertEqual(tolerant?.next, .tolerateMissingFiles)
        let applied = GameLaunchPlan(recipe: plain.recipe, autoProfile: nil, adjustments: .tolerateMissingFiles)
        XCTAssertTrue(applied.launchFlagsFileContents.contains("tolerantAssets=1"))
        XCTAssertEqual(applied.engineProfileIdentifier, "pokemon_titan")
        XCTAssertNil(GameLaunchFailureClassifier.advice(for: error, plan: applied, reachedFirstFrame: true))

        // A recognisable RTP folder is imported and handed to the engine.
        let source = workspace.appendingPathComponent("Downloaded RTP/RPGVXAce", isDirectory: true)
        for file in ["Graphics/System/Window.png", "Graphics/Characters/Actor1.png", "Audio/BGM/Battle1.ogg"] {
            let url = source.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        XCTAssertEqual(try library.importRTP(from: source.deletingLastPathComponent()), .vxAce)
        let ready = GameLaunchPlan(recipe: plan.recipe, autoProfile: profile, rtpLibrary: library)
        XCTAssertEqual(ready.missingRTPs, [])
        XCTAssertEqual(ready.rtpPaths, [library.url(for: .vxAce)])
        let overlay = try XCTUnwrap(ready.engineConfigOverlay)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: overlay) as? [String: [String]])
        XCTAssertEqual(json["RTP"], [library.url(for: .vxAce).path(percentEncoded: false)])
        XCTAssertNil(GameLaunchFailureClassifier.missingRTPHint(for: error, plan: ready))
        XCTAssertThrowsError(try library.importRTP(from: workspace.appendingPathComponent("Downloaded RTP/RPGVXAce/Audio")))
    }

    func testGenericGamesGetAStablePerTitleCloudNamespace() {
        let generic = GameRuntimeRecipe(genericXP: .ruby18)
        XCTAssertEqual(generic.cloudSaveIdentifier(gameTitle: "Pokémon Cristal Edición"), "auto:pokemoncristaledicion")
        XCTAssertEqual(generic.cloudSaveIdentifier(gameTitle: "POKEMON cristal  edicion!"), "auto:pokemoncristaledicion")
        XCTAssertNotEqual(generic.cloudSaveIdentifier(gameTitle: "Otra aventura"),
                          generic.cloudSaveIdentifier(gameTitle: "Pokémon Cristal Edición"))
        XCTAssertNil(generic.cloudSaveIdentifier(gameTitle: "!!!"))
        XCTAssertEqual(GameRuntimeRecipe(.pokemonTitan).cloudSaveIdentifier(gameTitle: "Anything"),
                       "certified:pokemon_titan")
    }

    func testDetectionIgnoresTheCaseOfWindowsPaths() throws {
        let root = workspace.appendingPathComponent("Lowercase Data", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data"), withIntermediateDirectories: true)
        try Data(xpINI.utf8).write(to: root.appendingPathComponent("Game.ini"))
        try RGSSFixtureBuilder.scriptsArchive([("Main", "p 1")])
            .write(to: root.appendingPathComponent("data/scripts.rxdata"))
        XCTAssertNotNil(EngineDetector.resolveCaseInsensitively("Data/Scripts.rxdata", in: root))
        let detected = try EngineDetector.detectGame(at: root)
        XCTAssertEqual(detected.engine, .rgssXP)
        XCTAssertEqual(GameAutoProfiler.profile(detected).scriptSectionCount, 1)
    }

    func testAdjustmentStoreRoundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FGplay-AdjustmentStore-\(UUID().uuidString)"))
        let game = UUID()
        XCTAssertEqual(GameLaunchAdjustmentStore.adjustments(for: game, defaults: defaults), [])
        GameLaunchAdjustmentStore.setAdjustments(.all, for: game, defaults: defaults)
        XCTAssertEqual(GameLaunchAdjustmentStore.adjustments(for: game, defaults: defaults), .all)
        GameLaunchAdjustmentStore.setAdjustments([], for: game, defaults: defaults)
        XCTAssertEqual(GameLaunchAdjustmentStore.adjustments(for: game, defaults: defaults), [])
    }
}
