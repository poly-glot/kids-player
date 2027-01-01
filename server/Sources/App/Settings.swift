import Vapor

public struct Settings: Sendable {
    public var serverName = "Player server"
    public var host = "0.0.0.0"
    public var port = 9330
    public var dataDirectory: URL
    public var password: String?
    public var usesSecureCookies = false
    public var maximumUploadBytes: Int64 = 4 * 1024 * 1024 * 1024
    public var bucket: String?
    public var federation: GoogleFederation?
    public var phoneReplyTimeout: Duration = .seconds(5)
    public var phonePollInterval: Duration = .seconds(1)

    public init(dataDirectory: URL) {
        self.dataDirectory = dataDirectory
    }

    public static func fromEnvironment(directory: DirectoryConfiguration) throws -> Settings {
        let folder = Environment.get("DATA_DIR") ?? directory.workingDirectory + "data"
        var settings = Settings(dataDirectory: URL(fileURLWithPath: folder, isDirectory: true))

        settings.serverName = Environment.get("SERVER_NAME") ?? ProcessInfo.processInfo.hostName
        settings.host = Environment.get("HOST") ?? settings.host
        settings.port = try number("PORT", in: 1...65_535) ?? settings.port
        settings.password = text("PANEL_PASSWORD")
        settings.usesSecureCookies = Environment.get("SECURE_COOKIES") == "true"
        settings.bucket = text("UPLOAD_BUCKET")
        settings.federation = try federation()

        if let megabytes = try number("MAX_UPLOAD_MB", in: 1...1_000_000) {
            settings.maximumUploadBytes = Int64(megabytes) * 1024 * 1024
        }

        return settings
    }

    private static func federation() throws -> GoogleFederation? {
        guard let audience = text("GOOGLE_FEDERATION_AUDIENCE") else { return nil }
        guard let signerEmail = text("GOOGLE_SIGNER_EMAIL"), let tokenFile = text("GOOGLE_FEDERATION_TOKEN_FILE") else {
            throw Abort(
                .internalServerError,
                reason: "GOOGLE_FEDERATION_AUDIENCE needs GOOGLE_FEDERATION_TOKEN_FILE and GOOGLE_SIGNER_EMAIL too."
            )
        }

        return GoogleFederation(audience: audience, signerEmail: signerEmail, tokenFile: tokenFile)
    }

    private static func text(_ name: String) -> String? {
        Environment.get(name).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func number(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard let text = Environment.get(name) else { return nil }
        guard let value = Int(text), range.contains(value) else {
            throw Abort(.internalServerError, reason: "\(name) must be a number from \(range.lowerBound) to \(range.upperBound).")
        }

        return value
    }
}
