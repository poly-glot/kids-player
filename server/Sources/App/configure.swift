import Vapor

public func configure(_ app: Application, settings: Settings) async throws {
    app.http.server.configuration.hostname = settings.host
    app.http.server.configuration.idleTimeout = .seconds(60)
    app.http.server.configuration.port = settings.port
    app.http.server.configuration.serverName = nil
    app.http.server.configuration.shutdownTimeout = .seconds(3)

    let panels = PanelHub()
    let library = try VideoLibrary(directory: settings.dataDirectory, publish: panels.send)
    let sockets = OpenSockets()
    let phones = PhoneRegistry(replyTimeout: settings.phoneReplyTimeout, publish: panels.send)
    let sessions = PanelSessions(usesSecureCookies: settings.usesSecureCookies)
    let bucket = settings.bucket.map(Bucket.init)

    app.middleware = Middlewares()
    app.middleware.use(SecurityHeaders())
    app.middleware.use(ErrorMiddleware.default(environment: app.environment))
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory, defaultFile: "index.html"))

    app.lifecycle.use(sockets)
    app.lifecycle.use(PhonePolling(phones: phones, panels: panels, interval: settings.phonePollInterval))

    app.get("health") { _ in HTTPStatus.ok }

    try app.register(collection: PhoneFacingRoutes(
        serverName: settings.serverName,
        bucket: bucket,
        library: library,
        phones: phones,
        sessions: sessions,
        sockets: sockets
    ))
    try app.register(collection: PanelRoutes(
        settings: settings,
        bucket: bucket,
        sessions: sessions,
        library: library,
        phones: phones,
        panels: panels,
        sockets: sockets
    ))

    if settings.password == nil {
        app.logger.notice("PANEL_PASSWORD is not set, so the control panel only opens on this computer.")
    }
}
