import App
import Vapor

if CommandLine.arguments.dropFirst().first == "import" {
    try await importFromYouTube(
        CommandLine.arguments.dropFirst(2).first ?? "",
        settings: Settings.fromEnvironment(directory: .detect())
    )
    exit(0)
}

var environment = try Environment.detect()
try LoggingSystem.bootstrap(from: &environment)

let app = try await Application.make(environment)

do {
    try await configure(app, settings: Settings.fromEnvironment(directory: app.directory))
    try await app.execute()
} catch {
    app.logger.report(error: error)
    try? await app.asyncShutdown()
    throw error
}

try await app.asyncShutdown()
