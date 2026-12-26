import Foundation
import Security
import os

nonisolated struct PasswordStore: Sendable {
    var service = "guru.junaid.player.panel-password"

    func password(for host: String) -> String? {
        var query = item(for: host)
        query[kSecReturnData] = true

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            if status != errSecItemNotFound {
                Log.access.error("Keychain read failed: status \(status, privacy: .public)")
            }

            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    func save(_ password: String, for host: String) -> Bool {
        let item = item(for: host)
        SecItemDelete(item as CFDictionary)

        let values: [CFString: Any] = [
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData: Data(password.utf8)
        ]

        let status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil)
        if status != errSecSuccess {
            Log.access.error("Keychain save failed: status \(status, privacy: .public)")
        }

        return status == errSecSuccess
    }

    func remove(_ password: String, for host: String) {
        guard self.password(for: host) == password else { return }

        let status = SecItemDelete(item(for: host) as CFDictionary)
        guard status != errSecSuccess else { return }

        Log.access.error("Keychain delete failed: status \(status, privacy: .public)")
    }

    private func item(for host: String) -> [CFString: Any] {
        [kSecAttrAccount: host, kSecAttrService: service, kSecClass: kSecClassGenericPassword]
    }
}
