import UIKit

final class CommandRouter {
    private let library: LibraryStore
    private let playback: PlaybackController
    private let connection: RemoteConnection
    private var latestLoad = 0

    init(library: LibraryStore, playback: PlaybackController, connection: RemoteConnection) {
        self.library = library
        self.playback = playback
        self.connection = connection

        connection.onCommand = { [weak self] command in
            Task { await self?.run(command) }
        }
        connection.makeHello = { [weak self] in
            self.map { .hello(device: UIDevice.current.name, state: $0.state) }
        }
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

    func run(_ command: RemoteCommand) async {
        let sender = connection.server
        let outcome: RemoteReply

        do {
            outcome = try await reply(to: command, from: sender)
        } catch {
            outcome = .error(id: command.id, error as? RemoteFailure ?? .badRequest)
        }

        guard connection.server == sender else { return }

        connection.send(outcome)
    }

    private func reply(to command: RemoteCommand, from sender: ServerAddress?) async throws -> RemoteReply {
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
            guard playback.failureMessage == nil else { throw RemoteFailure.playbackFailed }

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
            playback.profileChanged()
        case let .setRepeat(mode):
            library.setRepeatMode(mode)
        case .sync:
            connection.send(.downloading(id: command.id))
            try await sync(from: sender)
        }

        return .ok(id: command.id)
    }

    private func load(_ videoID: String, position: Double, autoplay: Bool, commandID: Int, from sender: ServerAddress?) async throws {
        guard let video = library.video(videoID) else { throw RemoteFailure.unknownVideo }
        guard library.activeProfile.videoIDs.contains(videoID) else { throw RemoteFailure.notInProfile }

        latestLoad += 1
        let thisLoad = latestLoad
        let videoBeforeDownload = playback.currentVideo
        let profileBeforeDownload = library.activeProfile.id

        if !library.isDownloaded(videoID) {
            connection.send(.downloading(id: commandID))
            try await download(videoID, from: sender)
        }

        let isOnlyCued = videoBeforeDownload == nil && !playback.isPlaying
        let isSelectionUnchanged = playback.currentVideo == videoBeforeDownload
            || playback.currentVideo?.id == videoID
            || isOnlyCued
        let isStillWanted = latestLoad == thisLoad
            && connection.server == sender
            && connection.status != .offline
            && library.activeProfile.videoIDs.contains(videoID)
            && isSelectionUnchanged
            && library.activeProfile.id == profileBeforeDownload
        guard isStillWanted else { throw RemoteFailure.superseded }

        playback.load(video, position: position, autoplay: autoplay)
    }

    private func download(_ videoID: String, from server: ServerAddress?) async throws {
        guard let server else { throw RemoteFailure.downloadFailed }

        do {
            try await library.download(videoID, from: server)
        } catch {
            throw RemoteFailure.downloadFailed
        }
    }

    private func sync(from server: ServerAddress?) async throws {
        guard let server else { throw RemoteFailure.syncFailed }

        do {
            try await library.sync(from: server)
        } catch {
            throw RemoteFailure.syncFailed
        }
    }

    private func requireVideo() throws {
        guard playback.currentVideo != nil else { throw RemoteFailure.noVideo }
    }

    private func requirePlaylist() throws {
        guard !library.playable.isEmpty else { throw RemoteFailure.emptyPlaylist }
    }
}
