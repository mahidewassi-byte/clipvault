import CryptoKit
import Foundation
import Security

/// The encryption key lives in the user's login Keychain, never beside the data.
public enum KeychainKey {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.clipvault.app",
        kSecAttrAccount as String: "history-encryption-key",
    ]

    /// `mayCreate` must be false when a history already exists: a new key could not read it.
    public static func load(mayCreate: Bool) throws -> SymmetricKey {
        var query = base
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound, mayCreate else {
            throw VaultError("The key for your history couldn't be read from the Keychain (code \(status)).")
        }
        let key = SymmetricKey(size: .bits256)
        var item = base
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrLabel as String] = "Clip Vault history key"
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw VaultError("The key for your history couldn't be saved to the Keychain (code \(added)).")
        }
        return key
    }
}

public struct VaultError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}
