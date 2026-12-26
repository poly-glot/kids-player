import Vapor

struct Snapshot<Item: Encodable & Sendable>: Sendable {
    let revision: Int
    let items: [Item]
}

enum PanelEvent: Encodable, Sendable {
    case phones(Snapshot<PhoneSummary>)
    case videos(Snapshot<Video>)
    case downloadFinished(phoneID: UUID, result: CommandResult)

    private enum CodingKeys: String, CodingKey {
        case type, phones, videos, phoneId, result
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .phones(phones):
            try fields.encode("phones", forKey: .type)
            try fields.encode(phones.items, forKey: .phones)
        case let .videos(videos):
            try fields.encode("videos", forKey: .type)
            try fields.encode(videos.items, forKey: .videos)
        case let .downloadFinished(phoneID, result):
            try fields.encode("downloadFinished", forKey: .type)
            try fields.encode(phoneID, forKey: .phoneId)
            try fields.encode(result, forKey: .result)
        }
    }
}

actor PanelHub {
    private var viewers: [UUID: WebSocket] = [:]
    private var latestPhones = 0
    private var latestVideos = 0

    var hasViewers: Bool { !viewers.isEmpty }

    func join(_ id: UUID, socket: WebSocket) {
        viewers[id] = socket
    }

    func leave(_ id: UUID) {
        viewers[id] = nil
    }

    func send(_ event: PanelEvent) {
        guard isCurrent(event), let text = encode(event) else { return }

        for socket in viewers.values {
            socket.send(text, promise: nil)
        }
    }

    func send(_ event: PanelEvent, to id: UUID) {
        guard isCurrent(event), let text = encode(event) else { return }

        viewers[id]?.send(text, promise: nil)
    }

    private func isCurrent(_ event: PanelEvent) -> Bool {
        switch event {
        case let .phones(phones):
            guard phones.revision >= latestPhones else { return false }
            latestPhones = phones.revision
        case let .videos(videos):
            guard videos.revision >= latestVideos else { return false }
            latestVideos = videos.revision
        case .downloadFinished:
            break
        }

        return true
    }

    private func encode(_ event: PanelEvent) -> String? {
        (try? JSONEncoder().encode(event)).map { String(decoding: $0, as: UTF8.self) }
    }
}
