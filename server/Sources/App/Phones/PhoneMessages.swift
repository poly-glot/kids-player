import Vapor

struct PlayerState: Codable, Equatable, Sendable {
    struct Profile: Codable, Equatable, Sendable {
        let id: String
        let name: String
    }

    let profileId: String
    let profiles: [Profile]
    let `repeat`: String
    let videoId: String?
    let position: Double
    let duration: Double
    let playing: Bool
    let downloaded: [String]
}

struct PhoneMessage: Decodable {
    enum Kind: String, Decodable {
        case hello, ok, downloading, state, error
    }

    let kind: Kind
    let id: Int?
    let device: String?
    let reason: String?
    let state: PlayerState?

    private enum CodingKeys: String, CodingKey {
        case type, id, device, reason, state
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        kind = try fields.decode(Kind.self, forKey: .type)
        id = try fields.decodeIfPresent(Int.self, forKey: .id)
        device = try fields.decodeIfPresent(String.self, forKey: .device)
        reason = try fields.decodeIfPresent(String.self, forKey: .reason)

        switch kind {
        case .hello: state = try fields.decode(PlayerState.self, forKey: .state)
        case .state: state = try PlayerState(from: decoder)
        default: state = nil
        }
    }
}

struct PhoneCommand: Content, Equatable {
    enum Kind: String, Codable {
        case load, seek, play, pause, next, previous, setProfile, setRepeat, getState, sync
    }

    enum RepeatMode: String, Codable {
        case one, next
    }

    let type: Kind
    var id: Int?
    var videoId: String?
    var position: Double?
    var autoplay: Bool?
    var profileId: String?
    var mode: RepeatMode?

    init(type: Kind) {
        self.type = type
    }

    func validated() throws -> PhoneCommand {
        let hasRequiredFields = switch type {
        case .load: videoId != nil
        case .seek: position != nil
        case .setProfile: profileId != nil
        case .setRepeat: mode != nil
        default: true
        }
        let hasValidPosition = position.map { $0.isFinite && $0 >= 0 } ?? true

        guard hasRequiredFields, hasValidPosition else {
            throw Abort(.unprocessableEntity, reason: "The \(type.rawValue) command is missing a value.")
        }

        return self
    }
}

struct CommandResult: Content, Equatable {
    enum Status: String, Codable {
        case ok, downloading, error
    }

    let status: Status
    var reason: String?

    static let disconnected = CommandResult(status: .error, reason: "disconnected")
    static let timedOut = CommandResult(status: .error, reason: "no_reply")
}

struct PhoneSummary: Content, Equatable {
    let id: UUID
    let device: String
    let address: String
    let state: PlayerState
}
