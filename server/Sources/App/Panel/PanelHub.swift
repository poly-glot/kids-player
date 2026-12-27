import NIOConcurrencyHelpers
import Vapor

struct PanelEvent: Encodable, Sendable {
    let type: String
    var phones: [PhoneSummary]?
    var videos: [Video]?
    var phoneId: UUID?
    var result: CommandResult?

    static func phones(_ phones: [PhoneSummary]) -> PanelEvent {
        PanelEvent(type: "phones", phones: phones)
    }

    static func videos(_ videos: [Video]) -> PanelEvent {
        PanelEvent(type: "videos", videos: videos)
    }

    static func downloadFinished(phoneID: UUID, result: CommandResult) -> PanelEvent {
        PanelEvent(type: "downloadFinished", phoneId: phoneID, result: result)
    }
}

final class PanelHub: Sendable {
    private struct State {
        var phones = PanelEvent.phones([])
        var videos = PanelEvent.videos([])
        var viewers: [UUID: WebSocket] = [:]
    }

    private let state = NIOLockedValueBox(State())

    var hasViewers: Bool { state.withLockedValue { !$0.viewers.isEmpty } }

    func join(_ id: UUID, socket: WebSocket) {
        state.withLockedValue { state in
            state.viewers[id] = socket
            send(state.videos, to: [socket])
            send(state.phones, to: [socket])
        }
    }

    func leave(_ id: UUID) {
        state.withLockedValue { $0.viewers[id] = nil }
    }

    func send(_ event: PanelEvent) {
        state.withLockedValue { state in
            if event.phones != nil { state.phones = event }
            if event.videos != nil { state.videos = event }

            send(event, to: state.viewers.values)
        }
    }

    private func send(_ event: PanelEvent, to sockets: some Sequence<WebSocket>) {
        guard let text = try? event.jsonText() else { return }

        for socket in sockets {
            socket.send(text, promise: nil)
        }
    }
}
