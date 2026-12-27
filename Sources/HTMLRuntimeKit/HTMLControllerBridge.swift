import Combine
import CompatibilityKit
import Foundation
import GameController

@MainActor
final class HTMLControllerBridge: ObservableObject {
    struct Device: Identifiable, Hashable {
        let id: String
        let profileGUID: String
        let name: String
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var activeDeviceName: String?
    @Published private(set) var lastInputDescription: String?

    var onActionsChanged: (([String: Bool], String?) -> Void)?
    var onSettingsChord: (() -> Void)?
    var isPaused = false {
        didSet {
            if isPaused { releaseAll() }
        }
    }

    private let engine: EngineKind
    private var profile: ControllerProfile
    private var controllersByID: [String: GCController] = [:]
    private var selectedRuntimeID: String?
    private var lastActions: [String: Bool] = [:]
    private var pollingTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var chordStartedAt: ContinuousClock.Instant?
    private var chordTriggered = false
    private var captureHandler: ((ControllerInputSource) -> Void)?
    private var previousPhysicalPressed: Set<String> = []

    init(engine: EngineKind, profile: ControllerProfile) {
        self.engine = engine
        self.profile = profile
        NotificationCenter.default.publisher(for: .GCControllerDidConnect)
            .merge(with: NotificationCenter.default.publisher(for: .GCControllerDidDisconnect))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadDevices() }
            .store(in: &cancellables)
        reloadDevices()
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    deinit {
        pollingTask?.cancel()
    }

    func update(profile: ControllerProfile) {
        self.profile = profile
        selectConfiguredDevice()
        releaseAll()
    }

    func select(profileGUID: String?) {
        profile.selectedDeviceGUID = profileGUID
        selectConfiguredDevice()
        releaseAll()
    }

    func captureNextInput(_ handler: @escaping (ControllerInputSource) -> Void) {
        captureHandler = handler
        previousPhysicalPressed = []
    }

    func cancelCapture() {
        captureHandler = nil
    }

    private func reloadDevices() {
        var occurrences: [String: Int] = [:]
        var mapped: [String: GCController] = [:]
        var listed: [Device] = []
        for controller in GCController.controllers() {
            let name = controller.vendorName ?? controller.productCategory
            let profileGUID = Self.modelIdentifier(name: name)
            let occurrence = occurrences[profileGUID, default: 0]
            occurrences[profileGUID] = occurrence + 1
            let runtimeID = "\(profileGUID)#\(occurrence)"
            mapped[runtimeID] = controller
            listed.append(Device(id: runtimeID, profileGUID: profileGUID, name: name))
        }
        controllersByID = mapped
        devices = listed
        selectConfiguredDevice()
    }

    private func selectConfiguredDevice() {
        let requested = profile.selectedDeviceGUID
        let selected = devices.first { $0.profileGUID == requested } ?? (requested == nil ? devices.first : nil)
        if selectedRuntimeID != selected?.id {
            releaseAll()
        }
        selectedRuntimeID = selected?.id
        activeDeviceName = selected?.name
    }

