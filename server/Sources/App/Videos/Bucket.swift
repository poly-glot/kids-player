import Crypto
import NIOCore
import Vapor

struct Bucket {
    private struct Account {
        let email: String
        let token: String
    }

    private struct Details: Content {
        let size: String
    }

    private struct Copy: Content {
        let rewriteToken: String?
    }

    private struct Signed: Content {
        let signedBlob: String
    }

    private static let host = "storage.googleapis.com"
    private static let linkLifetime = 86_400
    private static let requestTimeout = TimeAmount.seconds(60)

    let name: String
    let identity: GoogleIdentity
    let client: any Client
    let logger: Logger

    func contents(of object: String) async throws -> Data? {
        let response = try await send(.GET, "\(path(to: object))?alt=media")
        guard response.status != .notFound else { return nil }
        try check(response, is: .ok, for: "read \(object)")

        return Data(buffer: response.body ?? ByteBuffer())
    }

    func size(of object: String) async throws -> Int64? {
        let response = try await send(.GET, path(to: object))
        guard response.status != .notFound else { return nil }
        try check(response, is: .ok, for: "describe \(object)")

        return Int64(try response.content.decode(Details.self).size)
    }

    func bytes(_ range: Range<Int64>, of object: String) async throws -> ByteBuffer {
        let headers: HTTPHeaders = ["Range": "bytes=\(range.lowerBound)-\(range.upperBound - 1)"]
        let response = try await send(.GET, "\(path(to: object))?alt=media", headers: headers)
        try check(response, is: .partialContent, for: "read part of \(object)")

        guard let body = response.body, body.readableBytes == range.count else { throw unavailable }

        return body
    }

    func store(_ json: Data, as object: String) async throws {
        let path = "/upload/storage/v1/b/\(name)/o?uploadType=media&name=\(object.percentEncoded)"
        let response = try await send(.POST, path, headers: ["Content-Type": "application/json"]) {
            $0.body = ByteBuffer(data: json)
        }

        try check(response, is: .ok, for: "store \(object)")
    }

    func move(_ source: String, to destination: String) async throws {
        let copying = "\(path(to: source))/rewriteTo/b/\(name)/o/\(destination.percentEncoded)"
        var nextToken: String?

        repeat {
            let query = nextToken.map { "?rewriteToken=\($0.percentEncoded)" } ?? ""
            let response = try await send(.POST, copying + query)
            try check(response, is: .ok, for: "copy \(source)")

            nextToken = try response.content.decode(Copy.self).rewriteToken
        } while nextToken != nil

        try? await delete(source)
    }

    func delete(_ object: String) async throws {
        let response = try await send(.DELETE, path(to: object))
        guard response.status != .notFound else { return }

        try check(response, is: .noContent, for: "delete \(object)")
    }

    func uploadURL(for object: String, size: Int64, origin: String?) async throws -> String {
        var headers: HTTPHeaders = ["X-Upload-Content-Length": String(size), "X-Upload-Content-Type": "video/mp4"]
        if let origin { headers.replaceOrAdd(name: .origin, value: origin) }

        let session = try await send(.POST, "/upload/storage/v1/b/\(name)/o?uploadType=resumable", headers: headers) {
            try $0.content.encode(["name": object])
        }

        guard session.status == .ok, let url = session.headers.first(name: .location) else {
            logger.error("The bucket refused to start an upload: \(session.refusal)")
            throw Abort(.badGateway, reason: "The server could not start the upload.")
        }

        return url
    }

    func downloadURL(for object: String) async throws -> String {
        try await downloadURLs(for: [object])[0]
    }

    func downloadURLs(for objects: [String]) async throws -> [String] {
        guard !objects.isEmpty else { return [] }

        let account = try await Account(email: identity.email(), token: identity.token())
        let now = Date()

        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, object) in objects.enumerated() {
                group.addTask { (index, try await signedURL(for: object, as: account, at: now)) }
            }

            var urls = Array(repeating: "", count: objects.count)
            for try await (index, url) in group { urls[index] = url }

            return urls
        }
    }

    private func signedURL(for object: String, as account: Account, at date: Date) async throws -> String {
        let link = SignedLink(host: Self.host, path: "/\(name)/\(object)", signer: account.email, date: date, lifetime: Self.linkLifetime)

        var headers = HTTPHeaders()
        headers.bearerAuthorization = BearerAuthorization(token: account.token)

        let signing = URI(string: "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/\(account.email):signBlob")
        let response = try await client.post(signing, headers: headers) {
            try $0.content.encode(["payload": Data(link.textToSign.utf8).base64EncodedString()])
        }

        guard response.status == .ok, let signature = Data(base64Encoded: try response.content.decode(Signed.self).signedBlob) else {
            logger.error("Could not sign a video link: \(response.refusal)")
            throw Abort(.badGateway, reason: "The server could not make a link to the video.")
        }

        return link.url(signature: signature)
    }

    private var unavailable: Abort {
        Abort(.badGateway, reason: "The server could not use the video storage.")
    }

    private func path(to object: String) -> String {
        "/storage/v1/b/\(name)/o/\(object.percentEncoded)"
    }

    private func send(
        _ method: HTTPMethod,
        _ path: String,
        headers: HTTPHeaders = [:],
        prepare: (inout ClientRequest) throws -> Void = { _ in }
    ) async throws -> ClientResponse {
        var headers = headers
        headers.bearerAuthorization = BearerAuthorization(token: try await identity.token())

        return try await client.send(method, headers: headers, to: URI(string: "https://\(Self.host)\(path)")) {
            $0.timeout = Self.requestTimeout
            try prepare(&$0)
        }
    }

    private func check(_ response: ClientResponse, is expected: HTTPStatus, for action: String) throws {
        guard response.status != expected else { return }

        logger.error("The bucket refused to \(action): \(response.refusal)")
        throw unavailable
    }
}

struct SignedLink {
    private static let algorithm = "GOOG4-RSA-SHA256"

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
        date.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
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
        .map { "\($0)=\($1.percentEncoded)" }
        .joined(separator: "&")
    }
}

extension String {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    fileprivate var percentEncoded: String {
        addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? self
    }
}
