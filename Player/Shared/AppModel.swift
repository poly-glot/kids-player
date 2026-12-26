import Observation
import UIKit

@Observable
final class AppModel {
    enum VideoChoice: Equatable {
        case play
        case alreadyDownloading
        case download(from: ServerAddress)
        case needsServer
    }

    let access: ServerAccess
    let library: LibraryStore
    let playback: PlaybackController
    let connection: RemoteConnection
    let scanner: NetworkScanner
    @ObservationIgnored let thumbnails = VideoThumbnails()
    @ObservationIgnored let router: CommandRouter

    init(
        directory: URL = .applicationSupportDirectory.appending(path: "Library"),
        defaults: UserDefaults = .standard,
        deviceName: String = UIDevice.current.name
    ) {
        access = ServerAccess()
        library = LibraryStore(directory: directory, access: access)
        playback = PlaybackController(library: library)
        connection = RemoteConnection(defaults: defaults, access: access)
        scanner = NetworkScanner()
        router = CommandRouter(
            library: library,
            playback: playback,
            connection: connection,
            deviceName: deviceName
        )

        library.onPlayableChange = { [weak playback] in playback?.profileChanged() }
        NowPlayingCenter.register { [weak playback] control in playback?.perform(control) }
        playback.profileChanged()
    }

    func choice(for video: Video) -> VideoChoice {
        if library.isDownloaded(video.id) { return .play }
        if library.downloadProgress[video.id] != nil { return .alreadyDownloading }
        guard let server = connection.server else { return .needsServer }

        return .download(from: server)
    }

    func connect(to server: ServerAddress) {
        library.cancelTransfers(notFrom: server)
        connection.connect(to: server)
    }
}
