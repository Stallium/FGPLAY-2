import CryptoKit
import XCTest
@testable import CompatibilityKit
@testable import FGplay
@testable import PlayerCore
@testable import RGSSRuntimeKit

/// What the Mac App Store build needs: the App Sandbox, helpers signed again
/// by Apple and the least permissions that work.
@MainActor
final class MacAppStoreBuildTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fgplay-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSandboxIsToldByTheContainerMacOSAnnounces() {
        XCTAssertFalse(AppSandbox.isActive(in: [:]))
        XCTAssertFalse(AppSandbox.isActive(in: ["APP_SANDBOX_CONTAINER_ID": ""]))
        XCTAssertTrue(AppSandbox.isActive(in: ["APP_SANDBOX_CONTAINER_ID": "com.alvarito.fgplay2.ios"]))
    }

    // MARK: - Helpers that Apple signs again

    func testCodeFingerprintSurvivesANewSignatureAndNothingElse() throws {
        let program = directory.appendingPathComponent("programa")
        // A system program for one architecture, signed here twice.
        try run("/usr/bin/lipo", ["/bin/echo", "-thin", "arm64e", "-output", program.path])
        try run("/usr/bin/codesign", ["--force", "--sign", "-", program.path])
        let first = try Data(contentsOf: program)
        let fingerprint = try XCTUnwrap(RuntimeCodeIdentity.executableCodeSHA256(of: first))

        // Another signature, with another name and another size.
        try run("/usr/bin/codesign", [
            "--force", "--sign", "-", "--options", "runtime",
            "--identifier", "com.alvarito.fgplay2." + String(repeating: "a", count: 9_000), program.path
        ])
        let second = try Data(contentsOf: program)
        XCTAssertNotEqual(first.count, second.count)
        XCTAssertEqual(RuntimeCodeIdentity.executableCodeSHA256(of: second), fingerprint)

        // The packaging script writes the value the app compares.
        XCTAssertEqual(try scriptFingerprint(of: program), fingerprint)

        var changed = second
        changed[second.count / 4] ^= 1
        XCTAssertNotEqual(RuntimeCodeIdentity.executableCodeSHA256(of: changed), fingerprint)
        XCTAssertNil(RuntimeCodeIdentity.executableCodeSHA256(of: second + Data([0])), "Bytes after the signature")
        XCTAssertNil(RuntimeCodeIdentity.executableCodeSHA256(of: Data("no es un programa".utf8)))
    }

    func testHelperSignedAgainKeepsItsCapabilitiesOnlyWithItsCodeFingerprint() throws {
        let capability = "runtime_time_scale_v1"
        let helper = directory.appendingPathComponent("mkxp-z-arm64")
        let metadata = directory.appendingPathComponent("metadata.json")
        let source = directory.appendingPathComponent("helper.c")
        try Data("""
        const char *capability = "RPGMR_HELPER_CAPABILITY \(capability)";
        int main(void) { return capability[0] == 0; }
        """.utf8).write(to: source)
        try run("/usr/bin/xcrun", ["clang", "-arch", "arm64", "-o", helper.path, source.path])
        let packaged = try Data(contentsOf: helper)
        func write(codeFingerprint: String?) throws {
            var object: [String: Any] = [
                "actualExecutable": "mkxp-z-arm64",
                "executableSHA256": SHA256.hash(data: packaged).map { String(format: "%02x", $0) }.joined(),
                "capabilities": [capability]
            ]
            object["executableCodeSHA256"] = codeFingerprint
            try JSONSerialization.data(withJSONObject: object).write(to: metadata)
        }
        func capabilities() throws -> [String] {
            try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadata, executableURL: helper, requiredCapabilities: [capability]
            )
        }
        let fingerprint = try XCTUnwrap(RuntimeCodeIdentity.executableCodeSHA256(of: packaged))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", "otra.firma", helper.path])

        try write(codeFingerprint: nil)
        XCTAssertThrowsError(try capabilities(), "The direct download still wants the helper byte by byte")
        try write(codeFingerprint: fingerprint)
        XCTAssertEqual(try capabilities(), [capability])
        try write(codeFingerprint: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try capabilities())
    }

    // MARK: - Processes, without ps

    func testFindsTheChildrenOfAGameWithoutStartingAnotherProgram() async throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 30 & /bin/sleep 30 & wait"]
        try shell.run()
        defer {
            ProcessInspector.descendants(of: shell.processIdentifier).forEach { kill($0, SIGKILL) }
            shell.terminate()
        }
        var children: [pid_t] = []
        for _ in 0..<100 where children.count < 2 {
            children = ProcessInspector.descendants(of: shell.processIdentifier)
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(children.count, 2)
        XCTAssertFalse(children.contains(shell.processIdentifier))
        XCTAssertTrue(ProcessInspector.descendants(of: getpid()).contains(shell.processIdentifier))
        XCTAssertTrue(Set(children).isSubset(of: ProcessInspector.descendants(of: getpid())), "Children of children")
    }

    func testMeasuresTheProcessorThisAppUses() async throws {
        let isBusy = LockedFlag()
        let worker = Thread { while isBusy.value {} }
        worker.start()
        defer { isBusy.value = false }
        var percent = 0.0
        for _ in 0..<50 where percent < 20 {
            try await Task.sleep(for: .milliseconds(100))
            percent = ProcessInspector.currentProcessCPUPercent()
        }
        XCTAssertGreaterThanOrEqual(percent, 20)
    }

    // MARK: - The game's window

    func testFindsTheGameWindowWhenMacOSHidesItsTitle() {
        func window(_ process: Int, _ size: CGSize, layer: Int = 0, title: String? = nil) -> [String: Any] {
            var info: [String: Any] = [
                kCGWindowOwnerPID as String: process, kCGWindowLayer as String: layer,
                kCGWindowBounds as String: CGRect(origin: CGPoint(x: 10, y: 20), size: size).dictionaryRepresentation
            ]
            info[kCGWindowName as String] = title
            return info
        }
        let game = CGSize(width: 640, height: 512), helper = CGSize(width: 1000, height: 900)
        // Without permission to record the screen there are no titles at all.
        let hidden = [window(7, CGSize(width: 40, height: 40)), window(7, game), window(8, helper), window(7, helper, layer: 25)]
        XCTAssertEqual(MacGameWindowPlacement.gameWindow(of: 7, in: hidden)?.size, game)
        // With titles, the window that has one is the game.
        let titled = [window(7, helper), window(7, game, title: "Lumbra")]
        XCTAssertEqual(MacGameWindowPlacement.gameWindow(of: 7, in: titled)?.size, game)
        XCTAssertNil(MacGameWindowPlacement.gameWindow(of: 9, in: hidden + titled))
    }

    // MARK: - Files saved where the person chooses

    /// The save panel gives the sandboxed app the chosen file and nothing next to it.
    func testExportingABackupWritesNothingNextToTheChosenFile() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("exportar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let saves = root.appendingPathComponent("Partidas", isDirectory: true)
        let chosenFolder = root.appendingPathComponent("Documentos", isDirectory: true)
        for folder in [saves, chosenFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("partida".utf8).write(to: saves.appendingPathComponent("Save01.rvdata2"))
        let package = chosenFolder.appendingPathComponent("Lumbra.rpgmrsave", isDirectory: true)
        let store = try SaveBackupStore(
            appPaths: AppPaths(applicationSupportRoot: root.appendingPathComponent("FGplay2", isDirectory: true)),
            fileManager: OneFileGrantFileManager(folder: chosenFolder, granted: package)
        )
        let gameID = UUID()
        let backup = try await store.createBackup(
            gameID: gameID, gameFingerprint: "lumbra", gameTitle: "Lumbra", engine: .rgssVXAce, saveRoot: saves, kind: .manual
        )
        try await store.exportBackup(gameID: gameID, backupID: backup.id, to: package)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: chosenFolder.path), ["Lumbra.rpgmrsave"])
        let imported = try await store.importPackage(at: package, into: gameID)
        XCTAssertEqual(imported.manifest, backup.manifest)
    }

    // MARK: - Folders linked by the person

    func testLinkedFoldersStayOpenWhileTheAppRunsInTheSandbox() async throws {
        let game = directory.appendingPathComponent("Juego", isDirectory: true)
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        let bookmarks = directory.appendingPathComponent("bookmarks.json")
        let gameID = UUID()

        let sandboxed = try SecurityScopedBookmarkStore(fileURL: bookmarks, keepsFoldersOpen: true)
        try await sandboxed.save(url: game, for: gameID)
        let resolved = try await sandboxed.resolveURL(for: gameID)
        XCTAssertEqual(resolved?.resolvingSymlinksInPath().path, game.resolvingSymlinksInPath().path)
        _ = try await sandboxed.resolveURL(for: gameID)
        var open = await sandboxed.openFolders
        XCTAssertEqual(open.keys.map { $0 }, [gameID])
        try await sandboxed.remove(for: gameID)
        open = await sandboxed.openFolders
        XCTAssertTrue(open.isEmpty)

        let direct = try SecurityScopedBookmarkStore(fileURL: bookmarks, keepsFoldersOpen: false)
        try await direct.save(url: game, for: gameID)
        _ = try await direct.resolveURL(for: gameID)
        open = await direct.openFolders
        XCTAssertTrue(open.isEmpty, "Outside the sandbox nothing has to be asked")
    }

    // MARK: - The two builds

    func testOneSwitchChoosesTheBuildAndTheStoreAsksForTheLeast() throws {
        let root = repositoryRoot
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("        FGPLAY_MAC_CHANNEL: direct\n"), "The download is the default")
        XCTAssertTrue(project.contains("FGPLAY_MAC_BUNDLE_ID_direct: com.alvarito.fgplay2.AppleLauncher\n"))
        XCTAssertTrue(project.contains("FGPLAY_MAC_BUNDLE_ID_store: com.alvarito.fgplay2.ios\n"), "One App Store record")
        XCTAssertTrue(project.contains("CODE_SIGN_ENTITLEMENTS: \"$(FGPLAY_MAC_ENTITLEMENTS_$(FGPLAY_MAC_CHANNEL))\""))

        let direct = try entitlements("RPGMakerRunner")
        let store = try entitlements("AppStore")
        XCTAssertFalse(direct.keys.contains { $0.hasPrefix("com.apple.security.") }, "The download has no sandbox")
        XCTAssertEqual(Set(store.keys).subtracting(direct.keys), [
            "com.apple.security.app-sandbox",
            "com.apple.security.assets.pictures.read-write",
            "com.apple.security.device.usb",
            "com.apple.security.files.bookmarks.app-scope",
            "com.apple.security.files.user-selected.read-write",
            "com.apple.security.network.client"
        ])
        for key in direct.keys { XCTAssertEqual(store[key] as? NSObject, direct[key] as? NSObject, key) }
        XCTAssertEqual(
            try entitlements("AppStoreHelper") as? [String: Bool],
            ["com.apple.security.app-sandbox": true, "com.apple.security.inherit": true],
            "With any other permission macOS closes the helper"
        )
    }

    // MARK: - Support

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func entitlements(_ name: String) throws -> [String: Any] {
        let url = repositoryRoot.appendingPathComponent("MacResources/\(name).entitlements")
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        )
    }

    private func scriptFingerprint(of program: URL) throws -> String {
        let script = repositoryRoot.appendingPathComponent("Scripts/synchronize_embedded_mkxp_metadata.rb")
        return try run("/usr/bin/ruby", [script.path, "--code-sha256", program.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func run(_ program: String, _ arguments: [String]) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(program): \(text)")
        return text
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = true
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Refuses to write in a folder, except the one file the person chose there.
private final class OneFileGrantFileManager: FileManager, @unchecked Sendable {
    private let folder: String
    private let granted: String

    init(folder: URL, granted: URL) {
        self.folder = folder.standardizedFileURL.path
        self.granted = granted.standardizedFileURL.path
        super.init()
    }

    private func check(_ url: URL) throws {
        let path = url.standardizedFileURL.path
        if path.hasPrefix(folder + "/"), path != granted, !path.hasPrefix(granted + "/") {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    override func copyItem(at source: URL, to destination: URL) throws {
        try check(destination)
        try super.copyItem(at: source, to: destination)
    }

    override func moveItem(at source: URL, to destination: URL) throws {
        try check(destination)
        try super.moveItem(at: source, to: destination)
    }

    override func createDirectory(
        at url: URL, withIntermediateDirectories: Bool, attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        try check(url)
        try super.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: attributes)
    }
}
