import Foundation
import PhotoWiseCore
import Security

/// Keeps the key to the paired computer. It stays on this iPhone, and can be read while the phone is locked because backups run then.
enum ComputerKeychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.swiftlabslk.photowiseai.computer", kSecAttrAccount: "paired"]

    static func load() -> PairedComputer? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        if status != errSecSuccess, status != errSecItemNotFound { Log.app.error("Keychain read: \(status)") }
        return (out as? Data).flatMap { try? JSONDecoder().decode(PairedComputer.self, from: $0) }
    }

    @discardableResult
    static func save(_ computer: PairedComputer) -> Bool {
        guard let data = try? JSONEncoder().encode(computer) else { return false }
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) }
        if status != errSecSuccess { Log.app.error("Keychain write: \(status)") }
        return status == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
