import Foundation

/// Whether this copy of the app runs inside the App Sandbox: the Mac App
/// Store build does, the direct download does not. Everything that differs
/// between the two asks here, so one build of the code serves both.
public enum AppSandbox {
    public static let isActive = isActive(in: ProcessInfo.processInfo.environment)

    static func isActive(in environment: [String: String]) -> Bool {
        environment["APP_SANDBOX_CONTAINER_ID"]?.isEmpty == false
    }
}
