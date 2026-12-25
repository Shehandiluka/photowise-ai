import UIKit

/// On an iPad every text says iPad where it says iPhone elsewhere. The texts exist once.
final class PadBundle: Bundle, @unchecked Sendable {
    static func installIfNeeded() {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        object_setClass(Bundle.main, PadBundle.self)
    }

    override func localizedString(forKey key: String, value: String?, table: String?) -> String {
        super.localizedString(forKey: key, value: value, table: table).replacingOccurrences(of: "iPhone", with: "iPad")
    }
}
