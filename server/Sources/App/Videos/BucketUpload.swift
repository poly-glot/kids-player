import Vapor

struct BucketUpload {
    private struct Token: Content {
        let accessToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
        }
    }

    private struct Object: Content {
        let name: String
    }

    private static let tokenURL: URI =
        "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"

    let bucket: String

    func makeURL(for name: String, size: Int64, on request: Request) async throws -> String {
        let token = try await request.client.get(Self.tokenURL, headers: ["Metadata-Flavor": "Google"])
            .content.decode(Token.self)

        var headers = HTTPHeaders()
        headers.bearerAuthorization = BearerAuthorization(token: token.accessToken)
        headers.replaceOrAdd(name: "X-Upload-Content-Length", value: String(size))
        headers.replaceOrAdd(name: "X-Upload-Content-Type", value: "video/mp4")
        if let origin = request.headers.first(name: .origin) { headers.replaceOrAdd(name: .origin, value: origin) }

        let sessions = URI(string: "https://storage.googleapis.com/upload/storage/v1/b/\(bucket)/o?uploadType=resumable")
        let session = try await request.client.post(sessions, headers: headers) {
            try $0.content.encode(Object(name: name))
        }

        guard session.status == .ok, let url = session.headers.first(name: .location) else {
            request.logger.error("The bucket refused to start an upload: \(session.status)")
            throw Abort(.badGateway, reason: "The server could not start the upload.")
        }

        return url
    }
}
