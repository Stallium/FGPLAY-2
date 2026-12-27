import Foundation

#if os(macOS)
import Darwin

enum TestRuntimeNoiseFilter {
    private static let syncQueue = DispatchQueue(label: "com.codex.rpgmaker.test-noise-filter")
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static var readSource: DispatchSourceRead?
    nonisolated(unsafe) private static var readHandle: FileHandle?
    nonisolated(unsafe) private static var writeHandle: FileHandle?
    nonisolated(unsafe) private static var passthroughDescriptor: Int32 = -1
    nonisolated(unsafe) private static var bufferedData = Data()
    nonisolated(unsafe) private static var suppressesLinkdRetryLine = false

    static func installIfNeeded() {
        syncQueue.sync {
            guard !installed else { return }
            installed = true

            let pipe = Pipe()
            let originalStderr = dup(STDERR_FILENO)
            guard originalStderr >= 0 else { return }
            passthroughDescriptor = originalStderr

            fflush(stderr)
            dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)

            readHandle = pipe.fileHandleForReading
            writeHandle = pipe.fileHandleForWriting

            let source = DispatchSource.makeReadSource(
                fileDescriptor: pipe.fileHandleForReading.fileDescriptor,
                queue: syncQueue
            )
            source.setEventHandler {
                let available = source.data
                guard available > 0 else { return }

                let chunk = pipe.fileHandleForReading.availableData
                guard !chunk.isEmpty else { return }
                bufferedData.append(chunk)
                flushCompletedLines()
            }
            source.setCancelHandler {
                if !bufferedData.isEmpty {
                    writeLine(bufferedData)
                    bufferedData.removeAll(keepingCapacity: true)
                }
                if passthroughDescriptor >= 0 {
                    close(passthroughDescriptor)
                    passthroughDescriptor = -1
                }
            }

            readSource = source
            source.resume()
        }
    }

    private static func flushCompletedLines() {
        while let newlineIndex = bufferedData.firstIndex(of: 0x0A) {
            let line = bufferedData.prefix(through: newlineIndex)
            bufferedData.removeSubrange(...newlineIndex)
            writeLine(Data(line))
        }
    }

    private static func writeLine(_ lineData: Data) {
        guard let line = String(data: lineData, encoding: .utf8) else {
            passthrough(lineData)
            return
        }

        guard !shouldSuppress(line) else { return }
        passthrough(lineData)
    }

    private static func passthrough(_ data: Data) {
        guard passthroughDescriptor >= 0 else { return }
        _ = data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return 0 }
            return Darwin.write(passthroughDescriptor, baseAddress, buffer.count)
        }
    }

    private static func shouldSuppress(_ line: String) -> Bool {
        shouldSuppressLine(line, linkdRetryPending: &suppressesLinkdRetryLine)
    }

    static func shouldSuppressLine(
        _ line: String,
        linkdRetryPending: inout Bool
    ) -> Bool {
        // Xcode 26/macOS 26 can ask the Intents runtime to register every
        // SwiftUI app even when App Shortcuts metadata generation is disabled
        // and the binary does not link AppIntents. Filter only this exact
        // unavailable system service sequence; all other XPC errors continue
        // to reach the developer console.
        if line.contains("connection to service named com.apple.linkd.autoShortcut") {
            linkdRetryPending = true
            return true
        }

        if linkdRetryPending,
           line.trimmingCharacters(in: .whitespacesAndNewlines) ==
            "Will NOT re-try to establish the connection" {
            linkdRetryPending = false
            return true
        }
        linkdRetryPending = false

        if line.contains("[logging-persist]"),
           line.contains("DetachedSignatures") || line.contains("cannot open file") {
            return true
        }

        if line.contains("flock failed to lock list file"),
           line.contains("/com.apple.metal/") {
            return true
        }

        if line.contains("warning: already initialized constant") ||
            line.contains("warning: previous definition of") {
            return true
        }

        if line.contains(#"warning: encountered \r in middle of line, treated as a mere space"#) {
            return true
        }

        if line.contains("Errors found! Invalidating cache...") {
            return true
        }

        if line.contains("WARNING: mkxp-z version"),
           line.contains("Essentials was designed for mkxp-z version") {
            return true
        }

        if line.contains("WARNING:"),
           line.contains("Essentials may not work properly.") {
            return true
        }

        if line.contains("warning: found `= literal' in conditional, should be ==") ||
            line.contains("warning: found = in conditional, should be ==") {
            return true
        }

        return false
    }
}
#endif
