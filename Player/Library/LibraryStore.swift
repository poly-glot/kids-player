import AVFoundation
import Observation
import SwiftUI

@Observable
final class LibraryStore {
    private(set) var videos: [Video] = [] {
        didSet { videosByID = Self.indexed(videos) }
    }
    private(set) var profiles: [Profile] = Profile.starters
    private(set) var downloadProgress: [String: Double] = [:]
    private(set) var isSyncing = false
    private(set) var hasSaveFailed = false

    private var videosByID: [String: Video] = [:]
    private var activeProfileID = Profile.starters[0].id
    private var downloadedIDs: Set<String> = []

    @ObservationIgnored private var downloads: [String: Download] = [:]
    @ObservationIgnored private var runningSync: RunningSync?
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()

    private let manifestURL: URL
    private let videosDirectory: URL

    private static let simultaneousDownloads = 2

    private struct Snapshot: Codable {
        let videos: [Video]
        let profiles: [Profile]
        let activeProfileID: String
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

    init(directory: URL) {
        manifestURL = directory.appending(path: "library.json")
        videosDirectory = directory.appending(path: "Videos", directoryHint: .isDirectory)

        prepareVideosDirectory()
        restore()
        refreshDownloaded()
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

    func thumbnail(for video: Video) async -> UIImage? {
        let key = "\(video.localFilename)-\(video.size)"
        if let cached = thumbnails.object(forKey: key as NSString) { return cached }

        let image = await Self.loadThumbnail(
            from: localURL(for: video),
            cachedAt: URL.cachesDirectory.appending(path: "Thumbnails/\(key).jpg")
        )
        guard let image else { return nil }

        thumbnails.setObject(image, forKey: key as NSString)
        return image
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

        var download = downloads[id] ?? Download(server: server, task: Task {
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

    func selectProfile(_ id: String) -> Bool {
        guard profiles.contains(where: { $0.id == id }) else { return false }

        activeProfileID = id
        save()
        return true
    }

    func addProfile(named name: String) -> Profile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = Profile(id: UUID().uuidString, name: trimmed.isEmpty ? "New profile" : trimmed)

        profiles.append(profile)
        save()
        return profile
    }

    func renameProfile(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }

        profiles[index].name = trimmed
        save()
    }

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

    private func prepareVideosDirectory() {
        try? FileManager.default.createDirectory(at: videosDirectory, withIntermediateDirectories: true)

        var folder = videosDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    private func restore() {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return }

        guard let data = try? Data(contentsOf: manifestURL) else {
            canSave = false
            hasSaveFailed = true
            return
        }
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return setManifestAside() }

        videos = snapshot.videos
        profiles = snapshot.profiles.isEmpty ? Profile.starters : snapshot.profiles
        activeProfileID = snapshot.activeProfileID
    }

    private func setManifestAside() {
        let backup = manifestURL.deletingLastPathComponent().appending(path: "library-unreadable-\(UUID().uuidString).json")

        do {
            try FileManager.default.moveItem(at: manifestURL, to: backup)
        } catch {
            canSave = false
        }
    }

    private func finishSync(_ task: Task<Void, any Error>) {
        guard runningSync?.task == task else { return }

        runningSync = nil
        isSyncing = false
    }

    private func save() {
        guard canSave else { return hasSaveFailed = true }

        let snapshot = Snapshot(videos: videos, profiles: profiles, activeProfileID: activeProfileID)

        do {
            try JSONEncoder().encode(snapshot).write(to: manifestURL, options: .atomic)
            hasSaveFailed = false
        } catch {
            hasSaveFailed = true
        }
    }

    private func refreshDownloaded() {
        downloadedIDs = Set(videos.filter { Self.fileSize(at: localURL(for: $0)) != nil }.map(\.id))
    }

    private func hasCurrentFile(_ video: Video) -> Bool {
        Self.fileSize(at: localURL(for: video)) == video.size
    }

    private func performSync(from server: ServerAddress) async throws {
        let incoming = try await fetchVideoList(from: server)

        try Task.checkCancellation()
        merge(incoming)

        try await downloadAll(incoming.filter { !hasCurrentFile($0) }.map(\.id), from: server)
    }

    private func fetchVideoList(from server: ServerAddress) async throws -> [Video] {
        guard let url = server.videosURL else { throw URLError(.badURL) }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await session.data(for: request, delegate: TransferDelegate(origin: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        var seenIDs: Set<String> = []

        return try JSONDecoder().decode([ListEntry].self, from: data)
            .compactMap(\.video)
            .filter { video in
                guard !video.id.isEmpty, video.duration.isFinite, video.duration >= 0, video.size > 0 else { return false }

                return seenIDs.insert(video.id).inserted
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
        let failure = await withTaskGroup(of: (any Error)?.self) { group in
            var waiting = ids.makeIterator()
            var failure: (any Error)?

            func startNext() {
                guard let id = waiting.next() else { return }

                group.addTask { await self.downloadFailure(id, from: server) }
            }

            for _ in 0..<Self.simultaneousDownloads {
                startNext()
            }

            while let result = await group.next() {
                failure = result ?? failure
                startNext()
            }

            return failure
        }

        if let failure { throw failure }
    }

    private func downloadFailure(_ id: String, from server: ServerAddress) async -> (any Error)? {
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
        guard let base = server.videosURL,
              let url = URL(string: video.url, relativeTo: base)?.absoluteURL,
              TransferDelegate.isAllowed(url, origin: base)
        else { throw URLError(.unsupportedURL) }

        downloadProgress[id] = 0
        defer { downloadProgress[id] = nil }

        let delegate = TransferDelegate(origin: base, expectedBytes: video.size) { fraction in
            Task { @MainActor in self.report(fraction, for: id) }
        }
        let (temporary, response) = try await session.download(from: url, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temporary) }

        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard Self.fileSize(at: temporary) == video.size else { throw URLError(.cannotDecodeContentData) }

        try install(temporary, as: video)
    }

    private func install(_ file: URL, as video: Video) throws {
        let destination = localURL(for: video)

        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: file)
        } else {
            try FileManager.default.moveItem(at: file, to: destination)
        }

        downloadedIDs.insert(video.id)
    }

    private func report(_ fraction: Double, for id: String) {
        guard downloadProgress[id] != nil else { return }

        downloadProgress[id] = min(max(fraction, 0), 1)
    }

    private static func indexed(_ videos: [Video]) -> [String: Video] {
        Dictionary(videos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func fileSize(at url: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)

        return (attributes?[.size] as? NSNumber)?.int64Value
    }

    @concurrent
    nonisolated private static func loadThumbnail(from video: URL, cachedAt cache: URL) async -> UIImage? {
        if let cached = UIImage(contentsOfFile: cache.path) { return cached }

        let asset = AVURLAsset(url: video)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 0)

        let time = CMTime(seconds: min(1, duration * 0.1), preferredTimescale: 600)
        guard let frame = try? await generator.image(at: time).image else { return nil }

        let image = UIImage(cgImage: frame)

        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.8)?.write(to: cache, options: .atomic)

        return image
    }
}

nonisolated private struct ListEntry: Decodable {
    let video: Video?

    init(from decoder: any Decoder) throws {
        video = try? Video(from: decoder)
    }
}

nonisolated private final class TransferDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let origin: URL
    private let expectedBytes: Int64
    private let onProgress: (@Sendable (Double) -> Void)?
    private var observation: NSKeyValueObservation?

    init(origin: URL, expectedBytes: Int64 = 0, onProgress: (@Sendable (Double) -> Void)? = nil) {
        self.origin = origin
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }

    static func isAllowed(_ url: URL, origin: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }

        let port = url.port ?? (scheme == "https" ? 443 : 80)

        return url.host()?.lowercased() == origin.host()?.lowercased() && port == origin.port
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let onProgress else { return }

        observation = task.observe(\.countOfBytesReceived) { [expectedBytes] task, _ in
            guard task.countOfBytesReceived <= expectedBytes else { return task.cancel() }

            onProgress(Double(task.countOfBytesReceived) / Double(expectedBytes))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, Self.isAllowed(url, origin: origin) else { return nil }

        return request
    }
}
