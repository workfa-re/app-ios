#if os(iOS)
import Foundation
import Security

enum PushInstallation {
    /// This ID and token-rotation proofs never enter chat signaling.
    static var id: UUID? {
        let (status, stored) = read("installation")
        guard status == errSecItemNotFound else { return stored.flatMap(UUID.init(uuidString:)) }
        let fresh = UUID()
        let added = add(fresh.uuidString, account: "installation")
        if added == errSecDuplicateItem { return read("installation").1.flatMap(UUID.init(uuidString:)) }
        return added == errSecSuccess ? fresh : nil
    }

    static func lastToken(environment: String) -> String? { read("token." + environment).1 }

    static func remember(token: String, environment: String) {
        let account = "token." + environment
        if add(token, account: account) == errSecDuplicateItem {
            SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: Data(token.utf8)] as CFDictionary)
        }
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.rezan.jobbridge.push", kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> (OSStatus, String?) {
        var request = query(account)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        return (status, (item as? Data).flatMap { String(data: $0, encoding: .utf8) })
    }

    private static func add(_ value: String, account: String) -> OSStatus {
        var request = query(account)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        request[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(request as CFDictionary, nil)
    }
}
#endif
