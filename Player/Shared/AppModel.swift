import Foundation
import Observation

@Observable
final class AppModel {
    let library: LibraryStore
    let playback: PlaybackController
    let connection: RemoteConnection
    let scanner: NetworkScanner
    @ObservationIgnored let router: CommandRouter

    init(directory: URL = .applicationSupportDirectory.appending(path: "Library"), defaults: UserDefaults = .standard) {
        library = LibraryStore(directory: directory)
        playback = PlaybackController(library: library)
        connection = RemoteConnection(defaults: defaults)
        scanner = NetworkScanner()
        router = CommandRouter(library: library, playback: playback, connection: connection)
    }

    func selectProfile(_ id: String) {
        guard library.selectProfile(id) else { return }

        playback.profileChanged()
    }

    func playlistChanged() {
        let isCurrentVideoListed = playback.currentVideo.map { library.activeProfile.videoIDs.contains($0.id) } ?? false
        guard !isCurrentVideoListed else { return }

        playback.profileChanged()
    }

    func deleteProfile(_ id: String) {
        guard library.deleteProfile(id) else { return }

        playback.profileChanged()
    }
}
