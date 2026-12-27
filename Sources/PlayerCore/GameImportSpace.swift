import Foundation

/// The space there is for a game about to be added.
public enum GameImportSpace {
    public static func available(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        return available(
            forImportantUsage: values?.volumeAvailableCapacityForImportantUsage,
            now: values?.volumeAvailableCapacity
        )
    }

    /// The first answer counts what the system could clear, but on a Mac only
    /// the system's own volume gives it: the others say zero.
    static func available(forImportantUsage important: Int64?, now: Int?) -> Int64? {
        if let important, important > 0 { return important }
        return now.map(Int64.init) ?? important
    }
}
