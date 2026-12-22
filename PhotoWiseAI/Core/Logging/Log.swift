import OSLog

/// Counts and states only. Never log identifiers, dates, names or anything about a photo's content.
enum Log {
    static let scan = Logger(subsystem: "com.swiftlabslk.photowiseai", category: "scan")
    static let app = Logger(subsystem: "com.swiftlabslk.photowiseai", category: "app")
}
