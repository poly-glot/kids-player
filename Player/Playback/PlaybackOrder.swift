nonisolated enum PlaybackOrder {
    static func neighbour(of currentID: String?, in ids: [String], step: Int) -> Int? {
        guard !ids.isEmpty else { return nil }
        guard let currentID, let index = ids.firstIndex(of: currentID) else { return 0 }

        let wrapped = (index + step) % ids.count
        return wrapped < 0 ? wrapped + ids.count : wrapped
    }
}
