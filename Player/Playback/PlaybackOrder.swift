nonisolated enum PlaybackOrder {
    enum EndAction: Equatable {
        case replay
        case load(Int)
        case stop
    }

    static func neighbour(of currentID: String?, in ids: [String], step: Int) -> Int? {
        guard !ids.isEmpty else { return nil }
        guard let currentID, let index = ids.firstIndex(of: currentID) else { return 0 }

        let wrapped = (index + step) % ids.count
        return wrapped < 0 ? wrapped + ids.count : wrapped
    }

    static func atEnd(of currentID: String?, in ids: [String], repeatMode: RepeatMode) -> EndAction {
        if repeatMode == .one { return .replay }

        guard let index = neighbour(of: currentID, in: ids, step: 1) else { return .stop }

        return .load(index)
    }
}
