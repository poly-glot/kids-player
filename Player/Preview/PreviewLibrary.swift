#if DEBUG
import Foundation

enum PreviewLibrary {
    case empty
    case noneDownloaded
    case downloaded
    case unplayable
    case emptyPlaylist
    case unreadable

    private static let samples: [(title: String, duration: Double, size: Int64, shade: UInt8)] = [
        ("The Little Red Tractor", 312, 48_000_000, 90),
        ("Counting Ducks at the Pond", 184, 27_500_000, 130),
        ("A Very Long Bedtime Story About a Bear Who Would Not Go to Sleep", 4_125, 612_000_000, 60)
    ]

    private static let downloadedCount = 2

    func makeApp() -> AppModel? {
        let name = "preview-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { return nil }

        let directory = URL.temporaryDirectory.appending(path: name)
        seed(directory)

        let access = ServerAccess(passwords: PasswordStore(service: name))

        let scanner = NetworkScanner(findHosts: { nil })

        return AppModel(
            access: access,
            directory: directory,
            defaults: defaults,
            deviceName: "Preview iPhone",
            scanner: scanner
        )
    }

    private func seed(_ directory: URL) {
        let videosDirectory = directory.appending(path: "Videos")
        let manifest = directory.appending(path: "library.json")
        try? FileManager.default.createDirectory(at: videosDirectory, withIntermediateDirectories: true)

        switch self {
        case .empty:
            return
        case .unreadable:
            try? FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)
        case .noneDownloaded, .downloaded, .unplayable, .emptyPlaylist:
            let videos = sampleVideos()
            let profiles = [
                Profile(id: "kids", name: "Kids", videoIDs: videos.map(\.id)),
                Profile(id: "me", name: "Me")
            ]
            let activeProfileID = self == .emptyPlaylist ? "me" : "kids"

            try? LibraryFile(url: manifest).save(.init(videos: videos, profiles: profiles, activeProfileID: activeProfileID))
            download(videos, into: videosDirectory)
        }
    }

    private func sampleVideos() -> [Video] {
        Self.samples.enumerated().map { index, sample in
            Video(id: "\(self)-\(index)", title: sample.title, duration: sample.duration, size: sample.size, url: "")
        }
    }

    private func download(_ videos: [Video], into directory: URL) {
        guard self != .noneDownloaded else { return }

        for (video, sample) in zip(videos, Self.samples).prefix(Self.downloadedCount) {
            let file = directory.appending(path: video.localFilename)

            if self == .unplayable {
                try? Data("not a video".utf8).write(to: file)
            } else {
                PreviewClip.write(to: file, duration: sample.duration, shade: sample.shade)
            }
        }
    }
}
#endif
