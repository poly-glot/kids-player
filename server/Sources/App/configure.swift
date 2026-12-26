import Vapor

public func configure(_ app: Application, settings: Settings) async throws {
    app.http.server.configuration.hostname = settings.host
    app.http.server.configuration.port = settings.port
    app.http.server.configuration.serverName = nil

    let library = try VideoLibrary(directory: settings.dataDirectory)
    let panels = PanelHub()
    let sockets = OpenSockets()
    let phones = PhoneRegistry(replyTimeout: settings.phoneReplyTimeout) { await panels.send($0) }

    app.middleware = Middlewares()
    app.middleware.use(SecurityHeaders())
    app.middleware.use(ErrorMiddleware.default(environment: app.environment))
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory, defaultFile: "index.html"))

    app.lifecycle.use(sockets)
    app.lifecycle.use(PhonePolling(phones: phones, panels: panels, interval: settings.phonePollInterval))

    app.get("health") { _ in HTTPStatus.ok }

    try app.register(collection: PhoneFacingRoutes(
        serverName: settings.serverName,
        library: library,
        phones: phones,
        sockets: sockets
    ))
    try app.register(collection: PanelRoutes(
        settings: settings,
        sessions: PanelSessions(usesSecureCookies: settings.usesSecureCookies),
        library: library,
        phones: phones,
        panels: panels,
        sockets: sockets
    ))

    if settings.password == nil {
        app.logger.notice("PANEL_PASSWORD is not set, so the control panel only opens on this computer.")
    }
}
