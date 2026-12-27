import AppKit
import Combine
import CompatibilityKit
import Foundation
import GameController
import RGSSRuntimeKit

@MainActor
final class ControllerConfigurationMonitor: ObservableObject {
    struct Device: Identifiable, Hashable {
        let id: String
        let profileGUID: String
        let name: String
        let family: ControllerFamily
    }

    @Published private(set) var devices: [Device] = []
    private(set) var liveSources: [ControllerInputSource: Double] = [:]
    @Published private(set) var lastSource: ControllerInputSource?
    @Published private(set) var discoveryState: ControllerDiscoveryState = .idle
    @Published var selectedDeviceID: String? {
        didSet {
            guard selectedDeviceID != oldValue else { return }
            releaseAllInputs()
            updatePollingState()
        }
    }

    private var controllersByID: [String: GCController] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var runtimeCancellable: AnyCancellable?
    private weak var runtimeSession: RGSSLaunchSession?
    private var pollingTask: Task<Void, Never>?
    private var discoveryTask: Task<Void, Never>?
    private var captureHandler: ((ControllerInputSource) -> Void)?
    private var previousPressed: Set<String> = []
    private var liveTestingEnabled = false
    /// GameMaker games can use Start and Select for their own keys.
    var reportsMenuButtons = false

    init() {
        NotificationCenter.default.publisher(for: .GCControllerDidConnect)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadDevices(autoSelect: true) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.handleDisconnect() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadDevices(autoSelect: false) }
            .store(in: &cancellables)
        reloadDevices()
    }

    deinit {
        pollingTask?.cancel()
        discoveryTask?.cancel()
        GCController.stopWirelessControllerDiscovery()
    }

    var isDiscovering: Bool { discoveryState.isActive }

    func setLiveTestingEnabled(_ enabled: Bool) {
        guard liveTestingEnabled != enabled else { return }
        liveTestingEnabled = enabled
        updatePollingState()

        if enabled,
           runtimeSession == nil,
           devices.isEmpty,
           case .idle = discoveryState {
            discoverControllers()
        } else if !enabled {
            if discoveryState.isActive {
                stopDiscovery(resultingState: .idle)
            }
            releaseAllInputs()
        }
    }

    func discoverControllers() {
        guard runtimeSession == nil, !discoveryState.isActive else { return }
        discoveryState = .preparing
        reloadDevices(autoSelect: false)
        if let selectedDeviceID,
           let device = devices.first(where: { $0.id == selectedDeviceID }) {
            discoveryState = .connected(deviceName: device.name)
            return
        }
        discoveryState = .searching(startedAt: Date())
        GCController.startWirelessControllerDiscovery { [weak self] in
            Task { @MainActor in
                guard let self, self.discoveryState.isActive else { return }
                self.discoveryTask?.cancel()
                self.discoveryTask = nil
                self.reloadDevices(autoSelect: true)
                self.finishDiscoveryState()
            }
        }
        discoveryTask?.cancel()
        discoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, let self else { return }
            GCController.stopWirelessControllerDiscovery()
            self.reloadDevices(autoSelect: true)
            self.finishDiscoveryState()
            self.discoveryTask = nil
        }
    }

    func cancelDiscovery() {
        guard discoveryState.isActive else { return }
        stopDiscovery(resultingState: .cancelled)
    }

    private func stopDiscovery(resultingState: ControllerDiscoveryState) {
        discoveryTask?.cancel()
        discoveryTask = nil
        GCController.stopWirelessControllerDiscovery()
        discoveryState = resultingState
    }

    func captureNextInput(_ handler: @escaping (ControllerInputSource) -> Void) {
        captureHandler = handler
        previousPressed = Set(liveSources.filter { $0.value >= 0.5 }.map { $0.key.physicalIdentity })
    }

    func cancelCapture() {
        captureHandler = nil
    }

    func releaseAllInputs() {
        liveSources = [:]
        previousPressed = []
        if lastSource != nil {
            lastSource = nil
        }
    }

    /// Uses helper-originated SDL snapshots while an RGSS game is running.
    /// Offline configuration and MV/MZ continue to use GameController.
    func attachRuntimeSession(_ session: RGSSLaunchSession?) {
        if runtimeSession === session { return }
        runtimeCancellable?.cancel()
        runtimeCancellable = nil
        runtimeSession = session
        if session != nil, discoveryState.isActive {
            stopDiscovery(resultingState: .idle)
        }
        updatePollingState()
        releaseAllInputs()
        guard let session else {
            reloadDevices()
            return
        }
        controllersByID = [:]
        devices = []
        selectedDeviceID = nil
        runtimeCancellable = session.$lastControlEvent
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] message in
                self?.consumeRuntimeMessage(message)
            }
        if let message = session.lastControlEvent {
            consumeRuntimeMessage(message)
        }
        _ = session.sendControl(.requestDiagnostics)
    }

    private func reloadDevices(autoSelect: Bool = false) {
        guard runtimeSession == nil else { return }
        var nextControllers: [String: GCController] = [:]
        var nextDevices: [Device] = []
        var occurrences: [String: Int] = [:]
        for controller in GCController.controllers() {
            let name = controller.vendorName ?? controller.productCategory
            let profileGUID = Self.stableModelID(name: name)
            let occurrence = occurrences[profileGUID, default: 0]
            occurrences[profileGUID] = occurrence + 1
            let runtimeID = "\(profileGUID)#\(occurrence)"
            nextControllers[runtimeID] = controller
            nextDevices.append(Device(
                id: runtimeID,
                profileGUID: profileGUID,
                name: name,
                family: Self.family(name: name)
            ))
        }
        controllersByID = nextControllers
        devices = nextDevices
        if let selectedDeviceID, nextControllers[selectedDeviceID] == nil {
            self.selectedDeviceID = nil
        }
        if self.selectedDeviceID == nil {
            self.selectedDeviceID = devices.first?.id
        }
        if autoSelect, let device = devices.first {
            selectedDeviceID = device.id
            discoveryTask?.cancel()
            discoveryTask = nil
            GCController.stopWirelessControllerDiscovery()
            discoveryState = .connected(deviceName: device.name)
        }
    }

    private func finishDiscoveryState() {
        if let selectedDeviceID,
           let device = devices.first(where: { $0.id == selectedDeviceID }) {
            discoveryState = .connected(deviceName: device.name)
        } else {
            discoveryState = .exhausted
        }
    }

    private func handleDisconnect() {
        releaseAllInputs()
        reloadDevices(autoSelect: false)
        if selectedDeviceID == nil {
            discoveryState = .error(message: "El mando se ha desconectado; el teclado sigue activo.")
        }
    }

    func poll() {
        guard runtimeSession == nil else { return }
        guard let selectedDeviceID,
              let controller = controllersByID[selectedDeviceID],
              let pad = controller.extendedGamepad else {
            releaseAllInputs()
            return
        }
        publish(Self.sources(of: pad, includingMenuButtons: reportsMenuButtons))
    }

    /// Everything pressed on a controller, by the numbers controller profiles
    /// use. Start and Select belong to the pause menu in RPG Maker games, whose
    /// engine never gives them to the game.
    static func sources(
        of pad: GCExtendedGamepad, includingMenuButtons: Bool
    ) -> [ControllerInputSource: Double] {
        var values: [ControllerInputSource: Double] = [:]
        func button(_ index: Int, _ value: Float) {
            if value > 0.05 { values[.button(index: index)] = Double(value) }
        }
        button(0, pad.buttonA.value)
        button(1, pad.buttonB.value)
        button(2, pad.buttonX.value)
        button(3, pad.buttonY.value)
        button(9, pad.leftShoulder.value)
        button(10, pad.rightShoulder.value)
        if includingMenuButtons {
            button(4, pad.buttonOptions?.value ?? 0)
            button(6, pad.buttonMenu.value)
        }
        button(7, pad.leftThumbstickButton?.value ?? 0)
        button(8, pad.rightThumbstickButton?.value ?? 0)
        axis(index: 0, value: pad.leftThumbstick.xAxis.value, into: &values)
        axis(index: 1, value: -pad.leftThumbstick.yAxis.value, into: &values)
        axis(index: 2, value: pad.rightThumbstick.xAxis.value, into: &values)
        axis(index: 3, value: -pad.rightThumbstick.yAxis.value, into: &values)
        axis(index: 4, value: pad.leftTrigger.value, into: &values)
        axis(index: 5, value: pad.rightTrigger.value, into: &values)
        if pad.dpad.left.isPressed { values[.hat(index: 0, direction: .negative)] = 1 }
        if pad.dpad.right.isPressed { values[.hat(index: 0, direction: .positive)] = 1 }
        if pad.dpad.up.isPressed { values[.hat(index: 1, direction: .negative)] = 1 }
        if pad.dpad.down.isPressed { values[.hat(index: 1, direction: .positive)] = 1 }
        return values
    }

    func publish(_ values: [ControllerInputSource: Double]) {
        guard values != liveSources else { return }
        liveSources = values
        let pressed = Set(values.filter { $0.value >= 0.5 }.map { $0.key.physicalIdentity })
        if let newSource = values
            .filter({ $0.value >= 0.5 && !previousPressed.contains($0.key.physicalIdentity) })
            .max(by: { $0.value < $1.value })?.key {
            if lastSource != newSource {
                lastSource = newSource
            }
            if let captureHandler {
                self.captureHandler = nil
                captureHandler(newSource)
            }
        }
        previousPressed = pressed
    }

    private func updatePollingState() {
        pollingTask?.cancel()
        pollingTask = nil
        guard liveTestingEnabled,
              runtimeSession == nil,
              selectedDeviceID != nil else { return }

        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func consumeRuntimeMessage(_ message: RuntimeControlMessage) {
        switch message.type {
        case .controllerInventory:
            guard case let .array(rawDevices)? = message.payload["devices"] else { return }
            let requestedProfileID: String?
            if case .bool(true)? = message.payload["usedFallback"],
               case let .string(requestedID)? = message.payload["requestedID"],
               !requestedID.isEmpty {
                requestedProfileID = requestedID
            } else {
                requestedProfileID = nil
            }
            let parsed: [(device: Device, active: Bool)] = rawDevices.compactMap { value in
                guard case let .object(fields) = value,
                      case let .string(id)? = fields["id"],
                      case let .string(name)? = fields["name"] else { return nil }
                let active: Bool
                if case let .bool(value)? = fields["active"] { active = value }
                else { active = false }
                return (
                    Device(
                        id: id,
                        // The live SDL instance keeps its own ID for routing,
                        // while the profile retains the GameController ID used
                        // by the launcher when mkxp-z reconciled a name alias.
                        profileGUID: active ? (requestedProfileID ?? id) : id,
                        name: name,
                        family: Self.family(name: name)
                    ),
                    active
                )
            }
            devices = parsed.map(\.device)
            selectedDeviceID = parsed.first(where: { $0.active })?.device.id
                ?? devices.first?.id
        case .controllerCapture:
            guard liveTestingEnabled || captureHandler != nil else { return }
            guard let encodedSource = message.payload["source"],
                  let source = Self.decodeSource(encodedSource) else { return }
            let value: Double
            if case let .number(number)? = message.payload["value"] { value = number }
            else { value = 0 }
            var next = liveSources
            if value > 0.05 {
                next[source] = value
            } else {
                next.removeValue(forKey: source)
            }
            publish(next)
        default:
            break
        }
    }

    private static func decodeSource(_ value: RuntimeControlJSONValue) -> ControllerInputSource? {
        guard case let .object(source) = value else { return nil }
        if case let .object(button)? = source["button"],
           case let .number(index)? = button["index"] {
            return .button(index: Int(index))
        }
        if case let .object(hat)? = source["hat"],
           case let .number(index)? = hat["index"],
           case let .string(direction)? = hat["direction"],
           let parsedDirection = ControllerAxisDirection(rawValue: direction) {
            return .hat(index: Int(index), direction: parsedDirection)
        }
        if case let .object(axis)? = source["axis"],
           case let .number(index)? = axis["index"],
           case let .string(direction)? = axis["direction"],
           let parsedDirection = ControllerAxisDirection(rawValue: direction) {
            let deadZone: Double
            let threshold: Double
            let inverted: Bool
            if case let .number(value)? = axis["deadZone"] { deadZone = value }
            else { deadZone = 0.2 }
            if case let .number(value)? = axis["threshold"] { threshold = value }
            else { threshold = 0.5 }
            if case let .bool(value)? = axis["inverted"] { inverted = value }
            else { inverted = false }
            return .axis(
                index: Int(index),
                direction: parsedDirection,
                deadZone: deadZone,
                threshold: threshold,
                inverted: inverted
            )
        }
        return nil
    }

    private static func axis(
        index: Int,
        value: Float,
        into values: inout [ControllerInputSource: Double]
    ) {
        guard abs(value) > 0.05 else { return }
        let direction: ControllerAxisDirection = value < 0 ? .negative : .positive
        values[.axis(
            index: index,
            direction: direction,
            deadZone: 0.2,
            threshold: 0.5,
            inverted: false
        )] = Double(abs(value))
    }

    static func stableModelID(name: String) -> String {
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
        if lower.contains("dualshock") || lower.contains("dualsense") || lower.contains("playstation") {
            return .playStation
        }
        if lower.contains("switch") || lower.contains("nintendo") || lower.contains("joy-con") {
            return .nintendo
        }
        return .generic
    }
}

private extension ControllerInputSource {
    var shortName: String {
        switch self {
        case let .button(index): "B\(index)"
        case let .axis(index, direction, _, _, _): "E\(index) \(direction == .negative ? "−" : "+")"
        case let .hat(index, direction): "D\(index) \(direction == .negative ? "−" : "+")"
        }
    }
}
