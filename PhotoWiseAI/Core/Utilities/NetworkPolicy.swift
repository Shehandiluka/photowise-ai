import Foundation
import Network

/// When PhotoWise may ask Photos to fetch something from the user's own iCloud. It never talks to iCloud itself.
enum CloudPreviews: String, CaseIterable, Identifiable, Sendable {
    case never, wifi, always
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "Never"
        case .wifi: return "On Wi-Fi"
        case .always: return "Always"
        }
    }
}

/// Watches the connection. Readable from any thread, because the scan runs off the main one.
final class NetworkPolicy: @unchecked Sendable {
    static let shared = NetworkPolicy()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var online = true, metered = false, choice = CloudPreviews.wifi

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            lock.withLock { self.online = path.status == .satisfied; self.metered = path.isExpensive || path.isConstrained }
        }
        monitor.start(queue: DispatchQueue(label: "com.swiftlabslk.photowiseai.network"))
    }

    var preference: CloudPreviews {
        get { lock.withLock { choice } }
        set { lock.withLock { choice = newValue } }
    }
    var isOnline: Bool { lock.withLock { online } }

    /// For previews nobody asked for one by one, such as grid cells and the scan.
    var allowsAutomaticDownloads: Bool {
        lock.withLock { online && (choice == .always || (choice == .wifi && !metered)) }
    }
}
