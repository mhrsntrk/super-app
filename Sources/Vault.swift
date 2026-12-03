// Encrypts clipboard history at rest (AES-GCM). The key is generated once and kept in this
// Mac's login Keychain, never synced. History is local-only by design, so a per-Mac key is right.

import CryptoKit
import Foundation
import Security

enum Vault {
    static let service = "com.mhrsntrk.superapp.clipboard"
    static let account = "history-key"
    /// Tests use an in-memory key so they never touch the Keychain.
    static var keyOverride: SymmetricKey?
    private static var cached: SymmetricKey?

    static func key() -> SymmetricKey? {
        if let k = keyOverride ?? cached { return k }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, d.count == 32 {
            cached = SymmetricKey(data: d); return cached
        }
        let k = SymmetricKey(size: .bits256)
        let raw = k.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: account, kSecValueData as String: raw,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                  kSecAttrLabel as String: "Super App clipboard history"]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { log("vault: could not store key"); return nil }
        cached = k
        return k
    }

    static func seal(_ d: Data) -> Data? {
        guard let k = key() else { return nil }
        return try? AES.GCM.seal(d, using: k).combined
    }

    static func open(_ d: Data) -> Data? {
        guard let k = key(), let box = try? AES.GCM.SealedBox(combined: d) else { return nil }
        return try? AES.GCM.open(box, using: k)
    }
}
