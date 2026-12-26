import Foundation
import Observation
import os

@Observable
final class LibraryStore {
    private(set) var videos: [Video] = [] {
        didSet { videosByID = Self.indexed(videos) }
    }
    private(set) var profiles: [Profile] = Profile.starters
    private(set) var downloadProgress: [String: Double] = [:]
    private(set) var isSyncing = false

    private var videosByID: [String: Video] = [:]
    private var activeProfileID = Profile.starters[0].id
    private var downloadedIDs: Set<String> = []
    private var saving = Saving.working

    @ObservationIgnored private var downloads: [String: Download] = [:]
    @ObservationIgnored private var runningSync: RunningSync?
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)
    @ObservationIgnored private(set) var downloader: VideoDownloader!
    @ObservationIgnored private var unfinishedSyncIDs: Set<String> = []
    @ObservationIgnored var onPlayableChange: (() -> Void)?
    @ObservationIgnored private var announcedPlayable: [String] = []

    private let access: ServerAccess
    private let file: LibraryFile
    private let videosDirectory: URL

    private static let simultaneousDownloads = 2

    private enum Saving {
        case working
        case failed
        case blocked
    }

    private struct RunningSync {
        let server: ServerAddress
        let task: Task<Void, any Error>
    }

    private struct Download {
        let server: ServerAddress
        let task: Task<Void, any Error>
        var waiters = 0
    }

    var activeProfile: Profile {
        profiles.first { $0.id == activeProfileID } ?? profiles[0]
    }

    var playlist: [Video] {
        activeProfile.videoIDs.compactMap { videosByID[$0] }
    }

    var playable: [Video] {
        playlist.filter { downloadedIDs.contains($0.id) }
    }

    var hasSaveFailed: Bool { saving != .working }

    init(directory: URL, access: ServerAccess = ServerAccess()) {
        self.access = access
        file = LibraryFile(url: directory.appending(path: "library.json"))
        videosDirectory = directory.appending(path: "Videos", directoryHint: .isDirectory)

        prepareVideosDirectory()
        restore()
        refreshDownloaded()
        announcedPlayable = playable.map(\.id)
        downloader = makeDownloader(.ephemeral)
    }

    deinit {
        Task { @MainActor [downloader] in downloader?.finishAndInvalidate() }
    }

    func video(_ id: String) -> Video? {
        videosByID[id]
    }

    func isDownloaded(_ id: String) -> Bool {
        downloadedIDs.contains(id)
    }

    func localURL(for video: Video) -> URL {
        videosDirectory.appending(path: video.localFilename)
    }

    func downloadInBackground(identifier: String) {
        downloader.finishAndInvalidate()
        downloader = makeDownloader(.videoDownloads(identifier: identifier))
    }

    func finishBackgroundEvents() async {
        while !downloader.takeEventsDelivered(), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }

        while !areDownloadsHandedOver, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func sync(from server: ServerAddress) async throws {
        while let current = runningSync {
            if current.server == server { return try await current.task.value }

            current.task.cancel()
            cancelDownloads(notFrom: server)
            _ = await current.task.result
            finishSync(current.task)
        }

        let task = Task { try await performSync(from: server) }
        runningSync = RunningSync(server: server, task: task)
        isSyncing = true
        defer { finishSync(task) }

        try await task.value
    }

    func download(_ id: String, from server: ServerAddress) async throws {
        while let outdated = downloads[id], outdated.task.isCancelled || outdated.server != server {
            outdated.task.cancel()
            _ = await outdated.task.result
        }

        var download =
            downloads[id]
            ?? Download(
                server: server,
                task: Task {
                    defer { downloads[id] = nil }

                    try await fetch(id, from: server)
                })
        download.waiters += 1
        downloads[id] = download

        let task = download.task

        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.abandonDownload(id, task: task) }
        }
    }

    @discardableResult
    func selectProfile(_ id: String) -> Bool {
        guard profiles.contains(where: { $0.id == id }) else { return false }

        activeProfileID = id
        save()
        return true
    }

    func addProfile(named name: String) -> Profile? {
        guard let name = Profile.validName(name) else { return nil }

        let profile = Profile(id: UUID().uuidString, name: name)

        profiles.append(profile)
        save()
        return profile
    }

    func renameProfile(_ id: String, to name: String) {
        guard let name = Profile.validName(name), let index = profiles.firstIndex(where: { $0.id == id }) else { return }

        profiles[index].name = name
        save()
    }

    @discardableResult
    func deleteProfile(_ id: String) -> Bool {
        guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == id }) else { return false }

        let wasActive = activeProfile.id == id
        profiles.remove(at: index)

        if wasActive {
            activeProfileID = profiles[0].id
        }

        save()
        return true
    }

    func setVideo(_ videoID: String, included: Bool) {
        updateActiveProfile { profile in
            guard included else { return profile.videoIDs.removeAll { $0 == videoID } }
            guard videosByID[videoID] != nil, !profile.videoIDs.contains(videoID) else { return }

            profile.videoIDs.append(videoID)
        }
    }

    func moveVideos(from offsets: IndexSet, to destination: Int) {
        var reordered = playlist.map(\.id)
        guard offsets.allSatisfy(reordered.indices.contains), (0...reordered.count).contains(destination) else { return }

        reordered.move(fromOffsets: offsets, toOffset: destination)

        updateActiveProfile { profile in
            var next = reordered.makeIterator()
            profile.videoIDs = profile.videoIDs.map { videosByID[$0] == nil ? $0 : next.next() ?? $0 }
        }
    }

    func setRepeatMode(_ mode: RepeatMode) {
        updateActiveProfile { $0.repeatMode = mode }
    }

    private func updateActiveProfile(_ change: (inout Profile) -> Void) {
        let id = activeProfile.id
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }

        change(&profiles[index])
        save()
    }

    var areDownloadsHandedOver: Bool {
        guard downloader.waiterCount == downloads.count else { return false }
        guard isSyncing else { return true }

        let running = unfinishedSyncIDs.count { downloads[$0] != nil }

        return running > 0 && running == min(unfinishedSyncIDs.count, Self.simultaneousDownloads)
    }

    private func makeDownloader(_ configuration: URLSessionConfiguration) -> VideoDownloader {
        VideoDownloader(configuration: configuration) { [weak self] file, video in
            guard let self else { throw CancellationError() }

            try install(file, as: video)
        }
    }

    private func prepareVideosDirectory() {
        var folder = videosDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try folder.setResourceValues(values)
        } catch {
            Log.library.error("Could not prepare the videos folder: \(error.logCode, privacy: .public)")
        }
    }

    private func restore() {
        switch file.load() {
        case .missing:
            break
        case let .contents(contents):
            videos = contents.videos
            profiles = contents.profiles.isEmpty ? Profile.starters : contents.profiles
            activeProfileID = contents.activeProfileID
        case .unreadable:
            saving = .blocked
        case .damaged:
            setDamagedFileAside()
        }
    }

    private func setDamagedFileAside() {
        do {
            try file.setAside()
        } catch {
            Log.library.error("Could not set the damaged library file aside: \(error.logCode, privacy: .public)")
            saving = .blocked
        }
    }

    private func finishSync(_ task: Task<Void, any Error>) {
        guard runningSync?.task == task else { return }

        runningSync = nil
        isSyncing = false
    }

    private func save() {
        announcePlayable()
        guard saving != .blocked else { return }

        do {
            try file.save(.init(videos: videos, profiles: profiles, activeProfileID: activeProfileID))
            saving = .working
        } catch {
            Log.library.error("Could not save the library: \(error.logCode, privacy: .public)")
            saving = .failed
        }
    }

    private func announcePlayable() {
        let ids = playable.map(\.id)
        guard ids != announcedPlayable else { return }

        announcedPlayable = ids
        onPlayableChange?()
    }

    private func refreshDownloaded() {
        downloadedIDs = Set(videos.filter { localURL(for: $0).fileSize != nil }.map(\.id))
    }

    private func hasCurrentFile(_ video: Video) -> Bool {
        localURL(for: video).fileSize == video.size
    }

    private func performSync(from server: ServerAddress) async throws {
        let incoming = try await videos(on: server)

        try Task.checkCancellation()
        merge(incoming)

        try await downloadAll(incoming.filter { !hasCurrentFile($0) }.map(\.id), from: server)
    }

    private func videos(on server: ServerAddress) async throws -> [Video] {
        do {
            return try await access.perform(on: server) { route in
                try await VideoServer(route: route, session: session).videos()
            }
        } catch {
            Log.library.error(
                """
                Could not list the videos on \(server.host, privacy: .private): \(error.logCode, privacy: .public)
                """)
            throw error
        }
    }

    private func merge(_ incoming: [Video]) {
        let updates = Self.indexed(incoming)
        let added = incoming.filter { videosByID[$0.id] == nil }

        videos = videos.map { updates[$0.id] ?? $0 } + added
        refreshDownloaded()
        save()
    }

    private func downloadAll(_ ids: [String], from server: ServerAddress) async throws {
        var failure: (any Error)?
        unfinishedSyncIDs = Set(ids)

        await runBounded(ids, limit: Self.simultaneousDownloads) { id in
            await self.downloadFailure(id, from: server)
        } onOutput: { result in
            if let result { failure = result }
        }

        if let failure { throw failure }
    }

    private func downloadFailure(_ id: String, from server: ServerAddress) async -> (any Error)? {
        defer { unfinishedSyncIDs.remove(id) }

        do {
            try await download(id, from: server)
            return nil
        } catch {
            return error
        }
    }

    func cancelTransfers(notFrom server: ServerAddress?) {
        if let runningSync, runningSync.server != server { runningSync.task.cancel() }

        cancelDownloads(notFrom: server)
        Task { await downloader.cancelUnattended(notFrom: server) }
    }

    private func cancelDownloads(notFrom server: ServerAddress?) {
        for download in downloads.values where download.server != server {
            download.task.cancel()
        }
    }

    private func abandonDownload(_ id: String, task: Task<Void, any Error>) {
        guard var download = downloads[id], download.task == task else { return }

        download.waiters -= 1
        downloads[id] = download

        if download.waiters == 0 {
            download.task.cancel()
        }
    }

    private func fetch(_ id: String, from server: ServerAddress) async throws {
        guard let video = videosByID[id] else { throw URLError(.resourceUnavailable) }
        guard !hasCurrentFile(video) else { return }

        downloadProgress[id] = 0
        defer { downloadProgress[id] = nil }

        try await access.perform(on: server) { route in
            guard !hasCurrentFile(video) else { return }

            let request = try VideoServer(route: route, session: session).request(for: video)
            let transfer = VideoTransfer(server: server, video: video)

            try await downloader.download(transfer, with: request) { [weak self] fraction in
                self?.report(fraction, for: id)
            }
        }
    }

    private func install(_ file: URL, as video: Video) throws {
        let destination = localURL(for: video)

        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: file)
        } else {
            try FileManager.default.moveItem(at: file, to: destination)
        }

        downloadedIDs.insert(video.id)
        announcePlayable()
    }

    private func report(_ fraction: Double, for id: String) {
        guard downloadProgress[id] != nil else { return }

        downloadProgress[id] = min(max(fraction, 0), 1)
    }

    private static func indexed(_ videos: [Video]) -> [String: Video] {
        Dictionary(videos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

#if DEBUG
extension LibraryStore {
    func showForPreview(isSyncing: Bool, downloadProgress: [String: Double]) {
        self.isSyncing = isSyncing
        self.downloadProgress = downloadProgress
    }
}
#endif
