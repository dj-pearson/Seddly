import Foundation
import Security

/// Small string values in the Keychain. They stay on this device and can be
/// read in the background once the phone was unlocked after a restart.
struct KeychainStore: SecretStore {
    struct Failure: LocalizedError {
        var status: OSStatus
        var errorDescription: String? {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "code \(status)"
            return String(localized: "The Keychain isn't available: \(reason). Unlock your device and try again.")
        }
    }

    var service = "com.pearsonmedia.Seddly"

    private func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    func read(_ key: String) throws -> String? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound: return nil
        default: throw Failure(status: status)
        }
    }

    func write(_ value: String, for key: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query(key).merging(attributes) { $1 }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

extension SecretStore {
    /// Ties purchases to this install. Created once and never replaced: a read
    /// error is thrown, because a new token would split the purchase history.
    func appAccountToken() throws -> UUID {
        let key = "appAccountToken"
        if let text = try read(key), let token = UUID(uuidString: text) { return token }
        let token = UUID()
        try write(token.uuidString, for: key)
        return token
    }
}
