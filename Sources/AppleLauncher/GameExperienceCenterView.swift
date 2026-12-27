import AppKit
import CompatibilityKit
import Foundation
import PlayerCore
import RGSSRuntimeKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class GameExperienceCenterModel: ObservableObject {
    @Published var presentation = GamePresentationPreferences.default
    @Published var hud = PerformanceHUDPreferences.default
    @Published var turbo = TurboPreferences.default
    @Published var presentationIsPerGame = false
    @Published var hudIsPerGame = false
    @Published var turboIsPerGame = false
    @Published var controllerProfile: ControllerProfile
    @Published var useDeviceOverride = false
    @Published private(set) var backups: [SaveBackupMetadata] = []
    @Published private(set) var saveRoot: URL?
    @Published private(set) var gameFingerprint: String?
    @Published private(set) var gameContentIdentity: GameContentIdentity?
    @Published private(set) var certifiedProfile: CertifiedXPGameProfile?
    /// What the game reads, as on iPhone: its buttons, keys and names.
    @Published private(set) var controlPlan: GameControlPlan?
    @Published private(set) var cloudSnapshots: [CloudKitSaveSyncRecord] = []
    @Published private(set) var cloudStatus: CloudSaveSyncStatus?
    @Published private(set) var isBusy = false
    @Published var message: String?
    @Published var errorMessage: String?
    @Published private(set) var storageInitializationErrorMessage: String?
    @Published private(set) var settingsLoadErrorMessage: String?
    @Published private(set) var settingsLoadedSuccessfully = false

    let game: GameRecord
    struct Storage {
        let settingsStore: GameExperienceSettingsStore
        let backupStore: SaveBackupStore
        let coordinator: GameLibraryCoordinator
    }
    private var storage: Storage?
    private let storageFactory: () throws -> Storage
    var isStorageAvailable: Bool { storage != nil }
    private var settingsStore: GameExperienceSettingsStore { get throws { try requireStorage().settingsStore } }
    private var backupStore: SaveBackupStore { get throws { try requireStorage().backupStore } }
    private var coordinator: GameLibraryCoordinator { get throws { try requireStorage().coordinator } }
    private let cloudRestoreWorker = SaveSyncRestoreWorker()
    private var defaults = GameExperienceDefaults.default
    private var overrides = GameExperienceOverrides()

    init(game: GameRecord, storageFactory: (() throws -> Storage)? = nil) {
        self.game = game
        controllerProfile = .default(for: game.engine)
        self.storageFactory = storageFactory ?? {
            let paths = try AppPaths()
            return try Storage(
                settingsStore: GameExperienceSettingsStore(appPaths: paths),
                backupStore: SaveBackupStore(appPaths: paths),
                coordinator: GameLibraryCoordinator(appPaths: paths)
            )
        }
        initializeStorage()
    }

    private func initializeStorage() {
        guard storage == nil else { return }
        do {
            storage = try storageFactory()
            if errorMessage == storageInitializationErrorMessage { errorMessage = nil }
            storageInitializationErrorMessage = nil
        } catch {
            storageInitializationErrorMessage = MacStorageInitializationError(error).localizedDescription
        }
    }

    private func requireStorage() throws -> Storage {
        guard let storage else {
            throw NSError(domain: "MacStorageUnavailable", code: 1, userInfo: [
                NSLocalizedDescriptionKey: storageInitializationErrorMessage ?? "El almacenamiento no está disponible. Vuelve a intentarlo."
            ])
        }
        return storage
    }

    func load() async {
        isBusy = true
        defer { isBusy = false }
        settingsLoadedSuccessfully = false
        settingsLoadErrorMessage = nil
        initializeStorage()
        guard isStorageAvailable else { return }
        do {
            defaults = try await settingsStore.loadDefaults(recoveryPolicy: .preserveAndThrow)
            overrides = try await settingsStore.loadOverrides(for: game.id, recoveryPolicy: .preserveAndThrow)
            let effective = overrides.resolving(over: defaults)
            presentation = effective.presentation
            hud = effective.performanceHUD
            turbo = effective.turbo
            presentationIsPerGame = Self.hasPresentationOverrides(overrides.presentation)
            hudIsPerGame = Self.hasHUDOverrides(overrides.performanceHUD)
            turboIsPerGame = overrides.turbo != nil
            let storedProfile = try await settingsStore.loadControllerProfile(for: game.id, recoveryPolicy: .preserveAndThrow)
            controllerProfile = storedProfile.baseBindings.isEmpty
                ? .default(for: game.engine, gameProfile: certifiedProfile)
                : storedProfile.applyingRecommendedPreset(for: certifiedProfile)
            settingsLoadedSuccessfully = true
            _ = try await settingsStore.preserveLegacyKeybindingsIfNeeded(
                gameID: game.id,
                searchRoots: [game.sourceURL, game.importedURL].compactMap { $0 }
            )
            let context = try await coordinator.resolveLaunchContext(for: game)
            let detected = try EngineDetector.detectGame(at: context.request.resolvedRootURL)
            certifiedProfile = CertifiedXPGameProfile.allCases.first {
                $0.matches(detected: detected, rootURL: context.request.resolvedRootURL)
            }
            controlPlan = await MacGameControls.plan(
                gameID: game.id,
                rootURL: context.request.resolvedRootURL,
                engine: game.engine
            )
            if game.engine == .gameMaker8 {
                controllerProfile = GM8MacControllerLayout.profile(stored: storedProfile, plan: controlPlan)
            } else {
                controllerProfile = storedProfile.baseBindings.isEmpty
                    ? MacGameControls.defaultProfile(
                        engine: game.engine,
                        plan: controlPlan,
                        certifiedProfile: certifiedProfile
                    )
                    : storedProfile.applyingRecommendedPreset(for: certifiedProfile).addingDefaultFastForward()
            }
            saveRoot = context.request.saveLocation.url
            gameFingerprint = try StableGameFingerprint.compute(
                record: context.record,
                rootURL: context.request.resolvedRootURL
            )
            // The same name as on iPhone and iPad, so a game's copies reach every device.
            gameContentIdentity = try await coordinator.saveOwner(for: context.record).cloudIdentity
            cloudStatus = gameContentIdentity.flatMap { CloudSaveSyncStatusStore.status(for: $0) }
            backups = try await backupStore.listBackups(for: game.id)
            do {
                try await refreshCloudSnapshotsReportingErrors(false)
            } catch {
                cloudSnapshots = []
            }
        } catch {
            if settingsLoadedSuccessfully {
                errorMessage = error.localizedDescription
            } else {
                settingsLoadErrorMessage = error.localizedDescription
            }
        }
    }

    func saveSettings() async {
        guard isStorageAvailable, settingsLoadedSuccessfully else {
            errorMessage = storageInitializationErrorMessage ?? settingsLoadErrorMessage
                ?? "Los ajustes aún no se han podido cargar. Reintenta antes de guardar."
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            if presentationIsPerGame {
                overrides.presentation = GamePresentationOverrides(
                    mode: presentation.mode,
                    aspect: presentation.aspect,
                    scale: presentation.scale,
                    isFullScreen: presentation.isFullScreen,
                    lastWindowFrame: presentation.lastWindowFrame
                )
            } else {
                defaults.presentation = presentation
                overrides.presentation = GamePresentationOverrides()
            }
            if hudIsPerGame {
                overrides.performanceHUD = PerformanceHUDOverrides(
                    isEnabled: hud.isEnabled,
                    mode: hud.mode,
                    position: hud.position,
                    opacity: hud.opacity,
                    interval: hud.interval,
                    constrainsViewport: hud.constrainsViewport
                )
            } else {
                defaults.performanceHUD = hud
                overrides.performanceHUD = PerformanceHUDOverrides()
            }
            if turboIsPerGame {
                overrides.turbo = turbo
            } else {
                defaults.turbo = turbo
                overrides.turbo = nil
            }
            try await settingsStore.saveDefaults(defaults)
            try await settingsStore.saveOverrides(overrides, for: game.id)
            controllerProfile = MacWASDMovement.applying(to: controllerProfile, plan: controlPlan)
            try await settingsStore.saveControllerProfile(controllerProfile, for: game.id)
            message = "Ajustes guardados y listos para aplicarse en vivo."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectController(_ device: ControllerConfigurationMonitor.Device?) {
        controllerProfile.selectedDeviceGUID = device?.profileGUID
        if let device, useDeviceOverride,
           !controllerProfile.deviceOverrides.contains(where: { $0.deviceGUID == device.profileGUID }) {
            controllerProfile.deviceOverrides.append(ControllerDeviceOverride(
                deviceGUID: device.profileGUID,
                modelName: device.name,
                family: device.family,
                bindings: controllerProfile.baseBindings,
                keyBindings: controllerProfile.baseKeyBindings,
                hostBindings: controllerProfile.baseHostBindings
            ))
        }
    }

    func assign(_ source: ControllerInputSource, to target: ControllerBindingTarget) {
        controllerProfile.assign(
            source,
            to: target,
            deviceGUID: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil,
            replacingConflicts: true
        )
    }

    func assign(_ source: ControllerInputSource, to action: GameInputAction) {
        controllerProfile.assign(
            source,
            to: action,
            deviceGUID: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil,
            replacingConflicts: true
        )
    }

    func conflictingActions(for source: ControllerInputSource) -> [GameInputAction] {
        bindingsForEditing().compactMap { binding in
            binding.sources.contains(where: { $0.physicalIdentity == source.physicalIdentity })
                ? binding.action
                : nil
        }
    }

    func conflictingTargets(for source: ControllerInputSource) -> [ControllerBindingTarget] {
        let guid = useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil
        return controllerProfile.targetConflicts(deviceGUID: guid)[source.physicalIdentity] ??
            controllerProfile.bindings(for: guid).compactMap { binding in
                binding.sources.contains(where: { $0.physicalIdentity == source.physicalIdentity })
                    ? .action(binding.action) : nil
            } + controllerProfile.keyBindings(for: guid).compactMap { binding in
                binding.sources.contains(where: { $0.physicalIdentity == source.physicalIdentity })
                    ? .key(binding.key) : nil
            } + controllerProfile.hostBindings(for: guid).compactMap { binding in
                binding.sources.contains(where: {
                    $0.physicalIdentity == source.physicalIdentity
                }) ? .host(binding.action) : nil
            }
    }

    func remove(_ source: ControllerInputSource, from target: ControllerBindingTarget) {
        controllerProfile.remove(
            source,
            from: target,
            deviceGUID: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil
        )
    }

    func remove(_ source: ControllerInputSource, from action: GameInputAction) {
        controllerProfile.remove(
            source,
            from: action,
            deviceGUID: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil
        )
    }

    func updateAxis(
        _ source: ControllerInputSource,
        for action: GameInputAction,
        deadZone: Double,
        threshold: Double,
        inverted: Bool
    ) {
        guard case let .axis(index, direction, _, _, _) = source else { return }
        let normalizedDeadZone = min(max(deadZone, 0), 0.9)
        let normalizedThreshold = min(max(threshold, normalizedDeadZone, 0.05), 1)
        assign(
            .axis(
                index: index,
                direction: direction,
                deadZone: normalizedDeadZone,
                threshold: normalizedThreshold,
                inverted: inverted
            ),
            to: action
        )
    }

    func resetControllerProfile() {
        controllerProfile = MacGameControls.defaultProfile(
            engine: game.engine,
            plan: controlPlan,
            certifiedProfile: certifiedProfile
        )
        useDeviceOverride = false
    }

    func setToggled(_ toggled: Bool, for target: ControllerBindingTarget) {
        controllerProfile.setToggled(toggled, for: target)
    }

    /// Whether W A S D also move: the game's own choice unless the player
    /// set one (`MacWASDMovement`).
    var movesWithWASD: Bool { MacWASDMovement.isOn(controllerProfile, plan: controlPlan) }

    func setMovesWithWASD(_ on: Bool) {
        controllerProfile.moveWithWASD = on == MacWASDMovement.isOnByDefault(plan: controlPlan) ? nil : on
        controllerProfile = MacWASDMovement.applying(to: controllerProfile, plan: controlPlan)
    }

    func resetSelectedDeviceOverride() {
        guard let guid = controllerProfile.selectedDeviceGUID else { return }
        controllerProfile.deviceOverrides.removeAll { $0.deviceGUID == guid }
        useDeviceOverride = false
    }

    func bindingsForEditing() -> [ControllerActionBinding] {
        controllerProfile.bindings(
            for: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil
        )
    }

    func sources(for target: ControllerBindingTarget) -> [ControllerInputSource] {
        controllerProfile.sources(
            for: target,
            deviceGUID: useDeviceOverride ? controllerProfile.selectedDeviceGUID : nil
        )
    }

    private var saveRecipe: GameRuntimeRecipe {
        game.engine == .gameMaker8 ? .gameMaker8 : GameRuntimeRecipe(genericXP: .ruby18)
    }

    func createManualBackup() async {
        guard let saveRoot, let gameFingerprint else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await backupStore.createBackup(
                gameID: game.id,
                gameFingerprint: gameFingerprint,
                gameTitle: game.title,
                engine: game.engine,
                saveRoot: saveRoot,
                kind: .manual,
                displayName: "Manual · \(Date().formatted(date: .abbreviated, time: .shortened))"
            )
            backups = try await backupStore.listBackups(for: game.id)
            message = "Copia manual verificada y publicada."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restore(_ backup: SaveBackupMetadata) async {
        guard let saveRoot, let gameFingerprint else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await backupStore.restoreBackup(
                gameID: game.id,
                backupID: backup.id,
                expectedGameFingerprint: gameFingerprint,
                gameTitle: game.title,
                engine: game.engine,
                saveRoot: saveRoot,
                isGameRunning: false
            )
            backups = try await backupStore.listBackups(for: game.id)
            message = "Partida restaurada; se ha creado una copia de recuperación."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ backup: SaveBackupMetadata) async {
        do {
            try await backupStore.deleteBackup(gameID: game.id, backupID: backup.id)
            backups = try await backupStore.listBackups(for: game.id)
            message = "Copia movida a la Papelera."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func rename(_ backup: SaveBackupMetadata, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "El nombre de la copia no puede estar vacío."
            return
        }
        do {
            try await backupStore.renameBackup(gameID: game.id, backupID: backup.id, to: trimmed)
            backups = try await backupStore.listBackups(for: game.id)
            message = "Copia renombrada."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func export(_ backup: SaveBackupMetadata) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(exportedAs: "com.alvarito.fgplay2.save-package", conformingTo: .package)]
        panel.nameFieldStringValue = "\(game.title)-\(backup.displayName).rpgmrsave"
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != SaveBackupPackageMetadata.fileExtension {
            url.appendPathExtension(SaveBackupPackageMetadata.fileExtension)
        }
        do {
            try await backupStore.exportBackup(gameID: game.id, backupID: backup.id, to: url)
            message = "Paquete exportado a Finder."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importPackage() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: SaveBackupPackageMetadata.fileExtension) ?? .package
        ]
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try await backupStore.importPackage(at: url, into: game.id)
            backups = try await backupStore.listBackups(for: game.id)
            message = "Paquete importado y verificado."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func uploadCloudSnapshot() async {
        guard !isBusy, let saveRoot, let gameContentIdentity else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let client = try CloudKitSaveSyncClient()
            let gameID = game.id, recipe = saveRecipe
            let outcome = try await CloudSaveOperationExecutor.run(
                policy: .mutationDefault
            ) {
                try await SaveUploader().upload(
                    gameID: gameID,
                    savesDirectory: saveRoot,
                    identity: gameContentIdentity,
                    recipe: recipe,
                    isRequested: true,
                    using: client
                )
            }
            guard case .uploaded(let fileCount) = outcome else { throw SaveSyncError.noSaveFiles }
            CloudSaveSyncStatusStore.recordSuccess(for: gameContentIdentity)
            cloudStatus = CloudSaveSyncStatusStore.status(for: gameContentIdentity)
            message = "Partida cifrada y sincronizada con iCloud (\(saveFileCount(fileCount)))."
            do {
                cloudSnapshots = try await CloudSaveOperationExecutor.run {
                    try await client.listSnapshots(matching: gameContentIdentity)
                }
            } catch {
                errorMessage = "La partida se subió correctamente, pero no se pudo refrescar la lista: \(CloudSaveSyncErrorPresenter.localizedDescription(for: error))"
            }
        } catch {
            CloudSaveSyncStatusStore.recordFailure(error, for: gameContentIdentity)
            cloudStatus = CloudSaveSyncStatusStore.status(for: gameContentIdentity)
            errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
        }
    }

    func refreshCloudSnapshots() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await refreshCloudSnapshotsReportingErrors(true)
        } catch {
            errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
        }
    }

    func restoreCloudSnapshot(_ record: CloudKitSaveSyncRecord) async {
        guard !isBusy,
              let saveRoot,
              let gameFingerprint,
              let gameContentIdentity,
              record.gameIdentity == gameContentIdentity else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let client = try CloudKitSaveSyncClient()
            let decoded = try await CloudSaveOperationExecutor.run {
                try await client.downloadSnapshot(
                    id: record.id,
                    expectedGameIdentity: gameContentIdentity
                )
            }
            let signature = try SaveFolderSignature.quick(of: saveRoot)
            _ = try await backupStore.createBackup(
                gameID: game.id,
                gameFingerprint: gameFingerprint,
                gameTitle: game.title,
                engine: game.engine,
                saveRoot: saveRoot,
                kind: .recovery,
                displayName: "Recuperación antes de iCloud · \(Date().formatted(date: .abbreviated, time: .shortened))"
            )
            let result = try await cloudRestoreWorker.restore(
                decoded,
                toSavesDirectory: saveRoot,
                sourceState: .runtimeStopped,
                backedUpAs: signature,
                keepingLocal: { [recipe = saveRecipe] in recipe.isLeftOutOfCloud($0) }
            )
            if let retained = result.recoveryDirectoryURL {
                message = "Partida de iCloud restaurada (\(saveFileCount(result.restoredFileCount))). La copia temporal no pudo limpiarse: \(retained.lastPathComponent)."
            } else {
                message = "Partida de iCloud restaurada y verificada (\(saveFileCount(result.restoredFileCount)))."
            }
            do {
                backups = try await backupStore.listBackups(for: game.id)
            } catch {
                message = [message, "La lista local se actualizará al volver a abrir Copias."]
                    .compactMap { $0 }
                    .joined(separator: " ")
            }
        } catch {
            errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
        }
    }

    func deleteCloudSnapshot(_ record: CloudKitSaveSyncRecord) async {
        guard !isBusy,
              let gameContentIdentity,
              record.gameIdentity == gameContentIdentity else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let client = try CloudKitSaveSyncClient()
            try await CloudSaveOperationExecutor.run(policy: .mutationDefault) {
                try await client.deleteSnapshot(
                    id: record.id,
                    expectedGameIdentity: gameContentIdentity
                )
            }
            SaveUploadLedger.standard.forgetUploads(of: gameContentIdentity)
            cloudSnapshots.removeAll { $0.id == record.id }
            message = "La copia cifrada se ha eliminado de iCloud."
            do {
                cloudSnapshots = try await CloudSaveOperationExecutor.run {
                    try await client.listSnapshots(matching: gameContentIdentity)
                }
            } catch {
                errorMessage = "La copia se eliminó, pero no se pudo refrescar el resto de la lista: \(CloudSaveSyncErrorPresenter.localizedDescription(for: error))"
            }
        } catch {
            errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
        }
    }

    private func refreshCloudSnapshotsReportingErrors(_ reportSuccess: Bool) async throws {
        guard let gameContentIdentity else { return }
        let client = try CloudKitSaveSyncClient()
        cloudSnapshots = try await CloudSaveOperationExecutor.run {
            try await client.listSnapshots(matching: gameContentIdentity)
        }
        if reportSuccess {
            message = cloudSnapshots.isEmpty
                ? "No hay partidas de este juego en iCloud."
                : "Instantáneas de iCloud actualizadas."
        }
    }

    func copyDiagnostic(session: RGSSLaunchSession? = nil) {
        let runtime = session?.request.gameID == game.id ? session?.logSummary : nil
        let runtimeLines = runtime.map {
            """
            FPS objetivo/efectivo: \($0.lastFramePacingTargetFPS.map(String.init) ?? "no disponible") / \($0.lastEffectiveFPS.map { String(format: "%.2f", $0) } ?? "no disponible")
            Frame p50/p95/p99: \($0.lastFrameP50Milliseconds.map { String(format: "%.2f", $0) } ?? "n/d") / \($0.lastFrameP95Milliseconds.map { String(format: "%.2f", $0) } ?? "n/d") / \($0.lastFrameP99Milliseconds.map { String(format: "%.2f", $0) } ?? "n/d") ms
            Frame máximo: \($0.maxFrameMilliseconds.map { String(format: "%.2f ms", $0) } ?? "no disponible")
            Refresco/presentación: \($0.lastFramePacingRefreshRate.map(String.init) ?? "n/d") Hz / \($0.lastFramePacingMode ?? "n/d")
            Eventos/warnings/errores: \($0.totalEvents) / \($0.warningEvents) / \($0.errorEvents)
            """
        } ?? "Métricas del runtime: no disponibles"
        let report = """
        FGplay · diagnóstico normalizado
        Juego: \(game.title)
        Motor: \(game.engine.displayName)
        Runtime: \(game.runtimeKind.rawValue)
        Presentación: \(presentation.mode.rawValue), \(presentation.aspect.rawValue), \(presentation.scale.rawValue)
        Pantalla completa: \(presentation.isFullScreen)
        HUD: \(hud.isEnabled ? hud.mode.rawValue : "desactivado")
        Mando seleccionado: \(controllerProfile.selectedDeviceGUID ?? "ninguno")
        Fingerprint: \(gameFingerprint ?? "no disponible")
        Copias: \(backups.count)
        \(runtimeLines)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        message = "Diagnóstico copiado sin rutas privadas."
    }

    private static func hasPresentationOverrides(_ value: GamePresentationOverrides) -> Bool {
        value.mode != nil || value.aspect != nil || value.scale != nil ||
            value.isFullScreen != nil || value.lastWindowFrame != nil
    }

    private static func hasHUDOverrides(_ value: PerformanceHUDOverrides) -> Bool {
        value.isEnabled != nil || value.mode != nil || value.position != nil ||
            value.opacity != nil || value.interval != nil || value.constrainsViewport != nil
    }
}

struct GameExperienceCenterView: View {
    private enum ExperienceTab: Hashable, CaseIterable {
        case display
        case controller
        case hud
        case turbo
        case backups
        case info

        init(_ section: LibraryViewModel.GameExperienceSection) {
            switch section {
            case .display: self = .display
            case .controller: self = .controller
            case .hud: self = .hud
            case .turbo: self = .turbo
            case .backups: self = .backups
            case .info: self = .info
            }
        }

        var title: String {
            switch self {
            case .display: "Pantalla"
            case .controller: "Mando"
            case .hud: "Contador"
            case .turbo: "Velocidad"
            case .backups: "Partidas"
            case .info: "Juego"
            }
        }

        var symbol: String {
            switch self {
            case .display: "display"
            case .controller: "gamecontroller.fill"
            case .hud: "clock"
            case .turbo: "forward.fill"
            case .backups: "archivebox.fill"
            case .info: "info.circle.fill"
            }
        }

        var librarySection: LibraryViewModel.GameExperienceSection {
            switch self {
            case .display: .display
            case .controller: .controller
            case .hud: .hud
            case .turbo: .turbo
            case .backups: .backups
            case .info: .info
            }
        }
    }

    private enum PendingCloudSaveAction: Equatable {
        case restore(UUID)
        case delete(UUID)

        var title: String {
            switch self {
            case .restore: "¿Restaurar esta partida desde iCloud?"
            case .delete: "¿Eliminar esta copia de iCloud?"
            }
        }

        var message: String {
            switch self {
            case .restore:
                "Se verificará la identidad exacta del juego y se creará una copia local de recuperación antes de sustituir las partidas."
            case .delete:
                "Se eliminará solo esta copia cifrada. La partida actual del Mac no se modificará."
            }
        }
    }

    @EnvironmentObject private var libraryModel: LibraryViewModel
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @StateObject private var model: GameExperienceCenterModel
    @StateObject private var controllerMonitor = ControllerConfigurationMonitor()
    @StateObject private var onlineConsent: GameOnlineConsentStore
    @State private var capturingTarget: ControllerBindingTarget?
    @State private var controllerKeyQuery = ""
    @State private var backupBeingRenamed: SaveBackupMetadata?
    @State private var pendingCloudSaveAction: PendingCloudSaveAction?
    @State private var backupName = ""
    @State private var pendingControllerAssignment: PendingControllerAssignment?
    @State private var axisEditor: ControllerAxisEditorState?
    @State private var onlineVersionReport: RejuvenationVersionReport?
    @State private var onlineAnilVersionReport: PokemonAnilVersionReport?
    @State private var onlineStatusMessage: String?
    @State private var isCheckingOnlineService = false
    @State private var selectedTab: ExperienceTab
    @AppStorage(CloudSaveSyncPreferences.automaticUploadKey)
    private var automaticCloudUpload = true
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(MacFastForwardPreferenceKey.speed) private var fastForwardSpeedRaw = GameTimeScale.x200.rawValue
    @AppStorage(MacFastForwardPreferenceKey.controllerMode)
    private var fastForwardControllerModeRaw = TurboInteractionMode.toggle.rawValue
    @AppStorage(MacScreenshotScale.storageKey) private var screenshotScaleRaw = MacScreenshotScale.native.rawValue

    init(
        game: GameRecord,
        initialSection: LibraryViewModel.GameExperienceSection = .display
    ) {
        _model = StateObject(wrappedValue: GameExperienceCenterModel(game: game))
        _onlineConsent = StateObject(wrappedValue: GameOnlineConsentStore(gameID: game.id))
        _selectedTab = State(initialValue: ExperienceTab(initialSection))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let storageError = model.storageInitializationErrorMessage ?? model.settingsLoadErrorMessage {
                VStack(spacing: 14) {
                    FGDialogBox {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No puedo leer los ajustes").fgText(.body, bold: true)
                            Text(storageError).fgText().foregroundStyle(FG.inkSoft)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Reintentar") { Task { await model.load() } }
                        .buttonStyle(FGPixelButtonStyle(face: .sun, fullWidth: true))
                        .disabled(model.isBusy)
                }
                .frame(maxWidth: 460)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) { page }
                        .padding(20)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                }
                .id(selectedTab)
                footer
            }
        }
        .background { FGHouseBackdrop() }
        .ignoresSafeArea(.container, edges: .top)
        .tint(appearance.preferences.resolvedAccent.color)
        .preferredColorScheme(appearance.preferences.colorScheme)
        .task(id: model.game.id) { await model.load() }
        .onAppear {
            controllerMonitor.setLiveTestingEnabled(selectedTab == .controller)
            controllerMonitor.reportsMenuButtons = isGameMaker
            libraryModel.gameMakerPlayer(for: model.game.id)?.setPaused(true)
            if let session = libraryModel.activeRGSSSession,
               session.request.gameID == model.game.id {
                controllerMonitor.attachRuntimeSession(session)
                session.pauseRuntimeForSettings()
            } else {
                controllerMonitor.attachRuntimeSession(nil)
            }
        }
        .onDisappear {
            controllerMonitor.setLiveTestingEnabled(false)
            controllerMonitor.cancelDiscovery()
            controllerMonitor.cancelCapture()
            capturingTarget = nil
            libraryModel.gameMakerPlayer(for: model.game.id)?.resumeForPlayer()
            if let session = libraryModel.activeRGSSSession,
               session.request.gameID == model.game.id {
                session.resumeRuntimeAfterSettings()
            }
        }
        .onChange(of: selectedTab) { _, tab in
            if libraryModel.gameExperienceSection != tab.librarySection {
                libraryModel.gameExperienceSection = tab.librarySection
            }
            let controllerIsVisible = tab == .controller
            controllerMonitor.setLiveTestingEnabled(controllerIsVisible)
            if !controllerIsVisible {
                controllerMonitor.cancelCapture()
                capturingTarget = nil
            }
        }
        .onChange(of: libraryModel.gameExperienceSection) { _, section in
            selectedTab = ExperienceTab(section)
        }
        .overlay {
            if libraryModel.isPokemonAnilMaintenanceActive {
                PokemonAnilUpdateBlockingOverlay(
                    progress: libraryModel.pokemonAnilUpdateProgress,
                    onCancel: libraryModel.cancelPokemonAnilUpdate
                )
            }
        }
        .alert("No se pudo completar la operación", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("Cerrar", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("No se pudo actualizar Pokémon Añil", isPresented: Binding(
            get: { libraryModel.pokemonAnilUpdateErrorMessage != nil },
            set: { if !$0 { libraryModel.dismissPokemonAnilUpdateError() } }
        )) {
            Button("Cerrar", role: .cancel) {
                libraryModel.dismissPokemonAnilUpdateError()
            }
        } message: {
            Text(libraryModel.pokemonAnilUpdateErrorMessage ?? "")
        }
        .alert(item: $pendingControllerAssignment) { assignment in
            Alert(
                title: Text("Reemplazar asignación"),
                message: Text(
                    "\(sourceLabel(assignment.source)) ya controla \(assignment.conflicts.map(targetDisplayName).joined(separator: ", ")). ¿Quieres moverlo a \(targetDisplayName(assignment.target))?"
                ),
                primaryButton: .destructive(Text("Reemplazar")) {
                    model.assign(assignment.source, to: assignment.target)
                },
                secondaryButton: .cancel()
            )
        }
        .sheet(item: $axisEditor) { editor in
            ControllerAxisEditor(
                state: editor,
                onSave: { deadZone, threshold, inverted in
                    model.updateAxis(
                        editor.source,
                        for: editor.action,
                        deadZone: deadZone,
                        threshold: threshold,
                        inverted: inverted
                    )
                }
            )
        }
        .alert("Renombrar copia", isPresented: Binding(
            get: { backupBeingRenamed != nil },
            set: { if !$0 { backupBeingRenamed = nil } }
        )) {
            TextField("Nombre", text: $backupName)
            Button("Cancelar", role: .cancel) { backupBeingRenamed = nil }
            Button("Guardar") {
                guard let backup = backupBeingRenamed else { return }
                backupBeingRenamed = nil
                Task { await model.rename(backup, to: backupName) }
            }
        }
        .confirmationDialog(
            pendingCloudSaveAction?.title ?? "Confirmar operación",
            isPresented: Binding(
                get: { pendingCloudSaveAction != nil },
                set: { if !$0 { pendingCloudSaveAction = nil } }
            )
        ) {
            if let action = pendingCloudSaveAction {
                switch action {
                case let .restore(id):
                    Button("Restaurar y conservar recuperación", role: .destructive) {
                        pendingCloudSaveAction = nil
                        guard let record = model.cloudSnapshots.first(where: { $0.id == id }) else {
                            return
                        }
                        Task {
                            await libraryModel.keepingClosed(model.game.id) {
                                await model.restoreCloudSnapshot(record)
                            }
                        }
                    }
                case let .delete(id):
                    Button("Eliminar definitivamente", role: .destructive) {
                        pendingCloudSaveAction = nil
                        guard let record = model.cloudSnapshots.first(where: { $0.id == id }) else {
                            return
                        }
                        Task { await model.deleteCloudSnapshot(record) }
                    }
                }
            }
            Button("Cancelar", role: .cancel) { pendingCloudSaveAction = nil }
        } message: {
            Text(pendingCloudSaveAction?.message ?? "")
        }
    }

    // MARK: - The window

    /// The name of the game and one button for each page, on wood.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(gameDisplayTitle)
                .fgText(.body, bold: true)
                .foregroundStyle(Color(rgb: 0xFFF6DF))
                .shadow(color: FG.ink, radius: 0, x: fgPixel, y: fgPixel)
                .lineLimit(1)
                // Next to the traffic lights.
                .padding(.leading, 72)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                ForEach(Array(ExperienceTab.allCases.enumerated()), id: \.element) { index, tab in
                    Button { selectedTab = tab } label: {
                        VStack(spacing: 2) {
                            FGPixelSymbol(systemName: tab.symbol)
                                .foregroundStyle(tab == selectedTab ? FG.berryDeep : FG.sky)
                                .frame(height: 20)
                            Text(tab.title).fgText(.small).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .buttonStyle(FGPixelButtonStyle(
                        face: tab == selectedTab ? .sun : .paper, minHeight: 52, fullWidth: true, horizontalPadding: 4
                    ))
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(tab == selectedTab ? .isSelected : [])
                    .accessibilityIdentifier("mac.game.settings.\(tab.librarySection.rawValue)")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .background {
            ZStack(alignment: .bottom) {
                FGBoards()
                FG.ink.frame(height: 2 * fgPixel)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let message = model.message {
                MacPaperStrip(message).accessibilityAddTraits(.updatesFrequently)
            }
            Spacer(minLength: 0)
            if model.isBusy { MacWaitingBar().padding(8).background(FG.paper, in: PixelRoundedRect(step: fgPixel, steps: 1)) }
            Button("Guardar y aplicar") { saveAndApply() }
                .buttonStyle(FGPixelButtonStyle(face: .sun))
                .fixedSize()
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.isBusy || !model.isStorageAvailable || !model.settingsLoadedSuccessfully)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background {
            ZStack(alignment: .top) {
                FGBoards()
                FG.ink.frame(height: 2 * fgPixel)
            }
        }
    }

    private func saveAndApply() {
        Task {
            await model.saveSettings()
            if let session = libraryModel.activeRGSSSession,
               session.request.gameID == model.game.id {
                session.applyExperience(EffectiveGameExperience(
                    presentation: model.presentation,
                    performanceHUD: model.hud,
                    turbo: model.turbo
                ))
                session.applyControllerProfile(model.controllerProfile)
            }
            libraryModel.gameMakerPlayer(for: model.game.id)?.use(GM8MacGameSettings(
                presentation: model.presentation, hud: model.hud, profile: model.controllerProfile
            ))
        }
    }

    private var isGameMaker: Bool { model.game.engine == .gameMaker8 }

    @ViewBuilder
    private var page: some View {
        switch selectedTab {
        case .display: displayTab
        case .controller: controllerTab
        case .hud: hudTab
        case .turbo: turboTab
        case .backups: backupsTab
        case .info: infoTab
        }
    }

    // MARK: - Pages

    private var displayTab: some View {
        FGSection(
            title: "Pantalla",
            footer: "«Ajustar» muestra el juego entero. «Rellenar» ocupa toda la ventana y recorta los bordes. «Píxel exacto» agranda cada píxel un número entero de veces y puede dejar bordes. La imagen nunca se deforma y, si un tamaño no cabe, se reduce solo."
        ) {
            FGToggleRow(title: "Solo para este juego", isOn: $model.presentationIsPerGame)
            FGChoiceRow(title: "Encuadre", selection: $model.presentation.mode, options: [
                (.fit, "Ajustar"), (.fill, "Rellenar"), (.wholePixels, "Píxel exacto"),
            ])
            FGChoiceRow(title: "Proporción", selection: $model.presentation.aspect, options: [
                (.original, "Original"), (.fourThree, "4:3"), (.sixteenNine, "16:9"),
            ])
            FGChoiceRow(title: "Tamaño de la ventana", selection: $model.presentation.scale, options: [
                (.automatic, "Automático"), (.one, "×1"), (.two, "×2"), (.three, "×3"), (.four, "×4"),
            ])
            FGToggleRow(title: "Abrir en pantalla completa", isOn: $model.presentation.isFullScreen)
        }
    }

    @ViewBuilder
    private var controllerTab: some View {
        FGSection(title: "Tu mando", footer: "El teclado sigue activo. Start + Select mantenidos un segundo abren el menú de pausa y no llegan al juego.") {
            FGMenuPickerRow(
                title: "Mando", systemImage: "gamecontroller.fill", selection: $controllerMonitor.selectedDeviceID,
                options: [(String?.none, "Ninguno")] + controllerMonitor.devices.map { (Optional($0.id), $0.name) }
            )
            .onChange(of: controllerMonitor.selectedDeviceID) { _, id in
                model.selectController(controllerMonitor.devices.first(where: { $0.id == id }))
            }
            FGToggleRow(
                title: "Botones propios para este mando", subtitle: "Los demás mandos siguen como están.",
                isOn: $model.useDeviceOverride
            )
            .disabled(controllerMonitor.selectedDeviceID == nil)
            .onChange(of: model.useDeviceOverride) { _, _ in
                model.selectController(controllerMonitor.devices.first(where: { $0.id == controllerMonitor.selectedDeviceID }))
            }
            if let last = controllerMonitor.lastSource {
                FGValueRow(title: "Has pulsado", value: sourceLabel(last))
            }
            FGButtonRow(
                title: controllerMonitor.isDiscovering ? "Dejar de buscar" : "Buscar mandos", systemImage: "magnifyingglass"
            ) {
                if controllerMonitor.isDiscovering {
                    controllerMonitor.cancelDiscovery()
                } else {
                    controllerMonitor.discoverControllers()
                }
            }
            if let discoveryStatus { FGNote(discoveryStatus) }
        }
        detectedControlsSection
        FGSection(
            title: "Botones de FGplay", footer: "Acelera el juego, como la velocidad del menú de pausa. El juego no recibe este botón.",
            tab: FG.plum
        ) {
            bindingRow("Avance rápido", target: .host(.appTurbo))
        }
        // GameMaker games read keys only.
        if !isGameMaker {
            FGSection(
                title: "Avanzado",
                footer: "Para que un botón del mando pulse un botón de RPG Maker en lugar de una tecla. Casi nunca hace falta: los botones del juego ya pulsan sus teclas.",
                tab: FG.bark
            ) {
                MacDisclosureRow(title: "Botones de RPG Maker (A, B, C…)") {
                    ForEach(GameInputAction.actions(for: model.game.engine)) { action in
                        FGRowDivider()
                        actionRow(action)
                    }
                }
                let missing = model.controllerProfile.missingEssentialControls(
                    for: model.game.engine,
                    deviceGUID: model.useDeviceOverride ? model.controllerProfile.selectedDeviceGUID : nil
                )
                if !missing.isEmpty {
                    FGNote("Sin asignar: \(missing.map(\.displayName).sorted().joined(separator: ", "))")
                }
            }
        }
        FGSection(
            title: "Cualquier tecla", footer: "Para los juegos que usan teclas poco habituales: el botón pulsa esa misma tecla del teclado.",
            tab: FG.bark
        ) {
            MacPaperField(placeholder: "Buscar S, Shift, F1, Tab…", text: $controllerKeyQuery)
                .padding(.vertical, 8)
            ForEach(GameKeyboardKey.Category.allCases) { category in
                let keys = controllerKeys(in: category)
                if !keys.isEmpty {
                    MacDisclosureRow(
                        title: controllerCategoryName(category),
                        // Searching opens what it finds.
                        opensAlone: !controllerKeyQuery.trimmingCharacters(in: .whitespaces).isEmpty
                    ) {
                        ForEach(keys) { key in
                            FGRowDivider()
                            bindingRow(key.displayName, target: .key(key))
                        }
                    }
                }
            }
        }
        FGSection(title: "Empezar de nuevo", tab: FG.bark) {
            FGButtonRow(title: "Volver a los botones de este juego", isDestructive: true) { model.resetControllerProfile() }
            FGButtonRow(title: "Quitar solo los botones de este mando", isDestructive: true) { model.resetSelectedDeviceOverride() }
                .disabled(!model.useDeviceOverride)
        }
    }

    /// A key and what presses it on the controller, with the way to change it.
    private func bindingRow(
        _ title: String, detail: String? = nil, target: ControllerBindingTarget, unassigned: String = "Sin asignar"
    ) -> some View {
        HStack(spacing: 8) {
            FGRowLabel(title: title, subtitle: detail)
            Spacer(minLength: 8)
            assigned(model.sources(for: target), unassigned: unassigned) { model.remove($0, from: target) }
            assignButton(target)
        }
        .padding(.vertical, 6)
    }

    private func actionRow(_ action: GameInputAction) -> some View {
        HStack(spacing: 8) {
            FGRowLabel(title: action.displayName)
            Spacer(minLength: 8)
            assigned(bindingSources(for: action), axis: { axisEditor = ControllerAxisEditorState(action: action, source: $0) }) {
                model.remove($0, from: action)
            }
            assignButton(.action(action))
        }
        .padding(.vertical, 6)
    }

    /// The buttons already assigned; each opens a menu to take it away.
    @ViewBuilder
    private func assigned(
        _ sources: [ControllerInputSource], unassigned: String = "Sin asignar",
        axis: ((ControllerInputSource) -> Void)? = nil, remove: @escaping (ControllerInputSource) -> Void
    ) -> some View {
        if sources.isEmpty {
            Text(unassigned).fgText(.small).foregroundStyle(FG.inkSoft)
        } else {
            ForEach(sources, id: \.physicalIdentity) { source in
                Menu {
                    if let axis, case .axis = source {
                        Button("Configurar eje…") { axis(source) }
                    }
                    Button("Quitar", role: .destructive) { remove(source) }
                } label: {
                    HStack(spacing: 6) {
                        FGRowValue(sourceLabel(source))
                        FGChevron()
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private func assignButton(_ target: ControllerBindingTarget) -> some View {
        Button(capturingTarget == target ? "Pulsa un botón…" : "Asignar") { beginCapture(for: target) }
            .buttonStyle(FGChipStyle(isSelected: capturingTarget == target))
            .fixedSize()
            .disabled(controllerMonitor.selectedDeviceID == nil)
            .help(controllerMonitor.selectedDeviceID == nil ? "Conecta un mando para asignar sus botones" : "")
    }

    /// "Botones del juego": what FGplay read from the game, where each one
    /// is on the controller, and whether it acts while held or toggles.
    @ViewBuilder
    private var detectedControlsSection: some View {
        if model.game.runtimeKind != .html {
            FGSection(title: "Botones del juego", footer: detectedControlsFooter, tab: FG.sky) {
                if let plan = model.controlPlan {
                    movementRow
                    wasdRow(plan)
                    ForEach(plan.buttons) { button in
                        detectedControlRow(button)
                    }
                } else {
                    FGNote("Leyendo los controles del juego…")
                }
            }
        }
    }

    /// The arrows: what moves the player on the controller.
    private var movementRow: some View {
        let sources = [GameKeyboardKey.up, .down, .left, .right].flatMap { model.sources(for: .key($0)) }
        let stick = sources.contains { if case .axis = $0 { true } else { false } }
        let pad = sources.contains { if case .hat = $0 { true } else { false } }
        let value = switch (stick, pad) {
        case (true, true): "Stick y cruceta"
        case (true, false): "Stick"
        case (false, true): "Cruceta"
        case (false, false): "Solo teclado"
        }
        return HStack(spacing: 10) {
            FGRowLabel(
                title: model.movesWithWASD ? "Moverse (flechas y W A S D)" : "Moverse (flechas)",
                subtitle: "Se usa mientras juegas"
            )
            Spacer(minLength: 8)
            FGRowValue(value)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// "Moverse también con W A S D", with what it does to this game's keys.
    private func wasdRow(_ plan: GameControlPlan) -> some View {
        let available = isGameMaker || MacEngineCapabilities.bundled.contains(RGSSLaunchSession.keyboardRemapCapability)
        let used = MacWASDMovement.usedLetters(in: plan).map(\.displayName)
        let caption: String
        if !available {
            caption = "Llegará con la próxima versión del motor."
        } else if used.isEmpty {
            caption = "El juego no usa esas letras. Al escribir (un nombre, por ejemplo) siguen escribiendo."
        } else if model.movesWithWASD {
            caption = "Lo que el juego hacía con \(used.joined(separator: ", ")) pasa a otras teclas: las ves en cada botón. Al escribir, las letras siguen escribiendo."
        } else {
            caption = "Este juego usa \(used.joined(separator: ", ")) para sus cosas. Si lo activas, esas funciones pasan a otras teclas libres."
        }
        return FGToggleRow(title: "Moverse también con W A S D", subtitle: caption, isOn: Binding(
            get: { model.movesWithWASD },
            set: { model.setMovesWithWASD($0) }
        ))
        .disabled(!available)
    }

    private func detectedControlRow(_ button: GameControlPlan.Button) -> some View {
        let target = ControllerBindingTarget.key(button.key)
        let togglesAvailable = isGameMaker
            || MacEngineCapabilities.bundled.contains(RGSSLaunchSession.controllerToggleCapability)
        let isToggled = model.controllerProfile.isToggled(target)
        return HStack(spacing: 8) {
            bindingRow(describe(button), detail: slotName(button.slot), target: target, unassigned: "Solo teclado")
            Button("Alternar") { model.setToggled(!isToggled, for: target) }
                .buttonStyle(FGChipStyle(isSelected: isToggled))
                .fixedSize()
                .disabled(!togglesAvailable)
                .help(togglesAvailable
                    ? "Una pulsación lo activa y la siguiente lo desactiva, en el mando y en el teclado."
                    : "Llegará con la próxima versión del motor.")
                .accessibilityAddTraits(isToggled ? .isSelected : [])
        }
    }

    /// "Correr (Shift) «Correr/Acción»": the button, its key and, when it
    /// differs, the name the game gives it.
    private func describe(_ button: GameControlPlan.Button) -> String {
        var key = button.key.displayName
        if model.movesWithWASD, let moved = MacWASDMovement.movedKeys(plan: model.controlPlan)[button.key] {
            key = "\(moved.displayName), antes \(key)"
        }
        var text = button.label.caseInsensitiveCompare(key) == .orderedSame
            ? button.label : "\(button.label) (\(key))"
        if let gameName = button.gameName,
           gameName.caseInsensitiveCompare(button.label) != .orderedSame {
            text += " «\(gameName)»"
        }
        return text
    }

    private func slotName(_ slot: GameControlPlan.Slot) -> String {
        switch slot {
        case .center: "El botón principal"
        case .ring: "Se usa mientras juegas"
        case .extra: "Menús y menos usados"
        }
    }

    private var detectedControlsFooter: String {
        guard let plan = model.controlPlan else {
            return "FGplay está leyendo el juego para saber qué teclas usa y para qué."
        }
        let toggles = " Con «Alternar», una pulsación lo activa y la siguiente lo desactiva (por ejemplo, Correr)."
        switch plan.source {
        case .scripts:
            let events = plan.eventFileCount > 0 ? " y \(plan.eventFileCount) mapas" : ""
            let origin = plan.controlsScript.map {
                "Sacados de «\(Self.scriptName($0))», el script de controles del juego, y de lo que leen sus \(plan.scriptSectionCount) scripts\(events)."
            } ?? "El juego usa los controles de serie del motor: leídos \(plan.scriptSectionCount) scripts\(events)."
            return origin + " Entre comillas, el nombre que les da el juego. Cada botón del mando pulsa la misma tecla que el teclado." + toggles
        case .gameMaker:
            return "Leídos los eventos y el código del juego." + toggles
        case .defaults:
            return "El juego no se ha podido leer: se usan los botones habituales." + toggles
        }
    }

    /// "Data/Scripts/016_UI/015_UI_Options.rb" → "UI_Options".
    private static func scriptName(_ path: String) -> String {
        var name = (path as NSString).lastPathComponent
        if name.lowercased().hasSuffix(".rb") { name.removeLast(3) }
        let trimmed = name.drop { $0.isNumber || $0 == "_" || $0 == " " }
        return trimmed.isEmpty ? name : String(trimmed)
    }

    private var hudTab: some View {
        FGSection(title: "Contador", footer: "Enseña encima del juego los fotogramas por segundo y, en «Detallado», más datos.") {
            FGToggleRow(title: "Mostrar el contador", isOn: $model.hud.isEnabled)
            FGToggleRow(title: "Solo para este juego", isOn: $model.hudIsPerGame)
            FGChoiceRow(title: "Detalle", selection: $model.hud.mode, options: [
                (.compact, "Compacto"), (.detailed, "Detallado"),
            ])
            FGMenuPickerRow(title: "Posición", selection: $model.hud.position, options: [
                (.topLeading, "Arriba a la izquierda"), (.topTrailing, "Arriba a la derecha"),
                (.bottomLeading, "Abajo a la izquierda"), (.bottomTrailing, "Abajo a la derecha"),
            ])
            FGSliderRow(title: "Opacidad", value: $model.hud.opacity, range: 0.2...1)
            FGChoiceRow(title: "Se actualiza cada", selection: $model.hud.interval, options: [
                (.halfSecond, "0,5 s"), (.oneSecond, "1 s"), (.twoSeconds, "2 s"),
            ])
            FGToggleRow(title: "Mantenerlo dentro de la imagen", isOn: $model.hud.constrainsViewport)
            FGButtonRow(title: "Copiar diagnóstico", systemImage: "info.circle.fill") {
                model.copyDiagnostic(session: libraryModel.activeRGSSSession)
            }
        }
    }

    @ViewBuilder
    private var turboTab: some View {
        FGSection(
            title: "Avance rápido",
            footer: "Para todos los juegos. El juego va más rápido y sin sonido mientras su ventana está delante. Al pausar o cambiar de ventana vuelve a su velocidad, y al seguir jugando se acelera otra vez."
        ) {
            FGChoiceRow(title: "Velocidad", selection: $fastForwardSpeedRaw, options: GameTimeScale.fastForwardSpeeds.map {
                ($0.rawValue, $0.displayName)
            })
            FGChoiceRow(title: "R2 del mando", selection: $fastForwardControllerModeRaw, options: [
                (TurboInteractionMode.toggle.rawValue, "Pulsar para activar"), (TurboInteractionMode.hold.rawValue, "Mantener pulsado"),
            ])
            if !isGameMaker, !MacEngineCapabilities.bundled.contains(RGSSLaunchSession.fastForwardSpeedsCapability) {
                FGNote("×3 y ×4 llegarán con la próxima versión del motor. Hasta entonces el juego va a ×2.")
            }
        }
        FGSection(title: "En la ventana del juego", tab: FG.sky) {
            FGValueRow(title: "Pausa y menú", value: "⌘P o F1")
            FGValueRow(title: "Avance rápido", value: "⌘→")
            FGValueRow(title: "Hacer una foto", value: "⌘S")
            FGValueRow(title: "Pausa con el mando", value: "Start + Select, un segundo")
            FGValueRow(title: "Avance rápido con el mando", value: "R2")
        }
        FGSection(
            title: "Fotos",
            footer: "Se guardan en Imágenes › FGplay 2 › \(gameDisplayTitle). Los tamaños ×2, ×3 y ×4 agrandan los píxeles sin difuminarlos.",
            tab: FG.plum
        ) {
            FGMenuPickerRow(title: "Tamaño", systemImage: "camera.fill", selection: $screenshotScaleRaw, options: MacScreenshotScale.allCases.map {
                ($0.rawValue, $0.title)
            })
            FGButtonRow(title: "Abrir la carpeta de fotos", systemImage: "folder.fill") {
                if let directory = try? MacGameScreenshot.picturesDirectory(for: gameDisplayTitle) {
                    NSWorkspace.shared.open(directory)
                }
            }
        }
    }

    @ViewBuilder
    private var backupsTab: some View {
        FGSection(title: "Copias en este Mac") {
            HStack(spacing: 10) {
                Button("Hacer una copia") { Task { await model.createManualBackup() } }
                    .buttonStyle(FGPixelButtonStyle(face: .sun))
                    .accessibilityIdentifier("save.backup.create")
                Button("Importar .rpgmrsave…") { Task { await model.importPackage() } }
                    .buttonStyle(FGPixelButtonStyle(face: .paper))
                Spacer(minLength: 0)
            }
            .disabled(model.isBusy)
            .padding(.vertical, 8)
            if model.backups.isEmpty {
                FGNote("Aún no hay copias de este juego.")
            } else {
                ForEach(model.backups) { backupRow($0) }
            }
        }
        cloudSection
    }

    private func backupRow(_ backup: SaveBackupMetadata) -> some View {
        let isVerified = backup.integrityVerifiedAt != nil
        let size = ByteCountFormatter.string(fromByteCount: backup.manifest.totalByteCount, countStyle: .file)
        return HStack(spacing: 10) {
            FGRowLabel(
                title: backup.displayName, systemImage: isVerified ? "archivebox.fill" : "exclamationmark.triangle.fill",
                subtitle: "\(backup.kind.displayName) · \(backup.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(size)"
                    + (isVerified ? "" : " · Sin comprobar")
            )
            Spacer(minLength: 8)
            Button("Recuperar") {
                Task {
                    await libraryModel.keepingClosed(model.game.id) { await model.restore(backup) }
                }
            }
            .buttonStyle(FGChipStyle(isSelected: false))
            .fixedSize()
            Menu {
                Button("Cambiar nombre…") {
                    backupName = backup.displayName
                    backupBeingRenamed = backup
                }
                Button("Exportar…") { Task { await model.export(backup) } }
                Divider()
                Button("Eliminar", role: .destructive) { Task { await model.delete(backup) } }
            } label: {
                FGPixelIcon(.iconMore).foregroundStyle(FG.ink).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Más opciones de \(backup.displayName)")
        }
        .disabled(model.isBusy)
        .padding(.vertical, 6)
    }

    private var cloudSection: some View {
        FGSection(
            title: "Copias en iCloud",
            footer: "Van cifradas a tu cuenta de iCloud. Se conservan las 8 más recientes de cada juego. Si al cerrar el juego no hay conexión, se suben en cuanto la haya.",
            tab: FG.plum
        ) {
            FGToggleRow(
                title: "Subir al cerrar el juego", systemImage: "icloud.fill", isOn: $automaticCloudUpload
            )
            .disabled(!CloudKitSaveSyncAvailability.hasRequiredEntitlements)
            HStack(spacing: 10) {
                Button("Subir ahora") {
                    Task {
                        if libraryModel.hasActiveRuntime(for: model.game.id) {
                            await libraryModel.stopActiveRuntimeForManualCloudOperation()
                        }
                        await model.uploadCloudSnapshot()
                    }
                }
                .buttonStyle(FGPixelButtonStyle(face: .sky))
                .disabled(
                    model.isBusy || !CloudKitSaveSyncAvailability.hasRequiredEntitlements ||
                        model.gameContentIdentity == nil || model.saveRoot == nil
                )
                Button("Actualizar la lista") { Task { await model.refreshCloudSnapshots() } }
                    .buttonStyle(FGPixelButtonStyle(face: .paper))
                    .disabled(model.isBusy || !CloudKitSaveSyncAvailability.hasRequiredEntitlements)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            if let cloudNote { FGNote(cloudNote) }
            ForEach(model.cloudSnapshots) { snapshot in
                HStack(spacing: 10) {
                    FGRowLabel(
                        title: snapshot.createdAt.formatted(date: .abbreviated, time: .shortened), systemImage: "icloud.fill",
                        subtitle: ByteCountFormatter.string(fromByteCount: Int64(snapshot.byteCount), countStyle: .file)
                    )
                    Spacer(minLength: 8)
                    Button("Recuperar") { pendingCloudSaveAction = .restore(snapshot.id) }
                        .buttonStyle(FGChipStyle(isSelected: false))
                        .fixedSize()
                        .accessibilityIdentifier("save.cloud.restore.\(snapshot.id.uuidString)")
                    Button("Eliminar") { pendingCloudSaveAction = .delete(snapshot.id) }
                        .buttonStyle(FGChipStyle(isSelected: false))
                        .fixedSize()
                        .accessibilityIdentifier("save.cloud.delete.\(snapshot.id.uuidString)")
                }
                .disabled(model.isBusy)
                .padding(.vertical, 6)
            }
        }
    }

    /// Why iCloud is not available, or how the last upload went.
    private var cloudNote: String? {
        if !CloudKitSaveSyncAvailability.hasRequiredEntitlements {
            return "Esta copia de FGplay no puede usar iCloud."
        }
        if model.gameContentIdentity == nil {
            return "Este juego no tiene un título con el que distinguir sus partidas de las de otros, así que FGplay no las sube a iCloud."
        }
        if let status = model.cloudStatus {
            if status.isPending { return status.lastErrorMessage ?? "Hay una subida pendiente." }
            if let date = status.lastSuccessfulUploadAt {
                return "Última subida: \(date.formatted(date: .abbreviated, time: .shortened))."
            }
        }
        return model.cloudSnapshots.isEmpty ? "Aún no hay copias de este juego en iCloud." : nil
    }

    @ViewBuilder
    private var infoTab: some View {
        FGSection(title: "Este juego", footer: "El diagnóstico no incluye tu nombre, tus carpetas ni otros datos personales.") {
            FGValueRow(title: "Juego", value: gameDisplayTitle)
            FGValueRow(title: "Motor", value: model.game.engine.displayName)
            if let time = GamePlayStatsStore.formattedPlayTime(
                libraryModel.totalPlaySeconds(for: model.game.id)
            ) {
                FGValueRow(title: "Tiempo jugado", value: time)
            }
            FGValueRow(title: "Origen", value: model.game.sourceMode == .imported ? "Copia en FGplay" : "Carpeta vinculada")
            if developerMode {
                FGValueRow(title: "Runtime", value: model.game.runtimeKind.rawValue.uppercased())
                FGValueRow(title: "Fingerprint", value: model.gameFingerprint.map { String($0.prefix(20)) + "…" } ?? "Calculando…")
            }
            FGValueRow(title: "Partidas", value: model.saveRoot == nil ? "No disponibles" : "Separadas de otros juegos")
            FGButtonRow(title: "Copiar diagnóstico", systemImage: "info.circle.fill") {
                model.copyDiagnostic(session: libraryModel.activeRGSSSession)
            }
        }
        if model.game.runtimeKind == .rgss {
            MacGameInternetSection(
                gameID: model.game.id,
                alwaysOffline: model.certifiedProfile == .pokemonUranium
                    || model.certifiedProfile == .pokemonRejuvenation
            )
        }
        onlineServicesSection
    }

    /// The name the library shows, which may be one the player chose.
    private var gameDisplayTitle: String {
        libraryModel.displayTitle(for: model.game)
    }

    @ViewBuilder
    private var onlineServicesSection: some View {
        switch model.certifiedProfile {
        case .pokemonUranium:
            FGSection(title: "Funciones online", tab: FG.plum) {
                FGValueRow(title: "Estado", value: "Bloqueadas por seguridad")
                FGNote("El juego original descarga código de internet y lo ejecuta durante la partida, así que FGplay no lo deja conectarse.")
            }
        case .pokemonRejuvenation:
            FGSection(title: "Funciones online", tab: FG.plum) {
                FGToggleRow(title: "Permitir comprobar versiones", isOn: onlineConsentBinding(.rejuvenationVersionCheck))
                FGButtonRow(title: "Comprobar la versión oficial", systemImage: "globe") { Task { await checkRejuvenationVersion() } }
                    .disabled(!onlineConsent.isEnabled(.rejuvenationVersionCheck) || isCheckingOnlineService)
                if isCheckingOnlineService { MacWaitingBar().padding(.vertical, 10) }
                if let report = onlineVersionReport {
                    FGValueRow(title: "Versión publicada", value: report.currentVersion)
                    if developerMode {
                        FGValueRow(title: "mkxp-z anunciado", value: report.mkxpVersion ?? "No indicado")
                    }
                }
                if let onlineStatusMessage { FGNote(onlineStatusMessage) }
                FGNote("FGplay comprueba la versión, pero todavía no instala las actualizaciones de este juego.")
            }
        case .pokemonAnil:
            FGSection(title: "Actualización oficial", tab: FG.plum) {
                FGToggleRow(title: "Permitir comprobar versiones", isOn: onlineConsentBinding(.pokemonAnilVersionCheck))
                FGButtonRow(title: "Comprobar la versión oficial", systemImage: "globe") { Task { await checkPokemonAnilVersion() } }
                    .disabled(!onlineConsent.isEnabled(.pokemonAnilVersionCheck) || isCheckingOnlineService)
                if isCheckingOnlineService { MacWaitingBar().padding(.vertical, 10) }
                if let report = onlineAnilVersionReport {
                    FGValueRow(title: "Versión publicada", value: report.latestVersion)
                    FGValueRow(title: "Archivo", value: report.asset.name)
                }
                if let onlineStatusMessage { FGNote(onlineStatusMessage) }
                FGButtonRow(title: "Comprobar e instalar", systemImage: "shippingbox.fill") {
                    Task {
                        await libraryModel.presentPokemonAnilUpdateRequest(for: model.game.id)
                    }
                }
                .disabled(
                    model.game.sourceMode != .imported
                        || libraryModel.isPokemonAnilMaintenanceActive
                )
                FGNote(model.game.sourceMode == .imported
                     ? "FGplay cierra el juego, hace una copia, comprueba el ZIP e instala. Si algo falla, lo deja como estaba."
                     : "Una carpeta vinculada solo puede comprobar la versión. Para actualizar desde aquí, importa una copia.")
            }
        default:
            EmptyView()
        }
    }

    private func onlineConsentBinding(_ service: GameExternalService) -> Binding<Bool> {
        Binding(
            get: { onlineConsent.isEnabled(service) },
            set: { onlineConsent.setEnabled($0, service: service) }
        )
    }

    private func checkRejuvenationVersion() async {
        isCheckingOnlineService = true
        defer { isCheckingOnlineService = false }
        do {
            onlineVersionReport = try await GameOnlineServiceCoordinator()
                .checkRejuvenationVersion(consent: onlineConsent.preferences)
            onlineStatusMessage = "Comprobación HTTPS completada sin enviar datos del juego ni de la partida."
        } catch {
            onlineVersionReport = nil
            onlineStatusMessage = GameOnlineServiceCoordinator.redactedDiagnostic(for: error)
        }
    }

    private func checkPokemonAnilVersion() async {
        isCheckingOnlineService = true
        defer { isCheckingOnlineService = false }
        do {
            onlineAnilVersionReport = try await GameOnlineServiceCoordinator()
                .checkPokemonAnilVersion(consent: onlineConsent.preferences)
            onlineStatusMessage = "Release oficial contrastada por HTTPS, tamaño y SHA-256."
        } catch {
            onlineAnilVersionReport = nil
            onlineStatusMessage = GameOnlineServiceCoordinator.redactedDiagnostic(for: error)
        }
    }

    private func bindingSources(for action: GameInputAction) -> [ControllerInputSource] {
        model.bindingsForEditing().first(where: { $0.action == action })?.sources ?? []
    }

    private var discoveryStatus: String? {
        switch controllerMonitor.discoveryState {
        case .idle: nil
        case .preparing: "Preparando la búsqueda…"
        case .searching: "Buscando durante un minuto como mucho…"
        case let .connected(name): "Conectado: \(name)."
        case .cancelled: "Búsqueda cancelada."
        case .exhausted: "No he encontrado ningún mando."
        case let .error(message): message
        }
    }

    private func beginCapture(for target: ControllerBindingTarget) {
        capturingTarget = target
        controllerMonitor.captureNextInput { source in
            capturingTarget = nil
            let conflicts = model.conflictingTargets(for: source).filter { $0 != target }
            if conflicts.isEmpty {
                model.assign(source, to: target)
            } else {
                pendingControllerAssignment = PendingControllerAssignment(
                    target: target,
                    source: source,
                    conflicts: conflicts
                )
            }
        }
    }

    private func controllerKeys(in category: GameKeyboardKey.Category) -> [GameKeyboardKey] {
        let candidates = GameKeyboardKey.allCases.filter { $0.category == category }
        let query = controllerKeyQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return candidates }
        return candidates.filter {
            $0.rawValue.lowercased().contains(query) || $0.displayName.lowercased().contains(query)
        }
    }

    private func controllerCategoryName(_ category: GameKeyboardKey.Category) -> String {
        switch category {
        case .letters: "Letras"
        case .numbers: "Números"
        case .navigation: "Navegación y edición"
        case .modifiers: "Modificadores"
        case .function: "Funciones"
        case .punctuation: "Puntuación"
        case .numericKeypad: "Teclado numérico"
        }
    }

    private func targetDisplayName(_ target: ControllerBindingTarget) -> String {
        switch target {
        case let .action(action): action.displayName
        case let .key(key): key.displayName
        case let .host(action): action.displayName
        }
    }

    private func sourceLabel(_ source: ControllerInputSource) -> String {
        let negative: Bool
        switch source {
        case let .button(index):
            return buttonName(index: index, family: selectedControllerFamily)
        case let .axis(index, direction, _, _, _):
            negative = direction == .negative
            switch index {
            case 0: return negative ? "Stick ←" : "Stick →"
            case 1: return negative ? "Stick ↑" : "Stick ↓"
            case 2: return negative ? "Stick dcho. ←" : "Stick dcho. →"
            case 3: return negative ? "Stick dcho. ↑" : "Stick dcho. ↓"
            case 4: return triggerName(left: true, family: selectedControllerFamily)
            case 5: return triggerName(left: false, family: selectedControllerFamily)
            default: return "Eje \(index) \(negative ? "−" : "+")"
            }
        case let .hat(index, direction):
            negative = direction == .negative
            switch index {
            case 0: return negative ? "Cruceta ←" : "Cruceta →"
            case 1: return negative ? "Cruceta ↑" : "Cruceta ↓"
            default: return "Cruceta \(index) \(negative ? "−" : "+")"
            }
        }
    }

    private func triggerName(left: Bool, family: ControllerFamily) -> String {
        switch family {
        case .xbox: left ? "LT" : "RT"
        case .playStation: left ? "L2" : "R2"
        case .nintendo: left ? "ZL" : "ZR"
        case .generic: left ? "L2" : "R2"
        }
    }

    private var selectedControllerFamily: ControllerFamily {
        guard let id = controllerMonitor.selectedDeviceID else { return .generic }
        return controllerMonitor.devices.first(where: { $0.id == id })?.family ?? .generic
    }

    private func buttonName(index: Int, family: ControllerFamily) -> String {
        let common: [Int: String] = [
            4: "Select/Share/−", 5: "Home", 6: "Start/Options/+",
            7: "L3", 8: "R3"
        ]
        if let name = common[index] { return name }
        switch family {
        case .xbox:
            return [0: "A", 1: "B", 2: "X", 3: "Y", 9: "LB", 10: "RB"][index] ?? "Botón \(index)"
        case .playStation:
            return [0: "✕", 1: "○", 2: "□", 3: "△", 9: "L1", 10: "R1"][index] ?? "Botón \(index)"
        case .nintendo:
            return [0: "B", 1: "A", 2: "Y", 3: "X", 9: "L", 10: "R"][index] ?? "Botón \(index)"
        case .generic:
            return [0: "A · ✕", 1: "B · ○", 2: "X · □", 3: "Y · △", 9: "LB · L1", 10: "RB · R1"][index]
                ?? "Botón \(index)"
        }
    }
}

private struct PendingControllerAssignment: Identifiable {
    let id = UUID()
    let target: ControllerBindingTarget
    let source: ControllerInputSource
    let conflicts: [ControllerBindingTarget]
}

private struct ControllerAxisEditorState: Identifiable {
    let action: GameInputAction
    let source: ControllerInputSource

    var id: String { "\(action.rawValue)|\(source.physicalIdentity)" }
}

private struct ControllerAxisEditor: View {
    @Environment(\.dismiss) private var dismiss
    let state: ControllerAxisEditorState
    let onSave: (Double, Double, Bool) -> Void
    @State private var deadZone: Double
    @State private var threshold: Double
    @State private var inverted: Bool

    init(
        state: ControllerAxisEditorState,
        onSave: @escaping (Double, Double, Bool) -> Void
    ) {
        self.state = state
        self.onSave = onSave
        if case let .axis(_, _, deadZone, threshold, inverted) = state.source {
            _deadZone = State(initialValue: deadZone)
            _threshold = State(initialValue: threshold)
            _inverted = State(initialValue: inverted)
        } else {
            _deadZone = State(initialValue: 0.2)
            _threshold = State(initialValue: 0.5)
            _inverted = State(initialValue: false)
        }
    }

    var body: some View {
        FGWindow(title: "Eje de «\(state.action.displayName)»") {
            FGSliderRow(title: "Zona muerta", value: $deadZone, range: 0...0.9, step: 0.05)
            FGRowDivider()
            FGSliderRow(title: "Umbral", value: $threshold, range: max(deadZone, 0.05)...1, step: 0.05)
            FGRowDivider()
            FGToggleRow(title: "Invertir la dirección", isOn: $inverted)
            HStack(spacing: 10) {
                Button("Cancelar") { dismiss() }
                    .buttonStyle(FGPixelButtonStyle(face: .paper, fullWidth: true))
                    .keyboardShortcut(.cancelAction)
                Button("Guardar") {
                    onSave(deadZone, max(threshold, deadZone), inverted)
                    dismiss()
                }
                .buttonStyle(FGPixelButtonStyle(face: .sun, fullWidth: true))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 12)
        }
        .environment(\.colorScheme, .light)
        .padding(20)
        .frame(width: 440)
        .background { FGHouseBackdrop() }
        .onChange(of: deadZone) { _, value in
            threshold = max(threshold, value)
        }
    }
}

private extension GameInputAction {
    var displayName: String {
        switch self {
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        case .rgssA: "A"
        case .rgssB: "B"
        case .rgssC: "C / aceptar"
        case .rgssX: "X"
        case .rgssY: "Y"
        case .rgssZ: "Z"
        case .rgssL: "L"
        case .rgssR: "R"
        case .accept: "Aceptar"
        case .cancel: "Cancelar"
        case .menu: "Menú"
        case .shift: "Shift"
        case .pageUp: "Página anterior"
        case .pageDown: "Página siguiente"
        }
    }
}

private extension SaveBackupKind {
    var displayName: String {
        switch self {
        case .automatic: "Automática"
        case .manual: "Manual"
        case .recovery: "Recuperación"
        case .imported: "Importada"
        case .experimentalTurboSafety: "Seguridad Turbo EXP"
        case .universalTurboSafety: "Seguridad Turbo universal"
        }
    }
}
