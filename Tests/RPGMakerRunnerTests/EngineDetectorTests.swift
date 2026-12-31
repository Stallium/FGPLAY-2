import CompatibilityKit
import CryptoKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
import XCTest
#if os(macOS)
import Darwin
#endif

final class EngineDetectorTests: XCTestCase {
    func testCertifiedAudioPatchRemovesOnlyValidatedID3v2Envelope() {
        var tagged = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00])
        // Sync-safe payload length: four bytes.
        tagged.append(contentsOf: [0x00, 0x00, 0x00, 0x04])
        tagged.append(contentsOf: [0x54, 0x45, 0x53, 0x54])
        let mpegFrames = Data([0xFF, 0xFB, 0x90, 0x64, 0x01])
        tagged.append(mpegFrames)

        XCTAssertEqual(RGSSRuntimeSession.stripID3v2Tag(from: tagged), mpegFrames)
        XCTAssertNil(RGSSRuntimeSession.stripID3v2Tag(from: mpegFrames))

        var invalidSyncSafe = tagged
        invalidSyncSafe[6] = 0x80
        XCTAssertNil(RGSSRuntimeSession.stripID3v2Tag(from: invalidSyncSafe))
    }

    func testGeneratedScriptCheckIsSkippedOnAMacWithoutRuby() {
        let broken = "def broken(\n"
        XCTAssertNoThrow(try PokemonCompatibilityScriptLibrary.validateRubyScriptSyntax(
            script: broken, named: "broken.rb", validatorURL: nil
        ))
        let missingRuby = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-ruby-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("ruby", isDirectory: false)
        XCTAssertNoThrow(try PokemonCompatibilityScriptLibrary.validateRubyScriptSyntax(
            script: broken, named: "broken.rb", validatorURL: missingRuby
        ))
    }

    func testGeneratedScriptCheckWithRubyRejectsBrokenScriptsAndSurvivesManyWarnings() throws {
        let ruby = try bundledRubyValidator(for: .ruby30)
        XCTAssertThrowsError(try PokemonCompatibilityScriptLibrary.validateRubyScriptSyntax(
            script: "def broken(\n", named: "broken.rb", validatorURL: ruby
        ))

        // 5,000 "assigned but unused variable" warnings: far more than a pipe
        // buffer holds, which used to block ruby and the launch forever.
        let noisy = (0..<5_000)
            .map { "def noisy_\($0); unused_\($0) = 1; end" }
            .joined(separator: "\n")
        let finished = expectation(description: "ruby -wc returns")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try PokemonCompatibilityScriptLibrary.validateRubyScriptSyntax(
                    script: noisy, named: "noisy.rb", validatorURL: ruby
                )
            } catch {
                XCTFail("ruby -wc rejected a valid script: \(error)")
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 60)
    }

    func testDetectsRMMZProjects() throws {
        let directory = try temporaryGame(named: "MZGame")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("js"), withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("js/rmmz_core.js").path(percentEncoded: false), contents: Data())

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.engine, .rmmz)
        XCTAssertEqual(detected.runtimeKind, .html)
    }

    func testDetectsRGSSAceProjects() throws {
        let directory = try temporaryGame(named: "AceGame")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rvdata2").path(percentEncoded: false), contents: Data())

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.engine, .rgssVXAce)
        XCTAssertEqual(detected.runtimeKind, .rgss)
    }

    func testDetectsPokemonEssentialsByPBSDirectory() throws {
        let directory = try temporaryGame(named: "Proyecto Fluido")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("PBS"), withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rxdata").path(percentEncoded: false), contents: Data())

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.engine, .rgssXP)
        XCTAssertTrue(detected.pokemonEssentialsLikely)
    }

    func testDetectsModernXPProjectsAndRecommendsRuby30() throws {
        let directory = try temporaryGame(named: "Pokemon Modern")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rxdata").path(percentEncoded: false), contents: Data())

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.engine, .rgssXP)
        XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
        XCTAssertEqual(detected.bundledRubyVersion, "3.3.0")
        XCTAssertEqual(detected.bundledRubyLibraryURL?.lastPathComponent, "Ruby Library 3.3.0")
        XCTAssertTrue(detected.runtimeRecommendationReason?.contains("Ruby Library 3.3.0") == true)
    }

    func testDetectsUraniumThroughAlternateINIAndValidatedRGSSAD() throws {
        let directory = try temporaryGame(named: "Pokemon Uranium 132")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Uranium
        """.write(to: directory.appendingPathComponent("Uranium.ini"), atomically: true, encoding: .utf8)
        try writeRGSSADVersionOne(
            entries: [("Data/Scripts.rxdata", Data("scripts".utf8))],
            to: directory.appendingPathComponent("Uranium.rgssad")
        )
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("Graphics", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("Audio", isDirectory: true),
            withIntermediateDirectories: true
        )

        let detected = try EngineDetector.detectGame(at: directory)

        XCTAssertEqual(detected.engine, .rgssXP)
        XCTAssertEqual(detected.title, "Pokemon Uranium")
        XCTAssertEqual(detected.projectDescriptor?.logicalExecutableName, "Uranium")
        XCTAssertEqual(detected.projectDescriptor?.encryptedArchiveVersion, 1)
        XCTAssertTrue(CertifiedXPGameProfile.pokemonUranium.matches(
            detected: detected,
            rootURL: directory
        ))
    }

    func testRejectsEncryptedProjectWhenArchiveDoesNotContainScripts() throws {
        let directory = try temporaryGame(named: "Pokemon Broken Archive")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        """.write(to: directory.appendingPathComponent("Broken.ini"), atomically: true, encoding: .utf8)
        try writeRGSSADVersionOne(
            entries: [("Data/Actors.rxdata", Data("actors".utf8))],
            to: directory.appendingPathComponent("Broken.rgssad")
        )

        XCTAssertThrowsError(try EngineDetector.detectGame(at: directory))
    }

    func testDetectsRejuvenationRuby31OverlayLayout() throws {
        let directory = try temporaryGame(named: "Rejuvenation-14.0-windows")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Pokemon Rejuvenation")
        for folder in ["Scripts", "patch"] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent("x64-msvcrt-ruby310.dll").path,
            contents: Data("ruby-3.1".utf8)
        )
        try "{\"defScreenW\":512,\"defScreenH\":384}".write(
            to: directory.appendingPathComponent("mkxp.json"),
            atomically: true,
            encoding: .utf8
        )

        let detected = try EngineDetector.detectGame(at: directory)

        XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
        XCTAssertEqual(detected.bundledRubyVersion, "3.1")
        XCTAssertTrue(CertifiedXPGameProfile.pokemonRejuvenation.matches(
            detected: detected,
            rootURL: directory
        ))
    }

    func testPokemonRejuvenationUsesNativeAppleTTSAndOfflineVersionComparator() async throws {
        let directory = try temporaryGame(named: "Rejuvenation-14.0-windows")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Pokemon Rejuvenation")
        for folder in ["Scripts", "patch"] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        try "{\"defScreenW\":512,\"defScreenH\":384}".write(
            to: directory.appendingPathComponent("mkxp.json"),
            atomically: true,
            encoding: .utf8
        )
        try Data("ruby-3.1".utf8).write(
            to: directory.appendingPathComponent("x64-msvcrt-ruby310.dll")
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30
        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Rejuvenation",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_POLICY"], "certified_offline")
        let nativeTTSURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_rejuvenation_native_tts_preload.rb"
            })
        )
        let nativeTTS = try readSourceText(at: nativeTTSURL)
        XCTAssertTrue(nativeTTS.contains("pokemon_rejuvenation_native_tts_v1"))
        XCTAssertTrue(nativeTTS.contains("System.speak(message.to_s, !!interrupt)"))
        XCTAssertTrue(nativeTTS.contains("System.stop_speaking"))
        XCTAssertFalse(nativeTTS.contains("Kernel.system"))
        XCTAssertFalse(nativeTTS.contains("Process.spawn"))
        XCTAssertFalse(nativeTTS.contains("IO.popen"))
        try assertRubySyntaxOK(
            fileURL: nativeTTSURL,
            validatorURL: bundledRubyValidator(for: .ruby30)
        )

        let offlineVersionURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_rejuvenation_offline_version_preload.rb"
            })
        )
        let offlineVersion = try readSourceText(at: offlineVersionURL)
        XCTAssertTrue(offlineVersion.contains("pokemon_rejuvenation_offline_version_v1"))
        XCTAssertTrue(offlineVersion.contains("$LOADED_FEATURES << \"rubygems.rb\""))
        XCTAssertFalse(offlineVersion.contains("require \"rbconfig\""))
        XCTAssertFalse(offlineVersion.contains("x64-mingw32"))
        XCTAssertFalse(offlineVersion.contains("Kernel.system"))
        XCTAssertFalse(offlineVersion.contains("Process.spawn"))
        XCTAssertFalse(offlineVersion.contains("IO.popen"))
        try assertRubySyntaxOK(
            fileURL: offlineVersionURL,
            validatorURL: bundledRubyValidator(for: .ruby30)
        )

        let validator = Process()
        let output = Pipe()
        validator.executableURL = try bundledRubyValidator(for: .ruby30)
        validator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_rejuvenation"
            module System
              @calls = []
              class << self
                attr_reader :calls
                def speak(message, interrupt); @calls << [:speak, message, interrupt]; true; end
                def stop_speaking; @calls << [:stop]; true; end
              end
            end
            load ARGV[0]
            raise "native TTS preload missing" unless defined?(POKEMON_REJUVENATION_NATIVE_TTS_V1)
            class CommandTextToSpeech
              def initialize(*args); raise "command TTS initialized"; end
            end
            class MacOSTextToSpeech < CommandTextToSpeech
              def self.isSupported?; raise "defaults probe executed"; end
              def initialize; raise "say command initialized"; end
              def speak(*args); raise "command TTS speak executed"; end
              def clear; raise "command TTS clear executed"; end
            end
            raise "Apple TTS was not selected" unless MacOSTextToSpeech.isSupported?
            tts = MacOSTextToSpeech.new
            tts.speak("hola", true)
            tts.clear
            expected = [[:speak, "hola", true], [:stop]]
            raise "native TTS calls changed: #{System.calls.inspect}" unless System.calls == expected
            """,
            nativeTTSURL.path,
        ]
        validator.standardOutput = output
        validator.standardError = output
        try validator.run()
        validator.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(validator.terminationStatus, 0, diagnostic)

        let versionValidator = Process()
        let versionOutput = Pipe()
        versionValidator.executableURL = try bundledRubyValidator(for: .ruby30)
        versionValidator.arguments = [
            "--disable-gems",
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_rejuvenation"
            load ARGV[0]
            raise "offline version preload missing" unless defined?(POKEMON_REJUVENATION_OFFLINE_VERSION_V1)
            raise "valid release rejected" unless Gem::Version.correct?("14.0.0")
            raise "valid prerelease rejected" unless Gem::Version.correct?("14.0.0-alpha.10")
            raise "invalid version accepted" if Gem::Version.correct?("not a version")
            raise "trailing zero comparison changed" unless Gem::Version.new("14.0") == Gem::Version.new("14.0.0")
            raise "prerelease order changed" unless Gem::Version.new("14.0.0-alpha.2") < Gem::Version.new("14.0.0-alpha.10")
            raise "release order changed" unless Gem::Version.new("14.0.0-alpha.10") < Gem::Version.new("14.0.0")
            raise "major order changed" unless Gem::Version.new("13.9.9") < Gem::Version.new("14.0.0")
            raise "rubygems bootstrap was not satisfied" unless require("rubygems") == false
            raise "rbconfig was unexpectedly loaded" if $LOADED_FEATURES.any? { |feature| feature.end_with?("/rbconfig.rb") }
            """,
            offlineVersionURL.path,
        ]
        versionValidator.standardOutput = versionOutput
        versionValidator.standardError = versionOutput
        try versionValidator.run()
        versionValidator.waitUntilExit()
        let versionDiagnostic = String(
            data: versionOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(versionValidator.terminationStatus, 0, versionDiagnostic)
    }

    func testDetectsNovaRealideaAndRelictWithValidatedRubyDLLs() throws {
        let fixtures: [(CertifiedXPGameProfile, String, String)] = [
            (.pokemonNova, "Nova", "x64-msvcrt-ruby310.dll"),
            (.pokemonRealidea, "Realidea System", "x64-msvcrt-ruby300.dll"),
            (.pokemonRelict, "Relict", "x64-msvcrt-ruby310.dll")
        ]

        for (profile, title, rubyDLL) in fixtures {
            let directory = try temporaryGame(named: title)
            defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
            try makeXPProject(at: directory, title: title)
            for relativePath in profile.compatibilityPreset.requiredFiles where relativePath != "Game.ini" {
                let url = directory.appendingPathComponent(relativePath, isDirectory: false)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    try Data("fixture".utf8).write(to: url)
                }
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(rubyDLL).path))

            let detected = try EngineDetector.detectGame(at: directory)
            XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
            XCTAssertEqual(detected.bundledRubyVersion, rubyDLL.contains("300") ? "3.0" : "3.1")
            XCTAssertTrue(profile.matches(detected: detected, rootURL: directory), profile.displayName)

            try FileManager.default.removeItem(at: directory.appendingPathComponent(rubyDLL))
            let incomplete = try EngineDetector.detectGame(at: directory)
            XCTAssertFalse(profile.matches(detected: incomplete, rootURL: directory))
        }
    }

    func testSealedNovaLaunchRebasesBundledRubyLoadpathIntoPrivateLease() async throws {
        let profile = CertifiedXPGameProfile.pokemonNova
        let directory = try temporaryGame(named: "Nova")
        defer {
            try? FileManager.default.removeItem(
                at: directory.deletingLastPathComponent()
            )
        }
        try makeXPProject(at: directory, title: "Nova")
        for relativePath in profile.compatibilityPreset.requiredFiles
            where relativePath != "Game.ini" {
            let url = directory.appendingPathComponent(
                relativePath,
                isDirectory: false
            )
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(
                atPath: url.path(percentEncoded: false)
            ) {
                try Data("fixture".utf8).write(to: url)
            }
        }
        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Nova",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: "3.1",
            recommendedRubyVersion: .ruby30,
            runtimeRecommendationReason:
                "Fixture Nova con Ruby 3.1 embebido.",
            compatibilityProfile:
                .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(
                URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent(
                        "save-\(UUID().uuidString)",
                        isDirectory: true
                    )
            )
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: [
                "RPGMR_CERTIFICATION_STRICT": "1"
            ]
        )
        let configData = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: configData
            ) as? [String: Any]
        )
        let loadpaths = try XCTUnwrap(
            config["rubyLoadpath"] as? [String]
        )
        let privateGameRoot = try XCTUnwrap(
            prepared.environment[
                "RPGMR_CONTENT_LEASE_GAME_ROOT"
            ]
        )

        XCTAssertEqual(
            loadpaths.map {
                URL(
                    fileURLWithPath: $0,
                    isDirectory: true
                ).standardizedFileURL
            },
            [
                URL(
                    fileURLWithPath: privateGameRoot,
                    isDirectory: true
                ).standardizedFileURL,
                try XCTUnwrap(PokemonCompatibilityScriptLibrary.sharedRubyConfigurationDirectory)
                    .standardizedFileURL
            ]
        )
        XCTAssertFalse(
            loadpaths.contains(
                directory.path(percentEncoded: false)
            )
        )
        XCTAssertTrue(
            GameContentExecutionLease.validateMaterializedLease(
                at: prepared.workingDirectory.appendingPathComponent(
                    "content-lease",
                    isDirectory: true
                ),
                trustedParentURL: prepared.workingDirectory,
                expectedIdentityDigest: try XCTUnwrap(
                    prepared.environment[
                        "RPGMR_CONTENT_LEASE_FINGERPRINT"
                    ]
                )
            )
        )
    }

    func testReminiscenciaRejectsANameOnlyOrAlteredV23Distribution() throws {
        let profile = CertifiedXPGameProfile.pokemonReminiscencia
        let directory = try temporaryGame(named: "ReminiscenciaV2_3")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Reminiscencia")
        for relativePath in profile.compatibilityPreset.requiredFiles where relativePath != "Game.ini" {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try Data("not-the-certified-v2.3-file".utf8).write(to: url)
            }
        }

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
        XCTAssertFalse(profile.matches(detected: detected, rootURL: directory))
    }

    func testPokemonRealideaRestoresThreadCriticalForRuby30() async throws {
        let directory = try temporaryGame(named: "Realidea System")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Realidea System")
        for relativePath in CertifiedXPGameProfile.pokemonRealidea.compatibilityPreset.requiredFiles
        where relativePath != "Game.ini" {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try Data("fixture".utf8).write(to: url)
            }
        }

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30
        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Realidea System",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        let compatURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_realidea_native_compat_preload.rb"
            })
        )
        let compat = try readSourceText(at: compatURL)
        XCTAssertTrue(compat.contains("pokemon_realidea_thread_critical_v1"))
        XCTAssertTrue(compat.contains("attr_accessor :critical"))
        try assertRubySyntaxOK(
            fileURL: compatURL,
            validatorURL: bundledRubyValidator(for: .ruby30)
        )

        let validator = Process()
        let output = Pipe()
        validator.executableURL = try bundledRubyValidator(for: .ruby30)
        validator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_realidea"
            load ARGV[0]
            raise "Thread.critical reader missing" unless Thread.respond_to?(:critical)
            raise "Thread.critical writer missing" unless Thread.respond_to?(:critical=)
            raise "Thread.critical default changed" unless Thread.critical == false
            Thread.critical = true
            raise "Thread.critical assignment failed" unless Thread.critical == true
            Thread.critical = false
            """,
            compatURL.path,
        ]
        validator.standardOutput = output
        validator.standardError = output
        try validator.run()
        validator.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(validator.terminationStatus, 0, diagnostic)

        let procReturnURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_realidea_legacy_proc_return_postload.rb"
            })
        )
        let procReturn = try readSourceText(at: procReturnURL)
        XCTAssertTrue(procReturn.contains("realidea_legacy_proc_return_dispatch_v1"))
        XCTAssertTrue(procReturn.contains("error.reason == :return"))
        XCTAssertTrue(procReturn.contains("error.exit_value"))
        XCTAssertTrue(procReturn.contains("class Event"))
        XCTAssertTrue(procReturn.contains("class HandlerHash"))
        XCTAssertTrue(procReturn.contains("module EncounterModifier"))
        try validatePokemonRealideaLegacyProcReturnDispatch(at: procReturnURL)
    }

    func testPokemonRealideaByteReadSurvivesItsStringGetbyteMonkeyPatch() throws {
        let fixtureURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "realidea-byte-read-\(UUID().uuidString).bin",
            isDirectory: false
        )
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let validator = Process()
        let output = Pipe()
        validator.executableURL = try bundledRubyValidator(for: .ruby30)
        validator.arguments = [
            "-e",
            """
            class String
              alias getbyte []
            end
            File.binwrite(ARGV[0], "\\x01\\x02")
            File.open(ARGV[0], "rb") do |file|
              first = (file.read(1).unpack("C")[0] rescue 0)
              second = (file.read(1).unpack("C")[0] rescue 0)
              eof = (file.read(1).unpack("C")[0] rescue 0)
              raise "first byte changed: #{first.inspect}" unless first == 1
              raise "second byte changed: #{second.inspect}" unless second == 2
              raise "EOF fallback changed: #{eof.inspect}" unless eof == 0
            end
            """,
            fixtureURL.path,
        ]
        validator.standardOutput = output
        validator.standardError = output
        try validator.run()
        validator.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(validator.terminationStatus, 0, diagnostic)
    }

    func testPokemonRealideaRejectsUnverifiedMacHelperCapabilities() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "realidea-helper-capabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let executableURL = directory.appendingPathComponent("mkxp-z-arm64", isDirectory: false)
        let metadataURL = directory.appendingPathComponent("metadata.json", isDirectory: false)
        let capability = "realidea_audio_utilities_byte_read_v2"
        let executableData = Data("binary-prefix RPGMR_HELPER_CAPABILITY \(capability) binary-suffix".utf8)
        try executableData.write(to: executableURL)
        let executableSHA256 = SHA256.hash(data: executableData)
            .map { String(format: "%02x", $0) }
            .joined()

        func writeMetadata(
            capabilities: [String],
            sha256: String = executableSHA256,
            actualExecutable: String = executableURL.lastPathComponent
        ) throws {
            let object: [String: Any] = [
                "actualExecutable": actualExecutable,
                "executableSHA256": sha256,
                "capabilities": capabilities
            ]
            try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                .write(to: metadataURL)
        }

        try writeMetadata(capabilities: [capability])
        XCTAssertEqual(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            ),
            [capability]
        )

        try writeMetadata(
            capabilities: [capability],
            actualExecutable: "otro-helper"
        )
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )

        let unmarkedExecutableData = Data("binary-without-capability-marker".utf8)
        try unmarkedExecutableData.write(to: executableURL)
        let unmarkedSHA256 = SHA256.hash(data: unmarkedExecutableData)
            .map { String(format: "%02x", $0) }
            .joined()
        try writeMetadata(capabilities: [capability], sha256: unmarkedSHA256)
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )
        try executableData.write(to: executableURL)

        try writeMetadata(capabilities: [])
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )

        try writeMetadata(capabilities: [capability], sha256: String(repeating: "0", count: 64))
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )

        try Data("{malformed".utf8).write(to: metadataURL)
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )

        try FileManager.default.removeItem(at: metadataURL)
        XCTAssertThrowsError(
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: [capability]
            )
        )
    }

    func testRejectsArbitraryDLLNamesAsModernRubyProof() throws {
        let directory = try temporaryGame(named: "Ruby False Positive")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Ruby False Positive")
        for filename in ["ruby-helper.dll", "notruby310-extra.dll", "ruby31.dll", "ruby310.txt"] {
            try Data("not a runtime".utf8).write(to: directory.appendingPathComponent(filename))
        }

        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertNil(detected.bundledRubyVersion)
        XCTAssertNil(detected.recommendedRubyVersion)
    }

    func testRubyLibrarySelectionIsDeterministicAcrossCreationOrder() throws {
        let names = ["Ruby Library 3.3.0", "Ruby Library 3.0.0"]
        for order in [names, Array(names.reversed())] {
            let directory = try temporaryGame(named: "Unknown XP Ruby Order")
            defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
            try makeXPProject(at: directory, title: "Unknown XP Ruby Order")
            for name in order {
                try FileManager.default.createDirectory(at: directory.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            let detected = try EngineDetector.detectGame(at: directory)
            XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
            XCTAssertEqual(detected.bundledRubyVersion, "3.0.0")
            XCTAssertEqual(detected.bundledRubyLibraryURL?.lastPathComponent, "Ruby Library 3.0.0")
            XCTAssertNil(try GamePreparationResolver.resolve(detected: detected, rootURL: directory).knownProfile)
        }
    }

    func testConflictingRubyLibraryDialectsThrowWithoutGenericFallback() throws {
        let cases = [
            ["Ruby Library 1.8.7", "Ruby Library 1.9.3"],
            ["Ruby Library 1.8.7", "Ruby Library 3.1.0"],
            ["Ruby Library 1.9.3", "Ruby Library 3.1.0"],
            ["Ruby Library 1.8.7", "Ruby Library 1.9.3", "Ruby Library 3.1.0"]
        ]
        for names in cases {
            for order in [names, Array(names.reversed())] {
                let directory = try temporaryGame(named: "Unknown XP Conflicting Ruby")
                defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
                try makeXPProject(at: directory, title: "Unknown XP Conflicting Ruby")
                for name in order {
                    try FileManager.default.createDirectory(at: directory.appendingPathComponent(name), withIntermediateDirectories: true)
                }
                // Real detection feeds the resolver: nil must not produce XP18.
                XCTAssertThrowsError(try GamePreparationResolver.resolve(
                    detected: EngineDetector.detectGame(at: directory), rootURL: directory
                )) { error in
                    let diagnostic = error as NSError
                    XCTAssertEqual(diagnostic.domain, "EngineDetector")
                    XCTAssertEqual(diagnostic.code, 2)
                    XCTAssertEqual(diagnostic.userInfo["conflictingRubyHints"] as? [String], names.sorted())
                    XCTAssertTrue(diagnostic.localizedDescription.contains("incompatibles"))
                }
            }
        }
    }

    func testRubyDLLConflictCannotBeHiddenByDirectoryPrecedence() throws {
        let cases = [
            ["Ruby Library 1.9.3", "x64-msvcrt-ruby310.dll"],
            ["Ruby Library 1.8.7", "msvcrt-ruby191.dll"],
            ["msvcrt-ruby187.dll", "msvcrt-ruby191.dll"]
        ]
        for names in cases {
            let directory = try temporaryGame(named: "Unknown XP DLL Conflict")
            defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
            try makeXPProject(at: directory, title: "Unknown XP DLL Conflict")
            for name in names {
                let url = directory.appendingPathComponent(name)
                if name.hasPrefix("Ruby Library ") {
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                } else {
                    try Data("fixture DLL name; never loaded".utf8).write(to: url)
                }
            }
            XCTAssertThrowsError(try EngineDetector.detectGame(at: directory)) { error in
                let diagnostic = error as NSError
                XCTAssertEqual(diagnostic.code, 2)
                XCTAssertEqual(diagnostic.userInfo["conflictingRubyHints"] as? [String], names)
            }
        }
    }

    func testModernRubyDirectoryAndDLLPatchVersionsShareExistingDialect() throws {
        let directory = try temporaryGame(named: "Modern Ruby Consistent")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Modern Ruby Consistent")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true)
        for name in ["x64-msvcrt-ruby310.dll", "x64-msvcrt-ruby300.dll"] {
            try Data("fixture DLL name; never loaded".utf8).write(to: directory.appendingPathComponent(name))
        }
        let detected = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
        XCTAssertEqual(detected.bundledRubyVersion, "3.3.0")
        XCTAssertEqual(detected.bundledRubyLibraryURL?.lastPathComponent, "Ruby Library 3.3.0")
    }

    func testUnsupportedRubyDirectoryDoesNotMaskSupportedHintOrInventDialect() throws {
        let directory = try temporaryGame(named: "Unknown Unsupported Ruby")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Unknown Unsupported Ruby")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 1.7.3"), withIntermediateDirectories: true)
        try Data("unsupported ABI fixture; never loaded".utf8).write(to: directory.appendingPathComponent("msvcrt-ruby173.dll"))
        let unsupported = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(unsupported.bundledRubyVersion, "1.7.3")
        XCTAssertNil(unsupported.recommendedRubyVersion)
        XCTAssertEqual(try GamePreparationResolver.resolve(detected: unsupported, rootURL: directory).rubyVersion, .ruby18)

        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 1.9.3"), withIntermediateDirectories: true)
        let supported = try EngineDetector.detectGame(at: directory)
        XCTAssertEqual(supported.bundledRubyVersion, "1.9.3")
        XCTAssertEqual(supported.recommendedRubyVersion, .ruby19)
        XCTAssertEqual(try GamePreparationResolver.resolve(detected: supported, rootURL: directory).rubyVersion, .ruby19)
    }

    func testRubyHintConflictsAreIgnoredForHTMLGames() throws {
        for (script, engine) in [("rpg_core.js", EngineKind.rmmv), ("rmmz_core.js", .rmmz)] {
            let directory = try temporaryGame(named: "HTML With Incidental Ruby")
            defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("js"), withIntermediateDirectories: true)
            try Data().write(to: directory.appendingPathComponent("js/\(script)"))
            for name in ["Ruby Library 1.8.7", "Ruby Library 3.1.0"] {
                try FileManager.default.createDirectory(at: directory.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            let detected = try EngineDetector.detectGame(at: directory)
            XCTAssertEqual(detected.engine, engine)
            XCTAssertEqual(detected.runtimeKind, .html)
            XCTAssertNil(detected.recommendedRubyVersion)
        }
    }

    func testRubyHintConflictsAreRejectedForEveryDetectedRGSSGeneration() throws {
        for archive in ["Scripts.rxdata", "Scripts.rvdata", "Scripts.rvdata2"] {
            let directory = try temporaryGame(named: "RGSS Conflicting Ruby")
            defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true)
            try Data().write(to: directory.appendingPathComponent("Data/\(archive)"))
            for name in ["msvcrt-ruby187.dll", "msvcrt-ruby191.dll"] {
                try Data("fixture DLL name; never loaded".utf8).write(to: directory.appendingPathComponent(name))
            }
            XCTAssertThrowsError(try EngineDetector.detectGame(at: directory)) { error in
                XCTAssertEqual((error as NSError).domain, "EngineDetector")
                XCTAssertEqual((error as NSError).code, 2)
            }
        }
    }

    func testPreparesRGSSLaunch() async throws {
        let directory = try temporaryGame(named: "Pokemon Test")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("scripts"), withIntermediateDirectories: true, attributes: nil)
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Test
        """.write(to: directory.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rxdata").path(percentEncoded: false), contents: Data())
        try "# bootstrap\n".write(to: directory.appendingPathComponent("preload.rb"), atomically: true, encoding: .utf8)
        try "# game preload\n".write(to: directory.appendingPathComponent("scripts/game_boot.rb"), atomically: true, encoding: .utf8)
        try "# game postload\n".write(to: directory.appendingPathComponent("scripts/game_post.rb"), atomically: true, encoding: .utf8)
        try writeScriptPackMarkers(
            [
                "PSystem_Controls",
                "updateKeyState",
                "Controles",
                "Walk_Run",
                "TurboNuevo"
            ],
            to: directory
        )
        try """
        // comentario
        {
          "windowTitle": "Pokemon Test Deluxe",
          "defScreenW": 512,
          "defScreenH": 384,
          "midiSoundFont": "soundfont.sf2",
          "vsync": true,
          "preloadScript": ["scripts/game_boot.rb", "../outside.rb", "C:\\\\bad\\\\preload.rb"],
          "postloadScript": ["scripts/game_post.rb", "../outside_post.rb", "C:\\\\bad\\\\postload.rb"],
          "bindingNames": {
            "a": "Action"
          }
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .legacyFixed

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Test",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.configURL.path(percentEncoded: false)))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: prepared.workingDirectory.appendingPathComponent("compatibility_manifest.json", isDirectory: false).path(percentEncoded: false)
            )
        )
        XCTAssertNotNil(prepared.runnerBundleURL)
        XCTAssertNotNil(prepared.runnerExecutableURL)
        XCTAssertEqual(prepared.environment["MKXPZ_CONFIG_PATH"], prepared.configURL.path(percentEncoded: false))
        XCTAssertEqual(prepared.environment["MKXPZ_COMPAT_GENERATOR_VERSION"], "2026-07-24.5")
        XCTAssertEqual(prepared.environment["MKXPZ_RUNTIME_CACHE_STATUS"], "regenerated")
        XCTAssertEqual(prepared.environment["MKXPZ_RGSS_TELEMETRY"], "0")
        XCTAssertEqual(prepared.environment["MKXPZ_RGSS_TELEMETRY_LEVEL"], "summary")
        XCTAssertEqual(prepared.environment["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"], "0")
        XCTAssertEqual(prepared.environment["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"], "0")
        XCTAssertEqual(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent), [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby18corecompat.rb",
            "ruby18warningfilter.rb",
            "ruby18macosenvcompat.rb",
            "ruby18encodingcompat.rb"
        ])
        XCTAssertEqual(prepared.gameDeclaredPreloadScriptURLs.map(\.lastPathComponent), ["game_boot.rb"])
        XCTAssertEqual(prepared.launcherBasePostloadScriptURLs.map(\.lastPathComponent), [
            "ruby18textinputcompat_postload.rb",
            "pokemon_online_stubs.rb",
            "essentials_game_updater_postload.rb",
            "startupmilestones_postload.rb"
        ])
        XCTAssertEqual(prepared.gameDeclaredPostloadScriptURLs.map(\.lastPathComponent), ["game_post.rb"])
        XCTAssertEqual(prepared.conventionalGamePreloadURL?.lastPathComponent, "preload.rb")
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb"
        ])
        try validateSceneMapExtraActions(at: XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first { $0.lastPathComponent == "essentials_scene_map_postload.rb" }
        ))
        XCTAssertEqual(prepared.compatibilityScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb",
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb"
        ])
        XCTAssertEqual(prepared.effectivePreloadScriptURLs.map(\.lastPathComponent), [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby18corecompat.rb",
            "ruby18warningfilter.rb",
            "ruby18macosenvcompat.rb",
            "ruby18encodingcompat.rb",
            "game_boot.rb",
            "preload.rb",
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.effectivePostloadScriptURLs.map(\.lastPathComponent), [
            "game_post.rb",
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb",
            "ruby18textinputcompat_postload.rb",
            "pokemon_online_stubs.rb",
            "essentials_game_updater_postload.rb",
            "startupmilestones_postload.rb"
        ])

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["gameFolder"] as? String, directory.path(percentEncoded: false))
        XCTAssertEqual(config["execName"] as? String, "Game")
        XCTAssertEqual(config["windowTitle"] as? String, "Pokemon Test Deluxe")
        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        XCTAssertNil(config["gameScreenW"])
        XCTAssertNil(config["gameScreenH"])
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
        let soundFontPath = try XCTUnwrap(config["midiSoundFont"] as? String)
        XCTAssertEqual(URL(fileURLWithPath: soundFontPath).lastPathComponent, "soundfont.sf2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: soundFontPath))
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["pathCache"] as? Bool, true)
        XCTAssertEqual(config["preferMetalRenderer"] as? Bool, false)
        XCTAssertEqual(config["smoothScaling"] as? Int, 0)
        XCTAssertEqual(config["smoothScalingDown"] as? Int, 0)
        XCTAssertEqual(config["bitmapSmoothScaling"] as? Int, 0)
        XCTAssertEqual(config["bitmapSmoothScalingDown"] as? Int, 0)
        XCTAssertEqual(config["integerScalingActive"] as? Bool, false)
        XCTAssertEqual(config["integerScalingLastMile"] as? Bool, true)
        XCTAssertEqual(config["fontScale"] as? Double, 1.0)
        XCTAssertEqual(config["fontKerning"] as? Bool, false)
        XCTAssertEqual(config["fontHinting"] as? Int, 3)
        XCTAssertEqual(config["fontHeightReporting"] as? Int, 1)
        XCTAssertEqual(config["fontOutlineCrop"] as? Bool, true)
        XCTAssertEqual(config["rubyLoadpath"] as? [String], [])
        XCTAssertEqual(config["fontSub"] as? [String], [
            "Arial>Liberation Sans",
            "Arial Narrow>Liberation Sans",
            "Arial Black>Liberation Sans"
        ])
        XCTAssertEqual((config["preloadScript"] as? [String])?.map { URL(fileURLWithPath: $0).lastPathComponent }, [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby18corecompat.rb",
            "ruby18warningfilter.rb",
            "ruby18macosenvcompat.rb",
            "ruby18encodingcompat.rb",
            "game_boot.rb",
            "preload.rb",
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual((config["postloadScript"] as? [String])?.map { URL(fileURLWithPath: $0).lastPathComponent }, [
            "game_post.rb",
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb",
            "ruby18textinputcompat_postload.rb",
            "pokemon_online_stubs.rb",
            "essentials_game_updater_postload.rb",
            "startupmilestones_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("MKXPZ_CONFIG_PATH") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("Compatibilidad ruby18") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("FontSub efectivo") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "preload_chain" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "postload_chain" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "runtime_cache_status" && $0.message.contains("regenerated") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "generator_version" && $0.message.contains("2026-07-24.5") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "materialized_preloads" && $0.message.contains("pokeinput.rb") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "materialized_postloads" && $0.message.contains("inoritilemapfix_postload.rb") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "mkxp_helper_resolution" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "game_preload_skipped" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "game_postload_skipped" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "ruby18_env_compat_loaded" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "win32api_shim_loaded" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "text_input_scene_compat_loaded" }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("evita el fixedFramerate=40 heredado") }))

        let controlConfigURL = try XCTUnwrap(prepared.compatibilityPreloadScriptURLs.first(where: { $0.lastPathComponent == "essentials_control_config_preload.rb" }))
        let controlConfig = try String(contentsOf: controlConfigURL, encoding: .utf8)
        XCTAssertTrue(controlConfig.contains("class ControlConfig"))
        XCTAssertTrue(controlConfig.contains("attr_accessor :keyCode"))

        let httpJSONURL = try XCTUnwrap(prepared.compatibilityPreloadScriptURLs.first(where: { $0.lastPathComponent == "essentials_http_json_compat.rb" }))
        let httpJSON = try String(contentsOf: httpJSONURL, encoding: .utf8)
        XCTAssertTrue(httpJSON.contains("module HTTPLite"))
        XCTAssertTrue(httpJSON.contains("ParserError"))

        // pokeinput.rb: text entry suppresses keys (TI7), no
        // equivalences beyond RI8 (TI5) and no recursion next to the materialized
        // essentials_legacy_input_postload.rb of this reference pack (TI9).
        try assertMacStubBehaviour(["TI5", "TI7", "TI9"], in: prepared)

        let essentialsControlsURL = try XCTUnwrap(prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "essentials_legacy_input_postload.rb" }))
        let essentialsControls = try String(contentsOf: essentialsControlsURL, encoding: .utf8)
        XCTAssertTrue(essentialsControls.contains("def codex_parity_text_input_active?"))
        XCTAssertTrue(essentialsControls.contains("def codex_parity_key_code_for(key)"))
        XCTAssertTrue(essentialsControls.contains(":BACKSPACE => 0x08"))
        XCTAssertTrue(essentialsControls.contains("def codex_parity_text_input_button_codes(button)"))
        XCTAssertTrue(essentialsControls.contains("return codex_parity_text_input_button_codes(button)"))

        // inoritilemapfix_postload.rb: tilesets that are not mega go to the game's own
        // getRegularTile (TT2); mega ones get one-tile bitmaps (TT3).
        try assertMacStubBehaviour(["TT2", "TT3"], in: prepared)

        let textInputCompatURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18textinputcompat_postload.rb" }))
        let textInputCompat = try String(contentsOf: textInputCompatURL, encoding: .utf8)
        XCTAssertTrue(textInputCompat.contains("TEXT_NAVIGATION_KEY_CODES"))
        XCTAssertTrue(textInputCompat.contains("def self.text_input_active?"))
        XCTAssertTrue(textInputCompat.contains("def self.suppress_raw_key?(key_code)"))

        let strictPrepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: ["RPGMR_CERTIFICATION_STRICT": "1"]
        )
        XCTAssertTrue(
            strictPrepared.launcherBasePostloadScriptURLs.map(\.lastPathComponent)
                .contains("certification_scene_probe_postload.rb")
        )
        XCTAssertTrue(
            strictPrepared.effectivePostloadScriptURLs.map(\.lastPathComponent)
                .contains("certification_scene_probe_postload.rb")
        )
        let sceneProbeURL = try XCTUnwrap(strictPrepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "certification_scene_probe_postload.rb"
        }))
        try validateCertificationSceneProbeUsesSystemOutput(at: sceneProbeURL)
    }

    func testPreparesModernRGSSLaunchWithBundledRubyLibrary() async throws {
        let directory = try temporaryGame(named: "Pokemon Modern")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('bootstrap moderno')\nDir.exists?('.')\nFile.exists?('Game.ini')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Modern
        """.write(to: directory.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rxdata").path(percentEncoded: false), contents: Data())

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Modern",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            detectedBundledRubyVersion: "3.3.0",
            recommendedRubyVersion: .ruby30,
            runtimeRecommendationReason: "Se ha detectado Ruby Library 3.3.0 en la raíz del juego.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-modern"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: [:]
        )
        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(prepared.requestedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.selectionReason?.contains("ruby30"), true)
        XCTAssertEqual(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent), [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby30corecompat.rb",
            "ruby30warningfilter.rb"
        ])
        XCTAssertEqual(prepared.conventionalGamePreloadURL?.lastPathComponent, "preload.rb")
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.effectivePreloadScriptURLs.map(\.lastPathComponent), [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby30corecompat.rb",
            "ruby30warningfilter.rb",
            "preload.rb",
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb"
        ])
        XCTAssertEqual(prepared.effectivePostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "ruby18textinputcompat_postload.rb",
            "pokemon_online_stubs.rb",
            "essentials_game_updater_postload.rb",
            "startupmilestones_postload.rb"
        ])
        XCTAssertEqual(config["rubyLoadpath"] as? [String], [
            directory.appendingPathComponent("Ruby Library 3.3.0").path(percentEncoded: false),
            try XCTUnwrap(PokemonCompatibilityScriptLibrary.sharedRubyConfigurationDirectory)
                .standardizedFileURL.path(percentEncoded: false)
        ])
        XCTAssertEqual(config["defScreenW"] as? Int, 640)
        XCTAssertEqual(config["defScreenH"] as? Int, 480)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["integerScalingActive"] as? Bool, false)
        XCTAssertEqual(config["integerScalingLastMile"] as? Bool, true)
        XCTAssertEqual((config["preloadScript"] as? [String])?.map { URL(fileURLWithPath: $0).lastPathComponent }, [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby30corecompat.rb",
            "ruby30warningfilter.rb",
            "preload.rb",
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual((config["postloadScript"] as? [String])?.map { URL(fileURLWithPath: $0).lastPathComponent }, [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "ruby18textinputcompat_postload.rb",
            "pokemon_online_stubs.rb",
            "essentials_game_updater_postload.rb",
            "startupmilestones_postload.rb"
        ])
    }

    func testModernOriginalScriptPackReceivesParityPostloads() async throws {
        let directory = try temporaryGame(named: "Pokemon Modern Original Pack")
        try makeXPProject(at: directory, title: "Pokemon Modern Original Pack")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('bootstrap pack original')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try writeScriptPackMarkers(
            [
                "PSystem_Controls",
                "updateKeyState",
                "Controles",
                "Walk_Run",
                "Scene_Map",
                "TurboNuevo",
                "PScreen_HallOfFame"
            ],
            to: directory
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Pokemon Modern Original Pack",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .manual,
                detectedBundledRubyVersion: "3.3.0",
                recommendedRubyVersion: .ruby30,
                runtimeRecommendationReason: "Proyecto moderno con preload propio.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby30)
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("essentialsXPModernPreload") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("referenceParityPack") }))
    }

    func testModernCustomScriptPackDoesNotReceiveParityPostloads() async throws {
        let directory = try temporaryGame(named: "Pokemon Modern Custom Pack")
        try makeXPProject(at: directory, title: "Pokemon Modern Custom Pack")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('bootstrap pack custom')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try writeScriptPackMarkers(
            [
                "UI_SplashesAndTitleScreen",
                "Turbo",
                "Scene_Map"
            ],
            to: directory
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Pokemon Modern Custom Pack",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .manual,
                detectedBundledRubyVersion: "3.3.0",
                recommendedRubyVersion: .ruby30,
                runtimeRecommendationReason: "Proyecto moderno con preload propio.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby30)
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("customPatchedPack") }))
    }

    func testLegacyCustomScriptPackUsesRawInputPostloadWithoutReopeningButtonMappings() async throws {
        let directory = try temporaryGame(named: "Pokemon Legacy Custom Pack")
        try makeXPProject(at: directory, title: "Pokemon Legacy Custom Pack")
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("Graphics/Characters"),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent("Graphics/Characters/ricacho\u{0301}n.png").path(percentEncoded: false),
            contents: Data("png".utf8)
        )
        try writeScriptPackMarkers(
            [
                "PSystem_Controls",
                "updateKeyState",
                "OpaloCard",
                "Hall"
            ],
            to: directory
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Legacy Custom Pack", runtimeProfile: .default(for: .rgssXP))
        )

        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "custom_legacy_input_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("customLegacyControlsPack") }))
        XCTAssertNil(prepared.preflightDiagnostics.first(where: { $0.source == "unicode_asset_aliases" }))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("Graphics/Characters/ricachon.png").path(percentEncoded: false)
            )
        )

        if let ruby18Validator = bundledRubyValidator(named: "ruby18") {
            let unicodeFallbackURL = try XCTUnwrap(
                prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "unicode_bitmap_fallback_postload.rb" })
            )
            let customLegacyPostloadURL = try XCTUnwrap(
                prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "custom_legacy_input_postload.rb" })
            )
            let warningFilterURL = try XCTUnwrap(
                prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18warningfilter.rb" })
            )
            try assertRubySyntaxOK(fileURL: unicodeFallbackURL, validatorURL: ruby18Validator)
            try assertRubySyntaxOK(fileURL: customLegacyPostloadURL, validatorURL: ruby18Validator)
            try assertRubySyntaxOK(fileURL: warningFilterURL, validatorURL: ruby18Validator)
        }

        let win32WrapURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "win32_wrap.rb" }))
        let win32Wrap = try String(contentsOf: win32WrapURL, encoding: .utf8)
        XCTAssertTrue(win32Wrap.contains("class GetForegroundWindow"))
        XCTAssertTrue(win32Wrap.contains("return RGSS_WINDOW_HANDLE"))

        // pokeinput.rb: one native refresh per frame with the
        // Input functions captured at load (TI1, TI2), Intro from RETURN, RETURN2 and
        // KP_ENTER (TI3), Space and C never Intro (TI5), the integer 0 is not "down" (TI6),
        // telemetry format (TI10), native raw_key_states untouched (TI11) and no other
        // Input or Object method touched, buttonToKey included (TI12).
        try assertMacStubBehaviour(["TI1", "TI2", "TI3", "TI5", "TI6", "TI10", "TI11", "TI12"], in: prepared)
        XCTAssertEqual(prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"], "customLegacyControlsPack")
        XCTAssertEqual(
            prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"],
            "customControlsConstants,hallOfFameConstantsOverlay"
        )
        XCTAssertNil(prepared.environment["MKXPZ_SKIP_CUSTOM_LEGACY_SPLASH"])

        let customLegacyPostloadURL = try XCTUnwrap(prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "custom_legacy_input_postload.rb" }))
        let customLegacyPostload = try String(contentsOf: customLegacyPostloadURL, encoding: .utf8)
        let textInputPostloadURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18textinputcompat_postload.rb" }))
        let textInputPostload = try String(contentsOf: textInputPostloadURL, encoding: .utf8)
        XCTAssertTrue(textInputPostload.contains("def self.consume_pending_text_into(window)"))
        XCTAssertTrue(textInputPostload.contains("pending = Input.gets.to_s"))
        XCTAssertTrue(textInputPostload.contains("compat_text_input_character_consumed"))
        XCTAssertTrue(textInputPostload.contains("alias_method :runner_ruby18_text_input_update, :update"))
        XCTAssertTrue(textInputPostload.contains("return if RunnerRuby18TextInputCompat.consume_pending_text_into(self)"))
        XCTAssertTrue(customLegacyPostload.contains("def trigger?(button)"))
        XCTAssertFalse(customLegacyPostload.contains("buttonToKey(button)"))
        XCTAssertFalse(customLegacyPostload.contains("def buttonToKey(button)"))
        XCTAssertTrue(customLegacyPostload.contains("def debug_auto_accept_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("ENV[\"MKXPZ_DEBUG_AUTO_ACCEPT_TITLE\"] == \"1\""))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyControls title_accept"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_refresh_raw_snapshot!"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_raw_code_pressed ||= {}"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_raw_code_triggered ||= {}"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_raw_repeat_counts ||= {}"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_trackable_codes"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_raw_code_triggered?(key_code)"))
        XCTAssertTrue(customLegacyPostload.contains("codex_custom_legacy_refresh_raw_snapshot!"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_title_accept_lock_until_release ||= false"))
        XCTAssertFalse(customLegacyPostload.contains("customLegacyControls base_title_accept"))
        XCTAssertFalse(customLegacyPostload.contains("customLegacyControls base_title_press"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyControls forced_title_accept"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_raw_button_trigger?(button)"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_consume_title_accept(source)"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_title_accept_locked?"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_should_block_confirm?"))
        XCTAssertTrue(customLegacyPostload.contains("return false if codex_custom_legacy_text_input_active?"))
        XCTAssertTrue(customLegacyPostload.contains("return false if button == Input::C && codex_custom_legacy_should_block_confirm?"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_force_title_accept?"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_fallback_button_codes(button)"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_text_input_active?"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_key_code_for(key)"))
        XCTAssertTrue(customLegacyPostload.contains(":BACKSPACE => 0x08"))
        XCTAssertTrue(customLegacyPostload.contains("compat_text_input_backspace_triggered"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_emit_text_input_mode_if_needed"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_text_input_button_codes(button)"))
        XCTAssertTrue(customLegacyPostload.contains("return codex_custom_legacy_text_input_button_codes(button)"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_last_graphics_frame ||= nil"))
        XCTAssertTrue(customLegacyPostload.contains("current_graphics_frame = Graphics.frame_count rescue nil"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_last_graphics_frame == current_graphics_frame"))
        XCTAssertTrue(customLegacyPostload.contains("when Input::DOWN then [0x28, 0x53]"))
        XCTAssertTrue(customLegacyPostload.contains("when Input::C then [0x0D, 0x20, 0x43, 0x5A]"))
        XCTAssertTrue(customLegacyPostload.contains("when Input::C then [0x0D]"))
        XCTAssertTrue(customLegacyPostload.contains("codex_custom_legacy_cached_button_codes(button)"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_input_reentry_guard"))
        XCTAssertFalse(customLegacyPostload.contains("pressed = count(button) > 0"))
        XCTAssertTrue(customLegacyPostload.contains("title_accept_source="))
        XCTAssertTrue(customLegacyPostload.contains("compat_text_input_confirm_triggered"))
        XCTAssertTrue(customLegacyPostload.contains("raw_snapshot_frame="))
        XCTAssertTrue(customLegacyPostload.contains("text_input_mode="))
        XCTAssertTrue(customLegacyPostload.contains("def emit(message)"))
        XCTAssertTrue(customLegacyPostload.contains("def verbose_input_telemetry_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyInput.verbose_input_telemetry_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("class EventScene"))
        XCTAssertTrue(customLegacyPostload.contains("c_triggered = Input.trigger?(Input::C)"))
        XCTAssertTrue(customLegacyPostload.contains("class IntroEventScene"))
        XCTAssertTrue(customLegacyPostload.contains("splash_auto_accept"))
        XCTAssertTrue(customLegacyPostload.contains("@codex_custom_legacy_auto_accept_frames"))
        XCTAssertFalse(customLegacyPostload.contains("auto_accept_threshold = 15"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyInput.debug_auto_accept_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("class Scene_Intro"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_original_update update"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_original_wait wait"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_title_accept?"))
        XCTAssertTrue(customLegacyPostload.contains("accepted = Input.trigger?(Input::C)"))
        XCTAssertFalse(customLegacyPostload.contains("Input.trigger?(Input::C) || Input.press?(Input::C)"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyControls title_scene_accept"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyControls title_auto_accept"))
        XCTAssertFalse(customLegacyPostload.contains("auto_accept_threshold = 30"))
        XCTAssertFalse(customLegacyPostload.contains("auto_skip_threshold = 30"))
        XCTAssertTrue(customLegacyPostload.contains("def write_screenshot(path)"))
        XCTAssertTrue(customLegacyPostload.contains("FileUtils.mkdir_p(directory)"))
        XCTAssertTrue(customLegacyPostload.contains("Graphics.screenshot(path)"))
        XCTAssertTrue(customLegacyPostload.contains("Graphics.snap_to_bitmap"))
        XCTAssertTrue(customLegacyPostload.contains("def pbScreenCapture"))
        XCTAssertTrue(customLegacyPostload.contains("write_screenshot(capturefile)"))
        XCTAssertTrue(customLegacyPostload.contains("module CodexCustomLegacyVisualCompat"))
        XCTAssertTrue(customLegacyPostload.contains("Production certification must never turn a missing asset"))
        XCTAssertTrue(customLegacyPostload.contains("def overlay_sprites_enabled?\n            # Production certification"))
        XCTAssertTrue(customLegacyPostload.contains("def blank_character?(character)"))
        XCTAssertTrue(customLegacyPostload.contains("def blank_resource_bitmap"))
        XCTAssertTrue(customLegacyPostload.contains("def fallback_dimensions_for(path)"))
        XCTAssertTrue(customLegacyPostload.contains("def fallback_bitmap_for(path, error = nil)"))
        XCTAssertTrue(customLegacyPostload.contains("def blank_character_sheet"))
        XCTAssertTrue(customLegacyPostload.contains("class StaticAnimatedBitmap"))
        XCTAssertTrue(customLegacyPostload.contains("class << BitmapCache"))
        XCTAssertTrue(customLegacyPostload.contains("codex_custom_legacy_bitmapcache_original_load_bitmap"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual bitmap_fallback"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_visual_original_initialize initialize"))
        XCTAssertTrue(customLegacyPostload.contains("file.to_s.start_with?(\"Graphics/Characters/\")"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.apply_character_placeholder(self, file, error)"))
        XCTAssertTrue(customLegacyPostload.contains("class TrainerWalkingCharSprite"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_trainer_charset_original_set charset="))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual trainer_charset_fallback"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual trainer_charset_recovered"))
        XCTAssertTrue(customLegacyPostload.contains("sprite.bitmap = blank_bitmap"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_visual_original_initialize initialize unless method_defined?(:codex_custom_legacy_visual_original_initialize)"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual sprite_init_recovered"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_visual_original_update update"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.apply_blank_character_sprite(self, @character)"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual sprite_recovered"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_shadow_original_update update"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual shadow_recovered"))
        XCTAssertTrue(customLegacyPostload.contains("def invalid_overlay_source?(sprite)"))
        XCTAssertTrue(customLegacyPostload.contains("def deactivate_optional_overlay"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_class = if defined?(PokemonMapMetadata)"))
        XCTAssertTrue(customLegacyPostload.contains("PokemonMapMetadata"))
        XCTAssertTrue(customLegacyPostload.contains("elsif defined?(PokemonMap)"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_class.class_eval do"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_pokemon_map_bridge_original_initialize initialize"))
        XCTAssertTrue(customLegacyPostload.contains("def bridge"))
        XCTAssertTrue(customLegacyPostload.contains("value.nil? ? 0 : value"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_normalized"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(ShadowSprite)"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, \"shadow_overlay\", error)"))
        XCTAssertTrue(customLegacyPostload.contains("alias codex_custom_legacy_shadow_sprite_original_update update"))
        XCTAssertTrue(customLegacyPostload.contains("customLegacyVisual overlay_recovered"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(ReflectedSprite)"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, \"reflection\", error)"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(AnimationSprite)"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, self, \"animation_sprite\", error)"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Footprint)"))
        XCTAssertTrue(customLegacyPostload.contains("footprint_disabled"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Footsprite)"))
        XCTAssertTrue(customLegacyPostload.contains("if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(PondWaterBubbleSprite)"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, \"waterbubble\", error)"))
        XCTAssertTrue(customLegacyPostload.contains("$win32KeyStates = nil"))
        try validateRubySyntax(at: customLegacyPostloadURL)

        let coreCompatURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18corecompat.rb" }))
        let coreCompat = try String(contentsOf: coreCompatURL, encoding: .utf8)
        XCTAssertTrue(coreCompat.contains("def self.exists?(*args, &block)"))
        XCTAssertFalse(coreCompat.contains("define_singleton_method(:exists?)"))
        XCTAssertTrue(coreCompat.contains("if respond_to?(:exist?)"))
        XCTAssertTrue(coreCompat.contains("FileTest.directory?(args.first)"))
        XCTAssertTrue(coreCompat.contains("FileTest.exist?(args.first)"))
        XCTAssertFalse(coreCompat.contains("CodexRuntimeWarningPolicy"))
        XCTAssertFalse(coreCompat.contains("install!unless"))

        let warningFilterURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18warningfilter.rb" }))
        let warningFilter = try String(contentsOf: warningFilterURL, encoding: .utf8)
        XCTAssertTrue(warningFilter.contains("CodexRuntimeWarningPolicy"))
        XCTAssertTrue(warningFilter.contains("RGSS Warning filter:"))
        XCTAssertTrue(warningFilter.contains("SUPPRESSED_BY_CAPABILITY"))
        XCTAssertTrue(warningFilter.contains("PokemonControls|Controles"))
        XCTAssertTrue(warningFilter.contains("customLegacyControlsPack"))
        XCTAssertTrue(warningFilter.contains("legacy_input_constants"))
        XCTAssertTrue(warningFilter.contains("PBSpecies"))
        XCTAssertTrue(warningFilter.contains("PBMoves"))
        XCTAssertTrue(warningFilter.contains("PBItems"))
        XCTAssertTrue(warningFilter.contains("PBAbilities"))
        XCTAssertTrue(warningFilter.contains("PBTypes"))
        XCTAssertTrue(warningFilter.contains("PBTrainers"))
        XCTAssertTrue(warningFilter.contains("LEGACY_CONSTANT_NAME_PATTERN"))
        XCTAssertTrue(warningFilter.contains("[^\\\\s]+"))
        XCTAssertTrue(warningFilter.contains("pbspecies_constants"))
        XCTAssertTrue(warningFilter.contains("pbmoves_constants"))
        XCTAssertTrue(warningFilter.contains("pbitems_constants"))
        XCTAssertTrue(warningFilter.contains("pbabilities_constants"))
        XCTAssertTrue(warningFilter.contains("pbtypes_constants"))
        XCTAssertTrue(warningFilter.contains("pbtrainers_constants"))
        XCTAssertTrue(warningFilter.contains("LukaUtilities"))
        XCTAssertFalse(warningFilter.contains("install!unless"))
        XCTAssertFalse(warningFilter.contains("install!if"))
        let ruby18ValidatorURL = try bundledRubyValidator(for: .ruby18)
        try assertRubySyntaxOK(fileURL: coreCompatURL, validatorURL: ruby18ValidatorURL)
        try validateRubyCoreCompatBehavior(at: coreCompatURL, runnerVariant: .ruby18)
        try validateRubySyntax(at: warningFilterURL)

        let unicodeBitmapPostloadURL = try XCTUnwrap(prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "unicode_bitmap_fallback_postload.rb" }))
        let unicodeBitmapPostload = try String(contentsOf: unicodeBitmapPostloadURL, encoding: .utf8)
        XCTAssertTrue(unicodeBitmapPostload.contains("module CodexUnicodeBitmapFallback"))
        XCTAssertTrue(unicodeBitmapPostload.contains("alias_method :codex_unicode_bitmap_original_load_bitmap, :load_bitmap"))
        XCTAssertTrue(unicodeBitmapPostload.contains("bitmapFallback original="))
        XCTAssertTrue(unicodeBitmapPostload.contains("COMPOSED_ACCENTS"))
        XCTAssertTrue(unicodeBitmapPostload.contains("ASCII_EQUIVALENTS"))
        XCTAssertTrue(unicodeBitmapPostload.contains("COMBINING_MARKS"))
        XCTAssertTrue(unicodeBitmapPostload.contains("ACCENTED_CODEPOINTS"))
        XCTAssertTrue(unicodeBitmapPostload.contains("COMBINING_MARK_CODEPOINTS"))
        XCTAssertTrue(unicodeBitmapPostload.contains("normalize_key"))
        XCTAssertTrue(unicodeBitmapPostload.contains("strip_accents_preserving_case"))
        XCTAssertTrue(unicodeBitmapPostload.contains("def self.existing_image_path(path)"))
        XCTAssertTrue(unicodeBitmapPostload.contains("def self.resolve_candidates(path)"))
        XCTAssertTrue(unicodeBitmapPostload.contains("def self.candidate_paths(path)"))
        XCTAssertTrue(unicodeBitmapPostload.contains("def self.preferred_candidate_path(path)"))
        XCTAssertFalse(unicodeBitmapPostload.contains("bitmapPreferred original="))
        XCTAssertTrue(unicodeBitmapPostload.contains("candidate_stem.ascii_only? ? 0 : 1"))
        XCTAssertTrue(unicodeBitmapPostload.contains("Regexp.new(\"[#{COMBINING_MARK_CODEPOINTS.map { |cp| [cp].pack('U') }.join}]\")"))
        XCTAssertTrue(unicodeBitmapPostload.contains("def self.logical_candidate_path(requested, stem)"))
        XCTAssertTrue(unicodeBitmapPostload.contains("matches.map { |match| [match[1], match[2]] }.uniq"))
        XCTAssertTrue(unicodeBitmapPostload.contains("alias_method :codex_unicode_bitmap_original_rpg_cache_load_bitmap, :load_bitmap"))
        XCTAssertFalse(unicodeBitmapPostload.contains("rpgCachePreferred original="))
        XCTAssertTrue(unicodeBitmapPostload.contains("rpgCacheFallback original="))
        XCTAssertTrue(unicodeBitmapPostload.contains("alias_method :codex_unicode_bitmap_original_new, :new"))
        XCTAssertFalse(unicodeBitmapPostload.contains("bitmapNewPreferred original="))
        XCTAssertTrue(unicodeBitmapPostload.contains("bitmapNewFallback original="))
        try validateRubySyntax(at: unicodeBitmapPostloadURL)
        try validateUnicodeBitmapFallbackBehavior(at: unicodeBitmapPostloadURL)
    }

    func testReferenceParityPackIsDetectedFromBinaryLikeScriptPack() async throws {
        let directory = try temporaryGame(named: "Pokemon Binary Reference Pack")
        try makeXPProject(at: directory, title: "Pokemon Binary Reference Pack")
        try writeBinaryScriptPackMarkers(
            [
                "PSystem_Controls",
                "Controles",
                "Walk_Run",
                "TurboNuevo",
                "PScreen_HallOfFame"
            ],
            to: directory
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Binary Reference Pack", runtimeProfile: .default(for: .rgssXP))
        )

        XCTAssertEqual(prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"], "referenceParityPack")
        XCTAssertEqual(
            prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"],
            "customControlsConstants,hallOfFameConstantsOverlay,walkRunOverlay"
        )
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "essentials_legacy_input_postload.rb",
            "essentials_walk_run_postload.rb",
            "essentials_scene_map_postload.rb",
            "essentials_turbo_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("referenceParityPack") }))
    }

    func testLegacyAlwaysRunScriptPackUsesCustomLegacyControlsPostload() async throws {
        let directory = try temporaryGame(named: "Pokemon Z Script Pack")
        try makeXPProject(at: directory, title: "Pokemon Z Script Pack")
        try writeBinaryScriptPackMarkers(
            [
                "PSystem_Controls",
                "Controles",
                "Walk_Run",
                "TurboNuevo",
                "PScreen_HallOfFame",
                "Titulo",
                "SiempreCorrer"
            ],
            to: directory
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Z Script Pack", runtimeProfile: .default(for: .rgssXP))
        )

        XCTAssertEqual(prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"], "customLegacyControlsPack")
        XCTAssertEqual(
            prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"],
            "customControlsConstants,hallOfFameConstantsOverlay,legacyTitleSceneHooks,walkRunOverlay"
        )
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "custom_legacy_input_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("customLegacyControlsPack") }))
    }

    func testTitanStyleScriptPackUsesCapabilitiesAndKnownDLLFamilies() async throws {
        let directory = try temporaryGame(named: "Pokemon Titan Style Pack")
        try makeXPProject(at: directory, title: "Pokemon Titan Style Pack")
        try writeBinaryScriptPackMarkers(
            [
                "PokemonControls",
                "Controles",
                "Walk_Run",
                "Scene_Intro",
                "EventScene",
                "PokemonHallOfFame",
                "Hall",
                "Sombras",
                "Huellas",
                "Burbujitas",
                "KleinBitmapFunctions"
            ],
            to: directory
        )
        FileManager.default.createFile(atPath: directory.appendingPathComponent("KleinBitmap.dll").path(percentEncoded: false), contents: Data())
        FileManager.default.createFile(atPath: directory.appendingPathComponent("rubyscreen.dll").path(percentEncoded: false), contents: Data())
        FileManager.default.createFile(atPath: directory.appendingPathComponent("gif.dll").path(percentEncoded: false), contents: Data())

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Titan Style Pack", runtimeProfile: .default(for: .rgssXP))
        )

        XCTAssertEqual(prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"], "customLegacyControlsPack")
        XCTAssertEqual(
            prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"],
            "customControlsConstants,gifBridgeNeeded,hallOfFameConstantsOverlay,kleinBitmapBridgeNeeded,legacyTitleSceneHooks,overlaySprites,walkRunOverlay,win32ScreenshotBridgeNeeded"
        )
        XCTAssertEqual(
            prepared.environment["MKXPZ_WINDOWS_GAME_DLL_SUPPORT"],
            "KleinBitmap:softStub:Version,Rubyscreen:nativeReplacement:TakeScreenshot|SwapRgb,Gif:softStub:GifToPngFiles|GifToPngFilesInMemory|CopyDataString|FreeDataString"
        )
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "pokeinput.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb",
            "custom_legacy_input_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "essentials_script_pack_capabilities" && $0.message.contains("legacyTitleSceneHooks") }))
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.source == "windows_game_plugin_support" && $0.message.contains("KleinBitmap=softStub") }))

        let win32WrapURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "win32_wrap.rb" }))
        let win32Wrap = try String(contentsOf: win32WrapURL, encoding: .utf8)
        XCTAssertTrue(win32Wrap.contains("module KleinBitmap"))
        XCTAssertTrue(win32Wrap.contains("class Version"))
        XCTAssertTrue(win32Wrap.contains("class StubbedGameDllFunction"))
        XCTAssertTrue(win32Wrap.contains("MKXPZ_WINDOWS_GAME_DLL_SUPPORT"))

        let customLegacyPostloadURL = try XCTUnwrap(prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "custom_legacy_input_postload.rb" }))
        let customLegacyPostload = try String(contentsOf: customLegacyPostloadURL, encoding: .utf8)
        XCTAssertTrue(customLegacyPostload.contains("def capabilities"))
        XCTAssertTrue(customLegacyPostload.contains("def legacy_title_scene_hooks_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("def custom_controls_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("def overlay_sprites_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("def win32_screenshot_bridge_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("capabilities=#{CodexCustomLegacyInput.capabilities.join('|')}"))
        XCTAssertTrue(customLegacyPostload.contains("CodexCustomLegacyInput.overlay_sprites_enabled?"))
        XCTAssertTrue(customLegacyPostload.contains("def codex_custom_legacy_title_accept_locked?"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_class = if defined?(PokemonMapMetadata)"))
        XCTAssertTrue(customLegacyPostload.contains("PokemonMapMetadata"))
        XCTAssertTrue(customLegacyPostload.contains("elsif defined?(PokemonMap)"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_class.class_eval do"))
        XCTAssertTrue(customLegacyPostload.contains("def bridge"))
        XCTAssertTrue(customLegacyPostload.contains("pokemon_map_bridge_normalized"))

        // inoritilemapfix_postload.rb: the sprite gets a one-tile bitmap copied with blt
        // (TT3), the prewarm is incremental with its budgets and never done in bulk (TT5,
        // TT6), and the telemetry events of section T.5 (TT11, TT13).
        try assertMacStubBehaviour(["TT3", "TT5", "TT6", "TT11", "TT13"], in: prepared)
    }

    /// Requirements TG1 and TG4 on the six Mac compatibility scripts as
    /// prepareLaunch writes them (an Essentials project with every switch on), then the
    /// whole behaviour suite of Scripts/dev/test-mac-stubs.rb on those same files.
    func testMacCompatibilityStubScriptsPassStrictSyntaxAndBehaviourChecks() async throws {
        let directory = try temporaryGame(named: "Pokemon Mac Stubs")
        try makeXPProject(at: directory, title: "Pokemon Mac Stubs")
        try writeScriptPackMarkers(["PSystem_Controls", "updateKeyState", "OpaloCard", "Hall"], to: directory)
        var compatibilityProfile = CompatibilityProfile.default(pokemonEssentialsLikely: true)
        compatibilityProfile.disableAutoTiles = true
        compatibilityProfile.mapOptimizer = true

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Mac Stubs",
                runtimeProfile: .default(for: .rgssXP),
                compatibilityProfile: compatibilityProfile
            )
        )

        let stubNames = [
            "pokefix.rb",
            "pokeinput.rb",
            "disableautotiles.rb",
            "inoritilemapfix.rb",
            "inoritilemapfix_postload.rb",
            "mapoptimizer.rb"
        ]
        let stubURLs = try stubNames.map { name in
            try XCTUnwrap(prepared.compatibilityScriptURLs.first(where: { $0.lastPathComponent == name }), "\(name) was not materialized")
        }

        // TG4: ASCII only and no backslash (RG3).
        for url in stubURLs {
            let bytes = try Data(contentsOf: url)
            XCTAssertFalse(bytes.isEmpty, url.lastPathComponent)
            XCTAssertNil(bytes.firstIndex(where: { $0 >= 0x80 }), "\(url.lastPathComponent) is not ASCII")
            XCTAssertNil(bytes.firstIndex(of: 0x5C), "\(url.lastPathComponent) contains a backslash")
        }

        // TG1: "-wc" prints exactly "Syntax OK" with every Ruby of the helper (RG2, DM6, DM7).
        var validators = [
            try XCTUnwrap(bundledRubyValidator(named: "ruby18"), "Falta el validador ruby18. Ejecuta Scripts/build_ruby_validators.sh."),
            try XCTUnwrap(bundledRubyValidator(named: "ruby30"), "Falta el validador ruby30. Ejecuta Scripts/build_ruby_validators.sh.")
        ]
        if let ruby19 = bundledRubyValidator(named: "ruby19") {
            validators.append(ruby19)
        }
        validators.append(URL(fileURLWithPath: "/usr/bin/ruby"))
        for validator in validators {
            for url in stubURLs {
                try assertRubySyntaxStrictlyOK(fileURL: url, validatorURL: validator)
            }
        }

        // TG2, TG3, TI*, TF*, TD*, TT*, TO* on the materialized files.
        try assertMacStubBehaviour([], in: prepared)
    }

    func testPokemonTitanRestoresNativeSnapshotAfterWindowsOverrides() async throws {
        let directory = try temporaryGame(named: "Pokemon Titan")
        try makeXPProject(at: directory, title: "Pokemon Titan")
        try makeCertifiedLukaTitleAssets(at: directory)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Titan",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        let preloadURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_titan_native_snapshot_preload.rb"
            })
        )
        let postloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_titan_native_snapshot_postload.rb"
            })
        )
        let preload = try String(contentsOf: preloadURL, encoding: .utf8)
        let postload = try readSourceText(at: postloadURL)
        XCTAssertTrue(preload.contains("Graphics.method(:snap_to_bitmap)"))
        XCTAssertTrue(postload.contains("def snap_to_bitmap(*args)"))
        XCTAssertTrue(postload.contains("__rpgmr_native_snap_to_bitmap(*args)"))

        let validator = Process()
        let output = Pipe()
        validator.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        validator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_titan"
            class Snapshot
              attr_reader :blurred
              def radial_blur(*_args); @blurred = true; end
            end
            NATIVE_TITAN_SNAPSHOT = Snapshot.new
            module Graphics
              def self.snap_to_bitmap; NATIVE_TITAN_SNAPSHOT; end
            end
            load ARGV[0]
            module Graphics
              def self.snap_to_bitmap; nil; end
            end
            load ARGV[1]
            bitmap = Graphics.snap_to_bitmap
            raise "native snapshot lost" unless bitmap.equal?(NATIVE_TITAN_SNAPSHOT)
            clone = bitmap.clone
            clone.radial_blur(4, 2)
            raise "radial blur unavailable" unless clone.blurred
            raise "poke alias diverged" unless Graphics.poke_snap_to_bitmap.equal?(NATIVE_TITAN_SNAPSHOT)
            raise "mkxp alias diverged" unless Graphics.mkxp_snap_to_bitmap.equal?(NATIVE_TITAN_SNAPSHOT)
            """,
            preloadURL.path,
            postloadURL.path,
        ]
        validator.standardOutput = output
        validator.standardError = output
        try validator.run()
        validator.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(validator.terminationStatus, 0, diagnostic)
    }

    func testPokemonUraniumRestoresNativeSnapshotForTrainerBattleTransition() async throws {
        let directory = try temporaryGame(named: "Pokemon Uranium 132")
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Uranium
        """.write(
            to: directory.appendingPathComponent("Uranium.ini"),
            atomically: true,
            encoding: .utf8
        )
        try writeRGSSADVersionOne(
            entries: [("Data/Scripts.rxdata", Data("scripts".utf8))],
            to: directory.appendingPathComponent("Uranium.rgssad")
        )
        for folder in ["Graphics", "Audio"] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Uranium",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        let preloadURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_uranium_native_snapshot_preload.rb"
            })
        )
        let audioBridgeURL = try XCTUnwrap(
            prepared.compatibilityPreloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_uranium_native_audio_bridge_preload.rb"
            })
        )
        let postloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_uranium_native_snapshot_postload.rb"
            })
        )
        let disposedMouseGuardURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_uranium_disposed_mouse_guard_postload.rb"
            })
        )
        let postload = try readSourceText(at: postloadURL)
        XCTAssertTrue(postload.contains("EliteBattle_EntryAnimations"))
        XCTAssertTrue(postload.contains(
            "edf9dac948f5a1dcd7e97dbaa905dc8ccb875975efc623095b8dce57ac307c77"
        ))
        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_POLICY"], "certified_offline")
        let disposedMouseGuard = try readSourceText(at: disposedMouseGuardURL)
        XCTAssertTrue(disposedMouseGuard.contains("pokemon_uranium_disposed_mouse_guard_v2"))
        XCTAssertTrue(disposedMouseGuard.contains("error.class.to_s == \"RGSSError\""))
        XCTAssertTrue(disposedMouseGuard.contains("error.message.to_s == \"disposed pokemonLoadPanel\""))
        XCTAssertTrue(disposedMouseGuard.contains("return false if PokemonUraniumDisposedMouseGuard.disposed?"))
        try assertRubySyntaxOK(
            fileURL: disposedMouseGuardURL,
            validatorURL: bundledRubyValidator(for: .ruby18)
        )

        let mouseValidator = Process()
        let mouseOutput = Pipe()
        mouseValidator.executableURL = try bundledRubyValidator(for: .ruby18)
        mouseValidator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_uranium"
            class RGSSError < StandardError
            end
            class TestSprite
              attr_reader :failure
              def initialize(disposed, failure = nil); @disposed = disposed; @failure = failure; end
              def disposed?; @disposed; end
            end
            class Game_Mouse
              attr_reader :original_calls
              def initialize; @original_calls = 0; end
              def objectParams?(object = nil)
                @original_calls += 1
                raise RGSSError, "disposed pokemonLoadPanel" if object.failure == :disposed_error
                raise RGSSError, "disposed anotherSprite" if object.failure == :other_rgss
                [1, 2, 3, 4]
              end
              def over?(*args)
                @original_calls += 1
                raise RGSSError, "disposed pokemonLoadPanel" if args[0].failure == :disposed_error
                raise ArgumentError, "unrelated hit-test failure" if args[0].failure == :other_error
                true
              end
            end
            load ARGV[0]
            mouse = Game_Mouse.new
            disposed = TestSprite.new(true)
            active = TestSprite.new(false)
            unreliable = TestSprite.new(false, :disposed_error)
            other_rgss = TestSprite.new(false, :other_rgss)
            other_error = TestSprite.new(false, :other_error)
            raise "disposed params reached original" unless mouse.objectParams?(disposed) == [0, 0, 0, 0]
            raise "disposed hit-test reached original" unless mouse.over?(disposed) == false
            raise "disposed calls leaked" unless mouse.original_calls == 0
            10.times do
              raise "exact params error was not neutralized" unless mouse.objectParams?(unreliable) == [0, 0, 0, 0]
              raise "exact hit-test error was not neutralized" unless mouse.over?(unreliable) == false
            end
            begin
              mouse.objectParams?(other_rgss)
              raise "different RGSS error was swallowed"
            rescue RGSSError => error
              raise unless error.message == "disposed anotherSprite"
            end
            begin
              mouse.over?(other_error)
              raise "different hit-test error was swallowed"
            rescue ArgumentError => error
              raise unless error.message == "unrelated hit-test failure"
            end
            raise "active params changed" unless mouse.objectParams?(active) == [1, 2, 3, 4]
            raise "active hit-test changed" unless mouse.over?(active) == true
            raise "original call accounting changed" unless mouse.original_calls == 24
            """,
            disposedMouseGuardURL.path,
        ]
        mouseValidator.standardOutput = mouseOutput
        mouseValidator.standardError = mouseOutput
        try mouseValidator.run()
        mouseValidator.waitUntilExit()
        let mouseDiagnostic = String(
            data: mouseOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(mouseValidator.terminationStatus, 0, mouseDiagnostic)

        let isolationValidator = Process()
        let isolationOutput = Pipe()
        isolationValidator.executableURL = try bundledRubyValidator(for: .ruby18)
        isolationValidator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_z"
            class TestSprite
              def disposed?; true; end
            end
            class Game_Mouse
              attr_reader :original_calls
              def initialize; @original_calls = 0; end
              def objectParams?(object = nil)
                @original_calls += 1
                [1, 2, 3, 4]
              end
              def over?(*args)
                @original_calls += 1
                true
              end
            end
            load ARGV[0]
            mouse = Game_Mouse.new
            sprite = TestSprite.new
            raise "foreign profile params changed" unless mouse.objectParams?(sprite) == [1, 2, 3, 4]
            raise "foreign profile hit-test changed" unless mouse.over?(sprite) == true
            raise "foreign profile calls missing" unless mouse.original_calls == 2
            raise "foreign profile installed guard" if defined?(POKEMON_URANIUM_DISPOSED_MOUSE_GUARD_V2)
            """,
            disposedMouseGuardURL.path,
        ]
        isolationValidator.standardOutput = isolationOutput
        isolationValidator.standardError = isolationOutput
        try isolationValidator.run()
        isolationValidator.waitUntilExit()
        let isolationDiagnostic = String(
            data: isolationOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(
            isolationValidator.terminationStatus,
            0,
            isolationDiagnostic
        )
        let audioBridge = try readSourceText(at: audioBridgeURL)
        XCTAssertTrue(audioBridge.contains("module RGSSLinker"))
        XCTAssertTrue(audioBridge.contains("class RGSSLinker_Initialize"))
        XCTAssertTrue(audioBridge.contains("module RGSSFmodEx"))
        XCTAssertTrue(audioBridge.contains("class Init_FmodEx"))
        try assertRubySyntaxOK(
            fileURL: audioBridgeURL,
            validatorURL: bundledRubyValidator(for: .ruby18)
        )

        let audioValidator = Process()
        let audioOutput = Pipe()
        audioValidator.executableURL = try bundledRubyValidator(for: .ruby18)
        audioValidator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_uranium"
            module Win32API_Impl
            end
            module Audio
              @calls = []
              class << self
                attr_reader :calls
                def bgm_play(*args); @calls << [:bgm_play, args]; end
                def bgm_fade(*args); @calls << [:bgm_fade, args]; end
                def bgm_stop(*args); @calls << [:bgm_stop, args]; end
                def bgm_position; 321; end
                def bgs_play(*args); @calls << [:bgs_play, args]; end
                def bgs_fade(*args); @calls << [:bgs_fade, args]; end
                def bgs_stop(*args); @calls << [:bgs_stop, args]; end
                def me_play(*args); @calls << [:me_play, args]; end
                def me_fade(*args); @calls << [:me_fade, args]; end
                def me_stop(*args); @calls << [:me_stop, args]; end
                def se_play(*args); @calls << [:se_play, args]; end
                def se_stop(*args); @calls << [:se_stop, args]; end
              end
            end
            load ARGV[0]
            raise "RGSS Linker handshake failed" unless Win32API_Impl::RGSSLinker::RGSSLinker_Initialize.new.call([]) == 1
            raise "FmodEx handshake failed" unless Win32API_Impl::RGSSFmodEx::Init_FmodEx.new.call([]) == 1
            handle = FmodEx.bgm_play("Audio/BGM/Title", 80, 120, 42)
            raise "native BGM call count changed" unless Audio.calls.length == 1
            expected = [:bgm_play, ["Audio/BGM/Title", 80, 120, 42]]
            raise "native BGM arguments changed" unless Audio.calls[0] == expected
            raise "native position bridge failed" unless handle.get_position == 321
            handle.set_loop_points(10, 20)
            FmodEx.se_play("Audio/SE/Accept", 70, 100)
            raise "native SE bridge failed" unless Audio.calls[-1] == [:se_play, ["Audio/SE/Accept", 70, 100]]
            """,
            audioBridgeURL.path,
        ]
        audioValidator.standardOutput = audioOutput
        audioValidator.standardError = audioOutput
        try audioValidator.run()
        audioValidator.waitUntilExit()
        let audioDiagnostic = String(
            data: audioOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(audioValidator.terminationStatus, 0, audioDiagnostic)

        let validator = Process()
        let output = Pipe()
        validator.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        validator.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_uranium"
            class Snapshot
              attr_reader :height
              def initialize; @height = 384; end
            end
            NATIVE_URANIUM_SNAPSHOT = Snapshot.new
            module Graphics
              def self.snap_to_bitmap; NATIVE_URANIUM_SNAPSHOT; end
            end
            load ARGV[0]
            module Graphics
              def self.snap_to_bitmap; nil; end
            end
            load ARGV[1]
            field_bitmap = Graphics.snap_to_bitmap
            raise "trainer transition received nil" if field_bitmap.nil?
            raise "trainer transition height changed" unless field_bitmap.height / 2 == 192
            raise "poke alias diverged" unless Graphics.poke_snap_to_bitmap.equal?(NATIVE_URANIUM_SNAPSHOT)
            raise "mkxp alias diverged" unless Graphics.mkxp_snap_to_bitmap.equal?(NATIVE_URANIUM_SNAPSHOT)
            """,
            preloadURL.path,
            postloadURL.path,
        ]
        validator.standardOutput = output
        validator.standardError = output
        try validator.run()
        validator.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(validator.terminationStatus, 0, diagnostic)
    }

    func testPrepareLaunchRegeneratesAndReusesRuntimeBasedOnCompatibilityManifest() async throws {
        let directory = try temporaryGame(named: "Pokemon Runtime Manifest")
        try makeXPProject(at: directory, title: "Pokemon Runtime Manifest")
        try writeBinaryScriptPackMarkers(
            [
                "PokemonControls",
                "Controles",
                "Scene_Intro",
                "EventScene",
                "TilemapXP"
            ],
            to: directory
        )

        let gameID = UUID()
        let request = makeXPLaunchRequest(
            at: directory,
            title: "Pokemon Runtime Manifest",
            runtimeProfile: .default(for: .rgssXP),
            gameID: gameID
        )
        let session = RGSSRuntimeSession()

        let firstPrepared = try await session.prepareLaunch(for: request)
        XCTAssertEqual(firstPrepared.environment["MKXPZ_RUNTIME_CACHE_STATUS"], "regenerated")

        let manifestURL = firstPrepared.workingDirectory.appendingPathComponent("compatibility_manifest.json", isDirectory: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path(percentEncoded: false)))

        let secondPrepared = try await session.prepareLaunch(for: request)
        XCTAssertEqual(secondPrepared.environment["MKXPZ_RUNTIME_CACHE_STATUS"], "reused")
        XCTAssertNotNil(secondPrepared.preflightDiagnostics.first(where: {
            $0.source == "runtime_cache_status" && $0.message.contains("reused")
        }))

        try Data("{}".utf8).write(to: manifestURL, options: .atomic)
        let thirdPrepared = try await session.prepareLaunch(for: request)
        XCTAssertEqual(thirdPrepared.environment["MKXPZ_RUNTIME_CACHE_STATUS"], "regenerated")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: thirdPrepared.workingDirectory
                    .appendingPathComponent("compatibility", isDirectory: true)
                    .appendingPathComponent("inoritilemapfix_postload.rb", isDirectory: false)
                    .path(percentEncoded: false)
            )
        )
        XCTAssertNotNil(
            thirdPrepared.compatibilityPreloadScriptURLs.first(where: { $0.lastPathComponent == "pokeinput.rb" })
        )
        // The regenerated pokeinput.rb adds no direction or Intro equivalences (TI5).
        try assertMacStubBehaviour(["TI5"], in: thirdPrepared)
    }

    func testDebugCompatOverrideFiltersOnlyRequestedBasenames() async throws {
        let directory = try temporaryGame(named: "Pokemon Debug Compat Filter")
        try makeXPProject(at: directory, title: "Pokemon Debug Compat Filter")
        try writeBinaryScriptPackMarkers(
            [
                "PSystem_Controls",
                "Controles",
                "Walk_Run",
                "TurboNuevo",
                "PScreen_HallOfFame"
            ],
            to: directory
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Debug Compat Filter",
                runtimeProfile: .default(for: .rgssXP)
            ),
            processEnvironment: [
                "RPGMR_DEBUG_DISABLE_COMPAT": " essentials_walk_run_postload.rb , pokeinput.rb "
            ]
        )

        XCTAssertFalse(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent).contains("pokeinput.rb"))
        XCTAssertTrue(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent).contains("pokefix.rb"))
        XCTAssertTrue(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent).contains("inoritilemapfix.rb"))
        XCTAssertFalse(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("essentials_walk_run_postload.rb"))
        XCTAssertTrue(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("essentials_scene_map_postload.rb"))
        XCTAssertEqual(prepared.environment["RPGMR_DEBUG_DISABLE_COMPAT"], "essentials_walk_run_postload.rb,pokeinput.rb")
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: {
            $0.source == "compat_override" &&
            $0.message.contains("essentials_walk_run_postload.rb, pokeinput.rb")
        }))
    }

    func testModernEssentialsInheritsGamePacingAndMigratesLegacyVisualDefaults() async throws {
        let directory = try temporaryGame(named: "Pokemon Modern Config")
        try makeXPProject(at: directory, title: "Pokemon Modern Config")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('bootstrap moderno config')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try """
        {
          "windowTitle": "Pokemon Modern Config Deluxe",
          "defScreenW": 512,
          "defScreenH": 384,
          "syncToRefreshrate": true,
          "vsync": true,
          "enableBlitting": true
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30
        runtimeProfile.rgssFramePacingMode = .legacyFixed
        runtimeProfile.integerScalingActive = true
        runtimeProfile.integerScalingLastMile = false

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Pokemon Modern Config",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .manual,
                detectedBundledRubyVersion: "3.3.0",
                recommendedRubyVersion: .ruby30,
                runtimeRecommendationReason: "Proyecto moderno con preload propio.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(prepared.compatibilityPreloadScriptURLs.map(\.lastPathComponent), [
            "essentials_control_config_preload.rb",
            "essentials_http_json_compat.rb",
            "pokefix.rb",
            "inoritilemapfix.rb"
        ])
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb"
        ])
        XCTAssertEqual(config["windowTitle"] as? String, "Pokemon Modern Config Deluxe")
        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, true)
        XCTAssertEqual(config["vsync"] as? Bool, true)
        let soundFontPath = try XCTUnwrap(config["midiSoundFont"] as? String)
        XCTAssertEqual(URL(fileURLWithPath: soundFontPath).lastPathComponent, "soundfont.sf2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: soundFontPath))
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["integerScalingActive"] as? Bool, false)
        XCTAssertEqual(config["integerScalingLastMile"] as? Bool, true)
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("evita el fixedFramerate=40 heredado") }))
    }

    func testGameFontSubstitutionsWinOverTheArialFallbacks() async throws {
        let directory = try temporaryGame(named: "Font Substitutions")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Font Substitutions")
        // The engine compares families without case and keeps the last entry.
        try """
        { "fontSub": ["arial>MyGameFont", "Tahoma>MyGameFont", "Arial Black>Liberation Sans"] }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Font Substitutions",
                runtimeProfile: .default(for: .rgssXP)
            )
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fontSub"] as? [String], [
            "arial>MyGameFont",
            "Tahoma>MyGameFont",
            "Arial Black>Liberation Sans",
            "Arial Narrow>Liberation Sans"
        ])
    }

    func testManualRuby19RGSSLaunchUsesUnifiedClassicBootstrap() async throws {
        let directory = try temporaryGame(named: "Pokemon Ruby19")
        try makeXPProject(at: directory, title: "Pokemon Ruby19")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("PBS"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('ruby19 preload')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby19

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Pokemon Ruby19",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .manual,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil,
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        XCTAssertEqual(prepared.requestedRunnerVariant, .ruby19)
        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby19)
        XCTAssertEqual(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent), [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "save_folder.rb",
            "ruby19corecompat.rb",
            "ruby19warningfilter.rb"
        ])
        XCTAssertEqual(prepared.conventionalGamePreloadURL?.lastPathComponent, "preload.rb")
        let coreCompatURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby19corecompat.rb" }))
        // There is no Ruby 1.9 validator; Ruby 3.1 gets the same script and lacks the same methods.
        try validateRubyCoreCompatBehavior(at: coreCompatURL, runnerVariant: .ruby30)
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("essentialsXPModernPreload") }))
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb",
            "inoritilemapfix_postload.rb"
        ])
    }

    func testModernCoreCompatAndWarningFilterScriptsAreSeparatedAndValid() async throws {
        let directory = try temporaryGame(named: "Pokemon Ruby30 Syntax")
        try makeXPProject(at: directory, title: "Pokemon Ruby30 Syntax")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0"), withIntermediateDirectories: true, attributes: nil)
        try "MKXP.puts('ruby30 syntax preload')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Pokemon Ruby30 Syntax",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .manual,
                detectedBundledRubyVersion: "3.3.0",
                recommendedRubyVersion: .ruby30,
                runtimeRecommendationReason: "Proyecto moderno con preload propio.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        let coreCompatURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby30corecompat.rb" }))
        let warningFilterURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby30warningfilter.rb" }))
        let coreCompat = try String(contentsOf: coreCompatURL, encoding: .utf8)
        let warningFilter = try String(contentsOf: warningFilterURL, encoding: .utf8)
        XCTAssertTrue(coreCompat.contains("RUNNER_RUBY30_LEGACY_COMPAT"))
        XCTAssertTrue(coreCompat.contains("def self.exists?(*args, &block)"))
        XCTAssertFalse(coreCompat.contains("define_singleton_method(:exists?)"))
        XCTAssertTrue(coreCompat.contains("if respond_to?(:exist?)"))
        XCTAssertTrue(coreCompat.contains("FileTest.directory?(args.first)"))
        XCTAssertTrue(coreCompat.contains("FileTest.exist?(args.first)"))
        XCTAssertFalse(coreCompat.contains("CodexRuntimeWarningPolicy"))
        XCTAssertTrue(warningFilter.contains("CodexRuntimeWarningPolicy"))
        XCTAssertEqual(
            warningFilter.components(separatedBy: "ruby2_keywords(:warn)").count - 1,
            2
        )
        XCTAssertFalse(warningFilter.contains("install!unless"))
        XCTAssertFalse(warningFilter.contains("install!if"))
        let ruby30ValidatorURL = try bundledRubyValidator(for: .ruby30)
        try assertRubySyntaxOK(fileURL: coreCompatURL, validatorURL: ruby30ValidatorURL)
        // The folder brings Ruby 3.3, which has no Object#id.
        try validateRubyCoreCompatBehavior(at: coreCompatURL, runnerVariant: .ruby30, objectsHaveID: false)
        try validateRubySyntax(at: warningFilterURL)

        let warningValidator = Process()
        let warningOutput = Pipe()
        warningValidator.executableURL = ruby30ValidatorURL
        warningValidator.arguments = [
            "-e",
            """
            class Capture
              attr_reader :text
              def initialize; @text = ""; end
              def write(value); @text << value.to_s; value.to_s.length; end
              def flush; end
              def sync; false; end
              def sync=(_value); end
              def tty?; false; end
            end
            CAPTURE = Capture.new
            $stderr = CAPTURE
            begin
              load ARGV[0]
              Warning[:deprecated] = true if Warning.respond_to?(:[]=)
              Warning.warn("realidea category forwarding\\n", category: :deprecated)
              Kernel.warn("realidea kernel forwarding", uplevel: 0, category: :deprecated)
              Warning.warn("File.exists? has been deprecated\\n", category: :deprecated)
              $stderr.flush
              raise "Warning.warn keyword output missing" unless CAPTURE.text.include?("realidea category forwarding")
              raise "Kernel.warn keyword output missing" unless CAPTURE.text.include?("realidea kernel forwarding")
              raise "known warning was not suppressed" if CAPTURE.text.include?("File.exists? has been deprecated")
            rescue Exception => error
              STDOUT.write("#{error.class}: #{error.message}\\n")
              STDOUT.write(error.backtrace.join("\\n"))
              STDOUT.write("\\n")
              exit 1
            end
            """,
            warningFilterURL.path,
        ]
        warningValidator.standardOutput = warningOutput
        warningValidator.standardError = warningOutput
        try warningValidator.run()
        warningValidator.waitUntilExit()
        let warningDiagnostic = String(
            data: warningOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(warningValidator.terminationStatus, 0, warningDiagnostic)
    }

    func testRuby18CoreCompatRunsOnPackagedRuby18() async throws {
        let directory = try temporaryGame(named: "Pokemon Ruby18 Core Compat")
        try makeXPProject(at: directory, title: "Pokemon Ruby18 Core Compat")

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Ruby18 Core Compat",
                runtimeProfile: .default(for: .rgssXP)
            )
        )

        let coreCompatURL = try XCTUnwrap(
            prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "ruby18corecompat.rb" })
        )
        let coreCompat = try String(contentsOf: coreCompatURL, encoding: .utf8)
        let ruby18ValidatorURL = try bundledRubyValidator(for: .ruby18)

        XCTAssertTrue(coreCompat.contains("def self.exists?(*args, &block)"))
        XCTAssertFalse(coreCompat.contains("define_singleton_method(:exists?)"))
        try assertRubySyntaxOK(fileURL: coreCompatURL, validatorURL: ruby18ValidatorURL)
        try validateRubyCoreCompatBehavior(at: coreCompatURL, runnerVariant: .ruby18)
    }

    func testRunnerArtifactsUseVariantSpecificEmbeddedRubyDylibs() throws {
        let expectations: [(variant: MKXPRunnerVariant, dylib: String)] = [
            (.ruby18, "libruby.1.8.7.dylib"),
            (.ruby19, "libruby.1.9.1.dylib"),
            (.ruby30, "libruby.3.1.dylib")
        ]

        for expectation in expectations {
            let bundleURL = try runnerArtifactBundleURL(for: expectation.variant)
            let metadata = try runnerArtifactMetadata(for: expectation.variant)
            let executableURL = try XCTUnwrap(
                FileManager.default.contentsOfDirectory(
                    at: bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true),
                    includingPropertiesForKeys: nil
                ).first
            )
            let dependencies = try otoolDependencies(for: executableURL)
            let dylibPath = bundleURL
                .appendingPathComponent("Contents/Frameworks", isDirectory: true)
                .appendingPathComponent(expectation.dylib, isDirectory: false)
            let ambiguousClassicPath = bundleURL
                .appendingPathComponent("Contents/Frameworks", isDirectory: true)
                .appendingPathComponent("libruby.3.1.dylib", isDirectory: false)

            XCTAssertTrue(FileManager.default.fileExists(atPath: dylibPath.path(percentEncoded: false)))
            XCTAssertEqual(metadata.embeddedRubyDylib, expectation.dylib)
            XCTAssertTrue(dependencies.contains("@rpath/\(expectation.dylib)"), dependencies)
            if expectation.variant != .ruby30 {
                XCTAssertFalse(dependencies.contains("@rpath/libruby.3.1.dylib"), dependencies)
                XCTAssertFalse(FileManager.default.fileExists(atPath: ambiguousClassicPath.path(percentEncoded: false)))
            }
            if expectation.variant == .ruby18 {
                let binaryStrings = try stringsOutput(for: executableURL)
                XCTAssertTrue(binaryStrings.contains("RGSS Eval breadcrumb:"), binaryStrings)
                XCTAssertTrue(binaryStrings.contains("RGSS Eval exception:"), binaryStrings)
            }
        }
    }

    func testNonEssentialsXPDoesNotInjectParityScripts() async throws {
        let directory = try temporaryGame(named: "Fluido Sin Pokemon")
        try makeXPProject(at: directory, title: "Fluido Sin Pokemon")
        let runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        var compatibility = CompatibilityProfile.default(pokemonEssentialsLikely: false)
        compatibility.pokemonEssentialsFixes = false
        compatibility.inoriTilemapFix = false

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Fluido Sin Pokemon",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .automatic,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil,
                compatibilityProfile: compatibility,
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        XCTAssertTrue(prepared.compatibilityPreloadScriptURLs.isEmpty)
        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb"
        ])
        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["enableBlitting"] as? Bool, false)
        XCTAssertEqual(config["defScreenW"] as? Int, 640)
        XCTAssertEqual(config["defScreenH"] as? Int, 480)
        XCTAssertEqual(config["integerScalingActive"] as? Bool, false)
        XCTAssertEqual(config["integerScalingLastMile"] as? Bool, true)
    }

    func testForcedEssentialsParityWithoutSignalsStaysPlainRGSSXP() async throws {
        let directory = try temporaryGame(named: "Fluido Forzado")
        try makeXPProject(at: directory, title: "Fluido Forzado")
        var compatibility = CompatibilityProfile.default(pokemonEssentialsLikely: false)
        compatibility.pokemonEssentialsParityOverlay = true

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: LaunchRequest(
                gameID: UUID(),
                gameTitle: "Fluido Forzado",
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: .default(for: .rgssXP),
                runtimeSelectionMode: .automatic,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil,
                compatibilityProfile: compatibility,
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )
        )

        XCTAssertEqual(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent), [
            "unicode_bitmap_fallback_postload.rb"
        ])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("plainRGSSXP") }))
    }

    func testParsesGameMKXPConfigWithJSONCAndWindows1252Encoding() async throws {
        let directory = try temporaryGame(named: "Pokemon Config CP1252")
        try makeXPProject(at: directory, title: "Pokemon Config CP1252")
        let rawConfig = """
        {
          // comentario
          "windowTitle": "Pokémon Fluido",
          "defScreenW": 512,
          "defScreenH": 384,
          "syncToRefreshrate": true,,
          "vsync": true,
          "enableBlitting": true,
        }
        """
        var encodedConfig = Data([0xEF, 0xBB, 0xBF])
        encodedConfig.append(try XCTUnwrap(rawConfig.data(using: .windowsCP1252)))
        try encodedConfig.write(to: directory.appendingPathComponent("mkxp.json"))

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Config CP1252", runtimeProfile: .default(for: .rgssXP))
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["windowTitle"] as? String, "Pokémon Fluido")
        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, true)
        XCTAssertEqual(config["vsync"] as? Bool, true)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
    }

    func testParsesGameMKXPConfigWithCRLFJSONCComments() async throws {
        let directory = try temporaryGame(named: "Pokemon Config CRLF")
        try makeXPProject(at: directory, title: "Pokemon Config CRLF")
        let rawConfig = "{\r\n    // comentario\r\n    \"syncToRefreshrate\": true,\r\n    \"vsync\": true,\r\n    \"enableBlitting\": true\r\n}\r\n"
        try rawConfig.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Config CRLF", runtimeProfile: .default(for: .rgssXP))
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, true)
        XCTAssertEqual(config["vsync"] as? Bool, true)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
    }

    func testLegacyFixedEssentialsPromotesRuntimeDefaultEvenWithStaleDefaultCustom40() async throws {
        let directory = try temporaryGame(named: "Pokemon Legacy Migration")
        try makeXPProject(at: directory, title: "Pokemon Legacy Migration")
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .legacyFixed
        runtimeProfile.customFixedFramerate = 40

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Legacy Migration", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: { $0.message.contains("evita el fixedFramerate=40 heredado") }))
    }

    func testLegacyInputEssentialsDoesNotReinheritRefreshSyncFromGameConfig() async throws {
        let directory = try temporaryGame(named: "Pokemon Legacy Refresh Sync")
        try makeXPProject(at: directory, title: "Pokemon Legacy Refresh Sync")
        try "MKXP.puts('legacy preload')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try """
        {
          "syncToRefreshrate": true,
          "vsync": true,
          "frameSkip": true
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Legacy Refresh Sync", runtimeProfile: .default(for: .rgssXP))
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: {
            $0.source == "frame_pacing_configuration" &&
            $0.message.contains("runtimeMode=runtime_frame_rate") &&
            $0.message.contains("syncToRefreshrate=off")
        }))
    }

    func testCustom40LegacyInputEssentialsDoesNotReinheritRefreshSyncFromGameConfig() async throws {
        let directory = try temporaryGame(named: "Pokemon Legacy Custom 40")
        try makeXPProject(at: directory, title: "Pokemon Legacy Custom 40")
        try "MKXP.puts('legacy preload custom')\n".write(
            to: directory.appendingPathComponent("preload.rb"),
            atomically: true,
            encoding: .utf8
        )
        try """
        {
          "syncToRefreshrate": true,
          "vsync": true
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 40
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Legacy Custom 40", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: {
            $0.source == "frame_pacing_configuration" &&
            $0.message.contains("runtimeMode=runtime_frame_rate") &&
            $0.message.contains("syncToRefreshrate=off")
        }))
    }

    func testCertifiedAnilMatchesOriginal60FPSClockOnMetalWithoutFrameSkip() async throws {
        let directory = try temporaryGame(named: "Pokemon Anil")
        try makeXPProject(at: directory, title: "Pokemon Anil")
        try makeCertifiedAnilTitleAssets(at: directory)
        try """
        {
          "fixedFramerate": 60,
          "syncToRefreshrate": true,
          "vsync": true,
          "frameSkip": true
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.preferMetalRenderer = true
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 40
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Anil",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: "3.3.0",
            recommendedRubyVersion: .ruby30,
            runtimeRecommendationReason: "Pokemon Añil certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fixedFramerate"] as? Int, 60)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
        XCTAssertEqual(config["preferMetalRenderer"] as? Bool, true)
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "frame_pacing_configuration" &&
            $0.message.contains("runtimeMode=fixed_framerate") &&
            $0.message.contains("fixedFramerate=60") &&
            $0.message.contains("frameSkip=off")
        }))
        let clockDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: {
            $0.source == "pokemon_anil_60fps_clock_match_patch"
        }))
        XCTAssertTrue(clockDiagnostic.message.contains("patch_id=pokemon_anil_60fps_clock_match_v1"))
        XCTAssertTrue(clockDiagnostic.message.contains("target=pokemon_anil"))
        XCTAssertTrue(clockDiagnostic.message.contains("reason=match_original_mkxp_60fps"))
    }

    func testCertifiedPokemonZStandaloneParityUsesRuntimePacingWithoutFrameSkip() async throws {
        let directory = try temporaryGame(named: "Pokemon Z")
        try makeXPProject(at: directory, title: "Pokemon Z")
        try makeCertifiedPokemonZTitleAssets(at: directory)
        try """
        {
          "fixedFramerate": 60,
          "syncToRefreshrate": true,
          "vsync": true,
          "frameSkip": true
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = nil
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Z",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: "Pokemon Z certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertNil(config["frameSkip"])
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "frame_pacing_configuration" &&
            $0.message.contains("runtimeMode=standalone_runtime_frame_rate") &&
            $0.message.contains("fixedFramerate=runtime") &&
            $0.message.contains("frameSkip=off")
        }))
    }

    func testCertifiedLegacyProfilesUseStable40FPSWithoutFrameSkip() async throws {
        let fixtures: [(title: String, configure: (URL) throws -> Void)] = [
            ("Pokemon Iberia", makeCertifiedLukaTitleAssets),
            ("Pokemon Opalo", makeCertifiedOpaloTitleAssets),
            ("Pokemon Titan", makeCertifiedLukaTitleAssets)
        ]

        for fixture in fixtures {
            let directory = try temporaryGame(named: fixture.title)
            try makeXPProject(at: directory, title: fixture.title)
            try fixture.configure(directory)
            try """
            {
              "fixedFramerate": 60,
              "syncToRefreshrate": true,
              "vsync": true,
              "frameSkip": true
            }
            """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rgssFramePacingMode = .custom
            runtimeProfile.customFixedFramerate = nil
            runtimeProfile.customSyncToRefreshrate = false
            runtimeProfile.customVSync = false
            runtimeProfile.customFrameSkip = false

            let request = LaunchRequest(
                gameID: UUID(),
                gameTitle: fixture.title,
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .automatic,
                runtimeBackend: .nativeMKXP,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: .ruby18,
                runtimeRecommendationReason: "\(fixture.title) certificado: runtime compatible macOS.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )

            let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)

            let data = try Data(contentsOf: prepared.configURL)
            let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(config["fixedFramerate"] as? Int, 40, fixture.title)
            XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false, fixture.title)
            XCTAssertEqual(config["vsync"] as? Bool, false, fixture.title)
            XCTAssertEqual(config["frameSkip"] as? Bool, false, fixture.title)
            XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
                $0.source == "frame_pacing_configuration" &&
                $0.message.contains("runtimeMode=fixed_framerate") &&
                $0.message.contains("frameSkip=off")
            }), fixture.title)
        }
    }

    func testCertifiedCompatibilityProfilesInstallSafeGameplayPerformancePostload() async throws {
        let fixtures: [(title: String, configure: (URL) throws -> Void, ruby: RGSSRubyVersion?, bundledRuby: String?)] = [
            ("Pokemon Anil", makeCertifiedAnilTitleAssets, .ruby30, "3.3.0"),
            ("Pokemon Iberia", makeCertifiedLukaTitleAssets, .ruby18, nil),
            ("Pokemon Opalo", makeCertifiedOpaloTitleAssets, .ruby18, nil),
            ("Pokemon Titan", makeCertifiedLukaTitleAssets, .ruby18, nil)
        ]

        for fixture in fixtures {
            let directory = try temporaryGame(named: fixture.title)
            try makeXPProject(at: directory, title: fixture.title)
            try fixture.configure(directory)

            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rgssFramePacingMode = .custom
            runtimeProfile.customFixedFramerate = fixture.title == "Pokemon Anil" ? 60 : nil
            runtimeProfile.customSyncToRefreshrate = false
            runtimeProfile.customVSync = false
            runtimeProfile.customFrameSkip = false

            let request = LaunchRequest(
                gameID: UUID(),
                gameTitle: fixture.title,
                engine: .rgssXP,
                runtimeKind: .rgss,
                resolvedRootURL: directory,
                entrypointURL: nil,
                runtimeProfile: runtimeProfile,
                runtimeSelectionMode: .automatic,
                runtimeBackend: .nativeMKXP,
                detectedBundledRubyVersion: fixture.bundledRuby,
                recommendedRubyVersion: fixture.ruby,
                runtimeRecommendationReason: "\(fixture.title) certificado: runtime compatible macOS.",
                compatibilityProfile: .default(pokemonEssentialsLikely: true),
                rtpURL: nil,
                saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
            )

            let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)
            let postloadURL = try XCTUnwrap(
                prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "compat_gameplay_performance_postload.rb" }),
                "\(fixture.title) should install gameplay performance postload"
            )
            let postload = try String(contentsOf: postloadURL, encoding: .utf8)

            XCTAssertTrue(postload.contains("module CodexGameplayPerformanceCompat"), fixture.title)
            XCTAssertTrue(postload.contains("compat_gameplay_perf_probe"), fixture.title)
            XCTAssertTrue(postload.contains("compat_frame_gap_probe"), fixture.title)
            XCTAssertTrue(postload.contains("compat_dash_state_probe"), fixture.title)
            XCTAssertTrue(postload.contains("def dash_input_active?"), fixture.title)
            XCTAssertTrue(postload.contains("sample_dash_state if telemetry_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("compat_ruby_gc_probe"), fixture.title)
            XCTAssertTrue(postload.contains("legacy_gc_smoothing_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("smooth_legacy_gc(now)"), fixture.title)
            XCTAssertTrue(postload.contains("disable_for_movement"), fixture.title)
            XCTAssertTrue(postload.contains("collect_on_idle"), fixture.title)
            XCTAssertTrue(postload.contains("compat_asset_io_probe"), fixture.title)
            XCTAssertTrue(postload.contains("compat_asset_io_top_probe"), fixture.title)
            XCTAssertTrue(postload.contains("MKXPZ_ENABLE_COMPAT_PROFILING"), fixture.title)
            XCTAssertTrue(postload.contains("MKXPZ_COMPAT_PROFILE_MODE"), fixture.title)
            XCTAssertTrue(postload.contains("compat_ruby_hotspot_probe"), fixture.title)
            XCTAssertTrue(postload.contains("CodexRubyHotspotProfiler"), fixture.title)
            XCTAssertTrue(postload.contains("alias_name_for"), fixture.title)
            XCTAssertTrue(postload.contains("@installed_hooks"), fixture.title)
            XCTAssertTrue(postload.contains("profiling_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("MAINTENANCE_FRAME_INTERVAL = 8"), fixture.title)
            XCTAssertTrue(postload.contains("def start_frame"), fixture.title)
            XCTAssertTrue(postload.contains("return if !profiling_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("@maintenance_frame_count += 1"), fixture.title)
            XCTAssertFalse(postload.contains("CodexRubyHotspotProfiler.emit_if_due(Time.now.to_f)"), fixture.title)
            XCTAssertTrue(postload.contains("CodexRubyHotspotProfiler.install_all if CodexGameplayPerformanceCompat.profiling_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("def frame_hook_required?"), fixture.title)
            XCTAssertTrue(postload.contains("telemetry_enabled? || profiling_enabled? || legacy_gc_smoothing_enabled?"), fixture.title)
            XCTAssertTrue(postload.contains("CodexGameplayPerformanceCompat.frame_hook_required?"), fixture.title)
            XCTAssertFalse(postload.contains("def update_events"), fixture.title)
            XCTAssertFalse(postload.contains("def update_character_sprites"), fixture.title)
            XCTAssertFalse(postload.contains("install_overlay_hook"), fixture.title)
            XCTAssertFalse(postload.contains("codex_gameplay_perf_cached_bitmap"), fixture.title)
            XCTAssertFalse(postload.contains("def set_movement_type"), fixture.title)
            try validateRubySyntax(at: postloadURL)
            try validateDashStateTelemetryBehavior(at: postloadURL)

            if fixture.title == "Pokemon Anil" {
                XCTAssertFalse(
                    prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("certified_legacy_walk_run_postload.rb")
                )
                try validatePokemonAnilPerformanceHotPathBehavior(at: postloadURL)
                let networkPostloadURL = try XCTUnwrap(
                    prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "pokemon_anil_network_offline_postload.rb" }),
                    "Pokemon Añil should install its offline Cable Club postload"
                )
                let networkPostload = try String(contentsOf: networkPostloadURL, encoding: .utf8)
                XCTAssertTrue(networkPostload.contains("module CodexPokemonAnilNetworkOffline"))
                XCTAssertTrue(networkPostload.contains("compat_network_feature_disabled"))
                XCTAssertTrue(networkPostload.contains("socket.so"))
                XCTAssertTrue(networkPostload.contains("class TCPSocket"))
                XCTAssertTrue(networkPostload.contains("host_update_request game=pokemon_anil"))
                XCTAssertTrue(networkPostload.contains("def system(command, *args)"))
                XCTAssertTrue(networkPostload.contains("def popen(command, *args, &block)"))
                try validateRubySyntax(at: networkPostloadURL)
                try validatePokemonAnilUpdaterBridgeBehavior(
                    at: networkPostloadURL
                )

                let dashPostloadURL = try XCTUnwrap(
                    prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "pokemon_anil_dash_pacing_postload.rb" }),
                    "Pokemon Añil should install its dedicated dash pacing postload"
                )
                let dashPostload = try String(contentsOf: dashPostloadURL, encoding: .utf8)
                XCTAssertTrue(dashPostload.contains("module CodexPokemonAnilDashPacing"))
                XCTAssertFalse(dashPostload.contains("compat_player_movement_probe"))
                XCTAssertFalse(dashPostload.contains("tiles_per_second="))
                XCTAssertTrue(dashPostload.contains("MAX_MOVE_SPEED = 4.0"))
                XCTAssertTrue(dashPostload.contains("MOVE_TIME = 0.125"))
                XCTAssertTrue(dashPostload.contains("Graphics.frame_rate = 60"))
                XCTAssertTrue(dashPostload.contains("pokemon_anil_60fps_clock_match_v1"))
                XCTAssertTrue(dashPostload.contains("move_speed="))
                XCTAssertTrue(dashPostload.contains("on_foot?"))
                XCTAssertTrue(dashPostload.contains("module GamePlayerMovementTypePatch"))
                XCTAssertTrue(dashPostload.contains("Game_Player.prepend(GamePlayerMovementTypePatch)"))
                XCTAssertTrue(dashPostload.contains("clamp_running_movement"))
                XCTAssertTrue(dashPostload.contains("event=installed strategy=prepend"))
                XCTAssertTrue(dashPostload.contains("event=first_clamp"))
                XCTAssertFalse(dashPostload.contains("alias "))
                XCTAssertFalse(dashPostload.contains("def update"))
                XCTAssertFalse(dashPostload.contains("apply_player_dash_clamp"))
                XCTAssertFalse(dashPostload.contains("clamp_real_move_speed"))
                XCTAssertFalse(dashPostload.contains("clamp_distance_per_frame"))
                XCTAssertFalse(dashPostload.contains("distance_per_frame"))
                XCTAssertFalse(dashPostload.contains("real_move_speed"))
                XCTAssertFalse(dashPostload.contains("sync_move_time"))
                XCTAssertFalse(dashPostload.contains("codex_anil_dash_original"))
                XCTAssertFalse(dashPostload.contains("CodexPokemonAnilDashPacing.sample_player_movement"))
                try validateRubySyntax(at: dashPostloadURL)
                try validatePokemonAnilDashPacingBehavior(at: dashPostloadURL)
            } else {
                let legacyWalkRunURL = try XCTUnwrap(
                    prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "certified_legacy_walk_run_postload.rb" }),
                    "\(fixture.title) should install the profile-scoped native run-input bridge"
                )
                let legacyWalkRun = try String(contentsOf: legacyWalkRunURL, encoding: .utf8)
                XCTAssertTrue(legacyWalkRun.contains("certified_legacy_walk_run_input_v1"), fixture.title)
                XCTAssertTrue(legacyWalkRun.contains("codex_certified_run_input_active?"), fixture.title)
                XCTAssertTrue(legacyWalkRun.contains("Input.press?(Input::A)"), fixture.title)
                XCTAssertTrue(legacyWalkRun.contains("Input.press?(Input::C)"), fixture.title)
                XCTAssertTrue(legacyWalkRun.contains("PBTerrain.onlyWalk?(terrain)"), fixture.title)
                try validateRubySyntax(at: legacyWalkRunURL)
                try validateCertifiedLegacyWalkRunBehavior(at: legacyWalkRunURL, profile: fixture.title)

                let postloadNames = prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent)
                let walkRunIndex = try XCTUnwrap(postloadNames.firstIndex(of: "certified_legacy_walk_run_postload.rb"))
                let telemetryIndex = try XCTUnwrap(postloadNames.firstIndex(of: "compat_gameplay_performance_postload.rb"))
                XCTAssertLessThan(walkRunIndex, telemetryIndex, fixture.title)
                XCTAssertFalse(
                    prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("pokemon_anil_dash_pacing_postload.rb"),
                    "\(fixture.title) should not install the Añil dash pacing postload"
                )
                XCTAssertFalse(
                    prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("pokemon_anil_network_offline_postload.rb"),
                    "\(fixture.title) should not install the Añil network offline postload"
                )
            }
        }
    }

    func testCertifiedRuntimeStagingProfileDiagnosticIncludesManifestAndHelperFingerprint() async throws {
        let directory = try temporaryGame(named: "Pokemon Iberia")
        try makeXPProject(at: directory, title: "Pokemon Iberia")
        try makeCertifiedLukaTitleAssets(at: directory)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.screenSize = ScreenSize(width: 640, height: 480)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = nil
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Iberia",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: "Pokemon Iberia certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(for: request)
        let stagingDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: { $0.source == "compat_runtime_staging_profile" }))

        XCTAssertTrue(stagingDiagnostic.message.contains("profile=pokemon_iberia"))
        XCTAssertTrue(stagingDiagnostic.message.contains("generator=2026-07-24.5"))
        XCTAssertTrue(stagingDiagnostic.message.contains("flavor=certified"))
        XCTAssertTrue(stagingDiagnostic.message.contains("renderer=metal"))
        XCTAssertTrue(stagingDiagnostic.message.contains("profile_mode=normal"))
        XCTAssertTrue(stagingDiagnostic.message.contains("helper_sha256="))
        XCTAssertTrue(stagingDiagnostic.message.contains("postloads="))
        XCTAssertTrue(stagingDiagnostic.message.contains("compat_gameplay_performance_postload.rb"))
        XCTAssertTrue(stagingDiagnostic.message.contains("manifest=compatibility_manifest.json"))

        let rendererDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: { $0.source == "compat_renderer_selected" }))
        XCTAssertTrue(rendererDiagnostic.message.contains("renderer=metal"))
        XCTAssertTrue(rendererDiagnostic.message.contains("profile=pokemon_iberia"))
        XCTAssertTrue(rendererDiagnostic.message.contains("flavor=certified"))
        XCTAssertTrue(rendererDiagnostic.message.contains("ruby=ruby18"))
    }

    func testOnlyCertifiedProfilesWithOversizedTilesetsEnableRegion32() async throws {
        let fixtures: [(title: String, profile: String, expectedRegion32: Bool, expectedPatchID: String?, configure: (URL) throws -> Void)] = [
            ("Pokemon Iberia", "pokemon_iberia", true, "pokemon_iberia_large_bitmap_region32_v1", makeCertifiedLukaTitleAssets),
            ("Pokemon Titan", "pokemon_titan", true, "pokemon_titan_large_bitmap_region32_v1", makeCertifiedLukaTitleAssets),
            ("Pokemon Opalo", "pokemon_opalo", true, "pokemon_opalo_large_bitmap_region32_v1", makeCertifiedOpaloTitleAssets),
            ("Pokemon Africanvs", "pokemon_africanvs", true, "pokemon_africanvs_large_bitmap_region32_v1", makeCertifiedAfricanvsAssets)
        ]

        for fixture in fixtures {
            let directory = try temporaryGame(named: fixture.title)
            try makeXPProject(at: directory, title: fixture.title)
            try fixture.configure(directory)

            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rubyVersion = .ruby18
            let prepared = try await RGSSRuntimeSession().prepareLaunch(
                for: makeXPLaunchRequest(
                    at: directory,
                    title: fixture.title,
                    runtimeProfile: runtimeProfile
                ),
                processEnvironment: [:]
            )
            let configData = try Data(contentsOf: prepared.configURL)
            let config = try XCTUnwrap(JSONSerialization.jsonObject(with: configData) as? [String: Any])

            XCTAssertEqual(
                config["largeBitmapRegion32"] as? Bool,
                fixture.expectedRegion32,
                fixture.title
            )
            let prewarmURL = prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_iberia_initial_tileset_prewarm_postload.rb"
            })
            let patchDiagnostic = prepared.preflightDiagnostics.first(where: {
                $0.source == "pokemon_iberia_large_bitmap_region32_patch" ||
                    $0.source == "pokemon_titan_large_bitmap_region32_patch" ||
                    $0.source == "pokemon_opalo_large_bitmap_region32_patch" ||
                    $0.source == "pokemon_africanvs_large_bitmap_region32_patch"
            })
            XCTAssertTrue(
                prepared.preflightDiagnostics.first(where: {
                    $0.source == "compat_runtime_staging_profile"
                })?.message.contains("profile=\(fixture.profile)") == true,
                fixture.title
            )
            if fixture.profile == "pokemon_iberia" {
                let prewarmURL = try XCTUnwrap(prewarmURL, fixture.title)
                let prewarm = try String(contentsOf: prewarmURL, encoding: .utf8)
                XCTAssertTrue(prewarm.contains("POKEMON_IBERIA_INITIAL_TILESET_PREWARM_V1"), fixture.title)
                XCTAssertTrue(prewarm.contains("TARGET_TILESET = \"tileset\""), fixture.title)
                XCTAssertTrue(prewarm.contains("@retained_bitmap = bitmap"), fixture.title)
                XCTAssertTrue(prewarm.contains("pokemon_iberia_initial_tileset_prewarm_v1"), fixture.title)
                XCTAssertNotNil(patchDiagnostic, fixture.title)
                XCTAssertTrue(
                    patchDiagnostic?.message.contains("tilesets_256x40026_exceed_pixman_region16_range") == true,
                    fixture.title
                )
            } else {
                XCTAssertNil(prewarmURL, fixture.title)
            }
            if fixture.profile == "pokemon_africanvs" {
                XCTAssertTrue(
                    patchDiagnostic?.message.contains("tilesets_up_to_256x25000_require_mega_surface_region32") == true,
                    fixture.title
                )
            }
            if let expectedPatchID = fixture.expectedPatchID {
                XCTAssertNotNil(patchDiagnostic, fixture.title)
                XCTAssertTrue(
                    patchDiagnostic?.message.contains("patch_id=\(expectedPatchID)") == true,
                    fixture.title
                )
            } else {
                XCTAssertNil(patchDiagnostic, fixture.title)
            }
        }
    }

    func testPokemonAfricanvsUsesRuby18NativeTilemapAndGameOwnedPacing() async throws {
        let directory = try temporaryGame(named: "Poke\u{301}mon Africanvs Definitive Edition")
        try makeXPProject(at: directory, title: "Pokemon Africanvs")
        try makeCertifiedAfricanvsAssets(at: directory)
        try writeScriptPackMarkers(
            ["PSystem_Controls", "TilemapLoader", "CustomTilemap", "SynchronizedTilemap", "Turbo"],
            to: directory
        )
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent("rubyscreen.dll").path,
            contents: Data()
        )
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent("gif.dll").path,
            contents: Data()
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        runtimeProfile.screenSize = ScreenSize(width: 512, height: 384)
        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Africanvs",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"], "pokemon_africanvs")
        let configData = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: configData) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
        XCTAssertEqual(config["largeBitmapRegion32"] as? Bool, true)
        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        let runtimeGameFolder = try XCTUnwrap(config["gameFolder"] as? String)
        XCTAssertTrue(runtimeGameFolder.contains("/overlay/game-root"))
        XCTAssertTrue(
            prepared.preflightDiagnostics.contains { $0.source == "unicode_game_root_alias" }
        )
        XCTAssertEqual(
            URL(fileURLWithPath: runtimeGameFolder).resolvingSymlinksInPath().path,
            directory.resolvingSymlinksInPath().path
        )

        let postloadNames = prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent)
        XCTAssertTrue(postloadNames.contains("pokemon_africanvs_native_tilemap_postload.rb"))
        XCTAssertTrue(postloadNames.contains("pokemon_synchronized_static_autotile_sync_postload.rb"))
        XCTAssertTrue(postloadNames.contains("custom_legacy_input_postload.rb"))
        XCTAssertTrue(postloadNames.contains("certified_legacy_walk_run_postload.rb"))
        let nativePostloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first {
                $0.lastPathComponent == "pokemon_africanvs_native_tilemap_postload.rb"
            }
        )
        let nativePostload = try String(contentsOf: nativePostloadURL, encoding: .utf8)
        XCTAssertTrue(nativePostload.contains("setClass(SynchronizedTilemap)"))
        XCTAssertTrue(nativePostload.contains("pokemon_africanvs_native_tilemap_scroll_v1"))
        try validateRubySyntax(at: nativePostloadURL)

        XCTAssertTrue(
            prepared.preflightDiagnostics.contains {
                $0.source == "pokemon_africanvs_native_tilemap_scroll_patch" &&
                    $0.message.contains("game_owned_pacing")
            }
        )
        XCTAssertTrue(
            prepared.preflightDiagnostics.contains {
                $0.source == "frame_pacing_configuration" &&
                    $0.message.contains("runtimeMode=runtime_frame_rate")
            }
        )
        XCTAssertTrue(
            prepared.preflightDiagnostics.contains {
                $0.source == "windows_game_plugin_support" &&
                    $0.message.contains("Rubyscreen=nativeReplacement") &&
                    $0.message.contains("Gif=softStub")
            }
        )
    }

    func testLegacyPokemonProfilesUseSyntheticHomeAndKeepDocumentsProbesInSandbox() async throws {
        let fixtures: [(title: String, configure: (URL) throws -> Void)] = [
            ("Pokemon Iberia", makeCertifiedLukaTitleAssets),
            ("Pokemon Titan", makeCertifiedLukaTitleAssets),
            ("Pokemon Opalo", makeCertifiedOpaloTitleAssets)
        ]
        let realHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let normalizedDirectoryPath: (URL) -> String = { url in
            url.standardizedFileURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }

        for fixture in fixtures {
            let directory = try temporaryGame(named: fixture.title)
            try makeXPProject(at: directory, title: fixture.title)
            try fixture.configure(directory)

            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rubyVersion = .ruby18
            let request = makeXPLaunchRequest(
                at: directory,
                title: fixture.title,
                runtimeProfile: runtimeProfile
            )
            let prepared = try await RGSSRuntimeSession().prepareLaunch(
                for: request,
                processEnvironment: ["HOME": realHome.path(percentEncoded: false)]
            )

            let syntheticHome = try XCTUnwrap(
                prepared.environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) },
                fixture.title
            ).standardizedFileURL
            XCTAssertNotEqual(syntheticHome, realHome, fixture.title)
            XCTAssertEqual(prepared.environment["RPGMR_SYNTHETIC_HOME"], syntheticHome.path(percentEncoded: false), fixture.title)
            XCTAssertEqual(prepared.environment["RPGMR_REAL_HOME"], realHome.path(percentEncoded: false), fixture.title)
            let expectedSyntheticHome = prepared.workingDirectory
                .appendingPathComponent("overlay/home-v1", isDirectory: true)
                .standardizedFileURL
            XCTAssertEqual(syntheticHome, expectedSyntheticHome, fixture.title)

            let saveRoot = request.saveLocation.url.standardizedFileURL
            let documentsAlias = syntheticHome.appendingPathComponent("Documents/RGSS Game", isDirectory: true)
            let appSupportAlias = syntheticHome.appendingPathComponent("Library/Application Support/RGSS Game", isDirectory: true)
            XCTAssertEqual(
                normalizedDirectoryPath(URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: documentsAlias.path))),
                normalizedDirectoryPath(saveRoot),
                fixture.title
            )
            XCTAssertEqual(
                normalizedDirectoryPath(URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: appSupportAlias.path))),
                normalizedDirectoryPath(saveRoot),
                fixture.title
            )

            let writeProbe = syntheticHome.appendingPathComponent("Documents/writetest-(UUID().uuidString).tmp")
            try Data("probe".utf8).write(to: writeProbe, options: .atomic)
            XCTAssertTrue(writeProbe.path(percentEncoded: false).hasPrefix(syntheticHome.path(percentEncoded: false)), fixture.title)
            XCTAssertFalse(writeProbe.path(percentEncoded: false).hasPrefix(realHome.appendingPathComponent("Documents").path(percentEncoded: false)), fixture.title)

            let saveThroughLegacyPath = documentsAlias.appendingPathComponent("Game.rxdata")
            try Data("save".utf8).write(to: saveThroughLegacyPath, options: .atomic)
            XCTAssertEqual(
                try Data(contentsOf: saveRoot.appendingPathComponent("Game.rxdata")),
                Data("save".utf8),
                fixture.title
            )
            XCTAssertNotNil(prepared.preflightDiagnostics.first(where: {
                $0.source == "synthetic_home_v1" && $0.severity == .info
            }), fixture.title)
        }
    }

    func testSyntheticHomeRelaunchAcceptsTrailingSlashSymlinkWhenSaveRootIsNotEmpty() async throws {
        let fm = FileManager.default
        let directory = try temporaryGame(named: "Pokemon Iberia")
        try makeXPProject(at: directory, title: "Pokemon Iberia")
        try makeCertifiedLukaTitleAssets(at: directory)
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        let request = makeXPLaunchRequest(
            at: directory,
            title: "Pokemon Iberia",
            runtimeProfile: runtimeProfile
        )
        defer {
            try? fm.removeItem(at: directory.deletingLastPathComponent())
            try? fm.removeItem(at: request.saveLocation.url)
        }

        let session = RGSSRuntimeSession()
        let firstLaunch = try await session.prepareLaunch(for: request, processEnvironment: [:])
        defer { try? fm.removeItem(at: firstLaunch.workingDirectory) }
        let syntheticHome = try XCTUnwrap(
            firstLaunch.environment["RPGMR_SYNTHETIC_HOME"].map {
                URL(fileURLWithPath: $0, isDirectory: true)
            }
        )
        let documentsAlias = syntheticHome.appendingPathComponent("Documents/RGSS Game", isDirectory: true)
        let saveURL = documentsAlias.appendingPathComponent("Game.rxdata", isDirectory: false)
        try Data("non-empty-save".utf8).write(to: saveURL, options: .atomic)
        XCTAssertEqual(
            try Data(contentsOf: request.saveLocation.url.appendingPathComponent("Game.rxdata")),
            Data("non-empty-save".utf8)
        )

        let relaunched = try await session.prepareLaunch(for: request, processEnvironment: [:])
        XCTAssertEqual(relaunched.workingDirectory.standardizedFileURL, firstLaunch.workingDirectory.standardizedFileURL)
        XCTAssertEqual(
            try Data(contentsOf: request.saveLocation.url.appendingPathComponent("Game.rxdata")),
            Data("non-empty-save".utf8)
        )
        let directorySpelling = documentsAlias.path(percentEncoded: false)
        XCTAssertTrue(directorySpelling.hasSuffix("/"))
        let filesystemSpelling = String(directorySpelling.dropLast())
        let destination = try fm.destinationOfSymbolicLink(atPath: filesystemSpelling)
        XCTAssertEqual(
            URL(fileURLWithPath: destination).standardizedFileURL.path
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")),
            request.saveLocation.url.standardizedFileURL.path
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        )
    }

    func testCompatibilityProfilingModeIsExplicitAndOptIn() async throws {
        let directory = try temporaryGame(named: "Pokemon Opalo")
        try makeXPProject(at: directory, title: "Pokemon Opalo")
        try makeCertifiedLukaTitleAssets(at: directory)

        let normalPrepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Opalo", runtimeProfile: .default(for: .rgssXP)),
            processEnvironment: [:]
        )
        XCTAssertEqual(normalPrepared.environment["MKXPZ_COMPAT_PROFILE_MODE"], "normal")
        XCTAssertNil(normalPrepared.environment["MKXPZ_ENABLE_COMPAT_PROFILING"])
        XCTAssertTrue(
            normalPrepared.preflightDiagnostics.first(where: { $0.source == "compat_runtime_staging_profile" })?.message.contains("profile_mode=normal") == true
        )

        let profiledPrepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Opalo", runtimeProfile: .default(for: .rgssXP)),
            processEnvironment: ["RPGMR_COMPAT_PROFILE_MODE": "profile"]
        )
        XCTAssertEqual(profiledPrepared.environment["MKXPZ_COMPAT_PROFILE_MODE"], "profile")
        XCTAssertEqual(profiledPrepared.environment["MKXPZ_ENABLE_COMPAT_PROFILING"], "1")
        XCTAssertEqual(profiledPrepared.environment["MKXPZ_RGSS_TELEMETRY"], "1")
        XCTAssertTrue(
            profiledPrepared.preflightDiagnostics.first(where: { $0.source == "compat_runtime_staging_profile" })?.message.contains("profile_mode=profile") == true
        )
    }

    func testPokemonOpaloScopesTitleConfirmAwayFromNestedModeSelector() async throws {
        let directory = try temporaryGame(named: "Pokemon Opalo")
        try makeXPProject(at: directory, title: "Pokemon Opalo")
        try makeCertifiedOpaloTitleAssets(at: directory)
        try writeScriptPackMarkers(
            ["PSystem_Controls", "Scene_Intro", "IntroEventScene", "EventScene", "OpaloCard"],
            to: directory
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Opalo",
                runtimeProfile: .default(for: .rgssXP)
            ),
            processEnvironment: [:]
        )

        XCTAssertEqual(prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"], "pokemon_opalo")
        let patchDiagnostic = try XCTUnwrap(
            prepared.preflightDiagnostics.first(where: {
                $0.source == "pokemon_opalo_nested_confirm_scope_patch"
            })
        )
        XCTAssertTrue(patchDiagnostic.message.contains("pokemon_opalo_nested_confirm_scope_v1"))

        let postloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "custom_legacy_input_postload.rb"
            })
        )
        let postload = try String(contentsOf: postloadURL, encoding: .utf8)
        XCTAssertTrue(postload.contains("def codex_custom_legacy_opalo_nested_confirm_fix?"))
        XCTAssertTrue(postload.contains("def codex_custom_legacy_begin_title_polling!"))
        XCTAssertTrue(postload.contains("def codex_custom_legacy_end_title_polling!"))
        XCTAssertTrue(postload.contains("return false unless codex_custom_legacy_title_context?"))
        XCTAssertTrue(postload.contains("This must run before closeTitle enters PokemonLoad synchronously."))
        XCTAssertTrue(postload.contains("pokemon_opalo_nested_confirm_scope_v1"))
        try validatePokemonOpaloNestedSceneIntroConfirmBehavior(at: postloadURL)
    }

    func testPokemonOpaloUsesProfileScopedNativeTilemapWithoutInoriCustomTilemapHooks() async throws {
        let directory = try temporaryGame(named: "Pokemon Opalo")
        try makeXPProject(at: directory, title: "Pokemon Opalo")
        try makeCertifiedOpaloTitleAssets(at: directory)
        try writeScriptPackMarkers(
            ["PSystem_Controls", "Scene_Intro", "IntroEventScene", "EventScene", "OpaloCard"],
            to: directory
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        runtimeProfile.screenSize = ScreenSize(width: 640, height: 480)
        runtimeProfile.preferMetalRenderer = true
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 40
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Opalo",
                runtimeProfile: runtimeProfile
            ),
            processEnvironment: [:]
        )

        XCTAssertEqual(prepared.requestedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"], "pokemon_opalo")
        XCTAssertEqual(prepared.environment["MKXPZ_MACOS_METAL"], "1")

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fixedFramerate"] as? Int, 40)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
        XCTAssertEqual(config["preferMetalRenderer"] as? Bool, true)
        XCTAssertEqual(config["subImageFix"] as? Bool, true)
        XCTAssertFalse(prepared.preflightDiagnostics.contains(where: {
            $0.source == "pokemon_legacy_mega_tileset_direct_upload_patch"
        }))

        XCTAssertFalse(prepared.compatibilityPreloadScriptURLs.contains(where: {
            $0.lastPathComponent == "inoritilemapfix.rb"
        }))
        XCTAssertFalse(prepared.compatibilityPostloadScriptURLs.contains(where: {
            $0.lastPathComponent == "inoritilemapfix_postload.rb"
        }))
        XCTAssertTrue(prepared.compatibilityPostloadScriptURLs.contains(where: {
            $0.lastPathComponent == "custom_legacy_input_postload.rb"
        }))

        let nativeTilemapPostloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_opalo_native_tilemap_postload.rb"
            })
        )
        XCTAssertEqual(
            prepared.compatibilityPostloadScriptURLs.last?.lastPathComponent,
            "pokemon_synchronized_static_autotile_sync_postload.rb"
        )
        XCTAssertEqual(
            prepared.effectivePostloadScriptURLs.filter {
                $0.lastPathComponent == "pokemon_opalo_native_tilemap_postload.rb"
            }.count,
            1
        )

        let nativeTilemapPostload = try String(contentsOf: nativeTilemapPostloadURL, encoding: .utf8)
        XCTAssertTrue(nativeTilemapPostload.contains("pokemon_opalo_native_tilemap_scroll_v1"))
        XCTAssertTrue(nativeTilemapPostload.contains("MKXPZ_CERTIFIED_RUNTIME_PROFILE"))
        XCTAssertTrue(nativeTilemapPostload.contains("class TilemapLoader"))
        XCTAssertTrue(nativeTilemapPostload.contains("setClass(SynchronizedTilemap)"))
        XCTAssertFalse(nativeTilemapPostload.contains("setClass(CustomTilemap)"))
        XCTAssertTrue(nativeTilemapPostload.contains("pokemon_opalo_native_tilemap_scroll_v1 unavailable"))
        try validateRubySyntax(at: nativeTilemapPostloadURL)
        try validatePokemonOpaloNativeTilemapBehavior(at: nativeTilemapPostloadURL)
        let staticAutotileSyncURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: {
                $0.lastPathComponent == "pokemon_synchronized_static_autotile_sync_postload.rb"
            })
        )
        try validateRubySyntax(at: staticAutotileSyncURL)
        try validateSynchronizedStaticAutotileSyncBehavior(
            at: staticAutotileSyncURL,
            profile: "pokemon_opalo"
        )

        let patchDiagnostic = try XCTUnwrap(
            prepared.preflightDiagnostics.first(where: {
                $0.source == "pokemon_opalo_native_tilemap_scroll_patch"
            })
        )
        XCTAssertTrue(patchDiagnostic.message.contains("patch_id=pokemon_opalo_native_tilemap_scroll_v1"))
        XCTAssertTrue(patchDiagnostic.message.contains("target=pokemon_opalo"))
        XCTAssertTrue(patchDiagnostic.message.contains("reason=custom_tilemap_scroll_repaint_hitches"))
        XCTAssertTrue(patchDiagnostic.message.contains("regression=profile_scoped_native_tilemap_ruby18_metal_40fps"))
    }

    func testPokemonIberiaAndTitanUseIndependentProfileScopedNativeTilemaps() async throws {
        let fixtures: [(
            title: String,
            profile: String,
            otherProfile: String,
            postloadName: String,
            patchID: String,
            markerConstant: String,
            diagnosticSource: String,
            requestMapOptimizer: Bool
        )] = [
            (
                "Pokemon Iberia",
                "pokemon_iberia",
                "pokemon_titan",
                "pokemon_iberia_native_tilemap_postload.rb",
                "pokemon_iberia_native_tilemap_scroll_v1",
                "POKEMON_IBERIA_NATIVE_TILEMAP_SCROLL_V1",
                "pokemon_iberia_native_tilemap_scroll_patch",
                false
            ),
            (
                "Pokemon Titan",
                "pokemon_titan",
                "pokemon_iberia",
                "pokemon_titan_native_tilemap_postload.rb",
                "pokemon_titan_native_tilemap_scroll_v1",
                "POKEMON_TITAN_NATIVE_TILEMAP_SCROLL_V1",
                "pokemon_titan_native_tilemap_scroll_patch",
                true
            )
        ]

        for fixture in fixtures {
            let directory = try temporaryGame(named: fixture.title)
            try makeXPProject(at: directory, title: fixture.title)
            try makeCertifiedLukaTitleAssets(at: directory)

            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rubyVersion = .ruby18
            runtimeProfile.screenSize = ScreenSize(width: 640, height: 480)
            runtimeProfile.preferMetalRenderer = true
            runtimeProfile.rgssFramePacingMode = .custom
            runtimeProfile.customFixedFramerate = 40
            runtimeProfile.customSyncToRefreshrate = false
            runtimeProfile.customVSync = false
            runtimeProfile.customFrameSkip = false
            var compatibilityProfile = CompatibilityProfile.default(pokemonEssentialsLikely: true)
            compatibilityProfile.mapOptimizer = fixture.requestMapOptimizer

            let prepared = try await RGSSRuntimeSession().prepareLaunch(
                for: makeXPLaunchRequest(
                    at: directory,
                    title: fixture.title,
                    runtimeProfile: runtimeProfile,
                    compatibilityProfile: compatibilityProfile
                ),
                processEnvironment: [:]
            )

            XCTAssertEqual(prepared.requestedRunnerVariant, .ruby18, fixture.title)
            XCTAssertEqual(prepared.selectedRunnerVariant, .ruby18, fixture.title)
            XCTAssertEqual(
                prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"],
                fixture.profile,
                fixture.title
            )
            XCTAssertEqual(prepared.environment["MKXPZ_MACOS_METAL"], "1", fixture.title)

            let data = try Data(contentsOf: prepared.configURL)
            let config = try XCTUnwrap(
                JSONSerialization.jsonObject(with: data) as? [String: Any],
                fixture.title
            )
            XCTAssertEqual(config["fixedFramerate"] as? Int, 40, fixture.title)
            XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false, fixture.title)
            XCTAssertEqual(config["vsync"] as? Bool, false, fixture.title)
            XCTAssertEqual(config["frameSkip"] as? Bool, false, fixture.title)
            XCTAssertEqual(config["preferMetalRenderer"] as? Bool, true, fixture.title)
            XCTAssertEqual(config["subImageFix"] as? Bool, false, fixture.title)

            XCTAssertFalse(
                prepared.compatibilityPreloadScriptURLs.contains(where: {
                    $0.lastPathComponent == "inoritilemapfix.rb"
                }),
                fixture.title
            )
            XCTAssertFalse(
                prepared.compatibilityPreloadScriptURLs.contains(where: {
                    $0.lastPathComponent == "mapoptimizer.rb"
                }),
                "\(fixture.title) must not mix the native tilemap A/B with mapOptimizer"
            )
            XCTAssertFalse(
                prepared.compatibilityPostloadScriptURLs.contains(where: {
                    $0.lastPathComponent == "inoritilemapfix_postload.rb"
                }),
                fixture.title
            )

            let nativeCompatibilityPostloads = prepared.compatibilityPostloadScriptURLs.filter {
                $0.lastPathComponent == fixture.postloadName
            }
            XCTAssertEqual(nativeCompatibilityPostloads.count, 1, fixture.title)
            let nativeTilemapPostloadURL = try XCTUnwrap(
                nativeCompatibilityPostloads.first,
                fixture.title
            )
            XCTAssertEqual(
                prepared.effectivePostloadScriptURLs.filter {
                    $0.lastPathComponent == fixture.postloadName
                }.count,
                1,
                fixture.title
            )
            XCTAssertEqual(
                prepared.compatibilityPostloadScriptURLs.filter {
                    $0.lastPathComponent.contains("native_tilemap_postload.rb")
                }.map(\.lastPathComponent),
                [fixture.postloadName],
                "\(fixture.title) must not receive another game's native tilemap patch"
            )
            let staticAutotileSyncURL = try XCTUnwrap(
                prepared.compatibilityPostloadScriptURLs.first(where: {
                    $0.lastPathComponent == "pokemon_synchronized_static_autotile_sync_postload.rb"
                }),
                fixture.title
            )
            let staticAutotileSync = try String(contentsOf: staticAutotileSyncURL, encoding: .utf8)
            XCTAssertTrue(staticAutotileSync.contains("pokemon_synchronized_static_autotile_sync_v2"), fixture.title)
            XCTAssertTrue(staticAutotileSync.contains("if @atframe[i] != frame"), fixture.title)
            XCTAssertFalse(staticAutotileSync.contains("if frames > 1 && @atframe[i] != frame"), fixture.title)
            try validateSynchronizedStaticAutotileSyncBehavior(
                at: staticAutotileSyncURL,
                profile: fixture.profile
            )

            let nativeTilemapPostload = try String(
                contentsOf: nativeTilemapPostloadURL,
                encoding: .utf8
            )
            XCTAssertTrue(nativeTilemapPostload.contains(fixture.patchID), fixture.title)
            XCTAssertTrue(nativeTilemapPostload.contains(fixture.markerConstant), fixture.title)
            XCTAssertTrue(nativeTilemapPostload.contains("MKXPZ_CERTIFIED_RUNTIME_PROFILE"), fixture.title)
            XCTAssertTrue(nativeTilemapPostload.contains("class TilemapLoader"), fixture.title)
            XCTAssertTrue(nativeTilemapPostload.contains("setClass(SynchronizedTilemap)"), fixture.title)
            XCTAssertFalse(nativeTilemapPostload.contains("setClass(CustomTilemap)"), fixture.title)
            XCTAssertTrue(
                nativeTilemapPostload.contains("\(fixture.patchID) unavailable"),
                fixture.title
            )

            let ruby18Validator = try bundledRubyValidator(for: .ruby18)
            try assertRubySyntaxOK(
                fileURL: nativeTilemapPostloadURL,
                validatorURL: ruby18Validator
            )
            try validateProfileScopedNativeTilemapBehavior(
                at: nativeTilemapPostloadURL,
                profile: fixture.profile,
                otherProfile: fixture.otherProfile,
                patchID: fixture.patchID,
                markerConstant: fixture.markerConstant
            )

            let patchDiagnostic = try XCTUnwrap(
                prepared.preflightDiagnostics.first(where: {
                    $0.source == fixture.diagnosticSource
                }),
                fixture.title
            )
            XCTAssertTrue(
                patchDiagnostic.message.contains("patch_id=\(fixture.patchID)"),
                fixture.title
            )
            XCTAssertTrue(
                patchDiagnostic.message.contains("target=\(fixture.profile)"),
                fixture.title
            )
            XCTAssertTrue(
                patchDiagnostic.message.contains("reason=custom_tilemap_scroll_repaint_hitches"),
                fixture.title
            )
            XCTAssertTrue(
                patchDiagnostic.message.contains("regression=profile_scoped_native_tilemap_ruby18_metal_40fps"),
                fixture.title
            )
            let staticAutotileDiagnostic = try XCTUnwrap(
                prepared.preflightDiagnostics.first(where: {
                    $0.source == "pokemon_synchronized_static_autotile_sync_patch"
                }),
                fixture.title
            )
            XCTAssertTrue(
                staticAutotileDiagnostic.message.contains("patch_id=pokemon_synchronized_static_autotile_sync_v2"),
                fixture.title
            )
            XCTAssertTrue(
                staticAutotileDiagnostic.message.contains("reason=single_frame_autotile_not_forwarded"),
                fixture.title
            )
            let directUploadDiagnostic = try XCTUnwrap(
                prepared.preflightDiagnostics.first(where: {
                    $0.source == "pokemon_legacy_mega_tileset_direct_upload_patch"
                }),
                fixture.title
            )
            XCTAssertTrue(
                directUploadDiagnostic.message.contains("patch_id=pokemon_legacy_mega_tileset_direct_upload_v1"),
                fixture.title
            )
            XCTAssertTrue(directUploadDiagnostic.message.contains("subImageFix=false"), fixture.title)
            XCTAssertTrue(
                directUploadDiagnostic.message.contains("regression=map_regular_tiles_second_atlas_segment"),
                fixture.title
            )
        }
    }

    func testGameplayHarnessSemanticallySelectsSaveAndBlocksExitCommands() async throws {
        let directory = try temporaryGame(named: "Pokemon Opalo")
        try makeXPProject(at: directory, title: "Pokemon Opalo")
        try makeCertifiedOpaloTitleAssets(at: directory)

        let request = makeXPLaunchRequest(
            at: directory,
            title: "Pokemon Opalo",
            runtimeProfile: .default(for: .rgssXP)
        )
        let normal = try await RGSSRuntimeSession().prepareLaunch(for: request, processEnvironment: [:])
        XCTAssertFalse(normal.launcherBasePostloadScriptURLs.contains(where: {
            $0.lastPathComponent == "gameplay_harness_menu_guard_postload.rb"
        }))
        XCTAssertFalse(normal.launcherBasePostloadScriptURLs.contains(where: {
            $0.lastPathComponent == "gameplay_harness_audio_probe_postload.rb"
        }))

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: ["RPGMR_GAMEPLAY_HARNESS": "1"]
        )
        let guardURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "gameplay_harness_menu_guard_postload.rb"
        }))
        let guardSource = try String(contentsOf: guardURL, encoding: .utf8)
        XCTAssertTrue(guardSource.contains("action=#{action}"))
        XCTAssertTrue(guardSource.contains("preselect_save"))
        XCTAssertTrue(guardSource.contains("blocked_exit"))
        XCTAssertTrue(guardSource.contains("PokemonPauseMenu_Scene"))
        XCTAssertTrue(guardSource.contains("DP_PauseMenu"))
        XCTAssertTrue(guardSource.contains("def command_label(command)"))
        XCTAssertTrue(guardSource.contains("command.is_a?(Array) ? command[0] : command"))
        XCTAssertTrue(guardSource.contains("last_menu_index"))
        XCTAssertTrue(guardSource.contains("10 + (48 * save_index)"))
        try validateGameplayHarnessMenuGuardBehavior(at: guardURL)

        let audioProbeURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "gameplay_harness_audio_probe_postload.rb"
        }))
        let audioProbeSource = try String(contentsOf: audioProbeURL, encoding: .utf8)
        XCTAssertTrue(audioProbeSource.contains("[[RPGMR_GAMEPLAY_AUDIO]]"))
        XCTAssertTrue(audioProbeSource.contains("accepted=true"))
        try validateGameplayHarnessAudioProbeBehavior(at: audioProbeURL)

        let sceneProbeURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "certification_scene_probe_postload.rb"
        }))
        let sceneProbeSource = try String(contentsOf: sceneProbeURL, encoding: .utf8)
        XCTAssertTrue(sceneProbeSource.contains("RPGMR_GAMEPLAY_HARNESS"))
        try validateCertificationSceneProbeUsesSystemOutput(
            at: sceneProbeURL,
            environmentKey: "RPGMR_GAMEPLAY_HARNESS"
        )
    }

    func testCertifiedLegacyProfileCanRequestRuby30CompatibilityExperiment() async throws {
        let directory = try temporaryGame(named: "Pokemon Iberia")
        try makeXPProject(at: directory, title: "Pokemon Iberia")
        try makeCertifiedLukaTitleAssets(at: directory)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        runtimeProfile.screenSize = ScreenSize(width: 640, height: 480)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = nil
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Iberia",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: "Pokemon Iberia certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: [
                "RPGMR_COMPAT_RUNTIME_FLAVOR": "ruby30-compat-experimental",
                "RPGMR_COMPAT_RENDERER": "metal"
            ]
        )

        XCTAssertEqual(prepared.requestedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby30)
        XCTAssertEqual(prepared.environment["MKXPZ_COMPAT_RUNTIME_FLAVOR"], "ruby30_compat_experimental")
        XCTAssertEqual(prepared.environment["MKXPZ_MACOS_METAL"], "1")
        XCTAssertTrue(prepared.selectionReason?.contains("ruby30-compat-experimental") == true)
        XCTAssertTrue(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent).contains("ruby30corecompat.rb"))
        XCTAssertTrue(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent).contains("ruby30warningfilter.rb"))

        let stagingDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: { $0.source == "compat_runtime_staging_profile" }))
        XCTAssertTrue(stagingDiagnostic.message.contains("profile=pokemon_iberia"))
        XCTAssertTrue(stagingDiagnostic.message.contains("flavor=ruby30_compat_experimental"))
        XCTAssertTrue(stagingDiagnostic.message.contains("ruby=ruby30"))
        XCTAssertTrue(stagingDiagnostic.message.contains("renderer=metal"))

        let rendererDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: { $0.source == "compat_renderer_selected" }))
        XCTAssertTrue(rendererDiagnostic.message.contains("renderer=metal"))
        XCTAssertTrue(rendererDiagnostic.message.contains("profile=pokemon_iberia"))
        XCTAssertTrue(rendererDiagnostic.message.contains("flavor=ruby30_compat_experimental"))
        XCTAssertTrue(rendererDiagnostic.message.contains("ruby=ruby30"))
    }

    func testPokemonZCertifiedRuntimeUsesStandaloneParityRuntime() async throws {
        let directory = try temporaryGame(named: "Pokemon Z")
        try makeXPProject(at: directory, title: "Pokemon Z")
        try makeCertifiedPokemonZTitleAssets(at: directory)
        try """
        # Original Pokemon Z preload placeholder.
        module Zlib
          class Inflate
            def self.inflate(string)
              string
            end
          end
        end
        """.write(to: directory.appendingPathComponent("preload.rb"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        runtimeProfile.screenSize = ScreenSize(width: 512, height: 384)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = nil
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Pokemon Z",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: "Pokemon Z certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: [:]
        )
        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(prepared.requestedRunnerVariant, .ruby18)
        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby30)
        XCTAssertEqual(prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"], "pokemon_z_standalone_parity")
        XCTAssertEqual(prepared.environment["MKXPZ_COMPAT_RUNTIME_FLAVOR"], "standalone_parity")
        XCTAssertEqual(prepared.environment["MKXPZ_SAVE_ROOT"], request.saveLocation.url.path(percentEncoded: false))
        XCTAssertNotNil(prepared.environment["MKXPZ_TEMP_ROOT"])
        XCTAssertEqual(prepared.environment["TEMP"], prepared.environment["MKXPZ_TEMP_ROOT"])
        XCTAssertEqual(prepared.environment["TMP"], prepared.environment["MKXPZ_TEMP_ROOT"])
        XCTAssertEqual(prepared.environment["TMPDIR"], prepared.environment["MKXPZ_TEMP_ROOT"])
        XCTAssertNil(prepared.environment["MKXPZ_RGSS_TELEMETRY"])
        XCTAssertNil(prepared.environment["MKXPZ_ENABLE_COMPAT_PROFILING"])
        XCTAssertNil(
            prepared.environment["RPGMR_CONTENT_LEASE_ROOT"],
            "A recognized profile without a trusted candidate must continue to run directly from its source."
        )
        XCTAssertEqual(
            prepared.currentDirectoryURL.standardizedFileURL,
            directory.standardizedFileURL
        )

        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        XCTAssertEqual(config["gameScreenW"] as? Int, 512)
        XCTAssertEqual(config["gameScreenH"] as? Int, 384)
        XCTAssertEqual(config["winResizable"] as? Bool, true)
        XCTAssertEqual(config["windowScale"] as? Int, 2)
        XCTAssertEqual(config["fixedAspectRatio"] as? Bool, true)
        XCTAssertEqual(config["smoothScaling"] as? Int, 0)
        XCTAssertEqual(config["subImageFix"] as? Bool, false)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertNil(config["frameSkip"])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual((config["postloadScript"] as? [String])?.map {
            URL(fileURLWithPath: $0).lastPathComponent
        }, [
            "pokemon_z_legacy_proc_return_postload.rb",
            "pokemon_z_native_tilemap_postload.rb",
            "pokemon_synchronized_static_autotile_sync_postload.rb"
        ])
        XCTAssertNil(config["preferMetalRenderer"])

        let effectivePreloadBasenames = (config["preloadScript"] as? [String])?.map {
            URL(fileURLWithPath: $0).lastPathComponent
        }
        XCTAssertEqual(effectivePreloadBasenames, [
            "ruby_classic_wrap.rb",
            "mkxp_wrap.rb",
            "win32_wrap.rb",
            "http_compat.rb",
            "fgplay_network_compat.rb",
            "portable_script_loader.rb",
            "pokemon_z_runtime_shims.rb",
            "preload.rb"
        ])

        XCTAssertTrue(prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent).contains("pokemon_z_runtime_shims.rb"))
        let standaloneShimURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "pokemon_z_runtime_shims.rb" }))
        let standaloneShim = try String(contentsOf: standaloneShimURL, encoding: .utf8)
        XCTAssertFalse(standaloneShim.contains("require \"fileutils\""))
        XCTAssertFalse(standaloneShim.contains("FileUtils."))
        XCTAssertTrue(standaloneShim.contains("Thread.respond_to?(:critical)"))
        XCTAssertTrue(standaloneShim.contains("attr_accessor :critical"))
        XCTAssertTrue(standaloneShim.contains("Thread.critical = false"))
        XCTAssertTrue(standaloneShim.contains("MKXP.respond_to?(:zinflate)"))
        XCTAssertTrue(standaloneShim.contains("MKXP.respond_to?(:zdeflate)"))
        XCTAssertTrue(standaloneShim.contains("POKEMON_Z_MAC_TEMP_ENV_COMPAT"))
        XCTAssertTrue(standaloneShim.contains("ENV[\"TEMP\"] = temp_root"))
        XCTAssertTrue(standaloneShim.contains("pokemon_z_writability_probe_redirect_v1"))
        XCTAssertTrue(standaloneShim.contains("POKEMON_Z_WRITABILITY_PROBE_REDIRECT_V1"))
        XCTAssertTrue(standaloneShim.contains("pokemon_z_save_root_guard_v1"))
        XCTAssertTrue(standaloneShim.contains("POKEMON_Z_SAVE_ROOT_GUARD_V1"))
        XCTAssertTrue(standaloneShim.contains("PokemonZSaveRootSingletonWatcher"))
        XCTAssertTrue(standaloneShim.contains("POKEMON_Z_RUBY18_SINGLE_BYTE_STRING_COMPAT"))
        XCTAssertFalse(standaloneShim.contains("alias_method :pokemon_z_ruby18_string_index_without_compat, :[]"))
        try validatePokemonZStandaloneShimBehavior(at: standaloneShimURL)
        let procReturnPostloadURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "pokemon_z_legacy_proc_return_postload.rb"
        }))
        let procReturnPostload = try String(contentsOf: procReturnPostloadURL, encoding: .utf8)
        XCTAssertTrue(procReturnPostload.contains("pokemon_z_legacy_proc_return_dispatch_v1"))
        XCTAssertTrue(procReturnPostload.contains("error.reason == :return"))
        XCTAssertTrue(procReturnPostload.contains("error.exit_value"))
        XCTAssertTrue(procReturnPostload.contains("class Event"))
        XCTAssertTrue(procReturnPostload.contains("class HandlerHash"))
        XCTAssertTrue(procReturnPostload.contains("module EncounterModifier"))
        try validatePokemonZLegacyProcReturnDispatch(at: procReturnPostloadURL)
        let nativeTilemapPostloadURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "pokemon_z_native_tilemap_postload.rb"
        }))
        let nativeTilemapPostload = try String(contentsOf: nativeTilemapPostloadURL, encoding: .utf8)
        XCTAssertTrue(nativeTilemapPostload.contains("pokemon_z_native_tilemap_scroll_v1"))
        XCTAssertTrue(nativeTilemapPostload.contains("class TilemapLoader"))
        XCTAssertTrue(nativeTilemapPostload.contains("setClass(SynchronizedTilemap)"))
        XCTAssertFalse(nativeTilemapPostload.contains("setClass(CustomTilemap)"))
        try validateRubySyntax(at: nativeTilemapPostloadURL)
        let staticAutotileSyncURL = try XCTUnwrap(prepared.launcherBasePostloadScriptURLs.first(where: {
            $0.lastPathComponent == "pokemon_synchronized_static_autotile_sync_postload.rb"
        }))
        try validateRubySyntax(at: staticAutotileSyncURL)
        try validateSynchronizedStaticAutotileSyncBehavior(
            at: staticAutotileSyncURL,
            profile: "pokemon_z_standalone_parity"
        )
        XCTAssertFalse(prepared.effectivePostloadScriptURLs.contains(where: {
            $0.lastPathComponent == "pokemon_opalo_native_tilemap_postload.rb"
        }))

        let harnessPrepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: ["RPGMR_GAMEPLAY_HARNESS": "1"]
        )
        let harnessConfigData = try Data(contentsOf: harnessPrepared.configURL)
        let harnessConfig = try XCTUnwrap(JSONSerialization.jsonObject(with: harnessConfigData) as? [String: Any])
        let harnessPostloads = (harnessConfig["postloadScript"] as? [String])?.map {
            URL(fileURLWithPath: $0).lastPathComponent
        } ?? []
        XCTAssertTrue(harnessPostloads.contains("gameplay_harness_menu_guard_postload.rb"))
        XCTAssertTrue(harnessPostloads.contains("gameplay_harness_audio_probe_postload.rb"))
        XCTAssertTrue(harnessPostloads.contains("certification_scene_probe_postload.rb"))
        XCTAssertTrue(harnessPostloads.contains("pokemon_z_legacy_proc_return_postload.rb"))
        XCTAssertTrue(harnessPostloads.contains("pokemon_z_native_tilemap_postload.rb"))
        XCTAssertTrue(harnessPostloads.contains("pokemon_synchronized_static_autotile_sync_postload.rb"))

        let strictPrepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: ["RPGMR_CERTIFICATION_STRICT": "1"]
        )
        let strictConfigData = try Data(contentsOf: strictPrepared.configURL)
        let strictConfig = try XCTUnwrap(JSONSerialization.jsonObject(with: strictConfigData) as? [String: Any])
        let strictLeaseDirectory = strictPrepared.workingDirectory
            .appendingPathComponent("content-lease", isDirectory: true)
        let strictLeaseGameRootPath = strictLeaseDirectory
            .appendingPathComponent("Game", isDirectory: false)
            .path(percentEncoded: false)
        let strictLeaseGameRoot = URL(
            fileURLWithPath: strictLeaseGameRootPath,
            isDirectory: true
        )
        let strictLeaseFingerprint = try XCTUnwrap(
            strictPrepared.environment[
                "RPGMR_CONTENT_LEASE_FINGERPRINT"
            ]
        )
        XCTAssertEqual(
            strictPrepared.environment["RPGMR_CONTENT_LEASE_ROOT"],
            strictLeaseDirectory.path(percentEncoded: false)
        )
        XCTAssertEqual(
            strictPrepared.environment["RPGMR_CONTENT_LEASE_GAME_ROOT"],
            strictLeaseGameRootPath
        )
        XCTAssertEqual(
            strictPrepared.environment["RPGMR_CONTENT_LEASE_SEALED"],
            "1"
        )
        XCTAssertEqual(
            strictPrepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
            ],
            "rpgmr-content-lease-seal-witness-v1"
        )
        XCTAssertEqual(
            strictPrepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS"
            ]?.count,
            64
        )
        XCTAssertEqual(
            strictPrepared.currentDirectoryURL.standardizedFileURL,
            strictLeaseGameRoot.standardizedFileURL
        )
        XCTAssertEqual(
            strictConfig["gameFolder"] as? String,
            strictLeaseGameRoot.path(percentEncoded: false)
        )
        XCTAssertTrue(
            GameContentExecutionLease.validateMaterializedLease(
                at: strictLeaseDirectory,
                trustedParentURL: strictPrepared.workingDirectory,
                expectedIdentityDigest: strictLeaseFingerprint
            )
        )
        let strictPostloads = (strictConfig["postloadScript"] as? [String])?.map {
            URL(fileURLWithPath: $0).lastPathComponent
        } ?? []
        XCTAssertTrue(strictPostloads.contains("certification_scene_probe_postload.rb"))
        XCTAssertTrue(strictPostloads.contains("pokemon_z_legacy_proc_return_postload.rb"))
        XCTAssertTrue(strictPostloads.contains("pokemon_z_native_tilemap_postload.rb"))
        XCTAssertTrue(strictPostloads.contains("pokemon_synchronized_static_autotile_sync_postload.rb"))
        let win32WrapURL = try XCTUnwrap(prepared.launcherBasePreloadScriptURLs.first(where: { $0.lastPathComponent == "win32_wrap.rb" }))
        let win32Wrap = try String(contentsOf: win32WrapURL, encoding: .utf8)
        XCTAssertTrue(win32Wrap.contains("def write_buffer_byte"))
        XCTAssertTrue(win32Wrap.contains("class GetPrivateProfileString"))
        try validateWin32WrapPrivateProfileStringBuffers(
            at: win32WrapURL,
            gameINI: directory.appendingPathComponent("Game.ini")
        )
        XCTAssertTrue(prepared.compatibilityPreloadScriptURLs.isEmpty)
        XCTAssertTrue(prepared.compatibilityPostloadScriptURLs.isEmpty)
        XCTAssertEqual(prepared.launcherBasePostloadScriptURLs.map(\.lastPathComponent), [
            "pokemon_z_legacy_proc_return_postload.rb",
            "pokemon_z_native_tilemap_postload.rb",
            "pokemon_synchronized_static_autotile_sync_postload.rb"
        ])
        XCTAssertEqual(prepared.effectivePostloadScriptURLs.map(\.lastPathComponent), [
            "pokemon_z_legacy_proc_return_postload.rb",
            "pokemon_z_native_tilemap_postload.rb",
            "pokemon_synchronized_static_autotile_sync_postload.rb"
        ])
        XCTAssertFalse(prepared.effectivePreloadScriptURLs.map(\.lastPathComponent).contains("ruby30corecompat.rb"))
        XCTAssertFalse(prepared.effectivePreloadScriptURLs.map(\.lastPathComponent).contains("ruby30warningfilter.rb"))

        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "pokemon_z_standalone_parity_profile" &&
            $0.message.contains("subImageFix=false") &&
            $0.message.contains("enableBlitting=true") &&
            $0.message.contains("fixedFramerate=runtime")
        }))
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "pokemon_z_framebuffer_alignment_v1" &&
            $0.message.contains("512x384")
        }))
        let stagingDiagnostic = try XCTUnwrap(prepared.preflightDiagnostics.first(where: { $0.source == "compat_runtime_staging_profile" }))
        XCTAssertTrue(stagingDiagnostic.message.contains("profile=pokemon_z_standalone_parity"))
        XCTAssertTrue(stagingDiagnostic.message.contains("flavor=standalone_parity"))
        XCTAssertTrue(stagingDiagnostic.message.contains("ruby=ruby30"))
        XCTAssertTrue(stagingDiagnostic.message.contains("postloads="))
    }

    func testMKXPZGraphicsSourceSeparatesNativeFrameProbePhases() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("src", isDirectory: true)
            .appendingPathComponent("display", isDirectory: true)
            .appendingPathComponent("graphics.cpp", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("compat_native_frame_probe"))
        XCTAssertTrue(source.contains("[[MKXPZ_MILESTONE]] first_frame_presented"))
        XCTAssertTrue(source.contains("[[MKXPZ_VISUAL_PROBE]]"))
        XCTAssertTrue(source.contains("[[MKXPZ_INPUT_VISIBLE]]"))
        XCTAssertTrue(source.contains("certificationInputConsumedSerial"))
        XCTAssertTrue(source.contains("RPGMR_CERTIFICATION_SMOKE"))
        XCTAssertTrue(source.contains("nonBlack="))
        XCTAssertTrue(source.contains("lumaMin="))
        XCTAssertTrue(source.contains("lumaMax="))
        XCTAssertTrue(source.contains("render_ms="))
        XCTAssertTrue(source.contains("swap_ms="))
        XCTAssertTrue(source.contains("sleep_ms="))
        XCTAssertTrue(source.contains("oversleep_ms="))
        XCTAssertTrue(source.contains("sleep_margin_ms="))
        XCTAssertTrue(source.contains("script_gap_ms="))
        XCTAssertFalse(source.contains("\" max_script_gap_ms=\""))
        XCTAssertFalse(source.contains("\" max_frame_gap_ms=\""))
        XCTAssertTrue(source.contains("coarse_wait="))
        XCTAssertTrue(source.contains("final_wait="))
        XCTAssertTrue(source.contains("adaptSleepMargin"))
        XCTAssertTrue(source.contains("maxSleepMarginNanoseconds"))
        XCTAssertTrue(source.contains("waitCoarselyUntil(deadline - sleepMarginTicks)"))
        XCTAssertTrue(source.contains("mach_wait_until(deadline)"))
        XCTAssertTrue(source.contains("tightWaitUntil(deadline)"))
        XCTAssertTrue(source.contains("SDL_Delay(0) may yield the thread past the frame deadline"))
        XCTAssertFalse(source.contains("SDL_Delay(0);\n                continue;"))
        XCTAssertTrue(source.contains("delayTicks(remaining - sleepMarginTicks)"))
        XCTAssertTrue(source.contains("event_poll_ms="))
        XCTAssertTrue(source.contains("frame_gap_ms="))
        XCTAssertTrue(source.contains("window_wait_ms="))
        XCTAssertTrue(source.contains("sync_wait_ms="))
        XCTAssertTrue(source.contains("nextDeadline"))
        XCTAssertTrue(source.contains("waitUntil(sched.nextDeadline)"))
        XCTAssertTrue(source.contains("SDL_GL_SwapWindow"))

        let maximumExpectedCompatProbe =
            "compat_native_frame_probe scheduler=deadline_abs_skip_late context=transition target_fps=999 " +
            "frame_gap_ms=999999.999 script_gap_ms=999999.999 update_ms=999999.999 " +
            "window_wait_ms=999999.999 sync_wait_ms=999999.999 render_ms=999999.999 " +
            "sleep_ms=999999.999 late_present_skip=1 oversleep_ms=999999.999 " +
            "sleep_margin_ms=0.25 coarse_wait=mach+nanosleep final_wait=spin spin_cap_ms=0.25 " +
            "swap_ms=999999.999 notify_ms=999999.999 event_poll_ms=0 " +
            "frame_reset_since_last_present=1 hitch=1"
        XCTAssertLessThanOrEqual(maximumExpectedCompatProbe.utf8.count + 33, 512)
    }

    func testMKXPZTilemapShaderNeverIndexesAutotileFramesForRegularTiles() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("shader", isDirectory: true)
            .appendingPathComponent("tilemap.vert", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        let guardedLookup = try XCTUnwrap(source.range(of: "if (tex.x < atAreaW && tex.y < atAreaH)"))
        let frameLookup = try XCTUnwrap(source.range(of: "lowp int frameCount = atFrames[atIndex];"))
        XCTAssertLessThan(guardedLookup.lowerBound, frameLookup.lowerBound)
        XCTAssertTrue(source.contains("if (frameCount < 1)"))
        XCTAssertFalse(source.contains("atFrames[atIndex] * (aniIndex / atFrames[atIndex])"))
        XCTAssertFalse(source.contains("float(col * pred)"))
        XCTAssertFalse(source.contains("float(row * pred)"))
    }

    func testMKXPZFramePacingUsesCompletedPresentationIntervals() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("src", isDirectory: true)
            .appendingPathComponent("display", isDirectory: true)
            .appendingPathComponent("graphics.cpp", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("void recordPresentedFramePacing(uint64_t presentTicks)"))
        XCTAssertTrue(source.contains("compatCurrentPresentGapTicks = compatLastPresentTicks > 0 && presentTicks > compatLastPresentTicks"))
        XCTAssertTrue(source.contains("? presentTicks - compatLastPresentTicks"))
        XCTAssertTrue(source.contains("const double presentGapMs = compatTicksToMilliseconds(compatCurrentPresentGapTicks);"))
        XCTAssertTrue(source.contains("enum { pacingSampleCapacity = 512 };"))
        let primarySwap = try XCTUnwrap(
            source.range(of: "SDL_GL_SwapWindow(threadData->window);")
        )
        let primarySwapEnd = try XCTUnwrap(
            source.range(
                of: "const uint64_t swapEnd = compatNowTicks();",
                range: primarySwap.upperBound..<source.endIndex
            )
        )
        let primaryPacingRecord = try XCTUnwrap(
            source.range(
                of: "recordPresentedFramePacing(swapEnd);",
                range: primarySwapEnd.upperBound..<source.endIndex
            )
        )
        XCTAssertLessThan(primarySwap.lowerBound, primarySwapEnd.lowerBound)
        XCTAssertLessThan(
            primarySwapEnd.lowerBound,
            primaryPacingRecord.lowerBound
        )
        XCTAssertTrue(source.contains("SDL_GL_SwapWindow(p->threadData->window);\n        p->recordPresentedFramePacing(p->compatNowTicks());"))
        XCTAssertTrue(source.contains("const double frameGapMs = compatTicksToMilliseconds(compatCurrentPresentGapTicks);"))
        XCTAssertTrue(source.contains("const bool updateFrame = compatCurrentFrameFromUpdate;"))
        XCTAssertTrue(source.contains("context=\" << (updateFrame ? \"update\" : \"transition\")"))
        XCTAssertTrue(source.contains("const double scriptGapMs = updateFrame ?"))
        XCTAssertTrue(source.contains("compatCurrentFrameFromUpdate = false;"))
        XCTAssertTrue(source.contains("p->compatCurrentFrameFromUpdate = true;"))
        XCTAssertTrue(source.contains("void rebasePresentedFramePacing()"))
        XCTAssertTrue(source.contains("compatLastPresentTicks = 0;"))
        XCTAssertTrue(source.contains("compatCurrentPresentGapTicks = 0;"))
        XCTAssertTrue(source.contains("fpsLimiter.resetFrameAdjust();\n        rebasePresentedFramePacing();"))
        XCTAssertTrue(source.contains("frameResetCount="))
        XCTAssertTrue(source.contains("frame_reset_since_last_present="))
        XCTAssertTrue(source.contains("p->compatFrameResetSinceLastPresent = true;"))
        XCTAssertTrue(source.contains("++p->pacingWindowFrameResetCount;"))
        let frameResetStart = try XCTUnwrap(source.range(of: "void Graphics::frameReset()"))
        let frameResetEnd = try XCTUnwrap(source.range(of: "static void guardDisposed()", range: frameResetStart.upperBound..<source.endIndex))
        let frameResetImplementation = String(source[frameResetStart.lowerBound..<frameResetEnd.lowerBound])
        XCTAssertFalse(frameResetImplementation.contains("rebasePresentedFramePacing"))
        XCTAssertFalse(source.contains("compatLastUpdateEntryTicks"))
        XCTAssertFalse(source.contains("compatCurrentFrameGapTicks"))
        XCTAssertFalse(source.contains("const double deltaMs = (now - p->last_update) * 1000.0"))
    }

    func testMKXPZAppleFilesystemKeepsRelativeLookupsInsideAbsoluteGameMount() throws {
        let root = repositoryRootURL()
        let appleFilesystem = try readSourceText(
            at: root.appendingPathComponent(
                "ThirdParty/mkxp-z/src/filesystem/filesystemImplApple.mm"
            )
        )
        let sharedState = try readSourceText(
            at: root.appendingPathComponent(
                "ThirdParty/mkxp-z/src/sharedstate.cpp"
            )
        )

        XCTAssertTrue(
            appleFilesystem.contains(
                "if (!absolute && !inputPath.isAbsolutePath)"
            )
        )
        XCTAssertTrue(
            appleFilesystem.contains(
                "standardizeRelativePath(inputPath)"
            )
        )
        XCTAssertTrue(
            sharedState.contains(
                "const std::string mountedGameRoot = mkxp_fs::getCurrentDirectory();"
            )
        )
        XCTAssertTrue(
            sharedState.contains(
                "fileSystem.addPath(mountedGameRoot.c_str());"
            )
        )
    }

    func testMacTurboFocusHandoffPrecedesEveryNonNormalCommand() throws {
        let source = try readSourceText(
            at: repositoryRootURL().appendingPathComponent(
                "Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift"
            )
        )

        XCTAssertEqual(
            source.components(
                separatedBy:
                    "guard await prepareRuntimeFocusForTimeScaleActivation(),"
            ).count - 1,
            3,
            "Certified, EXP and Universal activation must refocus before Turbo."
        )
        XCTAssertTrue(
            source.contains(
                "NSWorkspace.shared.frontmostApplication?.processIdentifier"
            )
        )
        XCTAssertTrue(
            source.contains(
                "try await Task.sleep(nanoseconds: 100_000_000)"
            ),
            "The prior FOCUS_LOST reset needs time to drain before Turbo."
        )

        let certifiedFocus = try XCTUnwrap(
            source.range(
                of:
                    "guard await prepareRuntimeFocusForTimeScaleActivation(),"
            )
        )
        let certifiedApply = try XCTUnwrap(
            source.range(
                of: "let accepted = applyTimeScale(scale)",
                range: certifiedFocus.upperBound..<source.endIndex
            )
        )
        XCTAssertLessThan(
            certifiedFocus.lowerBound,
            certifiedApply.lowerBound
        )

        let experimentalFocus = try XCTUnwrap(
            source.range(
                of:
                    "guard await prepareRuntimeFocusForTimeScaleActivation(),",
                range: certifiedFocus.upperBound..<source.endIndex
            )
        )
        let experimentalApply = try XCTUnwrap(
            source.range(
                of: "let accepted = applyTimeScale(.x125)",
                range: experimentalFocus.upperBound..<source.endIndex
            )
        )
        XCTAssertLessThan(
            experimentalFocus.lowerBound,
            experimentalApply.lowerBound
        )

        let universalFocus = try XCTUnwrap(
            source.range(
                of:
                    "guard await prepareRuntimeFocusForTimeScaleActivation(),",
                range: experimentalFocus.upperBound..<source.endIndex
            )
        )
        let universalApply = try XCTUnwrap(
            source.range(
                of: "let accepted = applyTimeScale(scale)",
                range: universalFocus.upperBound..<source.endIndex
            )
        )
        XCTAssertLessThan(
            universalFocus.lowerBound,
            universalApply.lowerBound
        )
    }

    func testMKXPZTurboClockAndAudioMuteShareOneAppliedAtomic() throws {
        let root = repositoryRootURL()
        let graphics = try readSourceText(
            at: root.appendingPathComponent(
                "ThirdParty/mkxp-z/src/display/graphics.cpp"
            )
        )
        let audio = try readSourceText(
            at: root.appendingPathComponent(
                "ThirdParty/mkxp-z/src/audio/audio.cpp"
            )
        )

        XCTAssertTrue(
            graphics.contains(
                "threadData->runtimeTimeScaleMilliscale.store(\n                effectiveMilliscale,\n                std::memory_order_release"
            )
        )
        XCTAssertTrue(
            audio.contains("threadData.runtimeTimeScaleMilliscale.load(")
        )
        XCTAssertTrue(
            audio.contains(
                "std::memory_order_acquire) == 1000 ? 1.0f : 0.0f;"
            )
        )
        XCTAssertTrue(audio.contains("const float turboRampStep = 1.f / (50 / AUDIO_SLEEP);"))
        XCTAssertTrue(audio.contains("alListenerf(AL_GAIN, turboListenerGain);"))
        XCTAssertTrue(audio.contains("alListenerf(AL_GAIN, 1.0f);"))
    }

    func testMacHelperEmbeddingAlwaysRevalidatesCurrentArtifacts() throws {
        let root = repositoryRootURL()
        let projectYAML = try readSourceText(
            at: root.appendingPathComponent("project.yml")
        )
        let projectFile = try readSourceText(
            at: root.appendingPathComponent(
                "FGplay.xcodeproj/project.pbxproj"
            )
        )

        let yamlPhaseStart = try XCTUnwrap(
            projectYAML.range(of: "- name: Embed MKXP Helpers")
        )
        let yamlPhaseEnd = projectYAML.range(
            of: "\n  IOSRuntimeKit:",
            range: yamlPhaseStart.upperBound..<projectYAML.endIndex
        )?.lowerBound ?? projectYAML.endIndex
        let yamlPhase = String(
            projectYAML[yamlPhaseStart.lowerBound..<yamlPhaseEnd]
        )
        XCTAssertTrue(
            yamlPhase.contains("basedOnDependencyAnalysis: false"),
            "A rebuilt helper must invalidate an already-built app bundle."
        )
        XCTAssertTrue(
            yamlPhase.contains("EXPANDED_CODE_SIGN_IDENTITY:--")
        )
        XCTAssertTrue(yamlPhase.contains("--signing-identity"))

        // XcodeGen derives object IDs from the project, so match the phase
        // by name.
        let projectPhaseStart = try XCTUnwrap(
            projectFile.range(
                of: #"[0-9A-F]{24} /\* Embed MKXP Helpers \*/ = \{"#,
                options: .regularExpression
            )
        )
        let projectPhaseEnd = try XCTUnwrap(
            projectFile.range(
                of: "\n\t\t};",
                range: projectPhaseStart.upperBound..<projectFile.endIndex
            )
        )
        let projectPhase = String(
            projectFile[
                projectPhaseStart.lowerBound..<projectPhaseEnd.upperBound
            ]
        )
        XCTAssertTrue(projectPhase.contains("alwaysOutOfDate = 1;"))
        XCTAssertTrue(
            projectPhase.contains("EXPANDED_CODE_SIGN_IDENTITY:--")
        )
        XCTAssertTrue(projectPhase.contains("--signing-identity"))
    }

    func testMKXPZTelemetryTransportIsBoundedOrderedAndNonBlocking() throws {
        let root = repositoryRootURL()
        let eventHeader = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/src/eventthread.h"))
        let eventSource = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/src/eventthread.cpp"))
        let mainSource = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/src/main.cpp"))
        let binding = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/binding/binding-mri.cpp"))
        let inputBinding = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/binding/input-binding.cpp"))
        let wrapper = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/scripts/preload/mkxp_wrap.rb"))
        let graphics = try readSourceText(at: root.appendingPathComponent("ThirdParty/mkxp-z/src/display/graphics.cpp"))
        let runtime = try readSourceText(at: root.appendingPathComponent("Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift"))

        XCTAssertTrue(eventHeader.contains("enqueueTelemetry(const char *bytes, size_t length)"))
        XCTAssertTrue(eventHeader.contains("void finishTelemetry()"))
        XCTAssertTrue(eventHeader.contains("emitControllerButtonCapture"))
        XCTAssertTrue(eventHeader.contains("emitControllerAxisCapture"))
        XCTAssertTrue(eventHeader.contains("std::deque<std::string> telemetryQueue"))
        XCTAssertTrue(eventSource.contains("telemetryQueueMaximumMessages = 256"))
        XCTAssertTrue(eventSource.contains("telemetryQueueMaximumBytes = 256 * 1024"))
        XCTAssertTrue(eventSource.contains("telemetryEnvelopeReserveBytes = 96"))
        XCTAssertTrue(eventSource.contains("telemetryMaximumRecordBytes = PIPE_BUF"))
        XCTAssertTrue(eventSource.contains("const bool recordFits = message.size() + 1 <= telemetryMaximumRecordBytes"))
        XCTAssertTrue(eventSource.contains("telemetryQueuedBytes + message.size() <= telemetryQueueMaximumBytes"))
        XCTAssertFalse(eventSource.contains("message.size() + telemetryEnvelopeReserveBytes + 1 > telemetryMaximumRecordBytes"))
        XCTAssertTrue(eventSource.contains("if (SDL_LockMutex(telemetryMutex) != 0)"))
        XCTAssertFalse(eventSource.contains("SDL_TryLockMutex(telemetryMutex)"))
        XCTAssertTrue(eventSource.contains("cannot couple the RGSS producer to stdout I/O"))
        XCTAssertTrue(eventSource.contains("poll(&descriptor, 1, pollTimeoutMilliseconds)"))
        XCTAssertTrue(eventSource.contains("write(STDOUT_FILENO, record.data(), record.size())"))
        XCTAssertTrue(eventSource.contains("ScopedNonBlockingDescriptor nonBlocking(STDOUT_FILENO)"))
        XCTAssertTrue(eventSource.contains("F_SETFL, originalFlags | O_NONBLOCK"))
        XCTAssertTrue(eventSource.contains("F_SETFL, originalFlags)"))
        XCTAssertTrue(eventSource.contains("telemetry_seq="))
        XCTAssertTrue(eventSource.contains("producer_mono_us="))
        XCTAssertTrue(eventSource.contains("std::chrono::steady_clock::now"))
        XCTAssertTrue(eventSource.contains("payload_producer_clock_us="))
        XCTAssertTrue(eventSource.contains("payload_transport_sequence="))
        XCTAssertTrue(eventSource.contains("message.replace(position"))
        XCTAssertTrue(eventSource.contains("[[MKXPZ_TELEMETRY_DROPPED]] telemetry_dropped="))
        XCTAssertTrue(eventSource.contains("if (!hasRemaining && dropped > telemetryDroppedReported)"))
        XCTAssertTrue(eventSource.contains("const uint64_t markerSequenceWatermark = telemetryNextSequence.load"))
        XCTAssertTrue(eventSource.contains("static_cast<unsigned long long>(markerSequenceWatermark)"))
        XCTAssertTrue(eventSource.contains("void EventThread::finishTelemetry()"))
        XCTAssertTrue(eventSource.contains("emitControlEvent(\"controllerCapture\""))
        let buttonCaptureStart = try XCTUnwrap(
            eventSource.range(
                of: "void EventThread::emitControllerButtonCapture"
            )
        )
        let axisCaptureStart = try XCTUnwrap(
            eventSource.range(
                of: "void EventThread::emitControllerAxisCapture",
                range: buttonCaptureStart.upperBound..<eventSource.endIndex
            )
        )
        let profileLoadStart = try XCTUnwrap(
            eventSource.range(
                of: "void EventThread::loadControllerProfile",
                range: axisCaptureStart.upperBound..<eventSource.endIndex
            )
        )
        let buttonCapture = String(
            eventSource[
                buttonCaptureStart.lowerBound..<axisCaptureStart.lowerBound
            ]
        )
        let axisCapture = String(
            eventSource[
                axisCaptureStart.lowerBound..<profileLoadStart.lowerBound
            ]
        )
        XCTAssertTrue(buttonCapture.contains("if (!controlEnabled)"))
        XCTAssertTrue(axisCapture.contains("if (!controlEnabled || axis >="))
        XCTAssertFalse(buttonCapture.contains("controlPaused"))
        XCTAssertFalse(axisCapture.contains("controlPaused"))
        XCTAssertTrue(eventHeader.contains("std::string requestedControllerID"))
        XCTAssertTrue(eventHeader.contains("bool controllerSelectionUsedFallback"))
        XCTAssertTrue(eventSource.contains("if (!ctrl && fallbackIndex >= 0)"))
        XCTAssertTrue(eventSource.contains("controllerSelectionUsedFallback = !requestedControllerID.empty()"))
        XCTAssertTrue(eventSource.contains("{\"usedFallback\", controllerSelectionUsedFallback}"))
        XCTAssertTrue(eventSource.contains("requestedControllerID = root[\"selectedDeviceGUID\"].as_string()"))
        XCTAssertTrue(eventSource.contains("const std::string profileID = controllerSelectionUsedFallback"))
        XCTAssertTrue(eventSource.contains("device[\"deviceGUID\"].as_string() == profileID"))
        XCTAssertFalse(eventSource.contains("selectedControllerID = root[\"selectedDeviceGUID\"].as_string()"))
        XCTAssertTrue(eventSource.contains("rtData.presentationUpdateMsg.post(PresentationUpdate(mode, aspect))"))
        XCTAssertTrue(eventSource.contains("rtData.rqWindowAdjust.set();"))
        XCTAssertFalse(eventSource.contains("shState->graphics().setPresentation(mode.c_str(), aspect.c_str())"))
        XCTAssertTrue(eventSource.contains("controlEventSequence = nextSequence"))
        XCTAssertFalse(eventSource.contains("++controlEventSequence"))
        XCTAssertTrue(eventSource.contains("[[MKXPZ_TELEMETRY_END]] telemetry_dropped="))
        XCTAssertTrue(eventSource.contains("[[MKXPZ_TELEMETRY_END_FAILED]] telemetry_dropped="))
        XCTAssertTrue(mainSource.contains("SDL_WaitThread(rgssThread, 0);"))
        XCTAssertTrue(mainSource.contains("eventThread.finishTelemetry();"))
        XCTAssertFalse(eventSource.contains("Debug() << \"[[MKXPZ_TELEMETRY_DROPPED]]"))
        XCTAssertTrue(binding.contains("_rb_define_module_function(mod, \"telemetry\", mkxpTelemetry)"))
        XCTAssertTrue(binding.contains("RSTRING_LEN(message)"))
        XCTAssertTrue(binding.contains("shouldEmitScriptEvalBreadcrumb"))
        XCTAssertTrue(binding.contains("(breadcrumb.index % 64) == 0"))
        XCTAssertTrue(binding.contains("customBreadcrumbCount <= 16 || (customBreadcrumbCount % 16) == 0"))
        XCTAssertTrue(binding.contains("boundedBreadcrumbField"))
        XCTAssertTrue(binding.contains("message << \" truncated=1\""))
        XCTAssertTrue(binding.contains("(static_cast<unsigned char>(value[length]) & 0xC0) == 0x80"))
        XCTAssertTrue(runtime.contains("pokemon_z_legacy_proc_return_recovered_v1"))
        XCTAssertTrue(runtime.contains("return (\"pokemon_z_legacy_proc_return_recovered\", .info)"))
        XCTAssertTrue(runtime.contains("return (\"compat_patch_installed\", .info)"))
        XCTAssertTrue(runtime.contains("return (\"compat_patch_unavailable\", .error)"))
        XCTAssertTrue(runtime.contains("devices=\\(devices.count) active=\\(activeName) fallback="))
        XCTAssertTrue(binding.contains("enqueueScriptDiagnostic(message.str())"))
        let breadcrumbEmitterStart = try XCTUnwrap(binding.range(of: "static void emitScriptEvalBreadcrumb"))
        let exceptionEmitterStart = try XCTUnwrap(binding.range(of: "static void logCurrentScriptExceptionBreadcrumb"))
        let breadcrumbEmitter = String(binding[breadcrumbEmitterStart.lowerBound..<exceptionEmitterStart.lowerBound])
        XCTAssertFalse(breadcrumbEmitter.contains("fprintf"))
        XCTAssertFalse(breadcrumbEmitter.contains("fflush"))
        XCTAssertTrue(binding.contains("RGSS Eval exception: origin=%s"))
        XCTAssertTrue(binding.contains("fflush(stderr)"))
        XCTAssertTrue(inputBinding.contains("enqueueTelemetry(diagnostic.data(), diagnostic.size())"))
        XCTAssertFalse(inputBinding.contains("Input.gets consumed empty string"))
        XCTAssertFalse(inputBinding.contains("Debug() << \"Input.gets consumed\""))
        XCTAssertTrue(wrapper.contains("def telemetry(*args)"))
        XCTAssertTrue(wrapper.contains("$stdout = STDERR"))
        XCTAssertTrue(wrapper.contains("Object.send(:remove_const, :STDOUT)"))
        XCTAssertTrue(wrapper.contains("Object.const_set(:STDOUT, STDERR)"))
        XCTAssertTrue(graphics.contains("enqueueFrameTelemetry(telemetry)"))
        XCTAssertFalse(graphics.contains("Debug() << \"compat_native_frame_probe\""))
        XCTAssertFalse(graphics.contains("Debug() << \"[[MKXPZ_VISUAL_PROBE]]\""))
        XCTAssertFalse(graphics.contains("Debug() << \"[[MKXPZ_INPUT_VISIBLE]]\""))
        XCTAssertFalse(graphics.contains("Debug() << \"Frame pacing summary:\""))
        XCTAssertTrue(runtime.contains("streamDataRemainders"))
        XCTAssertTrue(runtime.contains("[[MKXPZ_TELEMETRY_DROPPED]]"))
        XCTAssertFalse(runtime.contains("CODEX_RGSS_TRACE_FILE"))
        XCTAssertFalse(runtime.contains("/tmp/codex_rgss_trace.log"))
        XCTAssertTrue(runtime.contains("enqueue_telemetry(\"RGSS Ruby telemetry: trace #{message}\")"))

        let runtimeLines = runtime.components(separatedBy: .newlines)
        for (index, line) in runtimeLines.enumerated() where line.contains("line = \"RGSS Ruby telemetry:") {
            let end = min(runtimeLines.count, index + 14)
            let emitter = runtimeLines[index..<end].joined(separator: "\n")
            XCTAssertTrue(
                emitter.contains("respond_to?(:telemetry)"),
                "Periodic RGSS emitter at generated-source line \(index + 1) must prefer the native telemetry queue."
            )
        }
        XCTAssertTrue(runtime.contains("System.telemetry(payload)\n          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)"))
    }

#if os(macOS)
    func testMKXPZTelemetryTransportPreservesDrainedBurstWithoutDrops() throws {
        let root = repositoryRootURL()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MKXPTelemetryDrainedBurst-\(UUID().uuidString)", isDirectory: true)
        let fixture = sandboxRoot.appendingPathComponent("fixture", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        try """
        {
          "customScript": "telemetry_drained_burst.rb",
          "rgssVersion": 1,
          "title": "RPGMR telemetry drained burst",
          "fixedAspectRatio": true,
          "vsync": false
        }
        """.write(to: fixture.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)
        try """
        accepted = 0
        128.times do |index|
          accepted += 1 if System.telemetry("[[RPGMR_TELEMETRY_DRAINED_BURST]] index=#{index}")
        end
        System.telemetry("[[RPGMR_TELEMETRY_RESERVED_FIELDS]] producer_mono_us=1 telemetry_seq=1 producer_mono_us = 2 telemetry_seq = 2")
        boundary_prefix = "[[RPGMR_TELEMETRY_PIPE_BUF_BOUNDARY]] "
        boundary_payload_bytes = 430
        boundary_payload = boundary_prefix + ("x" * (boundary_payload_bytes - boundary_prefix.length))
        boundary_accepted = System.telemetry(boundary_payload)
        System.telemetry("[[RPGMR_TELEMETRY_DRAINED_DONE]] accepted=#{accepted} boundary_accepted=#{boundary_accepted ? 1 : 0}")
        """.write(
            to: fixture.appendingPathComponent("telemetry_drained_burst.rb"),
            atomically: true,
            encoding: .utf8
        )
        defer { try? FileManager.default.removeItem(at: sandboxRoot) }
        let executable = root.appendingPathComponent(
            "BuildArtifacts/MKXP/ruby18/mkxp-z.app/Contents/MacOS/mkxp-z-arm64",
            isDirectory: false
        )
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("Ruby 1.8 helper has not been built yet.")
        }

        let process = Process()
        let output = Pipe()
        let errorOutput = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = fixture
        process.environment = ProcessInfo.processInfo.environment.merging([
            "MKXPZ_CONFIG_PATH": fixture.appendingPathComponent("mkxp.json").path
        ]) { _, fixtureValue in fixtureValue }
        process.standardOutput = output
        process.standardError = errorOutput

        let startedAt = Date()
        try process.run()
        let outputDrain = PipeDataDrain(output.fileHandleForReading)
        let errorDrain = PipeDataDrain(errorOutput.fileHandleForReading)
        outputDrain.start()
        errorDrain.start()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                _ = kill(process.processIdentifier, SIGKILL)
            }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 5, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        let data = try XCTUnwrap(
            outputDrain.wait(timeout: .now() + 2),
            "stdout drain did not observe EOF after the helper exited"
        )
        let errorData = try XCTUnwrap(
            errorDrain.wait(timeout: .now() + 2),
            "stderr drain did not observe EOF after the helper exited"
        )
        let elapsed = Date().timeIntervalSince(startedAt)
        let text = String(decoding: data, as: UTF8.self)
        let errorText = String(decoding: errorData, as: UTF8.self)

        func unsignedCaptures(_ pattern: String) throws -> [UInt64] {
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(text.startIndex..., in: text)
            return regex.matches(in: text, range: range).compactMap { match in
                guard let capture = Range(match.range(at: 1), in: text) else { return nil }
                return UInt64(text[capture])
            }
        }

        let burstIndices = try unsignedCaptures(#"\[\[RPGMR_TELEMETRY_DRAINED_BURST\]\] index=(\d+)"#)
        let burstSequences = try unsignedCaptures(
            #"\[\[RPGMR_TELEMETRY_DRAINED_BURST\]\] index=\d+ producer_mono_us=\d+ telemetry_seq=(\d+)"#
        )
        let burstProducerClocks = try unsignedCaptures(
            #"\[\[RPGMR_TELEMETRY_DRAINED_BURST\]\] index=\d+ producer_mono_us=(\d+)"#
        )
        let reservedFieldSequence = try unsignedCaptures(
            #"\[\[RPGMR_TELEMETRY_RESERVED_FIELDS\]\] payload_producer_clock_us=1 payload_transport_sequence=1 producer_mono_us = 2 telemetry_seq = 2 producer_mono_us=\d+ telemetry_seq=(\d+)"#
        )
        let terminalDropped = try unsignedCaptures(
            #"\[\[MKXPZ_TELEMETRY_END\]\] telemetry_dropped=(\d+)"#
        )
        let terminalSequences = try unsignedCaptures(
            #"\[\[MKXPZ_TELEMETRY_END\]\] telemetry_dropped=\d+ telemetry_seq=(\d+)"#
        )
        let boundarySequences = try unsignedCaptures(
            #"\[\[RPGMR_TELEMETRY_PIPE_BUF_BOUNDARY\]\] x+ producer_mono_us=\d+ telemetry_seq=(\d+)"#
        )
        let doneSequences = try unsignedCaptures(
            #"\[\[RPGMR_TELEMETRY_DRAINED_DONE\]\] accepted=128 boundary_accepted=1 producer_mono_us=\d+ telemetry_seq=(\d+)"#
        )
        let boundaryLine = text.components(separatedBy: .newlines).first {
            $0.hasPrefix("[[RPGMR_TELEMETRY_PIPE_BUF_BOUNDARY]] ")
        }
        let maximumUInt64Digits = String(UInt64.max).utf8.count
        let maximumEnvelopeBytes = 1 + "producer_mono_us=".utf8.count + maximumUInt64Digits
            + 1 + "telemetry_seq=".utf8.count + maximumUInt64Digits
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0)
        // Detects a hung transport (the watchdog kills it at 5 s); a busy
        // machine legitimately needs more than 3 s to spawn the helper.
        XCTAssertLessThan(elapsed, 4.5)
        XCTAssertEqual(burstIndices, Array(0..<128).map(UInt64.init))
        XCTAssertEqual(burstSequences.count, 128)
        XCTAssertEqual(burstProducerClocks.count, 128)
        XCTAssertTrue(zip(burstSequences, burstSequences.dropFirst()).allSatisfy { $0.1 == $0.0 + 1 })
        XCTAssertTrue(zip(burstProducerClocks, burstProducerClocks.dropFirst()).allSatisfy { $0.1 >= $0.0 })
        XCTAssertEqual(reservedFieldSequence, [burstSequences.last.map { $0 + 1 }].compactMap { $0 })
        XCTAssertGreaterThan(430 + 96 + 1, 512)
        XCTAssertLessThanOrEqual(430 + maximumEnvelopeBytes + 1, 512)
        let boundaryPayload = boundaryLine?.components(separatedBy: " producer_mono_us=").first
        XCTAssertEqual(boundaryPayload?.utf8.count, 430)
        XCTAssertLessThanOrEqual((boundaryLine?.utf8.count ?? .max) + 1, 512)
        XCTAssertEqual(boundarySequences, [burstSequences.last.map { $0 + 2 }].compactMap { $0 })
        XCTAssertEqual(doneSequences, [burstSequences.last.map { $0 + 3 }].compactMap { $0 })
        XCTAssertTrue(text.contains("[[RPGMR_TELEMETRY_DRAINED_DONE]] accepted=128 boundary_accepted=1"))
        XCTAssertFalse(text.contains("[[MKXPZ_TELEMETRY_DROPPED]]"))
        XCTAssertEqual(terminalDropped, [0])
        XCTAssertEqual(terminalSequences, doneSequences)
        XCTAssertFalse(errorText.contains("[[MKXPZ_TELEMETRY_END_FAILED]]"))
    }

    func testMKXPZTelemetryTransportSurvivesPausedPipeWithOrderedDropMarker() throws {
        let root = repositoryRootURL()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MKXPTelemetryStress-\(UUID().uuidString)", isDirectory: true)
        let fixture = sandboxRoot.appendingPathComponent("fixture", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        try """
        {
          "customScript": "telemetry_stress.rb",
          "rgssVersion": 1,
          "title": "RPGMR telemetry stress",
          "fixedAspectRatio": true,
          "vsync": false
        }
        """.write(to: fixture.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)
        try """
        accepted = 0
        $stdout = STDERR
        Object.send(:remove_const, :STDOUT)
        Object.const_set(:STDOUT, STDERR)
        puts "[[RPGMR_REDIRECTED_STDOUT]] ordinary_ruby_output=stderr"
        raw_stdout = IO.new(1, "w")
        raw_stdout.sync = true
        plain_writer = Thread.new do
          2_000.times do |index|
            begin
              raw_stdout.write("[[RPGMR_CONCURRENT_STDOUT]] index=#{index}\\n")
            rescue Errno::EAGAIN, IOError
            end
          end
        end

        10_000.times do |index|
          accepted += 1 if System.telemetry("[[RPGMR_TELEMETRY_STRESS]] index=#{index}")
        end

        20.times do |index|
          System.telemetry("[[RPGMR_TELEMETRY_HEARTBEAT]] index=#{index} accepted=#{accepted}")
          sleep(0.05)
        end

        System.telemetry("[[RPGMR_TELEMETRY_DONE]] accepted=#{accepted} dropped=#{System.telemetry_dropped}")
        plain_writer.join
        """.write(to: fixture.appendingPathComponent("telemetry_stress.rb"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: sandboxRoot) }
        let executable = root.appendingPathComponent(
            "BuildArtifacts/MKXP/ruby18/mkxp-z.app/Contents/MacOS/mkxp-z-arm64",
            isDirectory: false
        )
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("Ruby 1.8 helper has not been built yet.")
        }

        let process = Process()
        let output = Pipe()
        let errorOutput = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = fixture
        process.environment = ProcessInfo.processInfo.environment.merging([
            "MKXPZ_CONFIG_PATH": fixture.appendingPathComponent("mkxp.json").path
        ]) { _, fixtureValue in fixtureValue }
        process.standardOutput = output
        process.standardError = errorOutput

        let startedAt = Date()
        try process.run()
        let errorDrain = PipeDataDrain(errorOutput.fileHandleForReading)
        errorDrain.start()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                _ = kill(process.processIdentifier, SIGKILL)
            }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6, execute: watchdog)

        // Leave stdout unread while the Ruby producer sends a 10k burst. The
        // RGSS thread must continue and the bounded native queue must drop.
        Thread.sleep(forTimeInterval: 0.4)
        let outputDrain = PipeDataDrain(output.fileHandleForReading)
        outputDrain.start()
        process.waitUntilExit()
        watchdog.cancel()
        let data = try XCTUnwrap(
            outputDrain.wait(timeout: .now() + 2),
            "stdout drain did not observe EOF after the helper exited"
        )
        let errorData = try XCTUnwrap(
            errorDrain.wait(timeout: .now() + 2),
            "stderr drain did not observe EOF after the helper exited"
        )
        let elapsed = Date().timeIntervalSince(startedAt)
        let text = String(decoding: data, as: UTF8.self)
        let errorText = String(decoding: errorData, as: UTF8.self)

        func unsignedCaptures(_ pattern: String) throws -> [UInt64] {
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(text.startIndex..., in: text)
            return regex.matches(in: text, range: range).compactMap { match in
                guard let capture = Range(match.range(at: 1), in: text) else { return nil }
                return UInt64(text[capture])
            }
        }

        let sequences = try unsignedCaptures(#"telemetry_seq=(\d+)"#)
        let dropped = try unsignedCaptures(#"\[\[MKXPZ_TELEMETRY_DROPPED\]\] telemetry_dropped=(\d+)"#)
        let terminalDropped = try unsignedCaptures(#"\[\[MKXPZ_TELEMETRY_END\]\] telemetry_dropped=(\d+)"#)
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertLessThan(elapsed, 3.0)
        XCTAssertFalse(sequences.isEmpty)
        XCTAssertTrue(zip(sequences, sequences.dropFirst()).allSatisfy { $0.1 >= $0.0 })
        XCTAssertGreaterThan(dropped.max() ?? 0, 0)
        XCTAssertEqual(terminalDropped.count, 1)
        XCTAssertEqual(terminalDropped.first, dropped.max())
        XCTAssertTrue(text.contains("[[RPGMR_CONCURRENT_STDOUT]]"))
        XCTAssertFalse(text.contains("[[RPGMR_REDIRECTED_STDOUT]]"))
        XCTAssertTrue(errorText.contains("[[RPGMR_REDIRECTED_STDOUT]]"))
    }
#endif

    func testCertificationSmokeAnalyzerRejectsBlackFramesAndIsBash3Compatible() throws {
        let scriptsURL = repositoryRootURL().appendingPathComponent("Scripts", isDirectory: true)
        let smokeURL = scriptsURL.appendingPathComponent("rpgmr_certification_smoke.sh", isDirectory: false)
        let seedCopyURL = scriptsURL.appendingPathComponent("rpgmr_seed_save_copy.rb", isDirectory: false)
        let analyzerURL = scriptsURL.appendingPathComponent("rpgmr_smoke_report.rb", isDirectory: false)
        let manifestURL = scriptsURL.appendingPathComponent("rpgmr_certification_manifest.rb", isDirectory: false)
        let smoke = try readSourceText(at: smokeURL)
        let seedCopy = try readSourceText(at: seedCopyURL)
        let analyzer = try readSourceText(at: analyzerURL)
        let manifest = try readSourceText(at: manifestURL)

        XCTAssertTrue(smoke.hasPrefix("#!/usr/bin/env bash\nset -euo pipefail"))
        XCTAssertFalse(smoke.contains("mapfile"))
        XCTAssertFalse(smoke.contains("readarray"))
        XCTAssertTrue(smoke.contains("RPGMR_CERTIFICATION_SMOKE=1"))
        XCTAssertTrue(smoke.contains("--strict-certification"))
        XCTAssertTrue(smoke.contains("--seed-saves"))
        XCTAssertTrue(smoke.contains("--campaign-id"))
        XCTAssertTrue(smoke.contains("RPGMR_CERTIFICATION_CAMPAIGN_ID=$CAMPAIGN_ID"))
        XCTAssertTrue(smoke.contains("--self-test"))
        XCTAssertTrue(smoke.contains("$isolated_root/Saves/$game_id"))
        XCTAssertTrue(smoke.contains("seed-saves.json"))
        XCTAssertTrue(smoke.contains("HOME=$SANDBOX_HOME"))
        XCTAssertTrue(smoke.contains("TMPDIR=$SANDBOX_TMP"))
        XCTAssertTrue(smoke.contains("XDG_CONFIG_HOME=$SANDBOX_XDG_CONFIG"))
        XCTAssertTrue(smoke.contains("external-state-before.json"))
        XCTAssertTrue(smoke.contains("external-state-after.json"))
        XCTAssertTrue(smoke.contains("verify_external_state_after_run"))
        XCTAssertTrue(smoke.contains("external-state-before.json is missing"))
        XCTAssertTrue(smoke.contains("shutdown_run_processes"))
        XCTAssertTrue(smoke.contains("runningApplicationWithProcessIdentifier"))
        XCTAssertTrue(smoke.contains("forced_shutdown_required"))
        XCTAssertTrue(smoke.contains("kill -TERM \"$app_pid\""))
        XCTAssertTrue(smoke.contains("attempts\" -lt 30"))
        XCTAssertTrue(smoke.contains("snapshot_game_artifacts"))
        XCTAssertTrue(smoke.contains("LastSave.dat"))
        XCTAssertTrue(smoke.contains("capture_current_gameplay_state"))
        XCTAssertTrue(smoke.contains("certification_game_title_from_library"))
        XCTAssertTrue(smoke.contains("certification seed gameTitle mismatch"))
        XCTAssertTrue(smoke.contains("\"$certification_game_title\""))
        XCTAssertTrue(smoke.contains("distinctPlayerCoordinates"))
        XCTAssertTrue(smoke.contains("strict_probe_key_for_elapsed"))
        XCTAssertTrue(smoke.contains("strict_probe_hid_input_for_elapsed"))
        XCTAssertTrue(smoke.contains("printf 'shift+%s\\n'"))
        XCTAssertTrue(smoke.contains("summary walkAttempts=%s walkVisibleAcks=%s dashAttempts=%s dashVisibleAcks=%s"))
        XCTAssertTrue(smoke.contains("210) printf 'left\\n'"))
        XCTAssertTrue(smoke.contains("330) printf 'up\\n'"))
        XCTAssertTrue(smoke.contains("450)"))
        XCTAssertTrue(smoke.contains(#"if [[ "$game_id" == "580E7623-7994-41B1-9F2A-67411B3EAE8C" ]]"#))
        XCTAssertTrue(smoke.contains("printf 'right\\n'"))
        XCTAssertTrue(smoke.contains("printf 'down\\n'"))
        XCTAssertTrue(smoke.contains("observation_seconds - 2"))
        XCTAssertTrue(smoke.contains("strict_probe_key_for_elapsed 43 45"))
        XCTAssertTrue(smoke.contains("write_strict_measurement_window"))
        XCTAssertTrue(smoke.contains(#"run_pid_directed_input "$run_dir/input-probe.log" "$helper_pid" "$probe_hid_input" "$probe_hold_seconds" 1 0"#))
        XCTAssertTrue(smoke.contains("measurement-window.json"))
        XCTAssertTrue(smoke.contains("SUSTAINED_SECONDS + STRICT_OBSERVATION_TAIL_SECONDS"))
        XCTAssertTrue(smoke.contains("STRICT_WARMUP_SECONDS=90"))
        XCTAssertTrue(smoke.contains("STRICT_OBSERVATION_TAIL_SECONDS=115"))
        XCTAssertFalse(smoke.contains("\"$run_index\" -eq 1"))
        XCTAssertNil(
            smoke.range(
                of: #"\brun_index\b[^\n]*(?:-eq|==)\s*[\"']?1\b"#,
                options: .regularExpression
            ),
            "Strict evidence must never be limited to run 1."
        )
        XCTAssertFalse(smoke.contains("analysis_mode=\"gameplay_smoke\""))
        XCTAssertTrue(smoke.contains("analysis_mode=\"strict\""))
        XCTAssertTrue(smoke.contains("certification_seed_directory=\"$run_dir/seed\""))
        XCTAssertTrue(smoke.contains("publish_certification_binding \"$certification_seed_directory\" \"$game_report_dir/seed\""))
        XCTAssertTrue(smoke.contains("startedElapsedSeconds"))
        XCTAssertTrue(smoke.contains("observedStartedElapsedSeconds"))
        XCTAssertTrue(smoke.contains("producerStartedMicroseconds"))
        XCTAssertTrue(smoke.contains("producerEndedMicroseconds"))
        XCTAssertTrue(smoke.contains("CLOCK_MONOTONIC_RAW"))
        XCTAssertTrue(smoke.contains("endedElapsedSeconds"))
        XCTAssertTrue(smoke.contains("visibleAckBefore"))
        XCTAssertTrue(smoke.contains("visibleAckAfter"))
        XCTAssertTrue(smoke.contains(#"smoke["schemaVersion"] == expected_smoke_schema"#))
        XCTAssertTrue(smoke.contains(#"game_id.casecmp?("580E7623-7994-41B1-9F2A-67411B3EAE8C") ? 13 : 12"#))
        XCTAssertTrue(smoke.contains("unicode_normalize(:nfd)"))
        XCTAssertTrue(smoke.contains("NFC filesystem path was not hashed as Foundation NFD bytes"))
        XCTAssertTrue(smoke.contains("elapsed=%s key=%s"))
        XCTAssertTrue(smoke.contains("RPGMR_CERTIFICATION_STRICT="))
        XCTAssertTrue(smoke.contains("MKXPZ_RGSS_TELEMETRY=$strict_environment"))
        XCTAssertTrue(smoke.contains("Scene_Map(inferred:movement)"))
        XCTAssertTrue(smoke.contains("rpgmr_smoke_report.rb"))
        XCTAssertTrue(seedCopy.contains("seed saves cannot contain symlinks"))
        XCTAssertTrue(seedCopy.contains("seed save root contains no recognized save artifact"))
        XCTAssertTrue(analyzer.contains("STRICT_SMOKE_SCHEMA_VERSION = 12"))
        XCTAssertTrue(analyzer.contains("strict_producer_clock_evidence_incomplete"))
        XCTAssertTrue(analyzer.contains("strict_producer_clock_regression_detected"))
        XCTAssertTrue(analyzer.contains("strict_unexpected_gameplay_clock_gap_detected"))
        XCTAssertTrue(analyzer.contains("strict_frame_clock_reset_detected"))
        XCTAssertTrue(analyzer.contains("strict_frame_clock_reset_evidence_incomplete"))
        XCTAssertTrue(analyzer.contains("producerClockEvidenceComplete"))
        XCTAssertTrue(analyzer.contains("producerClockMonotonic"))
        XCTAssertTrue(analyzer.contains("strictFinalInputVisualProgressionRequired"))
        XCTAssertTrue(analyzer.contains("strictFinalInputVisualProgressionComplete"))
        XCTAssertTrue(analyzer.contains("strict_final_input_visual_progression_incomplete"))
        XCTAssertTrue(analyzer.contains("strictWalkProbeAttemptCount"))
        XCTAssertTrue(analyzer.contains("strictWalkProbeVisibleAckCount"))
        XCTAssertTrue(analyzer.contains("strictInputMeasurementBaselinePresent"))
        XCTAssertTrue(analyzer.contains("walkMovementPairCount"))
        XCTAssertTrue(analyzer.contains("walkMovementDirectionMatchCount"))
        XCTAssertTrue(analyzer.contains("walkMovementEvidenceComplete"))
        XCTAssertTrue(analyzer.contains("strict_walk_movement_evidence_incomplete"))
        XCTAssertTrue(analyzer.contains("strictDashProbeAttemptCount"))
        XCTAssertTrue(analyzer.contains("strictDashProbeVisibleAckCount"))
        XCTAssertTrue(analyzer.contains("strict_walk_dash_input_evidence_incomplete"))
        XCTAssertTrue(analyzer.contains("dashInputActiveProbeCount"))
        XCTAssertTrue(analyzer.contains("dashEffectiveProbeCount"))
        XCTAssertTrue(analyzer.contains("dashMovementPairCount"))
        XCTAssertTrue(analyzer.contains("dashTemporalMatchCount"))
        XCTAssertTrue(analyzer.contains("dashVisibleAckCorrelationCount"))
        XCTAssertTrue(analyzer.contains("dashFastReleaseCount"))
        XCTAssertTrue(analyzer.contains("dashDirectionMatchCount"))
        XCTAssertTrue(analyzer.contains("dashSpeedTransitionCount"))
        XCTAssertTrue(analyzer.contains("dashUnmatchedStateProbeCount"))
        XCTAssertTrue(analyzer.contains("dashStateEvidenceRequired"))
        XCTAssertTrue(analyzer.contains("dashStateEvidenceComplete"))
        XCTAssertTrue(analyzer.contains("edge_seq"))
        XCTAssertTrue(analyzer.contains("edge_unix"))
        XCTAssertTrue(analyzer.contains("reported_dash"))
        XCTAssertTrue(analyzer.contains("strict_dash_state_evidence_incomplete"))
        XCTAssertTrue(analyzer.contains("measurementWindowApplied"))
        XCTAssertTrue(analyzer.contains("clip_segments_to_measurement"))
        XCTAssertTrue(analyzer.contains("measurement_end_elapsed"))
        XCTAssertTrue(analyzer.contains("post-window evidence contaminated strict metrics"))
        XCTAssertTrue(analyzer.contains("gameplaySceneEvidenceSources"))
        XCTAssertTrue(analyzer.contains("movement telemetry did not satisfy strict Scene_Map evidence"))
        XCTAssertTrue(analyzer.contains("512.25,1024.5"))
        XCTAssertTrue(analyzer.contains("--rederive-strict"))
        XCTAssertTrue(analyzer.contains("seed[\"gameTitle\"]"))
        XCTAssertTrue(analyzer.contains("Refusing to overwrite original smoke report"))
        XCTAssertTrue(analyzer.contains("changed fields other than gameTitle"))
        XCTAssertTrue(manifest.contains("def normalize_manual_notes"))
        XCTAssertTrue(manifest.contains("value.join(\"\\n\")"))
        XCTAssertTrue(manifest.contains("manual notes array was not normalized losslessly"))

        let seedCopySelfTest = Process()
        let seedCopyOutput = Pipe()
        seedCopySelfTest.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        seedCopySelfTest.arguments = [seedCopyURL.path(percentEncoded: false), "--self-test"]
        seedCopySelfTest.standardOutput = seedCopyOutput
        seedCopySelfTest.standardError = seedCopyOutput
        try seedCopySelfTest.run()
        seedCopySelfTest.waitUntilExit()
        let seedCopyMessage = String(decoding: try seedCopyOutput.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        XCTAssertEqual(seedCopySelfTest.terminationStatus, 0, seedCopyMessage)
        XCTAssertTrue(seedCopyMessage.contains("rpgmr_seed_save_copy self-test: PASS"), seedCopyMessage)

        let smokeSelfTest = Process()
        let smokeSelfTestOutput = Pipe()
        smokeSelfTest.executableURL = URL(fileURLWithPath: "/bin/bash")
        smokeSelfTest.arguments = [smokeURL.path(percentEncoded: false), "--self-test"]
        // Match `env -i`: certification must not depend on the interactive
        // shell exporting LANG/LC_ALL for Ruby filesystem strings to be UTF-8.
        smokeSelfTest.environment = [
            "HOME": FileManager.default.temporaryDirectory.path(percentEncoded: false),
            "PATH": "/usr/bin:/bin"
        ]
        smokeSelfTest.standardOutput = smokeSelfTestOutput
        smokeSelfTest.standardError = smokeSelfTestOutput
        try smokeSelfTest.run()
        smokeSelfTest.waitUntilExit()
        let smokeSelfTestMessage = String(
            decoding: try smokeSelfTestOutput.fileHandleForReading.readToEnd() ?? Data(),
            as: UTF8.self
        )
        XCTAssertEqual(smokeSelfTest.terminationStatus, 0, smokeSelfTestMessage)
        XCTAssertTrue(smokeSelfTestMessage.contains("rpgmr_certification_smoke self-test"), smokeSelfTestMessage)
        XCTAssertTrue(analyzer.contains("black framebuffer fixture passed unexpectedly"))
        XCTAssertTrue(analyzer.contains("static framebuffer fixture passed without visual progression"))
        XCTAssertTrue(analyzer.contains("animated framebuffer fixture failed unexpectedly"))
        XCTAssertTrue(analyzer.contains("sustained_visible_content_missing"))
        XCTAssertTrue(analyzer.contains("animated_visual_progression_missing"))
        XCTAssertTrue(analyzer.contains("stableGameplaySceneSeconds"))
        XCTAssertTrue(analyzer.contains("inputLatencyP95Frames"))
        XCTAssertTrue(analyzer.contains("sustainedMemoryGrowth"))
        XCTAssertTrue(analyzer.contains("busyWaitRegression"))
        XCTAssertTrue(analyzer.contains("stable_gameplay_segments"))
        XCTAssertTrue(analyzer.contains("transitionPacingHitch100"))
        XCTAssertTrue(analyzer.contains("transition hitch leaked into stable gameplay"))
        XCTAssertTrue(analyzer.contains("pixman invalid rectangle passed as informational"))
    }

    func testGameplayHarnessUsesValidatedSeedCopyAndEmitsManifest() throws {
        let scriptsURL = repositoryRootURL().appendingPathComponent("Scripts", isDirectory: true)
        let harnessURL = scriptsURL.appendingPathComponent("rpgmr_gameplay_harness.sh", isDirectory: false)
        let harness = try readSourceText(at: harnessURL)

        XCTAssertTrue(harness.hasPrefix("#!/usr/bin/env bash\nset -euo pipefail"))
        XCTAssertTrue(harness.contains("rpgmr_seed_save_copy.rb\" --self-test"))
        XCTAssertTrue(harness.contains("\"$game_report_dir/seed-saves.json\""))
        XCTAssertTrue(harness.contains("Seed save directory for %s not found beneath %s"))
        XCTAssertTrue(harness.contains("RPGMR_CERTIFICATION_SEED_DIR=$binding_directory"))
        XCTAssertTrue(harness.contains("RPGMR_CERTIFICATION_CAMPAIGN_ID=$CAMPAIGN_ID"))
        XCTAssertTrue(harness.contains("RPGMR_CERTIFICATION_CAMPAIGN_CREATED_AT=$CAMPAIGN_CREATED_AT"))
        XCTAssertTrue(harness.contains("certification_binding_digest"))
        XCTAssertTrue(harness.contains("rm -f \"$binding_directory/certification-seed.json\" \"$binding_directory/profile-payload.json\""))
        XCTAssertTrue(harness.contains("$binding_directory/certification-seed.json"))
        XCTAssertTrue(harness.contains("$save_binding_digest"))
        XCTAssertTrue(harness.contains("$reload_binding_digest"))
        XCTAssertFalse(harness.contains("cp -R \"$source/.\" \"$save_root/\""))
    }

    func testInteractiveHarnessesRejectLockedSessionAndTargetHelperPID() throws {
        let scriptsURL = repositoryRootURL().appendingPathComponent("Scripts", isDirectory: true)
        let gameplay = try readSourceText(at: scriptsURL.appendingPathComponent("rpgmr_gameplay_harness.sh"))
        let strictSmoke = try readSourceText(at: scriptsURL.appendingPathComponent("rpgmr_certification_smoke.sh"))
        let inputDriver = try readSourceText(at: scriptsURL.appendingPathComponent("rpgmr_hid_input.swift"))
        let pidOwnershipURL = scriptsURL.appendingPathComponent("rpgmr_pid_ownership.sh")
        let pidOwnership = try readSourceText(at: pidOwnershipURL)

        for harness in [gameplay, strictSmoke] {
            XCTAssertTrue(harness.contains("CGSSessionScreenIsLocked"))
            XCTAssertTrue(harness.contains("interactive_session_locked:"))
            XCTAssertTrue(harness.contains("exit 78"))
            XCTAssertTrue(
                harness.contains(#"APP_BUNDLE="$(cd "$(dirname "$APP_BUNDLE")" && pwd -P)/$(basename "$APP_BUNDLE")""#),
                "Relative --app-bundle paths must be canonicalized before validating the helper executable path."
            )
            XCTAssertTrue(harness.contains("trap 'handle_signal 130' INT"))
            XCTAssertTrue(harness.contains("trap 'handle_signal 143' TERM"))
            XCTAssertTrue(harness.contains("helper_pid_for_launch"))
            XCTAssertTrue(harness.contains("rpgmr_pid_ownership.sh"))
        }
        XCTAssertTrue(gameplay.contains("RPGMR_CERTIFICATION_INPUT_PROBE=1"))
        XCTAssertTrue(gameplay.contains(#""$temp_driver" 999999 shift+right"#))
        XCTAssertTrue(gameplay.contains("did not parse shift+right as a valid chord"))
        XCTAssertTrue(gameplay.contains("rpgmr_capture_launch_helper_pids"))
        XCTAssertTrue(gameplay.contains("rpgmr_owned_helper_processes"))
        XCTAssertTrue(gameplay.contains(#"if [[ "$driver_status" -eq 75 ]]"#))
        XCTAssertTrue(gameplay.contains(#""focus-retry" "$arg1" "started""#))
        XCTAssertTrue(gameplay.contains(#"request_exact_pid_focus "$helper_pid" "$ACTIVE_APP_PID""#))
        XCTAssertTrue(strictSmoke.contains("refresh_owned_helpers"))
        XCTAssertTrue(strictSmoke.contains("helper_ownership_count="))
        XCTAssertTrue(strictSmoke.contains("/usr/bin/caffeinate -disu -t 7200"))
        XCTAssertTrue(strictSmoke.contains("run_pid_directed_input()"))
        XCTAssertTrue(strictSmoke.contains(#"[[ "$status" -eq 75 ]] || return "$status""#))
        XCTAssertTrue(strictSmoke.contains(#"focus-retry\tpid=%s key=%s"#))
        XCTAssertTrue(strictSmoke.contains(#"request_exact_pid_focus "$1" "$CURRENT_APP_PID""#))
        XCTAssertTrue(strictSmoke.contains(#""$INPUT_DRIVER" --allow-background-pid-directed "$@""#))
        XCTAssertTrue(strictSmoke.contains(#"rpgmr_validate_new_helper_pid "$1" "$CURRENT_APP_PID" "$HELPER_ROOT""#))
        XCTAssertTrue(strictSmoke.contains("Refusing strict certification: an interactive FGplay 2 session is already active"))
        XCTAssertTrue(strictSmoke.contains("No process was terminated"))
        XCTAssertTrue(strictSmoke.contains(#"EXISTING_LAUNCHER_PIDS="$(pgrep -f '/FGplay 2\.app/Contents/MacOS/FGplay 2($| )'"#))
        XCTAssertTrue(strictSmoke.contains(#"EXISTING_HELPER_PIDS="$(pgrep -f '/FGplay 2\.app/Contents/Resources/MKXP/.*/mkxp-z\.app/Contents/MacOS/mkxp-z-arm64($| )'"#))
        XCTAssertTrue(strictSmoke.contains("exit 79"))
        XCTAssertTrue(strictSmoke.contains(#"if [[ "$SUSTAINED_SECONDS" -gt 0 ]]; then"#))
        XCTAssertFalse(strictSmoke.contains("STRICT_CERTIFICATION"))
        for harness in [gameplay, strictSmoke] {
            XCTAssertTrue(harness.contains("request_exact_pid_focus()"))
            XCTAssertTrue(harness.contains(#"rpgmr_validate_new_helper_pid "$target_pid" "$owner_pid" "$HELPER_ROOT""#))
            XCTAssertTrue(harness.contains(#"alarm $seconds; exec @ARGV"#))
            XCTAssertTrue(harness.contains("with timeout of 2 seconds"))
            XCTAssertTrue(harness.contains(#"first application process whose unix id is targetPID"#))
            XCTAssertTrue(harness.contains(#"set frontmost of first application process"#))
        }
        XCTAssertTrue(pidOwnership.contains("/bin/ps -o ppid= -p"))
        XCTAssertTrue(pidOwnership.contains("launch_orchestration"))
        XCTAssertTrue(pidOwnership.contains("rpgmr_process_group_members"))

        let ownershipSelfTest = Process()
        let ownershipOutput = Pipe()
        ownershipSelfTest.executableURL = URL(fileURLWithPath: "/bin/bash")
        ownershipSelfTest.arguments = [pidOwnershipURL.path(percentEncoded: false)]
        ownershipSelfTest.standardOutput = ownershipOutput
        ownershipSelfTest.standardError = ownershipOutput
        try ownershipSelfTest.run()
        ownershipSelfTest.waitUntilExit()
        let ownershipMessage = String(
            decoding: try ownershipOutput.fileHandleForReading.readToEnd() ?? Data(),
            as: UTF8.self
        )
        XCTAssertEqual(ownershipSelfTest.terminationStatus, 0, ownershipMessage)
        XCTAssertTrue(ownershipMessage.contains("rpgmr_pid_ownership self-test: PASS"), ownershipMessage)
        XCTAssertTrue(inputDriver.contains("let activationDeadline = Date().addingTimeInterval(15.0)"))
        XCTAssertTrue(inputDriver.contains("let activationRetryInterval = 0.25"))
        XCTAssertTrue(inputDriver.contains("import ApplicationServices"))
        XCTAssertTrue(inputDriver.contains("func requestTargetFocus()"))
        XCTAssertTrue(inputDriver.contains("AXUIElementCreateApplication(pid)"))
        XCTAssertTrue(inputDriver.contains("kAXFrontmostAttribute as CFString"))
        XCTAssertTrue(inputDriver.contains("requestTargetFocus()"))
        XCTAssertTrue(inputDriver.contains("func targetIsFrontmost() -> Bool"))
        XCTAssertTrue(inputDriver.contains("NSWorkspace.shared.frontmostApplication?.processIdentifier == pid"))
        XCTAssertFalse(inputDriver.contains("return application.isActive"))
        XCTAssertTrue(inputDriver.contains("while !targetIsFrontmost() && Date() < activationDeadline"))
        XCTAssertTrue(inputDriver.contains("if !targetIsFrontmost()"))
        XCTAssertTrue(inputDriver.contains("refusing PID-directed delivery"))
        XCTAssertTrue(inputDriver.contains("exitCode: Int32 = 2"))
        XCTAssertTrue(inputDriver.contains("exitCode: 75"))
        XCTAssertTrue(inputDriver.contains("application.activate(options: [.activateAllWindows])"))
        XCTAssertFalse(inputDriver.contains(".activateIgnoringOtherApps"))
        XCTAssertTrue(inputDriver.contains("allowsBackgroundPIDDirectedDelivery"))
        XCTAssertTrue(inputDriver.contains(#"--allow-background-pid-directed"#))
        XCTAssertTrue(inputDriver.contains("if !allowsBackgroundPIDDirectedDelivery"))
        XCTAssertTrue(inputDriver.contains("frontmostPID="))
        XCTAssertTrue(inputDriver.contains("frontmostBundle="))
        XCTAssertFalse(inputDriver.contains("continuing with PID-directed delivery"))
        XCTAssertTrue(inputDriver.contains(#""shift": 56"#))
        XCTAssertTrue(inputDriver.contains(#"split(separator: "+", omittingEmptySubsequences: false)"#))
        XCTAssertTrue(inputDriver.contains("for keyDown in keyDownEvents"))
        XCTAssertTrue(inputDriver.contains("for keyUp in keyUpEvents.reversed()"))
        XCTAssertTrue(inputDriver.contains("keyDown.postToPid(pid)"))
        XCTAssertTrue(inputDriver.contains("keyUp.postToPid(pid)"))
        XCTAssertFalse(inputDriver.contains("post(tap: .cghidEventTap)"))
        let focusFailureGuard = try XCTUnwrap(inputDriver.range(of: "if !targetIsFrontmost()"))
        let eventSourceCreation = try XCTUnwrap(inputDriver.range(of: "guard let source = CGEventSource"))
        let firstPIDDirectedPost = try XCTUnwrap(inputDriver.range(of: ".postToPid(pid)"))
        XCTAssertLessThan(focusFailureGuard.lowerBound, eventSourceCreation.lowerBound)
        XCTAssertLessThan(eventSourceCreation.lowerBound, firstPIDDirectedPost.lowerBound)
    }

    func testMKXPZGraphicsSourceDoesNotDoubleSleepAfterLateRubyFrame() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("src", isDirectory: true)
            .appendingPathComponent("display", isDirectory: true)
            .appendingPathComponent("graphics.cpp", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("resyncAndSkipNextDelay"))
        XCTAssertTrue(source.contains("skipNextDelay"))
        XCTAssertTrue(source.contains("late_present_skip="))
        XCTAssertTrue(source.contains("deadline_abs_skip_late"))
        XCTAssertTrue(source.contains("Late Ruby/script frames must present immediately"))
        XCTAssertFalse(source.contains("p->fpsLimiter.resetFrameAdjust();\n        }\n    }\n    \n    p->checkResize();"))
    }

    func testMKXPZResizePublishesLogicalAndDrawableSizesAtomically() throws {
        let mkxpSourceRoot = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("src", isDirectory: true)
        let eventHeader = try readSourceText(at: mkxpSourceRoot.appendingPathComponent("eventthread.h"))
        let eventSource = try readSourceText(at: mkxpSourceRoot.appendingPathComponent("eventthread.cpp"))
        let mainSource = try readSourceText(at: mkxpSourceRoot.appendingPathComponent("main.cpp"))
        let graphicsSource = try readSourceText(
            at: mkxpSourceRoot
                .appendingPathComponent("display", isDirectory: true)
                .appendingPathComponent("graphics.cpp")
        )

        XCTAssertTrue(eventHeader.contains("struct WindowSizeUpdate"))
        XCTAssertTrue(eventHeader.contains("UnidirMessage<WindowSizeUpdate> windowSizeUpdateMsg"))
        XCTAssertFalse(eventHeader.contains("UnidirMessage<Vec2i> drawableSizeMsg"))
        XCTAssertTrue(eventSource.contains("windowSizeUpdateMsg.post("))
        XCTAssertTrue(mainSource.contains("windowSizeUpdateMsg.post("))
        XCTAssertTrue(graphicsSource.contains("windowSizeUpdateMsg.poll(sizeUpdate)"))
        XCTAssertTrue(graphicsSource.contains("sizeUpdate.windowSize"))
        XCTAssertTrue(graphicsSource.contains("sizeUpdate.drawableSize"))
        XCTAssertFalse(graphicsSource.contains("drawableSizeMsg.poll"))
        XCTAssertTrue(graphicsSource.contains("static_cast<float>(drawableSize.x)"))
        XCTAssertTrue(graphicsSource.contains("static_cast<float>(logicalWindowSize.x)"))
    }

    func testMKXPZSupportsAFramebufferSizeIndependentFromTheNativeWindow() throws {
        let mkxpSourceRoot = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("src", isDirectory: true)
        let configHeader = try readSourceText(at: mkxpSourceRoot.appendingPathComponent("config.h"))
        let configSource = try readSourceText(at: mkxpSourceRoot.appendingPathComponent("config.cpp"))
        let graphicsSource = try readSourceText(
            at: mkxpSourceRoot
                .appendingPathComponent("display", isDirectory: true)
                .appendingPathComponent("graphics.cpp")
        )

        XCTAssertTrue(configHeader.contains("int gameScreenW"))
        XCTAssertTrue(configHeader.contains("int gameScreenH"))
        XCTAssertTrue(configSource.contains("{\"gameScreenW\", 0}"))
        XCTAssertTrue(configSource.contains("{\"gameScreenH\", 0}"))
        XCTAssertTrue(configSource.contains("const int primaryGameScreenW = gameScreenW"))
        XCTAssertTrue(configSource.contains("const int primaryGameScreenH = gameScreenH"))
        XCTAssertTrue(configSource.contains("gameScreenW = primaryGameScreenW"))
        XCTAssertTrue(configSource.contains("gameScreenH = primaryGameScreenH"))
        XCTAssertTrue(graphicsSource.contains("initialGameScreenSize(rtData->config)"))
        XCTAssertTrue(graphicsSource.contains("config.gameScreenW > 0 && config.gameScreenH > 0"))
        XCTAssertTrue(graphicsSource.contains("return Vec2i(config.gameScreenW, config.gameScreenH)"))
    }

    func testMKXPZBindingNormalizesPokemonZRuby18SyntaxForRuby3Parity() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("ThirdParty", isDirectory: true)
            .appendingPathComponent("mkxp-z", isDirectory: true)
            .appendingPathComponent("binding", isDirectory: true)
            .appendingPathComponent("binding-mri.cpp", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("normalizeLegacyWhenColonCaseSyntax"))
        XCTAssertTrue(source.contains("ruby18_when_colon_case"))
        XCTAssertTrue(source.contains("line.compare(codeStart, 4, \"when\")"))
        XCTAssertTrue(source.contains("findTopLevelWhenColon"))
        XCTAssertTrue(source.contains("parenDepth == 0 && bracketDepth == 0 && braceDepth == 0"))
        XCTAssertTrue(source.contains("sawTernaryQuestion"))
        XCTAssertTrue(source.contains("namespaceColon"))
        XCTAssertTrue(source.contains("symbolLiteralColon"))
        XCTAssertTrue(source.contains("isRubySymbolLiteralStart"))
        XCTAssertTrue(source.contains("isRubySymbolLiteralPrefixCharacter"))
        XCTAssertTrue(source.contains("isRubySymbolLiteralPrefixKeyword"))
        XCTAssertTrue(source.contains("isRubySymbolLiteralColon"))
        XCTAssertTrue(source.contains("case '=':"))
        XCTAssertTrue(source.contains("case '!'"))
        XCTAssertTrue(source.contains("isRubySymbolLiteralPrefixCharacter(line[previousTokenEnd - 1])"))
        XCTAssertTrue(source.contains("token == \"return\""))
        XCTAssertTrue(source.contains("token == \"then\""))
        XCTAssertTrue(source.contains("isRubySymbolLiteralPrefixKeyword(line, searchStart, previousTokenEnd)"))
        XCTAssertTrue(source.contains("symbolLiteralColon =\n                    isRubySymbolLiteralColon"))
        XCTAssertFalse(source.contains("findTopLevelWhenColon(line, colonPos + 1"))
        XCTAssertFalse(source.contains("while (colonPos != std::string::npos"))
        XCTAssertTrue(source.contains("line.replace(colonPos, 1, \" then \")"))
        XCTAssertTrue(source.contains("line.erase(colonPos, 1)"))
        XCTAssertTrue(source.contains("normalizePokemonZLoadScreenRetry"))
        XCTAssertTrue(source.contains("pokemon_z_load_retry_to_next"))
        XCTAssertTrue(source.contains("lastNonWhitespace"))
        XCTAssertTrue(source.contains("\"retry if deleting==false\""))
        XCTAssertTrue(source.contains("normalized.append(\"next if deleting==false\")"))
        XCTAssertTrue(source.contains("normalizePokemonZJSONRegexEscapes"))
        XCTAssertTrue(source.contains("legacy_json_regex_escapes"))
        XCTAssertTrue(source.contains("legacyRange = \"\\\\x00-\\\\x1f\\\\x7f-\\\\x9f\""))
        XCTAssertTrue(source.contains("ruby3Range = \"\\\\u0000-\\\\u001f\\\\u007f-\\\\u009f\""))
        XCTAssertTrue(source.contains("line.find(\"stringLiterals=\")"))
        XCTAssertTrue(source.contains("if (normalizePokemonZJSONRegexEscapes(source))"))
        XCTAssertTrue(source.contains("normalizeLegacySingleByteStringIndexReads"))
        XCTAssertTrue(source.contains("legacy_single_byte_string_index_reads"))
        XCTAssertTrue(source.contains("\"file.read(1)[0]\""))
        XCTAssertTrue(source.contains("\"file.read(1).unpack(\\\"C\\\")[0]\""))
        XCTAssertTrue(source.contains("scriptName == \"PScreen_Load\""))
        XCTAssertFalse(source.contains("scriptName == \"PSystem_Utilities_NUEVO\""))
        XCTAssertFalse(source.contains("scriptName == \"PSystem_Utilities NUEVO\""))
        XCTAssertTrue(source.contains("normalizePokemonZFileMixinByteReaders"))
        XCTAssertTrue(source.contains("pokemon_z_file_fgetb_byte_to_integer"))
        XCTAssertTrue(source.contains("scriptName == \"File_Mixins\""))
        XCTAssertTrue(source.contains("ret=ret.unpack(\\\"C\\\")[0] if ret.is_a?(String)"))
        XCTAssertTrue(source.contains("i=i.unpack(\\\"C\\\")[0] if i.is_a?(String)"))
        XCTAssertTrue(source.contains("hasCarriageReturn"))
        XCTAssertFalse(source.contains("normalizePokemonZEventCallbackReturns"))
        XCTAssertFalse(source.contains("pokemon_z_event_callback_return_to_next_v1"))
        XCTAssertFalse(source.contains("normalizePokemonZProcCallbackReturns"))
        XCTAssertFalse(source.contains("pokemon_z_proc_return_to_next"))
        XCTAssertTrue(source.contains("scriptName == \"PokeBattle_Battler\""))
    }

    func testCompatibilityPerformanceScriptsRateLimitNoisyTelemetry() async throws {
        // The certified legacy profiles intentionally replace Inori's Ruby
        // CustomTilemap hooks with their profile-scoped native tilemap. Keep
        // testing Inori's fallback telemetry on an ordinary compatible game.
        let directory = try temporaryGame(named: "Pokemon Telemetry Compat")
        try makeXPProject(at: directory, title: "Pokemon Telemetry Compat")
        var compatibilityProfile = CompatibilityProfile.default(pokemonEssentialsLikely: true)
        compatibilityProfile.mapOptimizer = true

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Telemetry Compat",
                runtimeProfile: .default(for: .rgssXP),
                compatibilityProfile: compatibilityProfile
            )
        )

        XCTAssertTrue(
            prepared.compatibilityPreloadScriptURLs.contains {
                $0.lastPathComponent == "mapoptimizer.rb"
            }
        )

        // inoritilemapfix_postload.rb: one-off events per (map, tileset), the 5 s probe
        // limit and per-tilemap prewarm state that restarts on a map change (TT13), the
        // incremental prewarm (TT5); mapoptimizer.rb is the bare marker (TO1).
        try assertMacStubBehaviour(["TT5", "TT13", "TO1"], in: prepared)

        let unicodeBitmapPostloadURL = try XCTUnwrap(
            prepared.compatibilityPostloadScriptURLs.first(where: { $0.lastPathComponent == "unicode_bitmap_fallback_postload.rb" })
        )
        let unicodeBitmapPostload = try String(contentsOf: unicodeBitmapPostloadURL, encoding: .utf8)
        XCTAssertTrue(unicodeBitmapPostload.contains("emit_once"))
        XCTAssertFalse(unicodeBitmapPostload.contains("rpgCachePreferred"))
        XCTAssertFalse(unicodeBitmapPostload.contains("bitmapNewPreferred"))
        XCTAssertTrue(unicodeBitmapPostload.contains("rpgCacheFallback"))
        XCTAssertTrue(unicodeBitmapPostload.contains("bitmapNewFallback"))
    }

    func testNonCertifiedPokemonProjectDoesNotInstallGameplayPerformancePostload() async throws {
        let directory = try temporaryGame(named: "Pokemon Generic")
        try makeXPProject(at: directory, title: "Pokemon Generic")

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Generic", runtimeProfile: .default(for: .rgssXP))
        )

        XCTAssertFalse(prepared.compatibilityPostloadScriptURLs.map(\.lastPathComponent).contains("compat_gameplay_performance_postload.rb"))
    }

    func testExplicitScreenOverrideWinsWithEssentialsParity() async throws {
        let directory = try temporaryGame(named: "Pokemon Custom Screen")
        try makeXPProject(at: directory, title: "Pokemon Custom Screen")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("PBS"), withIntermediateDirectories: true, attributes: nil)
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.screenSize = ScreenSize(width: 800, height: 600)

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Custom Screen", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["defScreenW"] as? Int, 800)
        XCTAssertEqual(config["defScreenH"] as? Int, 600)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
    }

    func testEssentialsParityKeepsDefaultScreenWhenGameDoesNotRequestAnother() async throws {
        let directory = try temporaryGame(named: "Pokemon Default Screen")
        try makeXPProject(at: directory, title: "Pokemon Default Screen")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("PBS"), withIntermediateDirectories: true, attributes: nil)

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Default Screen", runtimeProfile: .default(for: .rgssXP))
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["defScreenW"] as? Int, 640)
        XCTAssertEqual(config["defScreenH"] as? Int, 480)
        XCTAssertEqual(config["enableBlitting"] as? Bool, true)
    }

    func testEngineDefaultRGSSLaunchDoesNotInjectFixedFramerate() async throws {
        let directory = try temporaryGame(named: "Pokemon Engine Default")
        try makeXPProject(at: directory, title: "Pokemon Engine Default")
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .engineDefault

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Engine Default", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
    }

    func testDisplayRefreshRGSSLaunchUsesRefreshSync() async throws {
        let directory = try temporaryGame(named: "Pokemon Display Refresh")
        try makeXPProject(at: directory, title: "Pokemon Display Refresh")
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .displayRefresh

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Display Refresh", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fixedFramerate"] as? Int, 0)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, true)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, false)
    }

    func testCustomRGSSLaunchMapsExplicitPacingFields() async throws {
        let directory = try temporaryGame(named: "Pokemon Custom Pacing")
        try makeXPProject(at: directory, title: "Pokemon Custom Pacing")
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 72
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = true
        runtimeProfile.customFrameSkip = true

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Custom Pacing", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fixedFramerate"] as? Int, 72)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, true)
        XCTAssertEqual(config["frameSkip"] as? Bool, true)
    }

    func testCustomRuntimePacingCanEnableFrameSkipWithoutForcingFixedFramerate() async throws {
        let directory = try temporaryGame(named: "Pokemon Runtime Pacing Frame Skip")
        try makeXPProject(at: directory, title: "Pokemon Runtime Pacing Frame Skip")
        try """
        {
          "fixedFramerate": 60,
          "syncToRefreshrate": true,
          "vsync": true,
          "frameSkip": false
        }
        """.write(to: directory.appendingPathComponent("mkxp.json"), atomically: true, encoding: .utf8)

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = nil
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = true

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(at: directory, title: "Pokemon Runtime Pacing Frame Skip", runtimeProfile: runtimeProfile)
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["fixedFramerate"] as? Int, 60)
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertEqual(config["vsync"] as? Bool, false)
        XCTAssertEqual(config["frameSkip"] as? Bool, true)
        XCTAssertNotNil(prepared.preflightDiagnostics.first(where: {
            $0.source == "frame_pacing_configuration" &&
            $0.message.contains("runtimeMode=runtime_frame_rate") &&
            $0.message.contains("frameSkip=on")
        }))
    }

    func testLegacyRecordInfersManualRuntimeSelectionWhenRubyVersionDiffersFromDefault() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy XP",
          "engine": "rgssXP",
          "runtimeKind": "rgss",
          "sourceMode": "imported",
          "runtimeProfile": {
            "rubyVersion": "ruby30",
            "useHTTPServer": false,
            "usePathCache": true,
            "useDownscale": true,
            "fontScale": 0.75,
            "screenSize": {
              "width": 640,
              "height": 480
            },
            "vsync": false,
            "frameSkip": 0,
            "fixedAspectRatio": true
          },
          "compatibilityProfile": {
            "pokemonEssentialsFixes": true,
            "pokemonInputOverride": true,
            "disableAutoTiles": false,
            "inoriTilemapFix": true,
            "mapOptimizer": false
          }
        }
        """

        let decoder = JSONDecoder()
        let record = try decoder.decode(GameRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.runtimeSelectionMode, .manual)
        XCTAssertEqual(record.compatibilityProfile.pokemonEssentialsParityOverlay, true)
        XCTAssertEqual(record.runtimeProfile.fontScale, 1.0)
        XCTAssertEqual(record.runtimeProfile.preferMetalRenderer, false)
        XCTAssertEqual(record.runtimeProfile.integerScalingActive, false)
        XCTAssertEqual(record.runtimeProfile.integerScalingLastMile, true)
        XCTAssertEqual(record.runtimeProfile.fontKerning, false)
        XCTAssertEqual(record.runtimeProfile.fontHinting, 3)
        XCTAssertEqual(record.runtimeProfile.fontHeightReporting, 1)
        XCTAssertEqual(record.runtimeProfile.fontOutlineCrop, true)
        XCTAssertEqual(record.runtimeProfile.rgssFramePacingMode, .legacyFixed)
        XCTAssertEqual(record.runtimeProfile.customVSync, false)
        XCTAssertEqual(record.runtimeProfile.customFrameSkip, false)
    }

    func testRuntimeProfileRoundTripsRGSSFramePacingModes() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for mode in RGSSFramePacingMode.allCases {
            var profile = RuntimeProfile.default(for: .rgssXP)
            profile.rgssFramePacingMode = mode
            profile.customFixedFramerate = mode == .custom ? 72 : nil
            profile.customSyncToRefreshrate = mode == .custom
            profile.customVSync = mode == .custom
            profile.customFrameSkip = mode == .custom

            let data = try encoder.encode(profile)
            let decoded = try decoder.decode(RuntimeProfile.self, from: data)
            XCTAssertEqual(decoded, profile)
        }
    }

    func testIOSPokemonAnilDashPrependSurvivesLatePluginRedefinition() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let postloadURL = repositoryRoot
            .appendingPathComponent("ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_input.rb")
        // Behaviour only: the iOS input layer is loaded into a plain Ruby with
        // a simulated Game_Player and driven like Anil's scripts drive it.
        try validateIOSAnilRunningPaceBehavior(at: postloadURL)
    }

    /// Anil's update plugin starts a Windows program through IO.popen. On
    /// iOS the input layer must answer with an empty stream, explain the
    /// import flow once per request and never start a process. Runs the
    /// engine's own behaviour scenario (tools/test_input_layer.rb).
    func testIOSPokemonAnilUpdaterBridgeExplainsTheImportFlow() throws {
        try runIOSInputLayerScenario("anil_updater_bridge")
        try runIOSInputLayerScenario("other_profile_keeps_processes")
    }

    private func runIOSInputLayerScenario(_ scenario: String) throws {
        let driver = repositoryRootURL().appendingPathComponent(
            "ThirdParty/mkxp-z-apple-mobile/tools/test_input_layer.rb"
        )
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [driver.path, scenario]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let text = String(
            decoding: try output.fileHandleForReading.readToEnd() ?? Data(),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, text)
        XCTAssertTrue(text.contains("PASS \(scenario)"), text)
    }

    func testPokemonAfricanvsCrossPlatformGIFAndLegacyInputSupportCannotRegress() throws {
        let repositoryRoot = repositoryRootURL()
        let macBitmap = try readSourceText(
            at: repositoryRoot.appendingPathComponent("ThirdParty/mkxp-z/src/display/bitmap.cpp")
        )
        let mobileBitmap = try readSourceText(
            at: repositoryRoot.appendingPathComponent("ThirdParty/mkxp-z-apple-mobile/src/display/bitmap.cpp")
        )
        let mobileWin32Input = try readSourceText(
            at: repositoryRoot.appendingPathComponent(
                "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb"
            )
        )
        let mobileEventThread = try readSourceText(
            at: repositoryRoot.appendingPathComponent(
                "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
            )
        )

        for bitmap in [macBitmap, mobileBitmap] {
            XCTAssertTrue(bitmap.contains("#include \"libnsgif/libnsgif.h\""))
            XCTAssertTrue(bitmap.contains("IMG_isGIF(&ops)"))
            XCTAssertTrue(bitmap.contains("gif_decode_frame(handler.gif, i)"))
            XCTAssertTrue(bitmap.contains("p->animation.enabled = true"))
        }
        // The input layer (scripts/postload/pokemon_input.rb) is checked by
        // behaviour below: Africanvs reads keys before $PokemonSystem exists.
        XCTAssertTrue(mobileWin32Input.contains("module NativeInputFrameSync"))
        XCTAssertTrue(mobileWin32Input.contains("NativeInputFrameSync.sync"))
        XCTAssertTrue(mobileWin32Input.contains("Input.fgplay_read_keys"))
        XCTAssertTrue(mobileEventThread.contains("#ifndef RPGMR_HOST_CONTROLLER_INPUT"))
        try validateAfricanvsPreMainWin32Input(
            at: repositoryRoot.appendingPathComponent(
                "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb"
            )
        )
        try validateAfricanvsMobileInputBeforePokemonSystem(at: repositoryRoot)
    }

    func testInternetPermissionDecidesHelperNetworkPolicyAndSharedLayers() async throws {
        let directory = try temporaryGame(named: "Online")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Online")
        let suite = "fgplay.tests.internet.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GameInternetPermissionStore(defaults: defaults)
        let gameID = UUID()
        let request = makeXPLaunchRequest(
            at: directory,
            title: "Online",
            runtimeProfile: .default(for: .rgssXP),
            gameID: gameID
        )
        func prepare() async throws -> PreparedRGSSLaunch {
            try await RGSSRuntimeSession(internetPermissions: store).prepareLaunch(
                for: request,
                processEnvironment: ["RPGMR_NETWORK_CONSENT": "allowed"]
            )
        }

        // No decision: the helper asks before the first connection.
        var prepared = try await prepare()
        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_POLICY"], "game_online")
        XCTAssertNil(prepared.environment["RPGMR_NETWORK_CONSENT"])
        let preloads = prepared.launcherBasePreloadScriptURLs.map(\.lastPathComponent)
        let win32 = try XCTUnwrap(preloads.firstIndex(of: "win32_wrap.rb"))
        XCTAssertEqual(preloads[win32 + 1], "http_compat.rb")
        XCTAssertEqual(preloads[win32 + 2], "fgplay_network_compat.rb")
        XCTAssertTrue(prepared.launcherBasePostloadScriptURLs.contains { $0.lastPathComponent == "pokemon_online_stubs.rb" })

        store.setPermission(.allowed, for: gameID)
        prepared = try await prepare()
        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_POLICY"], "game_online")
        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_CONSENT"], "allowed")

        store.setPermission(.denied, for: gameID)
        prepared = try await prepare()
        XCTAssertEqual(prepared.environment["RPGMR_NETWORK_POLICY"], "certified_offline")
        XCTAssertNil(prepared.environment["RPGMR_NETWORK_CONSENT"])
    }

    func testRememberedRubySwitchRunsAutomaticGameOnTheOtherRuby() async throws {
        let directory = try temporaryGame(named: "Legacy")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try makeXPProject(at: directory, title: "Legacy")
        let gameID = UUID()
        defer { GameLaunchAdjustmentStore.setAdjustments([], for: gameID) }
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby30
        let request = makeXPLaunchRequest(
            at: directory,
            title: "Legacy",
            runtimeProfile: runtimeProfile,
            gameID: gameID
        )

        var prepared = try await RGSSRuntimeSession().prepareLaunch(for: request, processEnvironment: [:])
        XCTAssertEqual(prepared.environment["MKXPZ_REQUESTED_RUNNER_VARIANT"], "ruby30")

        GameLaunchAdjustmentStore.setAdjustments(.switchRuby, for: gameID)
        prepared = try await RGSSRuntimeSession().prepareLaunch(for: request, processEnvironment: [:])
        XCTAssertEqual(prepared.environment["MKXPZ_REQUESTED_RUNNER_VARIANT"], "ruby18")
    }

    private func temporaryGame(named name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        return url
    }

    private func writeRGSSADVersionOne(entries: [(String, Data)], to url: URL) throws {
        var output = Data("RGSSAD\0".utf8)
        output.append(1)
        var key: UInt32 = 0xDEAD_CAFE
        func encryptedUInt32(_ value: UInt32) {
            var littleEndian = (value ^ key).littleEndian
            output.append(Data(bytes: &littleEndian, count: MemoryLayout<UInt32>.size))
            key = key &* 7 &+ 3
        }
        for (name, payload) in entries {
            let bytes = Array(name.utf8)
            encryptedUInt32(UInt32(bytes.count))
            for byte in bytes {
                output.append(byte ^ UInt8(truncatingIfNeeded: key))
                key = key &* 7 &+ 3
            }
            encryptedUInt32(UInt32(payload.count))
            output.append(payload)
        }
        try output.write(to: url, options: .atomic)
    }

    private func makeXPProject(at directory: URL, title: String) throws {
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data"), withIntermediateDirectories: true, attributes: nil)
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=\(title)
        """.write(to: directory.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: directory.appendingPathComponent("Data/Scripts.rxdata").path(percentEncoded: false), contents: Data())
    }

    private func makeCertifiedPokemonZTitleAssets(at directory: URL) throws {
        let fm = FileManager.default
        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Audio/BGM/Titulo.ogg"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func makeCertifiedAnilTitleAssets(at directory: URL) throws {
        let fm = FileManager.default
        for relativePath in [
            "Graphics/Titles/title.png",
            "Graphics/Titles/start.png",
            "Graphics/Titles/logo1.png"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func makeCertifiedLukaTitleAssets(at directory: URL) throws {
        let fm = FileManager.default
        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func makeCertifiedOpaloTitleAssets(at directory: URL) throws {
        let fm = FileManager.default
        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/start.png"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func makeCertifiedAfricanvsAssets(at directory: URL) throws {
        let fm = FileManager.default
        for relativePath in [
            "Graphics/Titles/intro1.png",
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Graphics/Pictures/introMarill.gif"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func writeScriptPackMarkers(_ markers: [String], to directory: URL) throws {
        let data = Data(markers.joined(separator: "\n").utf8)
        try data.write(to: directory.appendingPathComponent("Data/Scripts.rxdata"))
    }

    private func writeBinaryScriptPackMarkers(_ markers: [String], to directory: URL) throws {
        var data = Data([0x00, 0xFF, 0x10, 0x00])
        for marker in markers {
            data.append(Data([0x00, 0xFE, 0x00]))
            data.append(Data(marker.utf8))
            data.append(Data([0x00, 0x80, 0x00]))
        }
        try data.write(to: directory.appendingPathComponent("Data/Scripts.rxdata"))
    }

    private func validateRubySyntax(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = ["-wc", url.path(percentEncoded: false)]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
    }

    private func validateAfricanvsMobileInputBeforePokemonSystem(
        at repositoryRoot: URL
    ) throws {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        try Data("pokemon_africanvs".utf8).write(
            to: temporaryRoot.appendingPathComponent(".certified-profile")
        )

        let postloadURL = repositoryRoot.appendingPathComponent(
            "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_input.rb"
        )
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            #"""
            managed_dir, postload = ARGV
            module MKXP
              class << self
                attr_accessor :managed_dir
              end
              def self.managed_config_dir; managed_dir; end
              def self.use_in_game_keyboard?; false; end
              def self.puts(_message); end
            end
            MKXP.managed_dir = managed_dir
            $PokemonSystem = nil
            # The engine's snapshot functions (binding/input-binding.cpp).
            module Input
              class << self
                attr_accessor :native_updates, :win32_updates
              end
              self.native_updates = 0
              self.win32_updates = 0
              def self.engine_update; self.native_updates += 1; end
              def self.engine_skip_next_update(on); was, @skip = @skip, on; was; end
              def self.engine_fast_forward?; false; end
              def self.engine_press?(_key); true; end
              def self.engine_trigger?(_key); false; end
              def self.engine_repeat?(_key); false; end
              def self.engine_pressex?(_key); false; end
              def self.engine_triggerex?(_key); false; end
              def self.engine_repeatex?(_key); false; end
              def self.engine_releaseex?(_key); false; end
              def self.engine_repeatcount(_key); 0; end
              def self.engine_dir4; 0; end
              def self.engine_dir8; 0; end
              def self.engine_pointer_events; []; end
              # Africanvs' own Ruby Input module, polling Win32 key state.
              def self.update; self.win32_updates += 1; end
              def self.press?(_key); false; end
            end
            module Graphics
              def self.frame_rate; 40; end
              def self.engine_own_turbo(_on); end
            end
            load postload
            Input.update
            raise "mobile Input bridge was skipped before PokemonSystem" unless Input.native_updates == 1
            raise "Africanvs' own keys were left out" unless Input.win32_updates == 1
            raise "Africanvs Win32 polling was not replaced" unless Input.press?(2)
            puts "AFRICANVS_EARLY_INPUT_PASS"
            """#,
            temporaryRoot.path,
            postloadURL.path,
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let output = String(decoding:
            (try stdout.fileHandleForReading.readToEnd() ?? Data()) +
            (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("AFRICANVS_EARLY_INPUT_PASS"), output)
    }

    /// Reproduces Africanvs' pre-Main input order: its Ruby Input module polls
    /// Win32 GetAsyncKeyState before engine postloads have executed. A native
    /// snapshot must be taken once per Graphics frame so DOWN can trigger,
    /// remain pressed, and release without depending on pokemon_input.rb.
    private func validateAfricanvsPreMainWin32Input(at win32WrapURL: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            #"""
            module System
              def self.is_windows?; false; end
              def self.puts(_message); end
            end

            module Graphics
              @frame_count = 0
              def self.frame_count; @frame_count; end
              def self.next_frame; @frame_count += 1; end
              def self.update; next_frame; end
              def self.fullscreen; false; end
              def self.fullscreen=(_value); end
            end

            module Input
              DOWN = 2
              class << self
                attr_accessor :physical_down, :native_updates
              end
              self.physical_down = false
              self.native_updates = 0

              def self.engine_update
                self.native_updates += 1
                @native_down = physical_down
              end

              def self.asyncKeyState(key)
                key.to_i == 0x28 && @native_down ? 0x8000 : 0
              end

              def self.update; end
              def self.press?(*_args); false; end
              def self.trigger?(*_args); false; end
            end

            class Win32API
              def initialize(*_args); end
              def call(*_args); 0; end
            end

            load ARGV[0]
            api = Win32API.new("user32", "GetAsyncKeyState", "i", "i")

            # This is the state machine used by Africanvs' PSystem_Controls,
            # reduced to its DOWN virtual key while preserving update order.
            module Input
              @keystate = 0
              @triggerstate = false
              @releasestate = false

              def self.africanvs_update
                newstate = (@africanvs_api.call(0x28) & 0x8000) > 0
                @triggerstate = newstate && @keystate == 0
                @releasestate = !newstate && @keystate > 0
                @keystate = newstate ? @keystate + 1 : 0
              end

              def self.africanvs_trigger_down?; @triggerstate; end
              def self.africanvs_pressed_down?; @keystate > 0; end
              def self.africanvs_released_down?; @releasestate; end
            end
            Input.instance_variable_set(:@africanvs_api, api)

            Graphics.next_frame
            Input.africanvs_update
            raise "idle frame started pressed" if Input.africanvs_pressed_down?

            Input.physical_down = true
            Graphics.next_frame
            Input.africanvs_update
            raise "language DOWN did not trigger" unless Input.africanvs_trigger_down?
            raise "language DOWN was not pressed" unless Input.africanvs_pressed_down?
            updates_after_down = Input.native_updates

            # Africanvs may poll multiple virtual keys in one update. That must
            # not advance native repeat state hundreds of times in one frame.
            api.call(0x25)
            api.call(0x26)
            raise "native input updated more than once per frame" unless
              Input.native_updates == updates_after_down

            Graphics.next_frame
            Input.africanvs_update
            raise "held language DOWN was lost" unless Input.africanvs_pressed_down?

            Input.physical_down = false
            Graphics.next_frame
            Input.africanvs_update
            raise "language DOWN release was lost" unless Input.africanvs_released_down?
            raise "language DOWN remained stuck" if Input.africanvs_pressed_down?

            puts "AFRICANVS_PRE_MAIN_WIN32_INPUT_PASS"
            """#,
            win32WrapURL.path,
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let output = String(decoding:
            (try stdout.fileHandleForReading.readToEnd() ?? Data()) +
            (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("AFRICANVS_PRE_MAIN_WIN32_INPUT_PASS"), output)
    }

    private func validatePokemonOpaloNestedSceneIntroConfirmBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_opalo"
            ENV["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"] = "customControlsConstants,legacyTitleSceneHooks"

            module Graphics
              @frame_count = 1
              def self.frame_count; @frame_count; end
              def self.update; @frame_count += 1; end
            end

            module Input
              DOWN = 2
              LEFT = 4
              RIGHT = 6
              UP = 8
              A = 11
              B = 12
              C = 13
              SHIFT = 21
              CTRL = 22
              ALT = 23
              F5 = 25
              F6 = 26
              F7 = 27
              F8 = 28
              F9 = 29

              class << self
                def count(_button); 0; end
                def trigger?(_button); false; end
                def repeat?(_button); false; end
                def press?(_button); false; end
                def common_keystate(_code); 0; end
              end
            end

            class Scene_Intro
              def update; end
              def wait(*_args); true; end
            end

            $scene = Scene_Intro.new
            load ARGV[0]

            def Input.arm_nested_confirm
              codex_custom_legacy_ensure_storage
              instance_variable_set(:@stateUpdated, Array.new(256, false))
              instance_variable_set(:@triggerstate, Array.new(256, false))
              instance_variable_set(:@releasestate, Array.new(256, false))
              instance_variable_set(:@keystate, Array.new(256, 0))
              instance_variable_set(:@codex_custom_legacy_raw_pressed_cache, {})
              instance_variable_set(:@codex_custom_legacy_raw_trigger_cache, {})
              instance_variable_set(:@codex_custom_legacy_raw_code_pressed, { 0x0D => true })
              instance_variable_set(:@codex_custom_legacy_raw_code_triggered, { 0x0D => true })
              instance_variable_set(:@codex_custom_legacy_raw_code_released, {})
              instance_variable_set(:@codex_custom_legacy_raw_repeat_counts, { 0x0D => 1 })
            end

            raise "Scene_Intro name alone still activates title context" if Input.codex_custom_legacy_title_context?
            Input.arm_nested_confirm
            Input.instance_variable_set(:@codex_custom_legacy_title_accept_lock_until_release, true)
            raise "nested Normal/Nuzlocke confirm was blocked" unless Input.trigger?(Input::C)

            Input.codex_custom_legacy_begin_title_polling!
            raise "real title polling scope was not detected" unless Input.codex_custom_legacy_title_context?
            Input.instance_variable_set(:@codex_custom_legacy_title_accept_lock_until_release, true)
            raise "title accept lock was bypassed" if Input.trigger?(Input::C)
            Input.codex_custom_legacy_end_title_polling!

            raise "title polling leaked into nested screen" if Input.codex_custom_legacy_title_context?
            raise "title accept lock leaked into PokemonLoad" if Input.instance_variable_get(:@codex_custom_legacy_title_accept_lock_until_release)
            Input.arm_nested_confirm
            raise "nested confirm failed after leaving title polling" unless Input.trigger?(Input::C)
            puts "pokemon_opalo_nested_scene_intro_confirm_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_opalo_nested_scene_intro_confirm_ok"), output)
    }

    private func validatePokemonOpaloNativeTilemapBehavior(at url: URL) throws {
        try validateProfileScopedNativeTilemapBehavior(
            at: url,
            profile: "pokemon_opalo",
            otherProfile: "pokemon_titan",
            patchID: "pokemon_opalo_native_tilemap_scroll_v1",
            markerConstant: "POKEMON_OPALO_NATIVE_TILEMAP_SCROLL_V1"
        )
    }

    private func validateSynchronizedStaticAutotileSyncBehavior(
        at url: URL,
        profile: String
    ) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby18)
        process.arguments = [
            "-e",
            """
            module Graphics
              @frame_count = 0
              class << self
                attr_accessor :frame_count
              end
            end

            class SynchronizedTilemapAutotilesInternal
              def sync; :original; end
            end

            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_anil"
            load ARGV[0]
            untouched = SynchronizedTilemapAutotilesInternal.new
            raise "non-target profile was modified" unless untouched.sync == :original
            raise "non-target profile installed marker" if defined?(POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2)

            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "\(profile)"
            load ARGV[0]
            target = SynchronizedTilemapAutotilesInternal.allocate
            class StrictNativeAutotiles
              attr_reader :values, :writes
              def initialize
                @values = Array.new(7)
                @writes = []
              end
              def [](index)
                @values[index]
              end
              def []=(index, value)
                raise TypeError, "native autotile setter rejects nil" if value.nil?
                @writes << index
                @values[index] = value
              end
            end

            oldat = StrictNativeAutotiles.new
            frames = Array.new(7) { [] }
            current = Array.new(7, -1)
            static_frame = Object.new
            animated_frame_zero = Object.new
            animated_frame_one = Object.new
            frames[0] = [static_frame]
            frames[1] = [animated_frame_zero, animated_frame_one]
            frames[2] = [nil]
            frames[3] = nil
            target.instance_variable_set(:@oldat, oldat)
            target.instance_variable_set(:@atframes, frames)
            target.instance_variable_set(:@atframe, current)

            Graphics.frame_count = 0
            target.sync
            raise "static frame zero was not forwarded" unless oldat.values[0].equal?(static_frame)
            raise "animated frame zero was not forwarded" unless oldat.values[1].equal?(animated_frame_zero)
            raise "static frame index not retained" unless current[0] == 0
            raise "animated frame index not retained" unless current[1] == 0
            raise "empty or nil autotile slot reached native setter" unless oldat.writes == [0, 1]

            Graphics.frame_count = 15
            target.sync
            raise "static frame changed unexpectedly" unless oldat.values[0].equal?(static_frame)
            raise "animated frame one was not forwarded" unless oldat.values[1].equal?(animated_frame_one)
            raise "animated frame index did not advance" unless current[1] == 1
            raise "static frame was redundantly written" unless oldat.writes == [0, 1, 1]

            load ARGV[0]
            raise "idempotent reload removed marker" unless defined?(POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2)

            Object.send(:remove_const, :POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2)
            Object.send(:remove_const, :SynchronizedTilemapAutotilesInternal)
            load ARGV[0]
            raise "unavailable path did not set marker" unless defined?(POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2)

            puts "pokemon_synchronized_static_autotile_sync_v2_behavior_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_synchronized_static_autotile_sync_v2_behavior_ok"), output)
        XCTAssertEqual(output.components(separatedBy: "pokemon_synchronized_static_autotile_sync_v2 installed").count - 1, 1, output)
        XCTAssertEqual(output.components(separatedBy: "pokemon_synchronized_static_autotile_sync_v2 unavailable").count - 1, 1, output)
    }

    private func validateProfileScopedNativeTilemapBehavior(
        at url: URL,
        profile: String,
        otherProfile: String,
        patchID: String,
        markerConstant: String
    ) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby18)
        process.arguments = [
            "-e",
            """
            class Tilemap; end
            class SynchronizedTilemap; end
            class CustomTilemap; end
            class TilemapLoader
              attr_reader :selected_class
              def setClass(value); @selected_class = value; end
              def updateClass; setClass(CustomTilemap); end
            end

            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "\(otherProfile)"
            load ARGV[0]
            non_target = TilemapLoader.new
            non_target.updateClass
            raise "non-target profile was modified" unless non_target.selected_class == CustomTilemap
            raise "non-target profile installed marker" if defined?(\(markerConstant))

            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "\(profile)"
            load ARGV[0]
            target = TilemapLoader.new
            target.updateClass
            raise "target did not select synchronized tilemap" unless target.selected_class == SynchronizedTilemap

            load ARGV[0]
            repeated = TilemapLoader.new
            repeated.updateClass
            raise "reloading changed synchronized selection" unless repeated.selected_class == SynchronizedTilemap

            Object.send(:remove_const, :\(markerConstant))
            Object.send(:remove_const, :TilemapLoader)
            Object.send(:remove_const, :SynchronizedTilemap)
            load ARGV[0]
            raise "unavailable path did not set marker" unless defined?(\(markerConstant))

            puts "\(patchID)_profile_scope_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("\(patchID)_profile_scope_ok"), output)
        XCTAssertEqual(output.components(separatedBy: "\(patchID) installed").count - 1, 1, output)
        XCTAssertEqual(output.components(separatedBy: "\(patchID) unavailable").count - 1, 1, output)
    }

    /// The map stays the game's own: the script only asks for the registered
    /// item and changes the run option, once, on top of its update.
    private func validateSceneMapExtraActions(at url: URL) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-Ku", "-e",
            """
            def _INTL(text); text; end
            def pbMapInterpreterRunning?; $busy; end
            module CodexPokemonEssentialsTelemetry; def self.measure(_name); yield; end; end
            module Input
              class << self
                attr_accessor :pressed
                def primary_action_trigger?(name); pressed == name; end
                def configured_action_trigger?(name); pressed == name; end
              end
            end
            class Scene_Map
              attr_reader :updates, :asked
              def update
                @updates = @updates.to_i + 1
                @asked = $PokemonTemp.keyItemCalling
                $PokemonGlobal.runtoggle = !$PokemonGlobal.runtoggle if $game_switches_too
              end
            end
            $PokemonTemp = Struct.new(:keyItemCalling).new(false)
            $PokemonGlobal = Struct.new(:runtoggle).new(false)
            $PokemonSystem = Struct.new(:runstyle).new(1)
            $game_player = Object.new
            def $game_player.moving?; false; end
            2.times { load ARGV[0] }
            map = Scene_Map.new
            map.update
            raise "plain frame" if map.asked || $PokemonGlobal.runtoggle
            Input.pressed = "Obj. registrado"
            map.update
            raise "item not asked for" unless map.asked
            $PokemonTemp.keyItemCalling = false
            $busy = true
            map.update
            raise "item during an event" if map.asked
            $busy = false
            Input.pressed = "Correr/Acci\\u00f3n"
            map.update
            raise "run option not changed" unless $PokemonGlobal.runtoggle
            $game_switches_too = true
            map.update
            raise "run option changed twice" if $PokemonGlobal.runtoggle
            raise "updates" unless map.updates == 5
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, text)
    }

    private func validateGameplayHarnessMenuGuardBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["RPGMR_GAMEPLAY_HARNESS"] = "1"

            class LegacyTemp
              attr_accessor :menuLastChoice
            end
            $PokemonTemp = LegacyTemp.new

            module MKXP
              def self.puts(_line)
              end
            end

            module System
              @lines = []
              class << self
                attr_reader :lines
                def puts(line)
                  @lines << line
                end
              end
            end

            load ARGV[0]
            class PokemonMenu_Scene
              attr_accessor :forced_selection, :observed_selection
              def pbShowCommands(_commands)
                @observed_selection = $PokemonTemp.menuLastChoice
                @forced_selection.nil? ? @observed_selection : @forced_selection
              end
            end
            commands = ["Party", "Bag", "Player", "Guardar", "Options", "Salir del Juego"]
            scene = PokemonMenu_Scene.new
            selected = scene.pbShowCommands(commands)
            raise "save was not preselected" unless selected == 3 && scene.observed_selection == 3

            scene.forced_selection = 5
            selected = scene.pbShowCommands(commands)
            raise "exit command was accepted" unless selected == -1
            raise "System.puts did not receive preselect telemetry" unless System.lines.any? { |line| line.include?("action=preselect_save") }
            raise "System.puts did not receive blocked-exit telemetry" unless System.lines.any? { |line| line.include?("action=blocked_exit") }

            class DPSelector
              attr_accessor :y
            end
            class DPGlobal
              attr_accessor :last_menu_index
            end
            $PokemonGlobal = DPGlobal.new

            class DP_PauseMenu
              attr_reader :observed
              def initialize(options, result)
                @options = options
                @result = result
                @option = 0
                @sprites = { "sel" => DPSelector.new }
              end

              # Deliberately defined after the guard was loaded so the fixture
              # exercises the placeholder/method_added installation path.
              def main
                @observed = [@option, $PokemonGlobal.last_menu_index, @sprites["sel"].y]
                @result
              end
            end

            dp_index_3 = DP_PauseMenu.new([
              ["Pokedex", :pokedex], ["Equipo", :party], ["Bolsa", :bag],
              ["Guardar", :save], ["Opciones", :options]
            ], :index_3_return)
            raise "DP index 3 return changed" unless dp_index_3.main == :index_3_return
            raise "DP index 3 was not preselected" unless dp_index_3.observed == [3, 3, 154]

            dp_index_5 = DP_PauseMenu.new([
              ["Pokedex", :pokedex], ["Equipo", :party], ["Bolsa", :bag],
              ["Mapa", :map], ["Opciones", :options], ["Save", :save], ["Salir", :exit]
            ], :index_5_return)
            raise "DP index 5 return changed" unless dp_index_5.main == :index_5_return
            raise "DP index 5 was not preselected" unless dp_index_5.observed == [5, 5, 250]
            raise "DP index 3 telemetry missing" unless System.lines.any? { |line| line.include?("action=preselect_save index=3 command=Guardar") }
            raise "DP index 5 telemetry missing" unless System.lines.any? { |line| line.include?("action=preselect_save index=5 command=Save") }
            Kernel.puts(System.lines.join("\n"))
            puts "gameplay_harness_menu_guard_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("gameplay_harness_menu_guard_ok"), output)
        XCTAssertTrue(output.contains("action=blocked_exit"), output)
    }

    private func validateGameplayHarnessAudioProbeBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["RPGMR_GAMEPLAY_HARNESS"] = "1"

            module MKXP
              @lines = []
              class << self
                attr_reader :lines
                def puts(line); @lines << line; end
              end
            end
            module System
              @lines = []
              @puts_lines = []
              class << self
                attr_reader :lines, :puts_lines
                def telemetry(line); @lines << line; true; end
                def puts(line); @puts_lines << line; end
              end
            end
            module Audio
              class << self
                attr_reader :calls
                def bgm_play(*args); (@calls ||= []) << [:bgm, args]; :bgm_ok; end
                def bgs_play(*args); (@calls ||= []) << [:bgs, args]; :bgs_ok; end
                def me_play(*args); (@calls ||= []) << [:me, args]; :me_ok; end
                def se_play(*args); (@calls ||= []) << [:se, args]; :se_ok; end
              end
            end

            load ARGV[0]
            raise "wrapped BGM return changed" unless Audio.bgm_play("Audio/BGM/title.ogg") == :bgm_ok
            Audio.bgm_play("Audio/BGM/title.ogg")
            raise "wrapped SE return changed" unless Audio.se_play("Audio/SE/confirm.wav") == :se_ok
            raise "muted ME return changed" unless Audio.me_play("Audio/ME/victory.ogg", 0) == :me_ok
            raise "BGM original not called twice" unless Audio.calls.count { |kind, _| kind == :bgm } == 2
            raise "SE original not called" unless Audio.calls.count { |kind, _| kind == :se } == 1
            raise "BGM telemetry missing" unless System.lines.count { |line| line.include?("kind=bgm action=play accepted=true") } == 1
            raise "SE telemetry missing" unless System.lines.count { |line| line.include?("kind=se action=play accepted=true") } == 1
            raise "muted audio produced false evidence" if System.lines.any? { |line| line.include?("kind=me") }
            raise "MKXP.puts won precedence" unless MKXP.lines.empty?
            puts "gameplay_harness_audio_probe_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: (try stdout.fileHandleForReading.readToEnd() ?? Data()) + (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("gameplay_harness_audio_probe_ok"), output)
    }

    private func validateCertificationSceneProbeUsesSystemOutput(
        at url: URL,
        environmentKey: String = "RPGMR_CERTIFICATION_STRICT"
    ) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV[ARGV[1]] = "1"
            module MKXP
              @lines = []
              class << self
                attr_reader :lines
                def puts(line); @lines << line; end
              end
            end
            module System
              @lines = []
              @puts_lines = []
              class << self
                attr_reader :lines, :puts_lines
                def telemetry(line); @lines << line; true; end
                def puts(line); @puts_lines << line; end
              end
            end
            module Graphics
              class << self
                def update; :updated; end
              end
            end

            load ARGV[0]
            Graphics.update
            raise "scene telemetry missing" unless System.lines.any? { |line| line.include?("[[RPGMR_GAMEPLAY_SCENE]]") }
            raise "scene telemetry used blocking puts" unless System.puts_lines.empty?
            raise "MKXP.puts won precedence" unless MKXP.lines.empty?
            puts "certification_scene_probe_system_output_ok"
            """,
            url.path(percentEncoded: false),
            environmentKey
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: (try stdout.fileHandleForReading.readToEnd() ?? Data()) + (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("certification_scene_probe_system_output_ok"), output)
    }

    private func validateCertifiedLegacyWalkRunBehavior(at url: URL, profile title: String) throws {
        let profile: String
        switch title {
        case "Pokemon Iberia": profile = "pokemon_iberia"
        case "Pokemon Titan": profile = "pokemon_titan"
        case "Pokemon Opalo": profile = "pokemon_opalo"
        default: return XCTFail("Unexpected certified legacy profile: \(title)")
        }

        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = ARGV[1]
            module Input
              A = 11
              C = 12
              @a = false
              @c = false
              class << self
                attr_accessor :a, :c
                def press?(key)
                  (key == A && @a) || (key == C && @c)
                end
              end
            end
            module PBTerrain
              TallGrass = 1
              Ice = 2
              def self.onlyWalk?(terrain); false; end
            end
            PokemonGlobal = Struct.new(:runningShoes, :diving, :surfing, :bicycle, :runtoggle)
            PokemonSystem = Struct.new(:runstyle)
            GameTemp = Struct.new(:in_menu)
            $PokemonGlobal = PokemonGlobal.new(true, false, false, false, false)
            $PokemonSystem = PokemonSystem.new(0)
            $game_temp = GameTemp.new(false)
            class Game_Player
              def initialize; @move_route_forcing = false; end
              def pbGetTerrainTag; 0; end
              def pbMapInterpreterRunning?; false; end
            end
            load ARGV[0]
            player = Game_Player.new
            Input.a = true
            raise "Shift/A did not enable running" unless player.pbCanRun?
            Input.a = false
            Input.c = true
            raise "original C/Z run action regressed" unless player.pbCanRun?
            Input.c = false
            raise "running stayed active without input" if player.pbCanRun?
            if ARGV[1] == "pokemon_opalo"
              Input.a = true
              $game_temp.in_menu = true
              raise "Opalo menu run guard regressed" if player.pbCanRun?
            end
            puts "certified_legacy_walk_run_ok"
            """,
            url.path(percentEncoded: false),
            profile
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: (try stdout.fileHandleForReading.readToEnd() ?? Data()) + (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("certified_legacy_walk_run_ok"), output)
    }

    private func validateDashStateTelemetryBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_opalo"
            ENV["MKXPZ_RGSS_TELEMETRY"] = "1"
            ENV["MKXPZ_ENABLE_COMPAT_PROFILING"] = "0"
            ENV["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"] = "0"
            ENV["MKXPZ_DISABLE_LEGACY_GC_SMOOTHING"] = "1"

            module System
              @lines = []
              class << self
                attr_reader :lines
                def telemetry(line)
                  @lines << line
                end
              end
            end

            module Input
              A = 11
              @active = false
              class << self
                attr_accessor :active
                def press?(key)
                  key == A && @active
                end
              end
            end

            class Scene_Map; end
            $scene = Scene_Map.new

            class Game_Player
              attr_reader :x, :y, :real_x, :real_y
              attr_accessor :move_speed, :running
              def initialize
                @x = 31
                @y = 31
                @real_x = 3968
                @real_y = 3968
                @move_speed = 3.8
                @running = false
              end
              def advance
                @real_x += 24
              end
              def moving?; true; end
              def running?; @running; end
            end
            $game_player = Game_Player.new

            module Graphics
              def self.update
                :updated
              end
            end

            load ARGV[0]
            # Shift plus ordinary walking must never be accepted as a dash.
            Input.active = true
            Graphics.update
            Input.active = false
            Graphics.update

            $game_player.running = true
            $game_player.move_speed = 4.8
            Input.active = true
            Graphics.update
            $game_player.advance
            Input.active = false
            Graphics.update
            6.times { Graphics.update }
            stale_release = System.lines.select { |line| line.include?("compat_dash_state_probe") && line.include?("input=0") }
            raise "dash release published stale run speed" unless stale_release.length == 1
            $game_player.move_speed = 3.8
            Graphics.update

            active = System.lines.select { |line| line.include?("compat_dash_state_probe") && line.include?("input=1") }
            inactive = System.lines.select { |line| line.include?("compat_dash_state_probe") && line.include?("input=0") }
            raise "two active dash edges missing" unless active.length == 2
            raise "walking with Shift was accepted as dash" unless active[0].include?("effective=0") && active[0].include?("reported_dash=0")
            raise "active dash was not effective" unless active[1].include?("effective=1") && active[1].include?("reported_dash=1")
            raise "active dash speed missing" unless active[1].include?("speed=4.8")
            raise "active dash coordinates missing" unless active[1].include?("player=31,31,3968,3968")
            raise "inactive dash state telemetry missing" unless inactive.length == 2
            raise "dash edge sequence missing" unless active[1].include?("edge_seq=3") && inactive[1].include?("edge_seq=4")
            raise "dash edge clock missing" unless active[1].include?("edge_unix=")
            raise "dash release did not observe movement" unless inactive[1].include?("player=31,31,3992,3968")
            raise "dash release did not observe settled walking speed" unless inactive[1].include?("speed=3.8")
            puts "dash_state_telemetry_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: (try stdout.fileHandleForReading.readToEnd() ?? Data()) + (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("dash_state_telemetry_ok"), output)
    }

    private func validatePokemonAnilPerformanceHotPathBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_anil"
            ENV["MKXPZ_RGSS_TELEMETRY"] = "0"
            ENV["MKXPZ_ENABLE_COMPAT_PROFILING"] = "0"
            ENV["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"] = "0"
            ENV["MKXPZ_ENABLE_LEGACY_GC_SMOOTHING"] = "0"
            ENV["MKXPZ_COMPAT_PROFILE_MODE"] = "normal"

            module Graphics
              @updates = 0
              class << self
                attr_reader :updates

                def update
                  @updates += 1
                  :updated
                end
              end
            end

            load ARGV[0]
            raise "normal Anil profile requires frame hook" if CodexGameplayPerformanceCompat.frame_hook_required?
            if Graphics.singleton_class.method_defined?(:codex_gameplay_perf_original_update)
              raise "normal Anil Graphics.update was wrapped"
            end
            raise "original Graphics.update return changed" unless Graphics.update == :updated
            raise "original Graphics.update not called exactly once" unless Graphics.updates == 1

            puts "pokemon_anil_performance_hot_path_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_anil_performance_hot_path_ok"), output)
    }

    private func validatePokemonAnilUpdaterBridgeBehavior(at url: URL) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby30)
        process.arguments = [
            "-e",
            """
            module MKXP
              @lines = []
              class << self
                attr_reader :lines
              end
              def self.puts(line); @lines << line; end
            end

            load ARGV[0]
            updater = './poke_updater/poke_updater.exe'
            raise 'bare system was not intercepted' unless system(updater) == true
            raise 'Kernel.system was not intercepted' unless Kernel.system(updater) == true
            requests = MKXP.lines.grep(/host_update_request game=pokemon_anil/)
            raise "wrong request count #{requests.inspect}" unless requests.length == 2
            raise 'Kernel#system lost private visibility' unless Kernel.private_method_defined?(:system)
            raise 'Kernel#system became public' if Kernel.method_defined?(:system)
            request_count = requests.length
            raise 'quoted updater path was not intercepted' unless system('"./poke_updater/poke_updater.exe"') == true
            request_count += 1
            raise 'quoted updater request missing' unless MKXP.lines.grep(/host_update_request game=pokemon_anil/).length == request_count
            raise 'normal command failed' unless system('true # /tmp/poke_updater/poke_updater.exe') == true
            raise 'updater matcher swallowed a non-executable command' unless MKXP.lines.grep(/host_update_request game=pokemon_anil/).length == request_count
            raise 'absolute shell command failed' unless system('/usr/bin/true # /tmp/poke_updater/poke_updater.exe') == true
            raise 'updater matcher swallowed an absolute shell command' unless MKXP.lines.grep(/host_update_request game=pokemon_anil/).length == request_count
            raise 'quoted command chain matched updater' if CodexPokemonAnilNetworkOffline.updater_command?('"/usr/bin/true"; "/tmp/poke_updater/poke_updater.exe"')
            raise 'quoted command substitution matched updater' if CodexPokemonAnilNetworkOffline.updater_command?('"/tmp/$(date)/poke_updater/poke_updater.exe"')
            raise 'absolute glob matched updater' if CodexPokemonAnilNetworkOffline.updater_command?('/tmp/*/poke_updater/poke_updater.exe')
            raise 'quoted absolute updater path with spaces was rejected' unless CodexPokemonAnilNetworkOffline.updater_command?('"/tmp/Application Support/poke_updater/poke_updater.exe"')

            stream = IO.popen(updater)
            raise "intercept did not return IO: #{stream.inspect}" unless stream.is_a?(IO)
            raise 'intercept stream was not empty' unless stream.read == ''
            stream.close
            block_stream = nil
            result = IO.popen(updater) do |io|
              block_stream = io
              raise 'block did not receive IO' unless io.is_a?(IO)
              raise 'block stream was not empty' unless io.read == ''
              :block_result
            end
            raise 'block return changed' unless result == :block_result
            raise 'block stream was not closed' unless block_stream.closed?
            raise 'normal system passthrough failed' unless Kernel.system('/usr/bin/true') == true
            normal = IO.popen("printf pass") { |io| io.read }
            raise "normal popen passthrough failed: #{normal.inspect}" unless normal == 'pass'
            puts 'pokemon_anil_updater_bridge_ok'
            """,
            url.path(percentEncoded: false),
        ]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let diagnostic = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, diagnostic)
        XCTAssertTrue(
            diagnostic.contains("pokemon_anil_updater_bridge_ok"),
            diagnostic
        )
    }

    private func validateIOSAnilRunningPaceBehavior(at url: URL) throws {
        let fileManager = FileManager.default
        let managedRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOS-Anil-Dash-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: managedRoot, withIntermediateDirectories: true)
        try Data("pokemon_anil".utf8).write(
            to: managedRoot.appendingPathComponent(".certified-profile")
        )
        defer { try? fileManager.removeItem(at: managedRoot) }

        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["RPGMR_TEST_MANAGED_DIR"] = ARGV[1]

            module MKXP
              @lines = []
              class << self
                attr_reader :lines
              end

              def self.managed_config_dir
                ENV["RPGMR_TEST_MANAGED_DIR"]
              end

              def self.puts(line)
                @lines << line
              end
            end

            module Graphics
              @frame_rate = 40
              class << self
                attr_accessor :frame_rate
              end
            end

            class PokemonGlobalShim
              attr_accessor :bicycle, :surfing, :diving,
                            :descending_waterfall, :ascending_waterfall,
                            :rockclimb, :lavasurfing, :lifting
            end

            class Game_Character
              attr_reader :move_speed

              def initialize
                @move_speed = 3.5
                @move_time = 2.0 / (2 ** @move_speed)
                @move_route_forcing = false
              end

              def move_speed=(value)
                @move_speed = value
                case value
                when 6 then @move_time = 0.05
                when 5 then @move_time = 0.1
                else @move_time = 2.0 / (2 ** value)
                end
              end
            end

            class Game_Player < Game_Character
              def set_movement_type(type)
                self.move_speed = (type == :running) ? 5.5 : 3.5
                :base_result
              end
            end

            $PokemonSystem = nil
            $PokemonGlobal = PokemonGlobalShim.new
            $game_player = Game_Player.new
            load ARGV[0]

            raise "iOS RGSS clock was not set to 60 FPS" unless Graphics.frame_rate == 60

            # Reproduce Advanced Items - Field Moves loading after postload.
            class Game_Player
              def set_movement_type(type)
                self.move_speed = (type == :running) ? 5.5 : 3.5
                :late_plugin_result
              end
            end

            # The engine may evaluate its postloads again; the hook must not stack.
            load ARGV[0]
            load ARGV[0]
            hook = Fgp2InputLayer::Anil::RunPace
            count = Game_Player.ancestors.count { |ancestor| ancestor.equal?(hook) }
            raise "iOS prepend was not idempotent: #{Game_Player.ancestors.inspect}" unless count == 1

            result = $game_player.set_movement_type(:running)
            raise "late plugin result was lost: #{result.inspect}" unless result == :late_plugin_result
            speed = $game_player.instance_variable_get(:@move_speed)
            move_time = $game_player.instance_variable_get(:@move_time)
            raise "late plugin escaped iOS clamp: #{speed.inspect}" unless speed == 4.0
            raise "iOS dash move_time is not exact: #{move_time.inspect}" unless move_time == 0.125

            $game_player.set_movement_type(:walking)
            walking_speed = $game_player.instance_variable_get(:@move_speed)
            walking_time = $game_player.instance_variable_get(:@move_time)
            expected_walking_time = 2.0 / (2 ** 3.5)
            raise "iOS walking speed changed: #{walking_speed.inspect}" unless walking_speed == 3.5
            raise "iOS walking time changed: #{walking_time.inspect}" unless (walking_time - expected_walking_time).abs < 0.000001

            $PokemonGlobal.bicycle = true
            $game_player.set_movement_type(:running)
            vehicle_speed = $game_player.instance_variable_get(:@move_speed)
            raise "iOS vehicle speed was clamped: #{vehicle_speed.inspect}" unless vehicle_speed == 5.5
            $PokemonGlobal.bicycle = false

            $game_player.instance_variable_set(:@move_route_forcing, true)
            $game_player.set_movement_type(:running)
            forced_speed = $game_player.instance_variable_get(:@move_speed)
            raise "iOS forced route was clamped: #{forced_speed.inspect}" unless forced_speed == 5.5
            $game_player.instance_variable_set(:@move_route_forcing, false)

            other_player = Game_Player.new
            other_player.set_movement_type(:running)
            other_speed = other_player.instance_variable_get(:@move_speed)
            raise "iOS non-player object was clamped: #{other_speed.inspect}" unless other_speed == 5.5

            $game_player.set_movement_type(:running)
            install_logs = MKXP.lines.grep(/anil running pace hooked/)
            clamp_logs = MKXP.lines.grep(/anil running pace applied/)
            raise "iOS installation telemetry repeated: #{MKXP.lines.inspect}" unless install_logs.length == 1
            raise "iOS first-clamp telemetry repeated: #{MKXP.lines.inspect}" unless clamp_logs.length == 1

            puts "ios_pokemon_anil_dash_prepend_ok speed=#{speed} move_time=#{move_time}"
            """,
            url.path(percentEncoded: false),
            managedRoot.path(percentEncoded: false),
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("ios_pokemon_anil_dash_prepend_ok"), output)
    }

    private func validatePokemonAnilDashPacingBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_anil"
            ENV["MKXPZ_RGSS_TELEMETRY"] = "0"

            module Graphics
              @frame_rate = 40
              class << self
                attr_accessor :frame_rate
              end
            end

            module Input
              ACTION = 1
              def self.press?(_key)
                true
              end
            end

            module System
              @telemetry_lines = []
              class << self
                attr_reader :telemetry_lines
              end

              def self.telemetry(line)
                @telemetry_lines << line
              end
            end

            class PokemonGlobalShim
              attr_accessor :bicycle, :surfing, :diving, :descending_waterfall, :ascending_waterfall
            end

            $PokemonGlobal = PokemonGlobalShim.new

            class Game_Character
              attr_reader :move_speed

              def initialize
                @move_speed = 3.5
                @move_time = 2.0 / (2 ** @move_speed)
              end

              def move_speed=(value)
                @move_speed = value
                case value
                when 6 then @move_time = 0.05
                when 5 then @move_time = 0.1
                else @move_time = 2.0 / (2 ** value)
                end
              end
            end

            class Game_Player < Game_Character
              def can_run?
                true
              end

              def set_movement_type(type)
                self.move_speed = (type == :running) ? 5.5 : 3.5
                :base_result
              end

              def update
                self.move_speed = 5.5
              end
            end

            $game_player = Game_Player.new
            load ARGV[0]

            raise "RGSS clock was not set to 60 FPS" unless Graphics.frame_rate == 60

            # Añil's final plugin is loaded after the engine postload and
            # replaces this method. A prepended module must remain ahead of the
            # class method and clamp the result of the replacement.
            class Game_Player
              def set_movement_type(type)
                self.move_speed = (type == :running) ? 5.5 : 3.5
                :late_plugin_result
              end
            end

            CodexPokemonAnilDashPacing.install!
            CodexPokemonAnilDashPacing.install!
            patch = CodexPokemonAnilDashPacing::GamePlayerMovementTypePatch
            patch_count = Game_Player.ancestors.count { |ancestor| ancestor.equal?(patch) }
            raise "dash prepend was not idempotent: #{Game_Player.ancestors.inspect}" unless patch_count == 1

            result = $game_player.set_movement_type(:running)
            raise "late plugin result was not preserved: #{result.inspect}" unless result == :late_plugin_result
            prepended_speed = $game_player.instance_variable_get(:@move_speed)
            prepended_move_time = $game_player.instance_variable_get(:@move_time)
            raise "late plugin escaped dash clamp: #{prepended_speed.inspect}" unless prepended_speed == 4.0
            raise "late plugin move_time not exact: #{prepended_move_time.inspect}" unless prepended_move_time == 0.125

            $game_player.set_movement_type(:walking)
            walking_speed = $game_player.instance_variable_get(:@move_speed)
            walking_move_time = $game_player.instance_variable_get(:@move_time)
            raise "walking speed was changed: #{walking_speed.inspect}" unless walking_speed == 3.5
            expected_walking_time = 2.0 / (2 ** 3.5)
            raise "walking move_time was changed: #{walking_move_time.inspect}" unless (walking_move_time - expected_walking_time).abs < 0.000001

            $PokemonGlobal.bicycle = true
            $game_player.set_movement_type(:running)
            vehicle_speed = $game_player.instance_variable_get(:@move_speed)
            raise "vehicle movement was clamped: #{vehicle_speed.inspect}" unless vehicle_speed == 5.5
            $PokemonGlobal.bicycle = false

            $game_player.instance_variable_set(:@move_route_forcing, true)
            $game_player.set_movement_type(:running)
            forced_speed = $game_player.instance_variable_get(:@move_speed)
            raise "forced route was clamped: #{forced_speed.inspect}" unless forced_speed == 5.5
            $game_player.instance_variable_set(:@move_route_forcing, false)

            other_player = Game_Player.new
            other_player.set_movement_type(:running)
            other_speed = other_player.instance_variable_get(:@move_speed)
            raise "non-player object was clamped: #{other_speed.inspect}" unless other_speed == 5.5

            $game_player.set_movement_type(:running)
            installation_logs = System.telemetry_lines.grep(/event=installed strategy=prepend/)
            clamp_logs = System.telemetry_lines.grep(/event=first_clamp/)
            raise "installation telemetry was not once: #{System.telemetry_lines.inspect}" unless installation_logs.length == 1
            raise "first-clamp telemetry was not once: #{System.telemetry_lines.inspect}" unless clamp_logs.length == 1

            # The pacing patch must not wrap update or any speed getter/setter.
            # An unrelated update is therefore allowed to leave the game's own
            # values untouched until the next running movement-type transition.
            $game_player.update
            update_speed = $game_player.instance_variable_get(:@move_speed)
            update_move_time = $game_player.instance_variable_get(:@move_time)
            expected_update_time = 2.0 / (2 ** 5.5)
            raise "update was still wrapped: #{update_speed.inspect}" unless update_speed == 5.5
            raise "update move_time was altered: #{update_move_time.inspect}" unless (update_move_time - expected_update_time).abs < 0.000001

            puts "pokemon_anil_dash_pacing_ok running=#{prepended_speed} move_time=#{format('%.3f', prepended_move_time)} update=#{update_speed}"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_anil_dash_pacing_ok"), output)
    }

    private func validateUnicodeBitmapFallbackBehavior(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            $accent = [0x00F3].pack('U')
            $combining = [0x0301].pack('U')
            $reject_accented = false
            $bitmap_cache_calls = []
            $rpg_cache_calls = []
            $bitmap_new_calls = []
            $rtp_calls = 0

            class BitmapCache
              class << self
                def load_bitmap(path, hue = 0, failsafe = false)
                  $bitmap_cache_calls << path
                  raise "accented path rejected" if $reject_accented && (path.include?($accent) || path.include?($combining))
                  "bitmapcache=#{path}"
                end
              end
            end

            module RPG
              module Cache
                class << self
                  def load_bitmap(folder_name, filename, hue = 0)
                    $rpg_cache_calls << [folder_name, filename]
                    raise "accented path rejected" if $reject_accented && (filename.include?($accent) || filename.include?($combining))
                    "rpgcache=#{File.join(folder_name, filename)}"
                  end
                end
              end
            end

            class Bitmap
              class << self
                def new(*args)
                  path = args.first
                  $bitmap_new_calls << args
                  raise "accented path rejected" if $reject_accented && path.is_a?(String) && (path.include?($accent) || path.include?($combining))
                  "bitmap=#{path}"
                end
              end
            end

            load ARGV[0]
            require "fileutils"
            require "tmpdir"
            def canonicalize(path)
              path
            end
            puts [
              CodexUnicodeBitmapFallback.normalize_key("ricach\\u00F3n"),
              CodexUnicodeBitmapFallback.normalize_key("ricacho\\u0301n"),
              CodexUnicodeBitmapFallback.normalize_key("ricachon")
            ].join(',')
            Dir.mktmpdir do |dir|
              graphics = File.join(dir, "Graphics", "Characters")
              FileUtils.mkdir_p(graphics)
              File.binwrite(File.join(graphics, "ricacho\\u0301n.png"), "png")
              File.binwrite(File.join(graphics, "ricachon.png"), "png")

              module RTP
                def self.eachPathFor(path)
                  $rtp_calls += 1
                  yield File.join(ENV.fetch("CODEX_TEST_GAME_ROOT"), path)
                end
              end

              ENV["CODEX_TEST_GAME_ROOT"] = dir

              resolved_relative = CodexUnicodeBitmapFallback.resolve("Graphics/Characters/ricach\\u00F3n").first
              puts "resolved_relative=#{resolved_relative.inspect}"
              puts "resolved_relative_key=#{resolved_relative.nil? ? "" : CodexUnicodeBitmapFallback.normalize_key(File.basename(resolved_relative))}"

              resolved_absolute = CodexUnicodeBitmapFallback.resolve(File.join(graphics, "ricach\\u00F3n")).first
              puts "resolved_absolute=#{resolved_absolute.inspect}"
              puts "resolved_absolute_key=#{resolved_absolute.nil? ? "" : CodexUnicodeBitmapFallback.normalize_key(File.basename(resolved_absolute))}"

              requested = "Graphics/Characters/ricach\\u00F3n"
              $rtp_calls = 0
              $bitmap_cache_calls.clear
              $rpg_cache_calls.clear
              $bitmap_new_calls.clear
              direct_bitmapcache = BitmapCache.load_bitmap(requested)
              direct_rpgcache = RPG::Cache.load_bitmap("Graphics/Characters", "ricach\\u00F3n")
              direct_bitmap = Bitmap.new(requested)
              raise "direct BitmapCache path changed" unless $bitmap_cache_calls == [requested]
              raise "direct RPG::Cache filename changed" unless $rpg_cache_calls == [["Graphics/Characters", "ricach\\u00F3n"]]
              raise "direct Bitmap path changed" unless $bitmap_new_calls == [[requested]]
              raise "direct loads scanned RTP" unless $rtp_calls == 0
              puts "direct_original_ok=#{[direct_bitmapcache, direct_rpgcache, direct_bitmap].all? { |value| value.include?("ricach\\u00F3n") }}"
              puts "direct_rtp_calls=#{$rtp_calls}"

              $reject_accented = true
              $rtp_calls = 0
              $bitmap_cache_calls.clear
              $rpg_cache_calls.clear
              $bitmap_new_calls.clear
              CodexUnicodeBitmapFallback.instance_variable_set(:@resolved_candidates_cache, {})
              bitmapcache = BitmapCache.load_bitmap(requested)
              puts "bitmapcache=#{bitmapcache}"

              rpgcache = RPG::Cache.load_bitmap("Graphics/Characters", "ricach\\u00F3n")
              puts "rpgcache=#{rpgcache}"

              bitmap = Bitmap.new(requested)
              puts "bitmap=#{bitmap}"
              raise "fallback BitmapCache skipped original" unless $bitmap_cache_calls.first == requested
              raise "fallback RPG::Cache skipped original" unless $rpg_cache_calls.first == ["Graphics/Characters", "ricach\\u00F3n"]
              raise "fallback Bitmap skipped original" unless $bitmap_new_calls.first == [requested]
              raise "fallback did not scan RTP" unless $rtp_calls > 0
              puts "fallback_original_first=true"
              puts "fallback_rtp_calls=#{$rtp_calls}"
            end
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("ricachon,ricachon,ricachon"), output)
        XCTAssertTrue(output.contains("resolved_relative="), output)
        XCTAssertTrue(output.contains("resolved_relative_key=ricachon"), output)
        XCTAssertTrue(output.contains("resolved_absolute="), output)
        XCTAssertTrue(output.contains("resolved_absolute_key=ricachon"), output)
        XCTAssertTrue(output.contains("direct_original_ok=true"), output)
        XCTAssertTrue(output.contains("direct_rtp_calls=0"), output)
        XCTAssertTrue(output.contains("bitmapcache=bitmapcache=Graphics/Characters/ricachon"), output)
        XCTAssertTrue(output.contains("rpgcache=rpgcache=Graphics/Characters/ricachon"), output)
        XCTAssertTrue(output.contains("bitmap=bitmap=Graphics/Characters/ricachon"), output)
        XCTAssertTrue(output.contains("fallback_original_first=true"), output)
        XCTAssertTrue(output.contains("fallback_rtp_calls="), output)
    }

    private func validatePokemonZStandaloneShimBehavior(at url: URL) throws {
        let probeRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PokemonZWriteProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: probeRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probeRoot) }
        let saveRoot = probeRoot.appendingPathComponent("isolated-save", isDirectory: true)
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby30)
        process.arguments = [
            "-e",
            """
            module MKXP
              def self.zinflate(string)
                "inflated:" + string.to_s
              end

              def self.zdeflate(string)
                "deflated:" + string.to_s
              end
            end

            require "stringio"

            ENV.delete("MKXPZ_TEMP_ROOT")
            ENV.delete("TEMP")
            ENV.delete("TMP")
            ENV.delete("TMPDIR")
            ENV["MKXPZ_SAVE_ROOT"] = ARGV[2]
            load ARGV[0]
            raise "TEMP fallback missing" unless ENV["TEMP"] == "/tmp"
            raise "TMP fallback missing" unless ENV["TMP"] == "/tmp"
            raise "TMPDIR fallback missing" unless ENV["TMPDIR"] == "/tmp"
            raise "Thread.critical reader missing" unless Thread.respond_to?(:critical)
            raise "Thread.critical writer missing" unless Thread.respond_to?(:critical=)
            raise "Thread.critical default must be false" unless Thread.critical == false
            Thread.critical = true
            raise "Thread.critical assignment failed" unless Thread.critical == true
            raise "Zlib inflate wrapper missing" unless Zlib::Inflate.inflate("payload") == "inflated:payload"
            raise "Zlib deflate wrapper missing" unless Zlib::Deflate.deflate("payload") == "deflated:payload"
            raise "single byte times compat missing" unless "\\x01"[0].times.to_a == [0]
            raise "single byte integer equality missing" unless "G"[0] == 0x47
            raise "single byte integer addition missing" unless 0 + "\\x05"[0] == 5
            raise "single byte integer addition from file read missing" unless 0 + StringIO.new("\\x06").read(1)[0] == 6
            raise "single byte right shift missing" unless ("\\xF0"[0] >> 4) == 0x0F
            raise "single byte bitmask missing" unless ("\\x0F"[0] & 3) == 3
            raise "single byte bitwise or missing" unless ("\\x01"[0] | 2) == 3
            raise "single byte bitwise xor missing" unless ("\\x03"[0] ^ 1) == 2
            raise "String#[] range compat changed" unless "abc"[0, 1] == "a"
            text = "hello <b>world</b>"
            raise "String#[] regex match missing" unless text[/<b>(.*?)<\\/b>/]
            raise "String#[] regex pre_match changed" unless $~.pre_match == "hello "
            raise "String#[] regex capture changed" unless $~[1] == "world"

            seed_path = RTP.getSaveFileName("Game.rxdata")
            File.open(seed_path, "wb") { |file| file.write("seed-save") }
            raise "initial save folder escaped isolation" unless RTP.getSaveFolder == File.expand_path(ARGV[2])
            raise "initial seed path escaped isolation" unless RTP.getSaveFileName("Game.rxdata") == seed_path
            raise "seed save was not loadable" unless File.binread(RTP.getSaveFileName("Game.rxdata")) == "seed-save"

            module RTP
              @@folder = File.expand_path("~/Library/Application Support/Pokemon Z")
              def self.getSaveFolder
                @@folder
              end
              def self.getSaveFileName(name = "Game.rxdata")
                File.join(@@folder, name)
              end
            end
            raise "late RTP folder override escaped isolation" unless RTP.getSaveFolder == File.expand_path(ARGV[2])
            raise "late RTP filename override escaped isolation" unless RTP.getSaveFileName("Game.rxdata") == seed_path
            raise "late RTP override broke seed load" unless File.binread(RTP.getSaveFileName("Game.rxdata")) == "seed-save"
            migrated_path = RTP.getSaveFileName("Partida 1.rxdata")
            File.open(migrated_path, "wb") { |file| file.write("migrated-save") }
            raise "migrated save escaped isolation" unless File.dirname(migrated_path) == File.expand_path(ARGV[2])
            raise "migrated save reload failed" unless File.binread(migrated_path) == "migrated-save"

            ENV["MKXPZ_TEMP_ROOT"] = ARGV[1]
            probe_name = "writetest54CC7B51CEB04F734D490FCE.tmp"
            original_path = File.join(Dir.pwd, probe_name)
            redirected_path = File.join(ARGV[1], probe_name)
            File.open(original_path, "wb") { |file| file.write("probe") }
            raise "writability probe touched cwd" if File.exist?(original_path)
            raise "writability probe was not redirected" unless File.exist?(redirected_path)
            File.delete(original_path)
            raise "redirected writability probe was not deleted" if File.exist?(redirected_path)
            puts "pokemon_z_standalone_shim_ok"
            """,
            url.path(percentEncoded: false),
            probeRoot.path(percentEncoded: false),
            saveRoot.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_z_standalone_shim_ok"), output)
    }

    private func validatePokemonZLegacyProcReturnDispatch(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby30)
        process.arguments = [
            "-e",
            """
            class Event
              def initialize
                @callbacks = []
              end

              def add(callback)
                @callbacks << callback
              end
            end

            class HandlerHash
              def initialize(handler)
                @handler = handler
              end

              def [](symbol)
                @handler
              end

              def fromSymbol(symbol)
                symbol
              end
            end

            module EncounterModifier
              @@procs = []
              @@procsEnd = []

              def self.register(callback)
                @@procs << callback
              end

              def self.registerEncounterEnd(callback)
                @@procsEnd << callback
              end
            end

            def legacy_return_proc(value, accepts_argument = false)
              source = accepts_argument ? "proc { |_| return #{value} }" : "proc { return #{value} }"
              eval(source)
            end

            def legacy_break_proc
              eval("proc { break 7 }")
            end

            load ARGV[0]

            event = Event.new
            event.add(legacy_return_proc(11, true))
            event_continued = false
            event.add(proc { |_sender, _arguments| event_continued = true })
            event.trigger(:sender, :payload)
            raise "Event#trigger stopped after legacy return" unless event_continued

            trigger2_continued = false
            event2 = Event.new
            event2.add(legacy_return_proc(12, true))
            event2.add(proc { |_sender| trigger2_continued = true })
            event2.trigger2(:sender)
            raise "Event#trigger2 stopped after legacy return" unless trigger2_continued

            handler_result = HandlerHash.new(legacy_return_proc(42, true)).trigger(:CUT, :actor)
            raise "HandlerHash lost LocalJumpError#exit_value" unless handler_result == 42

            EncounterModifier.register(legacy_return_proc(20, true))
            EncounterModifier.register(proc { |encounter| encounter + 1 })
            raise "EncounterModifier lost callback result" unless EncounterModifier.trigger(5) == 21

            encounter_end_continued = false
            EncounterModifier.registerEncounterEnd(legacy_return_proc(30))
            EncounterModifier.registerEncounterEnd(proc { encounter_end_continued = true })
            EncounterModifier.triggerEncounterEnd
            raise "EncounterModifier end chain stopped" unless encounter_end_continued

            begin
              PokemonZLegacyProcReturnDispatch.call(legacy_break_proc)
            rescue LocalJumpError => error
              raise "wrong LocalJumpError was re-raised" unless error.reason == :break
            else
              raise "non-return LocalJumpError was swallowed"
            end

            puts "pokemon_z_legacy_proc_return_dispatch_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("pokemon_z_legacy_proc_return_dispatch_ok"), output)
    }

    private func validatePokemonRealideaLegacyProcReturnDispatch(at url: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: .ruby30)
        process.arguments = [
            "-e",
            """
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = "pokemon_realidea"

            class Event
              def initialize
                @callbacks = []
              end

              def add(callback)
                @callbacks << callback
              end
            end

            class HandlerHash
              def initialize(handler)
                @handler = handler
              end

              def [](symbol)
                @handler
              end

              def fromSymbol(symbol)
                symbol
              end
            end

            module EncounterModifier
              @@procs = []
              @@procsEnd = []

              def self.register(callback)
                @@procs << callback
              end

              def self.registerEncounterEnd(callback)
                @@procsEnd << callback
              end
            end

            def legacy_return_proc(value, accepts_argument = false)
              source = accepts_argument ? "proc { |_| return #{value} }" : "proc { return #{value} }"
              eval(source)
            end

            def legacy_break_proc
              eval("proc { break 7 }")
            end

            load ARGV[0]

            event = Event.new
            event.add(legacy_return_proc(11, true))
            event_continued = false
            event.add(proc { |_sender, _arguments| event_continued = true })
            event.trigger(:sender, :payload)
            raise "Event#trigger stopped after legacy return" unless event_continued

            trigger2_continued = false
            event2 = Event.new
            event2.add(legacy_return_proc(12, true))
            event2.add(proc { |_sender| trigger2_continued = true })
            event2.trigger2(:sender)
            raise "Event#trigger2 stopped after legacy return" unless trigger2_continued

            handler_result = HandlerHash.new(legacy_return_proc(42, true)).trigger(:CUT, :actor)
            raise "HandlerHash lost LocalJumpError#exit_value" unless handler_result == 42

            EncounterModifier.register(legacy_return_proc(20, true))
            EncounterModifier.register(proc { |encounter| encounter + 1 })
            raise "EncounterModifier lost callback result" unless EncounterModifier.trigger(5) == 21

            encounter_end_continued = false
            EncounterModifier.registerEncounterEnd(legacy_return_proc(30))
            EncounterModifier.registerEncounterEnd(proc { encounter_end_continued = true })
            EncounterModifier.triggerEncounterEnd
            raise "EncounterModifier end chain stopped" unless encounter_end_continued

            begin
              RPGMRRealideaLegacyProcReturnDispatch.call(legacy_break_proc)
            rescue LocalJumpError => error
              raise "wrong LocalJumpError was re-raised" unless error.reason == :break
            else
              raise "non-return LocalJumpError was swallowed"
            end

            puts "realidea_legacy_proc_return_dispatch_ok"
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("realidea_legacy_proc_return_dispatch_ok"), output)
    }

    private func validateWin32WrapPrivateProfileStringBuffers(at url: URL, gameINI: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [
            "-e",
            """
            require "fiddle"

            module System
              def self.is_windows?
                false
              end

              def self.puts(value)
                Kernel.puts(value)
              end
            end

            module Graphics
              def self.update
              end
            end

            module Input
              def self.update
              end

              def self.press?(*args)
                false
              end

              def self.trigger?(*args)
                false
              end
            end

            class Win32API
              def initialize(*args)
              end

              def call(*args)
                0
              end
            end

            class TrapWin32Buffer
              attr_reader :payload

              def initialize(size)
                @payload = 0.chr * size
              end

              def setbyte(index, byte)
                self[index, 1] = byte
              end

              def []=(index, length, value)
                raise TypeError, "no implicit conversion of Integer into String" if value.is_a?(Integer)
                @payload[index, length] = value
              end

              def [](index, length = nil)
                length == nil ? @payload[index] : @payload[index, length]
              end
            end

            def validate_profile_title(api, buffer, path)
              length = api.call("Game", "Title", "Default", buffer, 64, path)
              raise "unexpected title length: " + length.to_s unless length == 9
            end

            load ARGV[0]
            game_ini = ARGV[1]
            api = Win32API.new("kernel32", "GetPrivateProfileString", "pppplp", "l")
            expected = "Pokemon Z" + 0.chr

            string_buffer = 0.chr * 64
            validate_profile_title(api, string_buffer, game_ini)
            raise "string buffer copy failed: " + string_buffer.inspect unless string_buffer.start_with?(expected)

            pointer_buffer = Fiddle::Pointer.malloc(64)
            pointer_buffer[0, 64] = 0.chr * 64
            validate_profile_title(api, pointer_buffer, game_ini)
            raise "pointer buffer copy failed: " + pointer_buffer[0, 10].inspect unless pointer_buffer[0, 10] == expected

            trap_buffer = TrapWin32Buffer.new(64)
            validate_profile_title(api, trap_buffer, game_ini)
            raise "trap buffer copy failed: " + trap_buffer.payload.inspect unless trap_buffer.payload.start_with?(expected)

            puts "win32_profile_buffers_ok"
            """,
            url.path(percentEncoded: false),
            gameINI.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("win32_profile_buffers_ok"), output)
    }

    private func validateRubyCoreCompatBehavior(
        at url: URL, runnerVariant: MKXPRunnerVariant, objectsHaveID: Bool = true
    ) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try bundledRubyValidator(for: runnerVariant)
        process.arguments = [
            "-e",
            """
            load ARGV[0]
            Dir.exists?(".")
            File.exists?(ARGV[0])
            puts [Dir.respond_to?(:exists?), File.respond_to?(:exists?), Object.new.respond_to?(:id)].join(',')
            # The save code of older scripts.
            before = Thread.critical
            Thread.critical = true
            during = Thread.critical
            Thread.critical = false
            puts "critical=" + [before, during, Thread.critical].join(',')
            """,
            url.path(percentEncoded: false)
        ]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: stdoutData + stderrData, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("true,true,\(objectsHaveID)"), output)
        XCTAssertTrue(output.contains("critical=false,true,false"), output)
        XCTAssertFalse(output.contains("Dir.exists?/File.exists? has been deprecated"), output)
    }

    /// Modern Essentials plugins ask `entry.respond_to?(:id)` to tell a data
    /// entry from its identifier; no object may answer in a game whose own
    /// Ruby has no Object#id.
    func testAGameMadeForRuby3FindsNoObjectID() async throws {
        for (library, answers) in [("x64-msvcrt-ruby310.dll", false), (nil, true)] as [(String?, Bool)] {
            let directory = try temporaryGame(named: "Object ID \(answers)")
            try makeXPProject(at: directory, title: "Object ID")
            if let library { try Data().write(to: directory.appendingPathComponent(library)) }
            var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
            runtimeProfile.rubyVersion = .ruby30
            let prepared = try await RGSSRuntimeSession().prepareLaunch(
                for: LaunchRequest(
                    gameID: UUID(), gameTitle: "Object ID", engine: .rgssXP, runtimeKind: .rgss,
                    resolvedRootURL: directory, entrypointURL: nil, runtimeProfile: runtimeProfile,
                    runtimeSelectionMode: .manual, detectedBundledRubyVersion: nil,
                    recommendedRubyVersion: .ruby30, runtimeRecommendationReason: nil,
                    compatibilityProfile: .default(pokemonEssentialsLikely: true), rtpURL: nil,
                    saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory())
                        .appendingPathComponent("save-\(UUID().uuidString)"))
                )
            )
            let scripts = prepared.launcherBasePreloadScriptURLs.filter {
                ["ruby_classic_wrap.rb", "ruby30corecompat.rb"].contains($0.lastPathComponent)
            }
            XCTAssertEqual(scripts.map(\.lastPathComponent), ["ruby_classic_wrap.rb", "ruby30corecompat.rb"])
            let process = Process()
            let output = Pipe()
            process.executableURL = try bundledRubyValidator(for: .ruby30)
            process.arguments = ["-e", """
            ARGV.each { |script| load script }
            values = [:CUT, 'CUT', 7, nil, true, Object.new]
            puts values.flat_map { |value| [value.respond_to?(:id), value.respond_to?(:type)] }.uniq.join(',')
            """] + scripts.map { $0.path(percentEncoded: false) }
            process.standardOutput = output
            process.standardError = output
            try process.run()
            process.waitUntilExit()
            let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, 0, text)
            XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "\(answers)", library ?? "sin Ruby 3")
        }
    }

    func testLegacyCustomPacingProfilePromotesToRuntimeDefaultForEssentialsParity() async throws {
        let directory = try temporaryGame(named: "Pokemon Legacy Custom Pacing")
        try makeXPProject(at: directory, title: "Pokemon Legacy Custom Pacing")
        try writeScriptPackMarkers(
            [
                "PSystem_Controls",
                "updateKeyState",
                "Controles",
                "Walk_Run",
                "Scene_Map",
                "TurboNuevo"
            ],
            to: directory
        )

        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 40
        runtimeProfile.customSyncToRefreshrate = false
        runtimeProfile.customVSync = false
        runtimeProfile.customFrameSkip = false

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: makeXPLaunchRequest(
                at: directory,
                title: "Pokemon Legacy Custom Pacing",
                runtimeProfile: runtimeProfile
            )
        )

        let data = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertEqual(config["syncToRefreshrate"] as? Bool, false)
        XCTAssertNotNil(
            prepared.preflightDiagnostics.first(where: {
                $0.message.contains("perfil custom legado 40 FPS")
            })
        )
    }

    private func makeXPLaunchRequest(
        at directory: URL,
        title: String,
        runtimeProfile: RuntimeProfile,
        compatibilityProfile: CompatibilityProfile = .default(pokemonEssentialsLikely: true),
        gameID: UUID = UUID()
    ) -> LaunchRequest {
        LaunchRequest(
            gameID: gameID,
            gameTitle: title,
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: directory,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil,
            compatibilityProfile: compatibilityProfile,
            rtpURL: nil,
            saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("save-\(UUID().uuidString)"))
        )
    }

    private func bundledRubyValidator(for runnerVariant: MKXPRunnerVariant) throws -> URL {
        let runtime = runnerVariant.artifactFolderName
        return try XCTUnwrap(
            bundledRubyValidator(named: runtime),
            "Falta el validador \(runtime). Ejecuta Scripts/run_hermetic_tests.sh o Scripts/build_ruby_validators.sh."
        )
    }

    private func bundledRubyValidator(named runtime: String) -> URL? {
        for relativeRoot in ["BuildArtifacts/RubyValidators", ".build/ruby-validators"] {
            let url = repositoryRootURL()
                .appendingPathComponent(relativeRoot, isDirectory: true)
                .appendingPathComponent(runtime, isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: url.path(percentEncoded: false)) {
                return url
            }
        }
        return nil
    }

    private func runnerArtifactBundleURL(for runnerVariant: MKXPRunnerVariant) throws -> URL {
        let url = repositoryRootURL()
            .appendingPathComponent("BuildArtifacts", isDirectory: true)
            .appendingPathComponent("MKXP", isDirectory: true)
            .appendingPathComponent(runnerVariant.artifactFolderName, isDirectory: true)
            .appendingPathComponent("mkxp-z.app", isDirectory: true)
        return try XCTUnwrap(
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil,
            "No se ha encontrado el artefacto mkxp-z para \(runnerVariant.rawValue)."
        )
    }

    private func runnerArtifactMetadata(for runnerVariant: MKXPRunnerVariant) throws -> MKXPArtifactMetadata {
        let url = repositoryRootURL()
            .appendingPathComponent("BuildArtifacts", isDirectory: true)
            .appendingPathComponent("MKXP", isDirectory: true)
            .appendingPathComponent(runnerVariant.artifactFolderName, isDirectory: true)
            .appendingPathComponent("metadata.json", isDirectory: false)
        let data = Data(try readSourceText(at: url).utf8)
        return try JSONDecoder().decode(MKXPArtifactMetadata.self, from: data)
    }

    private func otoolDependencies(for executableURL: URL) throws -> String {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/otool")
        process.arguments = ["-L", executableURL.path(percentEncoded: false)]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()

        let output = String(
            decoding: stdoutData + stderrData,
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        return output
    }

    private func stringsOutput(for executableURL: URL) throws -> String {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/strings")
        process.arguments = [executableURL.path(percentEncoded: false)]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let stdoutData = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderr.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()

        let output = String(
            decoding: stdoutData + stderrData,
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
        return output
    }

    private func assertRubySyntaxOK(fileURL: URL, validatorURL: URL) throws {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = validatorURL
        process.arguments = ["-wc", fileURL.path(percentEncoded: false)]
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: (try stdout.fileHandleForReading.readToEnd() ?? Data()) + (try stderr.fileHandleForReading.readToEnd() ?? Data()),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, output)
    }

    /// Like assertRubySyntaxOK, but "-wc" must print exactly "Syntax OK": no warning.
    private func assertRubySyntaxStrictlyOK(
        fileURL: URL,
        validatorURL: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let (status, output) = try runRubyProcess(validatorURL, arguments: ["-wc", fileURL.path(percentEncoded: false)])
        let label = "\(validatorURL.lastPathComponent) -wc \(fileURL.lastPathComponent)"
        XCTAssertEqual(status, 0, "\(label): \(output)", file: file, line: line)
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines), "Syntax OK", label, file: file, line: line)
    }

    /// Runs the behaviour cases of Scripts/dev/test-mac-stubs.rb
    /// on the scripts that prepareLaunch materialized, with /usr/bin/ruby and every packaged
    /// Ruby validator present. An empty list runs every case.
    private func assertMacStubBehaviour(
        _ caseIDs: [String],
        in prepared: PreparedRGSSLaunch,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let scriptURL = repositoryRootURL()
            .appendingPathComponent("Scripts", isDirectory: true)
            .appendingPathComponent("dev", isDirectory: true)
            .appendingPathComponent("test-mac-stubs.rb", isDirectory: false)
        var arguments = [scriptURL.path(percentEncoded: false)]
        var directories: [String] = []
        for url in prepared.compatibilityScriptURLs + prepared.launcherBasePreloadScriptURLs + prepared.launcherBasePostloadScriptURLs {
            let directory = url.deletingLastPathComponent().path(percentEncoded: false)
            if !directories.contains(directory) {
                directories.append(directory)
                arguments += ["--dir", directory]
            }
        }
        if !caseIDs.isEmpty {
            arguments += ["--only", caseIDs.joined(separator: ",")]
        }

        var interpreters = [URL(fileURLWithPath: "/usr/bin/ruby")]
        for runtime in ["ruby18", "ruby19", "ruby30"] {
            if let validator = bundledRubyValidator(named: runtime) {
                interpreters.append(validator)
            }
        }
        // TG3A reads a game from ~/FGplay-TestGames; keep XCTest away from it.
        let noGames = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-test-games-\(UUID().uuidString)", isDirectory: true)
        for interpreter in interpreters {
            let (status, output) = try runRubyProcess(
                interpreter,
                arguments: arguments,
                environment: ["FGPLAY_TESTGAMES": noGames.path(percentEncoded: false)]
            )
            let cases = caseIDs.isEmpty ? "all cases" : caseIDs.joined(separator: ",")
            XCTAssertEqual(status, 0, "\(interpreter.lastPathComponent) \(cases):\n\(output)", file: file, line: line)
            XCTAssertTrue(output.contains("\nPASS ("), "\(interpreter.lastPathComponent) \(cases):\n\(output)", file: file, line: line)
        }
    }

    private func runRubyProcess(
        _ executableURL: URL,
        arguments: [String],
        environment: [String: String] = [:]
    ) throws -> (Int32, String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, override in override }
        }
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func repositoryRootURL(filePath: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(filePath)")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func readSourceText(at sourceURL: URL) throws -> String {
        let readResult = LockedSourceReadResult()
        let semaphore = DispatchSemaphore(value: 0)

        DispatchQueue.global(qos: .utility).async {
            do {
                let data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
                readResult.store(.success(String(decoding: data, as: UTF8.self)))
            } catch {
                readResult.store(.failure(error))
            }
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + 2) == .timedOut {
            throw XCTSkip("Source access timed out in the sandboxed XCTest host: \(sourceURL.path(percentEncoded: false))")
        }

        return try readResult.load().get()
    }
}

private final class LockedSourceReadResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<String, Error>?

    func store(_ result: Result<String, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func load() throws -> Result<String, Error> {
        lock.lock()
        defer { lock.unlock() }
        if let result {
            return result
        }
        throw NSError(domain: "RPGMakerRunnerTests", code: 2)
    }
}

private final class PipeDataDrain: @unchecked Sendable {
    private let fileHandle: FileHandle
    private let finished = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var data: Data?

    init(_ fileHandle: FileHandle) {
        self.fileHandle = fileHandle
    }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let drained = fileHandle.readDataToEndOfFile()
            lock.lock()
            data = drained
            lock.unlock()
            finished.signal()
        }
    }

    func wait(timeout: DispatchTime) -> Data? {
        guard finished.wait(timeout: timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

private struct MKXPArtifactMetadata: Decodable {
    let variant: String
    let requestedRuntime: String
    let actualExecutable: String
    let embeddedRubyDylib: String
}
