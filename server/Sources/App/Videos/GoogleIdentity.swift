import NIOCore
import Vapor

public struct GoogleFederation: Sendable {
    let audience: String
    let signerEmail: String
    let tokenFile: String
}

actor GoogleIdentity {
    private struct Token: Content {
        let accessToken: String
        let expiresIn: Int

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
        }
    }

    private static let exchange = URI(string: "https://sts.googleapis.com/v1/token")
    private static let expiryMargin = 60
    private static let metadata = "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default"
    private static let requestTimeout = TimeAmount.seconds(30)

    private let federation: GoogleFederation?
    private let client: any Client
    private let logger: Logger

    private var cached: (token: String, expiry: ContinuousClock.Instant)?

    init(federation: GoogleFederation?, client: any Client, logger: Logger) {
        self.federation = federation
        self.client = client
        self.logger = logger
    }

    func token() async throws -> String {
        if let cached, cached.expiry > .now { return cached.token }

        let requestedAt = ContinuousClock.now
        let response = if let federation { try await exchangeToken(for: federation) } else { try await metadata("token") }
        guard response.status == .ok else {
            logger.error("Google refused to give an access token: \(response.refusal)")
            throw Abort(.badGateway, reason: "The server could not sign in to the video storage.")
        }

        let token = try response.content.decode(Token.self)
        cached = (token.accessToken, requestedAt + .seconds(token.expiresIn - Self.expiryMargin))

        return token.accessToken
    }

    func email() async throws -> String {
        if let federation { return federation.signerEmail }

        let response = try await metadata("email")
        guard response.status == .ok, let email = response.body.map({ String(buffer: $0) }) else {
            throw Abort(.badGateway, reason: "The server could not make a link to the video.")
        }

        return email
    }

    private func exchangeToken(for federation: GoogleFederation) async throws -> ClientResponse {
        let subject = try String(contentsOfFile: federation.tokenFile, encoding: .utf8)

        return try await client.post(Self.exchange) {
            $0.timeout = Self.requestTimeout
            try $0.content.encode([
                "audience": federation.audience,
                "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
                "requested_token_type": "urn:ietf:params:oauth:token-type:access_token",
                "scope": "https://www.googleapis.com/auth/cloud-platform",
                "subject_token": subject.trimmingCharacters(in: .whitespacesAndNewlines),
                "subject_token_type": "urn:ietf:params:oauth:token-type:jwt",
            ], as: .urlEncodedForm)
        }
    }

    private func metadata(_ key: String) async throws -> ClientResponse {
        try await client.get(URI(string: "\(Self.metadata)/\(key)"), headers: ["Metadata-Flavor": "Google"]) {
            $0.timeout = Self.requestTimeout
        }
    }
}

extension ClientResponse {
    private static let longestRefusal = 1000

    var refusal: String {
        let text = body.map { String(decoding: $0.readableBytesView.prefix(Self.longestRefusal), as: UTF8.self) }

        return "\(status) \(text ?? "")"
    }
}
