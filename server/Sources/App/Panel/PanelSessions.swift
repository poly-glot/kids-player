import NIOConcurrencyHelpers
import Vapor

final class PanelSessions: Sendable {
    private static let cookieName = "player-panel"
    private static let lifetime = 30 * 24 * 3600

    private let usesSecureCookies: Bool
    private let expiries = NIOLockedValueBox<[String: Date]>([:])

    init(usesSecureCookies: Bool) {
        self.usesSecureCookies = usesSecureCookies
    }

    func token(in request: Request) -> String? {
        guard let token = request.cookies[Self.cookieName]?.string else { return nil }
        guard let expiry = expiries.withLockedValue({ $0[token] }), expiry > .now else { return nil }

        return token
    }

    func start() -> HTTPCookies {
        let token = [UInt8].random(count: 32).base64String()
        let now = Date.now

        expiries.withLockedValue { expiries in
            expiries = expiries.filter { $0.value > now }
            expiries[token] = now.addingTimeInterval(Double(Self.lifetime))
        }

        return cookies(token, maxAge: Self.lifetime)
    }

    func end(_ token: String) -> HTTPCookies {
        expiries.withLockedValue { $0[token] = nil }

        return cookies("", maxAge: 0)
    }

    private func cookies(_ value: String, maxAge: Int) -> HTTPCookies {
        [Self.cookieName: HTTPCookies.Value(
            string: value,
            maxAge: maxAge,
            path: "/",
            isSecure: usesSecureCookies,
            isHTTPOnly: true,
            sameSite: .strict
        )]
    }
}
