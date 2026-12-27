import Foundation
import IOSRuntimeKit
import PlayerCore
import XCTest

/// A game's own online features: the player's decision per game, the network
/// policy each launch gets from it, and the bridge contract that lets the
/// engine ask before the first connection.
final class GameInternetPermissionTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "GameInternetPermissionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDecisionIsKeptPerGameAndCanBeForgotten() {
        let store = GameInternetPermissionStore(defaults: defaults)
        let grandOrder = UUID()
        let other = UUID()

        XCTAssertNil(store.permission(for: grandOrder))
        store.setPermission(.allowed, for: grandOrder)
        store.setPermission(.denied, for: other)
        XCTAssertEqual(store.permission(for: grandOrder), .allowed)
        XCTAssertEqual(store.permission(for: other), .denied)
        XCTAssertEqual(
            defaults.string(forKey: GameInternetPermissionStore.keyPrefix + grandOrder.uuidString.lowercased()),
            "allowed"
        )

        store.setPermission(nil, for: grandOrder)
        XCTAssertNil(store.permission(for: grandOrder))
        XCTAssertEqual(GameInternetPermissionStore(defaults: defaults).permission(for: other), .denied)
    }

    func testUnknownStoredValueMeansTheGameAsksAgain() {
        let store = GameInternetPermissionStore(defaults: defaults)
        let game = UUID()
        defaults.set("maybe", forKey: GameInternetPermissionStore.keyPrefix + game.uuidString.lowercased())
        XCTAssertNil(store.permission(for: game))
    }

    func testOnlyARefusalKeepsTheGameOffline() {
        XCTAssertEqual(IOSSessionConfiguration.networkPolicy(for: nil), .gameOnline)
        XCTAssertEqual(IOSSessionConfiguration.networkPolicy(for: .allowed), .gameOnline)
        XCTAssertEqual(IOSSessionConfiguration.networkPolicy(for: .denied), .certifiedOffline)
    }

    func testSessionsStayOfflineUnlessTheLauncherSaysOtherwise() {
        let root = URL(fileURLWithPath: "/tmp/fgplay-network-policy", isDirectory: true)
        let configuration = IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonAnil
        )
        XCTAssertEqual(configuration.networkPolicy, .certifiedOffline)
    }

    func testNetworkConsentIsPartOfTheRequiredBridgeContract() throws {
        XCTAssertEqual(NativeNetworkPolicy.gameOnline.rawValue, 2)
        for symbol in ["mkxp_setNetworkConsentCallback", "mkxp_answerNetworkConsent"] {
            XCTAssertTrue(NativeEngineBridge.requiredEngineSymbols.contains(symbol), symbol)
        }
        if case .linked(let contractVersion) = NativeEngineBridge.linkStatus {
            XCTAssertGreaterThanOrEqual(contractVersion, 23)
        }

        let adapter = try repositorySource("Sources/IOSRuntimeKit/NativeBridge/RPGMRNativeBridge.c")
        for required in [
            "RPGMR_REQUIRE(mkxp_setNetworkConsentCallback);",
            "RPGMR_REQUIRE(mkxp_answerNetworkConsent);",
            "uint32_t rpgmr_native_bridge_contract_version(void) { return 23; }",
        ] {
            XCTAssertTrue(adapter.contains(required), required)
        }
        let engine = try repositorySource("ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h")
        XCTAssertTrue(engine.contains("MKXP_NETWORK_GAME_ONLINE = 2,"))
        let session = try repositorySource("Sources/IOSRuntimeKit/IOSRuntimeSession.swift")
        XCTAssertTrue(session.contains("networkPolicy: configuration.networkPolicy,"))
    }

    func testThePlayerIsAskedAndTheAnswerIsRemembered() throws {
        let model = try repositorySource("Sources/IOSApp/IOSGameRuntimeModel.swift")
        XCTAssertTrue(model.contains("case .networkConsentRequested(let destination):"))
        XCTAssertTrue(model.contains(
            "internetPermissions.setPermission(allowed ? .allowed : .denied, for: game.id)"
        ))
        let player = try repositorySource("Sources/IOSApp/IOSGamePlayerView.swift")
        XCTAssertTrue(player.contains("\"¿Conectar a internet?\""))
        XCTAssertTrue(player.contains("Button(\"Permitir\")"))
        XCTAssertTrue(player.contains("Button(\"No permitir\")"))
        // A system alert that arrives while a sheet closes is dropped, and the
        // game would wait for ever: the question is part of the player itself.
        XCTAssertTrue(player.contains("identifier: \"ios-game-internet\""))
        XCTAssertFalse(player.contains(".alert(\n            \"¿Conectar a internet?\""))
    }

    private func repositorySource(_ relativePath: String) throws -> String {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sourceURL.path),
            "The required source file must exist: \(relativePath)"
        )
        return try String(contentsOf: sourceURL, encoding: .utf8)
    }
}
