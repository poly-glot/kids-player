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

    static let starters = [Profile(id: "kids", name: "Kids"), Profile(id: "me", name: "Me")]
    static let longestName = 20

    static func validName(_ name: String) -> String? {
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longestName))

        return cleaned.isEmpty ? nil : cleaned
    }
}

nonisolated struct ServerAddress: Codable, Hashable, Sendable {
    static let defaultPort = 9330
    static let ports = 1...65_535

    let host: String
    let port: Int

    init?(host: String, port: Int) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isAddress(trimmed), Self.ports.contains(port) else { return nil }

        self.host = trimmed
        self.port = port

        guard makeURL(scheme: "http", path: "/") != nil else { return nil }
    }

    private static func isAddress(_ host: String) -> Bool {
        if host.contains(":") { return !host.contains("%") && IPv6Address(host) != nil }
        if IPv4Address(host) != nil { return true }

        return host.wholeMatch(of: #/([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+local/#.ignoresCase()) != nil
    }

    var infoURL: URL? { makeURL(scheme: "http", path: "/info") }
    var videosURL: URL? { makeURL(scheme: "http", path: "/videos") }
    var remoteURL: URL? { makeURL(scheme: "ws", path: "/remote") }

    private func makeURL(scheme: String, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.encodedHost = host.contains(":") ? "[\(host)]" : host
        components.port = port
        components.path = path

        return components.url
    }
}

nonisolated struct ServerInfo: Codable, Sendable {
    static let expectedApp = "player-server"

    let app: String
    let name: String
}

nonisolated struct DiscoveredServer: Identifiable, Hashable, Sendable {
    let name: String
    let address: ServerAddress

    var id: ServerAddress { address }
}
