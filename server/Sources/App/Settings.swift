import Vapor

public struct Settings: Sendable {
    public var serverName = "Player server"
    public var host = "0.0.0.0"
    public var port = 9330
    public var dataDirectory: URL
    public var password: String?
    public var usesSecureCookies = false
    public var maximumUploadBytes: Int64 = 4 * 1024 * 1024 * 1024
    public var phoneReplyTimeout: Duration = .seconds(5)
    public var phonePollInterval: Duration = .seconds(1)
    public var importJob: String?
    public var importCollectInterval: Duration = .seconds(5)

    public init(dataDirectory: URL) {
        self.dataDirectory = dataDirectory
    }

    public static func fromEnvironment(directory: DirectoryConfiguration) throws -> Settings {
        let folder = Environment.get("DATA_DIR") ?? directory.workingDirectory + "data"
        var settings = Settings(dataDirectory: URL(fileURLWithPath: folder, isDirectory: true))

        settings.serverName = Environment.get("SERVER_NAME") ?? ProcessInfo.processInfo.hostName
        settings.host = Environment.get("HOST") ?? settings.host
        settings.port = try number("PORT", in: 1...65_535) ?? settings.port
        settings.password = Environment.get("PANEL_PASSWORD").flatMap { $0.isEmpty ? nil : $0 }
        settings.usesSecureCookies = Environment.get("SECURE_COOKIES") == "true"
        settings.importJob = Environment.get("IMPORT_JOB").flatMap { $0.isEmpty ? nil : $0 }

        if let megabytes = try number("MAX_UPLOAD_MB", in: 1...1_000_000) {
            settings.maximumUploadBytes = Int64(megabytes) * 1024 * 1024
        }

        return settings
    }

    private static func number(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard let text = Environment.get(name) else { return nil }
        guard let value = Int(text), range.contains(value) else { throw SettingsError.invalidNumber(name, range) }

        return value
    }
}

enum SettingsError: Error, CustomStringConvertible {
    case invalidNumber(String, ClosedRange<Int>)

    var description: String {
        switch self {
        case let .invalidNumber(name, range):
            "\(name) must be a number from \(range.lowerBound) to \(range.upperBound)."
        }
    }
}
