import Foundation
import Network

/// When PhotoWise may ask Photos to fetch something from the user's own iCloud. It never talks to iCloud itself.
enum CloudPreviews: String, CaseIterable, Identifiable, Sendable {
    case never, wifi, always
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return tr("Never")
        case .wifi: return tr("On Wi-Fi only")
        case .always: return tr("On Wi-Fi and mobile data")
        }
    }
}

/// Watches the connection. Readable from any thread, because the scan runs off the main one.
final class NetworkPolicy: @unchecked Sendable {
    static let shared = NetworkPolicy()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var online = true, metered = false, saving = false, choice = CloudPreviews.always

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            lock.withLock { self.online = path.status == .satisfied; self.metered = path.isExpensive; self.saving = path.isConstrained }
        }
        monitor.start(queue: DispatchQueue(label: "com.swiftlabslk.photowiseai.network"))
    }

    var preference: CloudPreviews {
        get { lock.withLock { choice } }
        set { lock.withLock { choice = newValue } }
    }
    var isOnline: Bool { lock.withLock { online } }

    /// For pictures on screen. A few small previews at a time, on mobile data too unless the user or Low Data Mode says no.
    /// Without this, a library kept in iCloud shows only its blurry local copies.
    var allowsOnScreen: Bool {
        lock.withLock { online && !saving && (choice == .always || (choice == .wifi && !metered)) }
    }

    /// For a scan, which can need thousands of previews: never on mobile data.
    var allowsScan: Bool { lock.withLock { online && !saving && !metered && choice != .never } }
}
