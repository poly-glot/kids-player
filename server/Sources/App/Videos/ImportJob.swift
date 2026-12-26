import Vapor

struct ImportJob {
    private struct Token: Content {
        let accessToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
        }
    }

    private static let tokenURL: URI =
        "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"

    let name: String

    func start(_ id: YouTubeID, with client: any Client) async throws {
        let token = try await client.get(Self.tokenURL, headers: ["Metadata-Flavor": "Google"]).content.decode(Token.self)
        let overrides = ["overrides": ["containerOverrides": [["args": ["import", id.value]]]]]

        let started = try await client.post("https://run.googleapis.com/v2/\(name):run") { request in
            request.headers.bearerAuthorization = BearerAuthorization(token: token.accessToken)
            try request.content.encode(overrides, as: .json)
        }

        guard started.status == .ok else {
            throw Abort(.badGateway, reason: "The import could not be started (\(started.status.code)).")
        }
    }
}
