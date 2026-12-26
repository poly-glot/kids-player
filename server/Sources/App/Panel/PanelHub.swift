import NIOConcurrencyHelpers
import Vapor

enum PanelEvent: Encodable, Sendable {
    case phones([PhoneSummary])
    case videos([Video])
    case downloadFinished(phoneID: UUID, result: CommandResult)

    private enum CodingKeys: String, CodingKey {
        case type, phones, videos, phoneId, result
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .phones(phones):
            try fields.encode("phones", forKey: .type)
            try fields.encode(phones, forKey: .phones)
        case let .videos(videos):
            try fields.encode("videos", forKey: .type)
            try fields.encode(videos, forKey: .videos)
        case let .downloadFinished(phoneID, result):
            try fields.encode("downloadFinished", forKey: .type)
            try fields.encode(phoneID, forKey: .phoneId)
            try fields.encode(result, forKey: .result)
        }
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
            switch event {
            case .phones: state.phones = event
            case .videos: state.videos = event
            case .downloadFinished: break
            }

            send(event, to: state.viewers.values)
        }
    }

    private func send(_ event: PanelEvent, to sockets: some Sequence<WebSocket>) {
        guard let data = try? JSONEncoder().encode(event) else { return }

        let text = String(decoding: data, as: UTF8.self)
        for socket in sockets {
            socket.send(text, promise: nil)
        }
    }
}
