import Foundation

struct YouTubeID: Equatable, Sendable {
    private static let sites = ["youtube.com", "youtube-nocookie.com", "youtubekids.com"]
    private static let shortSite = "youtu.be"
    private static let pathKinds: Set<String> = ["embed", "shorts", "live", "v", "e", "watch"]

    let value: String

    var watchURL: String { "https://www.youtube.com/watch?v=\(value)" }

    init?(_ source: String) {
        let text = Self.embeddedAddress(in: source) ?? source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Self.validID(text) ?? Self.id(inAddress: text) else { return nil }

        self.value = value
    }

    private static func validID(_ text: String?) -> String? {
        guard let text, text.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil else { return nil }

        return text
    }

    private static func embeddedAddress(in html: String) -> String? {
        html.firstMatch(of: /<iframe[^>]*\ssrc\s*=\s*["']([^"']+)["']/.ignoresCase()).map { String($0.1) }
    }

    private static func id(inAddress text: String) -> String? {
        let address = text.hasPrefix("//") ? "https:\(text)" : text.contains("://") ? text : "https://\(text)"
        guard let parts = URLComponents(string: address), let host = parts.host?.lowercased() else { return nil }

        let path = parts.path.split(separator: "/").map(String.init)
        if isSite(host, shortSite) { return validID(path.first) }
        guard sites.contains(where: { isSite(host, $0) }) else { return nil }

        let query = parts.queryItems ?? []
        if let id = validID(query.first { $0.name == "v" }?.value) { return id }
        if let forwarded = query.first(where: { $0.name == "u" })?.value { return id(inAddress: "youtube.com\(forwarded)") }
        guard path.count >= 2, pathKinds.contains(path[0]) else { return nil }

        return validID(path[1])
    }

    private static func isSite(_ host: String, _ site: String) -> Bool {
        host == site || host.hasSuffix(".\(site)")
    }
}
