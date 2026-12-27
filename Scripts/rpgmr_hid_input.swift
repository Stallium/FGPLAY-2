#!/usr/bin/env swift

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

private let keyCodes: [String: CGKeyCode] = [
    "left": 123,
    "right": 124,
    "down": 125,
    "up": 126,
    "return": 36,
    "enter": 36,
    "escape": 53,
    "shift": 56,
    "space": 49,
    "z": 6,
    "x": 7,
    "c": 8,
    "a": 0,
    "s": 1,
    "d": 2,
    "f": 3,
    "q": 12,
    "w": 13
]

func fail(_ message: String, exitCode: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(exitCode)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let allowsBackgroundPIDDirectedDelivery = arguments.first == "--allow-background-pid-directed"
if allowsBackgroundPIDDirectedDelivery {
    arguments.removeFirst()
}
guard arguments.count >= 2, let pid = pid_t(arguments[0]) else {
    fail("Usage: rpgmr_hid_input.swift [--allow-background-pid-directed] PID KEY_OR_CHORD [HOLD_SECONDS] [REPEAT_COUNT] [INTERVAL_SECONDS]")
}

let keyNames = arguments[1]
    .lowercased()
    .split(separator: "+", omittingEmptySubsequences: false)
    .map(String.init)
guard !keyNames.isEmpty, keyNames.count <= 2, !keyNames.contains(where: \.isEmpty),
      Set(keyNames).count == keyNames.count else {
    fail("Unsupported key chord: \(arguments[1])")
}
let keySequence = keyNames.map { keyName -> CGKeyCode in
    guard let keyCode = keyCodes[keyName] else {
        fail("Unsupported key: \(keyName)")
    }
    return keyCode
}

let holdSeconds = arguments.count > 2 ? max(0.03, Double(arguments[2]) ?? 0.12) : 0.12
let repeatCount = arguments.count > 3 ? max(1, Int(arguments[3]) ?? 1) : 1
let intervalSeconds = arguments.count > 4 ? max(0, Double(arguments[4]) ?? 0.2) : 0.2

guard let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated else {
    fail("No running application for PID \(pid)")
}

func targetIsFrontmost() -> Bool {
    NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
}

func requestTargetFocus() {
    _ = application.unhide()
    _ = application.activate(options: [.activateAllWindows])
    let accessibilityApplication = AXUIElementCreateApplication(pid)
    _ = AXUIElementSetAttributeValue(
        accessibilityApplication,
        kAXFrontmostAttribute as CFString,
        kCFBooleanTrue
    )
}

// Strict performance runs validate executable, parent and process group in the
// caller, then use postToPid without frontmost churn. The visible-input ACK and
// movement probes remain authoritative. Normal gameplay/manual paths keep the
// exact-frontmost requirement below.
if !allowsBackgroundPIDDirectedDelivery {
    // Cold starts can leave the helper alive but not yet eligible to become the
    // frontmost application while macOS finishes attaching its first window.
    // No CGEvent is created or posted until the exact helper PID is frontmost.
    let activationDeadline = Date().addingTimeInterval(15.0)
    let activationRetryInterval = 0.25
    var nextActivationAttempt = Date.distantPast
    while !targetIsFrontmost() && Date() < activationDeadline {
        let now = Date()
        if now >= nextActivationAttempt {
            requestTargetFocus()
            nextActivationAttempt = now.addingTimeInterval(activationRetryInterval)
        }
        Thread.sleep(forTimeInterval: 0.05)
    }
    if !targetIsFrontmost() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let frontmostPID = frontmost.map { String($0.processIdentifier) } ?? "none"
        let frontmostBundle = frontmost?.bundleIdentifier ?? "unknown"
        fail(
            "Application PID \(pid) did not become frontmost; refusing PID-directed delivery " +
            "frontmostPID=\(frontmostPID) frontmostBundle=\(frontmostBundle)",
            exitCode: 75
        )
    }
}

guard let source = CGEventSource(stateID: .hidSystemState) else {
    fail("Unable to create CGEventSource")
}

func keyboardEvent(for keyCode: CGKeyCode, keyDown: Bool) -> CGEvent {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else {
        fail("Unable to create keyboard events")
    }
    return event
}

for index in 0..<repeatCount {
    let keyDownEvents = keySequence.map { keyboardEvent(for: $0, keyDown: true) }
    let keyUpEvents = keySequence.map { keyboardEvent(for: $0, keyDown: false) }
    for keyDown in keyDownEvents {
        keyDown.postToPid(pid)
    }
    Thread.sleep(forTimeInterval: holdSeconds)
    for keyUp in keyUpEvents.reversed() {
        keyUp.postToPid(pid)
    }
    if index + 1 < repeatCount {
        Thread.sleep(forTimeInterval: intervalSeconds)
    }
}
