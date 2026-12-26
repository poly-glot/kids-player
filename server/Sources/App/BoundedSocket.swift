import NIOHTTP1
import NIOWebSocket
import Vapor

struct BoundedSocket: Upgrader {
    let maximumMessageBytes: Int
    let onUpgrade: @Sendable (WebSocket) -> Void

    func applyUpgrade(req: Request, res: Response) -> any HTTPServerProtocolUpgrader {
        var limits = WebSocket.Configuration()
        limits.maxAccumulatedFrameSize = maximumMessageBytes

        return NIOWebSocketServerUpgrader(
            maxFrameSize: maximumMessageBytes,
            automaticErrorHandling: false,
            shouldUpgrade: { channel, _ in channel.eventLoop.makeSucceededFuture([:]) },
            upgradePipelineHandler: { channel, _ in WebSocket.server(on: channel, config: limits, onUpgrade: onUpgrade) }
        )
    }
}

extension RoutesBuilder {
    func boundedSocket(
        _ path: PathComponent,
        maximumMessageBytes: Int,
        onUpgrade: @escaping @Sendable (Request, WebSocket) -> Void
    ) {
        get(path) { request in
            guard request.headers.contains(name: .upgrade) else { throw Abort(.upgradeRequired) }

            let response = Response(status: .switchingProtocols)
            response.upgrader = BoundedSocket(maximumMessageBytes: maximumMessageBytes) { onUpgrade(request, $0) }

            return response
        }
    }
}
