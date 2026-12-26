import Foundation

nonisolated struct RemoteCommand: Decodable, Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case load(videoID: String, position: Double, autoplay: Bool)
        case seek(position: Double)
        case play
        case pause
        case next
        case previous
        case setProfile(profileID: String)
        case setRepeat(mode: RepeatMode)
        case getState
        case sync
    }

    let id: Int
    let action: Action

    private enum Kind: String, Decodable {
        case load, seek, play, pause, next, previous, setProfile, setRepeat, getState, sync
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, videoId, position, autoplay, profileId, mode
    }

    init(id: Int, action: Action) {
        self.id = id
        self.action = action
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(Int.self, forKey: .id)

        switch try fields.decode(Kind.self, forKey: .type) {
        case .load:
            action = .load(
                videoID: try fields.decode(String.self, forKey: .videoId),
                position: try fields.decodeIfPresent(Double.self, forKey: .position) ?? 0,
                autoplay: try fields.decodeIfPresent(Bool.self, forKey: .autoplay) ?? true
            )
        case .seek:
            action = .seek(position: try fields.decode(Double.self, forKey: .position))
        case .setProfile:
            action = .setProfile(profileID: try fields.decode(String.self, forKey: .profileId))
        case .setRepeat:
            action = .setRepeat(mode: try fields.decode(RepeatMode.self, forKey: .mode))
        case .play: action = .play
        case .pause: action = .pause
        case .next: action = .next
        case .previous: action = .previous
        case .getState: action = .getState
        case .sync: action = .sync
        }
    }
}

nonisolated struct PlayerState: Encodable, Equatable, Sendable {
    struct ProfileSummary: Encodable, Equatable, Sendable {
        let id: String
        let name: String
    }

    let profileId: String
    let profiles: [ProfileSummary]
    let `repeat`: RepeatMode
    let videoId: String?
    let position: Double
    let duration: Double
    let playing: Bool
    let downloaded: [String]
}

nonisolated enum RemoteFailure: String, Error, Encodable, Sendable {
    case badRequest = "bad_request"
    case unknownVideo = "unknown_video"
    case notInProfile = "not_in_profile"
    case emptyPlaylist = "empty_playlist"
    case unknownProfile = "unknown_profile"
    case noVideo = "no_video"
    case syncFailed = "sync_failed"
    case downloadFailed = "download_failed"
    case playbackFailed = "playback_failed"
    case superseded
}

nonisolated enum RemoteReply: Encodable, Equatable, Sendable {
    case hello(device: String, state: PlayerState)
    case ok(id: Int)
    case downloading(id: Int)
    case state(id: Int, PlayerState)
    case error(id: Int?, RemoteFailure)

    private enum CodingKeys: String, CodingKey {
        case id, type, device, state, reason
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .hello(device, state):
            try fields.encode("hello", forKey: .type)
            try fields.encode(device, forKey: .device)
            try fields.encode(state, forKey: .state)
        case let .ok(id):
            try fields.encode("ok", forKey: .type)
            try fields.encode(id, forKey: .id)
        case let .downloading(id):
            try fields.encode("downloading", forKey: .type)
            try fields.encode(id, forKey: .id)
        case let .state(id, state):
            try state.encode(to: encoder)
            try fields.encode("state", forKey: .type)
            try fields.encode(id, forKey: .id)
        case let .error(id, failure):
            try fields.encode("error", forKey: .type)
            try fields.encodeIfPresent(id, forKey: .id)
            try fields.encode(failure, forKey: .reason)
        }
    }
}
