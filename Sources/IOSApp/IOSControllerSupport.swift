import Combine
import Foundation
import GameController
import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit

private extension IOSInputKey {
    init?(gameKeyboardKey key: GameKeyboardKey) {
        switch key {
        case .enter: self = .returnKey
        case .leftShift: self = .shift
        case .leftControl: self = .control
        case .leftAlt: self = .alt
        default:
            guard let value = IOSInputKey(rawValue: key.rawValue) else { return nil }
            self = value
        }
    }
}

struct IOSControllerDevice: Identifiable, Hashable {
    let id: String
    let profileGUID: String
    let name: String
    let family: ControllerFamily
}

enum IOSControllerHostActionPhase: Equatable, Sendable {
    case pressed
    case released
    case cancelled
}

struct IOSControllerHostActionLifecycle: Equatable, Sendable {
    private(set) var actionsRequiringCancellation: Set<HostControlAction> = []

    mutating func recordPress(
        _ action: HostControlAction
    ) -> IOSControllerHostActionPhase {
        actionsRequiringCancellation.insert(action)
        return .pressed
    }

    func recordRelease(
        _ action: HostControlAction
    ) -> IOSControllerHostActionPhase {
        assert(
            actionsRequiringCancellation.contains(action),
            "Una acción host sólo puede soltarse después de pulsarse."
        )
        return .released
    }

    mutating func takeActionsRequiringCancellation(
        including activeActions: Set<HostControlAction> = []
    ) -> Set<HostControlAction> {
        let actions = actionsRequiringCancellation.union(activeActions)
        actionsRequiringCancellation.removeAll()
        return actions
    }
}

/// Owns physical-controller input on iOS and translates the selected per-game
/// semantic profile into the same keyboard/scancode pipeline used by touch.
/// SDL controller events are disabled in the mobile engine build so a remapped
/// button cannot also leak its default SDL action into the game.
@MainActor
final class IOSGameControllerManager: ObservableObject {
    @Published private(set) var devices: [IOSControllerDevice] = []
    @Published private(set) var activeDeviceName: String?
    @Published private(set) var lastInputDescription: String?
    @Published private(set) var discoveryState: ControllerDiscoveryState = .idle
    @Published private(set) var captureTarget: ControllerBindingTarget?
    @Published private(set) var profile: ControllerProfile
    @Published private(set) var persistenceError: String?

    private let engine: EngineKind
    private let gameProfile: GameRuntimeRecipe?
    private let profileURL: URL
    private let controllersProvider: @MainActor () -> [GCController]
    private let applicationIsActiveProvider: @MainActor () -> Bool
    private let physicalValuesProvider:
        @MainActor (GCController) -> [ControllerInputSource: Double]
    private weak var router: IOSVirtualInputRouter?
    private var controllersByID: [String: GCController] = [:]
    private var selectedRuntimeID: String?
    private var activeTargets: Set<ControllerBindingTarget> = []
    private var hostActionLifecycle = IOSControllerHostActionLifecycle()
    private var hostActionsAwaitingNeutral: Set<HostControlAction> = []
    private var previousPhysicalPressed: Set<String> = []
    private var pollingTask: Task<Void, Never>?
    private var pollingID: UUID?
    private var discoveryTask: Task<Void, Never>?
    private var foregroundRevalidationTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var isGameplayPaused = false
    private var isOpeningExternalSettings = false
    private var chordStartedAt: ContinuousClock.Instant?
    private var chordTriggered = false
    private var isApplicationForeground: Bool
    private var isStopped = false

    var isPollingControllers: Bool { pollingTask != nil }

    /// The touch controls may only leave the screen for a controller that plays.
    /// One that is connected but not chosen sends nothing to the game.
    var hasControllerInUse: Bool { activeDeviceName != nil }

    var onSettingsChord: (() -> Void)?
    var onHostActionChanged:
        ((HostControlAction, IOSControllerHostActionPhase) -> Void)?

