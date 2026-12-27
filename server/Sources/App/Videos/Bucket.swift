import Crypto
import Vapor

struct Bucket {
    private struct Account {
        let email: String
        let token: String
    }

    private struct Token: Content {
        let accessToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
        }
    }

    private struct Object: Content {
        let name: String
    }

    private struct Unsigned: Content {
        let payload: String
    }

    private struct Signed: Content {
        let signedBlob: String
    }

    private static let host = "storage.googleapis.com"
    private static let linkLifetime = 86_400
    private static let metadata = "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default"

    let name: String

    func uploadURL(for object: String, size: Int64, on request: Request) async throws -> String {
        var headers = HTTPHeaders()
        headers.bearerAuthorization = BearerAuthorization(token: try await token(on: request))
        headers.replaceOrAdd(name: "X-Upload-Content-Length", value: String(size))
        headers.replaceOrAdd(name: "X-Upload-Content-Type", value: "video/mp4")
        if let origin = request.headers.first(name: .origin) { headers.replaceOrAdd(name: .origin, value: origin) }

        let sessions = URI(string: "https://\(Self.host)/upload/storage/v1/b/\(name)/o?uploadType=resumable")
        let session = try await request.client.post(sessions, headers: headers) {
            try $0.content.encode(Object(name: object))
        }

        guard session.status == .ok, let url = session.headers.first(name: .location) else {
            request.logger.error("The bucket refused to start an upload: \(session.status)")
            throw Abort(.badGateway, reason: "The server could not start the upload.")
        }

        return url
    }

    func downloadURL(for object: String, on request: Request) async throws -> String {
        try await downloadURLs(for: [object], on: request)[0]
    }

    func downloadURLs(for objects: [String], on request: Request) async throws -> [String] {
        guard !objects.isEmpty else { return [] }

        let account = try await Account(email: metadata("email", on: request), token: token(on: request))
        let now = Date()

        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, object) in objects.enumerated() {
                group.addTask { (index, try await signedURL(for: object, as: account, at: now, on: request)) }
            }

            var urls = Array(repeating: "", count: objects.count)
            for try await (index, url) in group { urls[index] = url }

            return urls
        }
    }

    private func signedURL(for object: String, as account: Account, at date: Date, on request: Request) async throws -> String {
        let link = SignedLink(host: Self.host, path: "/\(name)/\(object)", signer: account.email, date: date, lifetime: Self.linkLifetime)

        var headers = HTTPHeaders()
        headers.bearerAuthorization = BearerAuthorization(token: account.token)

        let signing = URI(string: "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/\(account.email):signBlob")
        let response = try await request.client.post(signing, headers: headers) {
            try $0.content.encode(Unsigned(payload: Data(link.textToSign.utf8).base64EncodedString()))
        }

        guard response.status == .ok, let signature = Data(base64Encoded: try response.content.decode(Signed.self).signedBlob) else {
            request.logger.error("Could not sign a video link: \(response.status)")
            throw Abort(.badGateway, reason: "The server could not make a link to the video.")
        }

        return link.url(signature: signature)
    }

    private func token(on request: Request) async throws -> String {
        let response = try await request.client.get(URI(string: "\(Self.metadata)/token"), headers: ["Metadata-Flavor": "Google"])

        return try response.content.decode(Token.self).accessToken
    }

    private func metadata(_ key: String, on request: Request) async throws -> String {
        let response = try await request.client.get(URI(string: "\(Self.metadata)/\(key)"), headers: ["Metadata-Flavor": "Google"])
        guard response.status == .ok, let value = response.body.map({ String(buffer: $0) }) else {
            throw Abort(.badGateway, reason: "The server could not make a link to the video.")
        }

        return value
    }
}

struct SignedLink {
    private static let algorithm = "GOOG4-RSA-SHA256"
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    let host: String
    let path: String
    let signer: String
    let date: Date
    let lifetime: Int

    var textToSign: String {
        let request = ["GET", path, query, "host:\(host)", "", "host", "UNSIGNED-PAYLOAD"].joined(separator: "\n")
        let digest = SHA256.hash(data: Data(request.utf8)).hex

        return [Self.algorithm, stamp, scope, digest].joined(separator: "\n")
    }

    func url(signature: Data) -> String {
        "https://\(host)\(path)?\(query)&X-Goog-Signature=\(signature.hex)"
    }

    private var stamp: String {
        let format = DateFormatter()
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")

        return format.string(from: date)
    }

    private var scope: String { "\(stamp.prefix(8))/auto/storage/goog4_request" }

    private var query: String {
        [
            ("X-Goog-Algorithm", Self.algorithm),
            ("X-Goog-Credential", "\(signer)/\(scope)"),
            ("X-Goog-Date", stamp),
            ("X-Goog-Expires", String(lifetime)),
            ("X-Goog-SignedHeaders", "host"),
        ]
        .map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? $1)" }
        .joined(separator: "&")
    }
}

private extension Sequence where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