    private func poll() {
        guard !isPaused,
              let selectedRuntimeID,
              let controller = controllersByID[selectedRuntimeID],
              let pad = controller.extendedGamepad else {
            releaseAll()
            return
        }

        let chordPressed = pad.buttonMenu.isPressed && (pad.buttonOptions?.isPressed ?? false)
        if chordPressed {
            if chordStartedAt == nil { chordStartedAt = .now }
            if !chordTriggered,
               let chordStartedAt,
               chordStartedAt.duration(to: .now) >= .seconds(1) {
                chordTriggered = true
                releaseAll()
                onSettingsChord?()
            }
        } else {
            chordStartedAt = nil
            chordTriggered = false
        }
        guard !chordPressed else { return }

        var physical: [String: Double] = [:]
        func button(_ index: Int, _ value: Float) {
            physical["button:\(index)"] = Double(value)
        }
        button(0, pad.buttonA.value)
        button(1, pad.buttonB.value)
        button(2, pad.buttonX.value)
        button(3, pad.buttonY.value)
        button(9, pad.leftShoulder.value)
        button(10, pad.rightShoulder.value)
        button(7, pad.leftThumbstickButton?.value ?? 0)
        button(8, pad.rightThumbstickButton?.value ?? 0)
        physical["axis:0:negative"] = Double(max(0, -pad.leftThumbstick.xAxis.value))
        physical["axis:0:positive"] = Double(max(0, pad.leftThumbstick.xAxis.value))
        physical["axis:1:negative"] = Double(max(0, pad.leftThumbstick.yAxis.value))
        physical["axis:1:positive"] = Double(max(0, -pad.leftThumbstick.yAxis.value))
        physical["axis:2:negative"] = Double(max(0, -pad.rightThumbstick.xAxis.value))
        physical["axis:2:positive"] = Double(max(0, pad.rightThumbstick.xAxis.value))
        physical["axis:3:negative"] = Double(max(0, pad.rightThumbstick.yAxis.value))
        physical["axis:3:positive"] = Double(max(0, -pad.rightThumbstick.yAxis.value))
        physical["axis:4:positive"] = Double(pad.leftTrigger.value)
        physical["axis:5:positive"] = Double(pad.rightTrigger.value)
        physical["hat:0:negative"] = pad.dpad.left.isPressed ? 1 : 0
        physical["hat:0:positive"] = pad.dpad.right.isPressed ? 1 : 0
        physical["hat:1:negative"] = pad.dpad.up.isPressed ? 1 : 0
        physical["hat:1:positive"] = pad.dpad.down.isPressed ? 1 : 0

        let bindings = profile.bindings(for: profile.selectedDeviceGUID)
        var next: [String: Bool] = [:]
        for binding in bindings {
            guard let htmlAction = Self.htmlName(for: binding.action) else { continue }
            next[htmlAction] = binding.sources.contains { source in
                let threshold: Double
                switch source {
                case .button, .hat:
                    threshold = 0.5
                case let .axis(_, _, deadZone, configuredThreshold, _):
                    threshold = max(deadZone, configuredThreshold)
                }
                return (physical[source.physicalIdentity] ?? 0) >= threshold
            }
        }
        for binding in profile.keyBindings(for: profile.selectedDeviceGUID) {
            next["key:\(binding.key.rawValue)"] = binding.sources.contains { source in
                let threshold: Double
                switch source {
                case .button, .hat:
                    threshold = 0.5
                case let .axis(_, _, deadZone, configuredThreshold, _):
                    threshold = max(deadZone, configuredThreshold)
                }
                return (physical[source.physicalIdentity] ?? 0) >= threshold
            }
        }
        if let active = physical.max(by: { $0.value < $1.value }), active.value >= 0.5 {
            lastInputDescription = active.key
        }
        let pressedPhysical = Set(physical.filter { $0.value >= 0.5 }.map(\.key))
        if let newIdentity = pressedPhysical.subtracting(previousPhysicalPressed).sorted().first,
           let source = Self.source(for: newIdentity),
           let captureHandler {
            self.captureHandler = nil
            captureHandler(source)
        }
        previousPhysicalPressed = pressedPhysical
        if next != lastActions {
            lastActions = next
            onActionsChanged?(next, activeDeviceName)
        }
    }

    private func releaseAll() {
        guard !lastActions.isEmpty else { return }
        lastActions = Dictionary(uniqueKeysWithValues: lastActions.keys.map { ($0, false) })
        onActionsChanged?(lastActions, activeDeviceName)
    }

    private static func htmlName(for action: GameInputAction) -> String? {
        switch action {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case .accept: "ok"
        case .cancel: "escape"
        case .menu: "menu"
        case .shift: "shift"
        case .pageUp: "pageup"
        case .pageDown: "pagedown"
        default: nil
        }
    }

    private static func source(for identity: String) -> ControllerInputSource? {
        let parts = identity.split(separator: ":").map(String.init)
        guard parts.count >= 2, let index = Int(parts[1]) else { return nil }
        switch parts[0] {
        case "button":
            return .button(index: index)
        case "axis" where parts.count == 3:
            guard let direction = ControllerAxisDirection(rawValue: parts[2]) else { return nil }
            return .axis(index: index, direction: direction, deadZone: 0.2, threshold: 0.5, inverted: false)
        case "hat" where parts.count == 3:
            guard let direction = ControllerAxisDirection(rawValue: parts[2]) else { return nil }
            return .hat(index: index, direction: direction)
        default:
            return nil
        }
    }

    private static func modelIdentifier(name: String) -> String {
        // FNV-1a is stable, compact and sufficient for a model-level key. SDL
        // GUIDs remain authoritative in the RGSS helper.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in name.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "model-%016llx", hash)
    }
}
