#if os(iOS)
import Foundation
import Security

nonisolated struct CommunicationContext: Codable {
    let owner: UUID
    let preview: String

    private static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "JobBridgePushContextGroup") as? String,
              !group.isEmpty, !group.contains("$") else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group, kSecAttrService as String: "JobBridgeCommunicationContext",
                kSecAttrAccount as String: "active"]
    }

    static func read() -> Self? {
        guard var query else { return nil }
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: bytes)
    }

    static func write(_ value: Self?) {
        guard var query else { return }
        guard let value, let bytes = try? JSONEncoder().encode(value) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let fields = [kSecValueData as String: bytes]
        guard SecItemUpdate(query as CFDictionary, fields as CFDictionary) == errSecItemNotFound else { return }
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = bytes
        SecItemAdd(query as CFDictionary, nil)
    }
}
#endif