    init(
        gameID: UUID,
        engine: EngineKind,
        gameProfile: GameRuntimeRecipe? = nil,
        storageRootURL: URL? = nil,
        controllersProvider: (@MainActor () -> [GCController])? = nil,
        applicationIsActiveProvider: (@MainActor () -> Bool)? = nil,
        physicalValuesProvider:
            (@MainActor (GCController) -> [ControllerInputSource: Double])? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.engine = engine
        self.gameProfile = gameProfile
        self.controllersProvider = controllersProvider ?? { GCController.controllers() }
        let activeProvider = applicationIsActiveProvider ?? {
            UIApplication.shared.applicationState == .active
        }
        self.applicationIsActiveProvider = activeProvider
        self.physicalValuesProvider = physicalValuesProvider ?? Self.physicalValues
        isApplicationForeground = activeProvider()
        let root = storageRootURL ?? Self.defaultStorageRootURL()
        profileURL = root.appendingPathComponent(
            "\(gameID.uuidString.lowercased()).json",
            isDirectory: false
        )
        profile = Self.loadProfile(at: profileURL, engine: engine, gameProfile: gameProfile)

        notificationCenter.publisher(for: .GCControllerDidConnect)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // The controller takes over: no touch button stays switched on.
                self?.router?.releaseLatchedKeys()
                self?.reloadDevices(autoSelectNewlyConnected: true)
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: .GCControllerDidDisconnect)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.handleDisconnect() }
            .store(in: &cancellables)

        notificationCenter.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.resumeControllerWorkForForeground()
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pauseControllerWorkForBackground() }
            .store(in: &cancellables)

        reloadDevices()
        startPollingIfNeeded()
    }

    deinit {
        pollingTask?.cancel()
        discoveryTask?.cancel()
        foregroundRevalidationTask?.cancel()
    }

    func attach(to router: IOSVirtualInputRouter) {
        if self.router !== router {
            releaseAllActions()
            self.router = router
        }
        isStopped = false
        reloadDevices()
    }

    func detach() {
        stopPolling()
        router = nil
    }

    func stop() {
        isStopped = true
        stopPolling()
        discoveryTask?.cancel()
        discoveryTask = nil
        foregroundRevalidationTask?.cancel()
        foregroundRevalidationTask = nil
        GCController.stopWirelessControllerDiscovery()
        discoveryState = .cancelled
    }

    func setGameplayPaused(_ paused: Bool) {
        guard isGameplayPaused != paused else { return }
        isGameplayPaused = paused
        if paused {
            releaseAllActions()
            chordStartedAt = nil
            chordTriggered = false
        }
    }

    func discoverControllers() {
        guard !discoveryState.isActive else { return }
        discoveryState = .preparing
        discoveryTask?.cancel()
        reloadDevices()
        if let activeDeviceName {
            discoveryState = .connected(deviceName: activeDeviceName)
            return
        }
        discoveryState = .searching(startedAt: Date())
        GCController.startWirelessControllerDiscovery { [weak self] in
            Task { @MainActor in
                guard let self, self.discoveryState.isActive else { return }
                self.discoveryTask?.cancel()
                self.discoveryTask = nil
                self.reloadDevices(autoSelectNewlyConnected: true)
                if let name = self.activeDeviceName {
                    self.discoveryState = .connected(deviceName: name)
                } else {
                    self.discoveryState = .exhausted
                }
            }
        }
        discoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            GCController.stopWirelessControllerDiscovery()
            self?.reloadDevices(autoSelectNewlyConnected: true)
            if let name = self?.activeDeviceName {
                self?.discoveryState = .connected(deviceName: name)
            } else {
                self?.discoveryState = .exhausted
            }
            self?.discoveryTask = nil
        }
    }

    func cancelDiscovery() {
        guard discoveryState.isActive else { return }
        discoveryTask?.cancel()
        discoveryTask = nil
        GCController.stopWirelessControllerDiscovery()
        discoveryState = .cancelled
    }

    /// Opens the only Settings URL Apple documents for third-party apps. iOS
    /// does not expose a public Bluetooth picker or a Bluetooth deep link, so
    /// unpaired Xbox controllers must be linked by the system. The required
    /// preparation closure closes the Metal gate before UIKit starts leaving
    /// the app; controller discovery and polling restart only after foreground.
    func openSystemSettingsForControllerPairing(
        prepareForTransition: () -> Void
    ) {
        guard UIApplication.shared.applicationState == .active,
              !isOpeningExternalSettings
        else { return }
        prepareForTransition()
        pauseControllerWorkForBackground()
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            discoveryState = .error(message: "No se han podido abrir los Ajustes del sistema.")
            resumeControllerWorkForForeground()
            return
        }
        isOpeningExternalSettings = true
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            guard !opened else { return }
            Task { @MainActor [weak self] in
                self?.resumeControllerWorkForForeground()
                self?.discoveryState = .error(message: "No se han podido abrir los Ajustes del sistema.")
            }
        }
    }

    var isDiscovering: Bool { discoveryState.isActive }

    func selectDevice(runtimeID: String?) {
        releaseAllActions()
        resetPhysicalState()
        guard let runtimeID,
              let device = devices.first(where: { $0.id == runtimeID }) else {
            selectedRuntimeID = nil
            activeDeviceName = nil
            profile.selectedDeviceGUID = nil
            persistProfile()
            startPollingIfNeeded()
            return
        }
        selectedRuntimeID = runtimeID
        activeDeviceName = device.name
        profile.selectedDeviceGUID = device.profileGUID
        ensureDeviceOverride(for: device)
        persistProfile()
        startPollingIfNeeded()
    }

    func captureNextInput(for target: ControllerBindingTarget) {
        captureTarget = target
        previousPhysicalPressed = currentPhysicalPressed()
        releaseAllActions()
    }

    func captureNextInput(for action: GameInputAction) {
        captureNextInput(for: .action(action))
    }

    func cancelCapture() {
        captureTarget = nil
    }

    func clearBinding(for action: GameInputAction) {
        clearBinding(for: .action(action))
    }

    func clearBinding(for target: ControllerBindingTarget) {
        guard let guid = profile.selectedDeviceGUID else { return }
        let sources = profile.sources(for: target, deviceGUID: guid)
        for source in sources {
            profile.remove(source, from: target, deviceGUID: guid)
        }
        persistProfile()
    }

    func resetSelectedDeviceProfile() {
        guard let guid = profile.selectedDeviceGUID,
              let device = devices.first(where: { $0.profileGUID == guid }) else {
            return
        }
        profile.deviceOverrides.removeAll { $0.deviceGUID == guid }
        ensureDeviceOverride(for: device)
        persistProfile()
    }

    func sources(for action: GameInputAction) -> [ControllerInputSource] {
        sources(for: .action(action))
    }

    func sources(for target: ControllerBindingTarget) -> [ControllerInputSource] {
        profile.sources(for: target, deviceGUID: profile.selectedDeviceGUID)
    }

    func sourceDescription(_ source: ControllerInputSource) -> String {
        let family = devices.first {
            $0.profileGUID == profile.selectedDeviceGUID
        }?.family ?? .generic
        return Self.sourceDescription(source, family: family)
    }

    var selectedDevicePickerID: String {
        selectedRuntimeID ?? ""
    }

    var missingEssentialActions: Set<GameInputAction> {
        profile.missingEssentialActions(
            for: engine,
            deviceGUID: profile.selectedDeviceGUID
        )
    }

    static func key(for action: GameInputAction) -> IOSInputKey? {
        switch action {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .rgssA: .z
        case .rgssB: .escape
        case .rgssC: .returnKey
        case .rgssX: .a
        case .rgssY: .s
        case .rgssZ: .d
        case .rgssL: .q
        case .rgssR: .w
        case .accept: .returnKey
        case .cancel, .menu: .escape
        case .shift: .shift
        case .pageUp: .q
        case .pageDown: .w
        }
    }

    static func key(for target: ControllerBindingTarget) -> IOSInputKey? {
        switch target {
        case let .action(action): key(for: action)
        case let .key(key): IOSInputKey(gameKeyboardKey: key)
        case .host: nil
        }
    }

    /// GameMaker games read the keyboard directly: Z accepts and X cancels, Enter
    /// usually opens the menu, and Escape (often "quit") is never on a button.
    static func key(for action: GameInputAction, engine: EngineKind) -> IOSInputKey? {
        guard engine.runtimeKind == .gm8 else { return key(for: action) }
        switch action {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .rgssC, .accept: return .z
        case .rgssB, .cancel: return .x
        case .rgssA, .shift: return .c
        case .rgssX: return .v
        case .rgssY: return .space
        case .rgssZ, .menu: return .returnKey
        case .rgssL, .pageUp: return .a
        case .rgssR, .pageDown: return .s
        }
    }

    static func key(for target: ControllerBindingTarget, engine: EngineKind) -> IOSInputKey? {
        switch target {
        case let .action(action): key(for: action, engine: engine)
        case let .key(key): IOSInputKey(gameKeyboardKey: key)
        case .host: nil
        }
    }

    static func actionTitle(_ action: GameInputAction, engine: EngineKind) -> String {
        guard engine.runtimeKind == .gm8 else { return actionTitle(action) }
        switch action {
        case .rgssC, .accept: return "Aceptar (Z)"
        case .rgssB, .cancel: return "Cancelar (X)"
        case .rgssA, .shift: return "Tecla C"
        case .rgssX: return "Tecla V"
        case .rgssY: return "Espacio"
        case .rgssZ, .menu: return "Intro (menú)"
        case .rgssL, .pageUp: return "Tecla A"
        case .rgssR, .pageDown: return "Tecla S"
        case .up, .down, .left, .right: return actionTitle(action)
        }
    }

    static func actionTitle(_ action: GameInputAction) -> String {
        switch action {
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        case .rgssA: "Acción A"
        case .rgssB: "Atrás / B"
        case .rgssC: "Aceptar / C"
        case .rgssX: "Acción X"
        case .rgssY: "Acción Y"
        case .rgssZ: "Acción Z"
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

    private func reloadDevices(autoSelectNewlyConnected: Bool = false) {
        guard !isStopped else { return }
        let previousController = selectedRuntimeID.flatMap { controllersByID[$0] }
        var occurrences: [String: Int] = [:]
        var mapped: [String: GCController] = [:]
        var listed: [IOSControllerDevice] = []
        for controller in controllersProvider() {
            let name = controller.vendorName ?? controller.productCategory
            let guid = Self.modelIdentifier(name: name)
            let occurrence = occurrences[guid, default: 0]
            occurrences[guid] = occurrence + 1
            let runtimeID = "\(guid)#\(occurrence)"
            mapped[runtimeID] = controller
            listed.append(IOSControllerDevice(
                id: runtimeID,
                profileGUID: guid,
                name: name,
                family: Self.family(name: name)
            ))
        }
        controllersByID = mapped
        devices = listed

        let requestedGUID = profile.selectedDeviceGUID
        let selected = listed.first { $0.profileGUID == requestedGUID }
            ?? ((requestedGUID == nil || autoSelectNewlyConnected) ? listed.first : nil)
        let nextController = (selected?.id).flatMap { mapped[$0] }
        if selectedRuntimeID != selected?.id || previousController !== nextController {
            releaseAllActions()
            resetPhysicalState()
        }
        selectedRuntimeID = selected?.id
        activeDeviceName = selected?.name
        if (requestedGUID == nil || autoSelectNewlyConnected), let selected {
            profile.selectedDeviceGUID = selected.profileGUID
            ensureDeviceOverride(for: selected)
            persistProfile()
        }
        if autoSelectNewlyConnected, let selected {
            discoveryTask?.cancel()
            discoveryTask = nil
            GCController.stopWirelessControllerDiscovery()
            discoveryState = .connected(deviceName: selected.name)
        }
        startPollingIfNeeded()
    }

    private func handleDisconnect() {
        let requestedGUID = profile.selectedDeviceGUID
        releaseAllActions()
        resetPhysicalState()
        reloadDevices()
        if requestedGUID != nil, activeDeviceName == nil {
            discoveryState = .error(message: "El mando se ha desconectado. El teclado y los controles táctiles siguen disponibles.")
        }
    }

    private func revalidateAfterForeground() {
        let shouldAutoSelect = profile.selectedDeviceGUID == nil
        reloadDevices(autoSelectNewlyConnected: shouldAutoSelect)
        if let activeDeviceName {
            discoveryState = .connected(deviceName: activeDeviceName)
        }
        previousPhysicalPressed = currentPhysicalPressed()
        releaseAllActions()
    }

    private func scheduleForegroundRevalidation() {
        guard !isStopped, isApplicationForeground, applicationIsActiveProvider() else { return }
        foregroundRevalidationTask?.cancel()
        revalidateAfterForeground()
        foregroundRevalidationTask = Task { @MainActor [weak self] in
            // GameController can publish the newly paired Xbox pad a fraction
            // after UIApplication becomes active.  Two bounded retries avoid
            // requiring the user to close and reopen the controller menu.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.reloadDevices(autoSelectNewlyConnected: true)
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self.reloadDevices(autoSelectNewlyConnected: true)
            self.foregroundRevalidationTask = nil
        }
    }

    private func resumeControllerWorkForForeground() {
        isOpeningExternalSettings = false
        isApplicationForeground = applicationIsActiveProvider()
        scheduleForegroundRevalidation()
    }

    private var shouldPollControllers: Bool {
        guard !isStopped, isApplicationForeground, applicationIsActiveProvider(),
              !isOpeningExternalSettings, router != nil,
              let selectedRuntimeID else { return false }
        return controllersByID[selectedRuntimeID] != nil
    }

    private func startPollingIfNeeded() {
        guard shouldPollControllers else {
            stopPolling()
            return
        }
        guard pollingTask == nil else { return }
        let id = UUID()
        pollingID = id
        pollingTask = Task { @MainActor [weak self] in
            defer {
                if self?.pollingID == id {
                    self?.pollingTask = nil
                    self?.pollingID = nil
                }
            }
            while !Task.isCancelled {
                guard let self, self.pollingID == id else { return }
                guard self.shouldPollControllers else {
                    self.stopPolling()
                    return
                }
                self.poll()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func resetPhysicalState() {
        previousPhysicalPressed = []
        chordStartedAt = nil
        chordTriggered = false
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
        pollingID = nil
        releaseAllActions()
        resetPhysicalState()
    }

    private func pauseControllerWorkForBackground() {
        isApplicationForeground = false
        stopPolling()
        discoveryTask?.cancel()
        discoveryTask = nil
        foregroundRevalidationTask?.cancel()
        foregroundRevalidationTask = nil
        GCController.stopWirelessControllerDiscovery()
        if discoveryState.isActive {
            discoveryState = .cancelled
        }
    }

    private func poll() {
        guard let selectedRuntimeID,
              let controller = controllersByID[selectedRuntimeID] else {
            releaseAllActions()
            return
        }

        let physical = physicalValuesProvider(controller)
        let physicalByIdentity = Dictionary(
            physical.map { ($0.key.physicalIdentity, $0.value) },
            uniquingKeysWith: max
        )
        let pressedPhysical = Set(physical.filter { $0.value >= 0.5 }.map {
            $0.key.physicalIdentity
        })
        if let newestIdentity = pressedPhysical
            .subtracting(previousPhysicalPressed)
            .sorted()
            .first,
           let source = Self.source(for: newestIdentity) {
            lastInputDescription = sourceDescription(source)
            if let target = captureTarget,
               let guid = profile.selectedDeviceGUID {
                profile.assign(source, to: target, deviceGUID: guid)
                captureTarget = nil
                persistProfile()
            }
        }
        previousPhysicalPressed = pressedPhysical

        if isGameplayPaused || captureTarget != nil {
            releaseAllActions()
            return
        }

        let menuPressed = (physical[.button(index: 6)] ?? 0) >= 0.5
        let optionsPressed = (physical[.button(index: 4)] ?? 0) >= 0.5
        if menuPressed && optionsPressed {
            if chordStartedAt == nil { chordStartedAt = .now }
            if !chordTriggered,
               let chordStartedAt,
               chordStartedAt.duration(to: .now) >= .seconds(1) {
                chordTriggered = true
                releaseAllActions()
                onSettingsChord?()
            }
            return
        }
        chordStartedAt = nil
        chordTriggered = false

        var nextTargets: Set<ControllerBindingTarget> = []
        for binding in profile.bindings(for: profile.selectedDeviceGUID) {
            if binding.sources.contains(where: { source in
                let threshold: Double
                switch source {
                case .button, .hat:
                    threshold = 0.5
                case let .axis(_, _, deadZone, configuredThreshold, _):
                    threshold = max(deadZone, configuredThreshold)
                }
                return (physicalByIdentity[Self.effectivePhysicalIdentity(for: source)] ?? 0) >= threshold
            }) {
                nextTargets.insert(.action(binding.action))
            }
        }
        for binding in profile.keyBindings(for: profile.selectedDeviceGUID) {
            if binding.sources.contains(where: { source in
                let threshold: Double
                switch source {
                case .button, .hat:
                    threshold = 0.5
                case let .axis(_, _, deadZone, configuredThreshold, _):
                    threshold = max(deadZone, configuredThreshold)
                }
                return (physicalByIdentity[Self.effectivePhysicalIdentity(for: source)] ?? 0) >= threshold
            }) {
                nextTargets.insert(.key(binding.key))
            }
        }
        for binding in profile.hostBindings(for: profile.selectedDeviceGUID) {
            if binding.sources.contains(where: { source in
                let threshold: Double
                switch source {
                case .button, .hat:
                    threshold = 0.5
                case let .axis(_, _, deadZone, configuredThreshold, _):
                    threshold = max(deadZone, configuredThreshold)
                }
                return (
                    physicalByIdentity[
                        Self.effectivePhysicalIdentity(for: source)
                    ] ?? 0
                ) >= threshold
            }) {
                nextTargets.insert(.host(binding.action))
            }
        }
        let physicalHostActions = nextTargets.reduce(
            into: Set<HostControlAction>()
        ) { actions, target in
            if case let .host(action) = target { actions.insert(action) }
        }
        hostActionsAwaitingNeutral.formIntersection(physicalHostActions)
        nextTargets = Set(nextTargets.filter { target in
            guard case let .host(action) = target else { return true }
            return !hostActionsAwaitingNeutral.contains(action)
        })
        publish(targets: nextTargets)
    }

    private func publish(targets nextTargets: Set<ControllerBindingTarget>) {
        guard let router else {
            cancelHostActions()
            activeTargets = []
            return
        }
        for target in activeTargets.subtracting(nextTargets) {
            switch target {
            case let .host(action):
                onHostActionChanged?(
                    action,
                    hostActionLifecycle.recordRelease(action)
                )
            case .action, .key:
                guard let key = Self.key(for: target, engine: engine) else { continue }
                router.setPressed(
                    false,
                    key: key,
                    sourceID: sourceID(for: target)
                )
            }
        }
        for target in nextTargets.subtracting(activeTargets) {
            switch target {
            case let .host(action):
                onHostActionChanged?(
                    action,
                    hostActionLifecycle.recordPress(action)
                )
            case .action, .key:
                guard let key = Self.key(for: target, engine: engine) else { continue }
                router.setPressed(
                    true,
                    key: key,
                    sourceID: sourceID(for: target)
                )
            }
        }
        activeTargets = nextTargets
    }

    private func releaseAllActions() {
        guard let router else {
            cancelHostActions()
            activeTargets = []
            return
        }
        for target in activeTargets {
            if case .host = target {
                continue
            } else if let key = Self.key(for: target, engine: engine) {
                router.setPressed(false, key: key, sourceID: sourceID(for: target))
            }
        }
        cancelHostActions()
        activeTargets = []
    }

    private func cancelHostActions() {
        let activeHostActions = activeTargets.reduce(
            into: Set<HostControlAction>()
        ) { actions, target in
            guard case let .host(action) = target else { return }
            actions.insert(action)
        }
        // A cancelled host toggle/hold must not restart merely because its
        // physical button remained down through a lifecycle boundary. Game
        // movement/buttons keep their existing held-input behavior.
        hostActionsAwaitingNeutral.formUnion(activeHostActions)
        let actions = hostActionLifecycle.takeActionsRequiringCancellation(
            including: activeHostActions
        )
        for action in actions.sorted(by: { $0.rawValue < $1.rawValue }) {
            onHostActionChanged?(action, .cancelled)
        }
    }

    private func sourceID(for target: ControllerBindingTarget) -> String {
        "ios-controller-\(target.id)"
    }

    private func currentPhysicalPressed() -> Set<String> {
        guard let selectedRuntimeID,
              let controller = controllersByID[selectedRuntimeID] else { return [] }
        return Set(physicalValuesProvider(controller)
            .filter { $0.value >= 0.5 }
            .map { $0.key.physicalIdentity })
    }

    private func ensureDeviceOverride(for device: IOSControllerDevice) {
        guard !profile.deviceOverrides.contains(where: {
            $0.deviceGUID == device.profileGUID
        }) else { return }
        profile.deviceOverrides.append(ControllerDeviceOverride(
            deviceGUID: device.profileGUID,
            modelName: device.name,
            family: device.family,
            bindings: profile.baseBindings,
            keyBindings: profile.baseKeyBindings,
            hostBindings: profile.baseHostBindings
        ))
    }

    private func persistProfile() {
        do {
            try FileManager.default.createDirectory(
                at: profileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(profile).write(to: profileURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }

    private static func defaultStorageRootURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ControllerProfiles", isDirectory: true)
    }

    private static func loadProfile(
        at url: URL,
        engine: EngineKind,
        gameProfile: GameRuntimeRecipe?
    ) -> ControllerProfile {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ControllerProfile.self, from: data),
              decoded.schemaVersion == ControllerProfile.schemaVersion,
              !decoded.baseBindings.isEmpty else {
            return addingDefaultFastForward(
                to: .default(for: engine, gameProfile: gameProfile?.knownProfile)
            )
        }
        return addingDefaultFastForward(
            to: decoded.applyingRecommendedPreset(for: gameProfile?.knownProfile)
        )
    }

    /// The right trigger (R2) fast-forwards every game. It is an app action,
    /// so the game never sees that button.
    static let defaultFastForwardSource = ControllerInputSource.axis(
        index: 5,
        direction: .positive,
        deadZone: 0.2,
        threshold: 0.5,
        inverted: false
    )

    /// Adds R2 to fast-forward where the player has never set that action
    /// (a cleared choice is kept) and where R2 does nothing else.
    static func addingDefaultFastForward(
        to profile: ControllerProfile
    ) -> ControllerProfile {
        func withDefault(
            _ hostBindings: [ControllerHostBinding],
            bindings: [ControllerActionBinding],
            keyBindings: [ControllerKeyBinding]
        ) -> [ControllerHostBinding] {
            guard !hostBindings.contains(where: { $0.action == .appTurbo })
            else { return hostBindings }
            let usedSources = Set((
                bindings.flatMap(\.sources) +
                    keyBindings.flatMap(\.sources) +
                    hostBindings.flatMap(\.sources)
            ).map(\.physicalIdentity))
            guard !usedSources.contains(
                defaultFastForwardSource.physicalIdentity
            ) else { return hostBindings }
            return hostBindings + [ControllerHostBinding(
                action: .appTurbo,
                sources: [defaultFastForwardSource]
            )]
        }
        var result = profile
        result.baseHostBindings = withDefault(
            result.baseHostBindings,
            bindings: result.baseBindings,
            keyBindings: result.baseKeyBindings
        )
        for index in result.deviceOverrides.indices {
            let device = result.deviceOverrides[index]
            result.deviceOverrides[index].hostBindings = withDefault(
                device.hostBindings,
                bindings: device.bindings,
                keyBindings: device.keyBindings
            )
        }
        return result
    }

    private static func physicalValues(
        for controller: GCController
    ) -> [ControllerInputSource: Double] {
        var values: [ControllerInputSource: Double] = [:]
        func button(_ index: Int, _ value: Float) {
            values[.button(index: index)] = Double(value)
        }
        func axis(_ index: Int, _ negative: Float, _ positive: Float) {
            values[.axis(
                index: index,
                direction: .negative,
                deadZone: 0.2,
                threshold: 0.5,
                inverted: false
            )] = Double(max(0, negative))
            values[.axis(
                index: index,
                direction: .positive,
                deadZone: 0.2,
                threshold: 0.5,
                inverted: false
            )] = Double(max(0, positive))
        }

        if let pad = controller.extendedGamepad {
            button(0, pad.buttonA.value)
            button(1, pad.buttonB.value)
            button(2, pad.buttonX.value)
            button(3, pad.buttonY.value)
            button(4, pad.buttonOptions?.value ?? 0)
            button(6, pad.buttonMenu.value)
            button(7, pad.leftThumbstickButton?.value ?? 0)
            button(8, pad.rightThumbstickButton?.value ?? 0)
            button(9, pad.leftShoulder.value)
            button(10, pad.rightShoulder.value)
            axis(0, -pad.leftThumbstick.xAxis.value, pad.leftThumbstick.xAxis.value)
            axis(1, pad.leftThumbstick.yAxis.value, -pad.leftThumbstick.yAxis.value)
            axis(2, -pad.rightThumbstick.xAxis.value, pad.rightThumbstick.xAxis.value)
            axis(3, pad.rightThumbstick.yAxis.value, -pad.rightThumbstick.yAxis.value)
            axis(4, 0, pad.leftTrigger.value)
            axis(5, 0, pad.rightTrigger.value)
            values[.hat(index: 0, direction: .negative)] = pad.dpad.left.isPressed ? 1 : 0
            values[.hat(index: 0, direction: .positive)] = pad.dpad.right.isPressed ? 1 : 0
            values[.hat(index: 1, direction: .negative)] = pad.dpad.up.isPressed ? 1 : 0
            values[.hat(index: 1, direction: .positive)] = pad.dpad.down.isPressed ? 1 : 0
        } else if let physical = nonExtendedGamepadValues(for: controller.physicalInputProfile) {
            return physical
        } else if let pad = controller.microGamepad {
            button(0, pad.buttonA.value)
            button(2, pad.buttonX.value)
            button(6, pad.buttonMenu.value)
            values[.hat(index: 0, direction: .negative)] = pad.dpad.left.isPressed ? 1 : 0
            values[.hat(index: 0, direction: .positive)] = pad.dpad.right.isPressed ? 1 : 0
            values[.hat(index: 1, direction: .negative)] = pad.dpad.up.isPressed ? 1 : 0
            values[.hat(index: 1, direction: .positive)] = pad.dpad.down.isPressed ? 1 : 0
        }
        return values
    }

    /// Stickless gamepads can expose all of their buttons in the physical
    /// profile without providing an extended profile. Read these before the
    /// limited micro profile, but keep the existing Siri Remote behavior.
    private static func nonExtendedGamepadValues(
        for profile: GCPhysicalInputProfile
    ) -> [ControllerInputSource: Double]? {
        let buttons = profile.buttons
        let pads = profile.dpads
        var dpad = pads[GCInputDirectionPad]
        if #available(iOS 17.4, *), dpad == nil {
            dpad = pads[GCInputDirectionalDpad]
        }

        return nonExtendedGamepadValues(
            buttonValue: { buttons[$0]?.value },
            directionPad: dpad.map {
                (left: $0.left.isPressed, right: $0.right.isPressed,
                 up: $0.up.isPressed, down: $0.down.isPressed)
            },
            leftStick: pads[GCInputLeftThumbstick].map {
                (x: $0.xAxis.value, y: $0.yAxis.value)
            },
            rightStick: pads[GCInputRightThumbstick].map {
                (x: $0.xAxis.value, y: $0.yAxis.value)
            }
        )
    }

    // Preserve the physical identities used by the extended profile and saved
    // bindings. Optional controls are absent rather than given synthetic IDs.
    static func nonExtendedGamepadValues(
        buttonValue: (String) -> Float?,
        directionPad: (left: Bool, right: Bool, up: Bool, down: Bool)?,
        leftStick: (x: Float, y: Float)? = nil,
        rightStick: (x: Float, y: Float)? = nil
    ) -> [ControllerInputSource: Double]? {
        // A/B + D-pad distinguishes a gamepad from a micro-only Siri Remote.
        guard buttonValue(GCInputButtonA) != nil,
              buttonValue(GCInputButtonB) != nil,
              let directionPad else { return nil }

        var values: [ControllerInputSource: Double] = [:]
        let buttonIndices: [(String, Int)] = [
            (GCInputButtonA, 0), (GCInputButtonB, 1),
            (GCInputButtonX, 2), (GCInputButtonY, 3),
            (GCInputButtonOptions, 4), (GCInputButtonMenu, 6),
            (GCInputLeftThumbstickButton, 7), (GCInputRightThumbstickButton, 8),
            (GCInputLeftShoulder, 9), (GCInputRightShoulder, 10)
        ]
        for (name, index) in buttonIndices {
            if let value = buttonValue(name) {
                values[.button(index: index)] = Double(value)
            }
        }

        func axis(_ index: Int, _ negative: Float, _ positive: Float) {
            for (direction, value) in [
                (ControllerAxisDirection.negative, negative), (.positive, positive)
            ] {
                values[.axis(
                    index: index,
                    direction: direction,
                    deadZone: 0.2,
                    threshold: 0.5,
                    inverted: false
                )] = Double(max(0, value))
            }
        }
        if let leftStick {
            axis(0, -leftStick.x, leftStick.x)
            axis(1, leftStick.y, -leftStick.y)
        }
        if let rightStick {
            axis(2, -rightStick.x, rightStick.x)
            axis(3, rightStick.y, -rightStick.y)
        }
        if let leftTrigger = buttonValue(GCInputLeftTrigger) {
            axis(4, 0, leftTrigger)
        }
        if let rightTrigger = buttonValue(GCInputRightTrigger) {
            axis(5, 0, rightTrigger)
        }
        values[.hat(index: 0, direction: .negative)] = directionPad.left ? 1 : 0
        values[.hat(index: 0, direction: .positive)] = directionPad.right ? 1 : 0
        values[.hat(index: 1, direction: .negative)] = directionPad.up ? 1 : 0
        values[.hat(index: 1, direction: .positive)] = directionPad.down ? 1 : 0
        return values
    }

    private static func source(for identity: String) -> ControllerInputSource? {
        let parts = identity.split(separator: ":").map(String.init)
        guard parts.count >= 2, let index = Int(parts[1]) else { return nil }
        switch parts[0] {
        case "button":
            return .button(index: index)
        case "axis" where parts.count == 3:
            guard let direction = ControllerAxisDirection(rawValue: parts[2]) else {
                return nil
            }
            return .axis(
                index: index,
                direction: direction,
                deadZone: 0.2,
                threshold: 0.5,
                inverted: false
            )
        case "hat" where parts.count == 3:
            guard let direction = ControllerAxisDirection(rawValue: parts[2]) else {
                return nil
            }
            return .hat(index: index, direction: direction)
        default:
            return nil
        }
    }

    /// Thresholds and inversion belong to the saved binding, not to the
    /// instantaneous GameController snapshot. Compare by physical identity so
    /// customized dead zones continue to match the same stick direction.
    private static func effectivePhysicalIdentity(for source: ControllerInputSource) -> String {
        guard case let .axis(index, direction, _, _, inverted) = source,
              inverted else {
            return source.physicalIdentity
        }
        let effectiveDirection: ControllerAxisDirection = direction == .negative ? .positive : .negative
        return "axis:\(index):\(effectiveDirection.rawValue)"
    }

    private static func modelIdentifier(name: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in name.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "model-%016llx", hash)
    }

    private static func family(name: String) -> ControllerFamily {
        let lower = name.lowercased()
        if lower.contains("xbox") { return .xbox }
        if lower.contains("dualshock") || lower.contains("dualsense") ||
            lower.contains("playstation") {
            return .playStation
        }
        if lower.contains("switch") || lower.contains("nintendo") ||
            lower.contains("joy-con") {
            return .nintendo
        }
        return .generic
    }

    private static func sourceDescription(
        _ source: ControllerInputSource,
        family: ControllerFamily
    ) -> String {
        switch source {
        case let .button(index):
            let names: [Int: String]
            switch family {
            case .xbox:
                names = [0: "A", 1: "B", 2: "X", 3: "Y", 4: "View", 6: "Menú", 7: "L3", 8: "R3", 9: "LB", 10: "RB"]
            case .playStation:
                names = [0: "Cruz", 1: "Círculo", 2: "Cuadrado", 3: "Triángulo", 4: "Crear", 6: "Options", 7: "L3", 8: "R3", 9: "L1", 10: "R1"]
            case .nintendo:
                names = [0: "B", 1: "A", 2: "Y", 3: "X", 4: "−", 6: "+", 7: "Stick L", 8: "Stick R", 9: "L", 10: "R"]
            case .generic:
                names = [:]
            }
            return names[index] ?? "Botón \(index)"
        case let .axis(index, direction, _, _, _):
            if direction == .positive, index == 4 || index == 5 {
                let isRight = index == 5
                switch family {
                case .xbox: return isRight ? "RT" : "LT"
                case .playStation: return isRight ? "R2" : "L2"
                case .nintendo: return isRight ? "ZR" : "ZL"
                case .generic: return isRight ? "Gatillo derecho" : "Gatillo izquierdo"
                }
            }
            let sign = direction == .negative ? "−" : "+"
            return "Eje \(index) \(sign)"
        case let .hat(index, direction):
            let labels: [String]
            if index == 0 {
                labels = direction == .negative ? ["Cruceta izquierda"] : ["Cruceta derecha"]
            } else {
                labels = direction == .negative ? ["Cruceta arriba"] : ["Cruceta abajo"]
            }
            return labels[0]
        }
    }
}

struct IOSControllerConfigurationView: View {
    let engine: EngineKind
    @ObservedObject var manager: IOSGameControllerManager
    @State private var keyQuery = ""

    var body: some View {
        Form {
            if let name = manager.activeDeviceName {
                Section("Mando activo") {
                    LabeledContent("Modelo", value: name)
                    if let input = manager.lastInputDescription {
                        LabeledContent("Última entrada", value: input)
                    }
                }
            }

            Section("Acciones de FGplay") {
                bindingRow(
                    title: Self.fastForwardTitle,
                    target: .host(.appTurbo)
                )
                Text(
                    "Acelera el juego. Funciona igual que el botón de avance rápido en pantalla y el juego no recibe esta tecla."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Acciones del juego") {
                ForEach(GameInputAction.actions(for: engine)) { action in
                    bindingRow(
                        title: IOSGameControllerManager.actionTitle(action, engine: engine),
                        target: .action(action)
                    )
                }
            }

            Section {
                TextField("Buscar S, Shift, F1, Tab…", text: $keyQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                ForEach(GameKeyboardKey.Category.allCases) { category in
                    let keys = visibleKeys(in: category)
                    if !keys.isEmpty {
                        DisclosureGroup(categoryTitle(category)) {
                            ForEach(keys) { key in
                                bindingRow(title: key.displayName, target: .key(key))
                            }
                        }
                    }
                }
            } header: {
                Text("Teclas directas")
            } footer: {
                Text("Incluye letras, números, S, D, Shift, Q, W, Tab, M, F1–F12, navegación, puntuación y teclado numérico. Una entrada física se mueve desde su asignación anterior para evitar pulsaciones dobles.")
            }

            if !manager.missingEssentialActions.isEmpty {
                Section {
                    Text("Faltan acciones esenciales: " + manager.missingEssentialActions
                        .map(IOSGameControllerManager.actionTitle)
                        .sorted()
                        .joined(separator: ", "))
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button("Restaurar perfil de este mando", role: .destructive) {
                    manager.resetSelectedDeviceProfile()
                }
            }
        }
        .navigationTitle("Configurar mando")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if let target = manager.captureTarget {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Pulsa la entrada para\n\(targetTitle(target))")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Button("Cancelar") { manager.cancelCapture() }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                .shadow(radius: 16)
            }
        }
        .onDisappear { manager.cancelCapture() }
    }

    private func bindingDescription(for action: GameInputAction) -> String {
        bindingDescription(for: .action(action))
    }

    private func bindingDescription(for target: ControllerBindingTarget) -> String {
        let sources = manager.sources(for: target)
        guard !sources.isEmpty else { return "Sin asignar" }
        return sources.map(manager.sourceDescription).joined(separator: " + ")
    }

    @ViewBuilder
    private func bindingRow(title: String, target: ControllerBindingTarget) -> some View {
        Button {
            manager.captureNextInput(for: target)
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(bindingDescription(for: target))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Quitar asignación", role: .destructive) {
                manager.clearBinding(for: target)
            }
        }
    }

    private func visibleKeys(in category: GameKeyboardKey.Category) -> [GameKeyboardKey] {
        let candidates = GameKeyboardKey.allCases.filter { $0.category == category }
        let normalized = keyQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return candidates }
        return candidates.filter {
            $0.rawValue.lowercased().contains(normalized) ||
                $0.displayName.lowercased().contains(normalized)
        }
    }

    private func targetTitle(_ target: ControllerBindingTarget) -> String {
        switch target {
        case let .action(action): IOSGameControllerManager.actionTitle(action, engine: engine)
        case let .key(key): key.displayName
        case .host(.appTurbo): Self.fastForwardTitle
        }
    }

    private static let fastForwardTitle = "Avance rápido"

    private func categoryTitle(_ category: GameKeyboardKey.Category) -> String {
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
}

/// Progress of the in-app controller search, shared by the game settings sheets.
struct IOSControllerDiscoveryStatusView: View {
    let state: ControllerDiscoveryState

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .preparing:
            Label("Preparando búsqueda…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        case .searching:
            Label("Buscando durante un máximo de 60 segundos…", systemImage: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.blue)
        case let .connected(deviceName):
            Label("Conectado: \(deviceName)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .cancelled:
            Label("Búsqueda cancelada", systemImage: "xmark.circle")
                .foregroundStyle(.secondary)
        case .exhausted:
            Label("No se encontró ningún mando compatible con el emparejamiento dentro de la app. Para Xbox, usa Ajustes > Bluetooth y vuelve: se seleccionará automáticamente.", systemImage: "exclamationmark.circle")
                .foregroundStyle(.orange)
        case let .error(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}
