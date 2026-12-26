import CryptoKit
import Foundation
import Network

nonisolated struct Video: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let duration: Double
    let size: Int64
    let url: String

    var localFilename: String {
        let digest = SHA256.hash(data: Data(id.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".mp4"
    }
}

nonisolated enum RepeatMode: String, Codable, Sendable {
    case one
    case next
}

nonisolated struct Profile: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var videoIDs: [String] = []
    var repeatMode: RepeatMode = .next

    static let starters = [Profile(id: "kids", name: String(localized: "Kids")), Profile(id: "me", name: String(localized: "Me"))]
    static let longestName = 20

    static func validName(_ name: String) -> String? {
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longestName))

        return cleaned.isEmpty ? nil : cleaned
    }
}

nonisolated struct ServerAddress: Codable, Hashable, Sendable {
    static let suggestedHost = "player.junaid.guru"
    static let defaultPort = 9330
    private static let httpPort = 80
    private static let httpsPort = 443
    static let ports = 1...65_535

    let host: String
    let port: Int

    init?(host: String, port: Int) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPublic = Self.isPublicName(trimmed)
        guard isPublic || Self.isLocal(trimmed), Self.ports.contains(port) else { return nil }

        self.host = isPublic ? trimmed.lowercased() : trimmed
        self.port = port

        guard infoURL != nil else { return nil }
    }

    static func defaultPort(for host: String) -> Int {
        isPublicName(host.trimmingCharacters(in: .whitespacesAndNewlines)) ? httpsPort : defaultPort
    }

    private static func isLocal(_ host: String) -> Bool {
        if host.contains(":") { return !host.contains("%") && IPv6Address(host) != nil }
        if IPv4Address(host) != nil { return true }

        let name = host.lowercased()

        return name == "localhost" || (name.hasSuffix(".local") && isDomainName(name))
    }

    private static func isPublicName(_ host: String) -> Bool {
        !isLocal(host) && isDomainName(host)
    }

    private static func isDomainName(_ host: String) -> Bool {
        let name = #/([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?/#.ignoresCase()

        return host.wholeMatch(of: name) != nil
    }

    var isPublic: Bool { Self.isPublicName(host) }

    var infoURL: URL? { makeURL(scheme: httpScheme, path: "/info") }
    var remoteURL: URL? { makeURL(scheme: isPublic ? "wss" : "ws", path: "/remote") }
    var sessionURL: URL? { makeURL(scheme: httpScheme, path: "/api/session") }
    var videosURL: URL? { makeURL(scheme: httpScheme, path: "/videos") }

    private var httpScheme: String { isPublic ? "https" : "http" }

    private func makeURL(scheme: String, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.encodedHost = host.contains(":") ? "[\(host)]" : host
        components.port = port == (isPublic ? Self.httpsPort : Self.httpPort) ? nil : port
        components.path = path

        return components.url
    }
}

nonisolated struct ServerInfo: Codable, Sendable {
    static let expectedApp = "player-server"

    let app: String
    let name: String
    var direct: String?

    var directAddress: ServerAddress? {
        guard let direct,
            let address = ServerAddress(host: direct, port: ServerAddress.defaultPort(for: direct)),
            address.isPublic
        else { return nil }

        return address
    }
}

nonisolated struct DiscoveredServer: Identifiable, Hashable, Sendable {
    let name: String
    let address: ServerAddress

    var id: ServerAddress { address }
}
