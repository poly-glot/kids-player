import Observation
import UIKit

@Observable
final class AppModel {
    let library: LibraryStore
    let playback: PlaybackController
    let connection: RemoteConnection
    let scanner: NetworkScanner
    @ObservationIgnored let thumbnails = VideoThumbnails()
    @ObservationIgnored let router: CommandRouter

    init(directory: URL = .applicationSupportDirectory.appending(path: "Library"), defaults: UserDefaults = .standard) {
        library = LibraryStore(directory: directory)
        playback = PlaybackController(library: library)
        connection = RemoteConnection(defaults: defaults)
        scanner = NetworkScanner()
        router = CommandRouter(
            library: library,
            playback: playback,
            connection: connection,
            deviceName: UIDevice.current.name
        )

        library.onPlayableChange = { [weak playback] in playback?.profileChanged() }
        NowPlayingCenter.register { [weak playback] control in playback?.perform(control) }
        playback.profileChanged()
    }

    func connect(to server: ServerAddress) {
        library.cancelTransfers(notFrom: server)
        connection.connect(to: server)
    }
}
