import Foundation
import os

nonisolated struct LoadIntent: Equatable {
    struct World: Equatable {
        var loadNumber: Int
        var server: ServerAddress?
        var isOffline: Bool
        var profileID: String
        var playlist: [String]
        var currentVideoID: String?
        var isPlaying: Bool
    }

    let videoID: String
    let before: World

    func isStillWanted(in now: World) -> Bool {
        let wasOnlyCued = before.currentVideoID == nil && !now.isPlaying
        let isSelectionUnchanged = now.currentVideoID == before.currentVideoID || now.currentVideoID == videoID || wasOnlyCued
        let isSameSession = now.loadNumber == before.loadNumber && now.server == before.server && !now.isOffline
        let isSamePlaylist = now.profileID == before.profileID && now.playlist.contains(videoID)

        return isSameSession && isSamePlaylist && isSelectionUnchanged
    }
}

final class CommandRouter {
    private let library: LibraryStore
    private let playback: PlaybackController
    private let connection: RemoteConnection
    private let deviceName: String
    private var loadNumber = 0
    private var listener: Task<Void, Never>?

    init(library: LibraryStore, playback: PlaybackController, connection: RemoteConnection, deviceName: String) {
        self.library = library
        self.playback = playback
        self.connection = connection
        self.deviceName = deviceName

        listener = Task { [weak self, events = connection.events] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    deinit {
        listener?.cancel()
    }

    var hello: RemoteReply {
        .hello(device: deviceName, state: state)
    }

    var state: PlayerState {
        PlayerState(
            profileId: library.activeProfile.id,
            profiles: library.profiles.map { .init(id: $0.id, name: $0.name) },
            repeat: library.activeProfile.repeatMode,
            videoId: playback.currentVideo?.id,
            position: playback.position,
            duration: playback.duration,
            playing: playback.isPlaying,
            downloaded: library.videos.map(\.id).filter(library.isDownloaded)
        )
    }

    func run(_ command: RemoteCommand, from sender: ServerAddress) async {
        let outcome = await reply(to: command, from: sender)

        guard connection.server == sender else {
            Log.remote.debug("Reply to command \(command.id, privacy: .public) dropped: server changed")
            return
        }

        connection.send(outcome)
    }

    func reply(to command: RemoteCommand, from sender: ServerAddress?) async -> RemoteReply {
        do {
            return try await perform(command, from: sender)
        } catch {
            let failure = error as? RemoteFailure ?? .badRequest
            Log.remote.error(
                "Command \(command.id, privacy: .public) failed: \(failure.rawValue, privacy: .public), \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)"
            )

            return .error(id: command.id, failure)
        }
    }

    private func handle(_ event: RemoteConnection.Event) {
        switch event {
        case .opened:
            connection.send(hello)
        case let .command(command, sender):
            Task { await run(command, from: sender) }
        }
    }

    private func perform(_ command: RemoteCommand, from sender: ServerAddress?) async throws -> RemoteReply {
        switch command.action {
        case .getState:
            return .state(id: command.id, state)
        case let .load(videoID, position, autoplay):
            try await load(videoID, position: position, autoplay: autoplay, commandID: command.id, from: sender)
        case let .seek(position):
            try requireVideo()
            playback.seek(to: position)
        case .play:
            try requireVideo()
            guard !playback.hasFailed else { throw RemoteFailure.playbackFailed }

            playback.play()
        case .pause:
            try requireVideo()
            playback.pause()
        case .next:
            try requirePlaylist()
            playback.next()
        case .previous:
            try requirePlaylist()
            playback.previous()
        case let .setProfile(profileID):
            guard library.selectProfile(profileID) else { throw RemoteFailure.unknownProfile }
        case let .setRepeat(mode):
            library.setRepeatMode(mode)
        case .sync:
            connection.send(.downloading(id: command.id))
            try await transfer(from: sender, orFail: .syncFailed) { try await library.sync(from: $0) }
        }

        return .ok(id: command.id)
    }

    private var world: LoadIntent.World {
        LoadIntent.World(
            loadNumber: loadNumber,
            server: connection.server,
            isOffline: connection.status == .offline,
            profileID: library.activeProfile.id,
            playlist: library.activeProfile.videoIDs,
            currentVideoID: playback.currentVideo?.id,
            isPlaying: playback.isPlaying
        )
    }

    private func load(_ videoID: String, position: Double, autoplay: Bool, commandID: Int, from sender: ServerAddress?) async throws {
        guard let video = library.video(videoID) else { throw RemoteFailure.unknownVideo }
        guard library.activeProfile.videoIDs.contains(videoID) else { throw RemoteFailure.notInProfile }

        loadNumber += 1
        var before = world
        before.server = sender
        let intent = LoadIntent(videoID: videoID, before: before)

        if !library.isDownloaded(videoID) {
            connection.send(.downloading(id: commandID))
            try await transfer(from: sender, orFail: .downloadFailed) { try await library.download(videoID, from: $0) }
        }

        guard intent.isStillWanted(in: world) else { throw RemoteFailure.superseded }

        playback.load(video, position: position, autoplay: autoplay)
    }

    private func transfer(
        from server: ServerAddress?,
        orFail failure: RemoteFailure,
        _ work: (ServerAddress) async throws -> Void
    ) async throws {
        guard let server else { throw failure }

        do {
            try await work(server)
        } catch {
            Log.remote.error(
                "Transfer failed as \(failure.rawValue, privacy: .public): \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)")
            throw failure
        }
    }

    private func requireVideo() throws {
        guard playback.currentVideo != nil else { throw RemoteFailure.noVideo }
    }

    private func requirePlaylist() throws {
        guard !library.playable.isEmpty else { throw RemoteFailure.emptyPlaylist }
    }
}
