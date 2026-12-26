import Foundation
import Security

struct LaunchStorage {
    static let current = launched(with: ProcessInfo.processInfo.arguments)

    let defaults: UserDefaults
    let directory: URL
    let downloadSessionID: String
    let passwords: PasswordStore

    static func launched(with arguments: [String]) -> LaunchStorage {
        #if DEBUG
        if arguments.contains("-uitesting") { return emptied() }
        #endif

        return LaunchStorage(
            defaults: .standard,
            directory: .applicationSupportDirectory.appending(path: "Library"),
            downloadSessionID: "guru.junaid.player.downloads",
            passwords: PasswordStore()
        )
    }

    #if DEBUG
    private static func emptied() -> LaunchStorage {
        let name = "guru.junaid.player.uitesting"
        let directory = URL.temporaryDirectory.appending(path: name)
        let defaults = UserDefaults(suiteName: name) ?? .standard

        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: name)
        SecItemDelete([kSecAttrService: name, kSecClass: kSecClassGenericPassword] as CFDictionary)

        return LaunchStorage(
            defaults: defaults,
            directory: directory,
            downloadSessionID: "\(name).downloads",
            passwords: PasswordStore(service: name)
        )
    }
    #endif
}
