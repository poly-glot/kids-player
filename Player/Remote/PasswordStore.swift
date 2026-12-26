import Foundation
import Security

nonisolated struct PasswordStore: Sendable {
    var service = "guru.junaid.player.panel-password"

    func password(for host: String) -> String? {
        var query = item(for: host)
        query[kSecReturnData] = true

        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }

        return String(data: data, encoding: .utf8)
    }

    func save(_ password: String, for host: String) -> Bool {
        let item = item(for: host)
        SecItemDelete(item as CFDictionary)

        let values: [CFString: Any] = [
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData: Data(password.utf8)
        ]

        return SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    func remove(_ password: String, for host: String) {
        guard self.password(for: host) == password else { return }

        SecItemDelete(item(for: host) as CFDictionary)
    }

    private func item(for host: String) -> [CFString: Any] {
        [kSecAttrAccount: host, kSecAttrService: service, kSecClass: kSecClassGenericPassword]
    }
}
