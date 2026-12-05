import Foundation
import Security

/// Keeps the Supabase session (access and refresh tokens) in the iOS Keychain, available only on this
/// device after its first unlock. Never stored in the JSON snapshot.
struct KeychainSessionStore: SessionStoring, PendingResetStoring {
    private let service = "works.corres.rhove.session"

    func load() -> AuthSession? { read("supabase") }
    func save(_ session: AuthSession?) { write(session, "supabase") }
    func loadReset() -> PendingReset? { read("password-reset") }
    func saveReset(_ reset: PendingReset?) { write(reset, "password-reset") }

    private func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func read<Value: Decodable>(_ account: String) -> Value? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func write<Value: Encodable>(_ value: Value?, _ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
        guard let value, let data = try? JSONEncoder().encode(value) else { return }
        var attributes = baseQuery(account)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
